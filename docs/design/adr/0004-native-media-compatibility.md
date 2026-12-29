# ADR 0004 · Optional native video decoding and offline camera import

Accepted 2026-12-28.

[ADR 0005](0005-direct-camera-playback.md) supersedes the offline-only decision for direct camera playback. This ADR still governs conventional video decoding, dependencies and optional camera conversion.

## Context

Godot 4.8 handles still images, Theora and presentation. The former optional video builds lacked codecs needed by recent VR recordings. Some camera containers have two synchronized views of different portions of the sphere. Opening the first stream alone produces an unusable view. The same file extension can cover incompatible camera generations.

## Decision

Keep playback on Godot's VideoStreamPlayer. Build an optional EIRTeam.FFmpeg extension against the project's pinned godot-cpp commit and dynamically linked, checksum-pinned FFmpeg 8.1 LGPL libraries. Maintain the binding changes as a source patch. HEVC and AV1 try D3D11VA on Windows or VAAPI on Linux, with software decoding when unavailable. Hardware frames still transfer through system memory. Set `VRPLAYER_SOFTWARE_DECODE=1` before launch to force CPU decoding. Actual performance depends on profile, frame size, hardware, driver and texture upload.

Keep classification, format hints, bounded analysis, camera geometry and settings validation in C++20. Preserve existing numeric projection and layout identifiers. Media adapters provide the metadata and sample once per attempt. Godot renders either the original meshes or the shared shader. The Web bridge shares the detector and profiles and retains its existing codec restrictions.

Use a local, separately launched C++20 helper for the supported [camera recordings](../media-access.md#camera-imports). The engine lacks synchronized multi-track extraction, calibration and spherical MP4 muxing. The process owns decoder state, OpenMP stitching and output cleanup. Files handles choices and progress. Unsupported recordings never enter the playlist. This avoids sending private media to a service or shipping a proprietary SDK. Keep camera conversion on x86-64 desktop while ARM64 performance and power use remain unmeasured.

## Build and validation

1. Run `python tools/fetch_godot_cpp.py` and build the host core as described in the README. Use Python 3.12, Git, SCons, CMake and MSVC or GCC with OpenMP.
2. Run `python tools/build_video_decoder.py --install` on Windows x86-64 or Linux. Existing addon files are backed up under ignored `build/decoder/`. The installer merges the target libraries and dependencies into the local manifest. Preserve the matching SDK archive in the build cache if the upstream dated release expires.
3. On Linux ARM64 use the same commands, or cross-compile from Linux with `CROSS_COMPILE=aarch64-linux-gnu-` and `--arch arm64` on both build tools. Build the core for debug and release. Export the Linux ARM64 preset with the corresponding Godot templates. Run on hardware before device sign-off.
4. Run `python tools/verify.py --full --compatibility` on a GPU host with the optional plugin, Node, Emscripten and an FFmpeg CLI with v360, x264, x265, SVT-AV1, VP9 and Opus. Add one `--camera-sample PATH` per recording. The optional camera check exercises probing, destination selection, cancellation, a short conversion, collision protection, metadata and playback under ignored build storage. No original is included in the project.
5. The 2048-wide full-length desktop trials used an X4, an H19 MAX and a public [Osmo 360 4K100 recording](https://huggingface.co/datasets/TadReamk/osmo360-moko). Inspect seams, horizon and sync on representative motion before qualifying additional models. Fast movement and near-field parallax can still show seams. Automated eye and angle checks do not replace physical device verification.

## Consequences

The addon increases installation size. The core and built-in formats remain available without it. Preserve license notices and provide corresponding source before distributing binaries. See [third-party terms](../../../THIRD_PARTY_LICENSES.md). Neither the addon binaries nor local footage belong in Git.
