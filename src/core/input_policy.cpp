#include "input_policy.h"

namespace vrplayer {

InputProfile choose_input_profile(const InputCapabilities& caps) {
    if (caps.in_vr) {
        if (caps.controllers) {
            return InputProfile::Controller;
        }
        if (caps.hands) {
            return InputProfile::Hands;
        }
        if (caps.keyboard || caps.mouse) {
            return InputProfile::KeyboardMouse;
        }
        if (caps.gamepad) {
            return InputProfile::Gamepad;
        }
        // In VR there is no usable touchscreen fallback; gaze is the last
        // first-class interaction profile.
        return InputProfile::Gaze;
    }
    if (caps.keyboard || caps.mouse) {
        return InputProfile::KeyboardMouse;
    }
    if (caps.gamepad) {
        return InputProfile::Gamepad;
    }
    if (caps.touch) {
        return InputProfile::Touch;
    }
    if (caps.controllers) {
        return InputProfile::Controller;
    }
    if (caps.hands) {
        return InputProfile::Hands;
    }
    return InputProfile::None;
}

}  // namespace vrplayer
