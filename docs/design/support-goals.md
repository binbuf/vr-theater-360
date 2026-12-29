# VR support goals

The MVP opens in a seated home theater. The viewer can switch to the living room or pool patio and look in any direction. Each location has one fixed eye point. Walking, teleporting within a room, and room-scale parallax are outside the MVP.

The [player controls](player.md) and [media access design](media-access.md) describe the target behavior. The [shared core decision](adr/0002-shared-player-core.md) defines the migration from the current GDScript player; M1 shared-foundation status is tracked there. Platform investigations gate their own features independently of the shared desktop controls. As of 2026-12-28, the native menu, playback/seek/volume core, seat selection, filesystem Media Browser, settings/recents, projection and stereo detection, room fading, and OpenXR presence path are implemented; physical WebXR testing, Android/Cardboard providers, and hardware validation remain open. Desktop [camera imports](media-access.md#camera-imports) are available for three specific recording layouts.

| Target | Goal | Current path and gaps |
| --- | --- | --- |
| Browser VR (WASM) | Enter and exit immersive VR from a user gesture on WebXR-capable browsers. Keep mouse and touch viewing available without XR. | The Pages workflow tests flat playback and [WebXR](adr/0007-browser-vr.md) with a simulated browser runtime in Chrome. Actual headset input, wear events and performance need device tests. Web supports [browser-decodable video](adr/0008-browser-video.md), Theora and direct X4 INSV and MAX .360 with WebCodecs HEVC and AAC. |
| Standalone VR | Run on an untethered headset, including Quest and Pico, with local playback, head tracking and controller selection. | Android OpenXR presets and vendor integrations exist. The shared ARM64 extension compiles in debug and release configurations. Validate actual device builds, file access, sustained frame times and resume behavior per headset. |
| Android phone VR | Support Cardboard-style viewers with gyroscope tracking, per-eye optics and a single-button or gaze-driven interface. | The regular Android APK is flat. A phone viewer needs a dedicated stereo, distortion and sensor path plus viewer calibration. The standalone OpenXR presets do not cover this. |
| PCVR | Run from a native PC build against an OpenXR runtime, including tethered or streamed headsets. | OpenXR detection and controller input exist. Validate runtime selection, both eyes, recentering and fallback to desktop when no headset is available. |
| Steam Frame | Target an on-device Linux ARM64 OpenXR build first. Evaluate the Android APK as a fallback and PC streaming through the PCVR build. | The `Linux ARM64` export preset and `build.sh`/`build.ps1` `steamframe` target exist. The core and optional decoder compile for Linux ARM64. The exported player starts headlessly in ARM64 emulation. Physical OpenXR, hardware decode and performance remain unverified. Test filesystem access, controller bindings, haptics, eye tracking when available, refresh rates and sustained playback on hardware. Benchmark foveation before enabling it. |
| Flat desktop | Preserve Windows, Linux and macOS viewing with keyboard, mouse and gamepad controls. | Windows and Linux can load an optional FFmpeg addon. Retain macOS image, MPO and Theora playback and verify the universal export. |

## Direct camera playback

The optional addon implements [direct playback](adr/0005-direct-camera-playback.md). Qualify each layout, renderer and decoder separately. Windows short tests cover the three validated recordings. Linux x86-64 headless checks exercise the release decoder on all three. Linux builds still need device qualification. Keep the Linux ARM64 build portable and experimental until Steam Frame hardware measurements establish supported modes. Existing import results and hardware decode throughput do not establish real-time playback support. Other platforms retain their current codec limits.

## Shared acceptance criteria

- Start facing the theater screen. Switch seats without restarting playback. Look behind, above and below the seat without gaps or forced camera motion. Recenter and return to the controls with each supported input method.
- Keep the same angular framing in both asset tiers. Use 4096 × 2048 rooms on mobile and web and 8192 × 4096 on desktop. For XR, check [seat depth](adr/0003-seat-depth.md), frame alignment in each eye and pointer visibility over dark and bright controls. Keep only the selected panorama resident after a switch. Check peak memory during a switch while decoding video.
- Fit flat media to each screen at default zoom. Verify mono, SBS, top-bottom, cropped equirectangular, 360°, EAC, fisheye, dual fisheye and standard cubemap content with known left/right test patterns. Confirm that immersive playback covers the intended field of view and returns to the selected room.
- Check launch, file selection, playback, pause, seeking, volume, suspend and resume on physical devices. Record the device, OS, runtime/browser, decoder, refresh rate, frame timing and thermal behavior before declaring support.

See [the fixed-seat decision](adr/0001-fixed-seat-home.md) for the rendering tradeoffs and [the player README](../../README.md) for the build matrix.
