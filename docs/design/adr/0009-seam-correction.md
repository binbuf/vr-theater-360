# 0009 · Local seam color, MAX blend width and scene changes

Accepted and implemented for [native playback and MP4 export](0005-direct-camera-playback.md) and [browser cameras](0006-browser-camera-playback.md). Adapted from the [VLC plugin](https://github.com/binbuf/vlc-360-plugin/blob/fd44cb2/docs/design/adr/0005-seam-correction.md).

## Context

After geometric alignment and exposure correction, a tint difference can remain at the join. Occlusion can leave no good transition through the overlap. A wider blend everywhere would blur good matches. Temporal smoothing can also carry an old match into the next shot.

## Decision

Keep the matcher in shared C++ and attach its corrections to the decoded pair. Sample a 20 × 12 interior grid on each track. Discard history before matching when both tracks show a large histogram change and a large spatial change after removing the mean brightness. Preserve history across pause. Seeking resets all corrections.

Use the aligned cut and its two neighbours to estimate local U and V differences. Fade confidence as residual luma error rises from 8 to 24 code values. Clamp each difference to ±12 in 8-bit units. Smooth over seven rows within a MAX tile or around the closed lens ring, giving the new estimate 25% weight after the first frame. Apply opposite half corrections to the two views and taper them away from the join. Native playback and export use the original planes, including Osmo 10-bit samples. Web playback uses the sampled RGB textures and the same confidence rules.

On MAX, smooth residual luma error over five rows and across frames. Increase the 2.5-pixel half-width by up to 18 pixels as the error rises from 8 to 48. Limit it to 30.5 minus the absolute cut displacement and absolute alignment offset in tile pixels. This keeps both samples and their chroma filtering inside the duplicated strip. Beyond 128 pixels from the tile join, sample the appropriate copy directly. Keep the narrow dual-fisheye blend.

The shader takes one array of 768 four-component vectors. The first half carries radial shift, tangential shift, luma bias and cut position. The second half carries U, V, additional MAX half-width and a reserved zero. CPU export evaluates the same field in camera coordinates before range conversion.

## Consequences

The WebGL readback roughly doubles in size while retaining one synchronous read per displayed pair. Headset pacing still needs device testing. The detector can miss edits between similar scenes or reset during abrupt changes in both views. Nearby objects can still double or soften when the two lenses see different surfaces.
