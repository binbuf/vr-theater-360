#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace vrplayer {

enum class MediaKind : int {
    None = 0,
    Video = 1,
    Image = 2,
};

enum PauseReason : std::uint32_t {
    kPauseNone = 0,
    kPauseUser = 1u << 0,
    kPausePresence = 1u << 1,
    kPauseLoading = 1u << 2,
    kPauseError = 1u << 3,
    kPauseEnded = 1u << 4,
};

enum class PlaybackPhase : int {
    Idle = 0,
    Loading = 1,
    Playing = 2,
    Paused = 3,
    Ended = 4,
    Error = 5,
    Image = 6,
};

enum class CommandType : int {
    Load = 0,
    Play = 1,
    Pause = 2,
    Seek = 3,
    RefreshFrame = 4,
    CancelRefresh = 5,
    SetAudio = 6,
};

struct BackendCommand {
    CommandType type = CommandType::Load;
    std::uint64_t generation = 0;
    std::uint64_t serial = 0;
    double value = 0.0;
    double value2 = 0.0;
    bool flag = false;
    std::string text;
};

struct HoldStep {
    double elapsed = 0.0;
    double seconds = 30.0;
};

struct PlaybackConfig {
    double tap_seconds = 30.0;
    double hold_delay_seconds = 0.4;
    double hold_interval_seconds = 0.5;
    std::array<HoldStep, 4> hold_steps{{
        {0.0, 30.0},
        {1.0, 60.0},
        {2.0, 120.0},
        {4.0, 300.0},
    }};
    double coalesce_seconds = 0.12;

    // Accelerated continuous scrub, retained from the existing player.
    double scrub_hold_delay = 0.35;
    double scrub_base_rate = 10.0;
    double scrub_acceleration = 1.5;
    double scrub_max_rate = 600.0;
    double scrub_seek_step = 1.0;
};

struct PlaybackSnapshot {
    MediaKind kind = MediaKind::None;
    bool has_item = false;
    bool loaded = false;
    bool desired_playing = false;
    bool should_play = false;
    bool transport_playing = false;
    bool awaiting_play_gesture = false;
    bool seeking = false;
    bool refresh_active = false;
    bool present = true;
    bool loop = true;
    bool muted = false;
    bool auto_pause_on_presence_loss = true;
    std::uint32_t pause_reasons = 0;
    PlaybackPhase phase = PlaybackPhase::Idle;
    std::uint64_t generation = 0;
    double position = 0.0;
    double duration = 0.0;
    double seek_target = 0.0;
    double volume_percent = 100.0;
    double gain_db = 0.0;
    std::string error;
};

class PlayerCore {
public:
    explicit PlayerCore(PlaybackConfig config = {});

    // Commands.
    void open_media(const std::string& path, MediaKind kind, bool loop, bool present);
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

    // Observations from the active backend. Stale generations are ignored.
    void observe_load_completed(std::uint64_t generation, bool ok, double duration,
                                const std::string& error = {});
    void observe_play_confirmed(std::uint64_t generation);
    void observe_play_rejected(std::uint64_t generation, const std::string& reason = {});
    void observe_transport_stopped(std::uint64_t generation);
    void observe_position(double position);
    void observe_refreshed(std::uint64_t generation, std::uint64_t serial, double target);
    void observe_ended(std::uint64_t generation);
    void observe_error(std::uint64_t generation, const std::string& message);

    PlaybackSnapshot snapshot() const;
    bool has_commands() const { return !commands_.empty(); }
    const std::vector<BackendCommand>& pending_commands() const { return commands_; }
    void clear_commands() { commands_.clear(); }
    std::vector<BackendCommand> drain_commands();

    static double quantize_percent(double percent);
    static double gain_db_for_percent(double percent);

private:
    bool should_play() const;
    bool can_refresh() const;
    bool eligible_without_gesture() const;
    void emit_play_if_eligible();
    void emit_pause();
    void emit_audio();
    void emit_seek_request(double target, bool force);
    void emit_refresh_if_needed(bool force);
    void cancel_refresh();
    void flush_seek(bool force);
    void begin_seek_interaction();
    void queue_seek_target(double target);
    void end_seek_interaction();
    void perform_restart();
    double hold_step_for(double held_since_first_repeat) const;
    void update_phase();

    PlaybackConfig config_;

    MediaKind kind_ = MediaKind::None;
    std::string path_;
    std::uint64_t generation_ = 0;
    bool has_item_ = false;
    bool loaded_ = false;
    bool desired_ = false;
    std::uint32_t reasons_ = kPauseNone;
    bool transport_playing_ = false;
    bool play_requested_ = false;
    bool awaiting_gesture_ = false;
    bool restart_pending_ = false;
    bool present_ = true;
    bool loop_ = true;
    bool muted_ = false;
    bool auto_pause_ = true;
    std::uint64_t refresh_serial_ = 0;
    std::string error_;

    double position_ = 0.0;
    double duration_ = 0.0;
    double volume_percent_ = 100.0;
    double last_nonzero_percent_ = 100.0;
    double pending_volume_delta_ = 0.0;

    // Seek/scrub interaction state.
    bool seek_interaction_ = false;
    double seek_target_ = 0.0;
    bool seek_pending_ = false;
    // A queued target cannot be acknowledged by samples from the preceding seek.
    bool seek_dispatched_ = false;
    double seek_emit_timer_ = 1000.0;

    bool refresh_active_ = false;
    double refresh_emitted_target_ = -1.0;

    bool hold_pending_ = false;
    int hold_dir_ = 0;
    double hold_elapsed_ = 0.0;
    double hold_next_repeat_ = 0.0;
    bool hold_has_stepped_ = false;

    int scrub_dir_ = 0;
    double scrub_hold_elapsed_ = 0.0;
    double scrub_accum_ = 0.0;

    std::vector<BackendCommand> commands_;
};

}  // namespace vrplayer
