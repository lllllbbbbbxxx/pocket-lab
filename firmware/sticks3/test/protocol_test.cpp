#include "LabProtocol.h"
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <vector>
#include <cstring>

using namespace pocketlab;
static size_t checks = 0;
#define CHECK(condition) do { ++checks; if (!(condition)) { std::cerr << "FAIL line " << __LINE__ << ": " #condition << '\n'; std::exit(1); } } while (0)

static std::vector<uint8_t> readFixture(const std::string& root, const char* name) {
  std::ifstream input(root + "/" + name + ".bin", std::ios::binary);
  CHECK(input.good()); return {std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
}
static bool message(const char* data, size_t size) { JSON json; return json.parse(data, size) && validateEnvelope(json); }
static RequestResult request(const std::string& command, const std::string& payload, Request& r) {
  std::string body = "{\"v\":1,\"type\":\"request\",\"id\":\"test\",\"command\":" + quote(command) + ",\"payload\":" + payload + "}";
  JSON json; CHECK(json.parse(body.data(), body.size())); return decodeRequest(json, r);
}

int main(int argc, char** argv) {
  CHECK(argc == 2);
  const char* names[] = {"info", "hello", "ok", "imu", "utf8", "error", "button"};
  std::vector<uint8_t> joined;
  for (const auto* name : names) {
    const auto bytes = readFixture(argv[1], name);
    CHECK(bytes.size() == 2 + (size_t(bytes[0]) << 8) + bytes[1]);
    joined.insert(joined.end(), bytes.begin(), bytes.end());
    // Every possible two-fragment split includes inside the length and UTF-8.
    for (size_t split = 0; split <= bytes.size(); ++split) {
      FrameDecoder decoder; unsigned received = 0;
      auto consume = [&](const char* data, size_t size) {
        ++received; CHECK(message(data, size));
        CHECK(std::string(data, size) == std::string(bytes.begin() + 2, bytes.end()));
        std::array<uint8_t, kMaxFrame> encoded{}; uint16_t encodedSize;
        CHECK(encodeFrame(std::string(data, size), encoded, encodedSize));
        CHECK(encodedSize == bytes.size()); CHECK(std::memcmp(encoded.data(), bytes.data(), bytes.size()) == 0);
        return true;
      };
      CHECK(decoder.feed(bytes.data(), split, 0, consume));
      CHECK(decoder.feed(bytes.data() + split, bytes.size() - split, 1, consume));
      CHECK(received == 1); CHECK(decoder.buffered() == 0);
    }
    FrameDecoder eachByte; unsigned received = 0;
    for (uint8_t byte : bytes) CHECK(eachByte.feed(&byte, 1, 20, [&](const char* d, size_t n) { ++received; return message(d, n); }));
    CHECK(received == 1);
  }
  FrameDecoder multi; unsigned received = 0;
  CHECK(multi.feed(joined.data(), joined.size(), 0, [&](const char* d, size_t n) { ++received; return message(d, n); })); CHECK(received == 7);
  std::cout << "T08/T15 PASS: seven frozen .bin fixtures; every split, bytewise UTF-8, concatenation, exact framing round-trip\n";

  const auto hello = readFixture(argv[1], "hello");
  const auto utf8 = readFixture(argv[1], "utf8");
  JSON json; Request r;
  CHECK(json.parse(reinterpret_cast<const char*>(hello.data() + 2), hello.size() - 2));
  CHECK(decodeRequest(json, r) == RequestResult::valid); CHECK(r.command == Command::text); CHECK(r.id == "r1" && r.text == "Hello" && r.color == "white");
  CHECK(json.parse(reinterpret_cast<const char*>(utf8.data() + 2), utf8.size() - 2));
  CHECK(decodeRequest(json, r) == RequestResult::invalidPayload); CHECK(r.text == "你好 🌍");
  const auto imu = readFixture(argv[1], "imu");
  CHECK(json.parse(reinterpret_cast<const char*>(imu.data() + 2), imu.size() - 2));
  int64_t n; double axis;
  CHECK(json.integer(json.field(0, "seq"), n) && n == 42);
  CHECK(json.integer(json.field(0, "device_ms"), n) && n == 1234);
  CHECK(json.number(json.field(json.field(0, "payload"), "ax"), axis) && axis == 0.02);
  CHECK(json.equals(json.field(json.field(0, "payload"), "stream"), "r3"));
  const auto err = readFixture(argv[1], "error");
  CHECK(json.parse(reinterpret_cast<const char*>(err.data() + 2), err.size() - 2));
  bool ok; CHECK(json.boolean(json.field(0, "ok"), ok) && !ok);
  CHECK(json.equals(json.field(json.field(0, "error"), "code"), "unsupported_command"));
  std::cout << "T15 PASS: decoded fixture semantics and non-ASCII display rejection\n";

  CHECK(request("display.text", R"({"text":"He\u006clo\n\"\\","color":"white"})", r) == RequestResult::valid);
  CHECK(r.text == "Hello\n\"\\");
  CHECK(request("display.text", R"({"text":"\ud83c\udf0d","color":"white"})", r) == RequestResult::invalidPayload);
  CHECK(request("display.text", R"({"text":"\u0000","color":"white"})", r) == RequestResult::invalidPayload);
  CHECK(request("display.text", R"({"text":"Hello","color":"orange"})", r) == RequestResult::invalidPayload);
  CHECK(request("display.text", "{\"text\":" + quote(std::string(161, 'x')) + ",\"color\":\"white\"}", r) == RequestResult::invalidPayload);
  CHECK(request("display.pixel", R"({"x":239,"y":134,"color":"red"})", r) == RequestResult::valid);
  CHECK(request("display.pixel", R"({"x":240,"y":134,"color":"red"})", r) == RequestResult::invalidPayload);
  CHECK(request("display.line", R"({"x":0,"y":0,"x2":239,"y2":134,"color":"blue"})", r) == RequestResult::valid);
  CHECK(request("display.rect", R"({"x":230,"y":130,"width":10,"height":5,"filled":true,"color":"green"})", r) == RequestResult::valid);
  CHECK(request("display.rect", R"({"x":230,"y":130,"width":11,"height":5,"filled":true,"color":"green"})", r) == RequestResult::invalidPayload);
  CHECK(request("display.brightness", R"({"value":255})", r) == RequestResult::valid);
  CHECK(request("display.brightness", R"({"value":-1})", r) == RequestResult::invalidPayload);
  CHECK(request("display.brightness", R"({"value":true})", r) == RequestResult::invalidPayload);
  CHECK(request("imu.start", R"({"hz":10})", r) == RequestResult::valid);
  CHECK(request("imu.start", R"({"hz":21})", r) == RequestResult::invalidPayload);
  CHECK(request("imu.start", R"({"hz":1.5})", r) == RequestResult::invalidPayload);
  CHECK(request("imu.stop", "{}", r) == RequestResult::valid);
  CHECK(request("device.info", "{}", r) == RequestResult::valid);
  CHECK(request("device.memory", "{}", r) == RequestResult::valid);
  CHECK(request("display.clear", "{}", r) == RequestResult::valid);
  CHECK(request("ping", "{}", r) == RequestResult::valid);
  CHECK(request("business.app", "{}", r) == RequestResult::unsupported);
  std::string escapedID = "id\"\\";
  const auto encodedResponse = response(escapedID);
  CHECK(json.parse(encodedResponse.data(), encodedResponse.size()));
  CHECK(validateEnvelope(json)); std::string decodedID;
  CHECK(json.string(json.field(0, "id"), decodedID) && decodedID == escapedID);
  const auto spacedID = response(" ");
  CHECK(json.parse(spacedID.data(), spacedID.size())); CHECK(validateEnvelope(json));
  const auto controlID = response(std::string(1, char(127)));
  CHECK(json.parse(controlID.data(), controlID.size())); CHECK(!validateEnvelope(json));
  std::cout << "A03/T15 PASS: all primitives, range/type checks, escapes and response escaping\n";

  const std::vector<std::string> badJSON = {"", "{", "[] trailing", "{\"a\":1,}", "[1,]", "{\"a\":1,\"a\":2}", "{\"a\":01}", "{\"a\":1.}", "{\"a\":1e}", "{\"a\":NaN}", "{\"a\":1e999}", R"({"a":"\ud800"})", R"({"a":"\udc00"})", R"({"a":"\x20"})", std::string("\"\xC0\x80\"", 4), std::string("\"\xED\xA0\x80\"", 5), "{\"a\":\"\n\"}"};
  for (const auto& bad : badJSON) CHECK(!json.parse(bad.data(), bad.size()));
  std::string tooDeep(14, '['); tooDeep += "0"; tooDeep += std::string(14, ']'); CHECK(!json.parse(tooDeep.data(), tooDeep.size()));
  std::string tooManyTokens = "[0"; for (int i = 0; i < 130; ++i) tooManyTokens += ",0"; tooManyTokens += "]";
  CHECK(!json.parse(tooManyTokens.data(), tooManyTokens.size()));
  const std::vector<std::string> badEnvelope = {R"({"v":2,"type":"request","id":"x","command":"ping","payload":{}})", R"({"v":1,"type":"request","id":"","command":"ping","payload":{}})", R"({"v":1,"type":"request","id":"x","command":"ping","payload":[]})", R"({"v":1,"type":"response","id":"x","ok":"true","payload":{}})"};
  for (const auto& bad : badEnvelope) { CHECK(json.parse(bad.data(), bad.size())); CHECK(!validateEnvelope(json)); }
  FrameDecoder invalid; uint8_t zero[] = {0, 0}; CHECK(!invalid.feed(zero, 2, 0, message)); CHECK(invalid.buffered() == 0);
  invalid.reset(); uint8_t huge[] = {4, 1}; CHECK(!invalid.feed(huge, 2, 0, message)); CHECK(invalid.buffered() == 0);
  invalid.reset(); uint8_t malformed[] = {0, 1, '{'}; CHECK(!invalid.feed(malformed, 3, 0, message));
  invalid.reset(); CHECK(invalid.feed(hello.data(), 1, 100, message)); CHECK(invalid.checkTimeout(2099)); CHECK(!invalid.checkTimeout(2100)); CHECK(invalid.buffered() == 0);
  invalid.reset(); CHECK(invalid.feed(hello.data(), 1, UINT32_MAX - 99, message)); CHECK(!invalid.checkTimeout(1900));
  invalid.reset(); CHECK(invalid.feed(hello.data(), 8, 0, message)); invalid.reset(); CHECK(invalid.feed(hello.data(), hello.size(), 100, message));
  std::string maxJSON = "{\"x\":\"" + std::string(1016, 'a') + "\"}";
  CHECK(maxJSON.size() == 1024); CHECK(json.parse(maxJSON.data(), maxJSON.size()));
  std::array<uint8_t, kMaxFrame> maxFrame; uint16_t maxSize;
  CHECK(encodeFrame(maxJSON, maxFrame, maxSize)); CHECK(maxSize == 1026);
  CHECK(!encodeFrame(maxJSON + " ", maxFrame, maxSize));
  // Deterministic malformed-input corpus under ASan/UBSan, no random test flakiness.
  uint32_t seed = 0x1024;
  for (int trial = 0; trial < 2000; ++trial) {
    std::string bytes;
    for (int j = 0; j < trial % 200; ++j) { seed = seed * 1664525 + 1013904223; bytes += char(seed >> 24); }
    json.parse(bytes.data(), bytes.size());
  }
  std::cout << "T09/T10 PASS: invalid length/JSON/UTF-8/version, bounded tokens/depth, exact 2s timeout with rollover, reset, max frame\n";

  OutputQueue queue;
  for (size_t i = 0; i < 8; ++i) CHECK(queue.push(response("x"), i % 2 == 0));
  CHECK(!queue.push(response("overflow"), false)); CHECK(queue.size() == 8);
  queue.front()->offset = 3;
  queue.removeUnsentIMU(); CHECK(queue.size() == 5); CHECK(queue.front()->offset == 3);
  queue.pop(); CHECK(queue.size() == 4); CHECK(!queue.front()->imu);
  queue.reset(); CHECK(queue.size() == 0);
  std::cout << "T13/T14 PASS: bounded output queue, stop removes unsent IMU and preserves partial frame\n";
  std::cout << "PASS checks=" << checks << " (host protocol only; BLE/hardware NOT RUN)\n";
}
