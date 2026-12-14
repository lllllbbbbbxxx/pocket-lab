#pragma once
#include <string>

namespace pocketlab {
// M5Unified returns a negative status when the board cannot report a level.
inline std::string batteryPayload(int percent) {
  if (percent < 0 || percent > 100) return {};
  return "{\"percent\":" + std::to_string(percent) + "}";
}
}  // namespace pocketlab
