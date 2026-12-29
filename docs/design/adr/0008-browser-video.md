# 0008 · Local video in the browser

Accepted. Extends [web camera playback](0006-browser-camera-playback.md) and [WebXR](0007-browser-vr.md).

## Decision

For MP4, M4V, MOV, WebM and MKV, use an offscreen HTML video element with an object URL for the selected File. The browser handles demuxing, decoding, audio and timing. Godot 4.8 ships Theora support and the web export lacks the optional native FFmpeg addon. Keeping the original File in the browser avoids a full copy in WASM memory. A one-byte marker represents the file in the session playlist. Revoke the URL and release the decoder on replacement, cancellation or shutdown. Keep Theora and camera originals on their existing paths.

The shared C++ core owns the list of candidate extensions and playback decisions. Commit a replacement after its first decoded frame uploads successfully. Report unsupported video in Files and keep the current item available. Confirm play once the browser resolves the play request. Ignore stale requests and let the core handle a blocked start with **Tap to play**. Use the browser clock for position and wait for a new upload after seeking while paused.

Use the existing WebGL upload adapter and one Godot texture at the decoded display size. Mark frames ready with `requestVideoFrameCallback` when available and fall back to media time changes. Both XR eyes sample this texture through the standard display materials. Keep manual display controls, saved profiles and filename hints. Read optional spherical and stereo hints from MP4-family movie boxes up to 8 MiB, skipping video payloads. Auto-detection can request a small canvas sample up to 384 pixels across.

## Limits and verification

The browser and device determine available video and audio codecs. Unsupported audio can be silent. Some files lack accessible spatial tags or start on a black frame. Check the layout in Display. Physical headset performance and compatibility remain pending.

The Pages workflow runs `node tests/web_export.js` with Chrome, FFmpeg, playwright-core and pngjs. It generates H.264/AAC MP4 and VP9/Opus WebM clips locally, checks rejection, autoplay recovery, transport and paused frame updates, and tests stereo MP4 in simulated WebXR. Keep recordings and generated fixtures outside source control.
