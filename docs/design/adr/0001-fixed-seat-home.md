# 0001 · Render the home from fixed seats

Accepted for the MVP. [ADR-0003](0003-seat-depth.md) supersedes the monoscopic XR rendering and screen distance. The fixed-seat constraint still applies.

The player needs three convincing 360° locations with matching flat screens, including on mobile GPUs and in the browser. The viewer can pivot freely but has no locomotion controls.

Render the furnished home offline with Blender Cycles. Use one monoscopic equirectangular panorama per seat as the Godot sky. Keep the movie surface separate so the existing image and video decoders, stereo modes and immersive projections still work. The flat surface uses the same viewing angles as the physical screen in the Blender model. Reorient the room with the screen when recentering.

This keeps lighting, reflections, vegetation and furniture out of the runtime geometry budget. Both eyes see the same room, reflections are static, and leaning does not reveal new geometry. Stereo media retains its own per-eye images. Positional exploration or stereoscopic room depth would require a different runtime representation.

The [authoring guide](../../../art_source/home/README.md) describes regeneration. See [support goals](../support-goals.md) for device targets and validation.
