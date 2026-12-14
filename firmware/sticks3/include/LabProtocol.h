#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <string>

// Portable production protocol code: the host tests include this same header.
namespace pocketlab {
constexpr size_t kMaxJSON = 1024;
constexpr size_t kMaxFrame = kMaxJSON + 2;
constexpr size_t kQueueLimit = 8;
constexpr uint32_t kFrameTimeoutMs = 2000;
constexpr const char* kServiceUUID = "B58A1000-6D9F-4D42-8F25-2A89B76C1000";
constexpr const char* kRXUUID = "B58A1001-6D9F-4D42-8F25-2A89B76C1000";
constexpr const char* kTXUUID = "B58A1002-6D9F-4D42-8F25-2A89B76C1000";

class FrameDecoder {
 public:
  void reset() { used_ = expected_ = 0; started_ = 0; error_ = nullptr; }
  const char* error() const { return error_; }
  size_t buffered() const { return used_; }
  bool checkTimeout(uint32_t now) {
    if (used_ && uint32_t(now - started_) >= kFrameTimeoutMs) return fail("partial_frame_timeout");
    return !error_;
  }
  template <typename Consumer>
  bool feed(const uint8_t* bytes, size_t count, uint32_t now, Consumer consume) {
    if (!checkTimeout(now)) return false;
    for (size_t i = 0; i < count; ++i) {
      if (!used_) started_ = now;
      frame_[used_++] = bytes[i];
      if (used_ == 2) {
        expected_ = (size_t(frame_[0]) << 8) | frame_[1];
        if (!expected_ || expected_ > kMaxJSON) return fail("invalid_frame_length");
        expected_ += 2;
      }
      if (expected_ && used_ == expected_) {
        if (!consume(reinterpret_cast<const char*>(frame_.data() + 2), expected_ - 2))
          return fail("invalid_message");
        used_ = expected_ = 0;
      }
    }
    return true;
  }
 private:
  bool fail(const char* why) { used_ = expected_ = 0; error_ = why; return false; }
  std::array<uint8_t, kMaxFrame> frame_{};
  size_t used_ = 0, expected_ = 0;
  uint32_t started_ = 0;
  const char* error_ = nullptr;
};

bool validUTF8(const char* data, size_t size);
std::string quote(const std::string& value);
bool encodeFrame(const std::string& json, std::array<uint8_t, kMaxFrame>& output, uint16_t& size);

// A bounded JSON syntax tree: 128 fixed tokens, maximum 12 nested containers.
// Temporary decoded strings remain bounded by the 1024-byte input limit.
class JSON {
 public:
  enum class Kind { object, array, string, number, boolean, nullValue };
  struct Token { Kind kind; uint16_t start, end, next; };
  bool parse(const char* data, size_t size);
  int field(int object, const char* key) const;
  bool string(int token, std::string& result) const;
  bool equals(int token, const char* value) const;
  bool integer(int token, int64_t& result) const;
  bool number(int token, double& result) const;
  bool boolean(int token, bool& result) const;
  Kind kind(int token) const { return token >= 0 && token < count_ ? tokens_[token].kind : Kind::nullValue; }
  bool emptyObject(int token) const;
  const char* error() const { return error_; }
 private:
  int value(unsigned depth);
  int stringToken();
  bool white();
  int fail(const char* error) { error_ = error; return -1; }
  int token(Kind kind, size_t start);
  std::array<Token, 128> tokens_{};
  const char* data_ = nullptr;
  size_t size_ = 0, pos_ = 0;
  int count_ = 0;
  const char* error_ = nullptr;
};

// Envelope validation is shared by host fixture tests and firmware requests.
bool validateEnvelope(const JSON& json);
enum class Command { info, ping, text, clear, pixel, line, rect, brightness, imuStart, imuStop, memory, battery, unknown };
struct Request {
  std::string id, text, color;
  Command command = Command::unknown;
  int x = 0, y = 0, x2 = 0, y2 = 0, width = 0, height = 0, value = 0, hz = 10;
  bool filled = false;
};
enum class RequestResult { valid, invalidPayload, unsupported, malformed };
RequestResult decodeRequest(const JSON& json, Request& request);
std::string response(const std::string& id, const std::string& payload = "{}");
std::string errorResponse(const std::string& id, const char* code, const char* message);

struct OutgoingFrame {
  std::array<uint8_t, kMaxFrame> bytes{};
  uint16_t size = 0, offset = 0;
  bool imu = false;
};
// Only the Arduino loop owns this queue. A partially sent frame is never evicted.
class OutputQueue {
 public:
  bool push(const std::string& json, bool imu);
  void reset() { count_ = 0; }
  void removeUnsentIMU();
  size_t size() const { return count_; }
  OutgoingFrame* front() { return count_ ? &frames_[0] : nullptr; }
  void pop();
 private:
  std::array<OutgoingFrame, kQueueLimit> frames_{};
  size_t count_ = 0;
};
}  // namespace pocketlab
