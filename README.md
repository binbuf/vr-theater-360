# VR Media Player
This is a simple video player / image viewer for virtual reality built with [Godot](https://godotengine.org/).

When no VR device is detected, it still works in "desktop-mode".

The built-in decoder supports Theora (.ogv) plus PNG, BMP, TGA, WebP, JPEG and paired-JPEG MPO images. Additional video formats depend on the installed FFmpeg extension and its codecs.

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

- **Projection and stereo.** The Display tab lets you select Flat, equirectangular 180° or
  360°, or 360° equi-angular cubemap (EAC). Choose Mono, side-by-side (SBS) or top-bottom (TB)
  independently and swap the eyes if needed. Immersive playback fades the room to black in
  250 ms. Behind a 180° view you see black. Flat restores the selected room, including for
  stereo movies.
- **Auto-detection.** Filename hints take priority. Examples include `trip_VR180_SBS.png`,
  `lake_360_TB.ogv`, `tour_EAC_mono.jpg` and `movie_flat_HSBS.mp4`. Use `RL` or `BT`
  for reversed eyes, and `HSBS` or `HTB` for half-resolution packing on a flat screen.
  For missing hints, the player compares eye regions and looks for converging poles and
  matching edges in a small luminance sample. Results are estimates. Specify EAC explicitly.
  Manual changes apply to the current item. Select **Auto-detect format** to analyze it again.
- **Seeking.** Tap to skip 30 seconds or hold to scrub with acceleration. Paused seeks
  refresh the preview silently when the decoder confirms a new frame.
- **Menu toggle**: `ESC`, right mouse button, `B`/`Y`, the controller menu/start button or the
  system select button open and close the menu.

## Current implementation status (M1 shared foundations)

The native menu and playback rules now run on a shared C++20 core (`src/core/`) exposed through a
thin GDExtension (`src/gdextension/`). The rebuilt 1280 × 800 menu is world-locked 1.8 m ahead and
5° below eye level, with Playback, Home, Display, Audio and Files tabs, ±30 s seek buttons with
hold-repeat, a non-fighting scrub bar, 0–100% volume/mute, the three fixed home seats, an in-panel
filesystem Media Browser with common folders/recents, settings persistence, and OpenXR presence
auto-pause. Paused seeking uses a guarded muted native refresh path.

The same C++20 core runs through WebAssembly in the flat Web player. Browser MP4/WebM,
WebXR, Android MediaStore, Cardboard, Steam Frame, camera imports and gaze-only interaction
remain open. See [the implementation status](docs/design/adr/0002-shared-player-core.md#implementation-status).

### Building and verifying the shared core

Use Git LFS, Python 3.11+, SCons, CMake 3.20+, a C++20 compiler and Godot 4.8 stable.
Set `GODOT_BIN` to the editor executable. The full checks also require Node and
Emscripten 4.0.20 on PATH or `EMSDK` pointing to an installed SDK.

```powershell
git lfs pull
python -m pip install scons
python tools/fetch_godot_cpp.py
python tools/build_gdextension.py
python tools/verify.py --full
```

Use `--full --visual` on a machine with a display to render eye and projection checks.
For the browser smoke test, build a Web release and run the following with Chrome installed.

```powershell
npm install --prefix build/browser-tests --ignore-scripts playwright-core@1.58.2 pngjs@7.0.0
$env:NODE_PATH = (Resolve-Path build/browser-tests/node_modules).Path
node tests/web_export.js
```

### Export preparation

Build the host debug extension before importing the project. For a native release,
run `python tools/build_gdextension.py --target release` on the target desktop OS.
For Android use `--platform android --target release` with NDK 28.1.13356709.
For flat Web, install the matching Godot 4.8 export templates and run the following
after building the host extension.

```powershell
python tools/build_web_core.py
New-Item -ItemType Directory -Force build/web/release
& $env:GODOT_BIN --headless --xr-mode off --path . --import
& $env:GODOT_BIN --headless --xr-mode off --path . --export-release Web build/web/release/index.html
```

## Running from source
- Fetch Git LFS assets with `git lfs pull` before opening the project. The rendered rooms ship with the project. Blender is only needed to change them.
- After the first editor import, run `godot --headless --xr-mode off --path . --script tests/home.gd` to exercise the seat controls, aspect ratios and projection changes.

- The project targets Godot 4.8. Make sure to get a compatible version. You can download a standalone binary on the [Godot Website](https://godotengine.org/download).

- For additional native codecs, install a compatible [EIRTeam.FFmpeg](https://github.com/EIRTeam/EIRTeam.FFmpeg/releases) build and its dependencies under `addons/ffmpeg/` before import. These binaries are optional and excluded from Git. Confirm licensing and platform compatibility before distribution.

- To run the application, start Godot, import the project and click `run`.

## Controls

- Mouse:
  - right click to open/close the menu
  - middle click, or hold left button to look around (desktop-mode only)
  - wheel to change volume

- Keyboard:
  - `ESC` to open/close the menu
  - `Space` to pause video
  - tap `Left` / `Right` to jump 30 seconds; hold to scrub continuously with acceleration
	(video); steps to the previous/next image (images)
  - `Up` / `Down` to change volume in 5% steps, bounded to 0–100% (0 dB maximum)

- VR Controller (either hand):
  - `B`/`Y` opens the menu, or goes back one level while it is open; the menu/start or select
	button toggles it
  - when the menu is closed:
	- trigger to pause video
	- hold joystick / trackpad-dpad left or right to skip and scrub (30 s tap, accelerated hold)
	- joystick left or right (a quick push) to load the previous/next image in the current folder
	- joystick up or down to control volume
  - when the menu is open:
	- trigger on the pointer hand to click; release over the same control to activate
	- grip on the other controller to switch the pointer hand without moving the panel
	- `A`/`X` toggles playback only while the menu is closed
	- joystick up or down to scroll; the Files tab uses the in-panel Media Browser

- In the menu: `−30 s` / `+30 s` jump 30 s on a tap and repeat at growing intervals when held;
  `Playback`, `Home`, `Display`, `Audio` and `Files` tabs cover the rest of the controls. Seat
  changes from Home or the flat landing bar keep the current media playing.
