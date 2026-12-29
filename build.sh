#!/usr/bin/env bash
#
# Build VR Media Player on Linux or macOS.
#
# Usage:
#   ./build.sh [--platform <platform>] [--clean] [--release] [--deploy] [--package]
#
# Platforms:
#   windows      Windows x86_64 desktop build
#   linux        Linux x86_64 desktop build
#   macos        macOS universal desktop build (best on macOS)
#   android      Regular Android APK (alias: cardboard; flat phone/Cardboard-viewer app)
#   quest        Meta Quest 3 / 3S OpenXR APK
#   pico         Pico OpenXR APK (existing preset)
#   steamframe   Steam Frame Linux ARM64 build
#   web          Web/WASM static site (alias: wasm)
# Defaults to the host platform (linux on Linux, macos on macOS).
#
# Flags:
#   --clean, -c      Remove build outputs and generated caches before building.
#   --release, -r    Build a release export (default is a debug export).
#   --deploy, -d     Deploy to a connected device (adb install for android/quest/pico).
#   --package, -P    Create the platform installer/package in build/artifacts/.
#
# With no flags, a debug build for the host platform is produced under
# build/<platform>/debug/. Packages are only created when --package is passed.
#
# Environment:
#   GODOT_BIN        Godot 4.8 editor binary to use (auto-detected otherwise)
#   ANDROID_SERIAL   Device serial for adb deploy when several devices are attached
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

GODOT_VERSION="4.8"
TEMPLATES_VERSION="4.8.stable"
VENDORS_VERSION="5.2.1-stable"
VENDORS_URL="https://github.com/GodotVR/godot_openxr_vendors/releases/download/${VENDORS_VERSION}/godotopenxrvendorsaddon.zip"
VENDORS_SHA256="feeac18cae3274b007607ddd032bdf4aaf3f1f60cba13619b7d7e02019dee2f8"
BUILD_DIR="$ROOT/build"
ARTIFACT_DIR="$BUILD_DIR/artifacts"

PLATFORM=""
CLEAN=0
RELEASE=0
DEPLOY=0
PACKAGE=0
GODOT=""
VERSION=""
BUILT_OUTPUTS=()
BUILT_ARTIFACTS=()

usage() {
	awk 'NR > 1 { if ($0 ~ /^#/) { sub(/^# ?/, ""); print } else { exit } }' "${BASH_SOURCE[0]}"
}

log() { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
	case "$1" in
		--platform|-p)
			[ $# -ge 2 ] || die "--platform requires a value"
			PLATFORM="$2"; shift 2 ;;
		--platform=*) PLATFORM="${1#*=}"; shift ;;
		--clean|-c) CLEAN=1; shift ;;
		--release|-r) RELEASE=1; shift ;;
		--deploy|-d) DEPLOY=1; shift ;;
		--package|-P) PACKAGE=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) usage >&2; die "unknown argument: $1" ;;
	esac
done

HOST_OS="$(uname -s)"
case "$HOST_OS" in
	Linux*) HOST_PLATFORM="linux" ;;
	Darwin*) HOST_PLATFORM="macos" ;;
	*) die "unsupported host OS: $HOST_OS (use build.ps1 on Windows)" ;;
esac

[ -n "$PLATFORM" ] || PLATFORM="$HOST_PLATFORM"
case "$(printf '%s' "$PLATFORM" | tr '[:upper:]' '[:lower:]')" in
	web|wasm) PLATFORM="web" ;;
	android|cardboard) PLATFORM="android" ;;
	quest|quest3|quest3s|quest-3|quest-3s|"quest 3"|"quest 3s") PLATFORM="quest" ;;
	pico) PLATFORM="pico" ;;
	steamframe|steam-frame|steam_frame|"steam frame"|linux-arm|linux-arm64) PLATFORM="steamframe" ;;
	windows|win) PLATFORM="windows" ;;
	linux) PLATFORM="linux" ;;
	macos|mac|osx) PLATFORM="macos" ;;
	*) die "invalid platform: $PLATFORM (expected windows, linux, macos, android/cardboard, quest, pico, steamframe or web/wasm)" ;;
esac

MODE="debug"
DEBUG_SUFFIX="-debug"
if [ "$RELEASE" = 1 ]; then
	MODE="release"
	DEBUG_SUFFIX=""
fi

# ---------------------------------------------------------------------------
# Godot binary, version and export templates
# ---------------------------------------------------------------------------
find_godot() {
	if [ -n "${GODOT_BIN:-}" ]; then
		if [ -x "$GODOT_BIN" ]; then printf '%s\n' "$GODOT_BIN"; return 0; fi
		if command -v "$GODOT_BIN" >/dev/null 2>&1; then command -v "$GODOT_BIN"; return 0; fi
		die "GODOT_BIN is set to '$GODOT_BIN' but is not executable"
	fi
	for c in godot godot4 Godot; do
		if command -v "$c" >/dev/null 2>&1; then command -v "$c"; return 0; fi
	done
	for p in \
		"$HOME/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64" \
		"$HOME/godot-ci/Godot_v${GODOT_VERSION}-stable_linux.x86_64" \
		"$HOME/.local/bin/godot" \
		"/usr/local/bin/godot" \
		"/opt/godot/godot" \
		"/Applications/Godot.app/Contents/MacOS/Godot" \
		"$HOME/Applications/Godot.app/Contents/MacOS/Godot"; do
		if [ -x "$p" ]; then printf '%s\n' "$p"; return 0; fi
	done
	return 1
}

templates_dir() {
	case "$HOST_OS" in
		Linux*) printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$TEMPLATES_VERSION" ;;
		Darwin*) printf '%s\n' "$HOME/Library/Application Support/Godot/export_templates/$TEMPLATES_VERSION" ;;
	esac
}

# template_file_for <platform>: prints the template file needed for the current mode
template_file_for() {
	case "$1" in
		windows)
			if [ "$RELEASE" = 1 ]; then echo "windows_release_x86_64.exe"; else echo "windows_debug_x86_64.exe"; fi ;;
		linux)
			if [ "$RELEASE" = 1 ]; then echo "linux_release.x86_64"; else echo "linux_debug.x86_64"; fi ;;
		macos) echo "macos.zip" ;;
		web)
			if [ "$RELEASE" = 1 ]; then echo "web_nothreads_release.zip"; else echo "web_nothreads_debug.zip"; fi ;;
		android|quest|pico)
			if [ "$RELEASE" = 1 ]; then echo "android_release.apk"; else echo "android_debug.apk"; fi ;;
		steamframe)
			if [ "$RELEASE" = 1 ]; then echo "linux_release.arm64"; else echo "linux_debug.arm64"; fi ;;
	esac
}

check_templates() {
	local tdir file missing=0
	tdir="$(templates_dir)"
	file="$(template_file_for "$PLATFORM")"
	if [ ! -f "$tdir/$file" ]; then
		printf 'ERROR: missing Godot %s export template: %s\n' "$TEMPLATES_VERSION" "$tdir/$file" >&2
		missing=1
	fi
	case "$PLATFORM" in
		quest|pico)
			if [ ! -f "$tdir/android_source.zip" ]; then
				printf 'ERROR: missing Godot %s export template: %s (needed for the Gradle based OpenXR Android builds)\n' "$TEMPLATES_VERSION" "$tdir/android_source.zip" >&2
				missing=1
			fi ;;
	esac
	if [ "$missing" = 1 ]; then
		cat >&2 <<EOF

Install the Godot ${GODOT_VERSION} export templates:
  1. Download https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_export_templates.tpz
     (or use Editor > Manage Export Templates in the Godot editor).
  2. Extract the "templates" folder into:
     ${tdir}
EOF
		exit 1
	fi
}

resolve_godot() {
	GODOT="$(find_godot)" || die "Godot ${GODOT_VERSION} not found. Set GODOT_BIN to the Godot ${GODOT_VERSION} editor binary."
	local ver
	ver="$("$GODOT" --version 2>/dev/null | head -n 1 | tr -d '\r')"
	log "Using Godot: $GODOT ($ver)"
	case "$ver" in
		${GODOT_VERSION}.*) ;;
		*) warn "Godot ${GODOT_VERSION} is expected, but the binary reports '$ver'" ;;
	esac
}

# ---------------------------------------------------------------------------
# Common build helpers
# ---------------------------------------------------------------------------
resolve_version() {
	local v=""
	if command -v git >/dev/null 2>&1 && git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
		v="$(git -C "$ROOT" describe --tags --always --dirty 2>/dev/null || true)"
	fi
	if [ -n "$v" ]; then
		VERSION="$(printf '%s' "$v" | tr -cd 'A-Za-z0-9._-')"
	else
		VERSION="dev"
	fi
	[ -n "$VERSION" ] || VERSION="dev"
}

run_import() {
	log "Importing project"
	local logfile="$BUILD_DIR/import.log"
	mkdir -p "$BUILD_DIR"
	touch "$BUILD_DIR/.gdignore"
	if ! "$GODOT" --headless --xr-mode off --path "$ROOT" --import >"$logfile" 2>&1; then
		warn "import failed, retrying once"
		if ! "$GODOT" --headless --xr-mode off --path "$ROOT" --import >"$logfile" 2>&1; then
			tail -n 30 "$logfile" >&2 || true
			die "Godot import failed (see $logfile)"
		fi
	fi
	if grep -q "SCRIPT ERROR" "$logfile"; then
		grep "SCRIPT ERROR" "$logfile" >&2 || true
		die "script errors during import (see $logfile)"
	fi
}

# export_preset <preset name> <output path>
export_preset() {
	local preset="$1" out="$2" flag="--export-debug" logfile
	[ "$RELEASE" = 1 ] && flag="--export-release"
	mkdir -p "$(dirname "$out")"
	log "Exporting '$preset' ($MODE)"
	logfile="$BUILD_DIR/export-$(printf '%s' "$preset" | tr ' /()' '____').log"
	local options=(--headless --xr-mode off --path "$ROOT")
	if [[ "$PLATFORM" == quest || "$PLATFORM" == pico ]] && [ ! -f "$ROOT/android/build/gradlew" ]; then
		options+=(--install-android-build-template)
	fi
	if ! "$GODOT" "${options[@]}" "$flag" "$preset" "$out" >"$logfile" 2>&1; then
		tail -n 40 "$logfile" >&2 || true
		die "export of '$preset' failed (see $logfile)"
	fi
	if grep -q "SCRIPT ERROR" "$logfile"; then
		grep "SCRIPT ERROR" "$logfile" >&2 || true
		die "script errors while exporting '$preset' (see $logfile)"
	fi
	[ -e "$out" ] || die "export of '$preset' did not produce $out"
}

# zip_dir <source dir> <zip file>
zip_dir() {
	local src="$1" out="$2"
	command -v zip >/dev/null 2>&1 || die "the 'zip' tool is required for --package"
	rm -f "$out"
	mkdir -p "$(dirname "$out")"
	(cd "$src" && zip -q -r "$out" .)
	[ -f "$out" ] || die "failed to create $out"
}

# numeric_version <version>: numeric x.y.z version for package metadata
numeric_version() {
	local v="${1#v}" major minor patch
	if printf '%s' "$v" | grep -Eq '^[0-9]+\.[0-9]+'; then
		major="$(printf '%s' "$v" | sed -E 's/^([0-9]+).*/\1/')"
		minor="$(printf '%s' "$v" | sed -E 's/^[0-9]+\.([0-9]+).*/\1/')"
		patch="$(printf '%s' "$v" | sed -E 's/^[0-9]+\.[0-9]+\.([0-9]+).*/\1/')"
		case "$minor" in ''|*[!0-9]*) minor=0 ;; esac
		case "$patch" in ''|*[!0-9]*) patch=0 ;; esac
		echo "${major}.${minor}.${patch}"
	else
		echo "0.0.0"
	fi
}

build_web_core() {
	local py
	if command -v python3 >/dev/null 2>&1; then py="python3"
	elif command -v python >/dev/null 2>&1; then py="python"
	else die "python is required to compile the WebAssembly player core"
	fi
	log "Compiling the WebAssembly player core"
	"$py" "$ROOT/tools/build_web_core.py" || die "WebAssembly player core build failed"
}

ensure_vendors_addon() {
	if [ -f "$ROOT/addons/godotopenxrvendors/plugin.gdextension" ]; then
		return 0
	fi
	log "Downloading the OpenXR vendors plugin ($VENDORS_VERSION) for Android VR builds"
	local tmp="$BUILD_DIR/vendors"
	rm -rf "$tmp"
	mkdir -p "$tmp"
	curl -fsSL -o "$tmp/addon.zip" "$VENDORS_URL" || die "failed to download $VENDORS_URL"
	local sha
	if command -v sha256sum >/dev/null 2>&1; then
		sha="$(sha256sum "$tmp/addon.zip" | awk '{print $1}')"
	else
		sha="$(shasum -a 256 "$tmp/addon.zip" | awk '{print $1}')"
	fi
	[ "$sha" = "$VENDORS_SHA256" ] || die "checksum mismatch for $VENDORS_URL (expected $VENDORS_SHA256, got $sha)"
	(cd "$tmp" && unzip -q addon.zip) || die "failed to extract the OpenXR vendors plugin"
	rm -rf "$ROOT/addons/godotopenxrvendors"
	cp -R "$tmp/asset/addons/godotopenxrvendors" "$ROOT/addons/godotopenxrvendors"
	rm -rf "$tmp"
}

setup_android_keystore() {
	[ "$RELEASE" = 1 ] || return 0
	if [ -n "${GODOT_ANDROID_KEYSTORE_RELEASE_PATH:-}" ]; then
		return 0
	fi
	# No release keystore configured: fall back to Godot's debug keystore so
	# that release APKs can still be built and sideloaded.
	local ks="" p
	for p in \
		"${XDG_DATA_HOME:-$HOME/.local/share}/godot/keystores/debug.keystore" \
		"$HOME/Library/Application Support/Godot/keystores/debug.keystore" \
		"$HOME/.config/godot/keystores/debug.keystore" \
		"$HOME/.local/share/godot/keystores/debug.keystore"; do
		if [ -f "$p" ]; then ks="$p"; break; fi
	done
	if [ -z "$ks" ]; then
		warn "no release keystore configured (GODOT_ANDROID_KEYSTORE_RELEASE_PATH) and no debug keystore found; Android release export may fail"
		return 0
	fi
	warn "no release keystore configured; signing Android release APKs with the debug keystore"
	export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$ks"
	export GODOT_ANDROID_KEYSTORE_RELEASE_USER="${GODOT_ANDROID_KEYSTORE_RELEASE_USER:-androiddebugkey}"
	export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="${GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD:-android}"
}

warn_steamframe_gaps() {
	local core_bin="$ROOT/addons/vrplayer_core/bin/vrplayer_core.linux.template_${MODE}.arm64.so"
	if [ ! -f "$core_bin" ]; then
		warn "missing Linux ARM64 vrplayer_core GDExtension binary ($core_bin); the Steam Frame build will not include the shared native core extension"
	fi
	if [ ! -f "$ROOT/addons/ffmpeg/linuxarm64/libgdffmpeg.linux.template_${MODE}.arm64.so" ]; then
		warn "Linux ARM64 FFmpeg addon is not present; the Steam Frame build supports Theora (.ogv) video only"
	fi
}

# ---------------------------------------------------------------------------
# Platform builds (output goes to build/<platform>/<mode>/)
# ---------------------------------------------------------------------------
build_platform() {
	local p="$1"
	local outdir="$BUILD_DIR/$p/$MODE"
	rm -rf "$outdir"
	mkdir -p "$outdir"

	case "$p" in
		windows)
			export_preset "Windows Desktop" "$outdir/vr-media-player.exe"
			;;
		linux)
			export_preset "Linux/X11" "$outdir/vr-media-player.x86_64"
			chmod +x "$outdir/vr-media-player.x86_64"
			if [ -f "$outdir/camera_import" ]; then chmod +x "$outdir/camera_import"; fi
			;;
		macos)
			export_preset "macOS" "$outdir/vr-media-player-macos.zip"
			;;
		android)
			setup_android_keystore
			export_preset "Android" "$outdir/vr-media-player-android.apk"
			;;
		quest)
			setup_android_keystore
				export_preset "Android VR (Meta Quest)" "$outdir/vr-media-player-quest.apk"
			;;
		pico)
			setup_android_keystore
				export_preset "Android VR (Pico)" "$outdir/vr-media-player-pico.apk"
			;;
		steamframe)
			warn_steamframe_gaps
			export_preset "Linux ARM64" "$outdir/vr-media-player.arm64"
			chmod +x "$outdir/vr-media-player.arm64"
			;;
		web)
			export_preset "Web" "$outdir/index.html"
			touch "$outdir/.nojekyll"
			;;
		*) die "unsupported platform: $p" ;;
	esac

	BUILT_OUTPUTS+=("$outdir")
	log "Built $outdir"
}

# ---------------------------------------------------------------------------
# Packaging (only with --package; output goes to build/artifacts/)
# ---------------------------------------------------------------------------
package_linux_deb() {
	local outdir="$1"
	local debver debroot debfile installed_kb
	if ! command -v dpkg-deb >/dev/null 2>&1; then
		warn "dpkg-deb not found - skipping the .deb package (portable .zip was still created)"
		return 0
	fi
	debver="$(numeric_version "$VERSION")"
	[ "$RELEASE" = 1 ] || debver="${debver}~debug"
	debroot="$BUILD_DIR/linux/${MODE}-deb"
	rm -rf "$debroot"
	mkdir -p "$debroot/DEBIAN" "$debroot/usr/lib/vr-media-player" "$debroot/usr/bin" \
		"$debroot/usr/share/applications" "$debroot/usr/share/icons/hicolor/256x256/apps" \
		"$debroot/usr/share/doc/vr-media-player"
	cp -R "$outdir"/. "$debroot/usr/lib/vr-media-player/"
	ln -s ../lib/vr-media-player/vr-media-player.x86_64 "$debroot/usr/bin/vr-media-player"
	cp "$ROOT/icon.png" "$debroot/usr/share/icons/hicolor/256x256/apps/vr-media-player.png"
	cp "$ROOT/LICENSE" "$debroot/usr/share/doc/vr-media-player/copyright"
	cat > "$debroot/usr/share/applications/vr-media-player.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=VR Media Player
Comment=Video player and image viewer for VR and desktop
Exec=vr-media-player %f
Icon=vr-media-player
Terminal=false
Categories=AudioVideo;Video;Player;
EOF
	installed_kb="$(du -sk "$debroot/usr" | cut -f1)"
	cat > "$debroot/DEBIAN/control" <<EOF
Package: vr-media-player
Version: $debver
Section: video
Priority: optional
Architecture: amd64
Depends: libgomp1
Installed-Size: $installed_kb
Maintainer: VR Media Player contributors <noreply@github.com>
Homepage: https://github.com/binbuf/vr-theater-360
Description: Video player and image viewer for VR and desktop
 VR Media Player plays 2D/3D and 180/360 degree videos and images in VR
 (OpenXR) and on the desktop. It supports the optional EIRTeam.FFmpeg GDExtension for
 video decoding on Linux x86_64.
EOF
	debfile="$ARTIFACT_DIR/vr-media-player_${debver}_amd64.deb"
	rm -f "$debfile"
	if ! dpkg-deb --root-owner-group --build "$debroot" "$debfile" >/dev/null 2>&1; then
		if ! fakeroot dpkg-deb --build "$debroot" "$debfile" >/dev/null 2>&1; then
			warn "dpkg-deb failed - skipping the .deb package (portable .zip was still created)"
			return 0
		fi
	fi
	BUILT_ARTIFACTS+=("$debfile")
	log "Packaged $debfile"
}

package_macos_dmg() {
	local zipfile="$1"
	local dmgfile="$ARTIFACT_DIR/vr-media-player-${VERSION}-macos-universal${DEBUG_SUFFIX}.dmg"
	if ! command -v hdiutil >/dev/null 2>&1; then
		warn "hdiutil not available (not running on macOS) - skipping the .dmg installer; the .app zip is still available"
		return 0
	fi
	local stage
	stage="$(mktemp -d)/dmg"
	mkdir -p "$stage"
	unzip -q "$zipfile" -d "$stage"
	ln -s /Applications "$stage/Applications"
	rm -f "$dmgfile"
	log "Building macOS disk image"
	if hdiutil create -volname "VR Media Player" -srcfolder "$stage" -ov -format UDZO "$dmgfile" >/dev/null; then
		BUILT_ARTIFACTS+=("$dmgfile")
		log "Packaged $dmgfile"
	else
		warn "hdiutil failed - skipping the .dmg installer"
	fi
	rm -rf "$(dirname "$stage")"
}

package_platform() {
	local p="$1"
	local outdir="$BUILD_DIR/$p/$MODE"
	local art

	case "$p" in
		windows)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-windows-x86_64${DEBUG_SUFFIX}.zip"
			zip_dir "$outdir" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			;;
		linux)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-linux-x86_64${DEBUG_SUFFIX}.zip"
			zip_dir "$outdir" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			package_linux_deb "$outdir"
			;;
		macos)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-macos-universal${DEBUG_SUFFIX}.zip"
			mkdir -p "$ARTIFACT_DIR"
			cp "$outdir/vr-media-player-macos.zip" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			package_macos_dmg "$art"
			;;
		android)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-android-arm64${DEBUG_SUFFIX}.apk"
			mkdir -p "$ARTIFACT_DIR"
			cp "$outdir/vr-media-player-android.apk" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			;;
		quest)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-android-quest${DEBUG_SUFFIX}.apk"
			mkdir -p "$ARTIFACT_DIR"
			cp "$outdir/vr-media-player-quest.apk" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			;;
		pico)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-android-pico${DEBUG_SUFFIX}.apk"
			mkdir -p "$ARTIFACT_DIR"
			cp "$outdir/vr-media-player-pico.apk" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			;;
		steamframe)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-linux-arm64${DEBUG_SUFFIX}.zip"
			zip_dir "$outdir" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			;;
		web)
			art="$ARTIFACT_DIR/vr-media-player-${VERSION}-web${DEBUG_SUFFIX}.zip"
			zip_dir "$outdir" "$art"
			BUILT_ARTIFACTS+=("$art")
			log "Packaged $art"
			;;
	esac
}

# ---------------------------------------------------------------------------
# Deploy (connected devices)
# ---------------------------------------------------------------------------
adb_pick_serial() {
	command -v adb >/dev/null 2>&1 || die "adb is required for --deploy; install Android platform-tools and put adb on PATH"
	local serials=() line
	while IFS= read -r line; do
		case "$line" in
			*$'\tdevice'*) serials+=("${line%%$'\t'*}") ;;
		esac
	done < <(adb devices | tail -n +2)
	if [ -n "${ANDROID_SERIAL:-}" ]; then
		local s
		for s in "${serials[@]:-}"; do
			if [ "$s" = "$ANDROID_SERIAL" ]; then printf '%s\n' "$ANDROID_SERIAL"; return 0; fi
		done
		die "ANDROID_SERIAL=$ANDROID_SERIAL is not a connected adb device"
	fi
	if [ "${#serials[@]}" -eq 0 ]; then
		die "no Android device connected (see 'adb devices'); enable USB/ADB debugging on the device"
	fi
	if [ "${#serials[@]}" -gt 1 ]; then
		die "multiple Android devices connected (${serials[*]}); set ANDROID_SERIAL to choose one"
	fi
	printf '%s\n' "${serials[0]}"
}

deploy_android() {
	local p="$1"
	local outdir="$BUILD_DIR/$p/$MODE"
	local apk pkg serial
	case "$p" in
		android) apk="$outdir/vr-media-player-android.apk"; pkg="io.github.binbuf.vrtheater360" ;;
		quest) apk="$outdir/vr-media-player-quest.apk"; pkg="io.github.binbuf.vrtheater360.vr" ;;
		pico) apk="$outdir/vr-media-player-pico.apk"; pkg="io.github.binbuf.vrtheater360.pico" ;;
	esac
	[ -f "$apk" ] || die "no built APK at $apk"
	serial="$(adb_pick_serial)"
	log "Installing $(basename "$apk") on $serial"
	adb -s "$serial" install -r "$apk" >/dev/null || die "adb install failed"
	log "Installed $pkg"
	if adb -s "$serial" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; then
		log "Launched $pkg"
	else
		warn "installed $pkg but could not launch it automatically"
	fi
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [ "$CLEAN" = 1 ]; then
	log "Cleaning build outputs"
	rm -rf "$BUILD_DIR"
	rm -rf "$ROOT/android"
	rm -f "$ROOT/web/vrplayer_core.js" "$ROOT/web/vrplayer_core.wasm" "$ROOT/web/bridge.generated.js"
fi

resolve_version
resolve_godot
check_templates

if [ "$PLATFORM" = "web" ]; then
	build_web_core
fi
if [[ "$PLATFORM" == quest || "$PLATFORM" == pico ]]; then ensure_vendors_addon; fi
run_import
build_platform "$PLATFORM"

if [ "$DEPLOY" = 1 ]; then
	case "$PLATFORM" in
		android|quest|pico) deploy_android "$PLATFORM" ;;
		steamframe) log "Deploy is not applicable for steamframe yet (no connected-device deployment path implemented); skipping" ;;
		*) log "Deploy is not applicable for platform '$PLATFORM' (no connected-device deployment); skipping" ;;
	esac
fi

if [ "$PACKAGE" = 1 ]; then
	package_platform "$PLATFORM"
fi

log "Done. Build output:"
for o in "${BUILT_OUTPUTS[@]}"; do
	printf '  %s\n' "$o"
done
if [ "${#BUILT_ARTIFACTS[@]}" -gt 0 ]; then
	log "Artifacts:"
	for a in "${BUILT_ARTIFACTS[@]}"; do
		printf '  %s\n' "$a"
	done
fi
