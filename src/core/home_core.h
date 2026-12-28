#pragma once

#include <cstdint>
#include <vector>

namespace vrplayer {

struct RoomSpec {
    double width = 5.6;
    double height = 0.68;
    double distance = 4.9;
};

enum class HomeCommandType : int {
    LoadRoom = 0,
};

struct HomeCommand {
    HomeCommandType type = HomeCommandType::LoadRoom;
    std::uint64_t serial = 0;
    int room = -1;
};

struct HomeSnapshot {
    int current_room = -1;
    int requested_room = -1;
    int loading_room = -1;
    std::uint64_t load_serial = 0;
    bool pending = false;
};

struct ScreenFit {
    double width_scale = 0.0;
    double height_scale = 0.0;
    double effective_aspect = 16.0 / 9.0;
};

class HomeCore {
public:
    HomeCore() = default;

    void configure(std::vector<RoomSpec> rooms, int initial_room = 0);
    void request_room(int index);
    void observe_room_loaded(std::uint64_t serial, int index, bool ok);

    ScreenFit fit_screen(int room, double per_eye_aspect, double zoom, double screen_distance) const;
    static double sky_yaw_for_camera_yaw(double camera_yaw);
    static bool resets_zoom_on_room_change();

    HomeSnapshot snapshot() const;
    bool has_commands() const { return !commands_.empty(); }
    const std::vector<HomeCommand>& pending_commands() const { return commands_; }
    void clear_commands() { commands_.clear(); }
    std::vector<HomeCommand> drain_commands();

private:
    void start_load(int index);

    std::vector<RoomSpec> rooms_;
    int current_room_ = -1;
    int requested_room_ = -1;
    int loading_room_ = -1;
    std::uint64_t load_serial_ = 0;
    std::vector<HomeCommand> commands_;
};

}  // namespace vrplayer
