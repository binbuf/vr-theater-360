# 0006 · Local camera originals in the Web player

Accepted. Extends [direct camera playback](0005-direct-camera-playback.md) to flat WebGL 2 viewing.

## Decision

Keep the Godot sphere, controls, playlist and C++ transport. Add a browser-specific adapter for two single-file camera layouts, Insta360 X4 8K30 and GoPro MAX H19 5.6K30. A browser needs a secure context, WebCodecs HEVC Main at both tracks' coded dimensions, stereo AAC and Web Audio. Reject unsupported files or missing codecs before replacing the current item.

Retain each user-selected File for the session. The virtual filesystem holds only a one-byte listing marker for each camera recording. Read local ranges for the movie index, calibration, motion and compressed packets. Keep chunk offsets as exact JavaScript numbers even for files beyond 4 GiB. The WASM indexer validates nonfragmented, one-sample-per-chunk recordings with matched timestamps, zero composition offsets and sync tables. It skips unrelated tracks. Share X4 calibration and acceleration parsing and MAX GPMF gravity with native playback.

Use two VideoDecoders, a bounded presentation queue and a Web Audio clock. Seek from a common keyframe. Invalidate the old queue on seek or close and release decoded surfaces. Upload matching pairs through WebGL directly into Godot-owned textures. Godot 4.8 exposes native texture identifiers but has no built-in VideoFrame upload. The scoped JavaScriptBridge adapter resolves these through the export's Emscripten texture table. Retest this interface when changing export templates.

The shader samples browser-converted RGB and uses the same sphere projection, horizon, zoom and narrow join as native playback. Per-frame luma matching and first-pair calibration refinement remain native features. Reading back both full-size GPU images for CPU matching would defeat the direct texture upload path. Browser support for OSV and ordinary MP4/WebM remains separate work. [ADR-0007](0007-browser-vr.md) adds WebXR sessions and camera playback help.

## Verification

The Pages workflow checks the camera picker, rejection of a malformed recording, and continued image, Theora and VR180 playback. A local Chrome installation with working HEVC can also run the full camera test. Set NODE_PATH to a folder containing playwright-core and pngjs. Supply the original MAX and X4 paths after the export folder in `node tests/web_export.js build/web/release PATH_TO_MAX PATH_TO_X4`. The test checks both decoded views, audio scheduling, pause, seek, resume, switching, and a late seek on the long 8K fixture. Keep originals and test captures outside Git.
