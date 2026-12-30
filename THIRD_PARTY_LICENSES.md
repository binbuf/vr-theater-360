# Third-party licenses

## Home panoramas

The following [Poly Haven assets](https://polyhaven.com/license) are released under [CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/). They are used in the Blender renders. The source files are downloaded on demand for authoring.

| Artist | Assets |
| --- | --- |
| Vibrant Nordic | [Modern Arm Chair 01](https://polyhaven.com/a/modern_arm_chair_01) |
| Kuutti Siitonen | [Mid Century Lounge Chair](https://polyhaven.com/a/mid_century_lounge_chair) |
| Rico Cilliers | [Potted Plant 02](https://polyhaven.com/a/potted_plant_02) |
| James Ray Cock | [Potted Plant 04](https://polyhaven.com/a/potted_plant_04), [Ceramic Vase 03](https://polyhaven.com/a/ceramic_vase_03) |
| Rob Tuytel and Rico Cilliers | [Island Tree 01](https://polyhaven.com/a/island_tree_01), [Island Tree 02](https://polyhaven.com/a/island_tree_02) |
| Jenelle van Heerden | [American Walnut Veneer](https://polyhaven.com/a/american_walnut_veneer) |
| colormass and Rico Cilliers | [Rough Linen](https://polyhaven.com/a/rough_linen) |
| Rob Tuytel | [Marble 01](https://polyhaven.com/a/marble_01), [Brown Leather](https://polyhaven.com/a/brown_leather) |
| Greg Zaal and Jarod Guest | [Qwantani Dusk 2 Pure Sky](https://polyhaven.com/a/qwantani_dusk_2_puresky) |

## Noto Sans Medium

[Google Noto Fonts](https://github.com/notofonts/latin-greek-cyrillic), copyright 2015-2021 Google LLC.
Distributed under the [SIL Open Font License 1.1](thirdparty/Noto_Sans2/OFL.txt).

## Optional video decoder and import tools

The desktop decoder uses the [EIRTeam.FFmpeg](https://github.com/EIRTeam/EIRTeam.FFmpeg/tree/c13d11dbd3a09ec4ed533b745aa2e1f043f33abe) binding with local changes in `tools/ffmpeg-8.patch`. The binding, calibration references and fitted lens data listed below use the MIT permission and warranty notice printed under Godot C++ bindings.

- EIRTeam.FFmpeg, copyright (c) 2018 Álex Román (EIRTeam).
- [GyroView](https://github.com/bubo-squared/GyroView), copyright (c) 2026 Bubo². Reference for the Insta360 trailer, lens model and motion records.
- [OSVplat](https://github.com/pgodlews/OSVplat), copyright (c) 2026 Piotr Godlewski. Reference for the DJI metadata fields.
- [osv2pano](https://github.com/ObaShion/osv2pano), copyright (c) 2026 osv2pano contributors. The Osmo rim approximation is a polynomial fit to the measured lens profile in `src/core/lens_profile.hpp`.

[Trek View max2sphere](https://github.com/trek-view/max2sphere) documents GoPro MAX geometry under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). The player implements its own coordinate mapping.

The optional native packages dynamically link unmodified shared [FFmpeg 8.1 libraries](https://github.com/FFmpeg/FFmpeg/tree/c9f829d653), copyright the FFmpeg developers, under the [GNU Lesser General Public License v3](https://www.gnu.org/licenses/lgpl-3.0.html). The pinned [LGPL shared builds and build scripts](https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/tag/autobuild-2026-12-28-13-27) are identified by archive and checksum in `tools/build_video_decoder.py`. The release includes the FFmpeg source archive and build scripts alongside the desktop packages. The libraries can be replaced with ABI-compatible builds. Modification and reverse engineering for debugging such changes are permitted. Packages include FFmpeg-LICENSE.txt, FFmpeg-GPLv3.txt and EIRTeam-LICENSE.txt. Distributors must make corresponding source and build information available with the binaries, preserve dependency notices and review applicable codec licenses. No vendor camera SDKs or sample recordings are distributed.

## Godot C++ bindings

[godot-cpp](https://github.com/godotengine/godot-cpp) is linked into the native player extension.

### MIT License

Copyright (c) 2017-present Godot Engine contributors.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## VLC 360 plugin

The seam matcher, projection corrections and regression tests adapt work from
[binbuf/vlc-360-plugin](https://github.com/binbuf/vlc-360-plugin/tree/fd44cb2),
copyright (c) 2027 binbuf, under the [MIT license](LICENSE).
