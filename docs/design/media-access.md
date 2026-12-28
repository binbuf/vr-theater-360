# Media access and platform validation

Accepted design; M1 native implementation in progress. The original player used an embedded file dialog and a separate web picker. The [player controls](player.md) share one Media Browser across flat and immersive modes. Platform adapters supply accessible items and permissions. The [player core](adr/0002-shared-player-core.md) applies the same capability and playlist rules everywhere.

**Implementation status (2026-12-28)**

Native builds use the in-panel Files browser. GDScript collects directory entries, and the C++ core handles media filtering, folders-first natural sorting, playlist order, history validation, capability presets, projection detection and settings serialization. The optional native FFmpeg addon supplies additional container and codec support.

The flat Web player uses the same browser with an Add file button. A user-selected image or Theora file is copied in chunks into the session’s virtual filesystem. This consumes memory proportional to the file size. Reload clears the imported library and settings. Large-file streaming, browser MP4/WebM, WebXR, Android MediaStore/SAF, persistent permission providers and camera import adapters remain planned.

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

The current Web export supports flat viewing and Theora. Browser MP4/WebM playback in XR remains unverified until the texture path and device tests succeed. Report a blocked integration explicitly if the pinned toolchain cannot provide it.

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

Keep Insta360 INSV, GoPro MAX .360 and DJI OSV out of direct playback. Offer a separate local import only for validated models. Check signatures, companion files, stream layout, projection, calibration, motion metadata and audio per generation. Determine whether stitching or stabilization is needed from the recording. Reject unknown layouts and explain missing files.

Show options, estimated space, progress, cancellation and errors. Validate the resulting equirectangular MP4 for seams, horizon and audio sync before claiming support. Review decoder, stitcher and SDK redistribution terms. Validate Windows and Linux desktop first. Gate standalone imports on ARM64 tooling, quality, sustained performance and power use. Use pre-stitched files on Web, Cardboard and initially macOS.

## Independent validation

Shared playback, the menu and desktop filesystem access can proceed while hardware, browser video, phone optics and stitchers are investigated. Validate each target against the [support goals](support-goals.md). Keep existing desktop, regular Android, Quest, Pico and flat Web exports buildable. Test native core transitions, Godot integration and the browser bridge separately. Report physical headset results before claiming device support.
