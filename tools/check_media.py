"""Create deterministic projection and codec test signals. Run via verify.py --compatibility."""
from pathlib import Path
import os
import subprocess
import sys
import struct

from verify import GODOT_ERROR_PATTERNS, ROOT

FOLDER = ROOT / "build" / "media-check"
PROJECTIONS = {
    "flat": "", "VR180": "", "360": "",
    "EAC": "eac:w=1080:h=720",
    "rotated_EAC": "eac:w=1080:h=720,transpose=cclock",
    "fisheye": "fisheye:w=720:h=720:h_fov=180:v_fov=180",
    "dfisheye": "dfisheye:w=1440:h=720",
    "c3x2": "c3x2:w=1080:h=720",
    "c6x1": "c6x1:w=2160:h=360",
    "c1x6": "c1x6:w=360:h=2160",
}
for angle in [190, 200, 210, 220]:
    PROJECTIONS[f"VR{angle}"] = f"e:w={angle * 4}:h=720:h_fov={angle}:v_fov=180"
    PROJECTIONS[f"fisheye{angle}"] = f"fisheye:w=720:h=720:h_fov={angle}:v_fov={angle}"


def ffmpeg(*args: str) -> None:
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", *args], cwd=FOLDER,
                   check=True, timeout=45)


def signals() -> None:
    for label, projection in PROJECTIONS.items():
        size = "720x720" if label == "VR180" else "1440x720"
        # R and G encode longitude and latitude. B distinguishes the two eyes.
        source = f"nullsrc=s={size},format=gbrp,geq=r=25+205*X/W:g=25+205*Y/H:b=25"
        if projection:
            source += ",v360=input=e:output=" + projection
        for layout, stack in [("mono", ""), ("SBS", "hstack"), ("TB", "vstack")]:
            if label == "rotated_EAC" and layout != "SBS":
                continue
            pack = f",split[l][r];[r]lutrgb=b=230[blue];[l][blue]{stack}" if stack else ""
            ffmpeg("-f", "lavfi", "-i", source + pack, "-frames:v", "1", f"probe_{label}_{layout}.png")


    # Rear tile is rotated 180° on the vertical cross.
    for cross, back_position in [("cross4x3", "1080_360"), ("cross3x4", "360_1080")]:
        split = "split=6[r][l][u][d][f][b];"
        for i, face in enumerate("rludfb"):
            fold = ",hflip,vflip" if face == "b" and cross == "cross3x4" else ""
            split += f"[{face}]crop=360:360:{360*i}:0{fold}[{face}1];"
        split += f"[r1][l1][u1][d1][f1][b1]xstack=inputs=6:layout=720_360|0_360|360_0|360_720|360_360|{back_position}:fill=black"
        for layout, stack in [("mono", ""), ("SBS", "hstack"), ("TB", "vstack")]:
            pack = f",split[left][right];[right]lutrgb=b=230[blue];[left][blue]{stack}" if stack else ""
            ffmpeg("-i", "probe_c6x1_mono.png", "-filter_complex", split + pack,
                   "-frames:v", "1", f"probe_{cross}_{layout}.png")


def inject_metadata() -> None:
    # Append Google spherical video v2 boxes to the AVC sample entry. moov is
    # after mdat in this fixture, so media offsets are unaffected.
    def box(name: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data) + 8) + name + data

    data = bytearray((FOLDER / "h264_360_SBS.mp4").read_bytes())
    cursor = data.index(b"moov", data.index(b"mdat") + 4)
    parents = [cursor]
    for name in (b"trak", b"mdia", b"minf", b"stbl", b"stsd", b"avc1"):
        cursor = data.index(name, cursor + 4)
        parents.append(cursor)
    end = cursor - 4 + struct.unpack_from(">I", data, cursor - 4)[0]
    svhd = box(b"svhd", bytes(4) + b"vrplayer-test\0")
    proj = box(b"proj", box(b"prhd", bytes(16)) + box(b"equi", bytes(20)))
    tags = box(b"st3d", bytes(4) + b"\x02") + box(b"sv3d", svhd + proj)
    for parent in parents:
        start = parent - 4
        struct.pack_into(">I", data, start, struct.unpack_from(">I", data, start)[0] + len(tags))
    data[end:end] = tags
    (FOLDER / "embedded.mp4").write_bytes(data)


def clips() -> None:
    for name, codec, options in [
        ("h264_360_SBS.mp4", "libx264", []),
        ("hevc_360_SBS.mp4", "libx265", ["-x265-params", "log-level=error"]),
        ("av1_360_SBS.mp4", "libsvtav1", ["-preset", "10"]),
        ("vp9_360_SBS.webm", "libvpx-vp9", ["-speed", "5"]),
    ]:
        audio = "libopus" if name.endswith("webm") else "aac"
        ffmpeg("-loop", "1", "-framerate", "12", "-i", "probe_360_SBS.png",
               "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", "3", "-vf", "scale=768:192",
               "-pix_fmt", "yuv420p", "-c:v", codec, *options, "-c:a", audio, name)
    inject_metadata()


def check(renderer: str, software: bool) -> None:
    env = os.environ.copy()
    if software:
        env["VRPLAYER_SOFTWARE_DECODE"] = "1"
    cmd = [sys.argv[1], "--xr-mode", "off", "--path", str(ROOT), "--resolution", "960x540",
           "--rendering-method", renderer, "--script", "tests/media_render.gd"]
    result = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, errors="replace", timeout=140, env=env)
    output = result.stdout + result.stderr
    (FOLDER / (renderer + ".log")).write_text(output, encoding="utf-8")
    if result.returncode or GODOT_ERROR_PATTERNS.search(output) or ", 0 mismatches" not in output:
        raise SystemExit(output[-1400:])
    print(renderer, "software" if software else "default",
          *[line for line in output.splitlines() if "mismatches" in line or "hardware frame" in line])


if __name__ == "__main__":
    FOLDER.mkdir(parents=True, exist_ok=True)
    signals()
    clips()
    check("forward_plus", False)
    check("gl_compatibility", True)
    print("Media checks complete")
