# 0006 · Local camera originals in the Web player

Accepted. Extends [direct camera playback](0005-direct-camera-playback.md) to flat WebGL 2 viewing.

## Decision

Keep the Godot sphere, controls, playlist and C++ transport. Add a browser-specific adapter for two single-file camera layouts, Insta360 X4 8K30 and GoPro MAX H19 5.6K30. A browser needs a secure context, WebCodecs HEVC Main at both tracks' coded dimensions, stereo AAC and Web Audio. Reject unsupported files or missing codecs before replacing the current item.

Retain each user-selected File for the session. The virtual filesystem holds only a one-byte listing marker for each camera recording. Read local ranges for the movie index, calibration, motion and compressed packets. Keep chunk offsets as exact JavaScript numbers even for files beyond 4 GiB. The WASM indexer validates nonfragmented, one-sample-per-chunk recordings with matched timestamps, zero composition offsets and sync tables. It skips unrelated tracks. Share X4 calibration and acceleration parsing and MAX GPMF gravity with native playback.

Use two VideoDecoders, a bounded presentation queue and a Web Audio clock. Seek from a common keyframe. Invalidate the old queue on seek or close and release decoded surfaces. Upload matching pairs through WebGL directly into Godot-owned textures. Godot 4.8 exposes native texture identifiers but has no built-in VideoFrame upload. The scoped JavaScriptBridge adapter resolves these through the export's Emscripten texture table. Retest this interface when changing export templates.

The original factory-only alignment left visible steps along X4 edges. Refine X4 lens parameters on the first displayed pair with the shared C++ search and a one-time 960 × 960 RGB preview of each lens. Use those same parameters for profile locations and full-resolution rendering.

For each displayed X4 or MAX pair, sample three pairs of profiles and two interior scene grids from the uploaded textures in one WebGL point draw. Convert the RGB samples to full-range BT.709 YUV. Read a 66 × 1,160 RGBA8 strip (306,240 bytes) into the shared [seam matcher](0005-direct-camera-playback.md#seam-correction). Each adjacent pair of pixels holds both views. Keep the centre and both neighbouring lines separate for two-dimensional alignment. Interpolate their chroma after alignment to avoid a second readback.

Pass 384 geometry and exposure vectors followed by 384 [color and blend corrections](0009-seam-correction.md) to Godot in one packed array. The shader converts the correction to RGB for the browser. Clear matching history on seek or a paired scene change and free the adapter-owned GL resources and WASM matcher on close. The synchronous read keeps corrections paired with the frame and can stall the render thread. To keep packet reads moving during uploads and readback, read up to two video pairs and four AAC packets concurrently within the existing queue limits. Submit packets in timestamp order and discard pending results after a seek. Measure headset pacing separately. The display textures retain full coded dimensions.

Browser OSV support remains open. [ADR-0008](0008-browser-video.md) adds ordinary browser video. [ADR-0007](0007-browser-vr.md) adds WebXR sessions and camera playback help.

## Verification

The Pages workflow checks the camera picker, rejection of a malformed recording, and continued image, Theora and VR180 playback. A local Chrome installation with working HEVC can also run the full camera test. Set NODE_PATH to a folder containing playwright-core and pngjs. Supply the original MAX and X4 paths after the export folder in `node tests/web_export.js build/web/release PATH_TO_MAX PATH_TO_X4`. The test checks both decoded views, audio scheduling, pause, seek, resume, switching, and a late seek on the long 8K fixture. Keep originals and test captures outside Git.
