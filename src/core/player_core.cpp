#include "player_core.h"

#include <algorithm>
#include <cmath>

namespace vrplayer {
namespace {
constexpr double kSilenceDb = -80.0;
constexpr double kPositionTolerance = 0.5;

BackendCommand make_command(CommandType type, std::uint64_t generation = 0) {
    BackendCommand command;
    command.type = type;
    command.generation = generation;
    return command;
}

int sign_of(int value) {
    return value > 0 ? 1 : (value < 0 ? -1 : 0);
}
}  // namespace

PlayerCore::PlayerCore(PlaybackConfig config) : config_(config) {
    position_ = 0.0;
    seek_target_ = 0.0;
}

double PlayerCore::quantize_percent(double percent) {
    if (!std::isfinite(percent)) {
        return 0.0;
    }
    percent = std::clamp(percent, 0.0, 100.0);
    return std::round(percent / 5.0) * 5.0;
}

double PlayerCore::gain_db_for_percent(double percent) {
    percent = std::clamp(percent, 0.0, 100.0);
    if (percent <= 0.0) {
        return kSilenceDb;
    }
    const double db = 40.0 * std::log10(percent / 100.0);
    return std::clamp(db, kSilenceDb, 0.0);
}

bool PlayerCore::eligible_without_gesture() const {
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return false;
    }
    if (!desired_) {
        return false;
    }
    if ((reasons_ & (kPauseUser | kPausePresence | kPauseLoading | kPauseError | kPauseEnded)) != 0) {
        return false;
    }
    return true;
}

bool PlayerCore::should_play() const {
    return eligible_without_gesture() && !awaiting_gesture_ && !restart_pending_;
}

bool PlayerCore::can_refresh() const {
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return false;
    }
    if (!present_) {
        return false;
    }
    if ((reasons_ & (kPauseLoading | kPauseError | kPauseEnded)) != 0) {
        return false;
    }
    // Refresh is for a paused or gesture-blocked video, not for active transport.
    return !should_play() && !transport_playing_ && !play_requested_;
}

void PlayerCore::emit_play_if_eligible() {
    if (!should_play() || play_requested_ || transport_playing_) {
        return;
    }
    // Resuming transport cancels any paused-refresh transaction. A pending
    // seek target is sent as a normal seek before Play so the decoder cannot
    // acknowledge the old refresh and pause the newly resumed transport.
    if (refresh_active_) {
        cancel_refresh();
    }
    if (seek_pending_) {
        emit_seek_request(seek_target_, true);
    }
    BackendCommand command = make_command(CommandType::Play, generation_);
    commands_.push_back(command);
    play_requested_ = true;
}

void PlayerCore::emit_pause() {
    if (!transport_playing_ && !play_requested_) {
        return;
    }
    BackendCommand command = make_command(CommandType::Pause, generation_);
    commands_.push_back(command);
    transport_playing_ = false;
    play_requested_ = false;
}

void PlayerCore::emit_audio() {
    BackendCommand command = make_command(CommandType::SetAudio, generation_);
    command.value = gain_db_for_percent(volume_percent_);
    command.value2 = volume_percent_;
    command.flag = muted_;
    commands_.push_back(command);
}

void PlayerCore::cancel_refresh() {
    if (!refresh_active_) {
        return;
    }
    BackendCommand command = make_command(CommandType::CancelRefresh, generation_);
    command.serial = refresh_serial_;
    command.value = refresh_emitted_target_;
    commands_.push_back(command);
    refresh_active_ = false;
    refresh_emitted_target_ = -1.0;
}

void PlayerCore::emit_seek_request(double target, bool force) {
    if (!seek_pending_) {
        return;
    }
    if (seek_emit_timer_ < config_.coalesce_seconds && !force) {
        return;
    }
    if (should_play()) {
        if (seek_dispatched_) {
            return;
        }
        seek_dispatched_ = true;
        BackendCommand command = make_command(CommandType::Seek, generation_);
        command.value = target;
        command.serial = ++refresh_serial_;
        commands_.push_back(command);
        seek_emit_timer_ = 0.0;
        return;
    }
    emit_refresh_if_needed(force);
}

void PlayerCore::emit_refresh_if_needed(bool force) {
    if (!seek_pending_ || !can_refresh()) {
        return;
    }
    if (refresh_active_ && std::abs(refresh_emitted_target_ - seek_target_) < 1e-9) {
        return;
    }
    if (seek_emit_timer_ < config_.coalesce_seconds && !force) {
        return;
    }
    BackendCommand command = make_command(CommandType::RefreshFrame, generation_);
    command.serial = ++refresh_serial_;
    command.value = seek_target_;
    commands_.push_back(command);
    seek_dispatched_ = false;
    refresh_active_ = true;
    refresh_emitted_target_ = seek_target_;
    seek_emit_timer_ = 0.0;
}

void PlayerCore::flush_seek(bool force) {
    if (!seek_pending_) {
        return;
    }
    if (should_play()) {
        emit_seek_request(seek_target_, force);
    } else {
        emit_refresh_if_needed(force);
    }
}

void PlayerCore::begin_seek_interaction() {
    if (seek_interaction_) {
        return;
    }
    seek_interaction_ = true;
    if (!seek_pending_) {
        seek_target_ = position_;
        seek_dispatched_ = false;
    }
    // Do not reset seek_emit_timer_ here. The first request after a quiet
    // period is still immediate, while rapid taps/scrubs remain coalesced.
}

void PlayerCore::queue_seek_target(double target) {
    const double upper = duration_ > 0.0 ? duration_ : 0.0;
    target = std::clamp(target, 0.0, upper);
    if (!seek_pending_ || std::abs(target - seek_target_) > 1e-9) {
        seek_dispatched_ = false;
    }
    seek_target_ = target;
    seek_pending_ = true;
    flush_seek(false);
}

void PlayerCore::end_seek_interaction() {
    if (!seek_interaction_) {
        return;
    }
    seek_interaction_ = false;
    if (seek_pending_) {
        flush_seek(true);
    }
}

void PlayerCore::perform_restart() {
    restart_pending_ = false;
    cancel_refresh();
    position_ = 0.0;
    seek_target_ = 0.0;
    seek_pending_ = false;
    seek_dispatched_ = false;
    refresh_active_ = false;
    refresh_emitted_target_ = -1.0;
    BackendCommand command = make_command(CommandType::Seek, generation_);
    command.value = 0.0;
    command.serial = ++refresh_serial_;
    commands_.push_back(command);
    seek_emit_timer_ = 0.0;
    emit_play_if_eligible();
}

double PlayerCore::hold_step_for(double held_since_first_repeat) const {
    double step = config_.tap_seconds;
    for (const HoldStep& hold_step : config_.hold_steps) {
        if (held_since_first_repeat + 1e-9 >= hold_step.elapsed) {
            step = hold_step.seconds;
        }
    }
    return step;
}

void PlayerCore::open_media(const std::string& path, MediaKind kind, bool loop, bool present) {
    ++generation_;
    path_ = path;
    kind_ = kind;
    has_item_ = true;
    loaded_ = false;
    loop_ = loop;
    desired_ = kind == MediaKind::Video;
    transport_playing_ = false;
    play_requested_ = false;
    awaiting_gesture_ = false;
    restart_pending_ = false;
    error_.clear();
    position_ = 0.0;
    duration_ = 0.0;
    seek_target_ = 0.0;
    seek_pending_ = false;
    seek_interaction_ = false;
    seek_dispatched_ = false;
    seek_emit_timer_ = 1000.0;
    refresh_active_ = false;
    refresh_emitted_target_ = -1.0;
    hold_pending_ = false;
    hold_dir_ = 0;
    hold_elapsed_ = 0.0;
    hold_has_stepped_ = false;
    scrub_dir_ = 0;
    scrub_hold_elapsed_ = 0.0;
    scrub_accum_ = 0.0;

    present_ = present;
    reasons_ = kPauseLoading;
    if (!present_ && auto_pause_) {
        reasons_ |= kPausePresence;
    }

    BackendCommand command = make_command(CommandType::Load, generation_);
    command.text = path_;
    command.value = static_cast<double>(static_cast<int>(kind_));
    command.flag = loop_;
    commands_.push_back(command);
}

void PlayerCore::toggle_play_pause() {
    if (kind_ != MediaKind::Video || !has_item_) {
        return;
    }
    if ((reasons_ & kPauseError) != 0) {
        retry();
        return;
    }
    if ((reasons_ & kPauseEnded) != 0) {
        reasons_ &= ~kPauseEnded;
        desired_ = true;
        awaiting_gesture_ = false;
        restart_pending_ = true;
        if ((reasons_ & kPausePresence) == 0) {
            if (!loaded_) {
                reasons_ |= kPauseLoading;
                BackendCommand command = make_command(CommandType::Load, generation_);
                command.text = path_;
                command.value = static_cast<double>(static_cast<int>(kind_));
                command.flag = loop_;
                commands_.push_back(command);
                return;
            }
            perform_restart();
        }
        return;
    }
    if (awaiting_gesture_) {
        request_play_from_gesture();
        return;
    }
    if (desired_) {
        desired_ = false;
        reasons_ |= kPauseUser;
        hold_pending_ = false;
        emit_pause();
        return;
    }
    desired_ = true;
    reasons_ &= ~kPauseUser;
    if (loaded_) {
        emit_play_if_eligible();
    }
}

void PlayerCore::retry() {
    if (kind_ != MediaKind::Video || !has_item_) {
        return;
    }
    ++generation_;
    loaded_ = false;
    desired_ = true;
    error_.clear();
    transport_playing_ = false;
    play_requested_ = false;
    awaiting_gesture_ = false;
    restart_pending_ = false;
    reasons_ &= kPausePresence;
    reasons_ |= kPauseLoading;
    position_ = 0.0;
    duration_ = 0.0;
    seek_target_ = 0.0;
    seek_pending_ = false;
    seek_interaction_ = false;
    seek_dispatched_ = false;
    seek_emit_timer_ = 1000.0;
    refresh_active_ = false;
    refresh_emitted_target_ = -1.0;
    hold_pending_ = false;
    scrub_dir_ = 0;
    BackendCommand command = make_command(CommandType::Load, generation_);
    command.text = path_;
    command.value = static_cast<double>(static_cast<int>(kind_));
    command.flag = loop_;
    commands_.push_back(command);
}

void PlayerCore::request_play_from_gesture() {
    if (kind_ != MediaKind::Video || !has_item_) {
        return;
    }
    awaiting_gesture_ = false;
    if (loaded_ && !restart_pending_) {
        emit_play_if_eligible();
    } else if (!loaded_ && (reasons_ & kPauseLoading) == 0) {
        retry();
    }
}

void PlayerCore::set_presence(bool present) {
    if (present == present_) {
        return;
    }
    present_ = present;
    if (!present) {
        cancel_refresh();
        if (!auto_pause_) {
            // Absence blocks preview decoding, but not opted-in transport.
            return;
        }
        reasons_ |= kPausePresence;
        hold_pending_ = false;
        if (transport_playing_ || play_requested_) {
            emit_pause();
        }
        return;
    }

    reasons_ &= ~kPausePresence;
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return;
    }
    if (restart_pending_ && desired_) {
        if ((reasons_ & (kPauseUser | kPauseLoading | kPauseError)) == 0) {
            perform_restart();
        }
        return;
    }
    if (should_play()) {
        emit_play_if_eligible();
        return;
    }
    // Deferred paused refresh: if the user is paused and a target is pending,
    // present the frame once now that the headset is back.
    if (seek_pending_ && !transport_playing_ && !play_requested_) {
        emit_refresh_if_needed(true);
    }
}

void PlayerCore::press_seek(int direction) {
    direction = sign_of(direction);
    if (direction == 0 || kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return;
    }
    if ((reasons_ & (kPauseLoading | kPauseError)) != 0) {
        return;
    }
    hold_pending_ = true;
    hold_dir_ = direction;
    hold_elapsed_ = 0.0;
    hold_next_repeat_ = config_.hold_delay_seconds;
    hold_has_stepped_ = false;
    begin_seek_interaction();
}

void PlayerCore::release_seek() {
    if (!hold_pending_) {
        return;
    }
    hold_pending_ = false;
    if (!hold_has_stepped_) {
        seek_tap(hold_dir_);
    } else {
        end_seek_interaction();
    }
}

void PlayerCore::seek_tap(int direction) {
    direction = sign_of(direction);
    if (direction == 0 || kind_ != MediaKind::Video || !has_item_ || !loaded_ ||
        (reasons_ & (kPauseLoading | kPauseError | kPauseEnded)) != 0) {
        return;
    }
    begin_seek_interaction();
    queue_seek_target(seek_target_ + direction * config_.tap_seconds);
    seek_interaction_ = false;
}

void PlayerCore::begin_scrub_interaction() {
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return;
    }
    begin_seek_interaction();
}

void PlayerCore::scrub_to(double target) {
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return;
    }
    if ((reasons_ & (kPauseLoading | kPauseError)) != 0) {
        return;
    }
    begin_seek_interaction();
    queue_seek_target(target);
}

void PlayerCore::end_scrub_interaction() {
    end_seek_interaction();
}

void PlayerCore::seek_to(double target) {
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_) {
        return;
    }
    begin_seek_interaction();
    queue_seek_target(target);
    end_seek_interaction();
}

void PlayerCore::scrub_update(int direction, double delta_seconds, double strength) {
    direction = sign_of(direction);
    if (kind_ != MediaKind::Video || !has_item_ || !loaded_ ||
        (reasons_ & (kPauseLoading | kPauseError | kPauseEnded)) != 0) {
        if (direction == 0 && scrub_dir_ != 0) {
            scrub_dir_ = 0;
            scrub_hold_elapsed_ = 0.0;
            scrub_accum_ = 0.0;
            end_seek_interaction();
        }
        return;
    }
    if (direction == 0) {
        if (scrub_dir_ != 0) {
            scrub_dir_ = 0;
            scrub_hold_elapsed_ = 0.0;
            scrub_accum_ = 0.0;
            end_seek_interaction();
        }
        return;
    }
    if (direction != scrub_dir_) {
        scrub_dir_ = direction;
        scrub_hold_elapsed_ = 0.0;
        scrub_accum_ = 0.0;
        begin_seek_interaction();
        queue_seek_target(seek_target_ + direction * config_.tap_seconds);
        return;
    }
    if (delta_seconds <= 0.0) {
        return;
    }
    scrub_hold_elapsed_ += delta_seconds;
    if (scrub_hold_elapsed_ < config_.scrub_hold_delay) {
        return;
    }
    const double held = scrub_hold_elapsed_ - config_.scrub_hold_delay;
    double rate = std::min(
        config_.scrub_base_rate * (1.0 + held * config_.scrub_acceleration),
        config_.scrub_max_rate);
    rate *= std::clamp(strength, 0.25, 1.0);
    scrub_accum_ += rate * delta_seconds * static_cast<double>(direction);
    if (std::abs(scrub_accum_) >= config_.scrub_seek_step) {
        const double steps = std::trunc(std::abs(scrub_accum_) / config_.scrub_seek_step);
        const double delta = std::copysign(steps * config_.scrub_seek_step, scrub_accum_);
        scrub_accum_ -= delta;
        queue_seek_target(seek_target_ + delta);
    }
}

void PlayerCore::advance(double delta_seconds) {
    if (delta_seconds > 0.0) {
        seek_emit_timer_ += delta_seconds;
    }

    if (hold_pending_) {
        hold_elapsed_ += delta_seconds;
        // The first repeat can occur in this advance() call if the delay was crossed.
        int guard = 0;
        while (hold_elapsed_ + 1e-9 >= hold_next_repeat_ && guard++ < 256) {
            const double held_since_first = std::max(0.0, hold_next_repeat_ - config_.hold_delay_seconds);
            const double step = hold_step_for(held_since_first);
            queue_seek_target(seek_target_ + hold_dir_ * step);
            hold_has_stepped_ = true;
            hold_next_repeat_ += config_.hold_interval_seconds;
        }
    }

    if (seek_pending_ && seek_emit_timer_ >= config_.coalesce_seconds) {
        flush_seek(false);
    }
}

void PlayerCore::set_volume_percent(double percent) {
    pending_volume_delta_ = 0.0;
    percent = quantize_percent(percent);
    volume_percent_ = percent;
    if (percent > 0.0) {
        last_nonzero_percent_ = percent;
    }
    emit_audio();
}

void PlayerCore::adjust_volume_percent(double delta_percent) {
    if (!std::isfinite(delta_percent)) {
        return;
    }
    // Joystick/wheel adjustments arrive at frame rate with fractional deltas
    // (for example 0.84% per frame at 72 Hz). Accumulate the fractional part
    // until it crosses a 5% step; quantizing each frame would discard it.
    double raw = volume_percent_ + pending_volume_delta_ + delta_percent;
    if (raw >= 100.0) {
        raw = 100.0;
        pending_volume_delta_ = 0.0;
    } else if (raw <= 0.0) {
        raw = 0.0;
        pending_volume_delta_ = 0.0;
    }
    const double quantized = quantize_percent(raw);
    if (quantized != volume_percent_) {
        volume_percent_ = quantized;
        if (quantized > 0.0) {
            last_nonzero_percent_ = quantized;
        }
        emit_audio();
    }
    pending_volume_delta_ = (raw >= 100.0 || raw <= 0.0) ? 0.0 : raw - quantized;
}

void PlayerCore::toggle_mute() {
    set_muted(!muted_);
}

void PlayerCore::set_muted(bool muted) {
    if (muted_ == muted) {
        return;
    }
    muted_ = muted;
    pending_volume_delta_ = 0.0;
    if (!muted_ && volume_percent_ <= 0.0) {
        volume_percent_ = last_nonzero_percent_ > 0.0 ? last_nonzero_percent_ : 100.0;
    }
    emit_audio();
}

void PlayerCore::set_loop(bool loop) {
    loop_ = loop;
}

void PlayerCore::set_auto_pause_on_presence_loss(bool enabled) {
    if (auto_pause_ == enabled) {
        return;
    }
    auto_pause_ = enabled;
    if (!enabled) {
        reasons_ &= ~kPausePresence;
        if (present_ == false) {
            // User opted out of presence pausing; resume only if otherwise eligible.
            if (loaded_ && restart_pending_ && eligible_without_gesture()) {
                perform_restart();
            } else if (loaded_ && should_play()) {
                emit_play_if_eligible();
            }
        }
    } else if (!present_) {
        reasons_ |= kPausePresence;
        cancel_refresh();
        emit_pause();
    }
}

void PlayerCore::observe_load_completed(std::uint64_t generation, bool ok, double duration,
                                        const std::string& error) {
    if (generation != generation_ || !has_item_) {
        return;
    }
    reasons_ &= ~kPauseLoading;
    if (!ok) {
        reasons_ |= kPauseError;
        desired_ = false;
        loaded_ = false;
        transport_playing_ = false;
        play_requested_ = false;
        awaiting_gesture_ = false;
        cancel_refresh();
        error_ = error.empty() ? "Unable to load media" : error;
        return;
    }
    loaded_ = true;
    duration_ = std::max(0.0, duration);
    position_ = 0.0;
    seek_target_ = 0.0;
    seek_pending_ = false;
    refresh_active_ = false;
    refresh_emitted_target_ = -1.0;
    if (kind_ == MediaKind::Image) {
        desired_ = false;
        return;
    }
    if (restart_pending_ && (reasons_ & kPausePresence) == 0 && desired_) {
        perform_restart();
        return;
    }
    if (should_play()) {
        emit_play_if_eligible();
    }
}

void PlayerCore::observe_play_confirmed(std::uint64_t generation) {
    if (generation != generation_) {
        return;
    }
    if (should_play()) {
        transport_playing_ = true;
        play_requested_ = false;
        awaiting_gesture_ = false;
        return;
    }
    // The request became stale (pause, presence loss, loop restart, etc.).
    if (play_requested_) {
        emit_pause();
    }
}

void PlayerCore::observe_play_rejected(std::uint64_t generation, const std::string& reason) {
    if (generation != generation_) {
        return;
    }
    play_requested_ = false;
    transport_playing_ = false;
    if (eligible_without_gesture()) {
        awaiting_gesture_ = true;
        error_ = reason;
    }
}

void PlayerCore::observe_transport_stopped(std::uint64_t generation) {
    if (generation != generation_) {
        return;
    }
    transport_playing_ = false;
    play_requested_ = false;
}

void PlayerCore::observe_position(double position) {
    if (!std::isfinite(position)) {
        return;
    }
    if (duration_ > 0.0) {
        position = std::clamp(position, 0.0, duration_);
    } else {
        position = std::max(0.0, position);
    }
    position_ = position;
    if (seek_pending_ && seek_dispatched_ && !refresh_active_) {
        // Crossing the target is insufficient when an older seek can arrive late.
        if (std::abs(position - seek_target_) <= kPositionTolerance) {
            seek_pending_ = false;
            seek_dispatched_ = false;
            seek_target_ = position;
        }
    } else if (!seek_pending_ && !seek_interaction_) {
        seek_target_ = position;
    }
}

void PlayerCore::observe_refreshed(std::uint64_t generation, std::uint64_t serial, double target) {
    if (generation != generation_ || serial != refresh_serial_ || !refresh_active_) {
        return;
    }
    if (!seek_pending_ || std::abs(target - seek_target_) > 1e-6) {
        // A newer target superseded this refresh.
        refresh_active_ = false;
        refresh_emitted_target_ = -1.0;
        return;
    }
    refresh_active_ = false;
    refresh_emitted_target_ = -1.0;
    seek_pending_ = false;
    position_ = target;
    seek_target_ = target;
}

void PlayerCore::observe_ended(std::uint64_t generation) {
    if (generation != generation_ || kind_ != MediaKind::Video) {
        return;
    }
    transport_playing_ = false;
    play_requested_ = false;
    cancel_refresh();
    hold_pending_ = false;
    seek_pending_ = false;
    position_ = duration_;
    seek_target_ = duration_;

    if (loop_ && desired_ && (reasons_ & (kPauseUser | kPauseError)) == 0) {
        if ((reasons_ & kPausePresence) == 0) {
            restart_pending_ = true;
            perform_restart();
        } else {
            restart_pending_ = true;
        }
        return;
    }
    restart_pending_ = false;
    reasons_ |= kPauseEnded;
    reasons_ &= ~kPauseLoading;
    desired_ = false;
}

void PlayerCore::observe_error(std::uint64_t generation, const std::string& message) {
    if (generation != generation_) {
        return;
    }
    transport_playing_ = false;
    play_requested_ = false;
    awaiting_gesture_ = false;
    restart_pending_ = false;
    cancel_refresh();
    reasons_ &= ~kPauseLoading;
    reasons_ |= kPauseError;
    desired_ = false;
    error_ = message.empty() ? "Playback error" : message;
}

PlaybackSnapshot PlayerCore::snapshot() const {
    PlaybackSnapshot snap;
    snap.kind = kind_;
    snap.has_item = has_item_;
    snap.loaded = loaded_;
    snap.desired_playing = desired_;
    snap.should_play = should_play();
    snap.transport_playing = transport_playing_;
    snap.awaiting_play_gesture = awaiting_gesture_;
    snap.seeking = seek_pending_ || seek_interaction_;
    snap.refresh_active = refresh_active_;
    snap.present = present_;
    snap.loop = loop_;
    snap.muted = muted_;
    snap.auto_pause_on_presence_loss = auto_pause_;
    snap.pause_reasons = reasons_;
    snap.generation = generation_;
    snap.position = seek_pending_ ? seek_target_ : position_;
    snap.duration = duration_;
    snap.seek_target = seek_target_;
    snap.volume_percent = volume_percent_;
    snap.gain_db = gain_db_for_percent(volume_percent_);
    snap.error = error_;

    if (kind_ == MediaKind::None || !has_item_) {
        snap.phase = PlaybackPhase::Idle;
    } else if ((reasons_ & kPauseError) != 0) {
        snap.phase = PlaybackPhase::Error;
    } else if ((reasons_ & kPauseLoading) != 0) {
        snap.phase = PlaybackPhase::Loading;
    } else if (kind_ == MediaKind::Image) {
        snap.phase = PlaybackPhase::Image;
    } else if ((reasons_ & kPauseEnded) != 0) {
        snap.phase = PlaybackPhase::Ended;
    } else if (should_play() && transport_playing_) {
        snap.phase = PlaybackPhase::Playing;
    } else {
        snap.phase = PlaybackPhase::Paused;
    }
    return snap;
}

std::vector<BackendCommand> PlayerCore::drain_commands() {
    // Copy and clear rather than swap so commands_ keeps its capacity for the
    // next frame; the binding hot path uses pending_commands()/clear_commands()
    // and never allocates when no command is queued.
    std::vector<BackendCommand> out = commands_;
    commands_.clear();
    return out;
}

}  // namespace vrplayer
