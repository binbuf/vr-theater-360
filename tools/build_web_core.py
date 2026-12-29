#!/usr/bin/env python3
"""Compile the shared C++20 core to a standalone WebAssembly module for WebXR.

Requires Emscripten (em++). Set EMSDK to an emsdk checkout, or have em++ on PATH.
Outputs build/web/vrplayer_core.js, vrplayer_core.wasm and bridge.js.
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def build_command(out_js: Path) -> list[str]:
    sources = [str(ROOT / "src" / "web" / "bridge.cpp")] + sorted(
        str(path) for path in (ROOT / "src" / "core").glob("*.cpp")
    )
    return [
        "em++",
        "-std=c++20",
        "-O2",
        "-lembind",
        "-fexceptions",
        "-sMODULARIZE=1",
        "-sEXPORT_NAME=createVRPlayerCore",
        "-sENVIRONMENT=web,node",
        "-sALLOW_MEMORY_GROWTH=1",
        "-sFILESYSTEM=0",
        "-I", str(ROOT / "src" / "core"),
        *sources,
        "-o", str(out_js),
    ]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--emsdk", default=os.environ.get("EMSDK", ""))
    args = parser.parse_args()
    out_dir = ROOT / "build" / "web"
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir.parent / ".gdignore").touch()
    out_js = out_dir / "vrplayer_core.js"
    command = build_command(out_js)

    emsdk = Path(args.emsdk) if args.emsdk else None
    env = os.environ.copy()
    if shutil.which("em++"):
        result = subprocess.run(command, cwd=ROOT, env=env)
    elif emsdk is not None and (emsdk / "emsdk_env.bat").exists():
        quoted = " ".join(f'"{part}"' for part in command)
        shell_command = f'call "{emsdk / "emsdk_env.bat"}" >nul 2>nul && {quoted}'
        result = subprocess.run(shell_command, cwd=ROOT, env=env, shell=True)
    elif emsdk is not None and (emsdk / "emsdk_env.sh").exists():
        quoted = " ".join(f'"{part}"' for part in command)
        shell_command = f'. "{emsdk / "emsdk_env.sh"}" >/dev/null 2>&1 && {quoted}'
        result = subprocess.run(shell_command, cwd=ROOT, env=env, shell=True, executable="/bin/bash")
    else:
        print("em++ not found. Install/activate Emscripten and set EMSDK or PATH.", file=sys.stderr)
        return 1
    if result.returncode != 0:
        return result.returncode
    shutil.copyfile(ROOT / "web" / "bridge.js", out_dir / "bridge.js")
    # The Godot Web export reads these three files from res://web/ through the
    # JavaScriptBridge adapter. They are generated, gitignored build artifacts.
    for name in ["vrplayer_core.js", "vrplayer_core.wasm"]:
        shutil.copyfile(out_dir / name, ROOT / "web" / name)
    print(f"Built {out_js.relative_to(ROOT)} and staged web/ bridge assets")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
