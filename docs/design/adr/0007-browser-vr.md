# 0007 · Browser VR sessions and monitor controls

Accepted. Extends [browser playback](0006-browser-camera-playback.md).

## Decision

Use Godot 4.8's WebXR interface for immersive presentation. Keep the flat camera available throughout the session. Both views share the same media, player core, 3D menu and VR controllers. The monitor shows the session state and an exit control while the headset owns the rendered view. A separate spectator video would require another render path and is outside this decision.

The browser panel checks secure context and immersive VR availability on launch, focus, device changes and manual retry. An available session indicates runtime support only. The web platform provides no general wear sensor or permission to start immersive VR automatically. Call Godot initialization synchronously from **Enter VR** so the browser can ask for access. Request local tracking with optional floor tracking. Use local-floor when granted and local otherwise. Leave the flat scene intact on rejection. No camera, microphone or passthrough permissions are needed.

Read session visibility on entry and changes. Pass hidden state to the existing presence command, keep playback eligible during visible-blurred overlays and use page visibility only when session visibility is missing. The core retains manual pause and auto-pause preferences. Wear detection depends on the runtime sending visibility events. Session exit restores flat presence, camera, menu routing and a single-view framebuffer. Godot 4.8 can retain a stereo attachment if XR is disabled before resizing to one view.

The monitor provides help for unavailable VR and camera playback. On HEVC rejection show the coded size and graphics setup instructions. A site cannot change driver or browser flags. Defer camera troubleshooting on the monitor until an active session ends.

## Verification boundary

The exported player test simulates a browser XR runtime in Chrome. It checks an already available runtime, device changes, permission rejection, red and blue VR180 eye pixels through the WebGL layer, initial and changing visibility, both exit paths and flat rendering after exit. Separate tests run ordinary browser playback and local camera fixtures. No real device access or system permission prompt is simulated by the application itself.

Physical headset fit, controller mapping, actual wear events, performance, browser-specific layer support and simultaneous high-resolution HEVC decode in VR require hardware validation. Load files before entering VR because a browser file chooser can interrupt immersive presentation.
