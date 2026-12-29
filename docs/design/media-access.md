# Media access and platform validation

Accepted design; M1 native implementation in progress. The original player used an embedded file dialog and a separate web picker. The [player controls](player.md) share one Media Browser across flat and immersive modes. Platform adapters supply accessible items and permissions. The [player core](adr/0002-shared-player-core.md) applies the same capability and playlist rules everywhere.

**Implementation status (2026-12-28)**

Native builds use the in-panel Files browser. GDScript collects directory entries, and the C++ core handles media filtering, folders-first natural sorting, playlist order, history validation, capability presets, projection detection and settings serialization. The optional native FFmpeg addon supplies additional container and codec support.

The flat Web player uses the same browser with an Add file button. A user-selected image or Theora file is copied in chunks into the session’s virtual filesystem. This consumes memory proportional to the file size. Reload clears the imported library and settings. X4 INSV and MAX .360 use bounded local reads from the selected File. [WebXR](adr/0007-browser-vr.md) uses the same media session. Ordinary browser MP4/WebM, Android MediaStore/SAF, and persistent permission providers remain planned. The [native decoder and camera importer](adr/0004-native-media-compatibility.md) are optional.

## Files and playlists

**Favorites** stores folders and media separately from the operating system’s shortcuts. Use **Favorite folder** with no selection to save the current location, or select a folder or media row and choose **Favorite**. A saved item can be removed even when its drive is offline. **History** shows available items from the last 64 distinct successful opens, newest first, including playlist navigation. **Clear history** asks for confirmation and forgets all history entries and the remembered folder. It leaves files, favorites, OS shortcuts and current playback intact. Native settings retain these lists locally. On Web they last for the current session only.

### Desktop locations

| System | Sources |
| --- | --- |
| Windows | Drive letters including mapped shares, Explorer Quick Access folders, Network Shortcuts, Links and Desktop folder shortcuts. Read saved folder targets without executing links. |
| macOS | Mounted network and external volumes. Finder favorites are best effort through SharedFileList where the OS still provides it. Resolve file URLs without prompting or mounting volumes. |
| Linux | Mounted network filesystems, storage under the common media mount points, GVFS mounts, GTK bookmarks and KDE Places with local file paths. |

Opening Files or choosing **Refresh** requests a new snapshot from the native extension. Deduplicate normalized paths across common folders, drives and shell shortcuts. Network access uses the account’s existing filesystem permissions. The player does not scan for servers, acquire credentials or mount remote URLs. Mobile and Web do not query desktop shortcuts.

Native location discovery, directory enumeration and history availability checks run on Godot workers. Only the current request can replace the visible list. A disconnected drive can remain visible and report an error when opened. **Up** stops at a drive or UNC share root. Media loading and decoder startup still run on the main thread.

Select a row once, then use **Open** or double-click to enter a folder or open media. Keep the browser open on failure. Use rows at least 72 px tall. Folder listings currently show the first 300 matching entries. Incremental loading remains planned.

**Show hidden** starts off each session. Toggling it refreshes the current folder and applies to subsequent folders. It reveals dot-prefixed names and items marked hidden by Godot’s filesystem provider. Favorites and History remain accessible regardless of this filter. A playlist keeps the visibility setting used when opening its media. Opening a saved hidden file with the filter off plays that file alone.

List folders first and sort files deterministically by natural name with a stable tie break. Match extensions case-insensitively and exclude directories from media candidates. Rebuild the playlist on every open, even in the same folder. Use the containing folder or active library collection in browser order and select the opened item. Disable previous and next when unavailable. Revalidate recents and remember the last folder only where access persists.

Filter by the active backend's supported containers and image types. An extension cannot guarantee codec support. Probe when possible and handle decode failures in the UI. Test actual video and audio combinations, including unsupported codecs inside accepted containers. Preserve PNG, BMP, TGA, WebP, JPG/JPEG, stereo MPO and Theora OGV. Keep the existing Windows, Linux and Android FFmpeg paths and the macOS image and Theora export.

## Access by platform

| Target | Source and permissions |
| --- | --- |
| Desktop and native Steam Frame | Use the filesystem under normal account permissions, including readable mounted storage. |
| Quest, Pico and Steam Frame Android fallback | Use MediaStore and app storage. Explain library access on demand. Keep app storage usable after denial. |
| Cardboard | Choose media in the flat phone UI before entering VR. Carry playback into VR and offer the library, recents and reduced controls inside the viewer. |
| Browser | Add local files or folders on the flat page. Browse only the resulting library while immersive. |

Keep routine selection inside the shared browser. System UI is limited to acquiring access, including a browser file grant or an explicit Android Storage Access Framework folder grant. Resolve content URIs through the platform or a local cache when the decoder requires a path. Persist grants where supported and handle revoked access.

On Android 13 and later request the relevant `READ_MEDIA_VIDEO` and `READ_MEDIA_IMAGES` permissions. Handle Android 14 and later selected-media access, including reselection and refreshing grants on return. Use `READ_EXTERNAL_STORAGE` on older versions where required. Offer retry or settings after denial. Never request all-files access.

## Web privacy and playback

Serve a self-contained HTTPS site under the configured GitHub Pages project path. Self-host scripts, fonts, WASM and assets. Use a restrictive content security policy that allows the required local resources, object URLs and WASM compilation. Keep the build single-threaded and independent of custom isolation headers and shared memory. Verify there are no media uploads, analytics, remote error reports or third-party requests.

Default to session-only access. Accept a user-initiated file or directory grant, file input or drag-and-drop. Hold browser File objects and local object URLs for the session. Revoke URLs when released. Keep session history in memory and avoid copying entire videos into the WASM heap. Reloading must leave no persistent library or media copies.

**Keep in library** explicitly opts into persistence. Prefer file handles in IndexedDB, allowing for renewed permission. Otherwise explain size and quota before copying to OPFS or IndexedDB. **Clear library and history** removes saved handles, local copies and recents, with a separate choice for settings. Leave original files intact.

Check secure context and immersive VR support. Enter WebXR from a user gesture, request local-floor tracking and keep flat mouse and touch controls available when XR is unavailable. Handle session exit, input changes and visibility. Continue authorized playback across entry. If `play()` rejects with `NotAllowedError`, show **Tap to play** and resume audio on an eligible user gesture. An interrupted request for an old file must never change the active item.

Target H.264/AAC MP4 and VP9/Opus WebM. Offer AV1 and HEVC only when the browser can decode them. Drive texture updates from new video frames using `requestVideoFrameCallback` where available. Evaluate a compatible web extension or custom WebGL 2 integration that updates a texture in Godot's rendering context. WebCodecs is another decode option and still needs the texture integration. Avoid per-frame CPU pixel copies or readback. Use spherical metadata, bounded frame analysis and manual overrides for projection.

The Web export supports images, Theora, and [two original camera layouts](adr/0006-browser-camera-playback.md) on systems with WebCodecs HEVC and AAC. Browser MP4/WebM playback in XR remains unverified until the texture path and device tests succeed. Report a blocked integration explicitly if the pinned toolchain cannot provide it.

### WebXR acceptance targets

Test Quest 3 and 3S Browser at 72 Hz with local 4K equirectangular samples of both required codec pairs. Record source frame rate, bitrate, keyframe spacing, browser version and render scale. Compare desktop Chrome WebXR separately.

| Measure | Initial target |
| --- | --- |
| XR frame pacing | At least 95% of steady frames within 13.9 ms and at most 2% dropped XR frames over five minutes |
| JavaScript main thread | No steady playback tasks over 50 ms |
| Local selection to first frame | At most 2.5 seconds |
| Seek to presented frame | At most 500 ms for representative 4K keyframe spacing |
| Audio/video offset | At most 100 ms |

Measure decode, upload and rendering costs separately, including memory use and thermal behavior at 4K, 5.7K and 8K. Aim for the same pacing at 5.7K when supported. Treat 8K as a measured capability. Reducing eye-buffer resolution leaves the encoded source resolution unchanged. Show the actual source dimensions and recommend a lower-resolution file or desktop conversion when decode limits are exceeded.

## Camera imports

Windows and Linux x86-64 builds with the optional FFmpeg addon offer **Open** and **Export to MP4** separately in Files. Both paths validate the container, camera model, video tracks, timing, calibration and stereo AAC. The supported layouts contain both views. A different model, a split companion recording or incompatible calibration requires a stitched vendor export. No proxy files are needed.

| Source | Tested layout | Mapping and horizon |
| --- | --- | --- |
| Insta360 X4 INSV | 8K, two 3840² HEVC tracks at 30000/1001 fps | V3 factory calibration, bounded first-frame overlap refinement and smoothed acceleration |
| GoPro MAX .360 | First generation H19, 5.6K, two 4096×1344 HEVC tracks at 30000/1001 fps | EAC tiles with duplicated seam columns and GPMF gravity |
| DJI Osmo 360 OSV | Original model, normal color 4K100, two 1920² Main10 HEVC tracks | OQ101 calibration, measured outer lens correction and per-frame attitude |

For export, select an output folder and width (2048, 3840, 5376 or 7680). The estimate includes a reserve and actual space depends on duration and encoder. The default is 2048. Larger outputs may upscale the source. **Level horizon** is optional and preserves camera turns. It does not implement full vendor stabilization, depth-based reconstruction, lens-guard profiles, HDR or log grading. Check moving seams and nearby objects before relying on a conversion.

Output is a new 2∶1 8-bit SDR mono equirectangular MP4 with spherical metadata and the original stereo AAC. Auto tries NVIDIA HEVC then CPU SVT-AV1. CPU forces the latter. Progress and cancellation use a separate process and temporary directory beside the destination. Publishing never overwrites an existing file. Source media, location tracks and motion metadata stay local. Only the selected audio and rendered video go into the MP4. On platforms without direct playback, prepare a panorama on desktop and use a codec the target supports.

## Direct camera playback

[ADR 0005](adr/0005-direct-camera-playback.md) describes the camera backend. **Open** reads the original in place and starts a mono 360° view without creating a proxy, export or sidecar. Use **Display → Level horizon** during playback. The viewer keeps calibration and motion in memory for the open recording. Only **Export to MP4** starts conversion.

Files probes candidates asynchronously and commits a new item after its first pair reaches the renderer. Unsupported models and missing tracks leave the current item and history intact. Selecting another file cancels the pending request. Next and Previous skip rejected camera candidates in the current direction. History records successful opens only.

The native [seam matcher](adr/0005-direct-camera-playback.md#seam-correction) runs on original luma for playback and export. Playback uploads both tracks at the coded resolution and corrects left-sited 4:2:0 chroma. Projection uses bilinear texture filtering into the current display or XR eye buffer. The X4 and MAX samples contain 8-bit video. The Osmo sample retains 10-bit values through the RenderingDevice texture path. Compatibility and MP4 export use 8-bit output. A 10-bit texture does not guarantee a 10-bit display path. The output resolution, viewing angle, optics and compositor all affect visible detail.

Windows and Linux desktop builds try hardware decoding and can fall back to software. The Playback tab reports the decoder, missing horizon data and the 8-bit Compatibility preview of 10-bit sources. Reducing eye resolution helps rendering only. If decoding cannot keep up, the optional export can create a less demanding single-track file. Linux ARM64 direct playback is experimental and has no bundled exporter. Mobile, macOS and Web retain their platform codec restrictions.

## Independent validation

Shared playback, the menu and desktop filesystem access can proceed while hardware, browser video, phone optics and stitchers are investigated. Validate each target against the [support goals](support-goals.md). Keep existing desktop, regular Android, Quest, Pico and flat Web exports buildable. Test native core transitions, Godot integration and the browser bridge separately. Report physical headset results before claiming device support.
