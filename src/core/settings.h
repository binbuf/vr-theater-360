#pragma once

#include <map>
#include <string>
#include <vector>

namespace vrplayer {

using DisplayProfile = std::map<std::string, double>;
using DisplayProfiles = std::map<std::string, DisplayProfile>;
bool valid_display_profile(const DisplayProfile& profile);

struct PlayerSettings {
    int version = 1;
    double volume_percent = 100.0;
    bool muted = false;
    bool loop = true;
    bool auto_pause_on_presence_loss = true;
    std::string last_folder;
    std::vector<std::string> recents;
    std::vector<std::string> favorite_folders;
    std::vector<std::string> favorite_media;
    DisplayProfiles display_profiles;
};

std::string serialize_settings(const PlayerSettings& settings);
PlayerSettings parse_settings(const std::string& text, bool* ok = nullptr);

}  // namespace vrplayer
