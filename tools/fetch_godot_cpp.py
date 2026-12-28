#!/usr/bin/env python3
"""Fetch the pinned godot-cpp checkout into a gitignored directory."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PINNED_COMMIT = "7d69bf214ce5f4bd2a75ce9047f606bdd536e679"
REPO_URL = "https://github.com/godotengine/godot-cpp.git"


def run(cmd: list[str], cwd: Path | None = None) -> None:
    print("+", " ".join(cmd))
    subprocess.run(cmd, cwd=cwd, check=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--path", default=str(ROOT / "thirdparty" / "godot-cpp"))
    parser.add_argument("--commit", default=PINNED_COMMIT)
    args = parser.parse_args()
    dest = Path(args.path)
    if (dest / "SConstruct").exists():
        head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=dest, text=True).strip()
        if head != args.commit:
            print(f"godot-cpp at {dest} is {head}, expected {args.commit}", file=sys.stderr)
            return 1
        (dest / ".gdignore").touch()
        print(f"godot-cpp already present at {dest}")
        return 0
    dest.parent.mkdir(parents=True, exist_ok=True)
    if not (dest / ".git").exists():
        dest.mkdir(parents=True, exist_ok=True)
        run(["git", "init"], cwd=dest)
        run(["git", "remote", "add", "origin", REPO_URL], cwd=dest)
    run(["git", "fetch", "--depth", "1", "origin", args.commit], cwd=dest)
    run(["git", "checkout", "--detach", "FETCH_HEAD"], cwd=dest)
    (dest / ".gdignore").touch()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
