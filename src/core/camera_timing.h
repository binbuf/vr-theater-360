#pragma once
#include "camera_projection.h"
#include <cstdint>
#include <optional>

namespace vrplayer::camera {
inline bool paired(double first, double second, double fps) {
    return std::abs(first - second) * fps <= 0.5;
}

// A packet's duration may include padding. Address GRAV samples by their
// timestamps, never by stretching the group over the container duration.
class MotionWindow {
    struct Entry { int frame = -100; Ray down{}; };
    std::array<Entry, 384> samples{};

public:
    void put(int frame, Ray down) {
        if (frame >= 0) samples[frame % samples.size()] = {frame, down};
    }
    std::optional<Ray> get(int frame, bool tail) const {
        for (int i = frame; i >= 0 && i >= frame - int(tail); --i) {
            const auto& sample = samples[i % samples.size()];
            if (sample.frame == i) return sample.down;
        }
        return {};
    }
};

inline std::uint16_t p010_code(std::uint16_t planar) {
    return static_cast<std::uint16_t>(planar << 6);
}
}  // namespace vrplayer::camera
