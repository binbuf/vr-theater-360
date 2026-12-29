#!/usr/bin/env python3
"""Canonical verification runner for VR Media Player.

Default: build and run the C++20 core tests, ensure the debug GDExtension is
current, and run the Godot headless integration tests.

--full additionally runs a headless Godot import sync and builds the release
GDExtension. Exit code is non-zero if any required check fails.
"""

from __future__ import annotations

import argparse
import os
import platform
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GODOT_ERROR_PATTERNS = re.compile(
    r"(SCRIPT ERROR|Parse Error|Compile Error|Failed to load script|Failed to load dynamic library|^ERROR:|^WARNING:|Segmentation fault|core dumped)",
    re.MULTILINE,
)
def warning_lines(text: str) -> list[str]:
    return [line.strip() for line in text.splitlines() if "warning" in line.lower()]


def host_platform() -> str:
    if sys.platform.startswith("win"):
        return "windows"
    if sys.platform == "darwin":
        return "macos"
    return "linux"


def host_arch() -> str:
    return "arm64" if platform.machine().lower() in {"arm64", "aarch64"} else "x86_64"


def print_result(name: str, ok: bool, detail: str = "") -> None:
    status = "PASS" if ok else "FAIL"
    print(f"[{status}] {name}" + (f" — {detail}" if detail else ""))


def run(cmd: list[str], env: dict[str, str] | None = None, timeout: int = 900) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=ROOT,
        env=env,
        capture_output=True,
        text=True,
        errors="replace",
        timeout=timeout,
    )


def find_tool(name: str, extra: list[str] | None = None) -> str | None:
    candidates: list[str] = []
    if extra:
        candidates.extend(extra)
    found = shutil.which(name)
    if found:
        candidates.append(found)
    for candidate in candidates:
        if Path(candidate).exists():
            return candidate
    return None


def build_core() -> tuple[bool, str]:
    msys_bin = Path("C:/msys64/ucrt64/bin")
    cmake_extra = [str(msys_bin / "cmake.exe")] if (msys_bin / "cmake.exe").exists() else []
    cmake = find_tool("cmake", cmake_extra)
    if cmake is None:
        return False, "cmake not found"
    env = os.environ.copy()
    if msys_bin.exists() and str(msys_bin).lower() not in env.get("PATH", "").lower():
        env["PATH"] = str(msys_bin) + os.pathsep + env.get("PATH", "")
    ninja = shutil.which("ninja", path=env.get("PATH"))
    configure = [cmake, "-S", str(ROOT), "-B", str(ROOT / "build" / "core"), "-DCMAKE_BUILD_TYPE=Debug"]
    if ninja:
        configure += ["-G", "Ninja"]
    result = run(configure, env=env)
    configure_output = (result.stdout or "") + (result.stderr or "")
    if result.returncode != 0:
        return False, f"cmake configure failed: {configure_output.strip().splitlines()[-1:]}"
    if warning_lines(configure_output):
        return False, "cmake configure warnings: " + " | ".join(warning_lines(configure_output)[:5])
    result = run([cmake, "--build", str(ROOT / "build" / "core")], env=env)
    build_output = (result.stdout or "") + (result.stderr or "")
    if result.returncode != 0:
        return False, "cmake build failed: " + build_output[-800:]
    if warning_lines(build_output):
        return False, "compiler warnings: " + " | ".join(warning_lines(build_output)[:5])
    test_exe = ROOT / "build" / "core" / ("vrplayer_core_tests.exe" if sys.platform.startswith("win") else "vrplayer_core_tests")
    if not test_exe.exists():
        return False, f"core test executable missing: {test_exe}"
    result = run([str(test_exe)], env=env, timeout=120)
    output = (result.stdout or "") + (result.stderr or "")
    if result.returncode != 0:
        return False, output[-1200:]
    if warning_lines(output):
        return False, "core test warnings: " + " | ".join(warning_lines(output)[:5])
    lines = [line for line in output.strip().splitlines() if line.strip()]
    return True, lines[-1] if lines else "core tests passed"


def extension_binary(platform_name: str, target: str, arch: str) -> Path:
    suffix = {
        "windows": ".dll",
        "linux": ".so",
        "android": ".so",
        "macos": ".dylib",
    }.get(platform_name, ".so")
    if platform_name == "macos":
        name = f"vrplayer_core.macos.template_{target}.universal.dylib"
    else:
        name = f"vrplayer_core.{platform_name}.template_{target}.{arch}{suffix}"
    return ROOT / "addons" / "vrplayer_core" / "bin" / name


def extension_sources() -> list[Path]:
    paths = [p for p in (ROOT / "src" / "core").iterdir() if p.suffix in {".cpp", ".h"}]
    paths += list((ROOT / "src" / "gdextension").glob("*.cpp"))
    paths += list((ROOT / "src" / "gdextension").glob("*.h"))
    paths.append(ROOT / "src" / "gdextension" / "SConstruct")
    paths.append(ROOT / "src" / "gdextension" / "build_profile.json")
    paths.append(ROOT / "tools" / "build_gdextension.py")
    return [path for path in paths if path.is_file()]


def ensure_extension(target: str) -> tuple[bool, str]:
    binary = extension_binary(host_platform(), target, host_arch())
    newest_source = max((path.stat().st_mtime for path in extension_sources()), default=0.0)
    needs_build = not binary.exists() or newest_source > binary.stat().st_mtime
    if needs_build:
        script = ROOT / "tools" / "build_gdextension.py"
        result = run([sys.executable, str(script), "--target", target])
        output = ((result.stdout or "") + (result.stderr or "")).strip()
        if result.returncode != 0:
            return False, f"GDExtension build failed: {output[-1000:]}"
        warnings = warning_lines(output)
        if warnings:
            return False, "GDExtension compiler warnings: " + " | ".join(warnings[:5])
    if not binary.exists():
        return False, f"extension binary missing: {binary}"
    return True, str(binary.relative_to(ROOT))


def find_godot() -> str | None:
    candidates = [
        os.environ.get("GODOT_BIN", ""),
        r"C:\Godot\Godot_v4.8-stable_win64_console.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).exists():
            return candidate
    return shutil.which("godot") or shutil.which("godot4")


def run_godot_test(godot: str, script: str, timeout: int = 180) -> tuple[bool, str]:
    cmd = [godot, "--headless", "--xr-mode", "off", "--path", str(ROOT), "--script", script]
    result = run(cmd, timeout=timeout)
    output = (result.stdout or "") + (result.stderr or "")
    bad = GODOT_ERROR_PATTERNS.search(output)
    if result.returncode != 0 or bad:
        lines = [line for line in output.splitlines() if line.strip()]
        return False, f"exit={result.returncode}; " + " | ".join(lines[-12:])
    summary = [line for line in output.splitlines() if "test completed" in line]
    return True, summary[-1] if summary else "passed"


def run_web_core() -> tuple[bool, str]:
    node = shutil.which("node")
    if node is None:
        return False, "node not found"
    emsdk = os.environ.get("EMSDK", "")
    emxx = shutil.which("em++")
    if emxx is None and not emsdk:
        return False, "Emscripten not active (set EMSDK or PATH)"
    build = run([sys.executable, str(ROOT / "tools" / "build_web_core.py")], timeout=300)
    if build.returncode != 0 or warning_lines(build.stdout + build.stderr):
        return False, "WASM build failed: " + ((build.stderr or build.stdout or "").strip()[-800:])
    test = run([node, str(ROOT / "web" / "test_bridge.js")], timeout=120)
    output = ((test.stdout or "") + (test.stderr or "")).strip()
    if test.returncode != 0 or warning_lines(output):
        return False, output[-800:]
    return True, output.splitlines()[-1] if output else "passed"


def run_without_extension(godot: str) -> tuple[bool, str]:
    manifest = ROOT / "addons" / "vrplayer_core" / "vrplayer_core.gdextension"
    disabled = manifest.with_suffix(".gdextension.verify-disabled")
    extension_list = ROOT / ".godot" / "extension_list.cfg"
    original_list = extension_list.read_text(encoding="utf-8") if extension_list.exists() else None
    if not manifest.exists():
        return False, f"extension manifest missing: {manifest}"
    try:
        manifest.rename(disabled)
        if original_list is not None:
            filtered = "\n".join(
                line for line in original_list.splitlines() if "vrplayer_core" not in line
            )
            extension_list.write_text(filtered + ("\n" if filtered else ""), encoding="utf-8")
        return run_godot_test(godot, "tests/no_extension.gd")
    finally:
        if disabled.exists() and not manifest.exists():
            disabled.rename(manifest)
        if original_list is not None:
            extension_list.write_text(original_list, encoding="utf-8")


def run_import(godot: str) -> tuple[bool, str]:
    result = run([godot, "--headless", "--xr-mode", "off", "--path", str(ROOT), "--import"], timeout=300)
    output = (result.stdout or "") + (result.stderr or "")
    bad = GODOT_ERROR_PATTERNS.search(output)
    if result.returncode != 0 or bad:
        lines = [line for line in output.splitlines() if GODOT_ERROR_PATTERNS.search(line)]
        return False, f"exit={result.returncode}; " + " | ".join(lines[:8])
    return True, "headless import clean"


def needs_full_verification() -> bool:
    # Include untracked, staged and unstaged paths even when the index is clean.
    try:
        result = run(["git", "status", "--porcelain=v1", "-z", "--untracked-files=all"], timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return True
    if result.returncode or result.stdout:
        return True
    inputs = [p for p in extension_sources() if p.parent.name == "core"]
    inputs += [ROOT / "src/web/bridge.cpp", ROOT / "tools/build_web_core.py"]
    outputs = [extension_binary(host_platform(), mode, host_arch()) for mode in ("debug", "release")]
    web = [ROOT / "web/vrplayer_core.js", ROOT / "web/vrplayer_core.wasm"]
    try:
        if not (ROOT / ".godot/global_script_class_cache.cfg").exists():
            return True
        return (min(p.stat().st_mtime for p in outputs) < max(p.stat().st_mtime for p in extension_sources())
                or min(p.stat().st_mtime for p in web) < max(p.stat().st_mtime for p in inputs))
    except OSError:
        return True


def run_render_test(godot: str) -> tuple[bool, str]:
    result = run([godot, "--xr-mode", "off", "--path", str(ROOT), "--resolution", "960x540",
                  "--script", "tests/projection_render.gd"], timeout=90)
    output = result.stdout + result.stderr
    if result.returncode or GODOT_ERROR_PATTERNS.search(output) or "completed with 0 failure(s)" not in output:
        return False, output[-1000:]
    return True, "rendered eye selection, rear hemisphere and flat return"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--full", action="store_true", help="also run headless import and build release extension")
    parser.add_argument("--skip-import", action="store_true", help="skip headless import in --full")
    parser.add_argument("--compatibility", action="store_true",
                        help="also render FFmpeg reference projections and decode HEVC/AV1 with the optional plugin")
    parser.add_argument("--camera-sample", action="append", type=Path, default=[],
                        help="play a local camera original in both renderers and test MP4 export (repeatable)")
    parser.add_argument("--visual", action="store_true", help="render projection samples on a real GPU")
    args = parser.parse_args()
    args.visual = args.visual or args.compatibility or bool(args.camera_sample)
    args.full = args.full or args.compatibility or needs_full_verification()

    started = time.time()
    failures = 0
    blocked = 0
    skipped = 0
    passed = 0
    print(f"VR Media Player verification ({host_platform()} {host_arch()})")

    # MSVC and Ninja object files also use the .obj mesh extension.
    (ROOT / "build").mkdir(exist_ok=True)
    (ROOT / "build/.gdignore").touch()
    ok, detail = build_core()
    print_result("C++20 core tests", ok, detail)
    failures += int(not ok)
    passed += int(ok)

    ok, detail = ensure_extension("debug")
    print_result("GDExtension debug build", ok, detail)
    failures += int(not ok)
    passed += int(ok)

    if args.full:
        ok, detail = ensure_extension("release")
        print_result("GDExtension release build", ok, detail)
        failures += int(not ok)
        passed += int(ok)
        ok, detail = run_web_core()
        print_result("WASM core bridge (Node)", ok, detail)
        failures += int(not ok)
        passed += int(ok)

    else:
        print("[SKIP] release and Web builds (unchanged checkout)")
        skipped += 2

    godot = find_godot()
    if godot is None:
        print_result("Godot headless tests", False, "Godot 4.8 binary not found (set GODOT_BIN)")
        failures += 1
        blocked += 4
    else:
        # Import sync runs before integration tests so scenes/scripts are
        # scanned in a clean order, as required by the verification rules.
        if args.full and not args.skip_import:
            ok, detail = run_import(godot)
            print_result("Godot headless import", ok, detail)
            failures += int(not ok)
            passed += int(ok)
        else:
            print("[SKIP] import sync")
            skipped += 1
        for script in ["tests/core_bridge.gd", "tests/home.gd"]:
            ok, detail = run_godot_test(godot, script)
            print_result(f"Godot test {script}", ok, detail)
            failures += int(not ok)
            passed += int(ok)
        ok, detail = run_without_extension(godot)
        print_result("Godot test tests/no_extension.gd (native extension disabled)", ok, detail)
        failures += int(not ok)
        passed += int(ok)

        if args.visual:
            ok, detail = run_render_test(godot)
            print_result("Projection render", ok, detail)
            failures += int(not ok)
            passed += int(ok)
        else:
            print("[SKIP] GPU checks (use --visual)")
            skipped += 1

        if args.camera_sample and not all(p.is_file() for p in args.camera_sample):
            print_result("Camera import", False, "One or more local camera samples are missing")
            blocked += 1
            failures += 1
        elif args.camera_sample:
            paths = [str(p.resolve()) for p in args.camera_sample]
            for renderer in ("forward_plus", "gl_compatibility"):
                result = run([godot, "--xr-mode", "off", "--path", str(ROOT), "--resolution", "960x540",
                              "--rendering-method", renderer, "--script", "tests/direct_camera.gd", "--", *paths],
                             timeout=(500 if os.getenv("VRPLAYER_CAMERA_STRESS") == "1" else 90) * len(paths))
                output = result.stdout + result.stderr
                ok = (result.returncode == 0 and not GODOT_ERROR_PATTERNS.search(output)
                      and "Direct camera playback completed" in output)
                print_result("Direct camera " + renderer, ok, output[-2200:])
                failures += int(not ok)
                passed += int(ok)
            result = run([godot, "--xr-mode", "off", "--path", str(ROOT), "--resolution", "960x540",
                          "--script", "tests/camera_import.gd", "--", *paths], timeout=120 * len(paths))
            output = result.stdout + result.stderr
            ok = result.returncode == 0 and not GODOT_ERROR_PATTERNS.search(output) and "Camera import completed with 0 failure(s)" in output
            print_result("Camera import", ok, output[-1200:])
            failures += int(not ok)
            passed += int(ok)

        if args.compatibility:
            result = run([sys.executable, str(ROOT / "tools/check_media.py"), godot], timeout=360)
            output = result.stdout + result.stderr
            ok = result.returncode == 0 and not GODOT_ERROR_PATTERNS.search(output) and "Media checks complete" in output
            print_result("Media compatibility", ok, output[-1400:])
            failures += int(not ok)
            passed += int(ok)

    print(f"Completed in {time.time() - started:.1f}s; passed={passed}; failed={failures}; skipped={skipped}; blocked={blocked}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
