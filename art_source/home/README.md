# Regenerating the home

The editable source is `build.py`. The living room and terrace share the same Blender scene. The theater uses a separate enclosed set. The builder scales layout coordinates by 0.8 metres per unit, then places the camera 1.26 m above the floor at the centre of the seat. The sofa cushions are about 0.44 m high. Keep `SCREENS` in `scenes/home.gd` synchronized with the widths, relative heights and distances in the builder.

Use Blender 5.2, Python 3 with requests and ImageMagick 7. Run these commands in this directory. The fetch step downloads the [CC0 source assets](../../THIRD_PARTY_LICENSES.md) to the ignored `cache/` directory. Cycles uses OptiX when available and falls back to CPU rendering.

```sh
python fetch.py
blender -b --factory-startup -P build.py -- theater 8192 48
blender -b --factory-startup -P build.py -- living 8192 40
blender -b --factory-startup -P build.py -- patio 8192 40
```

For a preview, use a width of 2560 and 8 samples. Append `save` after the sample count to write an editable Blender project into the cache. If moving that file, pack its external resources first.

For each room, copy the 8192 × 4096 render to the desktop directory, dropping the width suffix, and generate the smaller variant. For example, in PowerShell run

```powershell
foreach ($room in 'theater', 'living', 'patio') {
    blender -b --factory-startup -P build.py -- $room 1024 1 depth
    Copy-Item "cache/$room.png" "../../assets/home/depth/$room.png" -Force
    Copy-Item "cache/${room}8192.jpg" "../../assets/home/desktop/$room.jpg" -Force
    magick "cache/${room}8192.jpg" -resize 4096x -sampling-factor 4:4:4 -quality 95 "../../assets/home/mobile/$room.jpg"
}
```

Regenerate the depth PNG alongside each colour render. The material in `material/seat.gdshader` reads a lossless linear sample of `0.32 / distance_in_metres` from the 1024 × 512 Cycles depth pass. Use the same depth map for both tiers. Keep `assets/home/depth/*` in XR exports.

Run `godot --headless --path ../.. --import`. Inspect all three screens with a flat 16:9 image and look behind the seat to check the seam. Export all resources with `assets/home/desktop/*` excluded for Android and Web, or `assets/home/mobile/*` excluded for desktop. These paths are resolved dynamically. Keep the matching tier in each package.

## Standing browser rooms

For the browser, run the same builder with `standing` to set the camera at 1.65 m. Keep the physical screens in place and subtract the 0.39 m eye-height difference when computing their offsets. These files replace both seated tiers and their depth maps in the Web export.

```powershell
foreach ($room in 'theater', 'living', 'patio') {
    blender -b --factory-startup -P build.py -- $room 1024 1 standing depth
    blender -b --factory-startup -P build.py -- $room 4096 64 standing
    Copy-Item "cache/${room}-standing.png" "../../assets/home/standing/$room.png" -Force
    Copy-Item "cache/${room}-standing4096.jpg" "../../assets/home/standing/$room.jpg" -Force
}
```
