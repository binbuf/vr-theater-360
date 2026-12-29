#include "vr_player_core.h"
#include "desktop_locations.h"

#include "input_policy.h"
#include "media_core.h"
#include "settings.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

#include <string>
#include <vector>

namespace godot {
namespace {
std::string to_std(const String& value) {
    return std::string(value.utf8().get_data());
}

std::vector<std::string> to_std_list(const PackedStringArray& values) {
    std::vector<std::string> out;
    out.reserve(static_cast<std::size_t>(values.size()));
    for (int i = 0; i < values.size(); ++i) {
        out.push_back(to_std(values[i]));
    }
    return out;
}

PackedStringArray to_packed(const std::vector<std::string>& values) {
    PackedStringArray out;
    for (const std::string& value : values) {
        out.push_back(String::utf8(value.c_str()));
    }
    return out;
}

vrplayer::MediaEntry entry_from_dict(const Dictionary& dict) {
    vrplayer::MediaEntry entry;
    if (dict.has("name")) {
        entry.name = to_std(String(dict["name"]));
    }
    if (dict.has("path")) {
        entry.path = to_std(String(dict["path"]));
    }
    entry.is_dir = dict.has("is_dir") ? bool(dict["is_dir"]) : false;
    entry.hidden = dict.has("hidden") ? bool(dict["hidden"]) : false;
    return entry;
}

Dictionary dict_from_entry(const vrplayer::MediaEntry& entry) {
    Dictionary out;
    out["name"] = String::utf8(entry.name.c_str());
    out["path"] = String::utf8(entry.path.c_str());
    out["is_dir"] = entry.is_dir;
    out["hidden"] = entry.hidden;
    return out;
}

Dictionary settings_to_dict(const vrplayer::PlayerSettings& settings, bool valid = true) {
    Dictionary out;
    out["valid"] = valid;
    out["version"] = settings.version;
    out["volume_percent"] = settings.volume_percent;
    out["muted"] = settings.muted;
    out["loop"] = settings.loop;
    out["auto_pause_on_presence_loss"] = settings.auto_pause_on_presence_loss;
    out["last_folder"] = String::utf8(settings.last_folder.c_str());
    out["recents"] = to_packed(settings.recents);
    out["favorite_folders"] = to_packed(settings.favorite_folders);
    out["favorite_media"] = to_packed(settings.favorite_media);
    Dictionary profiles;
    for (const auto& [path, profile] : settings.display_profiles) {
        Dictionary values;
        for (const auto& [key, value] : profile) values[String::utf8(key.c_str())] = value;
        profiles[String::utf8(path.c_str())] = values;
    }
    out["display_profiles"] = profiles;
    return out;
}

vrplayer::PlayerSettings settings_from_dict(const Dictionary& dict) {
    vrplayer::PlayerSettings settings;
    if (dict.has("version")) {
        settings.version = static_cast<int>(dict["version"]);
    }
    if (dict.has("volume_percent")) {
        settings.volume_percent = static_cast<double>(dict["volume_percent"]);
    }
    if (dict.has("muted")) {
        settings.muted = bool(dict["muted"]);
    }
    if (dict.has("loop")) {
        settings.loop = bool(dict["loop"]);
    }
    if (dict.has("auto_pause_on_presence_loss")) {
        settings.auto_pause_on_presence_loss = bool(dict["auto_pause_on_presence_loss"]);
    }
    if (dict.has("last_folder")) {
        settings.last_folder = to_std(String(dict["last_folder"]));
    }
    if (dict.has("recents")) {
        settings.recents = to_std_list(PackedStringArray(dict["recents"]));
    }
    if (dict.has("favorite_folders")) {
        settings.favorite_folders = to_std_list(PackedStringArray(dict["favorite_folders"]));
    }
    if (dict.has("favorite_media")) {
        settings.favorite_media = to_std_list(PackedStringArray(dict["favorite_media"]));
    }
    if (dict.has("display_profiles")) {
        const Dictionary profiles = dict["display_profiles"];
        const Array paths = profiles.keys();
        for (int i = 0; i < paths.size(); ++i) {
            const Dictionary values = profiles[paths[i]];
            const Array keys = values.keys();
            auto& profile = settings.display_profiles[to_std(String(paths[i]))];
            for (int k = 0; k < keys.size(); ++k)
                profile[to_std(String(keys[k]))] = static_cast<double>(values[keys[k]]);
        }
    }
    return settings;
}
}  // namespace

void VRPlayerCore::_bind_methods() {
    ClassDB::bind_method(D_METHOD("open_media", "path", "kind", "loop", "present"), &VRPlayerCore::open_media);
    ClassDB::bind_method(D_METHOD("observe_load_completed", "generation", "ok", "duration", "error"),
                         &VRPlayerCore::observe_load_completed, DEFVAL(String()));
    ClassDB::bind_method(D_METHOD("observe_play_confirmed", "generation"), &VRPlayerCore::observe_play_confirmed);
    ClassDB::bind_method(D_METHOD("observe_play_rejected", "generation", "reason"),
                         &VRPlayerCore::observe_play_rejected, DEFVAL(String()));
    ClassDB::bind_method(D_METHOD("observe_transport_stopped", "generation"),
                         &VRPlayerCore::observe_transport_stopped);
    ClassDB::bind_method(D_METHOD("observe_position", "position"), &VRPlayerCore::observe_position);
    ClassDB::bind_method(D_METHOD("observe_refreshed", "generation", "serial", "target"),
                         &VRPlayerCore::observe_refreshed);
    ClassDB::bind_method(D_METHOD("observe_ended", "generation"), &VRPlayerCore::observe_ended);
    ClassDB::bind_method(D_METHOD("observe_error", "generation", "message"), &VRPlayerCore::observe_error);
    ClassDB::bind_method(D_METHOD("toggle_play_pause"), &VRPlayerCore::toggle_play_pause);
    ClassDB::bind_method(D_METHOD("retry"), &VRPlayerCore::retry);
    ClassDB::bind_method(D_METHOD("request_play_from_gesture"), &VRPlayerCore::request_play_from_gesture);
    ClassDB::bind_method(D_METHOD("set_presence", "present"), &VRPlayerCore::set_presence);
    ClassDB::bind_method(D_METHOD("press_seek", "direction"), &VRPlayerCore::press_seek);
    ClassDB::bind_method(D_METHOD("release_seek"), &VRPlayerCore::release_seek);
    ClassDB::bind_method(D_METHOD("seek_tap", "direction"), &VRPlayerCore::seek_tap);
    ClassDB::bind_method(D_METHOD("begin_scrub_interaction"), &VRPlayerCore::begin_scrub_interaction);
    ClassDB::bind_method(D_METHOD("scrub_to", "target"), &VRPlayerCore::scrub_to);
    ClassDB::bind_method(D_METHOD("end_scrub_interaction"), &VRPlayerCore::end_scrub_interaction);
    ClassDB::bind_method(D_METHOD("seek_to", "target"), &VRPlayerCore::seek_to);
    ClassDB::bind_method(D_METHOD("scrub_update", "direction", "delta_seconds", "strength"),
                         &VRPlayerCore::scrub_update, DEFVAL(1.0));
    ClassDB::bind_method(D_METHOD("advance", "delta_seconds"), &VRPlayerCore::advance);
    ClassDB::bind_method(D_METHOD("set_volume_percent", "percent"), &VRPlayerCore::set_volume_percent);
    ClassDB::bind_method(D_METHOD("adjust_volume_percent", "delta_percent"), &VRPlayerCore::adjust_volume_percent);
    ClassDB::bind_method(D_METHOD("toggle_mute"), &VRPlayerCore::toggle_mute);
    ClassDB::bind_method(D_METHOD("set_muted", "muted"), &VRPlayerCore::set_muted);
    ClassDB::bind_method(D_METHOD("set_loop", "loop"), &VRPlayerCore::set_loop);
    ClassDB::bind_method(D_METHOD("set_auto_pause_on_presence_loss", "enabled"),
                         &VRPlayerCore::set_auto_pause_on_presence_loss);
    ClassDB::bind_method(D_METHOD("gain_db_for_percent", "percent"), &VRPlayerCore::gain_db_for_percent);
    ClassDB::bind_method(D_METHOD("get_snapshot"), &VRPlayerCore::get_snapshot);
    ClassDB::bind_method(D_METHOD("has_commands"), &VRPlayerCore::has_commands);
    ClassDB::bind_method(D_METHOD("drain_commands"), &VRPlayerCore::drain_commands);
}

void VRPlayerCore::open_media(const String& path, int kind, bool loop, bool present) {
    core_.open_media(to_std(path), static_cast<vrplayer::MediaKind>(kind), loop, present);
}

void VRPlayerCore::observe_load_completed(int64_t generation, bool ok, double duration, const String& error) {
    core_.observe_load_completed(static_cast<std::uint64_t>(generation), ok, duration, to_std(error));
}

void VRPlayerCore::observe_play_confirmed(int64_t generation) {
    core_.observe_play_confirmed(static_cast<std::uint64_t>(generation));
}

void VRPlayerCore::observe_play_rejected(int64_t generation, const String& reason) {
    core_.observe_play_rejected(static_cast<std::uint64_t>(generation), to_std(reason));
}

void VRPlayerCore::observe_transport_stopped(int64_t generation) {
    core_.observe_transport_stopped(static_cast<std::uint64_t>(generation));
}

void VRPlayerCore::observe_position(double position) {
    core_.observe_position(position);
}

void VRPlayerCore::observe_refreshed(int64_t generation, int64_t serial, double target) {
    core_.observe_refreshed(static_cast<std::uint64_t>(generation), static_cast<std::uint64_t>(serial), target);
}

void VRPlayerCore::observe_ended(int64_t generation) {
    core_.observe_ended(static_cast<std::uint64_t>(generation));
}

void VRPlayerCore::observe_error(int64_t generation, const String& message) {
    core_.observe_error(static_cast<std::uint64_t>(generation), to_std(message));
}

void VRPlayerCore::toggle_play_pause() {
    core_.toggle_play_pause();
}

void VRPlayerCore::retry() {
    core_.retry();
}

void VRPlayerCore::request_play_from_gesture() {
    core_.request_play_from_gesture();
}

void VRPlayerCore::set_presence(bool present) {
    core_.set_presence(present);
}

void VRPlayerCore::press_seek(int direction) {
    core_.press_seek(direction);
}

void VRPlayerCore::release_seek() {
    core_.release_seek();
}

void VRPlayerCore::seek_tap(int direction) {
    core_.seek_tap(direction);
}

void VRPlayerCore::begin_scrub_interaction() {
    core_.begin_scrub_interaction();
}

void VRPlayerCore::scrub_to(double target) {
    core_.scrub_to(target);
}

void VRPlayerCore::end_scrub_interaction() {
    core_.end_scrub_interaction();
}

void VRPlayerCore::seek_to(double target) {
    core_.seek_to(target);
}

void VRPlayerCore::scrub_update(int direction, double delta_seconds, double strength) {
    core_.scrub_update(direction, delta_seconds, strength);
}

void VRPlayerCore::advance(double delta_seconds) {
    core_.advance(delta_seconds);
}

void VRPlayerCore::set_volume_percent(double percent) {
    core_.set_volume_percent(percent);
}

void VRPlayerCore::adjust_volume_percent(double delta_percent) {
    core_.adjust_volume_percent(delta_percent);
}

void VRPlayerCore::toggle_mute() {
    core_.toggle_mute();
}

void VRPlayerCore::set_muted(bool muted) {
    core_.set_muted(muted);
}

void VRPlayerCore::set_loop(bool loop) {
    core_.set_loop(loop);
}

void VRPlayerCore::set_auto_pause_on_presence_loss(bool enabled) {
    core_.set_auto_pause_on_presence_loss(enabled);
}

double VRPlayerCore::gain_db_for_percent(double percent) const {
    return vrplayer::PlayerCore::gain_db_for_percent(percent);
}

Dictionary VRPlayerCore::get_snapshot() const {
    const vrplayer::PlaybackSnapshot snap = core_.snapshot();
    Dictionary out;
    out["kind"] = static_cast<int>(snap.kind);
    out["has_item"] = snap.has_item;
    out["loaded"] = snap.loaded;
    out["desired_playing"] = snap.desired_playing;
    out["should_play"] = snap.should_play;
    out["transport_playing"] = snap.transport_playing;
    out["awaiting_play_gesture"] = snap.awaiting_play_gesture;
    out["seeking"] = snap.seeking;
    out["refresh_active"] = snap.refresh_active;
    out["present"] = snap.present;
    out["loop"] = snap.loop;
    out["muted"] = snap.muted;
    out["auto_pause_on_presence_loss"] = snap.auto_pause_on_presence_loss;
    out["pause_reasons"] = static_cast<int64_t>(snap.pause_reasons);
    out["phase"] = static_cast<int>(snap.phase);
    out["generation"] = static_cast<int64_t>(snap.generation);
    out["position"] = snap.position;
    out["duration"] = snap.duration;
    out["seek_target"] = snap.seek_target;
    out["volume_percent"] = snap.volume_percent;
    out["gain_db"] = snap.gain_db;
    out["error"] = String::utf8(snap.error.c_str());
    return out;
}

bool VRPlayerCore::has_commands() const {
    return core_.has_commands();
}

Array VRPlayerCore::drain_commands() {
    Array out;
    if (!core_.has_commands()) {
        return out;
    }
    const std::vector<vrplayer::BackendCommand>& commands = core_.pending_commands();
    out.resize(static_cast<int>(commands.size()));
    int index = 0;
    for (const vrplayer::BackendCommand& command : commands) {
        Dictionary item;
        item["type"] = static_cast<int>(command.type);
        item["generation"] = static_cast<int64_t>(command.generation);
        item["serial"] = static_cast<int64_t>(command.serial);
        item["value"] = command.value;
        item["value2"] = command.value2;
        item["flag"] = command.flag;
        item["text"] = String::utf8(command.text.c_str());
        out[index++] = item;
    }
    core_.clear_commands();
    return out;
}

void VRHomeCore::_bind_methods() {
    ClassDB::bind_method(D_METHOD("configure", "screens", "initial_room"), &VRHomeCore::configure);
    ClassDB::bind_method(D_METHOD("select_room", "index"), &VRHomeCore::select_room);
    ClassDB::bind_method(D_METHOD("observe_room_loaded", "serial", "room", "ok"),
                         &VRHomeCore::observe_room_loaded);
    ClassDB::bind_method(D_METHOD("fit_screen", "room", "per_eye_aspect", "zoom", "screen_distance"),
                         &VRHomeCore::fit_screen);
    ClassDB::bind_method(D_METHOD("sky_yaw_for_camera_yaw", "camera_yaw"), &VRHomeCore::sky_yaw_for_camera_yaw);
    ClassDB::bind_method(D_METHOD("resets_zoom_on_room_change"), &VRHomeCore::resets_zoom_on_room_change);
    ClassDB::bind_method(D_METHOD("get_snapshot"), &VRHomeCore::get_snapshot);
    ClassDB::bind_method(D_METHOD("drain_commands"), &VRHomeCore::drain_commands);
}

void VRHomeCore::configure(const PackedVector3Array& screens, int initial_room) {
    std::vector<vrplayer::RoomSpec> rooms;
    rooms.reserve(static_cast<std::size_t>(screens.size()));
    for (int i = 0; i < screens.size(); ++i) {
        const Vector3 screen = screens[i];
        vrplayer::RoomSpec spec;
        spec.width = screen.x;
        spec.height = screen.y;
        spec.distance = screen.z;
        rooms.push_back(spec);
    }
    core_.configure(std::move(rooms), initial_room);
}

void VRHomeCore::select_room(int index) {
    core_.request_room(index);
}

void VRHomeCore::observe_room_loaded(int64_t serial, int room, bool ok) {
    core_.observe_room_loaded(static_cast<std::uint64_t>(serial), room, ok);
}

Vector2 VRHomeCore::fit_screen(int room, double per_eye_aspect, double zoom, double screen_distance) const {
    const vrplayer::ScreenFit fit = core_.fit_screen(room, per_eye_aspect, zoom, screen_distance);
    return Vector2(static_cast<real_t>(fit.width_scale), static_cast<real_t>(fit.height_scale));
}

double VRHomeCore::sky_yaw_for_camera_yaw(double camera_yaw) const {
    return vrplayer::HomeCore::sky_yaw_for_camera_yaw(camera_yaw);
}

bool VRHomeCore::resets_zoom_on_room_change() const {
    return vrplayer::HomeCore::resets_zoom_on_room_change();
}

Dictionary VRHomeCore::get_snapshot() const {
    const vrplayer::HomeSnapshot snap = core_.snapshot();
    Dictionary out;
    out["current_room"] = snap.current_room;
    out["requested_room"] = snap.requested_room;
    out["loading_room"] = snap.loading_room;
    out["load_serial"] = static_cast<int64_t>(snap.load_serial);
    out["pending"] = snap.pending;
    return out;
}

Array VRHomeCore::drain_commands() {
    Array out;
    for (const vrplayer::HomeCommand& command : core_.drain_commands()) {
        Dictionary item;
        item["type"] = static_cast<int>(command.type);
        item["serial"] = static_cast<int64_t>(command.serial);
        item["room"] = command.room;
        out.push_back(item);
    }
    return out;
}

String VRMediaCore::photo_tags(const PackedByteArray& header) const {
    return String::utf8(vrplayer::photo_tags({header.ptr(), static_cast<std::size_t>(header.size())}).c_str());
}

Dictionary VRMediaCore::detect_format(const String& name, const PackedByteArray& sample, int w, int h, const String& metadata) const {
    const auto format = vrplayer::detect_format(to_std(name),
        {sample.ptr(), static_cast<std::size_t>(sample.size())}, w, h, to_std(metadata));
    Dictionary out;
    out["projection"] = format.projection;
    out["fov"] = format.fov;
    out["cube_layout"] = format.cube_layout;
    out["layout"] = format.layout;
    out["stereo"] = format.stereo;
    out["complete_hints"] = format.complete_hints;
    out["half_resolution"] = format.half_resolution;
    out["informative"] = format.informative;
    out["swap"] = format.swap;
    return out;
}

void VRMediaCore::_bind_methods() {
    ClassDB::bind_method(D_METHOD("desktop_locations"), &VRMediaCore::desktop_locations);
    ClassDB::bind_method(D_METHOD("detect_format", "name", "sample", "w", "h", "metadata"), &VRMediaCore::detect_format, DEFVAL(String()));
    ClassDB::bind_method(D_METHOD("photo_tags", "header"), &VRMediaCore::photo_tags);
    ClassDB::bind_method(D_METHOD("get_capabilities", "preset"), &VRMediaCore::get_capabilities);
    ClassDB::bind_method(D_METHOD("filter_entries", "entries", "preset", "include_hidden"),
                         &VRMediaCore::filter_entries, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("build_playlist", "entries", "preset"), &VRMediaCore::build_playlist);
    ClassDB::bind_method(D_METHOD("playlist_index_of", "playlist", "path"), &VRMediaCore::playlist_index_of);
    ClassDB::bind_method(D_METHOD("validate_recents", "recents", "existing_paths"),
                         &VRMediaCore::validate_recents);
    ClassDB::bind_method(D_METHOD("add_recent", "recents", "path", "max_count"), &VRMediaCore::add_recent,
                         DEFVAL(12));
    ClassDB::bind_method(D_METHOD("classify_path", "path", "preset"), &VRMediaCore::classify_path);
    ClassDB::bind_method(D_METHOD("choose_input_profile", "capabilities"), &VRMediaCore::choose_input_profile);
    ClassDB::bind_method(D_METHOD("default_settings"), &VRMediaCore::default_settings);
    ClassDB::bind_method(D_METHOD("serialize_settings", "settings"), &VRMediaCore::serialize_settings);
    ClassDB::bind_method(D_METHOD("parse_settings", "text"), &VRMediaCore::parse_settings);
}

Array VRMediaCore::desktop_locations() const {
    vrplayer::DesktopLocations locations;
    locations.collect();
    return locations.entries;
}

Dictionary VRMediaCore::get_capabilities(const String& preset) const {
    const vrplayer::MediaCapabilities caps = vrplayer::capabilities_for_preset(to_std(preset));
    Dictionary out;
    out["video_exts"] = to_packed(caps.video_exts);
    out["image_exts"] = to_packed(caps.image_exts);
    out["camera_exts"] = to_packed(caps.camera_exts);
    return out;
}

Array VRMediaCore::filter_entries(const Array& entries, const String& preset, bool include_hidden) const {
    std::vector<vrplayer::MediaEntry> input;
    input.reserve(static_cast<std::size_t>(entries.size()));
    for (int i = 0; i < entries.size(); ++i) {
        if (entries[i].get_type() == Variant::DICTIONARY) {
            input.push_back(entry_from_dict(Dictionary(entries[i])));
        }
    }
    const std::vector<vrplayer::MediaEntry> filtered = vrplayer::filter_entries(
        input, vrplayer::capabilities_for_preset(to_std(preset)), include_hidden);
    Array out;
    for (const vrplayer::MediaEntry& entry : filtered) {
        out.push_back(dict_from_entry(entry));
    }
    return out;
}

PackedStringArray VRMediaCore::build_playlist(const Array& entries, const String& preset) const {
    std::vector<vrplayer::MediaEntry> input;
    input.reserve(static_cast<std::size_t>(entries.size()));
    for (int i = 0; i < entries.size(); ++i) {
        if (entries[i].get_type() == Variant::DICTIONARY) {
            input.push_back(entry_from_dict(Dictionary(entries[i])));
        }
    }
    return to_packed(vrplayer::build_playlist(input, vrplayer::capabilities_for_preset(to_std(preset))));
}

int VRMediaCore::playlist_index_of(const PackedStringArray& playlist, const String& path) const {
    return vrplayer::playlist_index_of(to_std_list(playlist), to_std(path));
}

PackedStringArray VRMediaCore::validate_recents(const PackedStringArray& recents,
                                                const PackedStringArray& existing_paths) const {
    return to_packed(vrplayer::validate_recents(to_std_list(recents), to_std_list(existing_paths)));
}

PackedStringArray VRMediaCore::add_recent(const PackedStringArray& recents, const String& path,
                                          int max_count) const {
    return to_packed(vrplayer::add_recent(to_std_list(recents), to_std(path),
                                          static_cast<std::size_t>(max_count > 0 ? max_count : 0)));
}

int VRMediaCore::classify_path(const String& path, const String& preset) const {
    return static_cast<int>(vrplayer::classify_path(to_std(path), vrplayer::capabilities_for_preset(to_std(preset))));
}

int VRMediaCore::choose_input_profile(const Dictionary& capabilities) const {
    vrplayer::InputCapabilities caps;
    caps.controllers = capabilities.has("controllers") ? bool(capabilities["controllers"]) : false;
    caps.hands = capabilities.has("hands") ? bool(capabilities["hands"]) : false;
    caps.keyboard = capabilities.has("keyboard") ? bool(capabilities["keyboard"]) : false;
    caps.mouse = capabilities.has("mouse") ? bool(capabilities["mouse"]) : false;
    caps.gamepad = capabilities.has("gamepad") ? bool(capabilities["gamepad"]) : false;
    caps.touch = capabilities.has("touch") ? bool(capabilities["touch"]) : false;
    caps.gaze = capabilities.has("gaze") ? bool(capabilities["gaze"]) : false;
    caps.in_vr = capabilities.has("in_vr") ? bool(capabilities["in_vr"]) : false;
    return static_cast<int>(vrplayer::choose_input_profile(caps));
}

Dictionary VRMediaCore::default_settings() const {
    return settings_to_dict(vrplayer::PlayerSettings());
}

String VRMediaCore::serialize_settings(const Dictionary& settings) const {
    return String::utf8(vrplayer::serialize_settings(settings_from_dict(settings)).c_str());
}

Dictionary VRMediaCore::parse_settings(const String& text) const {
    bool ok = false;
    const vrplayer::PlayerSettings settings = vrplayer::parse_settings(to_std(text), &ok);
    return settings_to_dict(settings, ok);
}

}  // namespace godot
