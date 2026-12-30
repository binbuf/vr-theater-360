# ADR 0005 · Direct playback of dual-track camera recordings

Accepted design, 2026-12-28. Implemented in the optional native decoder. Device qualification is pending. Supersedes the offline-only part of [ADR 0004](0004-native-media-compatibility.md).

## Decision

Play supported originals in place. Keep the desktop converter as an optional **Export to MP4** action. Start with the [three validated recording layouts](../media-access.md#camera-imports) on Windows and Linux x86-64. Both tracks describe one sphere. They must be synchronized even when rendering only one eye. Ordinary video stays on Godot's `VideoStreamPlayer`.

Implement a C++20 camera backend inside the optional FFmpeg extension. Keep FFmpeg out of the shared core. Share the recording parsers, calibration and projection reference with the exporter. Separate format validation from the exporter's whole-recording motion scan. Use the existing `PlayerCore` command and observation protocol. GDScript handles controls and presentation only.

## Decode and presentation

- A demux worker owns one playback `AVFormatContext`, two video decoders and stereo AAC decode. Select streams by role and validated metadata, ignoring thumbnails. Isolate D3D11VA, VAAPI and software selection behind a decode provider. Preserve `VRPLAYER_SOFTWARE_DECODE=1`. On decoder failure, restart both tracks from a common sync point or report failure.
- Compare timestamps in a common time base after decoder reordering. Each load owns an isolated queue. Publish both lenses as one set of staged planes stamped with presentation time, gravity, color range and seek generation. Bound the ready queue to 2–4 pairs within a byte budget. Also bound unmatched frames, audio and work in flight. Use backpressure and discard late pairs together. Drain both decoders before accepting a one- or two-frame unmatched tail. Reject persistent gaps. Never display a stale lens beside a new one.
- Feed a preallocated PCM ring into Godot’s `AudioStreamGeneratorPlayback` in 1,024-sample blocks from C++. The pinned godot-cpp bindings do not expose the custom audio mix callback. Godot handles device resampling and the audio thread. Estimate audible time from media sample timestamps, mix progress and output latency. Account for queued audio, resampling, pause and underruns. Samples submitted to the mixer can precede audible output. Freeze and rebuffer on starvation. Keep the headset rendering the latest complete pair at its own refresh rate.
- On seek or loop, invalidate prior work, flush audio and video and look up motion by absolute frame number, seek back to a decodable point for both tracks and decode forward. Prime audio at the target. A paused `RefreshFrame` presents one matching pair silently and acknowledges the current generation and serial only after presentation. Cancellation, resume and newer requests invalidate the acknowledgment. Avoid the standard player's 150 ms preview timeout for this asynchronous path.
- Cancel and join workers on close. Perform scene, signal and UI work on the main thread. Drain pending render work before releasing resources.

## Motion and calibration

Read MAX GPMF and Osmo attitude packets inline into a bounded time window. Select the validated DJI metadata stream and retain initial lens calibration across seeks. Index MAX groups by packet PTS and actual GRAV count, using the video rate to find the nearest sample. Never stretch a short final group to the container duration.

On a seek outside that window, use a worker-owned metadata-only context with other streams discarded. Seek backward in motion time units and read the covering packet and its neighbor within a bounded budget. Validate coverage before use. Do not carry gravity from before a seek across an unrelated cut. Allow a one-frame hold at the tail. If coverage fails, report unavailable leveling and offer the unlevelled view. Smoothing after missing metadata remains pending. Keep sample timing distinct from any cosmetic interpolation.

The MAX fixture has 2,239 and 2,238 video frames with 2,238 matching timestamps. Its 74 groups of 30 samples and final group of 17 yield 2,237 gravity vectors. Present the final complete pair with the last gravity vector and discard the unmatched video tail.

Read the X4 directory, calibration and timed motion trailer off the main thread. Refine X4 factory calibration once on the decode worker before publishing the first pair. This replaces the asynchronous 0.4 second calibration transition so that the matcher and shader always use the same pose. Apply the [local cache policy](../media-access.md#direct-camera-playback) only as an optimization.

## Seam correction

Estimate disparity from the original luma planes on the decode worker. Compare short radial profiles at 384 points around the lens ring, or 96 rows per MAX side tile. For the Osmo also search small angular offsets along the ring. Dynamic programming penalizes abrupt changes, closes the ring and keeps MAX faces independent. Smooth the field spatially and temporally. Clear temporal history on seek, loop or a detected scene change on both tracks. Estimate a limited exposure correction from the residual.

The first X4 and MAX matcher averaged three lines into one profile and could only correct radial shifts. Retain all three lines for each view. Use the average for the coarse radial search and interpolate a well-defined minimum between samples. Then fit a small two-dimensional optical flow correction using the radial and transverse brightness gradients. Weight large residuals less and regularize weak texture. Limit the update to half a sample radially and three quarters of a sample along the join. Apply opposite rotations on the X4 ring or opposite vertical offsets inside each MAX tile. The Osmo keeps its wider angular search.

Estimate exposure from the fractional alignment. Limit the overall luma correction to 32 code values on MAX and 12 on dual fisheye, divided equally between the two views. Smooth disparity over a shorter distance than exposure. Route the transition through regions where both brightness and gradients agree. Penalize distance from centre, abrupt turns and temporal changes. Keep both samples and the feather inside the available overlap.

The initial 0.14° transition and freely moving cut made the join more visible in playback despite lower average luma error. The subsequent quarter-step movement limit still allowed transient motion at occlusions. Limit cut movement to one eighth of a profile step per frame, subject to overlap bounds. Check both movement and brightness disagreement across a sequence. Inspect fine detail, moving foreground and the camera mount separately. Where the lenses see different surfaces throughout the overlap, neither optical flow nor a different path can recover the missing view.

Publish the field with the corresponding frame pair. Interpolate it in camera coordinates, warp the views symmetrically and taper the correction away from the join. The dual-lens smooth transition spans about 0.29° (6.1 pixels at 7680 pixels per turn). MAX starts at 5 tile pixels and widens locally where the views disagree. [ADR 0009](0009-seam-correction.md) describes the bounds, local chroma correction and scene detection. The offline exporter uses the same matcher and projection rules. Near objects, occlusions, exposure changes and fast motion can still leave a step or local distortion.

## Texture transport and projection

1. **Stage planes.** Start with hardware readback or software frames. Pack each lens as NV12 or P010LE, respecting strides. Interleave planar chroma and left-align software 10-bit samples by six bits, including tightly packed luma rows. Reuse staging buffers and measure copies, including Godot copy-on-write. Skip CPU RGB conversion and the intermediate video viewport.
2. **Upload a complete set.** Start with two sets of four textures. On the global RenderingDevice's render thread, check sampling and update usage, create R8/RG8 or R16/RG16 UNORM textures, wrap in `Texture2DRD` and use `texture_update`. Publish all four together with matching uniforms only on success. Detach wrappers before freeing extension-owned RIDs. For Compatibility use reusable R8/RG8 images and `ImageTexture.update`. Convert P010 to 8-bit using its high byte on this path and disclose reduced precision.
3. **Project visible fragments.** Use high precision and analytic coordinates from the C++ camera models. Convert Godot rays to right/down/forward, apply the live horizon basis, then map X4 or Osmo lenses or MAX EAC faces. Blend only the overlap and clamp samples within face bounds. Avoid interpolating a UV lookup across face discontinuities. Treat planes as data. Recover P010 code values with the high-bit alignment accounted for, apply range, matrix and transfer once, and verify renderer output against full- and limited-range BT.709 references.
4. **Retire safely.** Separate acquisition, presentation and retirement. Reuse buffers only after the consumer releases them. Defer GPU interop until profiling warrants it. Vulkan handles and external texture creation alone cannot establish compatible plane views, queue ownership, image layout or completion. Imported decoder surfaces must remain referenced until explicit GPU completion. A fixed frame delay cannot guarantee safety. Retain staged uploads when interoperability is unavailable.

## Implementation and qualification order

1. Extract shared probe and timing logic. Test mismatched tails, grouped metadata, stale generations, corrupt input and repeated seeks with native fixtures. Preserve offline export tests.
2. Integrate native decode, clock and texture transport. Compare software and hardware output on Forward+ and Compatibility. Measure decode, readback, packing, upload and rendering separately.
3. Wire Files, history, playlist, paused scrubbing, playback controls and optional export per [media access](../media-access.md#direct-camera-playback). Exercise missing-addon and failed-load paths.
4. Run five minutes per supported configuration, looping short clips. Record device, source, renderer, refresh, thermal state and memory. Test 20 seeks and 10 open/close cycles. Qualify Linux ARM64 separately on Steam Frame. Desktop decoder benchmarks alone cannot qualify a headset.

| Measure | Initial desktop and PCVR target |
| --- | --- |
| Headset pacing | At least 99% of frames within the actual refresh budget |
| Main-thread work | At most 2 ms p95 per uploaded pair |
| Playback loss | At most 0.5% missed scheduled pairs, zero single-lens updates. Count intentional cadence skips separately, including 100 fps on 90 Hz |
| Pair and motion timing | At most half a source frame between tracks and one frame of gravity error |
| Audible offset | At most 40 ms steady, 80 ms during seek recovery |
| First frame and seek | Cold open within 1 s on local SSD or 2.5 s on a measured share. Seek including paused preview within 500 ms |
| GPU projection | At most 0.5 source pixel maximum and 0.15 mean against the double reference. Test face selection, seam weights, poles and equivalent edge directions separately |
| Lifetime | Stable RAM and VRAM after warmup, no leaked RIDs or frame references |

These are release targets. Use `python tools/verify.py --full --compatibility` with one `--camera-sample PATH` per layout. The direct test checks opening through Files, playback, interrupted paused seeks, paired timestamps, horizon availability, switching, rejection and loop restart. It compares matching paused views, including both unlevelled side seams, across renderers. Local fixtures and frame captures stay outside Git.

On the tested Godot 4.8 Vulkan build, `Texture2DRD` exposes the second R8G8_UNORM channel in alpha. Read red and alpha for that combination. R16G16_UNORM and Compatibility RG8 use red and green. A texture creation test alone misses this distinction.

For a sustained check, set `VRPLAYER_CAMERA_STRESS=1` and run Godot with `--xr-mode off --path . --resolution 960x540 --script tests/direct_camera.gd -- PATH` on a single fixture. This adds 20 seeks, 10 reopen cycles and five minutes of playback. The Windows RTX 4080 X4 run at 960 × 540 in Forward+ displayed 8,972 pairs and skipped three with no generator underruns. Godot reported stable video memory during the run. This measures desktop presentation only.

Windows short playback checks cover all three layouts on both renderers. A headless Linux x86-64 release harness exercised software decoding for all three. The Linux ARM64 export started under emulation. Full GPU coordinate-error analysis, instrumented end-to-end audio latency, sustained pacing across other configurations and physical headset qualification remain separate checks. Software decoding may miss real time on demanding footage. No persistent calibration cache or zero-copy transport is enabled.
