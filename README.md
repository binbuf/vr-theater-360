# VR Media Player
This is a simple video player / image viewer for virtual reality built with [Godot](https://godotengine.org/).

When no VR device is detected, it still works in "desktop-mode".

Supports most video formats (via FFmpeg on Windows, Linux and Android; `.ogv` Theora on macOS and Web), and images as png, bmp, tga, webp, jpg, or mpo. Gifs are not supported.

VR modes are flat screen, 180°, and 360° (equirectangular or equi-angular cubemap).
3D videos/images are supported side-by-side (SBS) or top-bottom (TB) for all projections.
3D mpo images work too.

## Home

The player opens in the theater. Choose **Theater**, **Living room** or **Pool patio** on the landing bar or in the playback menu. Press **1**, **2** or **3** to switch directly. Drag to look around from your seat, or turn your head in VR. Select **Open media** to start watching. The bar hides during playback. Use **Esc**, right-click or the controller menu button to bring up the controls.

On touchscreens, double-tap during playback to open the controls. Each fixed seat has a full 360° view. Flat media fits the screen at that seat, and immersive projections still use the player’s 180° and 360° surfaces. See [VR support goals](docs/design/support-goals.md), [Blender sources](art_source/home/README.md) and [asset credits](THIRD_PARTY_LICENSES.md).

| Theater | Living room | Pool patio |
| --- | --- | --- |
| ![Theater](docs/design/images/theater.jpg) | ![Living room](docs/design/images/living.jpg) | ![Pool patio](docs/design/images/patio.jpg) |

## Features

- **Auto-detection of the video layout**: when a video is loaded, a frame is analysed and the
  projection (flat / 180° / 360°) and stereo layout (mono / SBS / TB) are selected automatically
  when the result is clear. Detection uses the pole rows (equirectangular projections collapse
  to a single point at the top and bottom), the eye aspect ratio, edge wrap-around and a
  half-image similarity check for stereo pairs. Explicit tokens in the file name (`180`, `VR180`,
  `360`, `equirect`, `EAC`, `SBS`, `TB`, `OU`, ...) are used as a fallback when the pixels are
  ambiguous. A manual selection in the menu always overrides the detection for the current file.
  Detection can be disabled with the `auto_detect_mode` export on the `VideoNode`.
- **Scrubbing**: hold left/right (keyboard or VR stick/dpad) to skip 10 seconds immediately and,
  after a short hold, scrub continuously with an accelerating speed. Works while paused too
  (the frame is refreshed briefly).
- **Menu toggle**: `ESC`, right mouse button, `B`/`Y`, the controller menu/start button or the
  system select button open and close the menu.

## Running from source
- Fetch Git LFS assets with `git lfs pull` before opening the project. The rendered rooms ship with the project. Blender is only needed to change them.
- After the first editor import, run `godot --headless --xr-mode off --path . --script tests/home.gd` to exercise the seat controls, aspect ratios and projection changes.

- The project targets Godot 4.8. Make sure to get a compatible version. You can download a standalone binary on the [Godot Website](https://godotengine.org/download).

- The [EIRTeam.FFmpeg](https://github.com/EIRTeam/EIRTeam.FFmpeg/releases) plugin used for video decoding is included in `addons/ffmpeg` for Windows x86_64, Linux x86_64 and Android arm64. The Android libraries were built from EIRTeam.FFmpeg (`autobuild-2026-10-07-13-22`) against FFmpeg 6.1.2 with the Android NDK (arm64-v8a, API 24). Without the addon (macOS, Web) the project still loads and plays Godot's built-in `.ogv` (Theora) videos, but other video formats require the addon.

- To be able to watch videos with uncommon codecs, download a file with the pattern `ffmpeg-n6...-shared` from [FFmpeg builds](https://github.com/BtbN/FFmpeg-Builds/releases) and copy all `.dll` or `.so` files into the `addons/ffmpeg/win64/` or `addons/ffmpeg/linux64/` folder. Overwrite existing files.

- To run the application, start Godot, import the project and click `run`.

## Building

Ready-to-use build scripts are included. They need the Godot 4.8 editor binary (set `GODOT_BIN`
or have `godot` on `PATH`) and the matching export templates installed
(`Editor > Manage Export Templates`). The scripts run a headless import, export the selected
platforms, bundle the FFmpeg libraries for that platform (Windows, Linux and Android arm64),
build the desktop installers where the tooling is available, and place everything in
`build/artifacts/`:

| Platform | Artifacts |
|----------|-----------|
| Windows | portable `.zip` (exe, pck, FFmpeg DLLs) + Inno Setup installer `.exe` |
| Linux | portable `.zip` (binary, pck, FFmpeg `.so` files) + `.deb` package |
| macOS | universal `.app` `.zip` (ad-hoc signed) + `.dmg` disk image (built on macOS with `hdiutil`) |
| Android | regular APK + Meta Quest APK + Pico APK (all with bundled arm64 FFmpeg libraries) |
| Web | static site directory + `.zip` (images and `.ogv` video; no FFmpeg on Web) |

Desktop installer tooling: the Windows installer is built with [Inno Setup 6](https://jrsoftware.org/isinfo.php)
(`ISCC.exe`, found via `PATH`, the registry, or `ISCC_PATH`; skipped with a warning when missing),
the Linux `.deb` needs `dpkg-deb`, and the macOS `.dmg` needs `hdiutil` (macOS only).

### Windows: `build.ps1`

```powershell
.\build.ps1                                              # Windows debug build
.\build.ps1 -Platform web -Release                       # Web release build
.\build.ps1 -Platform android -Clean -Release            # Android + Android VR (Quest, Pico)
.\build.ps1 -Platform all -Clean -Release -Deploy        # Windows + Android + Web, publish
```

| Parameter  | Values | Description |
|------------|--------|-------------|
| `Platform` | `windows` (default), `android`, `web`, `all` | Target platform(s). `all` = windows + android + web. |
| `Clean`    | switch | Remove `build/` before building. |
| `Release`  | switch | Build optimized release exports instead of debug builds. |
| `Deploy`   | switch | Release builds: create/update the GitHub release for the current git tag (`gh` CLI, tagged commit). Web builds: push the web build to the `gh-pages` branch. Non-web artifacts need `-Release`. |

### Linux / macOS: `build.sh`

```bash
./build.sh                                               # debug build for the current platform
./build.sh --platform web --release                      # Web release build
./build.sh --platform all --clean --release --deploy     # desktop + android + web, publish
./build.sh --platform macos --release                    # macOS universal .app zip (ad-hoc signed)
```

| Parameter | Values | Description |
|-----------|--------|-------------|
| `--platform`, `-p` | `linux`, `macos`, `android`, `web`, `all` | Target platform(s). Defaults to the current platform; `all` = current desktop platform + android + web. |
| `--clean`, `-c` | flag | Remove `build/` before building. |
| `--release`, `-r` | flag | Build optimized release exports instead of debug builds. |
| `--deploy`, `-d` | flag | Release builds: create/update the GitHub release for the current git tag (`gh` CLI, tagged commit). Web builds: push the web build to the `gh-pages` branch. Non-web artifacts need `--release`. |

With no parameters both scripts build just the debug export for the current platform.

### Android builds

- `Android` builds a regular touch based APK (`*-android-arm64*.apk`).
- `Android VR (Meta Quest)` and `Android VR (Pico)` build OpenXR APKs with Gradle
  (`*-android-quest*.apk`, `*-android-pico*.apk`). These need the
  [OpenXR vendors plugin](https://github.com/GodotVR/godot_openxr_vendors); the build script
  downloads the pinned release into `addons/godotopenxrvendors/` automatically when it is missing.
- Android exports need the Android SDK and JDK 17 configured in Godot's editor settings
  (or `ANDROID_HOME` / `JAVA_HOME` set before the first Godot start).
- Release APKs are signed with the release keystore from `GODOT_ANDROID_KEYSTORE_RELEASE_PATH`,
  `GODOT_ANDROID_KEYSTORE_RELEASE_USER` and `GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD`.
  If those are not set, the debug keystore is used (fine for sideloading, not for store uploads).

### GitHub Actions and releases

`.github/workflows/release.yml` builds all platforms (Windows, Linux, macOS, Android, Web) on
every push/PR and uploads the artifacts.

- Pushing a tag like `v1.0.0` creates a single GitHub release containing the Windows, Linux,
  macOS, Android and Web packages. Optional repository secrets `ANDROID_KEYSTORE_BASE64`,
  `ANDROID_KEYSTORE_USER` and `ANDROID_KEYSTORE_PASSWORD` sign the Android release APKs with
  your own key.
- Pushes to `main` (and releases) deploy the Web build to GitHub Pages. Enable it once in
  `Settings > Pages` by selecting `GitHub Actions` as the source.

### Platform notes

| Platform | Renderer | Video decoding | VR |
|----------|----------|----------------|----|
| Windows / Linux x86_64 | Forward+ | FFmpeg addon + Theora | OpenXR |
| macOS (universal, ad-hoc signed) | Forward+ | Theora only (no prebuilt FFmpeg addon) | OpenXR |
| Android (arm64) | Compatibility | FFmpeg addon (bundled in the APK) + Theora | Regular APK: no VR. VR APKs: OpenXR on Meta Quest / Pico |
| Web (WASM) | Compatibility (WebGL 2, single-threaded) | Theora only | Flat screen (WebXR is not wired up) |

- **Google Cardboard is not supported**: Cardboard is not an OpenXR runtime and Godot 4 has no
  Cardboard backend. An Android build can be used inside a Cardboard viewer only as a flat 2D
  screen, without stereo or head tracking. Standalone OpenXR headsets (Quest, Pico) get real VR
  through the VR APKs.
- **Web**: use the "Load File..." button to pick a local image or `.ogv` video; the browser file
  picker copies it into the app's virtual file system. MP4/other FFmpeg formats are not available
  in the web build: EIRTeam.FFmpeg has no Emscripten/WebAssembly backend (its decoder uses
  threads, which would need a threaded GDExtension web build with SharedArrayBuffer and
  COOP/COEP cross-origin isolation headers that GitHub Pages cannot serve).
- macOS builds are ad-hoc signed. Without an Apple Developer ID they will still show a Gatekeeper
  warning when downloaded from the internet.

## Screenshot
![Screenshot](screenshot.png)

## Controls

- Mouse:
  - right click to open/close the menu
  - middle click, or hold left button to look around (desktop-mode only)
  - wheel to change volume

- Keyboard:
  - `ESC` to open/close the menu
  - `Space` to pause video
  - hold `Left` / `Right` to skip backward/forward: jumps 10 seconds, holding longer scrubs
    faster and faster after a short delay (video); steps to the previous/next image (images)
  - `Up` / `Down` to control volume

- VR Controller (either hand):
  - `B`/`Y`, the menu/start button, or the select button to open/close the menu
  - when the menu is closed:
    - trigger to pause video
    - hold joystick / trackpad-dpad left or right to skip and scrub (same as keyboard)
    - joystick left or right (a quick push) to load the previous/next image in the current folder
    - joystick up or down to control volume
  - when the menu is open:
    - trigger or `A`/`X` to click on the menu
    - joystick up or down to scroll
    - trigger to switch the menu to the other hand
