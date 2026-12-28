#!/usr/bin/env python3
"""Build the VR player C++ core GDExtension with SCons.

Requires godot-cpp (run tools/fetch_godot_cpp.py or set GODOT_CPP_PATH) and
SCons. On Windows, MSVC is located with vswhere and vcvars64.bat is loaded.
"""

from __future__ import annotations

import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def host_platform() -> str:
    if sys.platform.startswith("win"):
        return "windows"
    if sys.platform == "darwin":
        return "macos"
    return "linux"


def host_arch() -> str:
    machine = platform.machine().lower()
    if machine in {"arm64", "aarch64"}:
        return "arm64"
    return "x86_64"


def find_vcvars() -> Path | None:
    vswhere = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")) / "Microsoft Visual Studio" / "Installer" / "vswhere.exe"
    if not vswhere.exists():
        return None
    try:
        result = subprocess.run(
            [str(vswhere), "-latest", "-products", "*", "-property", "installationPath"],
            capture_output=True,
            text=True,
            check=True,
        )
    except subprocess.CalledProcessError:
        return None
    install = result.stdout.strip().splitlines()[0] if result.stdout.strip() else ""
    if not install:
        return None
    candidate = Path(install) / "VC" / "Auxiliary" / "Build" / "vcvars64.bat"
    return candidate if candidate.exists() else None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--target", choices=["debug", "release"], default="debug")
    parser.add_argument("--platform", default=host_platform())
    parser.add_argument("--arch")
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()

    if not args.arch:
        args.arch = {"macos": "universal", "android": "arm64"}.get(args.platform, host_arch())
    godot_cpp = Path(os.environ.get("GODOT_CPP_PATH", str(ROOT / "thirdparty" / "godot-cpp")))
    if not (godot_cpp / "SConstruct").exists():
        print("godot-cpp not found; run: python tools/fetch_godot_cpp.py", file=sys.stderr)
        return 1
    scons = shutil.which("scons")
    if scons is None:
        print("scons not found on PATH", file=sys.stderr)
        return 1

    env = os.environ.copy()
    env["GODOT_CPP_PATH"] = str(godot_cpp.resolve())
    if args.platform == "android" and sys.platform == "win32" and "LOCALAPPDATA" in env:
        env.setdefault("ANDROID_HOME", env.get("ANDROID_SDK_ROOT", str(Path(env["LOCALAPPDATA"]) / "Android/Sdk")))
    scons_args = [
        "-C", str(ROOT / "src" / "gdextension"),
        f"platform={args.platform}",
        f"target=template_{args.target}",
        f"arch={args.arch}",
        "api_version=4.8",
        "build_profile=" + str(ROOT / "src" / "gdextension" / "build_profile.json"),
        f"-j{args.jobs}",
    ]
    if args.platform == "windows" and "cl" not in env.get("CC", "").lower():
        vcvars = find_vcvars()
        if vcvars is None:
            print("Visual Studio vcvars64.bat not found; run from a Developer Command Prompt", file=sys.stderr)
            return 1
        command = f'call "{vcvars}" >nul && "{scons}" ' + " ".join(f'"{a}"' for a in scons_args)
        print("+", command)
        return subprocess.run(command, cwd=ROOT, env=env, shell=True).returncode
    command = [scons] + scons_args
    print("+", " ".join(command))
    return subprocess.run(command, cwd=ROOT, env=env).returncode


if __name__ == "__main__":
    raise SystemExit(main())
