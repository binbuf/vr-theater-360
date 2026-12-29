# 0003 · Give fixed XR seats binocular depth

Accepted. Supersedes the XR backdrop and flat screen placement in [ADR-0001](0001-fixed-seat-home.md).

A sky puts nearby furniture at optical infinity. Matching it with a 750 m movie plane made the screen and the space around the viewer appear oversized. Keep the seated experience and offline lighting, with one colour panorama per location. Bake a small inverse-distance map from the same Blender camera for XR.

## Calibration

The native camera sits above the middle seat at 1.26 m from the floor. One Godot unit is one metre. These values are measured from the eye point to the screen centre in the [Blender set](../../../art_source/home/README.md).

| Seat | Screen width | Centre above eyes | Forward distance |
| --- | ---: | ---: | ---: |
| Theater | 3.92 m | 0.388 m | 4.16 m |
| Living room | 2.48 m | 0.244 m | 3.744 m |
| Pool patio | 5.68 m | 0.828 m | 7.848 m |

The browser uses a separate standing render and matching depth map at 1.65 m, an assumed eye height for a roughly 1.76 m adult man. Subtract 0.39 m from the centre heights in the table for these renders. Keep the room geometry, viewing distances and screen widths unchanged. WebXR can start after a room loads, so bind the depth mesh again on entry and hide it on exit.

Keep the flat movie quad at the measured distance for both desktop and XR. The shared core fits each eye's image inside the screen. Headset tracking supplies the user's actual head and controller poses. Both the screen and the room follow the head midpoint in translation and stay aligned to the recentered yaw.

## Rendering and limits

Desktop and flat mobile use the panorama sky. In XR, a Godot sphere mesh samples the 1024 × 512 depth map at its vertices. The shader projects the panorama for each eye using the runtime eye separation and the sampled inverse distance. It writes background depth so media, controllers and the world-locked menu remain in front. The backdrop follows the same fade as the sky and hides during immersive playback.

This gives binocular scale cues with one colour texture. Reflections remain fixed and edges can stretch where a nearby object hides part of the background. The map contains only surfaces visible from the seat. Leaning cannot reveal hidden geometry. Verify comfort, seams, alignment and frame times in a headset before release.
