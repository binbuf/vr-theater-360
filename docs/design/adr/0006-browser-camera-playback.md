# 0006 · Local camera originals in the Web player

Accepted. Extends [direct camera playback](0005-direct-camera-playback.md) to flat WebGL 2 viewing.

## Decision

Keep the Godot sphere, controls, playlist and C++ transport. Add a browser-specific adapter for two single-file camera layouts, Insta360 X4 8K30 and GoPro MAX H19 5.6K30. A browser needs a secure context, WebCodecs HEVC Main at both tracks' coded dimensions, stereo AAC and Web Audio. Reject unsupported files or missing codecs before replacing the current item.

Retain each user-selected File for the session. The virtual filesystem holds only a one-byte listing marker for each camera recording. Read local ranges for the movie index, calibration, motion and compressed packets. Keep chunk offsets as exact JavaScript numbers even for files beyond 4 GiB. The WASM indexer validates nonfragmented, one-sample-per-chunk recordings with matched timestamps, zero composition offsets and sync tables. It skips unrelated tracks. Share X4 calibration and acceleration parsing and MAX GPMF gravity with native playback.

Use two VideoDecoders, a bounded presentation queue and a Web Audio clock. Seek from a common keyframe. Invalidate the old queue on seek or close and release decoded surfaces. Upload matching pairs through WebGL directly into Godot-owned textures. Godot 4.8 exposes native texture identifiers but has no built-in VideoFrame upload. The scoped JavaScriptBridge adapter resolves these through the export's Emscripten texture table. Retest this interface when changing export templates.

The original factory-only alignment left visible steps along X4 edges. Refine X4 lens parameters on the first displayed pair with the shared C++ search and a one-time 960 × 960 RGB preview of each lens. Use those same parameters for profile locations and full-resolution rendering.

For each displayed X4 or MAX pair, gather three pairs of luma profiles from the uploaded textures in one WebGL point draw. Keep the centre and both neighbouring lines separate for the two-dimensional alignment step. Read a 33 × 1,152 RGBA8 strip (152,064 bytes) into the shared [seam matcher](0005-direct-camera-playback.md#seam-correction). Pass the 384 radial shifts, tangential shifts, exposure differences and cut positions to Godot in one packed array. Clear matching history on seek and free the adapter-owned GL resources and WASM matcher on close. The synchronous read keeps corrections paired to their frame and can stall the render thread. Measure headset pacing separately. The shader applies exposure to all RGB channels on Web and to luma on native. The display textures retain the full coded dimensions.

Browser OSV support remains open. [ADR-0008](0008-browser-video.md) adds ordinary browser video. [ADR-0007](0007-browser-vr.md) adds WebXR sessions and camera playback help.

## Verification

The Pages workflow checks the camera picker, rejection of a malformed recording, and continued image, Theora and VR180 playback. A local Chrome installation with working HEVC can also run the full camera test. Set NODE_PATH to a folder containing playwright-core and pngjs. Supply the original MAX and X4 paths after the export folder in `node tests/web_export.js build/web/release PATH_TO_MAX PATH_TO_X4`. The test checks both decoded views, audio scheduling, pause, seek, resume, switching, and a late seek on the long 8K fixture. Keep originals and test captures outside Git.
