# 0002 · Share one C++20 player core across native and web builds

Accepted on 2026-12-28. M1 shared-foundation implementation started on 2026-12-28; see [Implementation status](#implementation-status) below for what is wired and what remains.

## Context

The current player distributes playback, home, input and media rules across GDScript scenes. A second decoder for the browser and new media sources need the same behavior when a seek, room change, permission prompt or headset event interrupts playback. The existing Web preset disables extensions and threads. The static site must work without cross-origin isolation.

## Decision

Keep one engine-independent C++20 implementation in `src/core/`. Compile it for native targets and, with Emscripten, as a standalone WebAssembly module for the browser. Keep [the fixed-seat rendering decision](0001-fixed-seat-home.md) in effect.

| Owner | Responsibilities |
| --- | --- |
| C++ core | Playback intent, observed transport state, pause reasons, loop and seek rules, gain and mute, room selection, screen fit and yaw, projection detection, input profile selection, media capabilities, playlist order, import state and settings validation, serialization and migration |
| Native bindings in `src/gdextension/` | Thin Godot wrappers that accept commands, deliver backend observations and expose read-only snapshots, getters and signals. Wire scene dependencies through properties or explicit references. |
| Web bridge | Load the same core as a self-hosted WASM module. Expose equivalent commands and snapshots through a small JavaScript API accessible from Godot's `JavaScriptBridge`. Package the module with the site and allow WASM compilation in the content security policy. |
| Godot presentation and platform adapters | Render scenes, sky, media surfaces and controls. Manage menu focus, dialogs, input devices, haptics, resource loading, decoders, permission prompts, media enumeration and storage I/O. |

The UI submits commands such as `open_media`, `select_room`, `begin_seek`, `release_seek` and `toggle_mute`. The core issues backend requests. Adapters report observations such as load completion, actual transport state, errors and presence. Bind asynchronous results to the active request so late events cannot change a replacement file or seek. A request to play alone cannot establish that playback started.

Advance hold and repeat behavior using elapsed time independently of rendering frequency. Batch media listings and use coarse snapshots across both bridges. Keep full video frames out of the command interface. Pass bounded samples to the detection algorithm when metadata alone is insufficient. Keep Godot scene changes and signal delivery on the main thread.

## Consequences

Native and browser builds share transition tests and behavior. The web build gains an additional compilation and packaging step. Exercise the same cases in native unit tests, through Godot bindings and through the WASM bridge. Migrate each rule with its callers so no second authoritative implementation remains in GDScript.

The WASM bridge carries state. Browser video still needs a separately validated path into Godot's WebGL 2 textures. A web extension or custom renderer integration for that path remains an open engineering question. If the pinned toolchain cannot support the bridge, revisit this decision before introducing another implementation.

See [player behavior](../player.md) and [media access and platform validation](../media-access.md).

## Implementation status

Implemented for the native M1 foundation:

- `src/core/` contains the engine-independent C++20 playback state machine, seek/hold/scrub rules, volume curve and mute, home/seat selection and calibrated screen fit, media capability/filtering/playlist/recents policy, input-profile policy, and settings schema/serialization. `tests/core/test_main.cpp` exercises the state transitions, regressions and policies (161 checks).
- `src/gdextension/` provides thin `VRPlayerCore`, `VRHomeCore`, and `VRMediaCore` RefCounted wrappers with command/snapshot methods. The Windows x86_64 debug/release builds are produced by `tools/build_gdextension.py`; the manifest is `addons/vrplayer_core/vrplayer_core.gdextension`.
- `scripts/core/` is the platform-neutral presentation adapter. It resolves the GDExtension classes through `ClassDB` on native builds and forwards to the WASM bridge through `JavaScriptBridge` on Web. No scene script statically references a GDExtension class, so scripts parse without the native extension (`tests/no_extension.gd`).
- `scenes/video_node.gd` executes backend commands against `VideoStreamPlayer`, reports observations back to the core, and uses the guarded muted native refresh path for paused seeking with frame-confirmation/pending-preview handling. `scenes/home.gd`, `scenes/root.gd`, and the rebuilt menu consume core snapshots/commands.
- `src/web/bridge.cpp` and `web/bridge.js` compile the same core with Emscripten as a standalone WASM module exposing JSON-string calls. The Godot Web export includes `web/vrplayer_core.js`, `web/vrplayer_core.wasm` and `web/bridge.js`; the adapter loads them from `res://web/` through `JavaScriptBridge` and waits for the bridge before binding root state. `web/test_bridge.js` passes under Node and a clean Web export succeeds. WebXR was subsequently added in [ADR-0007](0007-browser-vr.md). The flat Web player keeps the Theora/image path and adds the camera adapter in `web/camera.js`.

- The shared media core resolves filename hints and analyzes bounded luminance samples for projection and stereo. GDScript supplies decoder frames, renders the selected mesh and eye packing, and fades the environment when crossing the Flat boundary.
- Windows x86_64 and Android ARM64 extension builds have been exercised locally. Use the host debug extension for editor import and the matching target extension for native exports.

Remaining integration and validation work

- Linux x86_64 and ARM64 export with the [optional decoder](0004-native-media-compatibility.md). Validate universal macOS outputs, Steam Frame hardware and Android hardware playback.
- [Browser MP4/WebM playback](0008-browser-video.md) uses the same core. Physical WebXR session and input tests remain open. The flat Web build also supports two camera layouts through [WebCodecs and WebGL](0006-browser-camera-playback.md).
- Runtime input-device detection and the gaze-only menu flow are not wired into the native menu yet; only the core input-profile policy exists. Pointer input still uses the existing `MenuView` injected-mouse path rather than a new multi-profile pointer adapter.
- OpenXR presence is wired in `root.gd`; hardware validation on a headset remains required. Cardboard/MobileVR has no backend yet.
- Settings/recents persistence is implemented through the core serializer and menu file I/O; Android/browser storage adapters remain open.
