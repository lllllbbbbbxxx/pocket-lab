#include "LabProtocol.h"
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>

namespace pocketlab {
namespace {
int hex(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
bool unicode(const char* p, uint32_t& result) {
  result = 0;
  for (int i = 0; i < 4; ++i) { int v = hex(p[i]); if (v < 0) return false; result = (result << 4) | v; }
  return true;
}
void appendCodepoint(std::string& out, uint32_t c) {
  if (c < 0x80) out += char(c);
  else if (c < 0x800) { out += char(0xC0 | (c >> 6)); out += char(0x80 | (c & 63)); }
  else if (c < 0x10000) { out += char(0xE0 | (c >> 12)); out += char(0x80 | ((c >> 6) & 63)); out += char(0x80 | (c & 63)); }
  else { out += char(0xF0 | (c >> 18)); out += char(0x80 | ((c >> 12) & 63)); out += char(0x80 | ((c >> 6) & 63)); out += char(0x80 | (c & 63)); }
}
bool printableID(const std::string& id) {
  if (id.empty() || id.size() > 64) return false;
  for (unsigned char c : id) if (c > 126 || c < 32) return false;
  return true;
}
bool colorValid(const std::string& s) { return s == "white" || s == "red" || s == "green" || s == "blue" || s == "yellow"; }
bool integerField(const JSON& j, int object, const char* name, int minimum, int maximum, int& out) {
  int64_t n;
  if (!j.integer(j.field(object, name), n) || n < minimum || n > maximum) return false;
  out = int(n); return true;
}
}

bool validUTF8(const char* data, size_t size) {
  for (size_t i = 0; i < size;) {
    uint8_t a = uint8_t(data[i++]);
    if (a < 0x80) continue;
    unsigned count; uint32_t c, minimum;
    if (a >= 0xC2 && a <= 0xDF) { count = 1; c = a & 31; minimum = 0x80; }
    else if (a >= 0xE0 && a <= 0xEF) { count = 2; c = a & 15; minimum = 0x800; }
    else if (a >= 0xF0 && a <= 0xF4) { count = 3; c = a & 7; minimum = 0x10000; }
    else return false;
    if (i + count > size) return false;
    while (count--) { uint8_t b = uint8_t(data[i++]); if ((b & 0xC0) != 0x80) return false; c = (c << 6) | (b & 63); }
    if (c < minimum || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) return false;
  }
  return true;
}

std::string quote(const std::string& value) {
  static const char* digits = "0123456789abcdef";
  std::string out = "\"";
  for (unsigned char c : value) {
    if (c == '"' || c == '\\') { out += '\\'; out += char(c); }
    else if (c < 32) { out += "\\u00"; out += digits[c >> 4]; out += digits[c & 15]; }
    else out += char(c);
  }
  out += '"'; return out;
}
bool encodeFrame(const std::string& json, std::array<uint8_t, kMaxFrame>& out, uint16_t& size) {
  if (json.empty() || json.size() > kMaxJSON || !validUTF8(json.data(), json.size())) return false;
  out[0] = uint8_t(json.size() >> 8); out[1] = uint8_t(json.size());
  std::memcpy(out.data() + 2, json.data(), json.size()); size = uint16_t(json.size() + 2); return true;
}
bool JSON::white() { while (pos_ < size_ && (data_[pos_] == ' ' || data_[pos_] == '\n' || data_[pos_] == '\r' || data_[pos_] == '\t')) ++pos_; return pos_ < size_; }
int JSON::token(Kind kind, size_t start) {
  if (count_ == int(tokens_.size())) return fail("json_token_limit");
  int i = count_++; tokens_[i] = {kind, uint16_t(start), 0, 0}; return i;
}
int JSON::stringToken() {
  int t = token(Kind::string, ++pos_); if (t < 0) return -1;
  while (pos_ < size_) {
    unsigned char c = data_[pos_++];
    if (c == '"') { tokens_[t].end = uint16_t(pos_ - 1); tokens_[t].next = uint16_t(count_); return t; }
    if (c < 32) return fail("json_control_character");
    if (c != '\\') continue;
    if (pos_ >= size_) return fail("json_escape");
    char e = data_[pos_++];
    if (e == '"' || e == '\\' || e == '/' || e == 'b' || e == 'f' || e == 'n' || e == 'r' || e == 't') continue;
    uint32_t cp;
    if (e != 'u' || pos_ + 4 > size_ || !unicode(data_ + pos_, cp)) return fail("json_escape");
    pos_ += 4;
    if (cp >= 0xDC00 && cp <= 0xDFFF) return fail("json_surrogate");
    if (cp >= 0xD800 && cp <= 0xDBFF) {
      uint32_t low;
      if (pos_ + 6 > size_ || data_[pos_] != '\\' || data_[pos_ + 1] != 'u' || !unicode(data_ + pos_ + 2, low) || low < 0xDC00 || low > 0xDFFF) return fail("json_surrogate");
      pos_ += 6;
    }
  }
  return fail("json_unclosed_string");
}
int JSON::value(unsigned depth) {
  if (depth > 12 || !white()) return fail("json_depth_or_eof");
  const char c = data_[pos_];
  if (c == '"') return stringToken();
  if (c == '{' || c == '[') {
    const bool object = c == '{'; const char close = object ? '}' : ']';
    int t = token(object ? Kind::object : Kind::array, pos_++); if (t < 0) return -1;
    if (!white()) return fail("json_unclosed_container");
    if (data_[pos_] == close) { ++pos_; tokens_[t].end = uint16_t(pos_); tokens_[t].next = uint16_t(count_); return t; }
    while (true) {
      if (object) {
        if (!white() || data_[pos_] != '"') return fail("json_object_key");
        int key = stringToken(); if (key < 0) return -1;
        std::string name; string(key, name);
        for (int prev = t + 1; prev < key; prev = tokens_[prev + 1].next) {
          std::string other; string(prev, other); if (name == other) return fail("json_duplicate_key");
        }
        if (!white() || data_[pos_++] != ':') return fail("json_colon");
      }
      if (value(depth + 1) < 0 || !white()) return -1;
      if (data_[pos_] == close) { ++pos_; break; }
      if (data_[pos_++] != ',') return fail("json_comma");
    }
    tokens_[t].end = uint16_t(pos_); tokens_[t].next = uint16_t(count_); return t;
  }
  if (c == 't' || c == 'f' || c == 'n') {
    const char* literal = c == 't' ? "true" : c == 'f' ? "false" : "null";
    const size_t n = std::strlen(literal);
    if (pos_ + n > size_ || std::memcmp(data_ + pos_, literal, n)) return fail("json_literal");
    int t = token(c == 'n' ? Kind::nullValue : Kind::boolean, pos_); if (t < 0) return -1;
    pos_ += n; tokens_[t].end = uint16_t(pos_); tokens_[t].next = uint16_t(count_); return t;
  }
  size_t start = pos_;
  if (data_[pos_] == '-') ++pos_;
  if (pos_ >= size_) return fail("json_number");
  if (data_[pos_] == '0') ++pos_;
  else {
    if (data_[pos_] < '1' || data_[pos_] > '9') return fail("json_number");
    while (pos_ < size_ && data_[pos_] >= '0' && data_[pos_] <= '9') ++pos_;
  }
  if (pos_ < size_ && data_[pos_] == '.') {
    size_t digits = ++pos_;
    while (pos_ < size_ && data_[pos_] >= '0' && data_[pos_] <= '9') ++pos_;
    if (pos_ == digits) return fail("json_fraction");
  }
  if (pos_ < size_ && (data_[pos_] == 'e' || data_[pos_] == 'E')) {
    ++pos_; if (pos_ < size_ && (data_[pos_] == '+' || data_[pos_] == '-')) ++pos_;
    size_t digits = pos_;
    while (pos_ < size_ && data_[pos_] >= '0' && data_[pos_] <= '9') ++pos_;
    if (pos_ == digits) return fail("json_exponent");
  }
  int t = token(Kind::number, start); if (t < 0) return -1;
  tokens_[t].end = uint16_t(pos_); tokens_[t].next = uint16_t(count_);
  double finite; if (!number(t, finite)) return fail("json_nonfinite_number");
  return t;
}
bool JSON::parse(const char* data, size_t size) {
  data_ = data; size_ = size; pos_ = 0; count_ = 0; error_ = nullptr;
  if (!size || size > kMaxJSON || !validUTF8(data, size)) { fail("invalid_utf8_or_size"); return false; }
  if (value(0) < 0) return false;
  white(); if (pos_ != size_) { fail("json_trailing_bytes"); return false; }
  return true;
}
bool JSON::string(int t, std::string& result) const {
  if (kind(t) != Kind::string) return false;
  result.clear();
  for (size_t i = tokens_[t].start; i < tokens_[t].end;) {
    char c = data_[i++]; if (c != '\\') { result += c; continue; }
    char e = data_[i++];
    if (e == 'n') result += '\n'; else if (e == 'r') result += '\r'; else if (e == 't') result += '\t';
    else if (e == 'b') result += '\b'; else if (e == 'f') result += '\f';
    else if (e != 'u') result += e;
    else {
      uint32_t cp; unicode(data_ + i, cp); i += 4;
      if (cp >= 0xD800 && cp <= 0xDBFF) { uint32_t low; unicode(data_ + i + 2, low); i += 6; cp = 0x10000 + ((cp - 0xD800) << 10) + low - 0xDC00; }
      appendCodepoint(result, cp);
    }
  }
  return true;
}
bool JSON::equals(int t, const char* value) const { std::string s; return string(t, s) && s == value; }
int JSON::field(int object, const char* key) const {
  if (kind(object) != Kind::object) return -1;
  for (int t = object + 1; t < tokens_[object].next; t = tokens_[t + 1].next) if (equals(t, key)) return t + 1;
  return -1;
}
bool JSON::number(int t, double& result) const {
  if (kind(t) != Kind::number) return false;
  std::string s(data_ + tokens_[t].start, tokens_[t].end - tokens_[t].start); char* end;
  result = std::strtod(s.c_str(), &end); return end == s.c_str() + s.size() && std::isfinite(result);
}
bool JSON::integer(int t, int64_t& result) const {
  double n;
  if (!number(t, n) || std::floor(n) != n || n <= double(std::numeric_limits<int64_t>::min()) || n >= double(std::numeric_limits<int64_t>::max())) return false;
  result = int64_t(n); return true;
}
bool JSON::boolean(int t, bool& result) const { if (kind(t) != Kind::boolean) return false; result = data_[tokens_[t].start] == 't'; return true; }
bool JSON::emptyObject(int t) const { return kind(t) == Kind::object && tokens_[t].next == t + 1; }

bool validateEnvelope(const JSON& j) {
  if (j.kind(0) != JSON::Kind::object) return false;
  int64_t version; if (!j.integer(j.field(0, "v"), version) || version != 1) return false;
  if (j.kind(j.field(0, "payload")) != JSON::Kind::object) return false;
  std::string type; if (!j.string(j.field(0, "type"), type)) return false;
  if (type == "request" || type == "response") {
    std::string id; if (!j.string(j.field(0, "id"), id) || !printableID(id)) return false;
    if (type == "request") { std::string cmd; return j.string(j.field(0, "command"), cmd) && !cmd.empty() && cmd.size() <= 64; }
    bool ok; if (!j.boolean(j.field(0, "ok"), ok)) return false;
    if (ok) return true;
    int error = j.field(0, "error"); std::string code, message;
    return j.string(j.field(error, "code"), code) && !code.empty() && j.string(j.field(error, "message"), message);
  }
  if (type == "event") {
    int64_t seq, ms; std::string event;
    return j.string(j.field(0, "event"), event) && !event.empty() && j.integer(j.field(0, "seq"), seq) && seq >= 0 && seq <= UINT32_MAX && j.integer(j.field(0, "device_ms"), ms) && ms >= 0 && ms <= UINT32_MAX;
  }
  return false;
}
RequestResult decodeRequest(const JSON& j, Request& r) {
  if (!validateEnvelope(j) || !j.equals(j.field(0, "type"), "request")) return RequestResult::malformed;
  r = Request{}; j.string(j.field(0, "id"), r.id);
  std::string command; j.string(j.field(0, "command"), command);
  struct Mapping { const char* name; Command command; };
  static const Mapping mapping[] = {{"device.info", Command::info}, {"ping", Command::ping}, {"display.text", Command::text}, {"display.clear", Command::clear}, {"display.pixel", Command::pixel}, {"display.line", Command::line}, {"display.rect", Command::rect}, {"display.brightness", Command::brightness}, {"imu.start", Command::imuStart}, {"imu.stop", Command::imuStop}, {"device.memory", Command::memory}, {"device.battery", Command::battery}};
  for (auto m : mapping) if (command == m.name) { r.command = m.command; break; }
  if (r.command == Command::unknown) return RequestResult::unsupported;
  int p = j.field(0, "payload"); bool valid = true;
  switch (r.command) {
    case Command::text:
      valid = j.string(j.field(p, "text"), r.text) && !r.text.empty() && r.text.size() <= 160 && j.string(j.field(p, "color"), r.color) && colorValid(r.color);
      for (unsigned char c : r.text) if ((c < 32 && c != '\n') || c > 126) valid = false;
      break;
    case Command::pixel: case Command::line: case Command::rect:
      valid = integerField(j, p, "x", 0, 239, r.x) && integerField(j, p, "y", 0, 134, r.y) && j.string(j.field(p, "color"), r.color) && colorValid(r.color);
      if (r.command == Command::line) valid = valid && integerField(j, p, "x2", 0, 239, r.x2) && integerField(j, p, "y2", 0, 134, r.y2);
      if (r.command == Command::rect) valid = valid && integerField(j, p, "width", 1, 240 - r.x, r.width) && integerField(j, p, "height", 1, 135 - r.y, r.height) && j.boolean(j.field(p, "filled"), r.filled);
      break;
    case Command::brightness: valid = integerField(j, p, "value", 0, 255, r.value); break;
    case Command::imuStart: valid = integerField(j, p, "hz", 1, 20, r.hz); break;
    default: valid = j.emptyObject(p); break;
  }
  return valid ? RequestResult::valid : RequestResult::invalidPayload;
}
std::string response(const std::string& id, const std::string& payload) { return "{\"v\":1,\"type\":\"response\",\"id\":" + quote(id) + ",\"ok\":true,\"payload\":" + payload + "}"; }
std::string errorResponse(const std::string& id, const char* code, const char* message) { return "{\"v\":1,\"type\":\"response\",\"id\":" + quote(id) + ",\"ok\":false,\"error\":{\"code\":" + quote(code) + ",\"message\":" + quote(message) + "},\"payload\":{}}"; }
bool OutputQueue::push(const std::string& json, bool imu) {
  if (count_ == frames_.size()) return false;
  auto& frame = frames_[count_];
  if (!encodeFrame(json, frame.bytes, frame.size)) return false;
  frame.offset = 0; frame.imu = imu; ++count_; return true;
}
void OutputQueue::pop() { if (!count_) return; for (size_t i = 1; i < count_; ++i) frames_[i - 1] = frames_[i]; --count_; }
void OutputQueue::removeUnsentIMU() {
  size_t remaining = 0;
  for (size_t i = 0; i < count_; ++i) if (!frames_[i].imu || frames_[i].offset) frames_[remaining++] = frames_[i];
  count_ = remaining;
}
}  // namespace pocketlab
