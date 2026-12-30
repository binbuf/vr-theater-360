/* Node test for the shared core WASM bridge: node web/test_bridge.js */
const assert = require("assert");

(async () => {
  const bridge = await require("../build/web/bridge.js");
  assert.strictEqual(bridge.ready, true);

  // Playback transitions through the WASM bridge.
  const core = bridge.createCore();
  bridge.coreCall(core, "open_media", JSON.stringify(["/tmp/clip.mp4", 1, true, true]));
  let commands = JSON.parse(bridge.coreDrain(core));
  assert.strictEqual(commands.length, 1);
  assert.strictEqual(commands[0].type, 0);
  let snap = JSON.parse(bridge.coreSnapshot(core));
  const gen = snap.generation;
  bridge.coreCall(core, "observe_load_completed", JSON.stringify([gen, true, 120, ""]));
  commands = JSON.parse(bridge.coreDrain(core));
  assert(commands.some((command) => command.type === 1), "load completion requests Play");
  bridge.coreCall(core, "observe_play_confirmed", JSON.stringify([gen]));
  snap = JSON.parse(bridge.coreSnapshot(core));
  assert.strictEqual(snap.transport_playing, true);
  assert.strictEqual(snap.phase, 2);

  // Manual pause, silent paused refresh, presence guard and deferred refresh.
  bridge.coreCall(core, "toggle_play_pause", "[]");
  bridge.coreDrain(core);
  bridge.coreCall(core, "seek_tap", JSON.stringify([1]));
  commands = JSON.parse(bridge.coreDrain(core));
  assert(commands.some((command) => command.type === 4), "paused seek emits RefreshFrame");
  assert(!commands.some((command) => command.type === 1), "paused seek does not emit Play");
  snap = JSON.parse(bridge.coreSnapshot(core));
  assert(Math.abs(snap.position - 30) < 1e-6);
  const refresh = commands.filter((command) => command.type === 4).pop();
  bridge.coreCall(core, "observe_refreshed", JSON.stringify([gen, refresh.serial, 30]));
  snap = JSON.parse(bridge.coreSnapshot(core));
  assert.strictEqual(snap.seeking, false);

  bridge.coreCall(core, "set_presence", JSON.stringify([false]));
  bridge.coreDrain(core);
  bridge.coreCall(core, "seek_tap", JSON.stringify([1]));
  commands = JSON.parse(bridge.coreDrain(core));
  assert(!commands.some((command) => command.type === 4), "no refresh while absent");
  bridge.coreCall(core, "set_presence", JSON.stringify([true]));
  commands = JSON.parse(bridge.coreDrain(core));
  assert(commands.some((command) => command.type === 4), "deferred refresh on presence return");
  assert(!commands.some((command) => command.type === 1), "deferred refresh does not play");

  // Volume mapping and mute.
  bridge.coreCall(core, "set_volume_percent", JSON.stringify([50]));
  snap = JSON.parse(bridge.coreSnapshot(core));
  assert(Math.abs(snap.gain_db - 40 * Math.log10(0.5)) < 0.001);
  bridge.coreCall(core, "set_volume_percent", JSON.stringify([150]));
  snap = JSON.parse(bridge.coreSnapshot(core));
  assert.strictEqual(snap.volume_percent, 100);
  assert.strictEqual(snap.gain_db, 0);
  bridge.destroyCore(core);

  // Paused refresh in flight followed immediately by Play cancels the refresh
  // and seeks before Play, so the resumed transport cannot be paused late.
  const race = bridge.createCore();
  bridge.coreCall(race, "open_media", JSON.stringify(["/tmp/clip.mp4", 1, false, true]));
  bridge.coreDrain(race);
  const raceSnap = JSON.parse(bridge.coreSnapshot(race));
  const raceGen = raceSnap.generation;
  bridge.coreCall(race, "observe_load_completed", JSON.stringify([raceGen, true, 120, ""]));
  bridge.coreDrain(race);
  bridge.coreCall(race, "observe_play_confirmed", JSON.stringify([raceGen]));
  bridge.coreCall(race, "toggle_play_pause", "[]");
  bridge.coreDrain(race);
  bridge.coreCall(race, "seek_tap", JSON.stringify([1]));
  bridge.coreDrain(race);
  bridge.coreCall(race, "toggle_play_pause", "[]");
  let raceCommands = JSON.parse(bridge.coreDrain(race));
  assert(raceCommands.some((command) => command.type === 5), "resume cancels paused refresh");
  assert(raceCommands.some((command) => command.type === 3 && command.value === 30), "resume seeks pending target");
  assert(raceCommands.some((command) => command.type === 1), "resume requests Play");
  bridge.coreCall(race, "observe_play_confirmed", JSON.stringify([raceGen]));
  assert.strictEqual(JSON.parse(bridge.coreSnapshot(race)).transport_playing, true);

  // Auto-pause opt-out keeps playing when presence is lost.
  bridge.coreCall(race, "set_auto_pause_on_presence_loss", JSON.stringify([false]));
  bridge.coreCall(race, "set_presence", JSON.stringify([false]));
  raceCommands = JSON.parse(bridge.coreDrain(race));
  assert(!raceCommands.some((command) => command.type === 2), "auto-pause opt-out emits no Pause");
  assert.strictEqual(JSON.parse(bridge.coreSnapshot(race)).transport_playing, true);
  bridge.destroyCore(race);

  // Home state and latest-request-wins loading.
  const home = bridge.createHome();
  bridge.homeCall(home, "configure", JSON.stringify([[[3.92, 0.388, 4.16], [2.48, 0.244, 3.744], [5.68, 0.828, 7.848]], -1]));
  bridge.homeCall(home, "select_room", JSON.stringify([0]));
  let homeCommands = JSON.parse(bridge.homeDrain(home));
  assert.strictEqual(homeCommands.length, 1);
  bridge.homeCall(home, "observe_room_loaded", JSON.stringify([homeCommands[0].serial, 0, true]));
  bridge.homeCall(home, "select_room", JSON.stringify([1]));
  homeCommands = JSON.parse(bridge.homeDrain(home));
  const serialOne = homeCommands[0].serial;
  bridge.homeCall(home, "select_room", JSON.stringify([2]));
  bridge.homeCall(home, "observe_room_loaded", JSON.stringify([serialOne, 1, true]));
  homeCommands = JSON.parse(bridge.homeDrain(home));
  assert.strictEqual(homeCommands[0].room, 2);
  const fit = JSON.parse(bridge.homeCall(home, "fit_screen", JSON.stringify([0, 16 / 9, 1, 4.16])));
  assert(Math.abs(fit.width - 3.92) < 1e-6);
  assert(Math.abs(fit.width / fit.height - 16 / 9) < 1e-6);
  bridge.destroyHome(home);

  // Media policy, input policy and settings roundtrip.
  const entries = [
    { name: "ep10.mp4", path: "/m/ep10.mp4", is_dir: false, hidden: false },
    { name: "ep2.MP4", path: "/m/ep2.MP4", is_dir: false, hidden: false },
    { name: "notes.txt", path: "/m/notes.txt", is_dir: false, hidden: false },
    { name: "album", path: "/m/album", is_dir: true, hidden: false }
  ];
  const call = (method, ...args) => JSON.parse(bridge.mediaCall(method, JSON.stringify(args)));
  assert.deepStrictEqual(call("detect_format", "trip_360_TB.ogv", "", 0, 0),
    {projection:2, fov:180, cube_layout:0, layout:1, stereo:true, informative:true, swap:false, complete_hints:true, half_resolution:false});
  assert.strictEqual(call("detect_format", "day.mp4", "", 0, 0, "_360_BT").swap, true);
  assert.strictEqual(call("detect_format", "clip_fisheye210_3DH.mp4", "", 0, 0).fov, 210);
  assert.strictEqual(call("photo_tags", Buffer.from('GPano:ProjectionType="equirectangular"').toString("base64")), "_360");
  assert.deepStrictEqual(call("get_capabilities","web_camera").camera_exts, ["insv","360"]);
  assert.strictEqual(call("classify_path","X4.INSV","web_camera"),3);
  assert.strictEqual(call("classify_path","MAX.360","web_camera"),3);
  assert.strictEqual(call("classify_path","DJI.OSV","web_camera"),0);
  for (const ext of ["MP4", "WebM", "mov", "M4V", "mkv", "ogv"])
    assert.strictEqual(call("classify_path", "clip."+ext, "web_camera"), 1);
  assert.strictEqual(call("classify_path", "clip.wmv", "web_camera"), 0);
  const wasm = await require("../build/web/vrplayer_core.js")();
  // Exercise the packed WebGL readback even on CI without HEVC support.
  const matcher = new wasm.WebSeam();
  const map = matcher.configure(null, null);
  assert.strictEqual(map.width, 66);
  assert.strictEqual(map.rows, 1160);
  const strip = new Uint8Array(map.width * map.rows * 4);
  const grid = 3 * 384 * map.width * 4;
  const match = (conflict, cut) => {
    for (let i = 0; i < grid; i += 8) {
      strip.set([100, 128, 128, 255, conflict ? 240 : 100, 136, 122, 255], i);
    }
    for (let i = 0; i < 240; ++i) {
      const value = cut ? (i < 120 ? 96 : 224) : (i % 20 < 10 ? 24 : 144);
      strip[grid + 8*i] = strip[grid + 8*i + 4] = value;
    }
    const bytes = matcher.match(strip, false);
    assert.strictEqual(bytes.byteLength, 384 * 32);
    return new Float32Array(bytes.buffer, bytes.byteOffset + 384 * 16, 4);
  };
  assert.deepStrictEqual([...match(false, false)], [8, -6, 0, 0]);
  assert.deepStrictEqual([...match(true, false)], [6, -4.5, 4.5, 0]);
  assert.deepStrictEqual([...match(false, true)], [8, -6, 0, 0]);
  matcher.delete();

  const box = (type,...data) => {
    const result = Buffer.concat([Buffer.alloc(4),Buffer.from(type),...data]);
    result.writeUInt32BE(result.length);
    return result;
  };
  const equi = Buffer.alloc(20);
  equi.writeUInt32BE(0x40000000,12);
  equi.writeUInt32BE(0x40000000,16);
  const entry = box("avc1",Buffer.alloc(78),box("st3d",Buffer.from([0,0,0,0,2])),
                    box("sv3d",box("proj",box("equi",equi))));
  const table = box("stbl",box("stsd",Buffer.from([0,0,0,0,0,0,0,1]),entry));
  const track = box("trak",box("mdia",box("hdlr",Buffer.alloc(8),Buffer.from("vide")),box("minf",table)));
  assert.strictEqual(wasm.mediaVideoTags(track), "_180_LR");
  assert.strictEqual(wasm.mediaVideoTags(track.subarray(0,track.length-1)), "");
  const caps = call("get_capabilities", "theora_only");
  assert.deepStrictEqual(caps.video_exts, ["ogv"]);
  assert.strictEqual(call("classify_path", "clip.OGV", "theora_only"), 1);
  assert.strictEqual(call("classify_path", "clip.mp4", "theora_only"), 0);
  assert.strictEqual(call("playlist_index_of", ["a", "b"], "b"), 1);
  assert.deepStrictEqual(call("validate_recents", ["a","b"], ["b"]), ["b"]);
  assert.deepStrictEqual(call("add_recent", ["a"], "b", 2), ["b","a"]);
  const filtered = JSON.parse(bridge.mediaCall("filter_entries", JSON.stringify([entries, "desktop_ffmpeg", false])));
  assert.strictEqual(filtered.length, 3);
  assert.strictEqual(filtered[0].is_dir, true);
  const playlist = JSON.parse(bridge.mediaCall("build_playlist", JSON.stringify([entries, "desktop_ffmpeg"])));
  assert.deepStrictEqual(playlist, ["/m/ep2.MP4", "/m/ep10.mp4"]);
  const gaze = JSON.parse(bridge.mediaCall("choose_input_profile", JSON.stringify([{ in_vr: true }])));
  assert.strictEqual(gaze, 6);
  const settings = JSON.parse(bridge.mediaCall("default_settings", "[]"));
  settings.volume_percent = 55;
  settings.muted = true;
  settings.recents = ["/m/a.mp4", "/m/b c.mp4"];
  settings.favorite_folders = ["//nas/films"];
  settings.favorite_media = ["/m/a.mp4"];
  settings.display_profiles = {"/m/a.mp4": {projection:4, fov:210, lens:-0.1}};
  const encoded = JSON.parse(bridge.mediaCall("serialize_settings", JSON.stringify([settings])));
  const decoded = JSON.parse(bridge.mediaCall("parse_settings", JSON.stringify([encoded])));
  assert.strictEqual(decoded.valid, true);
  assert.strictEqual(decoded.volume_percent, 55);
  assert.strictEqual(decoded.muted, true);
  assert.deepStrictEqual(decoded.recents, ["/m/a.mp4", "/m/b c.mp4"]);
  assert.deepStrictEqual(decoded.favorite_folders, settings.favorite_folders);
  assert.deepStrictEqual(decoded.favorite_media, settings.favorite_media);
  assert.deepStrictEqual(decoded.display_profiles, settings.display_profiles);

  console.log("WASM core bridge test passed");
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
