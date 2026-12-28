# Player controls and playback

Accepted design, pending implementation. The current player already has fixed seats, a landing bar, projection controls and accelerated keyboard and controller scrubbing. Its menu samples the controller pose on open and stays in place. The existing on-screen skip buttons jump ten seconds, and paused seeking temporarily unpauses the player. The behavior below is the target for the replacement.

The [shared player core](adr/0002-shared-player-core.md) owns state and rules. Godot controls display snapshots and submit commands. The same commands serve desktop, phone and headset input.

## Home and display

Preserve [the fixed seats](adr/0001-fixed-seat-home.md) and the [screen and asset requirements](support-goals.md). Start facing the theater screen. Keep the flat landing bar with Theater, Living room, Pool patio, Open media and Controls. Hide it in VR, while the menu is open and during playback. Open media goes directly to Files. Keys 1–3 select seats when a menu or dialog has no input capture.

The Home tab and landing bar share a seat command. Show the active and pending seat. Load one panorama at a time and apply only the latest requested room. Keep the current room if loading fails. Switching seats preserves the media, position, playback intent, pause reasons, loop, projection, stereo and detection mode. It must never move an open panel or interrupt an immersive projection.

Use the existing screen width, height above the viewer and viewing distance for each room. Reset flat zoom to the calibrated fit on a room change. Fit the per-eye aspect ratio inside the room's screen. Returning from immersive playback restores the selected room.

| Action | Effect |
| --- | --- |
| Recenter Home | In Flat, rotate the panorama and calibrated screen together to the viewer's yaw. |
| Recenter View | In 180°, 360° or 360° EAC, orient the immersive surface to the viewer without changing rooms. |
| Recenter Menu | Bring the panel back in front of the viewer independently of the room and media. |

Offer Flat, 180°, 360° and 360° EAC projection with Mono, SBS or TB layout. Allow eye swap only for stereo. Preserve the separate two-image MPO material. Show zoom and reset only in Flat. A manual selection stops detection for that item. Auto reruns detection without reloading it. Retain manual settings and explain low confidence when detection fails. Show one actual layout in the header, such as **Auto · 360° · SBS**.

## Menu and input

Open the panel facing the viewer about 1.8 m away and 5° below eye level. Keep it fixed in the world until recentered or reopened. Use a 1280 × 800 viewport on a 1.6 × 1.0 m quad. Start with 28–36 px body text, 40–48 px headings, 72 × 72 px minimum targets, 16–24 px spacing and 4.5:1 text contrast. Use an opaque dark background and a short 120–180 ms fade. Test legibility and reach in a headset.

The header shows the filename, mode, status and Close. Use **Playback**, **Home**, **Display**, **Audio** and **Files** tabs. Keep previous, ±30 s, play/pause, next, elapsed time, scrub bar, duration and input hints in the footer. Adapt controls to media and backend capabilities. Label actions, distinguish focus, press and selection without relying on color, explain disabled controls and show loading and recoverable errors in context. Keep Exit separate and confirm it.

Route shortcuts through semantic InputMap actions. Use Godot Control events for pointer capture, focus, scrolling and dragging. Reevaluate input capabilities on connection, loss and recovery. Prefer usable tracked controllers, then tracked hands, keyboard, mouse or gamepad, with touch in flat mode and gaze when no usable VR input remains.

- Stop the active ray and cursor at the hit point. Trigger press highlights a control. Release over the same control activates it. Moving off cancels. A completed hold consumes the release to avoid a duplicate tap.
- Grip on the other controller switches hands without moving the menu. Use haptics for selection, steps and limits where supported. Scroll only over a scrollable region.
- B/Y or Back cancels a dialog, backs out of a file or import flow, leaves Files, then closes the menu one level at a time. Modals trap focus. A/X toggles playback only with the menu closed. Keep desktop, touch and runtime menu shortcuts available.
- In gaze mode, keep a world-space **Controls** target near the lower edge of the home screen. It must remain visible and usable over immersive media even when the room is hidden. Dwelling opens or recovers the panel. Support a viewer button when available. Provide Close, Back, Recenter Menu, explicit Confirm and Cancel, and step buttons for volume and seeking.
- Fill a visible dwell ring over about 1.2 s. Looking away or losing tracking cancels. Fire once, wait for gaze to leave, then allow about 600 ms before rearming. Require fresh acquisition after navigation, recentering or dialog changes. Never repeat on sustained gaze or confirm destructive actions through default focus.

## Playback state and acceptance cases

Track user intent separately from the observed transport. Request playback only when the user wants it and no blocking reason remains. The menu never pauses playback. Test the following transitions in the core and at the backend boundary.

| Event | Expected result |
| --- | --- |
| Open a video, including after a pause or error | Clear old item reasons, retain current presence, set play intent and enter `LOADING`. Request play when ready and present. Ignore stale completions. |
| Pause or Play | Pause clears play intent and sets `USER`. Play restores intent and removes `USER`. Neither overrides absence. |
| Headset removed during play, manual pause or loading | Set `PRESENCE` even when already paused. Stop transport and abort frame refresh. Loading may complete while absent. |
| Headset worn again | Remove only `PRESENCE`. Resume only with play intent and no other blocker. A manual pause survives unless the user explicitly requested Play. |
| Browser denies playback | Stay stopped and prompt for a user gesture. Retry only on activation while otherwise eligible. Report playing only after backend confirmation. |
| Seek during playback | Preview the target immediately. Continue playback as the decoder catches up. |
| Seek while manually paused | Refresh silently at the latest target and stay paused. If absent, defer refresh until present. Cancel an in-flight refresh on presence loss. |
| End with loop off | Set `ENDED` and clear play intent. Presence changes cannot restart it. Explicit Play restarts at the beginning. |
| End with loop on | Restart only when eligible. Absence near completion delays the restart until return. |
| Load or decode failure | Set `ERROR`, stop transport and offer retry or another item. |
| Open an image or MPO | Stop video transport. Hide or disable audio, play, loop and seek. Keep display controls and previous/next, stepping once per directional press. |

Default **Pause when headset removed** to on and persist the preference. Query initial OpenXR presence and listen for changes where supported. Otherwise use session visibility or focus as a proxy that may also react to overlays. In WebXR pause for `hidden`, allow `visible-blurred` and use page visibility only as an in-session fallback. Phone viewers use app focus loss or screen-off as a proxy. Flat mode has no headset pause.

### Seeking and silent refresh

Accumulate taps against the pending target until the decoder catches up. Clamp to known bounds. Reset on a new item or when playback has advanced beyond the completed interaction. Keyboard arrows and horizontal stick or D-pad taps use the same 30-second jump as the buttons. Retain accelerated continuous keyboard and controller holds.

On-screen holds start repeating after about 400 ms, then every 500 ms. Step by 30, 60, 120 and 300 seconds at elapsed hold times of 0, 1, 2 and 4 seconds respectively. Show direction, target and boundaries. While dragging the scrub bar, preview the target and protect the thumb and time from periodic updates. Coalesce decoder requests at roughly 100–150 ms intervals and commit the final target on release. Allow subsecond adjustments. Disable the scrub bar for unknown durations.

A paused refresh changes neither intent nor pause reasons. It must produce no audible output, playing transition or logical progress past the target. Supersede older seeks. In the browser, seek the paused element and await the new frame without calling play. Prefer native single-frame decode. A guarded native decoder step is acceptable only if muted before starting, stopped on the first target frame, cancellable on absence and able to preserve these guarantees. Otherwise retain the last frame and indicate that the preview is pending.

### Audio

Use one bounded 0–100% level in 5% steps for the slider, keyboard, wheel and joystick. For positive levels use `40 × log10(percent / 100)` dB, capped at 0 dB. Zero is silence. At 50% the gain is approximately −12 dB. Keep mute separate and remember the last nonzero level for unmute. Persist volume, mute and loop. Show a level bar, percentage and mute status for roughly 1.2 s after a change. Provide tactile feedback at quarter intervals where supported.

See [media access and platform validation](media-access.md) for Files, browser permissions, supported formats and device tests.
