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
3. **`ARView`:** set `arView.automaticallyConfigureSession = false` BEFORE assigning
   `arView.session = environment.arSessionManager.session`. Otherwise RealityKit runs its own
   configuration and the frame of the scan is gone.
4. **Before storing any position**, check both, immediately before storing:
   - `arSessionManager.isPlacementAllowed`
   - `arSessionManager.activeRoomID == roomID` (the session holds the frame of THIS room)

   `RaycastService` already refuses to raycast while `isPlacementAllowed` is false. The room
   check is the caller's job.
5. **Record the tracking quality** at the moment of placement in the provenance of the annotation.
   `RaycastHit.trackingQuality` has it. Placing is allowed while tracking is `normal` and while it
   is limited for lack of visual features (recorded as `limited`). It is not allowed while
   tracking is initializing, relocalizing, limited by fast motion, or not available.
6. **The HVAC pipeline skips frames** while `isPlacementAllowed` is false. Observations from such
   frames would be in an unknown frame.
7. **Never rely on `ARSessionDelegate` callbacks.** RoomPlan may own the delegate during a scan.
   Read `session.currentFrame` on a timer, use the frame inside one function, and never keep an
   `ARFrame`.
8. **Do not add or remove the anchor named `IndoorAirMapper.scanFrameOrigin`.**
9. **A room is never scanned again in place once it has annotations.** `ScanFlowView` enforces
   this (`ScanRules.canRescanInPlace`). Do not work around it.

## What to show the user

| State | Meaning | What the screen should do |
|---|---|---|
| `worldFrameState == .held` and `isPlacementAllowed` | Positions are in the frame of the scan | Allow placing |
| `worldFrameState == .restoring` | The frame is being verified (after a configuration change or after the app came back to the foreground). Usually under one second | Disable placing, no message needed |
| `worldFrameState == .lost` | The frame could not be verified | Show `ARSessionManager.worldFrameLostMessage`. Calling `runAnnotationConfiguration()` again starts a new attempt |
| `worldFrameState == .notEstablished` or `activeRoomID != roomID` | This session has no scan of this room (for example after the app was restarted) | Placing in AR is not possible. Editing typed positions in the review screen still is |
| `placementBlockMessage != nil` | The room model may not line up with the camera view and the user has not chosen "Continue Anyway" | Show the message. Read `scan-alignment.json` (`ScanAlignmentDocument.blocksPlacement`) when the room is opened later |
| `trackingMessage != nil` | Tracking is reduced | Show the message (spec section 137) |

## Files

- `IndoorAirMapper/AR/ARSessionManager.swift`: the session, the marker, the monitor.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/WorldFrameMonitor.swift`:
  the decisions (state machine, tolerances, placement policy), unit tested.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/ScanAlignmentCheck.swift`:
  the check of the room model against raycast hits.
- `IndoorAirMapper/App/DeviceSelfTest.swift`: how to run the checks on a real iPad from the Mac.
