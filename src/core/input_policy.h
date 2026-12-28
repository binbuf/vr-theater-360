#pragma once

namespace vrplayer {

struct InputCapabilities {
    bool controllers = false;
    bool hands = false;
    bool keyboard = false;
    bool mouse = false;
    bool gamepad = false;
    bool touch = false;
    bool gaze = false;
    bool in_vr = false;
};

enum class InputProfile : int {
    None = 0,
    Controller = 1,
    Hands = 2,
    KeyboardMouse = 3,
    Gamepad = 4,
    Touch = 5,
    Gaze = 6,
    Flat = 7,
};

InputProfile choose_input_profile(const InputCapabilities& caps);

}  // namespace vrplayer
