"""Build the optional Windows x86-64 and Linux decoder using Godot 4.8 and LGPL FFmpeg 8.1."""
from __future__ import annotations

import argparse
import configparser
import filecmp
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile

from build_gdextension import find_vcvars
from fetch_godot_cpp import PINNED_COMMIT

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "build" / "decoder"
SOURCE = "c13d11dbd3a09ec4ed533b745aa2e1f043f33abe"
URL = "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/autobuild-2026-12-28-13-27/"
DIGEST = {
    "win64": "8f8d44699b566bdf60826ed4d30a14712f74eb28abce76cc8e7b2f7395f468f4",
    "linuxarm64": "8fb6bce8be947256fac5e9456e70eea4df2d38d69d5388e61a0068bebab3a476",
    "linux64": "05050162ef8e1ce9c0f91f9260a5d6d198737720db0ac27ba92131683112c1d8",
}
HOST = "windows" if sys.platform == "win32" else "linux"
ARCH = "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "x86_64"
TARGET = "win64" if HOST == "windows" else "linux64"
GPL = "https://raw.githubusercontent.com/FFmpeg/FFmpeg/c9f829d653/COPYING.GPLv3"
ADDON = ROOT / "addons" / "ffmpeg"


def export(repo: Path, revision: str, dest: Path) -> None:
    data = subprocess.check_output(["git", "archive", revision], cwd=repo)
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        archive.extractall(dest, filter="data")


def sdk() -> Path:
    name = "ffmpeg-n8.1.4-54-gc9f829d653-" + TARGET + "-lgpl-shared-8.1"
    package = WORK / (name + (".zip" if HOST == "windows" else ".tar.xz"))
    if not package.exists():
        urllib.request.urlretrieve(URL + package.name, package)
    if hashlib.sha256(package.read_bytes()).hexdigest() != DIGEST[TARGET]:
        raise SystemExit(f"Invalid archive digest for {package}")
    if HOST == "windows":
        with zipfile.ZipFile(package) as archive:
            archive.extractall(WORK)
    else:
        with tarfile.open(package) as archive:
            archive.extractall(WORK, filter="data")
    return WORK / name


def build(lib: Path) -> Path:
    repo = WORK / "upstream"
    if not repo.exists():
        subprocess.run(["git", "init", str(repo)], check=True)
    if subprocess.run(["git", "cat-file", "-e", SOURCE], cwd=repo, stderr=subprocess.DEVNULL).returncode:
        subprocess.run(["git", "fetch", "--depth", "1", "https://github.com/EIRTeam/EIRTeam.FFmpeg.git", SOURCE],
                       cwd=repo, check=True)
    src = WORK / "source"
    export(repo, SOURCE, src)
    patch = (ROOT / "tools/ffmpeg-8.patch").read_bytes().replace(b"\r\n", b"\n")
    # Upstream uses mixed CRLF and LF in its compatibility headers.
    for file in src.glob("gdextension_build/*.h"):
        file.write_bytes(file.read_bytes().replace(b"\r\n", b"\n"))
    # Run outside the parent repository so only the exported tree is patched.
    subprocess.run(["git", "apply", "--ignore-space-change", "-"], cwd=src, input=patch, check=True,
                   env={**os.environ, "GIT_CEILING_DIRECTORIES": str(WORK)})
    gd = src / "gdextension_build"
    register = src / "register_types.cpp"
    register.write_text(register.read_text(encoding="utf-8").replace(
        "void initialize_ffmpeg_module(", "void register_camera_player();\nvoid initialize_ffmpeg_module("
    ).replace("GDREGISTER_CLASS(FFmpegVideoStream);",
              "GDREGISTER_CLASS(FFmpegVideoStream);\n\tregister_camera_player();"), encoding="utf-8")
    script = gd / "SConstruct"
    text = script.read_text(encoding="utf-8")
    # Register the local SDK in the plugin script. Passing ffmpeg_path on
    # the command line leaks it into godot-cpp's independent option parser.
    text = text.replace('("ffmpeg_path", "Path to FFmpeg", "")',
                        f'("ffmpeg_path", "Path to FFmpeg", {str(lib)!r})')
    if TARGET == "linuxarm64":
        text = text.replace('addon_platform_dir += env["platform"]', 'addon_platform_dir += "linuxarm64"')
        text = text.replace('env = SConscript("./godot-cpp/SConstruct")', """
import os
env = Environment(tools=["default"], PLATFORM="")
prefix = os.environ.get("CROSS_COMPILE", "")
if prefix:
    for key, tool in [("CC", "gcc"), ("CXX", "g++"), ("AR", "ar"), ("RANLIB", "ranlib")]:
        env[key] = prefix + tool
env = SConscript("./godot-cpp/SConstruct", exports=["env"])
""")
    # Compile only our playback backend with C++20 and exception support.
    camera_dir = ROOT / "src/camera"
    text = text.replace('if env["platform"] == "macos":', f"""
camera_env = env.Clone()
camera_env.Append(CPPPATH=[{str(camera_dir)!r}, {str(ROOT / 'src/core')!r}])
for group in ['CCFLAGS', 'CXXFLAGS']:
    camera_env[group] = [flag for flag in camera_env[group] if not str(flag).lower().startswith(
        ('/std:', '-std=', '-fno-exceptions', '/eh', '/w'))]
if env.get('is_msvc', False):
    camera_env.Append(CXXFLAGS=['/std:c++20', '/EHsc', '/W4', '/utf-8', '/external:W1',
        '/external:I' + env.Dir('godot-cpp').abspath, '/external:I' + ffmpeg_path + '/include'])
else:
    camera_env.Append(CXXFLAGS=['-std=c++20', '-fexceptions', '-Wall', '-Wextra'])
    for folder in ['godot-cpp/include', 'godot-cpp/gen/include', 'godot-cpp/gdextension']:
        camera_env.Append(CXXFLAGS=['-isystem', env.Dir(folder).abspath])
sources.extend(camera_env.SharedObject(target='camera_player'+env['suffix']+env['SHOBJSUFFIX'],
    source={str(camera_dir / 'camera_player.cpp')!r}))
if env["platform"] == "macos":""", 1)
    script.write_text(text, encoding="utf-8")
    export(ROOT / "thirdparty/godot-cpp", PINNED_COMMIT, gd / "godot-cpp")
    profile = gd / "decoder.json"
    profile.write_text(json.dumps({"enabled_classes": [
        "RefCounted", "ResourceLoader", "VideoStream", "VideoStreamPlayback", "Texture2DRD",
        "RDShaderFile", "RDShaderSource", "RDShaderSPIRV", "RDTextureFormat", "RDTextureView",
        "RDPipelineSpecializationConstant", "RDUniform", "RenderingDevice", "RenderingServer",
        "OS", "Mutex", "Semaphore", "ResourceFormatLoader", "FileAccess", "ImageTexture",
        "WeakRef", "Thread", "Time", "ProjectSettings", "AudioStream",
        "AudioStreamPlayback", "AudioServer", "ShaderMaterial", "AudioStreamPlayer",
        "AudioStreamGenerator", "AudioStreamGeneratorPlayback",
    ]}))
    for mode in ("debug", "release"):
        args = ["scons", "platform=" + HOST, "arch=" + ARCH, "target=template_" + mode, "api_version=4.8",
                "build_profile=" + str(profile), "-j8"]
        if HOST == "windows":
            command = f'call "{find_vcvars()}" >nul && ' + subprocess.list2cmdline(args)
            subprocess.run(command, shell=True, cwd=gd, check=True)
        else:
            subprocess.run(args, cwd=gd, check=True)
    out = gd / "build/addons/ffmpeg" / TARGET
    if ARCH == "x86_64":
        camera = WORK / "camera"
        configure = ["cmake", "-S", str(ROOT / "src/camera"), "-B", str(camera), "-DFFMPEG_DIR=" + str(lib)]
        if HOST != "windows":
            configure.append("-DCMAKE_BUILD_TYPE=Release")
        subprocess.run(configure, check=True)
        subprocess.run(["cmake", "--build", str(camera), "--config", "Release"], check=True)
        binary = "camera_import.exe" if HOST == "windows" else "camera_import"
        built = camera / binary
        if not built.exists():
            built = camera / "Release" / binary
        shutil.copy2(built, out / binary)
    shutil.copy2(lib / "LICENSE.txt", out / "FFmpeg-LICENSE.txt")
    shutil.copy2(src / "LICENSE", out / "EIRTeam-LICENSE.txt")
    return out


def install(out: Path) -> None:
    manifest = ADDON / "ffmpeg.gdextension"
    if ADDON.exists():
        backup = Path(tempfile.mkdtemp(prefix="backup-", dir=WORK))
        shutil.copytree(ADDON, backup / "ffmpeg")
        print("Previous plugin saved in", backup)
    libraries = []
    deps = []
    destination = ADDON / TARGET
    destination.mkdir(parents=True, exist_ok=True)
    helper = "camera_import.exe" if HOST == "windows" else "camera_import"
    for file in sorted(out.iterdir()):
        if not (file.suffix == ".dll" or ".so" in file.name):
            continue
        path = f"res://addons/ffmpeg/{TARGET}/{file.name}"
        if "libgdffmpeg." in file.name:
            mode = "debug" if "template_debug" in file.name else "release"
            libraries.append(f'{HOST}.{mode}.{ARCH} = "{path}"')
        else:
            deps.append(path)
    if len(libraries) != 2 or len(deps) != 6:
        raise SystemExit("Incomplete plugin output")
    config = configparser.ConfigParser(interpolation=None)
    if manifest.exists():
        text = manifest.read_text(encoding="utf-8-sig")
        config.read_string(re.sub(r"=\s*({[^}]*})", lambda m: "= " + "".join(m[1].splitlines()), text))
    else:
        config.read_string('[configuration]\nentry_symbol = "ffmpeg_init"\ncompatibility_minimum = "4.8"\n[libraries]\n[dependencies]\n')
    for line in libraries:
        key, value = line.split(" = ")
        config["libraries"][key] = value
    config["configuration"]["compatibility_minimum"] = '"4.8"'
    gpl = WORK / "COPYING.GPLv3"
    if not gpl.exists():
        urllib.request.urlretrieve(GPL, gpl)
    if hashlib.sha256(gpl.read_bytes()).hexdigest() != "8ceb4b9ee5adedde47b31e975c1d90c73ad27b6b165a1dcd80c7c545eb65b903":
        raise SystemExit("Invalid GPL license digest")
    shutil.copy2(gpl, out / "FFmpeg-GPLv3.txt")
    shutil.copy2(ROOT / "THIRD_PARTY_LICENSES.md", out / "THIRD_PARTY_LICENSES.txt")
    extras = ["EIRTeam-LICENSE.txt", "FFmpeg-LICENSE.txt", "FFmpeg-GPLv3.txt", "THIRD_PARTY_LICENSES.txt"]
    if ARCH == "x86_64":
        extras.append(helper)
    for name in extras:
        shutil.copy2(out / name, destination)
        deps.append(f"res://addons/ffmpeg/{TARGET}/{name}")
    config["dependencies"][HOST + "." + ARCH] = json.dumps(dict.fromkeys(deps, ""))
    for file in out.iterdir():
        if file.suffix == ".dll" or ".so" in file.name:
            if not (destination / file.name).exists() or not filecmp.cmp(file, destination / file.name, shallow=False):
                shutil.copy2(file, destination)
    with manifest.open("w", encoding="utf-8") as fp:
        config.write(fp)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--install", action="store_true", help="Back up the existing plugin and install this host build")
    parser.add_argument("--arch", choices=["x86_64", "arm64"], default=ARCH)
    args = parser.parse_args()
    if sys.platform not in ("win32", "linux") or (args.arch == "arm64" and HOST != "linux"):
        parser.error("Requires Windows x86-64 or Linux")
    if ARCH != args.arch and (HOST != "linux" or not os.environ.get("CROSS_COMPILE")):
        parser.error("Set CROSS_COMPILE to the target toolchain prefix for cross builds")
    ARCH = args.arch
    if ARCH == "arm64":
        TARGET = "linuxarm64"
        WORK = WORK / ARCH
    WORK.mkdir(parents=True, exist_ok=True)
    (ROOT / "build/.gdignore").touch()
    (WORK / ".gdignore").touch()
    output = build(sdk())
    print("Built decoder in", output)
    if args.install:
        install(output)
