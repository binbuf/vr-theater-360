"""Fetch the CC0 source materials used by build.py. Python 3 + requests."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import requests
from requests.adapters import HTTPAdapter

CACHE = Path(__file__).resolve().parent / "cache"
MODELS = ("modern_arm_chair_01", "mid_century_lounge_chair", "potted_plant_02",
          "potted_plant_04", "island_tree_01", "island_tree_02", "ceramic_vase_03")
TEXTURES = ("american_walnut_veneer", "rough_linen", "marble_01", "brown_leather")
SKY = "qwantani_dusk_2_puresky"


def download(asset):
    client = requests.Session()
    client.mount("https://", HTTPAdapter(max_retries=3))
    client.headers["User-Agent"] = "VR Theater environment builder"
    files = client.get("https://api.polyhaven.com/files/" + asset, timeout=30).json()
    if asset in MODELS:
        main = files["blend"]["1k"]["blend"]
        sources = {asset + ".blend": main, **main["include"]}
    elif asset == SKY:
        sources = {"sky.hdr": files["hdri"]["4k"]["hdr"]}
    else:
        sources = {asset + ".jpg": files["Diffuse"]["2k"]["jpg"]}
    for filename, src in sources.items():
        target = CACHE / filename
        if target.is_file() and target.stat().st_size == src["size"]:
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        data = client.get(src["url"], timeout=120)
        data.raise_for_status()
        if len(data.content) != src["size"]:
            raise ValueError(src["url"])
        target.write_bytes(data.content)
        print(filename, flush=True)


if __name__ == "__main__":
    with ThreadPoolExecutor(max_workers=5) as pool:
        list(pool.map(download, (*MODELS, *TEXTURES, SKY)))
