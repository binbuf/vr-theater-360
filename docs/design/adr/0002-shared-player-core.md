# 0002 · Share one C++20 player core across native and web builds

Accepted on 2026-12-28. Implementation is pending.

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
