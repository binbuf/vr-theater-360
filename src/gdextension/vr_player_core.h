#pragma once

#include "home_core.h"
#include "player_core.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

class VRPlayerCore : public RefCounted {
    GDCLASS(VRPlayerCore, RefCounted)

    vrplayer::PlayerCore core_;

protected:
    static void _bind_methods();

public:
    VRPlayerCore() = default;

    void open_media(const String& path, int kind, bool loop, bool present);
    void observe_load_completed(int64_t generation, bool ok, double duration, const String& error = String());
    void observe_play_confirmed(int64_t generation);
    void observe_play_rejected(int64_t generation, const String& reason = String());
    void observe_transport_stopped(int64_t generation);
    void observe_position(double position);
    void observe_refreshed(int64_t generation, int64_t serial, double target);
    void observe_ended(int64_t generation);
    void observe_error(int64_t generation, const String& message);
    void toggle_play_pause();
    void retry();
    void request_play_from_gesture();
    void set_presence(bool present);
    void press_seek(int direction);
    void release_seek();
    void seek_tap(int direction);
    void begin_scrub_interaction();
    void scrub_to(double target);
    void end_scrub_interaction();
    void seek_to(double target);
    void scrub_update(int direction, double delta_seconds, double strength = 1.0);
    void advance(double delta_seconds);
    void set_volume_percent(double percent);
    void adjust_volume_percent(double delta_percent);
    void toggle_mute();
    void set_muted(bool muted);
    void set_loop(bool loop);
    void set_auto_pause_on_presence_loss(bool enabled);
    double gain_db_for_percent(double percent) const;

    Dictionary get_snapshot() const;
    bool has_commands() const;
    Array drain_commands();
};

class VRHomeCore : public RefCounted {
    GDCLASS(VRHomeCore, RefCounted)

    vrplayer::HomeCore core_;

protected:
    static void _bind_methods();

public:
    VRHomeCore() = default;

    void configure(const PackedVector3Array& screens, int initial_room);
    void select_room(int index);
    void observe_room_loaded(int64_t serial, int room, bool ok);
    Vector2 fit_screen(int room, double per_eye_aspect, double zoom, double screen_distance) const;
    double sky_yaw_for_camera_yaw(double camera_yaw) const;
    bool resets_zoom_on_room_change() const;
    Dictionary get_snapshot() const;
    Array drain_commands();
};

class VRMediaCore : public RefCounted {
    GDCLASS(VRMediaCore, RefCounted)

protected:
    static void _bind_methods();

public:
    VRMediaCore() = default;

    Array desktop_locations() const;
    Dictionary detect_format(const String& name, const PackedByteArray& sample, int w, int h,
                             const String& metadata) const;
    String photo_tags(const PackedByteArray& header) const;
    Dictionary get_capabilities(const String& preset) const;
    Array filter_entries(const Array& entries, const String& preset, bool include_hidden = false) const;
    PackedStringArray build_playlist(const Array& entries, const String& preset) const;
    int playlist_index_of(const PackedStringArray& playlist, const String& path) const;
    PackedStringArray validate_recents(const PackedStringArray& recents,
                                       const PackedStringArray& existing_paths) const;
    PackedStringArray add_recent(const PackedStringArray& recents, const String& path,
                                 int max_count = 12) const;
    int classify_path(const String& path, const String& preset) const;
    int choose_input_profile(const Dictionary& capabilities) const;
    Dictionary default_settings() const;
    String serialize_settings(const Dictionary& settings) const;
    Dictionary parse_settings(const String& text) const;
};

}  // namespace godot
