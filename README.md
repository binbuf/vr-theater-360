# vr-media-player

A streamlined video player and image viewer for VR headsets.

## Highlights
It uses OpenXR on supported headsets and falls back to desktop mode when no VR device is detected.

| Theater | Living room | Pool patio |
| --- | --- | --- |
| ![Theater](docs/design/images/theater.jpg) | ![Living room](docs/design/images/living.jpg) | ![Pool patio](docs/design/images/patio.jpg) |

- **Watch spaces** — A theater, living room, and a patio, more can be be aeasily added.
- **Viewing modes** — Flat, 180° (adjustable FOV), 360° equirectangular, 360° EAC, single fisheye,
  dual fisheye and standard cubemaps (3×2, 6×1, 1×6 and cross layouts). Every mode supports Mono,
  SBS and TB stereo, eye swap, full/half packing, lens correction, alignment, aspect and zoom.
- **Auto-detection** — filename hints, spherical/stereo metadata and frame analysis select the
  projection and stereo layout automatically. Override any setting and use **Save for file** to
  remember it.
- **Camera recordings** — play Insta360 X4 (`.insv`), GoPro MAX (`.360`) and DJI Osmo 360
  (`.osv`) originals in place with real-time stitching and optional horizon leveling on
  Windows/Linux x86-64 with the optional FFmpeg addon. An optional **Export to MP4** action
  renders a 2:1 equirectangular MP4 with stereo audio (2048–7680 px wide) while leaving the
  original untouched.
- **In-VR menu and media browser** — a world-locked 1280 × 800 panel with Playback, Home, Display,
  Audio and Files tabs. The Files tab browses drives, common folders and desktop shortcuts, with
  favorites, history, hidden-file toggle and playlist previous/next. Settings persist locally.
- **Playback controls** — tap/hold ±30 s seeking with acceleration, scrub bar, silent paused-seek
  previews, 0–100% volume with mute, loop, and optional auto-pause when the headset is removed.
- **WASM and Web** — the same C++ core compiles to WebAssembly for local browser playback
  and optional WebXR sessions. GitHub Actions builds and deploys the Web build to GitHub Pages.

### Formats

- **Built in:** Theora `.ogv` video; PNG, BMP, TGA, WebP, JPEG and paired-JPEG MPO images.
- **Optional FFmpeg addon (Windows/Linux):** HEVC/AV1 and common FFmpeg containers/codecs; also
  required for camera playback and export on Windows/Linux x86-64.
- **Web** supports images, Theora and browser-decodable MP4, WebM, MOV, M4V and MKV video.
  Direct X4 INSV and GoPro MAX .360 playback requires compatible HEVC hardware and browser support.

## Requirements

- [Godot 4.8 stable](https://godotengine.org/download) editor binary (set `GODOT_BIN` if it is not
  on `PATH`)
- Git with Git LFS
- Python 3.11+ (3.12 recommended), SCons, CMake 3.20+ and a C++20 compiler
- Optional: Node + Emscripten 4.0.20 for the WASM core and Web build
- Android builds: Android SDK, JDK 17 and NDK `28.1.13356709`
- Desktop packaging: Inno Setup 6 (Windows), `dpkg-deb` (Linux), `hdiutil` (macOS)

## Quick start (fresh clone)

After cloning the repository with Git LFS installed:

```bash
cd vr-theater-360
git lfs pull
python -m pip install scons
python tools/fetch_godot_cpp.py
python tools/build_gdextension.py
```

Then open the project in **Godot 4.8**, let it import, and press **Run** (`F5`). For native
HEVC/AV1/MP4 playback and direct camera playback on Windows x86-64 or Linux, also install the optional
decoder:

```bash
python tools/build_video_decoder.py --install
```

Verify the native core and GDExtension builds with:

```bash
python tools/verify.py --full
```

`--full` also checks the WASM bridge, which needs Node and Emscripten 4.0.20 on `PATH` or `EMSDK`.
See [ADR-0004](docs/design/adr/0004-native-media-compatibility.md) for decoder details and
cross-compilation.

## Build and deploy

Build scripts are included for Windows (PowerShell) and Linux/macOS (Bash). With no flags they run
a headless import and create a **debug** build for the host platform in `build/<platform>/debug/`.
Pass `--package` / `-Package` to create an installer/archive in `build/artifacts/`.

| Platform | Build output | Package |
| --- | --- | --- |
| `windows` | `vr-media-player.exe` | portable `.zip` + Inno Setup `.exe` |
| `linux` | `vr-media-player.x86_64` | portable `.zip` + `.deb` |
| `macos` | `vr-media-player-macos.zip` | `.app` `.zip` + `.dmg` (ad-hoc signed) |
| `android` / `cardboard` | `vr-media-player-android.apk` | flat Android APK |
| `quest` | `vr-media-player-quest.apk` | Meta Quest 3 / 3S OpenXR APK |
| `pico` | `vr-media-player-pico.apk` | Pico OpenXR APK |
| `steamframe` | `vr-media-player.arm64` | Linux ARM64 `.zip` |
| `web` / `wasm` | `index.html` static site | `.zip` |

```powershell
# Windows PowerShell
.\build.ps1                                      # host debug build
.\build.ps1 -Platform windows -Clean -Release -Package
.\build.ps1 -Platform quest -Clean -Release -Deploy -Package
```

```bash
# Linux / macOS
./build.sh                                       # host debug build
./build.sh --platform linux --clean --release --package
./build.sh --platform web --clean --release --package
```

| Flag (`build.sh` / `build.ps1`) | Effect |
| --- | --- |
| `--platform` / `-Platform` | Target platform (defaults to the host platform). |
| `--clean` / `-Clean` | Remove `build/`, generated `android/` and staged Web core files first. |
| `--release` / `-Release` | Build optimized release exports instead of debug. |
| `--deploy` / `-Deploy` | Install on a connected `android`, `quest` or `pico` device with `adb install -r` and launch it. Set `ANDROID_SERIAL` when multiple devices are attached. |
| `--package` / `-Package` | Create the installer/archive shown above in `build/artifacts/`. |

`build.sh` also accepts short flags: `-p`, `-c`, `-r`, `-d`, `-P`.

- **Android/Quest/Pico** exports need Godot's Android SDK setup and templates. Quest/Pico use the
  Gradle OpenXR builds; the script downloads the pinned
  [OpenXR vendors plugin](https://github.com/GodotVR/godot_openxr_vendors) when missing.
- **Release APK signing** uses `GODOT_ANDROID_KEYSTORE_RELEASE_PATH`,
  `GODOT_ANDROID_KEYSTORE_RELEASE_USER` and `GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD` when set;
  otherwise the debug keystore is used for sideloading.
- **Steam Frame** builds need the Linux ARM64 core and optional decoder built first (the CI
  workflow does this with the ARM64 cross toolchain). Camera conversion runs on x86-64 desktops.

## Web, WASM and GitHub Pages

With Emscripten 4.0.20 active, the build script compiles the shared C++20 core to WebAssembly and
packages the Godot Web export:

```bash
./build.sh --platform web --release --package
```

Launch the build locally with any static server:

```bash
python -m http.server 8000 --directory build/web/release
```

Then open `http://localhost:8000` or visit the [browser player](https://binbuf.github.io/vr-theater-360/).
Use **Files → Add file** to choose a local video or image. For broad compatibility, use
MP4 with H.264 and AAC or WebM with VP9 and Opus. MOV, M4V, MKV and other codec combinations
depend on the browser and device. Try the desktop player if a video or audio track is unsupported.
Choose **Tap to play** if the browser blocks autoplay. Drag to look around, press Space to
pause, and use the arrow keys to seek. Use **Display** to correct the projection or stereo layout.

For Insta360 X4 8K30 INSV or first-generation GoPro MAX 5.6K30 .360 recordings, choose the
original with both camera tracks. The player reads local videos without uploading or transcoding them.

Camera playback needs WebGL 2 and WebCodecs with two simultaneous HEVC decoders and AAC.
Use a current Chrome or Edge browser with hardware acceleration enabled. Codec availability
depends on the GPU, drivers and OS. Images and Theora video still use browser memory proportional
to file size. Reload clears the session. Open **Help** for troubleshooting. On Windows, if
HEVC fails despite graphics acceleration, check `chrome://flags/#use-angle` or
`edge://flags/#use-angle`, select **Default** instead of D3D11 WARP and relaunch.

On HTTPS or localhost, **Start in VR?** appears when the browser reports immersive VR at launch.
Wake your controllers and choose **Enter VR** to check again and request access, or **Stay on screen**
to open files first. **Help → Check again** retries detection. While in VR the monitor shows
controller tracking, session status and **Exit VR**. Squeeze a grip or click a thumbstick to open
controls, squeeze to move the pointer to that hand and pull the trigger to select. A hidden session
pauses playback by default if the runtime reports it. Browsers cannot detect headset wear before entry.
See [browser VR](docs/design/adr/0007-browser-vr.md).

### Releases

Enable GitHub Actions as the Pages source once. Push a version tag such as `v0.1.0` and publish
its GitHub Release. Publication triggers two workflows. `release.yml` builds the seven native
targets and attaches the packages. `pages.yml` builds the WASM player, runs browser playback
tests, attaches a downloadable ZIP and deploys the same site to Pages. Manual runs on a branch
build artifacts by default. Select **Deploy the tested main branch build to Pages** to publish a
web fix from main. A manual Pages run on a version tag redeploys that version.

Linux x86-64 packages target Ubuntu 22.04 or newer. The initial v0.1.0 Ubuntu 24.04
build needs glibc 2.38 or newer. Use the Ubuntu 22.04 package on older systems.

Windows builds are unsigned and macOS uses ad-hoc signing. Android, Quest and Pico builds use
a temporary key unless signing secrets are configured. Switching keys requires reinstalling the APK.

## Playback quality

Direct camera playback uses both full-resolution tracks. Native and browser playback align detail on each
side of the join and blend a narrow strip. Nearby objects and fast motion can still cause a visible step.
For Osmo 10-bit footage, use Forward+ to retain the source precision in the uploaded textures.
Compatibility and MP4 export use 8-bit samples. See [fidelity limits](docs/design/media-access.md#direct-camera-playback).

## Controls

- **Menu:** `Esc`, right-click, `B`/`Y`, the controller menu/start button or the system select
  button; on touchscreens double-tap during playback.
- **Seats:** `1` Theater, `2` Living room, `3` Pool patio.
- **Playback:** `Space` play/pause; `Left` / `Right` seek 30 s (hold to scrub); `Up` / `Down` or
  mouse wheel volume. VR controllers mirror these controls, and `A`/`X` toggles playback while the
  menu is closed.
- **Menu navigation:** point with the mouse or either VR controller; grip switches the pointer
  hand; trigger selects. See [player controls](docs/design/player.md) for the full reference.
- **Add file in WebXR** opens the desktop file picker. Switch to your desktop or take off the
  headset to select a file or cancel. Click **Choose file** on the monitor if the browser asks.

## Project docs

- [Player controls and display modes](docs/design/player.md)
- [Media access, formats and platform validation](docs/design/media-access.md)
- [VR support goals](docs/design/support-goals.md)
- [Architecture decisions](docs/design/adr/)
- [Third-party licenses and credits](THIRD_PARTY_LICENSES.md)

### Current limitations

- WebXR requires a compatible browser and runtime. Physical headset validation is pending.
  Web camera OSV playback and MP4 export remain unavailable.
  Browser camera alignment reads a small overlap strip from the GPU per displayed pair.
  Headset frame pacing depends on the browser and GPU.
- Direct camera playback supports [specific dual-track layouts](docs/design/media-access.md#camera-imports)
  for X4 8K30, MAX H19 5.6K30 and normal-color Osmo 360 4K100. Use **Files → Open**.
  Both tracks must fit the decoder budget. If playback stutters, **Export to MP4** is optional
  on desktop. Linux ARM64 playback is experimental.
- Cardboard viewers run the regular Android APK as a flat app; there is no Cardboard stereo or
  head-tracking backend.
- macOS has no prebuilt FFmpeg addon (images and Theora only). Physical headset validation on
  Quest, Pico and Steam Frame is still pending.
