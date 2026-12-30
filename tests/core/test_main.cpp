#include "camera_projection.h"
#include "camera_timing.h"
#include "home_core.h"
#include "input_policy.h"
#include "media_core.h"
#include "player_core.h"
#include "settings.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <numeric>
#include <string>
#include <vector>

using namespace vrplayer;

namespace {
int g_failures = 0;
int g_checks = 0;

void expect(bool condition, const std::string& message) {
    ++g_checks;
    if (!condition) {
        ++g_failures;
        std::cerr << "FAIL: " << message << "\n";
    }
}

bool near(double a, double b, double eps = 1e-6) {
    return std::abs(a - b) <= eps;
}

bool has_command(const std::vector<BackendCommand>& commands, CommandType type, double value = 0.0, bool check_value = false) {
    for (const BackendCommand& command : commands) {
        if (command.type == type && (!check_value || near(command.value, value, 1e-3))) {
            return true;
        }
    }
    return false;
}

BackendCommand last_command(const std::vector<BackendCommand>& commands, CommandType type) {
    BackendCommand result;
    bool found = false;
    for (const BackendCommand& command : commands) {
        if (command.type == type) {
            result = command;
            found = true;
        }
    }
    expect(found, "expected command not found");
    return result;
}

std::vector<BackendCommand> take(PlayerCore& core) {
    return core.drain_commands();
}

void test_playback_basic_and_presence() {
    PlayerCore core;
    PlaybackSnapshot snap = core.snapshot();
    expect(snap.phase == PlaybackPhase::Idle, "initial phase idle");

    core.open_media("/media/clip.mp4", MediaKind::Video, true, true);
    auto cmds = take(core);
    expect(cmds.size() == 1 && cmds[0].type == CommandType::Load, "open emits Load");
    expect(cmds[0].text == "/media/clip.mp4", "Load carries path");
    snap = core.snapshot();
    expect(snap.phase == PlaybackPhase::Loading, "open enters Loading");
    expect(snap.desired_playing, "open sets play intent");
    expect((snap.pause_reasons & kPauseLoading) != 0, "loading reason set");

    const auto gen = snap.generation;
    core.observe_load_completed(gen, true, 120.0);
    cmds = take(core);
    expect(has_command(cmds, CommandType::Play), "load completion requests Play");
    snap = core.snapshot();
    expect(!snap.transport_playing, "transport is not playing before confirmation");
    expect(snap.phase == PlaybackPhase::Paused, "awaiting confirmation is paused");
    core.observe_play_confirmed(gen);
    snap = core.snapshot();
    expect(snap.transport_playing, "Play confirmation establishes transport playing");
    expect(snap.phase == PlaybackPhase::Playing, "phase Playing after confirmation");

    // Manual pause survives presence changes.
    core.toggle_play_pause();
    cmds = take(core);
    expect(has_command(cmds, CommandType::Pause), "pause emits Pause");
    snap = core.snapshot();
    expect(!snap.desired_playing && (snap.pause_reasons & kPauseUser) != 0, "manual pause sets USER");
    core.set_presence(false);
    cmds = take(core);
    expect(!has_command(cmds, CommandType::Play), "presence loss does not play");
    snap = core.snapshot();
    expect((snap.pause_reasons & kPausePresence) != 0, "presence reason set while paused");
    core.set_presence(true);
    cmds = take(core);
    expect(!has_command(cmds, CommandType::Play), "presence return does not override manual pause");
    snap = core.snapshot();
    expect(!snap.desired_playing && (snap.pause_reasons & kPauseUser) != 0, "USER survives presence return");

    // Play while absent clears USER but remains blocked until presence returns.
    core.set_presence(false);
    core.toggle_play_pause();
    cmds = take(core);
    expect(!has_command(cmds, CommandType::Play), "play while absent does not start");
    snap = core.snapshot();
    expect(snap.desired_playing && (snap.pause_reasons & kPauseUser) == 0, "play clears USER while absent");
    expect((snap.pause_reasons & kPausePresence) != 0, "PRESENCE still blocks");
    core.set_presence(true);
    cmds = take(core);
    expect(has_command(cmds, CommandType::Play), "presence return starts eligible playback");
    core.observe_play_confirmed(gen);

    // Presence loss while playing pauses and return resumes.
    core.set_presence(false);
    cmds = take(core);
    expect(has_command(cmds, CommandType::Pause), "presence loss pauses playing transport");
    core.set_presence(true);
    cmds = take(core);
    expect(has_command(cmds, CommandType::Play), "presence return resumes playing");
    core.observe_play_confirmed(gen);

    // Loading can finish while absent, but playback waits for presence.
    core.open_media("/media/second.mp4", MediaKind::Video, true, true);
    take(core);
    core.set_presence(false);
    take(core);
    core.observe_load_completed(core.snapshot().generation, true, 60.0);
    cmds = take(core);
    expect(!has_command(cmds, CommandType::Play), "load completion while absent does not play");
    snap = core.snapshot();
    expect(snap.loaded && (snap.pause_reasons & kPausePresence) != 0, "loaded while absent is paused by presence");
    core.set_presence(true);
    cmds = take(core);
    expect(has_command(cmds, CommandType::Play), "presence return starts loaded media");
}

void test_paused_refresh_and_seek() {
    PlayerCore core;
    core.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(core);
    core.observe_load_completed(core.snapshot().generation, true, 300.0);
    take(core);
    core.observe_play_confirmed(core.snapshot().generation);
    core.toggle_play_pause();  // manual pause
    take(core);

    // Paused seek uses RefreshFrame, not Play, and does not advance transport.
    core.seek_tap(1);
    auto cmds = take(core);
    expect(has_command(cmds, CommandType::RefreshFrame), "paused tap emits RefreshFrame");
    expect(!has_command(cmds, CommandType::Play), "paused tap does not emit Play");
    auto snap = core.snapshot();
    expect(near(snap.position, 30.0) && snap.seeking, "paused tap previews target immediately");
    expect(snap.phase == PlaybackPhase::Paused && !snap.transport_playing, "paused state preserved during refresh");
    const auto refresh = last_command(cmds, CommandType::RefreshFrame);
    expect(near(refresh.value, 30.0), "refresh target is 30");
    core.observe_refreshed(snap.generation, refresh.serial, 30.0);
    snap = core.snapshot();
    expect(near(snap.position, 30.0) && !snap.seeking && !snap.refresh_active, "refresh completion clears pending");
    expect(snap.phase == PlaybackPhase::Paused, "still paused after refresh");

    // While absent, refresh is deferred and no backend command is emitted.
    core.set_presence(false);
    take(core);
    core.seek_tap(1);
    cmds = take(core);
    expect(!has_command(cmds, CommandType::RefreshFrame), "no refresh while absent");
    expect(!has_command(cmds, CommandType::Play), "no play while absent");
    snap = core.snapshot();
    expect(near(snap.position, 60.0) && snap.seeking, "deferred target still previews");
    core.set_presence(true);
    cmds = take(core);
    expect(has_command(cmds, CommandType::RefreshFrame), "deferred refresh runs on presence return");
    expect(!has_command(cmds, CommandType::Play), "deferred refresh does not play");
    const auto deferred = last_command(cmds, CommandType::RefreshFrame);
    core.observe_refreshed(snap.generation, deferred.serial, 60.0);
    snap = core.snapshot();
    expect(near(snap.position, 60.0) && !snap.seeking, "deferred refresh completes at target");
    core.advance(0.12);
    take(core);

    // An in-flight refresh is cancelled on presence loss.
    core.seek_tap(1);
    cmds = take(core);
    const auto active = last_command(cmds, CommandType::RefreshFrame);
    core.set_presence(false);
    cmds = take(core);
    expect(has_command(cmds, CommandType::CancelRefresh), "presence loss cancels in-flight refresh");
    core.observe_refreshed(snap.generation, active.serial, 90.0);
    snap = core.snapshot();
    expect(near(snap.position, 90.0) && snap.seeking, "cancelled refresh does not clear pending target");
    core.set_presence(true);
    take(core);
}

void test_regressions() {
    // Paused refresh in flight, then immediate Play: cancel refresh, seek to
    // the pending target, and request Play; refresh completion cannot pause
    // the resumed transport.
    PlayerCore core;
    core.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(core);
    const auto gen = core.snapshot().generation;
    core.observe_load_completed(gen, true, 300.0);
    take(core);
    core.observe_play_confirmed(gen);
    core.toggle_play_pause();
    take(core);
    core.seek_tap(1);
    auto cmds = take(core);
    const auto refresh = last_command(cmds, CommandType::RefreshFrame);
    expect(near(refresh.value, 30.0), "regression: paused tap emits refresh at 30");
    core.toggle_play_pause();
    cmds = take(core);
    expect(has_command(cmds, CommandType::CancelRefresh), "regression: resuming cancels in-flight refresh");
    expect(has_command(cmds, CommandType::Seek, 30.0, true), "regression: resuming seeks pending target");
    expect(has_command(cmds, CommandType::Play), "regression: resuming requests Play");
    core.observe_play_confirmed(gen);
    auto snap = core.snapshot();
    expect(snap.transport_playing && !snap.refresh_active, "regression: resumed transport has no active refresh");
    core.observe_position(30.0);
    core.observe_position(31.0);
    snap = core.snapshot();
    expect(near(snap.position, 31.0) && !snap.seeking, "regression: resumed transport advances past target");
    expect(!has_command(take(core), CommandType::Pause), "regression: no late Pause after resuming");

    // Auto-pause opt-out: headset absence neither pauses nor adds PRESENCE.
    PlayerCore no_pause;
    no_pause.set_auto_pause_on_presence_loss(false);
    no_pause.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(no_pause);
    const auto npgen = no_pause.snapshot().generation;
    no_pause.observe_load_completed(npgen, true, 100.0);
    take(no_pause);
    no_pause.observe_play_confirmed(npgen);
    no_pause.set_presence(false);
    cmds = take(no_pause);
    snap = no_pause.snapshot();
    expect(!has_command(cmds, CommandType::Pause), "regression: opt-out emits no Pause on absence");
    expect(snap.transport_playing && snap.desired_playing, "regression: opt-out keeps playing while absent");
    expect((snap.pause_reasons & kPausePresence) == 0, "regression: opt-out does not set PRESENCE");
    expect(!snap.present, "regression: absence is still tracked");
    no_pause.set_presence(true);
    expect(take(no_pause).empty(), "regression: return under opt-out emits nothing");
    no_pause.set_presence(false);
    take(no_pause);
    no_pause.set_auto_pause_on_presence_loss(true);
    cmds = take(no_pause);
    expect(has_command(cmds, CommandType::Pause), "regression: enabling auto-pause while absent pauses");

    // Fractional joystick volume adjustments accumulate before 5% quantization.
    PlayerCore volume;
    volume.set_volume_percent(50.0);
    take(volume);
    for (int i = 0; i < 10; ++i) {
        volume.adjust_volume_percent(0.84);
    }
    snap = volume.snapshot();
    expect(near(snap.volume_percent, 60.0), "regression: fractional volume deltas accumulate to next 5% step");
    volume.set_volume_percent(100.0);
    take(volume);
    for (int i = 0; i < 100; ++i) {
        volume.adjust_volume_percent(0.84);
    }
    expect(near(volume.snapshot().volume_percent, 100.0), "regression: accumulation clamps at 100");
}

void test_seek_taps_holds_and_scrub() {
    PlaybackConfig config;
    PlayerCore core(config);
    core.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(core);
    core.observe_load_completed(core.snapshot().generation, true, 5000.0);
    take(core);
    core.observe_play_confirmed(core.snapshot().generation);

    // Rapid taps accumulate against the target, not the lagging decoder position.
    core.seek_tap(1);
    core.seek_tap(1);
    auto snap = core.snapshot();
    expect(near(snap.seek_target, 60.0) && near(snap.position, 60.0), "rapid taps accumulate target");
    auto cmds = take(core);
    int seek_count = 0;
    for (const auto& command : cmds) {
        if (command.type == CommandType::Seek) {
            ++seek_count;
        }
    }
    expect(seek_count == 1, "rapid taps coalesce into one dispatched seek");
    expect(near(last_command(cmds, CommandType::Seek).value, 30.0), "first rapid tap dispatches immediately");
    core.advance(0.12);
    cmds = take(core);
    expect(near(last_command(cmds, CommandType::Seek).value, 60.0), "coalesced advance dispatches latest target");
    core.observe_position(12.0);
    snap = core.snapshot();
    expect(near(snap.position, 60.0) && snap.seeking, "lagging decoder does not reset pending target");
    core.observe_position(60.0);
    snap = core.snapshot();
    expect(near(snap.position, 60.0) && !snap.seeking, "decoder catch-up clears pending target");

    // Backward taps from 120 s with a stale 120 s decoder report must accumulate to 60 s.
    PlayerCore backward(config);
    backward.open_media("/media/backward.mp4", MediaKind::Video, false, true);
    take(backward);
    backward.observe_load_completed(backward.snapshot().generation, true, 1000.0);
    take(backward);
    backward.observe_play_confirmed(backward.snapshot().generation);
    backward.observe_position(120.0);
    backward.seek_tap(-1);
    backward.seek_tap(-1);
    snap = backward.snapshot();
    expect(near(snap.seek_target, 60.0), "two backward taps from 120 target 60");
    cmds = take(backward);
    int backward_seek_count = 0;
    for (const auto& command : cmds) {
        if (command.type == CommandType::Seek) {
            ++backward_seek_count;
        }
    }
    expect(backward_seek_count == 1, "rapid backward taps dispatch one coalesced seek");
    backward.advance(0.12);
    cmds = take(backward);
    expect(near(last_command(cmds, CommandType::Seek).value, 60.0), "backward coalesced seek reaches 60");
    backward.observe_position(120.0);
    snap = backward.snapshot();
    expect(near(snap.seek_target, 60.0) && snap.seeking, "stale 120 report does not clear backward target");
    backward.observe_position(90.0);
    snap = backward.snapshot();
    expect(near(snap.seek_target, 60.0) && snap.seeking, "intermediate 90 report does not clear backward target");
    backward.observe_position(60.0);
    snap = backward.snapshot();
    expect(near(snap.position, 60.0) && !snap.seeking, "backward target acknowledged at 60");

    const auto tap = [&backward](int dir) {
        backward.press_seek(dir);
        backward.release_seek();
    };
    backward.advance(0.2);
    backward.observe_position(120);
    tap(-1);
    cmds = take(backward);
    expect(cmds.size() == 1 && near(cmds.front().value, 90), "one button tap sends one seek");
    tap(-1);
    expect(take(backward).empty(), "second button tap coalesces");
    backward.advance(0.12);
    cmds = take(backward);
    expect(cmds.size() == 1 && near(cmds.front().value, 60), "latest button target sent once");
    backward.advance(0.2);
    expect(take(backward).empty(), "outstanding seek is not reissued periodically");
    backward.observe_position(60);
    tap(1);
    take(backward);
    tap(-1);
    backward.observe_position(60);
    backward.advance(0.12);
    expect(has_command(take(backward), CommandType::Seek, 60, true), "reversal survives pre-dispatch position");
    backward.observe_position(90);
    expect(backward.snapshot().seeking && near(backward.snapshot().position, 60), "older forward result ignored");
    backward.observe_position(60);
    expect(!backward.snapshot().seeking, "reversed seek acknowledged");
    backward.set_auto_pause_on_presence_loss(false);
    backward.set_presence(false);
    backward.set_loop(true);
    backward.observe_ended(backward.snapshot().generation);
    cmds = take(backward);
    expect(has_command(cmds, CommandType::Play) && has_command(cmds, CommandType::Seek, 0, true),
           "opt-out permits looping while absent");
    backward.set_loop(false);
    backward.observe_ended(backward.snapshot().generation);
    backward.toggle_play_pause();
    expect(has_command(take(backward), CommandType::Play), "opt-out permits explicit restart while absent");
    backward.set_auto_pause_on_presence_loss(true);
    backward.set_loop(true);
    backward.observe_ended(backward.snapshot().generation);
    take(backward);
    backward.set_auto_pause_on_presence_loss(false);
    expect(has_command(take(backward), CommandType::Play), "opting out releases a deferred restart");

    // Tap via press/release before the hold delay jumps 30 seconds once.
    core.advance(0.12);
    core.seek_tap(-1);  // 30
    take(core);
    core.observe_position(30.0);
    core.press_seek(1);
    core.advance(0.12);
    core.release_seek();
    snap = core.snapshot();
    expect(near(snap.seek_target, 60.0), "short press-release is one 30 second tap");
    cmds = take(core);
    expect(near(last_command(cmds, CommandType::Seek).value, 60.0), "tap emits final seek");
    core.observe_position(60.0);

    // Hold repeats at 0.4 s then every 0.5 s with growing steps.
    core.press_seek(1);
    core.advance(0.39);
    expect(near(core.snapshot().seek_target, 60.0), "no repeat before 400 ms");
    core.advance(0.02);  // 0.41 -> first step 30
    expect(near(core.snapshot().seek_target, 90.0), "first hold step at 0.4 s is 30 s");
    core.advance(0.5);  // 0.91 -> step 30
    expect(near(core.snapshot().seek_target, 120.0), "second hold step at 0.9 s is 30 s");
    core.advance(0.5);  // 1.41 -> step 60 (elapsed since first repeat = 1.0)
    expect(near(core.snapshot().seek_target, 180.0), "third hold step at 1.4 s is 60 s");
    core.advance(0.5);  // 1.91 -> step 60
    expect(near(core.snapshot().seek_target, 240.0), "fourth hold step at 1.9 s is 60 s");
    core.advance(0.5);  // 2.41 -> step 120 (elapsed 2.0)
    expect(near(core.snapshot().seek_target, 360.0), "fifth hold step at 2.4 s is 120 s");
    core.advance(1.5);  // 3.91 -> 2.9 (120), 3.4 (120), 3.9 (120)
    expect(near(core.snapshot().seek_target, 720.0), "2-4 s band repeats 120 s steps");
    core.advance(0.5);  // 4.41 -> 4.4 (elapsed 4.0) -> 300
    expect(near(core.snapshot().seek_target, 1020.0), "4 s band steps 300 s");
    core.release_seek();
    snap = core.snapshot();
    expect(near(snap.seek_target, 1020.0), "release after hold does not add duplicate tap");
    take(core);

    // Clamp at duration and start on a fresh short clip.
    PlayerCore clamp_core(config);
    clamp_core.open_media("/media/short.mp4", MediaKind::Video, false, true);
    take(clamp_core);
    clamp_core.observe_load_completed(clamp_core.snapshot().generation, true, 100.0);
    take(clamp_core);
    clamp_core.observe_play_confirmed(clamp_core.snapshot().generation);
    clamp_core.seek_tap(1);
    expect(near(clamp_core.snapshot().seek_target, 30.0), "short clip first tap is 30");
    clamp_core.observe_position(30.0);
    clamp_core.seek_tap(1);
    clamp_core.seek_tap(1);
    clamp_core.seek_tap(1);
    expect(near(clamp_core.snapshot().seek_target, 100.0), "seek clamps at duration");
    take(clamp_core);
    clamp_core.observe_position(100.0);
    clamp_core.seek_tap(-1);
    clamp_core.seek_tap(-1);
    clamp_core.seek_tap(-1);
    clamp_core.seek_tap(-1);
    expect(near(clamp_core.snapshot().seek_target, 0.0), "seek clamps at start");
    take(clamp_core);

    // Existing accelerated continuous scrub still works.
    PlayerCore scrub_core(config);
    scrub_core.open_media("/media/scrub.mp4", MediaKind::Video, false, true);
    take(scrub_core);
    scrub_core.observe_load_completed(scrub_core.snapshot().generation, true, 1000.0);
    take(scrub_core);
    scrub_core.observe_play_confirmed(scrub_core.snapshot().generation);
    scrub_core.scrub_update(1, 0.016, 1.0);
    expect(near(scrub_core.snapshot().seek_target, 30.0), "scrub initial jump is 30 s");
    scrub_core.advance(0.016);
    for (int i = 0; i < 40; ++i) {
        scrub_core.scrub_update(1, 0.05, 1.0);
        scrub_core.advance(0.05);
    }
    expect(scrub_core.snapshot().seek_target > 30.0, "scrub accelerates after hold delay");
    scrub_core.scrub_update(0, 0.05, 1.0);
    take(scrub_core);
}

void test_loop_end_error_and_images() {
    PlayerCore core;
    core.set_loop(false);
    core.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(core);
    const auto gen = core.snapshot().generation;
    core.observe_load_completed(gen, true, 100.0);
    take(core);
    core.observe_play_confirmed(gen);
    core.observe_ended(gen);
    auto snap = core.snapshot();
    expect(snap.phase == PlaybackPhase::Ended && !snap.desired_playing, "loop off ends and clears intent");
    expect(near(snap.position, 100.0), "ended position at duration");
    take(core);
    core.set_presence(false);
    core.set_presence(true);
    auto cmds = take(core);
    expect(!has_command(cmds, CommandType::Play), "presence changes cannot restart ended media");
    core.toggle_play_pause();
    cmds = take(core);
    expect(has_command(cmds, CommandType::Seek, 0.0, true), "explicit play after end seeks to start");
    expect(has_command(cmds, CommandType::Play), "explicit play after end requests Play");
    core.observe_play_confirmed(core.snapshot().generation);

    // Loop on restarts while present.
    PlayerCore looped;
    looped.set_loop(true);
    looped.open_media("/media/loop.mp4", MediaKind::Video, true, true);
    take(looped);
    const auto lgen = looped.snapshot().generation;
    looped.observe_load_completed(lgen, true, 50.0);
    take(looped);
    looped.observe_play_confirmed(lgen);
    looped.observe_ended(lgen);
    cmds = take(looped);
    expect(has_command(cmds, CommandType::Seek, 0.0, true), "loop restarts with Seek 0");
    expect(has_command(cmds, CommandType::Play), "loop requests Play");
    expect(looped.snapshot().phase != PlaybackPhase::Ended, "loop does not enter Ended");

    // Loop on with absence near completion delays restart until return.
    PlayerCore delayed;
    delayed.set_loop(true);
    delayed.open_media("/media/loop.mp4", MediaKind::Video, true, true);
    take(delayed);
    const auto dgen = delayed.snapshot().generation;
    delayed.observe_load_completed(dgen, true, 50.0);
    take(delayed);
    delayed.observe_play_confirmed(dgen);
    delayed.set_presence(false);
    take(delayed);
    delayed.observe_ended(dgen);
    cmds = take(delayed);
    expect(!has_command(cmds, CommandType::Play), "loop restart waits while absent");
    delayed.set_presence(true);
    cmds = take(delayed);
    expect(has_command(cmds, CommandType::Seek, 0.0, true), "delayed loop seeks on return");
    expect(has_command(cmds, CommandType::Play), "delayed loop plays on return");

    // Browser autoplay rejection.
    PlayerCore browser;
    browser.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(browser);
    const auto bgen = browser.snapshot().generation;
    browser.observe_load_completed(bgen, true, 10.0);
    take(browser);
    browser.observe_play_rejected(bgen, "NotAllowedError");
    snap = browser.snapshot();
    expect(snap.awaiting_play_gesture && !snap.transport_playing && snap.desired_playing,
           "play rejection waits for gesture without clearing intent");
    browser.request_play_from_gesture();
    cmds = take(browser);
    expect(has_command(cmds, CommandType::Play), "gesture retries Play");
    browser.observe_play_confirmed(bgen);
    expect(browser.snapshot().transport_playing, "confirmed after gesture retry");

    // Load failure and retry.
    PlayerCore failed;
    failed.open_media("/media/bad.mp4", MediaKind::Video, false, true);
    take(failed);
    const auto fgen = failed.snapshot().generation;
    failed.observe_load_completed(fgen, false, 0.0, "decode error");
    snap = failed.snapshot();
    expect(snap.phase == PlaybackPhase::Error && !snap.desired_playing, "load failure enters Error");
    failed.toggle_play_pause();
    cmds = take(failed);
    expect(has_command(cmds, CommandType::Load), "play on Error retries Load");
    expect(failed.snapshot().generation != fgen, "retry uses a new generation");
    expect(failed.snapshot().phase == PlaybackPhase::Loading, "retry enters Loading");

    // Stale completions are ignored.
    failed.observe_load_completed(fgen, true, 10.0);
    expect(failed.snapshot().phase == PlaybackPhase::Loading, "stale load completion ignored");

    // Images are display-only.
    PlayerCore image;
    image.open_media("/media/photo.png", MediaKind::Image, true, true);
    take(image);
    const auto igen = image.snapshot().generation;
    image.observe_load_completed(igen, true, 0.0);
    snap = image.snapshot();
    expect(snap.phase == PlaybackPhase::Image && !snap.desired_playing, "image enters Image phase");
    image.toggle_play_pause();
    image.seek_tap(1);
    cmds = take(image);
    expect(cmds.empty(), "image play/seek are no-ops");
    image.set_volume_percent(50.0);
    cmds = take(image);
    expect(has_command(cmds, CommandType::SetAudio), "image still controls audio");
}

void test_volume() {
    PlayerCore core;
    core.open_media("/media/clip.mp4", MediaKind::Video, false, true);
    take(core);
    core.observe_load_completed(core.snapshot().generation, true, 10.0);
    take(core);
    core.set_volume_percent(53.0);
    auto snap = core.snapshot();
    expect(near(snap.volume_percent, 55.0), "volume quantized to 5% steps");
    expect(near(snap.gain_db, 40.0 * std::log10(0.55), 1e-6), "gain uses 40 log10 curve");
    core.set_volume_percent(150.0);
    expect(near(core.snapshot().volume_percent, 100.0), "volume clamps at 100");
    expect(near(core.snapshot().gain_db, 0.0, 1e-9), "gain caps at 0 dB");
    core.set_volume_percent(-20.0);
    expect(near(core.snapshot().volume_percent, 0.0), "volume clamps at 0");
    expect(core.snapshot().gain_db <= -79.0, "0% is silence");
    core.set_muted(true);
    snap = core.snapshot();
    expect(snap.muted, "mute flag set");
    core.set_muted(false);
    snap = core.snapshot();
    expect(!snap.muted && snap.volume_percent > 0.0, "unmute restores last nonzero level");
    core.set_volume_percent(50.0);
    core.toggle_mute();
    expect(core.snapshot().muted, "toggle_mute mutes");
    core.toggle_mute();
    expect(!core.snapshot().muted && near(core.snapshot().volume_percent, 50.0), "toggle_mute restores 50");
    core.adjust_volume_percent(7.0);
    expect(near(core.snapshot().volume_percent, 55.0), "adjust uses quantization");
}

void test_home() {
    HomeCore home;
    std::vector<RoomSpec> rooms = {
        {3.92, 0.388, 4.16},
        {2.48, 0.244, 3.744},
        {5.68, 0.828, 7.848},
    };
    home.configure(rooms, 0);
    expect(home.snapshot().current_room == 0, "home initial room");

    home.request_room(1);
    auto cmds = home.drain_commands();
    expect(cmds.size() == 1 && cmds[0].room == 1 && cmds[0].serial == 1, "request 1 loads room 1");
    home.request_room(2);
    cmds = home.drain_commands();
    expect(cmds.empty(), "second request waits while first load is in flight");
    home.observe_room_loaded(1, 1, true);
    cmds = home.drain_commands();
    expect(home.snapshot().current_room == 1, "first load applies");
    expect(cmds.size() == 1 && cmds[0].room == 2 && cmds[0].serial == 2, "latest requested room starts next");
    home.observe_room_loaded(1, 1, true);
    expect(home.snapshot().loading_room == 2, "stale completion ignored");
    home.observe_room_loaded(2, 2, true);
    expect(home.snapshot().current_room == 2, "latest room applies");

    home.request_room(0);
    cmds = home.drain_commands();
    const auto serial = cmds[0].serial;
    home.observe_room_loaded(serial, 0, false);
    expect(home.snapshot().current_room == 2, "failed load keeps current room");
    expect(!home.snapshot().pending, "failed load settles on current room");

    // Screen fit mirrors the existing calibrated formula.
    const ScreenFit idle = home.fit_screen(0, 16.0 / 9.0, 1.0, rooms[0].distance);
    expect(near(idle.width_scale / idle.height_scale, 16.0 / 9.0), "idle aspect 16:9");
    expect(near(idle.width_scale, rooms[0].width), "screen fit width matches calibrated room");
    const auto farther = home.fit_screen(0, 16.0 / 9.0, 1.0, 2.0 * rooms[0].distance);
    expect(near(farther.width_scale, 2.0 * idle.width_scale), "screen fit preserves angular width");
    const ScreenFit square = home.fit_screen(0, 1.0, 1.0, rooms[0].distance);
    expect(near(square.width_scale, square.height_scale), "square image is not stretched");
    const ScreenFit sbs = home.fit_screen(0, 0.5, 1.0, rooms[0].distance);
    expect(near(sbs.width_scale / sbs.height_scale, 0.5), "SBS per-eye aspect fit");
    expect(near(HomeCore::sky_yaw_for_camera_yaw(0.25), 0.25 + 3.14159265358979323846), "sky yaw seam offset");
}

void test_formats() {
    const auto web = capabilities_for_preset("web_camera");
    expect(build_playlist({{"a.360", "a.360"}, {"B.INSV", "B.INSV"}, {"c.ogv", "c.ogv"},
                           {"d.osv", "d.osv"}, {"e.mp4", "e.mp4"}, {"f.WEBM", "f.WEBM"},
                           {"g.mov", "g.mov"}, {"h.m4v", "h.m4v"}, {"i.mkv", "i.mkv"},
                           {"j.wmv", "j.wmv"}}, web) ==
           std::vector<std::string>{"a.360","B.INSV","c.ogv","e.mp4","f.WEBM","g.mov","h.m4v","i.mkv"}, "browser camera playlist and codec limits");
    const auto direct = capabilities_for_preset("direct_camera");
    expect(build_playlist({{"a.360", "a.360"}, {"b.mp4", "b.mp4"}, {"C.INSV", "C.INSV"}}, direct) ==
        std::vector<std::string>{"a.360","b.mp4","C.INSV"}, "raw candidates only enter capable playlists");
    expect(camera::paired(1,1.0049,100) && !camera::paired(1,1.0051,100), "pair tolerance scales with rate");
    camera::MotionWindow motion;
    motion.put(2236, {0,1,0});
    expect(!motion.get(2237,false) && motion.get(2237,true) && !motion.get(2238,true),
        "MAX short final group can cover one missing tail sample only");
    motion.put(2236+384,{0,0,1});
    expect(!motion.get(2236,false) && motion.get(2620,false)->z == 1,"no stale motion after wrap");
    expect(!camera::can_copy_plane(true,true,false,true) && !camera::can_copy_plane(true,true,true,true),
           "planar 10-bit luma and chroma both require left alignment even without padding");
    expect(camera::can_copy_plane(false,true,true,true) && camera::can_copy_plane(true,false,false,false) &&
           !camera::can_copy_plane(false,true,false,false) && !camera::can_copy_plane(true,false,true,false),
           "copy only compatible camera planes");
    expect(camera::p010_code(1023) == 65472 && camera::p010_code(64) == 4096,"P010 left alignment");
    const auto import_caps = capabilities_for_preset("desktop_camera");
    expect(classify_path("a.INSV", import_caps) == MediaType::Camera &&
           classify_path("b.360", import_caps) == MediaType::Camera &&
           classify_path("c.osv", import_caps) == MediaType::Camera &&
           classify_path("c.osv", capabilities_for_preset("desktop_ffmpeg")) == MediaType::Other, "import only supported raw formats");
    expect(build_playlist({{"a.360", "a.360"}, {"b.mp4", "b.mp4"}}, import_caps) ==
           std::vector<std::string>{"b.mp4"}, "exclude unstitched footage from playback");
    const camera::OsmoLens osmo{1050,1050,1920,1920,{}, {0,0,0,1}};
    const auto rim = osmo.project({0,1,0}, 0);
    const auto opposite = osmo.project({0,-1,0}, 0);
    expect(near(osmo.project({0,0,1},0).x,959.5) && rim.x > 1850 && rim.x < 1852 &&
           near(rim.x + opposite.x, 1919),
           "Osmo 4K center and 90 degree lens rim");
    const auto level = camera::Horizon({0,0,1}).rotate({0,0,1});
    expect(near(level.y, -1), "vertical camera keeps an orthogonal horizon");
    const auto front = camera::max_eac({0, 0, 1});
    const auto back = camera::max_eac({0, 0, -1});
    expect(front.first.track == 0 && back.first.track == 1 && near(front.first.x, 2047.5),
           "MAX front and rear use different tracks");
    const auto join = camera::max_eac({1, 0, 0});
    expect(join.blend > 0.4 && join.blend < 0.6 && near(join.second.x - join.first.x, 64),
           "MAX duplicated edge is blended");
    camera::SeamMatcher matcher;
    const auto ramps = [](int, auto& a, auto& b) {
        for (int i=0; i<int(a.size()); ++i) {
            a[i] = 4.0f*i;
            b[i] = 4.0f*(i+8);
        }
    };
    const auto& ring = matcher.match(false,false,ramps);
    expect(std::abs(ring.offset[11]-0.01)<1e-6, "recover radial disparity from translated ramps");
    expect(std::abs(ring.aligned({1,0,0},0,0).z-0.01)<1e-6 &&
        std::abs(ring.aligned({1,0,0},1,0).z+0.01)<1e-6, "symmetric lens alignment");
    expect(camera::Seam::ring({1,-0.0001,0})>383.9 && camera::Seam::ring({1,0.0001,0})<0.1,
        "cyclic seam interpolation");
    matcher.reset();
    const auto& tile = matcher.match(true,false,ramps);
    const auto aligned = camera::max_eac({1,0,0},tile);
    expect(std::abs(aligned.second.x-aligned.first.x-48)<0.001, "MAX opposite shifts inside duplicated columns");
    matcher.reset();
    const auto& flat = matcher.match(false,true,[](int, auto& a, auto& b) { a.fill(37); b.fill(41); });
    expect(flat.offset[0]==0 && flat.tangent[0]==0 && std::abs(flat.bias[0]-4)<0.001,
        "seek resets disparity and estimates smooth exposure on flat scene");
    matcher.reset();
    const auto obstruction = [](int, auto& a, auto& b) {
        for (int i=0; i<int(a.size()); ++i) {
            a[i] = b[i] = 5.0f*i;
            if (std::abs(i-int(a.size()/2)) <= 1) a[i] += 100;
        }
    };
    const auto& detour = matcher.match(false,false,obstruction);
    expect(std::abs(detour.cut[0]) >= 2*camera::Seam::pitch &&
           std::abs(detour.cut.front()-detour.cut.back()) <= 2*camera::Seam::pitch,
           "route cyclic join around one-lens obstruction");
    matcher.reset();
    const auto& diverted = matcher.match(true,false,obstruction);
    expect(std::abs(diverted.cut[0]) > camera::Seam::tile_feather &&
           std::abs(diverted.cut[0])+std::abs(diverted.offset[0])+camera::Seam::tile_feather < 32 &&
           camera::max_eac({1,0,0},diverted).blend == 0,
           "moved MAX transition selects one copy and stays inside duplicated columns");
    matcher.reset();
    const auto& clear = matcher.match(false,false,ramps);
    expect(clear.cut[0] == 0, "no previous cut after seek");
    const auto& moving = matcher.match(false,false,obstruction);
    expect(std::all_of(moving.cut.begin(),moving.cut.end(),[](float v) {
        return std::abs(v) <= camera::Seam::pitch/8+1e-8;
    }), "a one-frame obstruction cannot jump the lens join");
    matcher.reset();
    const auto& fractional = matcher.match(false,false,[](int,auto& a,auto& b) {
        for (int i=0; i<int(a.size()); ++i) {
            a[i]=4.0f*i;
            b[i]=4.0f*(i+4.5f);
        }
    });
    expect(fractional.offset.front()>2*camera::Seam::pitch &&
           fractional.offset.front()<2.5*camera::Seam::pitch,"interpolate fractional radial disparity");
    // A radial profile alone cannot distinguish these translated edges
    // from an exposure difference. The outer lanes supply their slope.
    const auto sideways = [](int row, auto& a, auto& b) {
        const float level = 120.0f + 20.0f*camera::SeamMatcher::lane(row);
        const float delta = (row/camera::Seam::tile_rows)%2 ? -8.0f : 8.0f;
        a.fill(level-delta);
        b.fill(level+delta);
    };
    matcher.reset();
    const auto& lateral = matcher.match(false,false,sideways);
    const auto shifted = lateral.aligned({1,0,0},0,48);
    expect(shifted.y>0.0009 && shifted.y<0.0011 && near(shifted.z,0.0),
           "recover tangential shift without radial motion");
    matcher.reset();
    const auto& faces = matcher.match(true,false,sideways);
    const auto vertical = camera::max_eac({-1,0,0},faces);
    expect(vertical.first.y>672.2 && vertical.second.y<670.8 &&
           faces.tangent[95]>0.7 && faces.tangent[96]<-0.7,
           "MAX vertical correction has opposite signs and independent tile boundaries");
    const auto corner = camera::max_eac({-1,1,0},faces);
    expect(corner.first.y<=1343 && corner.second.y<=1343,
           "MAX vertical correction cannot sample beyond the face");
    matcher.reset();
    const auto& reset = matcher.match(true,false,ramps);
    expect(reset.tangent.front()==0 && reset.tangent.back()==0,
           "seeking clears sideways correction");
    const auto vr = detect_format("clip_VR180SBS.mp4", {}, 0, 0);
    expect(vr.projection == 1 && vr.stereo && vr.complete_hints, "combined VR180 prefix");
    expect(detect_format("tour_360LR.mp4", {}, 0, 0).complete_hints, "combined left-right");
    expect(detect_format("film_top-bottom.mp4", {}, 0, 0).layout == 1, "hyphenated top-bottom");
    expect(detect_format("film_HOU.mp4", {}, 0, 0).half_resolution, "half over-under");
    const auto lens = detect_format("clip_MKX200_3DH.mp4", {}, 0, 0);
    expect(lens.fov == 200 && lens.stereo && lens.projection == 4, "MKX fisheye");
    expect(detect_format("dual-fisheye_360_mono.jpg", {}, 0, 0).projection == 5, "dual fisheye");
    expect(detect_format("cube_c6x1_BT.mp4", {}, 0, 0).cube_layout == 1, "cube strip");
    expect(detect_format("tour_VR220_3DV.mp4", {}, 0, 0).fov == 220, "220 degree equirectangular");
    const auto tags = detect_format("clip_180.mp4", {}, 0, 0, "_360_BT");
    expect(tags.complete_hints && tags.projection == 1 && tags.swap && tags.layout == 1, "metadata fills missing dimension");
    const std::string xmp = R"(<GPano:ProjectionType>equirectangular</GPano:ProjectionType> GSpherical:StereoMode="left-right")";
    expect(photo_tags({reinterpret_cast<const std::uint8_t*>(xmp.data()), xmp.size()}) == "_360_LR", "spherical XMP");
    PlayerSettings profiles;
    profiles.display_profiles["D:/旅行/film.mp4"] = {{"projection", 4}, {"zoom", 1.25}, {"lens", -0.12}};
    auto restored = parse_settings(serialize_settings(profiles));
    expect(restored.display_profiles == profiles.display_profiles, "per-file profile roundtrip");
    expect(!valid_display_profile({{"projection", 42}}) && !valid_display_profile({{"projection", 4}, {"zoom", 0}}),
           "reject invalid profile values");
    const auto sbs = detect_format("Trip.VR180.SBS.jpg", {}, 0, 0);
    expect(sbs.projection == 1 && sbs.stereo && sbs.layout == 0, "180 SBS still");
    const auto tb = detect_format("trip_360_over-under.OGV", {}, 0, 0);
    expect(tb.projection == 2 && tb.stereo && tb.layout == 1, "360 top-bottom");
    const auto eac = detect_format("Movie 360 EAC RL.mp4", {}, 0, 0);
    expect(eac.projection == 3 && eac.stereo && eac.swap, "EAC reversed eyes");
    expect(!detect_format("1800s/clip3600.mp4", {}, 0, 0).informative, "ignore partial numeric tokens");
    std::vector<std::uint8_t> img(128 * 64, 128);
    expect(!detect_format("clip_360", img, 128, 64).informative, "retry missing layout on blank opening");
    expect(!detect_format("clip_SBS", img, 128, 64).informative, "retry missing projection on blank opening");
    expect(detect_format("clip_360tb", img, 128, 64).complete_hints, "combined filename tokens");
    for (const auto* name : {"clip_HSBS_RL", "clip_RL_HSBS", "clip_HOU_BT"}) {
        const auto format = detect_format(name, {}, 0, 0);
        expect(format.half_resolution && format.swap, "eye order and packing compose");
    }
    expect(detect_format("clip_c6x1_cubemap", {}, 0, 0).cube_layout == 1, "preserve explicit cube layout");
    expect(detect_format("clip_flat_HSBS", {}, 0, 0).half_resolution, "half SBS keeps encoded aspect");
    for (int y = 1; y < 63; ++y) {
        for (int x = 0; x < 128; ++x) img[y * 128 + x] = static_cast<std::uint8_t>((x * 37 + y * 53 + x*y) % 255);
    }
    expect(detect_format("clip", img, 128, 64).projection == 2, "wide equirectangular poles");
    expect(detect_format("clip", img, 64, 128).projection == 1, "narrow equirectangular poles");
    std::fill_n(img.begin(), 128, 0);
    expect(detect_format("clip", img, 128, 64).projection == 0, "dark letterbox is flat");
    expect(!detect_format("clip", img, 1920, 1080).informative, "reject invalid sample dimensions");
    for (int y = 0; y < 64; ++y) {
        for (int x = 0; x < 64; ++x) img[y * 128 + x + 64] = img[y * 128 + x];
    }
    const auto pair = detect_format("clip", img, 128, 64);
    expect(pair.stereo && pair.layout == 0, "matching horizontal eye regions");
    const auto stacked = detect_format("clip", img, 64, 128);
    expect(!stacked.stereo, "do not confuse different regions for stacked eyes");
    for (int i = 0; i < 4096; ++i) img[i] = img[i + 4096] = static_cast<std::uint8_t>((i * 41 + i / 5) % 251);
    const auto wide_tb = detect_format("clip_360", img, 128, 64);
    expect(wide_tb.stereo && wide_tb.layout == 1, "stacked views in wide frames");
}

void test_media_input_settings() {
    const MediaCapabilities caps = capabilities_for_preset("desktop_ffmpeg");
    std::vector<MediaEntry> entries = {
        {"ep10.mp4", "/m/ep10.mp4", false, false},
        {"ep2.MP4", "/m/ep2.MP4", false, false},
        {"notes.txt", "/m/notes.txt", false, false},
        {"Zeta", "/m/Zeta", true, false},
        {"album", "/m/album", true, false},
        {"folder.mp4", "/m/folder.mp4", true, false},
        {".hidden.mp4", "/m/.hidden.mp4", false, true},
        {"photo.JPG", "/m/photo.JPG", false, false},
        {"clip.insv", "/m/clip.insv", false, false},
    };
    const auto filtered = filter_entries(entries, caps);
    expect(filtered.size() == 6, "filter keeps dirs and media, excludes txt/raw/hidden");
    expect(filtered[0].is_dir && filtered[1].is_dir && filtered[2].is_dir, "directories sort first");
    expect(filtered[0].name == "album" && filtered[1].name == "folder.mp4" &&
               filtered[2].name == "Zeta",
           "directories natural order");
    expect(filtered[3].name == "ep2.MP4" && filtered[4].name == "ep10.mp4", "natural numeric file order");
    expect(filtered[5].name == "photo.JPG", "uppercase image extension accepted");

    const auto playlist = build_playlist(entries, caps);
    expect(playlist.size() == 3, "playlist contains only media files");
    expect(playlist[0] == "/m/ep2.MP4" && playlist[1] == "/m/ep10.mp4", "playlist natural order");
    expect(playlist_index_of(playlist, "/m/photo.JPG") == 2, "playlist index lookup");
    expect(playlist_index_of(playlist, "/m/missing.mp4") == -1, "missing playlist lookup");

    const auto recents = validate_recents({"/m/a.mp4", "/m/missing.mp4", "/m/b.mp4", "/m/a.mp4"},
                                          {"/m/a.mp4", "/m/b.mp4"});
    expect(recents.size() == 2 && recents[0] == "/m/a.mp4", "recents validate and dedupe");
    const auto added = add_recent({"/m/a.mp4", "/m/b.mp4"}, "/m/c.mp4", 2);
    expect(added.size() == 2 && added[0] == "/m/c.mp4" && added[1] == "/m/a.mp4", "add_recent newest first, bounded");

    InputCapabilities vr_none;
    vr_none.in_vr = true;
    expect(choose_input_profile(vr_none) == InputProfile::Gaze, "VR with no input falls back to gaze");
    InputCapabilities vr_controller = vr_none;
    vr_controller.controllers = true;
    vr_controller.hands = true;
    expect(choose_input_profile(vr_controller) == InputProfile::Controller, "controllers preferred");
    InputCapabilities vr_hands = vr_none;
    vr_hands.hands = true;
    expect(choose_input_profile(vr_hands) == InputProfile::Hands, "hands preferred over gaze");
    InputCapabilities flat_touch;
    flat_touch.touch = true;
    expect(choose_input_profile(flat_touch) == InputProfile::Touch, "touch in flat mode");
    InputCapabilities flat_kb;
    flat_kb.keyboard = true;
    expect(choose_input_profile(flat_kb) == InputProfile::KeyboardMouse, "keyboard profile");

    PlayerSettings settings;
    settings.volume_percent = 55.0;
    settings.muted = true;
    settings.loop = false;
    settings.auto_pause_on_presence_loss = false;
    settings.last_folder = "C:\\Users\\dan\\Videos";
    settings.recents = {"/m/a.mp4", "C:\\clip \"quoted\"\\b.mp4"};
    const std::string encoded = serialize_settings(settings);
    bool legacy_ok = false;
    const auto legacy = parse_settings(R"({"version":1,"recents":["/old.ogv"]})", &legacy_ok);
    expect(legacy_ok && legacy.recents.size() == 1 && legacy.favorite_folders.empty() &&
           legacy.favorite_media.empty(), "previous settings keep history without requiring favorites");
    settings.favorite_folders = {"//nas/Family Movies", "Z:/"};
    settings.favorite_media = {"/m/a.mp4", "C:\\video\\a b.ogv"};
    const auto with_favorites = parse_settings(serialize_settings(settings));
    expect(with_favorites.favorite_folders == settings.favorite_folders &&
           with_favorites.favorite_media == settings.favorite_media, "favorite folders and media roundtrip");
    auto cleared = with_favorites;
    cleared.recents.clear();
    cleared.last_folder.clear();
    const auto saved = parse_settings(serialize_settings(cleared));
    expect(saved.recents.empty() && saved.last_folder.empty() && saved.favorite_folders == settings.favorite_folders &&
           saved.favorite_media == settings.favorite_media, "history clearing preserves favorites");
    bool ok = false;
    const PlayerSettings decoded = parse_settings(encoded, &ok);
    expect(ok, "settings parse ok");
    expect(near(decoded.volume_percent, 55.0) && decoded.muted && !decoded.loop &&
               !decoded.auto_pause_on_presence_loss,
           "settings scalar roundtrip");
    expect(decoded.last_folder == settings.last_folder, "settings last_folder roundtrip");
    expect(decoded.recents == settings.recents, "settings recents roundtrip");
    const PlayerSettings defaults = parse_settings("", &ok);
    expect(!ok && defaults.version == 1 && near(defaults.volume_percent, 100.0), "invalid settings fall back to defaults");
    const PlayerSettings clamped = parse_settings("{\"volume_percent\": 250, \"loop\": false}", &ok);
    expect(ok && near(clamped.volume_percent, 100.0) && !clamped.loop, "settings clamp values");
}

namespace seam_tests {
using namespace vrplayer::camera;

void interpolation() {
    std::array<float, SeamMatcher::profile_size> ramp;
    std::iota(ramp.begin(), ramp.end(), 0.f);
    for (float x : {-1.f, 0.f, 0.25f, 15.5f, 31.75f, 32.f, 33.f})
        expect(SeamMatcher::read(ramp,x) == std::clamp(x,0.f,32.f), "profile endpoint or fractional sample");

    std::array<float, Seam::rows> field{};
    field.back() = 8;
    field[Seam::tile_rows] = 12;
    expect(Seam::at(field,383.5,0,Seam::rows,true) == 4, "ring interpolation wraps");
    expect(Seam::at(field,95.5,0,Seam::tile_rows,false) == 0, "interpolation stays in tile");
}

auto flat(float a, float b) {
    return [=](int, auto& front, auto& rear) { front.fill(a); rear.fill(b); };
}

void exposure(SeamMatcher& matcher) {
    const Seam& equal = matcher.match(false,false,flat(100,100));
    for (int i=0; i<Seam::rows; ++i) {
        expect(equal.offset[i] == 0 && equal.bias[i] == 0 && equal.cut[i] == 0, "neutral flat match");
    }
    matcher.reset();
    const Seam& brighter = matcher.match(false,false,flat(64,100));
    expect(brighter.bias[0] > 0, "brighter rear increases front luma");
    const Seam& smooth = matcher.match(false,false,flat(100,100));
    expect(smooth.bias[0] > 0, "history persists across adjacent frames");
    matcher.reset();
    const Seam& reset = matcher.match(false,false,flat(100,100));
    expect(reset.bias[0] == 0, "reset discards previous exposure");
}

void chroma(SeamMatcher& matcher) {
    const auto colour = [](const Seam&, int row, double) {
        return row < Seam::tile_rows ? std::array{8.f,-6.f} : std::array{0.f,0.f};
    };
    matcher.reset();
    const Seam& field = matcher.match(true,false,flat(100,100),colour);
    expect(field.u[95] == 8 && field.v[95] == -6 && field.u[96] == 0 && field.v[96] == 0,
          "chroma correction stays in its tile");
    const auto left = max_eac(Ray{-1,0,-0.01}.unit(),field);
    const auto right = max_eac(Ray{-1,0,0.01}.unit(),field);
    expect(left.u > 3 && left.v < -2 && std::abs(left.u+right.u) < 1e-5 &&
          std::abs(left.v+right.v) < 1e-5, "opposing chroma correction outside blend");
    expect(max_eac({-1,0,0},field).u == 0, "neutral correction at blend centre");
    expect(max_eac(Ray{-1,0,0.5}.unit(),field).v == 0, "chroma fades away from seam");

    for (int k : {-512,-128,128,512}) {
        const auto fp = max_eac(Ray{-1,0,std::tan(k*std::numbers::pi/2624)}.unit(),field);
        expect(std::abs(fp.first.x-(655.5+k+(k>0 ? 64 : 0))) < 1e-6 &&
              fp.blend == 0 && std::abs(fp.u)<1e-6, "outer tile uses the correct single copy");
    }

    matcher.reset();
    const Seam& osmo = matcher.match(false,true,[](int row,auto& a,auto& b) {
        a.fill(100);
        b.fill(row<Seam::rows ? 100 : 230);
    }, [](const Seam&, int, double) { return std::array{8.f,-6.f}; });
    expect(osmo.u[20] == 8 && osmo.v[20] == -6 && osmo.u[300] == 0 && osmo.v[300] == 0,
           "Osmo chroma confidence follows its double-density angular profiles");
    matcher.reset();
    const Seam& conflict = matcher.match(false,false,flat(30,230),colour);
    expect(conflict.u[0] == 0 && conflict.v[0] == 0, "reject poor luma agreement");
    matcher.reset();
    const Seam& ring = matcher.match(false,false,flat(100,100),colour);
    expect(ring.u.back() > 0 && ring.u.back() < 8, "smooth chroma around the ring");
    const auto faded = matcher.match(false,false,flat(30,230),colour);
    expect(faded.u[20] == 6, "decay unreliable chroma gradually");
    matcher.reset();
    const Seam& extreme = matcher.match(false,false,flat(100,100),
        [](const Seam&, int, double) { return std::array{40.f,-35.f}; });
    expect(extreme.u[20] == 12 && extreme.v[20] == -12, "bounded chroma");
    struct Projector {
        Pixel project(Ray, int track) const { return {0,0,track}; }
    };
    const std::array<Projector,2> lenses{};
    const auto front = dual_lens(Ray{1,0,0.01}.unit(),lenses,extreme);
    const auto rear = dual_lens(Ray{1,0,-0.01}.unit(),lenses,extreme);
    expect(front.first.track == 0 && rear.first.track == 1 && front.u > 5 &&
          front.v < -5 && front.u == -rear.u && front.v == -rear.v,
          "opposing X4 corrections include single-lens pixels");
}

void scene_changes(SeamMatcher& matcher) {
    // A vertical split can move or brighten without invalidating history.
    const auto before = [](int, double x, double) { return x < 0.5 ? 24.f : 144.f; };
    const auto after = [](int, double, double y) { return y < 0.5 ? 96.f : 224.f; };
    const auto transition = [&](auto next, bool cut) {
        matcher.reset();
        const auto observe = [&](auto scene) {
            matcher.observe([&](int track, int index) {
                const auto [x,y] = SeamMatcher::scene_uv(index);
                return scene(track,x,y);
            });
        };
        observe(before);
        matcher.match(true,false,flat(30,230));
        observe(next);
        const Seam& current = matcher.match(true,false,flat(100,100));
        if (cut) {
            expect(current.bias[0] == 0 && current.extra_feather[0] == 0 &&
                  current.offset[0] == 0 && current.cut[0] == 0, "fresh match on hard cut");
        } else {
            expect(current.bias[0] > 0 && current.extra_feather[0] > 0, "keep seam history");
        }
    };
    transition(before,false);
    transition([&](int t,double x,double y) { return before(t,1-x,y); },false);
    transition([&](int t,double x,double y) { return before(t,x,y)+60; },false);
    transition([&](int t,double x,double y) { return t ? before(t,x,y) : after(t,x,y); },false);
    transition(after,true);
}

void motion(SeamMatcher& matcher) {
    for (int shift : {-2,2}) {
        matcher.reset();
        for (int frame=-1; frame<=1; ++frame) {
            const Seam& field = matcher.match(false,false,[&](int, auto& a, auto& b) {
                for (int i=0; i<SeamMatcher::profile_size; ++i) {
                    a[i] = i < 16+frame+shift ? 40.f : 180.f;
                    b[i] = i < 16+frame-shift ? 40.f : 180.f;
                }
            });
            expect(std::abs(field.offset[0]/Seam::pitch-shift)<0.1, "track moving edge in either direction");
            expect(std::abs(field.cut[0])+std::abs(field.offset[0]) <= 14.001*Seam::pitch,
                  "cut fits within shifted overlap");
        }
    }
}

void tiles(SeamMatcher& matcher) {
    matcher.reset();
    const Seam& field = matcher.match(true,false,[](int row, auto& a, auto& b) {
        a.fill(100);
        b.fill(100+8*((row%Seam::rows)/Seam::tile_rows));
    });
    for (int i=0; i<Seam::rows; ++i)
        expect(std::abs(field.bias[i]-8*(i/Seam::tile_rows))<1e-4, "tile exposure stays independent");
    for (Ray ray : {Ray{-1,0,0}, Ray{1,0,0}, Ray{0,-1,0}, Ray{0,1,0}}) {
        const auto fp = max_eac(ray,field);
        expect(fp.blend == 0.5 && fp.first.track == fp.second.track &&
              fp.second.x-fp.first.x == 64, "MAX uses both copies at each side join");
    }
    // Simulate severe parallax in just one tile. The other three should
    // retain the narrow blend, even where the rows are adjacent in memory.
    matcher.reset();
    const Seam& conflict = matcher.match(true,false,[](int row, auto& a, auto& b) {
        a.fill(30);
        b.fill((row%Seam::rows)<Seam::tile_rows ? 230.f : 30.f);
    });
    expect(conflict.extra_feather[95] > 0 && conflict.extra_feather[96] == 0, "local MAX feather");
    const auto wider = max_eac(Ray{-1,0,0.01}.unit(),conflict);
    expect(wider.blend > 0.5 && wider.blend < 1, "occluded overlap blends gradually");
    Seam tight = conflict;
    tight.offset.fill(20);
    tight.cut.fill(8);
    for (int k=-32; k<=32; ++k) {
        const auto fp = max_eac(Ray{-1,0,std::tan(k*std::numbers::pi/2624)}.unit(),tight);
        if (fp.blend>0)
            expect(fp.first.x <= 686 && fp.second.x >= 689, "blend samples remain inside duplicated strip");
    }
    matcher.reset();
    expect(matcher.match(true,false,flat(100,100)).extra_feather[0] == 0, "width resets on seek");
}

void run() {
    auto matcher = std::make_unique<SeamMatcher>();
    interpolation();
    exposure(*matcher);
    motion(*matcher);
    tiles(*matcher);
    chroma(*matcher);
    scene_changes(*matcher);
}
}  // namespace seam_tests

}  // namespace

int main() {
    test_playback_basic_and_presence();
    test_paused_refresh_and_seek();
    test_regressions();
    test_seek_taps_holds_and_scrub();
    test_loop_end_error_and_images();
    test_volume();
    test_home();
    test_formats();
    seam_tests::run();
    test_media_input_settings();
    std::cout << (g_checks - g_failures) << "/" << g_checks << " core checks passed\n";
    if (g_failures != 0) {
        std::cerr << g_failures << " core check(s) failed\n";
    }
    return g_failures == 0 ? 0 : 1;
}
