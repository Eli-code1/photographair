# Rules for code that uses the shared AR session

Read this before writing anything that touches ARKit, RealityKit, or RoomPlan in this app
(annotation screen, automatic HVAC detection, photos with a camera pose).

## Why these rules exist

Every position the app stores must be in the coordinate frame of the room scan. Otherwise a
sampler or a vent ends up at the wrong place in the room model, and nobody notices.

Measured on an iPad Pro (11 inch, 2nd generation) with iPadOS 26.5:

- When the session that RoomPlan captured with is run again, the world origin does not stay where
  it was, even with no reset options. Tracking continues and anchors stay in their real place.
- When the session is run with a newly created `ARWorldTrackingConfiguration`, tracking starts
  again from nothing.
- RoomPlan sometimes reports a room that is turned about the vertical axis against the ARKit world
  frame (about 73 to 80 degrees, seen in short scans).

`ARSessionManager` deals with the first two (it keeps a marker anchor on the origin of the scan and
puts the origin back). The scan flow deals with the third (it checks raycast hits against the room
model after every scan and blocks placing when they do not agree).

## The rules

1. **One session.** Use `environment.arSessionManager.session`. Never create an `ARSession`.
2. **Never call `session.run(...)`, `session.pause()`, or `session.setWorldOrigin(...)`** on the
   shared session. Only `ARSessionManager` does that. To start or continue the annotation
   configuration call `arSessionManager.runAnnotationConfiguration()` and then
   `await arSessionManager.waitForWorldFrame()`.
   When a screen that used the camera is closed, call `arSessionManager.suspendForScreenClose()`.
   It does nothing while the session holds the frame of a room (see "How long the session of a
   room lives"). `arSessionManager.pause()` is the old name of the same function.
3. **`ARView`:** set `arView.automaticallyConfigureSession = false` BEFORE assigning
   `arView.session = environment.arSessionManager.session`. Otherwise RealityKit runs its own
   configuration and the frame of the scan is gone.
4. **Before storing any position**, check both, immediately before storing:
   - `arSessionManager.isPlacementAllowed`
   - `arSessionManager.activeRoomID == roomID` (the session holds the frame of THIS room)

   `RaycastService` already refuses to raycast while `isPlacementAllowed` is false. The room
   check is the caller's job. Placing is locked during a capture and until the scan has been
   checked.
5. **Before the user may place anything in a room**, after `waitForWorldFrame()` returned true,
   call `ScanAlignmentGate(store:sessionManager:sampler:).prepareForPlacement(projectID:roomID:)`.
   It reads `scan-alignment.json`, runs the alignment check if it could not run after the scan,
   and locks or unlocks placing. It returns the text to show when placing is locked. A room
   without `scan-alignment.json` never allows placing. When the session holds another room,
   the call changes nothing on the session.
6. **Record the tracking quality** at the moment of placement in the provenance of the annotation.
   `RaycastHit.trackingQuality` has it. Placing is allowed while tracking is `normal` and while it
   is limited for lack of visual features (recorded as `limited`). It is not allowed while
   tracking is initializing, relocalizing, limited by fast motion, or not available.
7. **The HVAC pipeline has its own entry point: `environment.candidateRaycaster`**
   (`CandidateRaycasting.candidateRaycast(normalizedImagePoint:)`). It needs a running session,
   a held frame, and usable tracking, but not the alignment check, so it works during a capture
   while placing is locked ("Placing opens when the scan is finished and checked."). The
   pipeline skips a frame when the call fails.
   **Nothing obtained through this entry point may be stored as the position of an annotation.**
   What it gathers are candidates only. They become annotations on the candidate review screen.
   Confirm on that screen is gated by the alignment document of the room only
   (`ScanAlignmentDocument.allowsPlacement`, read with `ScanAlignmentGate.storedDocument`), not
   by the live `isPlacementAllowed`: the positions of the candidates were measured in the frame
   of the scan during the scan, so what the session does at the time of the review does not
   matter for them. A room without the document, or with one that does not allow placing, must
   not get confirmed candidates. Positions that the user places by hand always come from
   `environment.raycaster`.
   The scan flow starts the pipeline only after the files of the previous scan were deleted,
   so `hvac-candidates.json` written during a capture belongs to that capture.
8. **Never rely on `ARSessionDelegate` callbacks.** RoomPlan may own the delegate during a scan.
   Read `session.currentFrame` on a timer, use the frame inside one function, and never keep an
   `ARFrame`.
9. **Do not add or remove the anchor named `IndoorAirMapper.scanFrameOrigin`.**
10. **A room is never scanned again in place once it has annotations.** `ScanFlowView` enforces
   this (`ScanRules.canRescanInPlace`). Do not work around it.

## How long the session of a room lives

Measured on the device: once the camera was switched off, ARKit did not find its place in the
room again (tracking stayed in "relocalizing" for 30 seconds in three attempts), and the
coordinate frame of the scan was lost. So the ordinary workflow must not depend on that. The
camera stays on for as long as the user stays in the room. The decisions are in
`SessionLifetimeRules` (package, tested), and `RoomSessionController` applies them.

| Event | What happens to the session of the room |
|---|---|
| "Done" on the scan completion screen | kept |
| The annotation screen is closed | kept |
| Another screen covers the room screen (Review in 3D, scan flow, annotation) | kept |
| The user leaves the room screen (navigation back) | ended |
| A scan of another room begins | ended |
| "End AR Session" on the room screen | ended |
| The app goes to the background or the screen locks | kept, the frame is verified again before anything can be placed. If that fails the state is `lost` and "Try Again" is offered |

What this means for a screen:

- Do not switch the camera off when your screen closes. Call `suspendForScreenClose()` and
  report the event: `RoomSessionController(environment:).handle(.annotationClosed, roomID:)`.
- Before your screen lets the user place anything, call
  `RoomSessionController(environment:).prepareForPlacing(projectID:roomID:)`. It returns the
  text to show when placing is not possible (session ended, frame lost, alignment lock), nil
  when it is. It never switches the camera on again for a room whose session has ended. The room
  screen calls it when "Annotate in AR" is tapped.
- "Try Again" is the same call.
- A session that has ended does not come back. The room screen then says: "AR placement was
  available right after the scan. You can still edit annotations and type positions in Review
  in 3D. To place in AR again, scan the room as a new room."

## Position accuracy

This is the text that `ScanAccuracyNotes.exportReadmeSection()` returns for the README of an
export. A package test compares the two, so change the constants, not this text.

```
Position accuracy

Positions of samplers, vents, measurements, and reference points were determined by LiDAR raycasts in the coordinate frame of the room scan. They are estimates, not survey measurements.

While annotations are placed, the app keeps the coordinate frame on the frame of the scan. After the scan, and whenever the app comes back to the foreground, it puts the frame back to within 4 mm and 0.15 degrees about the vertical axis before anything can be placed. Afterwards it corrects the frame again when it is off by more than 3 cm or 0.5 degrees. Smaller differences are not corrected. So a position can be off by up to 3 cm plus the distance from the origin of the scan times the tangent of 0.5 degrees: 6 cm at 4 m, 10 cm at 8 m from the origin. The origin of the scan is where the iPad was when the scan started. The error of the LiDAR raycast itself, usually a few centimeters, comes on top.

After every scan the app checks whether the room model lines up with positions from the camera. Raycast samples on walls must lie within 10 cm of a wall, door, window, or opening of the room model: at least 10 percent of them and at least 5 of them, and the same share of the samples on the walls of every direction, with walls of at least 2 directions. The floor that the camera finds must be within 5 cm of the height of the floor of the room model. The same check is repeated with the saved room model whenever the app was interrupted or tracking was lost, before anything can be placed again. The result of the check after the scan is in scan-alignment.json of each room. Read it before trusting positions relative to the room model:

verdict "aligned": the room model and the positions line up.
verdict "suspect" with userOverride true: the check failed and the user continued anyway. Positions may not line up with the room model.
verdict "insufficientData" with acknowledgedUnchecked true: the check could not be made and the user continued. Whether positions line up with the room model is not known.
```

The limits are in `WorldFrameConstants` (frame monitor) and `ScanAlignmentConstants` (alignment
check):

- Right after the configuration was changed, the first reading of the marker is always corrected
  in full, whatever its size. That move of the origin is systematic.
- After that, and after the app came back to the foreground, a reading counts as stable within
  4 mm and 0.15 degrees. A reading outside is corrected and the count starts again. 15 stable
  readings in a row give `held`. (Measured jitter of the marker on a still iPad: 0.3 to 3.6 mm.)
- While the frame is held, only an offset above the trigger (3 cm or 0.5 degrees) starts a
  correction, so ordinary refinement of anchors by ARKit does not make positions jitter.
- More than 5 corrections within 10 seconds count as a lost frame. The first correction after a
  configuration change is not counted, and running the configuration again starts a new count.

## What to show the user

| State | Meaning | What the screen should do |
|---|---|---|
| `worldFrameState == .held` and `isPlacementAllowed` | Positions are in the frame of the scan | Allow placing |
| `worldFrameState == .restoring` | The frame is being verified (after a configuration change or after the app came back to the foreground). Usually under one second | Disable placing, no message needed |
| `worldFrameState == .lost` | The frame could not be verified | Show `ARSessionManager.worldFrameLostMessage` with a "Try Again" button that calls `RoomSessionController.prepareForPlacing` |
| `worldFrameState == .notEstablished` or `activeRoomID != roomID` | This session has no scan of this room (for example after the app was restarted) | Placing in AR is not possible. Editing typed positions in the review screen still is |
| `placementBlockMessage != nil` | The room model may not line up with the camera view, or could not be checked, and the user has not chosen to continue. Or the room has no `scan-alignment.json` | Show the message. Offer what the scan completion screen offers: scan again, or continue (`ScanAlignmentGate.recordChoice`, which writes the choice into the file first) |
| `trackingMessage` is the "limited quality" text | Tracking is limited for lack of visual features. Placing is allowed | Show the message, allow placing, record the quality as `limited` |
| `trackingMessage != nil` | Tracking is reduced | Show the message (spec section 137) |

## Files

- `IndoorAirMapper/AR/ARSessionManager.swift`: the session, the marker, the monitor.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/WorldFrameMonitor.swift`:
  the decisions (state machine, tolerances, placement policy), unit tested.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/ScanAlignmentCheck.swift`:
  the check of the room model against raycast hits.
- `IndoorAirMapper/App/DeviceSelfTest.swift`: how to run the checks on a real iPad from the Mac.
