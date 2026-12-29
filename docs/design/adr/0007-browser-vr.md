# 0007 · Browser VR sessions and monitor controls

Accepted. Extends [browser playback](0006-browser-camera-playback.md).

## Decision

Use Godot 4.8's WebXR interface for immersive presentation. Keep the flat camera available throughout the session. Both views share the same media, player core, 3D menu and VR controllers. The monitor shows the session state and an exit control while the headset owns the rendered view. A separate spectator video would require another render path and is outside this decision.

The browser panel checks secure context and immersive VR availability on launch, focus, device changes and manual retry. An available session indicates runtime support only. The web platform provides no general wear sensor or permission to start immersive VR automatically. Offer **Start in VR?** once at startup when supported. Let the user stay on screen to open a file first. Recheck support on every **Enter VR** and initialize Godot while the click still carries transient user activation. If activation expires, ask for another click. Request local tracking with optional floor tracking. Use local-floor when granted and local otherwise. Leave the flat scene intact on rejection. No camera, microphone or passthrough permissions are needed.

The pinned Godot WebXR backend listens for input source changes without enumerating existing sources. A single event replacing a controller can clear its newly assigned slot. Load the panel in engine scope to reconcile GodotWebXR input slots against the current session at entry, on source changes and when visibility returns. This is a Godot 4.8 implementation dependency. Recheck it against the exported browser test on engine upgrades. Keep pose sampling and rendering in Godot. Bind a tracked pointer without handedness to a spare hand. Show tracking on the monitor and transfer the pointer when its hand is lost. Merge select and squeeze events with pressure readings so a standard trigger still clicks once. Suspend input under system overlays.

Use the [standing room calibration](0003-seat-depth.md) and enable the depth mesh even when the sky loaded before VR entry. The flat browser camera uses a 60° vertical field of view. The runtime supplies headset projections. Keep floor-relative tracking unchanged and raise only a local reference origin by 1.65 m. A recorded panorama retains its original viewpoint and defaults to 1× zoom.

Read session visibility on entry and changes. Pass hidden state to the existing presence command, keep playback eligible during visible-blurred overlays and use page visibility only when session visibility is missing. The core retains manual pause and auto-pause preferences. Wear detection depends on the runtime sending visibility events. Session exit restores flat presence, camera, menu routing and a single-view framebuffer. Godot 4.8 can retain a stereo attachment if XR is disabled before resizing to one view.

The monitor provides help for unavailable VR and camera playback. On HEVC rejection show the coded size and graphics setup instructions. A site cannot change driver or browser flags. Defer camera troubleshooting on the monitor until an active session ends.

**Files → Add file** submits a notice to both eyes before requesting the OS file chooser, which can suspend XR rendering. The chooser itself belongs to the desktop. Keep the notice visible until selection, cancellation, failure or session exit. If the browser requires a new user activation, show **Choose file** and **Cancel** on the monitor and reuse the pending selection request.

## Verification boundary

The exported player test simulates a browser XR runtime in Chrome. It checks an already available runtime, device changes, permission rejection, red and blue VR180 eye pixels through the WebGL layer, initial and changing visibility, preconnected and replaced controllers, pose loss, rendered remote pixels, event-only selection, left-only analog input, local reference space fallback, all exit paths and flat rendering after exit. Separate tests run ordinary browser playback and local camera fixtures. No real device access or system permission prompt is simulated by the application itself.

The browser test also checks the desktop click fallback and samples both eyes while the chooser is pending and after cancellation. Physical headset fit, controller mapping, actual wear events, performance, browser-specific layer support and simultaneous high-resolution HEVC decode in VR require hardware validation.
