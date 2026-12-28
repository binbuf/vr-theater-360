#include "home_core.h"

#include <algorithm>
#include <cmath>

namespace vrplayer {

void HomeCore::configure(std::vector<RoomSpec> rooms, int initial_room) {
    rooms_ = std::move(rooms);
    current_room_ = rooms_.empty() ? -1 : std::clamp(initial_room, -1, static_cast<int>(rooms_.size()) - 1);
    requested_room_ = current_room_;
    loading_room_ = -1;
    load_serial_ = 0;
    commands_.clear();
}

void HomeCore::start_load(int index) {
    loading_room_ = index;
    ++load_serial_;
    HomeCommand command;
    command.type = HomeCommandType::LoadRoom;
    command.serial = load_serial_;
    command.room = index;
    commands_.push_back(command);
}

void HomeCore::request_room(int index) {
    if (index < 0 || index >= static_cast<int>(rooms_.size())) {
        return;
    }
    requested_room_ = index;
    if (loading_room_ != -1) {
        // A decode is in progress. It will apply only if it still matches the
        // latest request; otherwise the latest request starts next.
        return;
    }
    if (index == current_room_) {
        return;
    }
    start_load(index);
}

void HomeCore::observe_room_loaded(std::uint64_t serial, int index, bool ok) {
    if (serial != load_serial_ || index != loading_room_) {
        return;
    }
    loading_room_ = -1;
    if (ok) {
        current_room_ = index;
        if (requested_room_ != current_room_) {
            start_load(requested_room_);
        }
        return;
    }
    // Keep the current room if loading fails. If a newer request arrived while
    // this load was in flight, try that one; otherwise stop at current.
    if (requested_room_ != index && requested_room_ != current_room_) {
        start_load(requested_room_);
    } else {
        requested_room_ = current_room_;
    }
}

ScreenFit HomeCore::fit_screen(int room, double per_eye_aspect, double zoom, double screen_distance) const {
    ScreenFit fit;
    if (room < 0 || room >= static_cast<int>(rooms_.size())) {
        return fit;
    }
    const RoomSpec& spec = rooms_[static_cast<std::size_t>(room)];
    if (spec.distance <= 0.0 || spec.width <= 0.0) {
        return fit;
    }
    const double safe_aspect = std::max(0.01, per_eye_aspect);
    const double safe_zoom = std::max(0.01, zoom);
    const double width = screen_distance * spec.width / spec.distance * safe_zoom;
    const double height = std::min(width / safe_aspect, width * 9.0 / 16.0);
    fit.height_scale = height;
    fit.width_scale = height * safe_aspect;
    fit.effective_aspect = safe_aspect;
    return fit;
}

double HomeCore::sky_yaw_for_camera_yaw(double camera_yaw) {
    // Godot places the panorama seam at -Z; Blender renders forward at U = 0.5.
    return camera_yaw + 3.14159265358979323846;
}

bool HomeCore::resets_zoom_on_room_change() {
    return true;
}

HomeSnapshot HomeCore::snapshot() const {
    HomeSnapshot snap;
    snap.current_room = current_room_;
    snap.requested_room = requested_room_;
    snap.loading_room = loading_room_;
    snap.load_serial = load_serial_;
    snap.pending = loading_room_ != -1 || requested_room_ != current_room_;
    return snap;
}

std::vector<HomeCommand> HomeCore::drain_commands() {
    std::vector<HomeCommand> out = commands_;
    commands_.clear();
    return out;
}

}  // namespace vrplayer
