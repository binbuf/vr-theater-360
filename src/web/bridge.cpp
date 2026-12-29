#include "camera.h"
#include "home_core.h"
#include "input_policy.h"
#include "media_core.h"
#include "player_core.h"
#include "settings.h"

#include <emscripten/bind.h>
#include <emscripten/val.h>

#include <string>
#include <vector>

using namespace emscripten;
using namespace vrplayer;

namespace {

val string_array_to_val(const std::vector<std::string>& values) {
    val out = val::array();
    for (std::size_t i = 0; i < values.size(); ++i) {
        out.set(i, val(values[i]));
    }
    return out;
}

std::vector<std::string> val_to_string_array(const val& values) {
    std::vector<std::string> out;
    if (values.isUndefined() || values.isNull()) {
        return out;
    }
    const unsigned int length = values["length"].as<unsigned int>();
    out.reserve(length);
    for (unsigned int i = 0; i < length; ++i) {
        out.push_back(values[i].as<std::string>());
    }
    return out;
}

std::vector<MediaEntry> val_to_entries(const val& entries) {
    std::vector<MediaEntry> out;
    if (entries.isUndefined() || entries.isNull()) {
        return out;
    }
    const unsigned int length = entries["length"].as<unsigned int>();
    out.reserve(length);
    for (unsigned int i = 0; i < length; ++i) {
        const val item = entries[i];
        MediaEntry entry;
        if (!item["name"].isUndefined()) {
            entry.name = item["name"].as<std::string>();
        }
        if (!item["path"].isUndefined()) {
            entry.path = item["path"].as<std::string>();
        }
        if (!item["is_dir"].isUndefined()) {
            entry.is_dir = item["is_dir"].as<bool>();
        }
        if (!item["hidden"].isUndefined()) {
            entry.hidden = item["hidden"].as<bool>();
        }
        out.push_back(std::move(entry));
    }
    return out;
}

val entries_to_val(const std::vector<MediaEntry>& entries) {
    val out = val::array();
    for (std::size_t i = 0; i < entries.size(); ++i) {
        val item = val::object();
        item.set("name", val(entries[i].name));
        item.set("path", val(entries[i].path));
        item.set("is_dir", val(entries[i].is_dir));
        item.set("hidden", val(entries[i].hidden));
        out.set(i, item);
    }
    return out;
}

val settings_to_val(const PlayerSettings& settings, bool valid) {
    val out = val::object();
    out.set("valid", val(valid));
    out.set("version", val(settings.version));
    out.set("volume_percent", val(settings.volume_percent));
    out.set("muted", val(settings.muted));
    out.set("loop", val(settings.loop));
    out.set("auto_pause_on_presence_loss", val(settings.auto_pause_on_presence_loss));
    out.set("last_folder", val(settings.last_folder));
    out.set("recents", string_array_to_val(settings.recents));
    out.set("favorite_folders", string_array_to_val(settings.favorite_folders));
    out.set("favorite_media", string_array_to_val(settings.favorite_media));
    val profiles = val::object();
    for (const auto& [path, profile] : settings.display_profiles) {
        val values = val::object();
        for (const auto& [key, value] : profile) values.set(key, value);
        profiles.set(path, values);
    }
    out.set("display_profiles", profiles);
    return out;
}

PlayerSettings val_to_settings(const val& dict) {
    PlayerSettings settings;
    if (!dict["version"].isUndefined()) {
        settings.version = dict["version"].as<int>();
    }
    if (!dict["volume_percent"].isUndefined()) {
        settings.volume_percent = dict["volume_percent"].as<double>();
    }
    if (!dict["muted"].isUndefined()) {
        settings.muted = dict["muted"].as<bool>();
    }
    if (!dict["loop"].isUndefined()) {
        settings.loop = dict["loop"].as<bool>();
    }
    if (!dict["auto_pause_on_presence_loss"].isUndefined()) {
        settings.auto_pause_on_presence_loss = dict["auto_pause_on_presence_loss"].as<bool>();
    }
    if (!dict["last_folder"].isUndefined()) {
        settings.last_folder = dict["last_folder"].as<std::string>();
    }
    if (!dict["recents"].isUndefined()) {
        settings.recents = val_to_string_array(dict["recents"]);
    }
    if (!dict["favorite_folders"].isUndefined()) {
        settings.favorite_folders = val_to_string_array(dict["favorite_folders"]);
    }
    if (!dict["favorite_media"].isUndefined()) {
        settings.favorite_media = val_to_string_array(dict["favorite_media"]);
    }
    const val profiles = dict["display_profiles"];
    if (!profiles.isUndefined() && !profiles.isNull()) {
        const auto keys = [](const val& obj) {
            return val_to_string_array(val::global("Object").call<val>("keys", obj));
        };
        for (const auto& path : keys(profiles)) {
            const val values = profiles[path];
            for (const auto& key : keys(values)) settings.display_profiles[path][key] = values[key].as<double>();
        }
    }
    return settings;
}

class PlayerBridge {
public:
    void open_media(std::string path, int kind, bool loop, bool present) {
        core_.open_media(path, static_cast<MediaKind>(kind), loop, present);
    }
    void observe_load_completed(double generation, bool ok, double duration, std::string error) {
        core_.observe_load_completed(static_cast<std::uint64_t>(generation), ok, duration, error);
    }
    void observe_play_confirmed(double generation) {
        core_.observe_play_confirmed(static_cast<std::uint64_t>(generation));
    }
    void observe_play_rejected(double generation, std::string reason) {
        core_.observe_play_rejected(static_cast<std::uint64_t>(generation), reason);
    }
    void observe_transport_stopped(double generation) {
        core_.observe_transport_stopped(static_cast<std::uint64_t>(generation));
    }
    void observe_position(double position) { core_.observe_position(position); }
    void observe_refreshed(double generation, double serial, double target) {
        core_.observe_refreshed(static_cast<std::uint64_t>(generation), static_cast<std::uint64_t>(serial), target);
    }
    void observe_ended(double generation) { core_.observe_ended(static_cast<std::uint64_t>(generation)); }
    void observe_error(double generation, std::string message) {
        core_.observe_error(static_cast<std::uint64_t>(generation), message);
    }
    void toggle_play_pause() { core_.toggle_play_pause(); }
    void retry() { core_.retry(); }
    void request_play_from_gesture() { core_.request_play_from_gesture(); }
    void set_presence(bool present) { core_.set_presence(present); }
    void press_seek(int direction) { core_.press_seek(direction); }
    void release_seek() { core_.release_seek(); }
    void seek_tap(int direction) { core_.seek_tap(direction); }
    void begin_scrub_interaction() { core_.begin_scrub_interaction(); }
    void scrub_to(double target) { core_.scrub_to(target); }
    void end_scrub_interaction() { core_.end_scrub_interaction(); }
    void seek_to(double target) { core_.seek_to(target); }
    void scrub_update(int direction, double delta_seconds, double strength) {
        core_.scrub_update(direction, delta_seconds, strength);
    }
    void advance(double delta_seconds) { core_.advance(delta_seconds); }
    void set_volume_percent(double percent) { core_.set_volume_percent(percent); }
    void adjust_volume_percent(double delta) { core_.adjust_volume_percent(delta); }
    void toggle_mute() { core_.toggle_mute(); }
    void set_muted(bool muted) { core_.set_muted(muted); }
    void set_loop(bool loop) { core_.set_loop(loop); }
    void set_auto_pause_on_presence_loss(bool enabled) { core_.set_auto_pause_on_presence_loss(enabled); }

    val snapshot() const {
        const PlaybackSnapshot snap = core_.snapshot();
        val out = val::object();
        out.set("kind", val(static_cast<int>(snap.kind)));
        out.set("has_item", val(snap.has_item));
        out.set("loaded", val(snap.loaded));
        out.set("desired_playing", val(snap.desired_playing));
        out.set("should_play", val(snap.should_play));
        out.set("transport_playing", val(snap.transport_playing));
        out.set("awaiting_play_gesture", val(snap.awaiting_play_gesture));
        out.set("seeking", val(snap.seeking));
        out.set("refresh_active", val(snap.refresh_active));
        out.set("present", val(snap.present));
        out.set("loop", val(snap.loop));
        out.set("muted", val(snap.muted));
        out.set("auto_pause_on_presence_loss", val(snap.auto_pause_on_presence_loss));
        out.set("pause_reasons", val(static_cast<double>(snap.pause_reasons)));
        out.set("phase", val(static_cast<int>(snap.phase)));
        out.set("generation", val(static_cast<double>(snap.generation)));
        out.set("position", val(snap.position));
        out.set("duration", val(snap.duration));
        out.set("seek_target", val(snap.seek_target));
        out.set("volume_percent", val(snap.volume_percent));
        out.set("gain_db", val(snap.gain_db));
        out.set("error", val(snap.error));
        return out;
    }

    bool has_commands() const { return core_.has_commands(); }

    val drain_commands() {
        val out = val::array();
        if (!core_.has_commands()) {
            return out;
        }
        std::size_t index = 0;
        for (const BackendCommand& command : core_.pending_commands()) {
            val item = val::object();
            item.set("type", val(static_cast<int>(command.type)));
            item.set("generation", val(static_cast<double>(command.generation)));
            item.set("serial", val(static_cast<double>(command.serial)));
            item.set("value", val(command.value));
            item.set("value2", val(command.value2));
            item.set("flag", val(command.flag));
            item.set("text", val(command.text));
            out.set(index++, item);
        }
        core_.clear_commands();
        return out;
    }

private:
    PlayerCore core_;
};

class HomeBridge {
public:
    void configure(const val& screens, int initial_room) {
        std::vector<RoomSpec> rooms;
        if (!screens.isUndefined() && !screens.isNull()) {
            const unsigned int length = screens["length"].as<unsigned int>();
            rooms.reserve(length);
            for (unsigned int i = 0; i < length; ++i) {
                const val item = screens[i];
                RoomSpec spec;
                spec.width = item[0].as<double>();
                spec.height = item[1].as<double>();
                spec.distance = item[2].as<double>();
                rooms.push_back(spec);
            }
        }
        core_.configure(std::move(rooms), initial_room);
    }
    void select_room(int index) { core_.request_room(index); }
    void observe_room_loaded(double serial, int room, bool ok) {
        core_.observe_room_loaded(static_cast<std::uint64_t>(serial), room, ok);
    }
    val fit_screen(int room, double per_eye_aspect, double zoom, double screen_distance) const {
        const ScreenFit fit = core_.fit_screen(room, per_eye_aspect, zoom, screen_distance);
        val out = val::object();
        out.set("width", val(fit.width_scale));
        out.set("height", val(fit.height_scale));
        return out;
    }
    double sky_yaw_for_camera_yaw(double camera_yaw) const {
        return HomeCore::sky_yaw_for_camera_yaw(camera_yaw);
    }
    bool resets_zoom_on_room_change() const { return HomeCore::resets_zoom_on_room_change(); }
    val snapshot() const {
        const HomeSnapshot snap = core_.snapshot();
        val out = val::object();
        out.set("current_room", val(snap.current_room));
        out.set("requested_room", val(snap.requested_room));
        out.set("loading_room", val(snap.loading_room));
        out.set("load_serial", val(static_cast<double>(snap.load_serial)));
        out.set("pending", val(snap.pending));
        return out;
    }
    val drain_commands() {
        val out = val::array();
        std::size_t index = 0;
        for (const HomeCommand& command : core_.drain_commands()) {
            val item = val::object();
            item.set("type", val(static_cast<int>(command.type)));
            item.set("serial", val(static_cast<double>(command.serial)));
            item.set("room", val(command.room));
            out.set(index++, item);
        }
        return out;
    }

private:
    HomeCore core_;
};

std::string media_photo_tags(const val& header) {
    const auto bytes = convertJSArrayToNumberVector<std::uint8_t>(header);
    return photo_tags(bytes);
}

// HTMLVideoElement doesn't expose spherical side data. Inspect the first
// video sample entry of a bounded ISO BMFF movie box. Metadata is optional.
std::string media_video_tags(const val& input) {
    using namespace vrplayer::camera;
    const auto bytes = convertJSArrayToNumberVector<std::uint8_t>(input);
    Bytes movie(bytes);
    try {
        while (!movie.empty()) {
            auto track = box(movie,"trak");
            const auto media = child(track,"mdia");
            const auto handler = child(media,"hdlr");
            if (handler.size()<12 || be(handler,8)!=0x76696465) continue; // vide
            const auto table = child(child(media,"minf"),"stbl");
            const auto desc = child(table,"stsd");
            if (desc.size()<94 || !be(desc,4)) break;
            const auto size = be(desc,8);
            if (size<86 || size>desc.size()-8) break;
            const auto entry = desc.subspan(94,size-86);
            const auto stereo = child(entry,"st3d");
            const auto projection = child(child(entry,"sv3d"),"proj");
            const auto equi = child(projection,"equi");
            const auto cube = child(projection,"cbmp");
            std::string tags;
            if (equi.size()>=20 && !be(equi,4) && !be(equi,8)) {
                const auto left = be(equi,12), right = be(equi,16);
                if (!left && !right) tags = "_360";
                if (left==0x40000000 && right==left) tags = "_180";
            } else if (cube.size()>=12 && !be(cube,4) && !be(cube,8)) {
                tags = "_cubemap";
            }
            if (stereo.size()>=5) {
                if (stereo[4]==0) tags += "_mono";
                if (stereo[4]==1) tags += "_TB";
                if (stereo[4]==2) tags += "_LR";
            }
            if (!tags.empty()) return tags;
            break;
        }
    } catch (const std::exception&) {
        // Unrecognized box layout. The browser can still decode the video.
    }
    return photo_tags(bytes);
}

val media_detect_format(const std::string& name, const val& sample, int w, int h, const std::string& tags) {
    const auto pixels = convertJSArrayToNumberVector<std::uint8_t>(sample);
    const auto format = detect_format(name, pixels, w, h, tags);
    val out = val::object();
    out.set("projection", format.projection);
    out.set("fov", format.fov);
    out.set("cube_layout", format.cube_layout);
    out.set("layout", format.layout);
    out.set("stereo", format.stereo);
    out.set("complete_hints", format.complete_hints);
    out.set("half_resolution", format.half_resolution);
    out.set("informative", format.informative);
    out.set("swap", format.swap);
    return out;
}

val media_capabilities(const std::string& preset) {
    const MediaCapabilities caps = capabilities_for_preset(preset);
    val out = val::object();
    out.set("video_exts", string_array_to_val(caps.video_exts));
    out.set("image_exts", string_array_to_val(caps.image_exts));
    out.set("camera_exts", string_array_to_val(caps.camera_exts));
    return out;
}

val media_filter_entries(const val& entries, const std::string& preset, bool include_hidden) {
    return entries_to_val(filter_entries(val_to_entries(entries), capabilities_for_preset(preset), include_hidden));
}

val media_build_playlist(const val& entries, const std::string& preset) {
    return string_array_to_val(build_playlist(val_to_entries(entries), capabilities_for_preset(preset)));
}

int media_playlist_index_of(const val& playlist, const std::string& path) {
    return playlist_index_of(val_to_string_array(playlist), path);
}

val media_validate_recents(const val& recents, const val& existing) {
    return string_array_to_val(validate_recents(val_to_string_array(recents), val_to_string_array(existing)));
}

val media_add_recent(const val& recents, const std::string& path, int max_count) {
    return string_array_to_val(add_recent(val_to_string_array(recents), path, static_cast<std::size_t>(max_count > 0 ? max_count : 0)));
}

int media_classify_path(const std::string& path, const std::string& preset) {
    return static_cast<int>(classify_path(path, capabilities_for_preset(preset)));
}

int media_choose_input_profile(const val& caps) {
    InputCapabilities input;
    input.controllers = !caps["controllers"].isUndefined() && caps["controllers"].as<bool>();
    input.hands = !caps["hands"].isUndefined() && caps["hands"].as<bool>();
    input.keyboard = !caps["keyboard"].isUndefined() && caps["keyboard"].as<bool>();
    input.mouse = !caps["mouse"].isUndefined() && caps["mouse"].as<bool>();
    input.gamepad = !caps["gamepad"].isUndefined() && caps["gamepad"].as<bool>();
    input.touch = !caps["touch"].isUndefined() && caps["touch"].as<bool>();
    input.gaze = !caps["gaze"].isUndefined() && caps["gaze"].as<bool>();
    input.in_vr = !caps["in_vr"].isUndefined() && caps["in_vr"].as<bool>();
    return static_cast<int>(choose_input_profile(input));
}

val media_default_settings() {
    return settings_to_val(PlayerSettings(), true);
}

std::string media_serialize_settings(const val& settings) {
    return serialize_settings(val_to_settings(settings));
}

val media_parse_settings(const std::string& text) {
    bool ok = false;
    const PlayerSettings settings = parse_settings(text, &ok);
    return settings_to_val(settings, ok);
}

}  // namespace

EMSCRIPTEN_BINDINGS(vrplayer_core) {
    class_<PlayerBridge>("PlayerBridge")
        .constructor<>()
        .function("open_media", &PlayerBridge::open_media)
        .function("observe_load_completed", &PlayerBridge::observe_load_completed)
        .function("observe_play_confirmed", &PlayerBridge::observe_play_confirmed)
        .function("observe_play_rejected", &PlayerBridge::observe_play_rejected)
        .function("observe_transport_stopped", &PlayerBridge::observe_transport_stopped)
        .function("observe_position", &PlayerBridge::observe_position)
        .function("observe_refreshed", &PlayerBridge::observe_refreshed)
        .function("observe_ended", &PlayerBridge::observe_ended)
        .function("observe_error", &PlayerBridge::observe_error)
        .function("toggle_play_pause", &PlayerBridge::toggle_play_pause)
        .function("retry", &PlayerBridge::retry)
        .function("request_play_from_gesture", &PlayerBridge::request_play_from_gesture)
        .function("set_presence", &PlayerBridge::set_presence)
        .function("press_seek", &PlayerBridge::press_seek)
        .function("release_seek", &PlayerBridge::release_seek)
        .function("seek_tap", &PlayerBridge::seek_tap)
        .function("begin_scrub_interaction", &PlayerBridge::begin_scrub_interaction)
        .function("scrub_to", &PlayerBridge::scrub_to)
        .function("end_scrub_interaction", &PlayerBridge::end_scrub_interaction)
        .function("seek_to", &PlayerBridge::seek_to)
        .function("scrub_update", &PlayerBridge::scrub_update)
        .function("advance", &PlayerBridge::advance)
        .function("set_volume_percent", &PlayerBridge::set_volume_percent)
        .function("adjust_volume_percent", &PlayerBridge::adjust_volume_percent)
        .function("toggle_mute", &PlayerBridge::toggle_mute)
        .function("set_muted", &PlayerBridge::set_muted)
        .function("set_loop", &PlayerBridge::set_loop)
        .function("set_auto_pause_on_presence_loss", &PlayerBridge::set_auto_pause_on_presence_loss)
        .function("snapshot", &PlayerBridge::snapshot)
        .function("has_commands", &PlayerBridge::has_commands)
        .function("drain_commands", &PlayerBridge::drain_commands);

    class_<HomeBridge>("HomeBridge")
        .constructor<>()
        .function("configure", &HomeBridge::configure)
        .function("select_room", &HomeBridge::select_room)
        .function("observe_room_loaded", &HomeBridge::observe_room_loaded)
        .function("fit_screen", &HomeBridge::fit_screen)
        .function("sky_yaw_for_camera_yaw", &HomeBridge::sky_yaw_for_camera_yaw)
        .function("resets_zoom_on_room_change", &HomeBridge::resets_zoom_on_room_change)
        .function("snapshot", &HomeBridge::snapshot)
        .function("drain_commands", &HomeBridge::drain_commands);

    function("cameraIndex", &vrplayer::camera::camera_index);
    function("cameraCalibration", &vrplayer::camera::camera_calibration);
    class_<camera::WebSeam>("WebSeam")
        .constructor<>()
        .function("configure", &camera::WebSeam::configure)
        .function("match", &camera::WebSeam::match);
    function("mediaVideoTags", &media_video_tags);
    function("mediaPhotoTags", &media_photo_tags);
    function("mediaDetectFormat", &media_detect_format);
    function("mediaCapabilities", &media_capabilities);
    function("mediaFilterEntries", &media_filter_entries);
    function("mediaBuildPlaylist", &media_build_playlist);
    function("mediaPlaylistIndexOf", &media_playlist_index_of);
    function("mediaValidateRecents", &media_validate_recents);
    function("mediaAddRecent", &media_add_recent);
    function("mediaClassifyPath", &media_classify_path);
    function("mediaChooseInputProfile", &media_choose_input_profile);
    function("mediaDefaultSettings", &media_default_settings);
    function("mediaSerializeSettings", &media_serialize_settings);
    function("mediaParseSettings", &media_parse_settings);
}
