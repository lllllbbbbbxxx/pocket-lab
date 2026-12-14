#include <M5Unified.h>
#include <M5PM1.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>
#include <esp_heap_caps.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include "LabProtocol.h"
#include "Battery.h"

using namespace pocketlab;
namespace {
// BLE callbacks only publish bounded bytes/status. The loop owns hardware,
// frame parsing, stream state and the output queue.
struct Incoming { uint32_t generation; uint16_t length; uint8_t bytes[512]; };
StaticQueue_t rxQueueControl;
uint8_t rxQueueStorage[sizeof(Incoming) * kQueueLimit];
QueueHandle_t rxQueue;
std::atomic<uint32_t> generation{0};
std::atomic<uint16_t> connectionID{0xFFFF}, peerMTU{23};
std::atomic<bool> connected{false}, subscribed{false}, ioFailed{false};
BLEServer* server;
BLECharacteristic* tx;
BLE2902* cccd;
M5PM1 pm1;
FrameDecoder decoder;
OutputQueue outgoing;
uint32_t activeGeneration = 0, buttonSeq = 0, imuSeq = 0, dropped = 0;
uint32_t lastIMU = 0, lastNotify = 0;
bool sessionActive = false, imuAvailable = false, sampling = false;
uint32_t sampleInterval = 100;
std::string stream;

void resetSession() {
  decoder.reset(); outgoing.reset(); sampling = false; stream.clear();
  buttonSeq = imuSeq = dropped = 0; sessionActive = false;
}
void failSession(const char* error) {
  Serial.printf("[ERROR] generation=%lu code=%s\n", static_cast<unsigned long>(activeGeneration), error);
  resetSession();
  // Clear first: no subsequent command can execute before the disconnection callback.
  if (connected.exchange(false)) server->disconnect(connectionID.load());
}
void discardUnsentIMU() {
  const size_t before = outgoing.size(); outgoing.removeUnsentIMU();
  dropped += uint32_t(before - outgoing.size());
}
bool send(const std::string& json, bool isIMU = false) {
  if (!sessionActive || !connected.load() || activeGeneration != generation.load()) return false;
  // Leave one slot for a command response; never remove an in-progress frame.
  if (isIMU && outgoing.size() >= kQueueLimit - 1) { ++dropped; return true; }
  if (!isIMU && outgoing.size() == kQueueLimit) discardUnsentIMU();
  if (!outgoing.push(json, isIMU)) { failSession("tx_queue_or_frame_limit"); return false; }
  return true;
}
uint16_t displayColor(const std::string& name) {
  if (name == "red") return TFT_RED;
  if (name == "green") return TFT_GREEN;
  if (name == "blue") return TFT_BLUE;
  if (name == "yellow") return TFT_YELLOW;
  return TFT_WHITE;
}
std::string capabilityPayload() {
  std::string caps = "[\"device.info\",\"ping\",\"display.text\",\"display.clear\",\"display.pixel\",\"display.line\",\"display.rect\",\"display.brightness\",\"button.pressed\",\"device.memory\"";
  if (imuAvailable) caps += ",\"imu.start\",\"imu.stop\",\"imu.sample\"";
  if (!batteryPayload(M5.Power.getBatteryLevel()).empty()) caps += ",\"device.battery\"";
  caps += "]";
  return "{\"protocol\":1,\"model\":\"StickS3\",\"firmware\":\"pocketlab-0.1.1\",\"capabilities\":" + caps + ",\"max_message\":1024,\"imu_available\":" + (imuAvailable ? "true" : "false") + ",\"display_width\":240,\"display_height\":135}";
}
bool executeMessage(const char* data, size_t size) {
  if (!sessionActive || !connected.load() || generation.load() != activeGeneration) return false;
  JSON json; Request request;
  if (!json.parse(data, size)) { Serial.printf("[PROTOCOL] %s\n", json.error()); return false; }
  const auto result = decodeRequest(json, request);
  if (result == RequestResult::malformed) return false;
  Serial.printf("[RX] id=%s command=%u bytes=%u\n", request.id.c_str(), unsigned(request.command), unsigned(size));
  if (result == RequestResult::invalidPayload) return send(errorResponse(request.id, "invalid_payload", "payload type or range is invalid"));
  if (result == RequestResult::unsupported) return send(errorResponse(request.id, "unsupported_command", "unknown command"));
  std::string payload = "{}";
  switch (request.command) {
    case Command::info: payload = capabilityPayload(); break;
    case Command::ping: payload = "{\"device_ms\":" + std::to_string(millis()) + "}"; break;
    case Command::text:
      M5.Display.fillScreen(TFT_BLACK); M5.Display.setTextColor(displayColor(request.color), TFT_BLACK);
      M5.Display.setCursor(0, 0); M5.Display.setTextWrap(true, true);
      M5.Display.print(request.text.c_str()); break;
    case Command::clear: M5.Display.fillScreen(TFT_BLACK); break;
    case Command::pixel: M5.Display.drawPixel(request.x, request.y, displayColor(request.color)); break;
    case Command::line: M5.Display.drawLine(request.x, request.y, request.x2, request.y2, displayColor(request.color)); break;
    case Command::rect:
      if (request.filled) M5.Display.fillRect(request.x, request.y, request.width, request.height, displayColor(request.color));
      else M5.Display.drawRect(request.x, request.y, request.width, request.height, displayColor(request.color));
      break;
    case Command::brightness: M5.Display.setBrightness(request.value); break;
    case Command::imuStart:
      if (!imuAvailable) return send(errorResponse(request.id, "imu_unavailable", "BMI270 did not initialize"));
      discardUnsentIMU(); stream = request.id; sampleInterval = 1000 / request.hz;
      lastIMU = millis(); sampling = true;
      payload = "{\"hz\":" + std::to_string(request.hz) + ",\"stream\":" + quote(stream) + "}"; break;
    case Command::imuStop: sampling = false; stream.clear(); discardUnsentIMU(); break;
    case Command::battery:
      payload = batteryPayload(M5.Power.getBatteryLevel());
      if (payload.empty()) return send(errorResponse(request.id, "battery_unavailable", "battery reading unavailable"));
      break;
    case Command::memory:
      payload = "{\"heap_free\":" + std::to_string(ESP.getFreeHeap()) + ",\"heap_min\":" + std::to_string(ESP.getMinFreeHeap()) + ",\"psram_free\":" + std::to_string(ESP.getFreePsram()) + ",\"tx_dropped\":" + std::to_string(dropped) + "}";
      Serial.printf("[MEMORY] heap_free=%u heap_min=%u heap_largest=%u psram_free=%u tx_dropped=%lu\n", ESP.getFreeHeap(), ESP.getMinFreeHeap(), ESP.getMaxAllocHeap(), ESP.getFreePsram(), static_cast<unsigned long>(dropped));
      break;
    default: return false;
  }
  // This response means the primitive ran; ATT write acknowledgment is separate.
  return send(response(request.id, payload));
}

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* s, esp_ble_gatts_cb_param_t* p) override {
    if (connected.load()) { s->disconnect(p->connect.conn_id); return; }
    connectionID.store(p->connect.conn_id); peerMTU.store(23);
    subscribed.store(false); ioFailed.store(false);
    generation.fetch_add(1); connected.store(true);
  }
  void onDisconnect(BLEServer*, esp_ble_gatts_cb_param_t* p) override {
    if (p->disconnect.conn_id != connectionID.load()) return;
    connected.store(false); subscribed.store(false); generation.fetch_add(1);
  }
  void onMtuChanged(BLEServer*, esp_ble_gatts_cb_param_t* p) override {
    if (p->mtu.conn_id == connectionID.load()) peerMTU.store(std::max<uint16_t>(23, p->mtu.mtu));
  }
};
class RXCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* characteristic, esp_ble_gatts_cb_param_t* p) override {
    if (!connected.load() || p->write.conn_id != connectionID.load()) return;
    if (!subscribed.load()) { ioFailed.store(true); return; }
    const auto value = characteristic->getValue();
    if (value.empty() || value.size() > sizeof(Incoming::bytes)) { ioFailed.store(true); return; }
    Incoming input{}; input.generation = generation.load(); input.length = uint16_t(value.size());
    std::memcpy(input.bytes, value.data(), value.size());
    if (xQueueSend(rxQueue, &input, 0) != pdTRUE) ioFailed.store(true);
  }
};
class TXCallbacks : public BLECharacteristicCallbacks {
  void onStatus(BLECharacteristic*, Status status, uint32_t) override {
    if (status != Status::SUCCESS_NOTIFY) ioFailed.store(true);
  }
};
class SubscriptionCallbacks : public BLEDescriptorCallbacks {
  void onWrite(BLEDescriptor* descriptor) override {
    const auto value = descriptor->getValue();
    subscribed.store(connected.load() && descriptor->getLength() == 2 && (value[0] & 1));
    if (connected.load() && !subscribed.load()) ioFailed.store(true);
  }
};
ServerCallbacks serverCallbacks;
RXCallbacks rxCallbacks;
TXCallbacks txCallbacks;
SubscriptionCallbacks subscriptionCallbacks;

void pumpNotifications(uint32_t now) {
  if (!subscribed.load() || now - lastNotify < 3) return;
  auto* frame = outgoing.front(); if (!frame) return;
  const size_t limit = std::min<size_t>(180, peerMTU.load() - 3);
  const size_t amount = std::min<size_t>(limit, frame->size - frame->offset);
  tx->setValue(frame->bytes.data() + frame->offset, amount);
  tx->notify(); lastNotify = now;
  if (ioFailed.load()) { failSession("notify_failed"); return; }
  if (!connected.load() || activeGeneration != generation.load()) return;
  frame->offset += amount;
  if (frame->offset == frame->size) outgoing.pop();
}
void publishButton(const char* button, uint32_t now) {
  send("{\"v\":1,\"type\":\"event\",\"event\":\"button.pressed\",\"seq\":" + std::to_string(++buttonSeq) + ",\"device_ms\":" + std::to_string(now) + ",\"payload\":{\"button\":" + quote(button) + "}}");
}
void pollIMU(uint32_t now) {
  if (!sampling || now - lastIMU < sampleInterval) return;
  lastIMU = now;
  if (!(M5.Imu.update() & m5::IMU_Class::sensor_mask_accel)) return;
  const auto data = M5.Imu.getImuData();
  if (!std::isfinite(data.accel.x) || !std::isfinite(data.accel.y) || !std::isfinite(data.accel.z)) return;
  char sample[160];
  std::snprintf(sample, sizeof(sample), "{\"ax\":%.5f,\"ay\":%.5f,\"az\":%.5f,\"unit\":\"g\",\"stream\":", data.accel.x, data.accel.y, data.accel.z);
  send("{\"v\":1,\"type\":\"event\",\"event\":\"imu.sample\",\"seq\":" + std::to_string(++imuSeq) + ",\"device_ms\":" + std::to_string(now) + ",\"payload\":" + sample + quote(stream) + "}}", true);
}
}

void setup() {
  auto config = M5.config(); config.serial_baudrate = 115200;
  config.internal_imu = true; config.internal_rtc = false; config.internal_mic = false; config.internal_spk = false;
  M5.begin(config); Serial.begin(115200);
  if (M5.getBoard() != m5::board_t::board_M5StickS3) {
    Serial.println("[FATAL] Expected StickS3; BLE disabled");
    while (true) delay(1000);
  }
  pm1.begin(&M5.In_I2C);
  M5.Display.setRotation(1); M5.Display.setBrightness(100); M5.Display.setTextSize(2);
  M5.Display.fillScreen(TFT_BLACK); M5.Display.setTextColor(TFT_WHITE); M5.Display.setCursor(0, 0);
  M5.Display.print("Pocket Lab\nv0.1.1 BLE ready");
  imuAvailable = M5.Imu.isEnabled() && M5.Imu.getType() == m5::imu_bmi270;
  M5.Imu.setCalibration(0, 0, 0);
  rxQueue = xQueueCreateStatic(kQueueLimit, sizeof(Incoming), rxQueueStorage, &rxQueueControl);
  BLEDevice::init("Pocket Lab StickS3"); BLEDevice::setMTU(185);
  server = BLEDevice::createServer(); server->setCallbacks(&serverCallbacks);
  auto* service = server->createService(kServiceUUID);
  auto* rx = service->createCharacteristic(kRXUUID, BLECharacteristic::PROPERTY_WRITE);
  rx->setCallbacks(&rxCallbacks);
  tx = service->createCharacteristic(kTXUUID, BLECharacteristic::PROPERTY_NOTIFY); tx->setCallbacks(&txCallbacks);
  cccd = new BLE2902(); cccd->setCallbacks(&subscriptionCallbacks); tx->addDescriptor(cccd);
  service->start();
  auto* advertising = BLEDevice::getAdvertising(); advertising->addServiceUUID(kServiceUUID);
  advertising->setScanResponse(true); advertising->start();
  Serial.printf("[BOOT] pocketlab-0.1.1 imu_available=%d flash=%u psram=%u heap_free=%u\n", imuAvailable, ESP.getFlashChipSize(), ESP.getPsramSize(), ESP.getFreeHeap());
}

void loop() {
  M5.update(); const uint32_t now = millis();
  const uint32_t current = generation.load();
  if (current != activeGeneration) {
    resetSession(); activeGeneration = current;
    sessionActive = connected.load();
    Serial.printf("[CONNECTION] generation=%lu connected=%d\n", static_cast<unsigned long>(current), sessionActive);
    if (!sessionActive) { cccd->setNotifications(false); BLEDevice::startAdvertising(); }
  }
  if (!sessionActive || !connected.load()) { delay(1); return; }
  if (ioFailed.exchange(false)) { failSession("ble_io_or_queue_error"); delay(1); return; }
  Incoming input;
  // At most eight chunks per turn: sensor polling and TX cannot starve.
  for (size_t n = 0; n < kQueueLimit && xQueueReceive(rxQueue, &input, 0) == pdTRUE; ++n) {
    if (input.generation != activeGeneration) continue;
    if (!decoder.feed(input.bytes, input.length, now, executeMessage)) { failSession(decoder.error()); break; }
  }
  if (!sessionActive) { delay(1); return; }
  if (!decoder.checkTimeout(now)) { failSession(decoder.error()); delay(1); return; }
  if (subscribed.load()) {
    if (M5.BtnA.wasPressed()) publishButton("A", now);
    if (M5.BtnB.wasPressed()) publishButton("B", now);
    pollIMU(now); pumpNotifications(now);
  }
  delay(1);
}
