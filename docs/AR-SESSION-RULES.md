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

Found in the field on an iPad Pro (11 inch, M4) with iPadOS 26.5:

- After the session was paused and run again while the user had moved, ARKit went on with
  tracking "normal" in a frame that was 0.46 m lower and 1.16 m to the side. The anchors kept
  their numbers in the new frame, so the marker read "on the origin". A sampler was stored
  1.247 m from where it really was, and nothing in the app noticed.

- When the view that RoomPlan captured with was released, the session stopped delivering frames
  within a second. No callback reported it. The last frame stayed readable and said tracking
  "normal", and a camera view opened afterwards was black. `ARSessionManager.holdCapture` now
  keeps the capture alive as long as the session of its room.
- Since the capture view is let go before annotation (so that the camera view shows a picture),
  the camera view of the annotation screen was the only RealityKit view on the session. When
  the annotation screen was closed, the session stopped delivering frames about one second
  later, in two rooms on the owner's iPad. The camera view now belongs to the room
  (rule 3a).
- While the owner simply walked, the frame went from held to lost twice in one minute. The
  check for a jump of the camera compared poses half a second apart.
- With a carried iPad, running a configuration moved the world origin by the distance of the
  camera from the origin (0.29 to 2.30 m). The marker put it back within half a second each time.

So the marker is not enough. It can show that the origin moved inside ARKit's map. It cannot
show that the map moved against the real room, because the marker moves with the map. After
anything that can move the map, the frame is `unverified` until live samples of the real walls
and the real floor agree with the saved room model (rule 11).

## The rules

1. **One session.** Use `environment.arSessionManager.session`. Never create an `ARSession`.
2. **Never call `session.run(...)`, `session.pause()`, or `session.setWorldOrigin(...)`** on the
   shared session. Only `ARSessionManager` does that. To start or continue the annotation
   configuration call `arSessionManager.runAnnotationConfiguration()` and then
   `await arSessionManager.waitForWorldFrame()`.
   `runAnnotationConfiguration()` does nothing when the session already runs the annotation
   configuration, because every run moves the world origin.
   When a screen that used the camera is closed, report it:
   `RoomSessionController(environment:).handle(.annotationClosed, roomID:)` (the scan flow
   reports `.scanCompletionClosed`). The rules end the session of the room and the camera stops
   with the screen (see "How long the session of a room lives"). `suspendForScreenClose()` and
   its old name `pause()` switch the camera off only when no room holds the session; while a
   room holds it they do nothing, so that the frame is never half gone.
3. **`ARView`:** set `arView.automaticallyConfigureSession = false` BEFORE assigning
   `arView.session = environment.arSessionManager.session`. Otherwise RealityKit runs its own
   configuration and the frame of the scan is gone.
3a. **The camera view of the annotation screen belongs to the room, not to the screen.** Get it
   with `arSessionManager.cameraViewForAnnotation()` in `makeUIView` and give it back with
   `cameraViewWasClosed(_:)` in `dismantleUIView`. Never make an `ARView` of your own for a
   screen of the app. The session manager makes one view per scan of a room, after the capture
   view was let go, and keeps it until `endRoom()` or until the next scan begins
   (`RoomCameraView` in the package says when). A second opening of the annotation screen
   shows the same view. The view that you get is empty. What you add to it (anchors, entities,
   gesture recognizers, subscriptions to its scene) you remove when your screen closes: the
   view lives on, and what stays on it shows up on the next screen and keeps your objects
   alive. The session manager removes anchors and gesture recognizers that were left behind,
   but it cannot cancel your subscriptions.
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
   These are words for code and data. None of them is shown to the user (see "Words that
   never appear on screen").
7. **The HVAC pipeline has its own entry point: `environment.candidateRaycaster`**
   (`CandidateRaycasting.candidateRaycast(normalizedImagePoint:)`). It returns a `CandidateHit`,
   a type of its own, so that the compiler refuses to hand it to code that stores the position
   of an annotation (which takes a `RaycastHit`). It needs a running session,
   a verified frame, and usable tracking, but not the alignment check, so it works during a capture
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
   The delegate of the session is `AppLifeRecorder`. It records interruptions and failures
   for the flight recorder and does nothing else. Do not set another delegate. When RoomPlan
   sets one for a scan, the recorder wraps it at the next run of the session or reading of the
   session manager (`AppLifeRecorder.listen(to:)`, `SessionListening` in the package): every
   call goes on to RoomPlan's delegate unchanged. The callbacks may come on any queue, so the
   recorder makes its record on the main actor with a `Task`.
9. **Do not add or remove the anchor named `IndoorAirMapper.scanFrameOrigin`.**
10. **A room is never scanned again in place once it has annotations.** `ScanFlowModel.prepare` and again
   `start` enforce this (`ScanRules.canRescanInPlace`), also after Scan Again on the scan-finished screen. Do not
   work around it. The one exception (task 91, audit C2, Eli: "redo vents but make sure the user knows that they've
   been renewed"): the vents tapped during the scan being replaced (`markedDuringScan`, saved at or after that scan,
   `ScanRules.rescanRenewal`) and untouched since (still placed by the scan, no note, no measured velocity, flow,
   temperature or pressure) are renewed with it, and the airflow estimate goes aside with them (settings stay). They are set aside with the scan, the guidance says "Tap the vents
   again when the new scan outlines them: ..." (`ScanRules.ventsRenewedNote`), they come back if the new scan saves
   nothing, and the new scan's finished screen says they were renewed (`ScanRules.ventsRenewedLine`). A vent saved
   with its Vent button, placed by hand, or placed in Review in 3D still sends the room to Scan as New Room.
8a. **Never read `session.currentFrame` for tracking, a raycast, or a pose.** Read
   `arSessionManager.currentFrameWhileRunning`. It is nil while the camera delivers no frames
   (the newest frame is older than 1 second), also when the session stopped without the app
   having stopped it. `trackingCondition`, `isPlacementAllowed`, `isSamplingAllowed`,
   `isFrameVerified`, and the raycasts all go through this one check (`CameraLiveness` in the
   package). A session that stopped by itself counts as an interruption: the frame is
   unverified, and `prepareForPlacing` runs the session again and confirms the position.
8b. **Samples for the alignment check and the position check come from the depth of the
   current camera frame, and from nothing else** (`DepthSampler`, `DepthSampling` in the
   package). Never from a raycast, a plane anchor, or the scene mesh: those are part of ARKit's
   own map and keep their numbers when the map moves, so they agree with the room model
   whatever the camera really sees. `ScanAlignmentCheck` refuses samples whose source is not
   `depth` and counts them (`anchorSampleCount`), and the result says where its samples came
   from ("84 depth samples, 0 anchor samples"). When a frame has no depth, the check cannot
   run. It never falls back. The annotation configuration asks for `.sceneDepth`.
11. **While the frame is not verified, markers are hidden and no camera pose is stored.**
   One read-only property says whether the frame is verified:
   `arSessionManager.isFrameVerified`, and for the screen of one room
   `arSessionManager.isFrameVerified(for: roomID)`, which is also false when the session holds
   another room. It is true only while the session runs, holds the frame of a room, and
   `worldFrameState == .held`.
   - Draw the markers of annotations in AR only while it is true. Hide them while it is false:
     they would be drawn at wrong places, and the user would aim by them.
   - Store a camera pose (for example with a photo) only while it is true. Use
     `arSessionManager.verifiedCameraTransform(for: roomID)`, which returns nil otherwise, and
     store nil then. Never store a pose read from `session.currentFrame` directly.
   - Store a position only while `isPlacementAllowed` is true (rule 4). It is never true while
     `isFrameVerified` is false.
   - A position that waits in a form until "Save" keeps the token of the moment it was found:
     `arSessionManager.frameGeneration.token(for: roomID)`. At "Save" it is compared with the
     session again (`FrameGenerationState` in the package). `frameGeneration` is read-only and
     up to date at the moment it is read.

   The frame becomes `unverified` after: the camera was switched off and on again, the app was
   inactive (outside a scan every inactive moment counts, a notification or an edge swipe too;
   during a scan only when the camera stopped meanwhile, task 83, below), the app was in the
   background or the screen was locked, the session stopped by itself (no frames for
   more than 1 second), ARKit relocalized, tracking was not available, tracking was limited for
   more than 2 seconds in a row, or the camera pose broke between two frames that follow each
   other while the marker stayed in place (`CameraJumpDetector`, limits in
   `WorldFrameConstants`: 0.05 m plus 5 m/s, 5 degrees plus 720 degrees per second). Movement
   of the person never counts as such a break. The only way back to `held` is
   `RoomSessionController(environment:).prepareForPlacing(projectID:roomID:)` ("Check Position"
   on the completion screen of a scan is the same call). It takes samples
   of the walls and the floor for up to 10 seconds while the user looks around, and compares
   them with the SAVED room model (`ScanAlignmentGate.verifyFrame`, rule in "What the checks
   cannot see"). The result that was stored
   after the scan is never used for this. After 3 failed attempts placing in AR is over for
   the room on this visit (`hasGivenUpOnFrame`); `endRoom` resets the count, so the next visit
   (or a new scan) starts afresh.
12. **A screen or file that puts the room model together with stored positions reads the model with
   `projectStore.loadGeometryInTheScanFrame(projectID:roomID:)` and the annotations with
   `projectStore.loadAnnotationsInTheScanFrame(projectID:roomID:)` (or `AnnotationEditor`)** (task 133: the camera
   screens, Review in 3D, the exports and the sync rows). The exceptions read `loadGeometry` and keep the saved model on
   purpose:

   | Keeps the saved model | Why |
   |---|---|
   | The level points (`LevelPointsFile`, `LevelPointsRoom`) | they move their points into the model's numbers with `scanFrameOffset` themselves; the moved model would move them twice |
   | The scan's own check, its delayed run, and the measurement of the offset (`ScanFlowModel`, `ScanAlignmentGate.prepareForPlacement`) | they measure the saved model against the scan; that is what they are for |
   | Heights only (`spatialContext`, the floor, a room's size) | the offset has no height part |
   | Door and window names (`OpeningNumbering`) | ordered around the walls' middle, which the move keeps |
   | Whether a room has a model, its scan date, two scans compared | no position involved |

   The live world is held on the scan's own frame, and every position the
   camera takes lies in it. When the end of the scan measured RoomPlan's model off that frame (`scanFrameOffset` in
   `scan-alignment.json`, up to 30 cm and 5 degrees), whatever is drawn or decided from the model's numbers in the
   camera, or compared with a position from the camera, uses the model moved into the scan's frame
   (`CameraRoomModel.inTheScanFrame`). The position check goes through the same rule, so the offset is applied once:
   never move a model you got this way again. A room without an offset gets its saved model unchanged, to the bit.
   Nothing stored changes: room-geometry.json and the export keep the model as RoomPlan made it, and positions are
   stored in the scan's frame as before. The offset has no height part, so the floor, the true floor shift and the
   scan's own floor are unchanged. The checks of a scan itself (the alignment check after the scan, its delayed run,
   and the measurement of the offset) compare with the saved model on purpose: that is what they measure.

   | Reads the moved model | What it uses it for |
   |---|---|
   | `AnnotateModel.prepare` (`roomGeometry`) | the green and its patches, the CO2 guide (its walls, door gaps, furniture, the spot, the white sensor, Place Here's ray down), the live tops, task 127's visit measures, the vent plates, the floor height |
   | Line Up by Corners (`AnnotateModel+Corners`) | the corners the taps are matched to |
   | An offered vent outline (`AnnotateModel+Outline`) | the wall it is turned along |
   | The vent search's room rules (`HVACDetectionPipeline`) and the candidate list (`HVACCandidateReviewModel`, the Settings list of reasons) | whether a candidate is on a wall, furniture or an opening |
   | Room Scanned's "Place the CO2 Sensor Now" (`CO2ScanEndPlacing.hasGreenSpot`) | whether the room has green |
   | The CO2 page's check of where a reading's sensor sat (`RoomSensorModel.placementCheck`) | the check itself; the room's size and floor come from the saved model |
   | The position check (`ScanAlignmentGate.verifyFrame`) | its target, as since task 118 |
   | Review in 3D (`RoomReviewModel.load`, and the suggestion test run `PlacementTestRun`) | everything it draws and every tap, move, typed position and used suggestion, so what is placed by hand is stored in the scan's frame like Place Here |
   | Every vent save and room opening (`AnnotationEditor.intoRoom`, `measuredTilt`, `onItsSurface`, `movingVentsIntoRoom`) | moving a vent saved outside the room into it, its tilt and its surface, so a camera vent on the real wall is never moved by the model's own offset |
   | The vent answers (`HVACAnswerRecording`) | the candidate's surface for its answer |
   | The export: the samplers' distances in annotations.json (`ProjectPackager`), the annotated USDZ with samplers and vents (`AnnotatedRoomModelExportService`) | values from positions and the model; room-geometry.json itself is exported as RoomPlan made it |

   `scan-alignment.json` has one reader, `projectStore.loadScanAlignment(projectID:roomID:)`: the position check, the
   camera screens, Review in 3D, the level points and the export read it there (the export also keeps its own copy of
   the file's bytes for its manifest). The vent search keeps its room rules for the session; rules built before the end
   of a scan wrote scan-alignment.json (the model is saved a moment before it) are built again at the next save
   (`CameraRoomModel.readsAgain`, `HVACDetectionPipeline.RoomMemory.rulesHaveTheAlignment`).

   What is stored is in one frame. Before this rule Review in 3D placed on the saved model's numbers, so a file of a
   room with an offset could hold positions placed on the model in the model's frame. Only what was surely placed on
   the model moves: `roomModelTap` (a tap or a move in Review in 3D) and `manualEntry` with a `suggestion` (a
   suggestion used there). A plain typed position (`manualEntry`, from the edit sheet of the camera screen or of Review
   in 3D) is in the numbers it was typed from, which the file doesn't keep, so it stays as it is.
   - Every read through `AnnotationEditor` and `loadAnnotationsInTheScanFrame` moves such an unmarked sampler or vent
     (position, facing, normal, direction, a suggestion's offset) into the scan's frame and marks it
     (`provenance.inTheScansFrame`) and the file (`handPlacedInTheScansFrame`); a marked one never moves again, also if
     the file's mark was lost (`HandPlacedFrame`). All or nothing: when one position can't be carried, nothing is moved
     or marked, and the recorder says so.
   - The first opening saves the file so and, in the same step, clears a saved estimate of the air movement, which was
     worked out on the model's own numbers.
   - In a room with an offset every new placement on the (moved) model is marked when it is saved.
   - When scan-alignment.json is there but can't be read, nothing is moved, and a save that adds or moves a position
     placed on the model is refused, so nothing is stored unmarked in an unknown frame (`ScanAlignmentReading`).
   - A room without an offset is never moved or marked: its file stays as it was, to the byte.
   - The export, the USDZ and the lab sync's VentVersions and SamplerVersions rows read any file the same way.
   A room doesn't get an offset later while it holds what was placed: the offset is measured at the end of a scan, and
   a room with annotations is never scanned again in place (rule 10). The delayed check of a scan keeps the offset
   (`ScanRules.documentAfterDelayedCheck`). What this can't guard: an older build that saves the file again drops both
   marks (it doesn't know them) and places on the model's numbers itself, so after going back to an older build a
   room with an offset can't be told apart and may move twice.

## When the camera picture is black

Found on the owner's iPad Pro 12.9 (iPadOS 26.4.2) on 2026-09-29: on every scan after the
iPad had slept between two rooms, the camera view of the annotation screen was black (a
brightness of 0.000 in every tick) while the session delivered frames 0.05 s old with
tracking normal, until the app was started again. The cause is not known.

The screen notices it by itself: when 3 ticks in a row of a camera view read under 0.02
while the camera delivers fresh frames (`CameraPictureWatch` in the package), the recording
gets one line "CAMERA VIEW BLACK" with what the app went through before (`AppLifeRecord`),
and the screen can draw the camera image of the session's frames itself
(`OwnCameraPicture`, `OwnCameraPictureSwitch`). The switch is silent. The kept view of the
room remembers that it was black, so the next opening draws its own picture at once. What is
added to the view for it is taken back when the screen closes.

The view ticks every second while the watch has no verdict, every 3 s while the picture is
fine, and every 10 s once it is black (`CameraPictureWatch.secondsToNextTick`). A fine picture is
not final: one live black tick makes the watch watch again at one tick a second, so a picture
that turns black later in the same opening is replaced within about 5 s. Found on the owner's
iPad on 2026-10-11 (build 57): the picture went black as a sheet opened over the screen, after
the first ticks had found it fine, and stayed black until the screen closed.

Raycasts, placing, the position check, the vent outline search and the photos read the
session and its frames, never the picture, so they work the same with either picture.

The app's picture is the pixel buffer of the newest frame as the contents of a layer under
the view, turned and cut by `displayTransform(for:viewportSize:)`, and the view gets a clear
background. RealityKit still draws what is in the scene over it. Measured with the device self
test `ownPicture` on the owner's iPad Pro 12.9 on 2026-09-30, in the black state that a capture
kept alive makes on a later scan of a launch: the picture was in its place (agreement 0.661,
a sampler placed at the cross drawn 2.1 pt from it), and a white box in the scene read 0.724.
Not taken: the image on a plane in the scene (not in its place) and a new camera view (black
too). The black after the iPad has slept was not made in a test; the way is the same.
Debug builds can switch the own picture off with `-ownPictureWay none`.

Task 137 (the owner, build 103: the CO2 sensor's camera screen was black for about three seconds
as it opened): a small system spinner, no text, sits a little above the middle of the camera
picture (clear of the cross and the sensor's aim marker) while it is still black
(`CameraPictureLoading` in the package, `CameraLoadingSpinner` in the app). It shows 0.3 s after
the opening until RealityKit's picture reads at or above 0.02 or the own picture draws a new frame.
Once the picture has shown, it comes back only after two black readings in a row while frames
don't arrive, so a dim room or a hand over the lens never brings it back over a live picture. Until
the picture has shown once, the view is read for it alone every 0.2 s for 3 s, then every 0.5 s,
and not at all while frames don't arrive (the watch's ticks and lines don't change). It takes no
taps, VoiceOver doesn't see it, and it hides while the screen's own preparing or saving spinner
shows. The recording gets "camera loading spinner shown" and "gone" with the seconds since the
opening.

## The language model while the camera of a room runs (task 61)

Found on the owner's iPad Pro 12.9 (iPadOS 26.4.2), builds 46 to 55: each time a vent confirm
sheet opened in the annotation screen, the camera delivered no frames for 3 or 6 seconds, ARKit
reported no interruption, nothing of the app paused or ran the session, the view stayed in the
window and RealityKit kept drawing, and the frames came back by themselves with tracking
"initializing". The frame was then unverified and the position check had to run again. The sheet
asks for a vent type suggestion, and that asked the on-device language model (Apple
Intelligence), which shares the Neural Engine and the GPU with ARKit's depth and mesh
classification.

So the language model is not asked while the session holds a room
(`VentSuggestionRouting.suggester` in the package, `VentTypeSuggestionService.cameraRunsInARoom`).
The built-in rules answer at once, from the stored picture and the stored facts of the candidate.
Opened from a screen without a camera of a room, the model is asked as before. The flight
recorder has a line "suggestion asked" and "suggestion answered" for each suggestion. Do not
start other long work of a model on the Neural Engine while the camera of a room runs. Short
Vision requests on a stored picture (tens of milliseconds) are fine.

The self test `confirmSheet` shows it on the iPad (see `DeviceSelfTestConfirmSheet.swift`).

## How long the session of a room lives

The camera runs only while a camera screen shows: the scan flow (capture, processing, the scan
complete screen) and the screen that places samplers and vents with the camera. Closing such a
screen ends the session of the room, and the camera stops with it. Between camera screens the
map saved with the scan brings the iPad back: the next camera screen starts the session from
the map and ARKit finds the room again ("Coming back to a room"). The decisions are in
`SessionLifetimeRules` (package, tested), and `RoomSessionController.handle` applies them
(`hvacPipeline.stop()`, `endRoom()`).

Before task 73 the camera stayed on for as long as the user stayed in the room, because a
session that was switched off did not find its place again without a map (measured: tracking
stayed in "relocalizing" for 30 seconds in three attempts). The room screen then showed where
the iPad stood ("lost its place", "looking around", the position check). The owner's word
(2026-10-13): if the iPad loses its position, do not show that on the room page; stop the camera
when we are not on it. Since the scan saves its map (task 53), the saved map is the way back.

| Event | What happens to the session of the room |
|---|---|
| "Later" on the scan complete screen | ended, the camera stops |
| Task 111: the CO2 sensor placed (or Cancel) from "Place the CO2 Sensor Now" on the scan complete screen | kept (`co2PlacingClosedBackToTheScan`): the scan complete screen shows again, a camera screen of the same session. Nothing runs, pauses or resets the session; the vent search of that screen goes on (`AnnotateCloseRule`); the map is not taken again on that close (the watch for a better map of the scan goes on). The camera view made for placing stays with the room (rule 3a), and Place Samplers and Vents shows it again |
| The annotation screen is closed ("Done", "Open Review in 3D", "Scan Again") | ended, the camera stops |
| The annotation screen is closed before the room was found (a come back) | ended |
| Another screen covers the room screen (Review in 3D) | kept (there is nothing to keep: no camera screen leaves a session behind) |
| The user leaves the room screen (navigation back) | ended |
| A scan of another room begins | ended, whatever the session held |
| "Scan Again" on the scan complete screen (task 91) | ended, the camera stops; the new capture starts it afresh. Build 91 (2026-11-23 01:46): a Scan Again on a camera that still ran failed after 5 s with "lost its place" while tracking was normal, and the next try, on a stopped camera, worked. The scan before is held and comes back if the new one saves nothing (task b119) |
| The app goes to the background or the screen locks while a camera screen shows | kept, but the frame is `unverified` afterwards. The position is confirmed against the real room before anything can be placed (rule 11) |

Design batch B: there is no "End AR Session" button; leaving a camera screen does it.

What this means for a screen:

- When your camera screen closes, report it: `RoomSessionController(environment:).handle(.annotationClosed, roomID:)`.
  The session ends and the camera stops. Do not call `session.pause()` yourself (rule 2).
- When your camera screen opens for a room the session does not hold, come back with the saved
  map: `RoomSessionController(environment:).beginComeBack(projectID:roomID:)`, then show the
  camera and the one line that says to look around (`RoomFinding`). The annotation screen does
  this (`AnnotateModel`, `comesBack`). A room without a map cannot come back; the room screen
  does not offer the camera for it (`RoomActionsPolicy.showsAnnotateInAR`,
  `SessionLifetimeRules.canComeBack`).
- Before your screen lets the user place anything, call
  `RoomSessionController(environment:).prepareForPlacing(projectID:roomID:)`. It returns the
  text to show when placing is not possible (session ended, frame unverified or lost, alignment
  lock), nil when it is. It never switches the camera on again for a room whose session has
  ended: that is `beginComeBack`. When the frame is unverified it makes one attempt to confirm
  the position, which takes up to 10 seconds, so call it from the screen that shows the camera,
  and show `arSessionManager.frameMessage` meanwhile.
- "Try Again" is the same call. Offer it while `arSessionManager.offersTryAgainForFrame` is true.
- Calling `ScanAlignmentGate.prepareForPlacement` after `waitForWorldFrame()` returned true
  still works, but it does not confirm the position. `waitForWorldFrame()` returns false while
  the frame is unverified.
- The room screen shows nothing about the iPad's place: no frame message, no "session active"
  line, no come-back line. Its one line about the camera is `SessionLifetimeRules.sessionEndedNote`,
  for a scanned room without the map of its scan (scanned before task 53): "To add or move
  things, use Review in 3D. To place with the camera again, scan the room as a new room."
  `RoomSessionRows` draws it. The `frameMessage` belongs to camera screens only.
- The world map comes from the session of the scan and from no other ("Only the session of the
  scan writes the map"). It is saved at the end of the scan. In that same session it is saved
  again when ARKit's mapping status improves while a camera screen shows (extending to mapped,
  one look a second), and when the camera screen closes if the map is as good as the kept one,
  both only while the frame is `held` (`WorldMapSaveRule.decision(at:session:frame:kept:now:)`,
  `WorldMapSaveMoment`, `RoomSessionController.saveWorldMap`, `watchWorldMapImprovement`,
  `closeCameraScreen`). `world-map.json` says the status, the time, the moment (`savedOn`), and
  the kind of session (`session`) of the kept map. A camera screen that closes calls
  `RoomSessionController.closeCameraScreen(_:projectID:roomID:)`, which takes the map if the rule
  says so while the camera still runs and then ends the session as `handle` does.
  Placing changes nothing in the map: positions are stored in the room's files, not as anchors
  of the session, and the only anchor of the app is the marker on the origin of the scan, which
  the map carries since the scan.

## Coming back to a room (task 53)

A session that was switched off does not find its place again by itself (measured: 30 s in
"relocalizing", three times). ARKit can do it with a map, so every scan saves the map of its
session next to the room (`world-map.arworldmap`, an archived `ARWorldMap`, and `world-map.json`
with its mapping status, size, and anchors; `WorldMapFiles` and `WorldMapRecord` in the
package). The map is taken at the end of the scan, after the room model was saved and the frame
was put back onto the marker, and before the capture is let go
(`ARSessionManager.takeWorldMap(for:)`). The marker is an anchor of the session, so the map
carries it, and with it the origin of the scan. The map is saved whatever the mapping status
is; the record says it, and during the scan the capture hint says once "Move a little more so
the app can find this room again later." when the scan could be finished and the map is still
weak (`WorldMapCaptureHint`, information, never blocks finishing). A rescan replaces both
files. Rooms without the files work as before.

A room with the map can come back (`SessionLifetimeRules.canComeBack`): "Place Samplers and
Vents" is offered on the room screen as for a held room, and the room screen says nothing more
(task 73). Since task 73 this is the ordinary way to the camera: every camera screen that closes
ends the session, so every later opening comes back with the map.

What happens then, in this order:

1. The annotation screen calls `RoomSessionController.beginComeBack`, which runs the session
   with the annotation configuration and `initialWorldMap`, with `.resetTracking` and
   `.removeExistingAnchors` (`ARSessionManager.beginComeBack`). This is the one other place,
   besides the start of a scan, where the session is reset on purpose. The session holds the
   room, and the state of the frame is `notEstablished`: nothing can be placed.
2. The screen shows the camera and one calm line, "Finding the room. Look around slowly, the
   way you did when you scanned it." (`RoomFinding`, the status first since task 80). ARKit
   reports "relocalizing" until it has matched the map.
3. The room is found when tracking is normal AND the marker of the map is in the frame
   (`RoomFinding.isMatched`). The marker of the map becomes the marker of the session, and the
   state machine gets `.cameBackFromTheSavedMap`: the origin is put onto the marker as after a
   run of the configuration, and after 15 stable readings the frame is `unverified`, because
   the marker moves with the map. Then `prepareForPlacing` runs the position check against the
   saved room model, as after an interruption, and the alignment gate decides. When it passes,
   the screen is the same as after a scan. Three rejected checks close placing for this visit
   with the existing line and "Open Review in 3D". The saved map stays as it is, whatever the check
   said ("Only the session of the scan writes the map").
   Task 80 (field finding 26: the check began 0.3 s after the room was found and failed, ARKit
   put the origin back by 3 cm two seconds later, the check started over and passed 12 s after
   that): the check waits until the pose has been steady for 2 s (`PoseSettling.settleSeconds`:
   tracking normal, no correction of the origin above 1 cm or 0.1 degrees), and waits again
   when a correction lands during the check. A failed check is run again quietly after another
   settle, two checks in all (`PositionCheckSequence.quietChecks`, never all three attempts);
   only then does the screen offer Try again. The line over the camera says where it is, one
   line at a time from `frameMessage`: "Finding the room", "Checking the walls" (settling,
   checking, checking again), "Look around slowly" or "Point the iPad at the floor" only when
   the check asks for it, nothing once placing is allowed (`WorldFrameTexts`,
   `ARSessionManager.isConfirmingPosition`). The recorder has "position check sequence" and
   "pose settled" lines.
   Task 108 (build 97 log: found after 5.0 s, then 1.8 s of settling with no sample, then the check's 1.5 s): the
   check samples while the pose settles and decides only once it has settled
   (`PositionCheckSequence.samplesWhileThePoseSettles`). Every sample it judges is from the one steady run it decides
   in: a correction above the quiet limits, or tracking that isn't normal, throws the samples away and the time
   counts from the new run (`FrameVerificationAttempt.poseSteady(since:at:)`). Nothing is decided and the frame is
   never put back before the pose has settled. The check accepts what it accepted before (same samples, rule, 1.5 s
   of samples, 2 s steady); what goes is the 1.5 s after the settle, so placing opens about 1.5 s sooner. The line
   "position check samples while the pose settles" and then "pose settled: ... samples=" are in the recorder. While
   the position is checked, the CO2 sensor's panel has no line of its own (task 120: the banner above says what to do;
   it said "Finding the best spot" before). The banner's line during the check shows the check's first request at once and then holds each line for at least
   2.5 s (review m9), and once the
   check has asked for the floor and for the walls it says "Look around slowly at the walls and the floor" until the
   check ends (`PositionCheckLine`, task 120). Only one line shows at a time (`AnnotateStatusLine`): the line about the
   room's place, else what blocks placing, else the iPad's own trouble, and "lost its place" reads "Point the iPad at a
   part of the room you scanned, so it can find its place again." on the camera screen. A room that stays dim (light
   estimate under 300 for 2 s) while the room is searched for, lined up by corners or checked gets one calm footnote,
   once a visit, counted only once a banner showed it (`DimLightWatch`). While the room is lined up by corners a small
   ring marks each tapped corner on the floor, gone the moment the corners move the origin (`CornerTapMarks`).
   Review S4 of task 108: when the pose hasn't settled in 10 s the check stops following the steady run
   (`FrameVerificationAttempt.stopsFollowingTheSteadyRun`) and samples whatever tracking says, as before task 108,
   so a last look with tracking not normal never leaves it without a sample. Review m1: a correction above the quiet
   limits after a pass has the recorder line "origin put back N s after the pass".
4. After 60 s without a match the line becomes "The iPad hasn't found this room yet. Keep
   looking around, or place in Review in 3D instead." (`RoomFinding.notFoundYet`) with "Keep
   Looking" and "Open Review in 3D".
   After 180 s in all one line shows with Keep Looking as the one prominent button, and Line Up by Corners, "Open
   Review in 3D" and "Scan Again" smaller below it (review m10).
   Task 120 (audit M3): the search is never final. A match after 180 s still opens placing, and Keep Looking then asks
   again 120 s later. The seconds count only time with the app open and the camera running (`RoomFindingClock`: the
   screen's looks four times a second, each step at most 1 s), so a phone call or another app doesn't use up the
   search. The calm line names the room: "Finding Bedroom 2. Look around slowly, the way you did when you scanned it."
   The recorder's "come back: found after N s" line has the session's own seconds, whether the vent model had loaded,
   and the light. After three failed checks on such a visit, Find the Room Again starts it once more from the saved map
   (`ComeBackGivenUp`).
5. Closing the screen ends the visit, before the room was found
   (`.annotationClosedBeforeTheRoomWasFound`) and after it (`.annotationClosed`, task 73), like
   the session of a scan. The next opening comes back with the map again.

Positions placed in such a visit are stored in the frame of the scan like any other, and their
provenance says `placedAfterRelocalization: true`.

Only the iPad can show whether ARKit finds the room, how long it takes, and how far a point
placed after coming back lies from the same point placed after the scan (self test `comeBack`).

### Only the session of the scan writes the map

Found in the logs of build 73: on coming back to a room the position was really off by up to
about 1 m (live wall samples behind one set of walls and in front of the opposite ones). Task 80
saved the map on close even when the position was unverified, and each save replaced the only
copy. Two returns passed on the map from the scan's own session; every return after a re-save
failed. That link is a hypothesis on a tiny sample, and ARKit's relocation cannot be tested in the
simulator. The logs of the next builds are there to prove or disprove it.

| Session | Moment | Saves the map |
|---|---|---|
| a scan, a new scan of the room too | end of the scan | always, whatever the status or the frame |
| the same session, later | the status improved, the camera screen closed | only while the frame is `held`, and as good or better as before (`notBetterThanKeptMap`, `positionNotHeld`) |
| a come back | any | never, whatever the position check says (`comeBackKeepsTheScanMap`) |

The recorder has one line each time a camera screen closes without saving:
`world map not saved: reason=comeBackKeepsTheScanMap moment=cameraScreenClosed session=comeBack frame=unverified gaveUp=false status=mapped keptStatus=extending keptSavedOn=endOfScan keptSession=scan`.
The line "come back: map of the scan" says `savedOn` and `session` of the map it starts from.

What is given up against task 80: the map no longer learns from later visits. A scan whose map
stayed "extending" or "limited", or that saw only part of the room, keeps that map until a new
scan. Finding the room may then be slower or fail, which is why the capture hint asks to move a
little more.

A room scanned before this rule may already have a map from a come back. Its `world-map.json` has
no `session`, so the lines say `session=unknown`, and with a `savedOn` other than `endOfScan` the
map may be one of those. `savedOn=endOfScan` is the map of the scan. Nothing on a screen says so:
such a room shows as a position check that keeps failing, or as markers that look off. A new scan
gives it a clean map. A room with annotations is not scanned again in place (rule 10), so that
is "Scan as New Room".

### A check that keeps failing says what fixes it (build 75)

Found on the owner's iPad: rooms whose map was written over by old builds (`world-map.json` with no
`session`, `savedOn` `cameraScreenClosed`) fail the position check on every visit. The check is not
loosened. `SavedMapAdvice` in the package decides when the annotation screen adds the line "This
room's saved map may be off: scan it again to place things here." and a button into the existing
scan flow ("Scan Again", or "Scan as New Room" for a room with annotations; `ScanRules.canRescanInPlace`
still decides, and the scan flow still enforces it).

| The map (`SavedMapOrigin`) | When the offer shows |
|---|---|
| Not marked `session=scan` (no record, no `session`, or `comeBack`) | after the first sequence of checks that fails |
| Marked `session=scan` | after two sequences that fail; until then the wording is as it was |
| No saved map | never: there is no map to blame |

Only a check that failed counts (`failed`, `correctionTakenBack`), not one that could not run or
was broken off. Try Again and Open Review in 3D stay as they are. The offer shows only where a scan
flow opens behind the screen (`AnnotateModel.canScanFromHere`): not while placing the CO2 sensor, and
not on the camera screen opened from the scan flow. The recorder has a line "position check sequence
failed" with the count, the map, and whether the offer shows.

### Only the come back carries the map (task 64)

Found in the field (pull d, 2026-10-11): after a come back, five new scans in three rooms
started with tracking "relocalizing", saw no wall, and failed with "The iPad lost its place in
the room" within 6 to 12 s; only a relaunch helped. The reset for a new scan ran the
configuration the session had, and after a come back that configuration still carried the
saved map of the other room as `initialWorldMap`, so ARKit went on looking for that room.
RoomPlan does not replace a configuration that runs: during those captures the session ran
`ARWorldTrackingConfiguration` (the come back's), where every other scan ran
`ARRoomCaptureConfiguration`.

Every run of the session has an intent (`SessionConfigurationIntent` and
`SessionConfigurationRules` in the package, `ARSessionManager.configuration(for:continuing:)`):

| Intent | Made from | World map | Reset |
|---|---|---|---|
| scan | a copy of the running configuration | never (dropped when the copy has one) | `.resetTracking`, `.removeExistingAnchors` |
| annotate | a copy of the running configuration | as the session has it | none |
| comeBack | a new annotation configuration | the saved map of the room | `.resetTracking`, `.removeExistingAnchors` |

The recorder line of a new scan says whether a map was dropped:
`session reset for a new scan intent=scan hadWorldMap=true runsWorldMap=false`.

A scan that fails before any room data leaves the room as it was (`ScanRules.captureHasRoomData`,
`removesPreviousScan`, `roomAfterUnsavedScan`). Room data means tracking was normal at least
once during the capture (a simulated capture has it from its start), or the capture delivered
a result. Only from that moment are the files of the previous scan removed and the room says
"not scanned"; the HVAC search and the dataset pictures start then too. A room that "Scan as
New Room" made is removed again when its scan ends (cancel or failure) before any room data; with
room data it stays as "not scanned", with what the attempt saved. There is no "failed" status.
Task b119: a room that had a scan gets it back when the new capture is cancelled or fails after room data. Since task
91 (audit H1) the scan is set aside on disk, not held in memory: at the moment of room data its files (the room model,
the scan's files, the candidate pictures) and the vents tapped in it with their pictures are renamed into the hidden
folder `.previous-scan` of the room (`PreviousScanHold.setAside`, `ProjectStoring.setAsideScan`), which needs no memory
and no extra space; exports and sending skip hidden folders. The scan flow puts it back once the vent search of the
failed capture has stopped; a new scan of the room waits for that (`PendingScanRestore`). It is dropped only once the
new scan is saved. A put back that fails leaves it set aside, and the next launch tries again
(`PreviousScanHold.settleAtLaunch`, before any scan can start): a room whose scan was saved after the setting aside has
it dropped, any other gets it back, so a capture that ended with the app gives the room its earlier scan back. A room
that can't be read keeps its scan and the capture fails (before, it looked like a room without a scan). A new scan in
which RoomPlan found no walls and no floor counts as a capture that saved nothing when a scan is set aside
(`ScanRules.foundNoRoom`, asked before anything of the new scan is saved): the scan before comes back. Review of
task 91: the room's own scan files are cleared only while the set-aside folder still holds the scan, so a put back
done again keeps what it restored; a setting aside that fails half way takes back what it moved; a set-aside folder
without its record (its writing failed) is cleared at the next setting aside; a record that can't be read still
gives the files back; and a new setting aside after a saved scan whose drop failed drops it instead of putting the
older scan back over it.
The self test `comeBack` ends with a new scan after the come back ("comeBack newScan").

## What a person hits while placing (build 78)

Found by reading the whole placing path; only an iPad that someone carries can show how often.

| Moment | What happens now |
|---|---|
| The frame became unverified while a camera screen shows (limited for more than 2 s on a plain surface or in low light, a fast walk, the screen locked) | Placing stays closed and the check starts by itself once the iPad reports normal again, at most `PositionCheckAuto.mostChecksInARowWithoutATap` times in a row. Every check starts with no samples, so each is a fresh chance for a frame that's off to pass on a lucky glance. Then Try Again waits for a tap. No check starts by itself after a surface disagreed or after an attempt was used up |
| A check that didn't pass saw too little (`FrameVerificationRules.outcome`, read from the real result, not only its reason) | `sawTooLittle` (too few samples, walls that agree on one side, a floor not seen) and `sawTooLittleButItDisagrees` (one upright facing that lies off the walls, a monitor up close; or a level at least `lowestFurnitureMeters` above the floor of the scan and within `withinReachMeters` under the camera, a desk) use up no attempt and offer no saved-map advice. Placing stays closed. Real failures: a floor lower than it was, whatever the reason says; a small rise; a rise seen from standing height; upright surfaces of two facings that disagree, also facing walls and a frame turned so far that it faces no wall. Three of those end placing for the visit |
| Attempts and Try Again | Attempts used before a sequence count for it (`PositionCheckSequence.checksCounted`), so quiet checks never use the last one, and a tap always runs a check |
| The middle of the screen has no surface to measure for more than a moment | The Place button stays on and one line says to step back or aim next to it (`AimWatch`, `Raycasting.hasSurfaceInAim`). The look keeps nothing: positions come from `place()` |
| Placing the CO2 sensor, the room isn't found | The screen no longer closes by the clock. At 60 s it offers Keep Looking and Back to the Reading (`CO2PlacementRules.findingButtons`), at 180 s the same (task 120: the search goes on, and a late match opens placing). Back to the Reading leaves the sheet's choice open and says nothing (task 120, m6); a corner line up refused for too few corners offers Back to the Reading in place of Open Review in 3D |
| Placing the CO2 sensor | No tools on the screen, so the aim can't be left with nothing to go back to (`AnnotateToolbarPolicy.showsTools`) |
| Placing the CO2 sensor, where it should go (task b89, task b91) | Flat green patches on the parts of furniture tops from 0.5 to 1.5 m up where every rule passes (`MonitorPlacementSpots`, drawn by `SensorZoneRenderer`), the best one a little stronger, 2 cm above the real top the iPad measures (task 108, `MonitorSpotLiveTops`: each level read at three places 15 cm apart over the green itself, every part of the green on the level read nearest to it, things standing on a level never one (second review S-new-1); the looks are the aim's raycast at most 15 a second while a top in view is still looked for, and at most ten probes a second, only for tops with a point on the screen (S-new-2), each one raycast at the image point of a point of the green or, when that ray lands off the green, one to the green at the height it met and one straight down over it (S-new-4), so at most 47 raycasts a second from the guide and the live tops while a top in view is looked for (third round of task 112: the aim's 15, at most ten probes of three raycasts each, and the guide's own two rays straight down once a second each), plus the aim marker's own (`aimedPoint` and the surface check, about 8 a second while placing); a top is looked at until found and each of its points in view read twice (counted per point, third round SF-2), a top out of view waits and costs nothing, a top not found after 8 s in view with the person within 2 m of the nearest part of its green is drawn on its box and read once a second up close (S-new-3, SF-3), and a top with no point of its green on the screen within 2 m is looked at for 8 s at most, then waits for the person to come closer (m-3, fourth round m-E); so per top and per position check the extra raycasts last at most about 8 s while it is looked for up close, 8 s from afar, two looks per point once found, and one look a second (three raycasts at most) while the person stays within 2 m of a top drawn on its box, and they end once every top in view is done; all through `Raycasting`, nothing stored; a top not measured yet isn't drawn, a real top under 0.5 m or over 1.5 m never is; the readings start again when the position is checked again, the origin moves above the quiet limits or the true floor shift changes), one entity and one mesh per top (`MonitorSpotDrawing`); when no top passes, one 20 cm green square on the top (or the floor) that breaks the fewest rules. No amber zones and no head-height stripe since task b91. Worked out once per visit in a task of its own, away from the main thread, while the screen goes on (every 5 cm of every top runs the check); drawn under the marker anchor when ready, and dropped if the screen closed or placing ended first. Real surfaces in front of a patch hide it: the view's scene understanding occlusion (`.occlusion`, from the room's mesh that the annotation configuration already builds) is on only while the patches are drawn, off when they go and when the screen closes, and `cameraViewForAnnotation` clears the kept view's options at every opening; the session is not run again for it. While it is on, sampler markers hide behind real surfaces, and vent plates and labels are drawn over them (task 104), so a vent's label never floats alone away from a plate hidden behind a toilet; people don't hide patches (no person segmentation in the configuration). The patches hide with the markers while the position isn't confirmed (rule 11), and the drive counts that none are left after the screen closes. They are drawn with the true floor shift since audit ANNO-2, as the markers are, and the aimed point is in the scan's numbers (`RaycastService`), so the verdict and the drawn green agree at the aim; since task 133 the green, the guide and the live tops are worked out on the room model moved into the scan's frame (rule 12), so in a room whose scan measured an offset they lie on the real tops, not off them by the offset. In the camera a vent is drawn at its saved place, turned flat as on its surface (`VentSurfaceSnap.cameraTransform`, review S7 of task 104); Review in 3D lays it on the model's surface. The aim marker reads the middle of the screen every 0.25 s through `Raycasting.aimedPoint` (the Place button's raycast and rule) and runs `MonitorPlacementCheck.check` on it: green with a checkmark only on the drawn green (VoiceOver "Good spot", or "Best spot in this room" over the marked square; elsewhere that passes, no verdict, review S5), or amber with a symbol and a short line for the first advice; with VoiceOver on, a changed line is spoken at most once a second (`SpokenLinePacing`). The aim never changes the green; it moves the guide's see-through sensor. Whenever the see-through sensor is shown, Place Here stores where it stands (review 2 of task 104): at the cross when the cross meets a level surface, else the top straight down under the spot, through `Raycasting.raycast(origin:direction:)` with the same token check, and only when that top lies under the spot ("Aim at where the sensor sits" in the panel otherwise, task 120). With no see-through sensor shown, Place Here stores where the cross aims, as before. Task 141: the camera's accessibility action at the center ("Place Here", "Place Sampler at the Center" and the like, `CameraAccessibility`) calls the same `place()` as the button, so a position still comes only from `place()` and its checks. Task 127 (A3): the see-through sensor changes place (the cross or the spot, or another surface at the cross) only once the new place has held 0.3 s of looks (`SensorGhostHold`), and never goes to the floor (or anything under 0.5 m) while the spot is on a top (`SensorGhost.aimCanTakeTheSensor`); while it is held where the cross was, Place Here stores the surface straight down under it, never the cross, and only while that held sensor is on the screen (otherwise nothing, with "Aim at where the sensor sits"). With the sensor under the cross, the tap's own hit counts only when it is level, can take the sensor and is the sensor's surface; otherwise Place Here casts straight down under the sensor (review 2 of task 127, `CO2GuideModel.placeHereRay`). Review 1 of task 127: a reading is the same surface only at its height and within 0.25 m of the last one followed (or on the same drawn patch); a held place at the cross that hasn't been seen for 0.5 s gives way to the spot (review 2: longer than the hold, so a move between two surfaces goes straight there), and a reading on the target's own green waits together with the spot, so the hold never gets stuck; it is forgotten when the sensor is dropped, the target changes, or the green starts again after a position check or a true floor shift change. Task 127 (A2): the recorder's visit measures add, at most once a second each and at least half a second apart, nine rays straight down over the target's green (only while it is on the screen and within 2.5 m) and up to eight straight down at drawn chevrons, through `Raycasting`, storing nothing; it reads the frame's horizontal plane anchors for the recorder only (`levelPlanes`), and the position check hands its end estimate to the session manager for the error at the spot (nothing is moved by it). Task 131: on a dev copy with the Test Walk switch on (Settings > Diagnostics, Developer), Mark Corner casts once per tap at the middle of the screen through `Raycasting` (the Place button's raycast) and stores nothing in the room; the two corners, in the scan's numbers, go only into the `test walk:` recorder line at close (`TestWalk`). Task 104, the guide: chevrons on the floor, a pin, a ring and a see-through sensor (`CO2GuideRenderer`) hang under the marker anchor too, so they hide with the markers (rule 11) and carry the true floor shift; the chevrons lie on the floor the scan's check found (`GuideFloor`) or the floor read straight down under the iPad, not on the room model's floor (review M1); the ring and the pin on the live top like the ghost (S8); the guide looks at most 15 times a second through the Place button's raycasts (`Raycasting`, two of them straight down: the live surface under the spot and the floor under the iPad, a reading on furniture keeping the last good floor) and stores nothing; the way to the spot is looked for away from the main thread (S2); the edge arrow is SwiftUI over the camera and shows only while the markers do and placing is allowed; task 116: the big arrow that says which way to turn is SwiftUI too, under the same rule, and the strip's faint copy that real things don't hide is a material that skips the depth test (`readsDepth` off), so occlusion stays on and nothing new is asked of the session; nothing of it runs, pauses or reconfigures the session |
| A room without a saved map, on the CO2 sheet | Place with the camera is off and its footer says to scan first (`CO2PlacementRules.canPlaceWithCamera`). Before, a room model was enough, and the camera screen then failed |
| A camera screen opens while the last one still takes its map | The new screen waits for the close (`ARSessionManager.waitForCameraScreenClose`, up to 5 s). Before, the close ended the session under it |
| A CO2 reading has a place from the camera | The room is no longer scanned again in place (rule 10, `ScanRules.canRescanInPlace`) |
| The scan ended with a weak map (`limited`, `notAvailable`) | The completion screen says to look around (`WorldMapCaptureHint.completionLine`) for as long as the map can improve there. The watch saves a better map and the line goes. Later stays available |

What still stands: limited for more than 2 s closes placing, though `PlacementPolicy` allows a hit in
that state. The rule of the table under "Words that never appear on screen" ("placing is allowed")
holds for the first 2 s only. This is a choice between a closed screen and a position that may have
drifted without anyone noticing, and it stays until field logs say how often it closes placing
(the recorder line `world frame held to unverified on trackingObserved`).

## Position accuracy

This is the text that `ScanAccuracyNotes.exportReadmeSection()` returns for the README of an
export. A package test compares the two, so change the constants, not this text.

```
Position accuracy

Positions of samplers, vents, measurements, and reference points were determined by LiDAR raycasts in the coordinate frame of the room scan. They are estimates, not survey measurements.

While annotations are placed, the app keeps the coordinate frame on the frame of the scan. When a scan ends, the app sets a marker on the origin of the scan. After the scan, and whenever the app comes back to the foreground, it puts the frame back to within 4 mm and 0.15 degrees about the vertical axis before anything can be placed. Afterwards, when the marker is found off by more than 3 cm or 0.5 degrees, the app puts the frame back on the marker by itself. Placing closes while it does and opens again after 15 readings in a row within 4 mm and 0.15 degrees, with no new position check against the room model. Smaller differences are not acted on. So a position can be off by up to 3 cm plus the distance from the origin of the scan times the tangent of 0.5 degrees: 6 cm at 4 m, 10 cm at 8 m from the origin. The origin of the scan is where the iPad was when the scan started. The error of the LiDAR raycast itself, usually a few centimeters, comes on top. On a later visit the iPad finds the room with the map saved at the scan, which can land about 10 cm off, so every check measures the walls and the floor and moves the frame back onto the scan's own frame when that measurement is strong, and frameAlignment in a position's provenance says whether that was done, by how much, and how sure it was.

After every scan the app checks whether the room model lines up with positions from the camera. Points on walls that the depth sensor measured must lie within 10 cm of a wall, door, window, or opening of the room model: at least 50 percent of them and at least 5 of them, with half of them within 15 cm, and the same share of the samples on the walls of every direction, with walls of at least 2 directions. A position whose ray meets a wall inside a door, a window, or an opening of the room model, or within 10 cm of one, is left out: a door can sit back in its frame, stand open, or be glass. The file counts them per direction (inOpeningCount). A direction of walls may have less than its share when it still has a quarter of its positions on its walls, the walls opposite to it do not fail too, and walls of two directions at least 45 degrees apart have their share: then things stand in front of those walls, and the file marks the direction with isCluttered. A room model that is shifted moves both walls of one axis off, and one that is turned moves all of them. After a scan, two walls that face each other may both fail and be marked when each still has a quarter on it and at most a quarter of the positions that miss it lie behind it, since a shift puts one of them behind its wall, as long as a clean wall stands on the other axis and the walls show no turn. After a scan, a direction is also marked when it has its share once the positions that miss it and lie in or just over a piece of furniture of the room model are left out; the counts in the file still include them. For every direction the file keeps how many positions lie in front of and behind its walls (inFrontCount, behindCount) and how far in the median (inFrontMedianMeters, behindMedianMeters). The floor that the camera finds must be within 5 cm of the height of the floor of the room model. The floor is compared when at least 20 positions on it were seen. When that many lie at the floor of the room model, they are the floor, and a level under it (steps going down, a sunken area, the reflections in a glossy floor) is counted in underFloorSampleCount. When it was not compared, floorWasJudged is false in the file and the verdict comes from the walls alone. The same check is repeated with the saved room model whenever the app was interrupted or tracking was lost, before anything can be placed again. When those checks pass and the median of the floor they found on a visit lies between 1.5 and 10 cm higher or lower than the check of the scan found it, the camera view draws the samplers and vents of the room shifted up or down by that difference for the visit; the stored positions and this export are not changed. The result of the check after the scan is in scan-alignment.json of each room. When the end of a scan measured the room model lying off the scan's own frame, that file keeps how far as scanFrameOffset (a turn about the vertical axis and a shift on the floor plan, from the scan's frame to the room model; positions taken with the camera lie in the scan's frame), and scanFrameMeasured says how that measurement came out. Positions placed by hand in Review in 3D lie in the scan's frame too. Read it before trusting positions relative to the room model:

verdict "aligned": the room model and the positions line up.
verdict "suspect" with userOverride true: the check failed and the user continued anyway. Positions may not line up with the room model.
verdict "insufficientData" with acknowledgedUnchecked true: the check could not be made and the user continued. Whether positions line up with the room model is not known.
```

Note (code audit of 2026-11-24, GEOM-9, fixed in task 101): the text used to say "Afterwards the app
does not move the frame by itself: when the frame is found off by more than 3 cm or 0.5 degrees, placing
closes until the position check against the room model passes again". That was not what the app does.
While the frame is held, a marker offset above the trigger puts the origin back on the marker by itself
(`restoring`, then `setWorldOrigin`), and after 15 stable readings the frame is held again, with no
position check asked for. The other correction, from the room model, is switched off
(`FrameCorrectionFeature.isOnByDefault` is false, see "Putting the frame back" below). The text above now
says so. The error bound in the same paragraph was right and is unchanged.

The limits are in `WorldFrameConstants` (frame monitor) and `ScanAlignmentConstants` (alignment
check):

- Right after the configuration was changed, the first reading of the marker is always corrected
  in full, whatever its size. That move of the origin is systematic.
- After that, and after the app came back to the foreground, a reading counts as stable within
  4 mm and 0.15 degrees. A reading outside is corrected and the count starts again. 15 stable
  readings in a row give `held`, or `unverified` when something happened that the marker
  cannot vouch for. (Measured jitter of the marker on a still iPad: 0.3 to 3.6 mm.)
- While the frame is held, only an offset above the trigger (3 cm or 0.5 degrees) starts a
  correction, so ordinary refinement of anchors by ARKit does not make positions jitter.
- More than 5 corrections within 10 seconds count as a lost frame. The first correction after a
  configuration change is not counted, and running the configuration again starts a new count.

## What the checks cannot see

`ScanAlignmentCheck` is used for the check of a scan and for the position check. Rule of
version 2 (for a scan; a position check compares with the scan, see below): more than half of the wall samples lie within 10 cm of a wall that faces the way
the sample faces, of all together and of every direction of walls, the median distance is at
most 15 cm, walls of two directions at least 45 degrees apart were seen, and the floor is
within 5 cm of its height.

Two things were changed after the scans of two rooms were called suspect that were fine
(task 38). The version of the rule stayed 2, because no verdict of a stored file changes.

- One wall direction that has less than its share on its walls is excused as cluttered when
  the direction opposite to it has its share and has at least half of its samples on its
  walls, and the direction itself still has a quarter of its samples on its walls. A frame
  that is shifted moves both walls across the shift off the room model, a frame that is
  turned moves all of them. The result names the direction (`isCluttered`). Changed with
  task 43, see below.
- The floor is judged when it was seen: at least 20 samples on the lowest level that faces
  up (`ScanAlignmentCheck.floorLevel`, the one place that says what the floor is, also for
  the capture screen). Changed with task 91: the level at the floor of the room model, when it
  has 20 samples, whatever lies lower (see below). With fewer the floor is not judged (`floorWasJudged`), and the check
  of a scan goes by the walls. A level that lies above the floor of the room model by more
  than 5 cm is not judged in the check of a scan either: it can be a bed or a table. A
  position check asks for the floor (`ScanAlignmentRule.needsTheFloor`, verdict
  `insufficientData`, reason `tooFewFloorSamples`) and takes the lowest level for the floor
  wherever it lies. Since build 79 it doesn't pass without it: walls stand upright, so a room
  shifted in height leaves every wall sample on its wall, and the marker that brings the room
  back moves with ARKit's map. The finding is still `floorNotJudged`, but in a check that needs
  the floor its kind is serious (`ScanAlignmentCheck.evaluate`), so the check keeps looking,
  asks for the floor (`.forTheFloor`), and ends as `sawTooLittle`. The drive of 2026-11-02 passed
  a come back on 205 of 245 wall samples in two directions and 19 floor samples
  (`FloorlessPositionCheckTests`).

Task 43 (the owner's room "Huddle", four scans in seven minutes, three called serious and the
fourth small). One wall read 0.23, 0.23, 0.17, and 0.28 of its samples on its walls while the
other walls read 0.62 to 0.95 and the floor agreed within 3 cm. That wall is 2.63 m wide and
holds a door of 1.83 by 2.42 m. On the room model of the last scan the vent finder saw the
surface inside the door 0.11 to 0.21 m behind the wall of the model, and the wall above the
door on it. The check measured the door against the plane of the wall and blamed the wall.
Since then:

- A sample whose ray from the camera meets the plane of its wall inside a door, a window, or
  an opening of the room model that belongs to that wall (its plane within 30 cm of the wall's,
  facing the same way), or within 10 cm of one, is left out: not for the wall and not against
  it (`ScanAlignmentCheck.meetsAnOpening`, `openingMarginMeters`). Without a known viewpoint
  the sample is taken straight onto the plane. The file and the recorder count them per
  direction (`inOpeningCount`, `inOpening=`). A wall that is mostly door keeps few samples
  and is then hardly seen, a small finding, and not judged. A frame that is off is then found
  by the other walls and the floor, as for any wall that was hardly seen.
- Nothing is excused when the directions that fail do not all lie on one axis, or when the
  floor was judged and does not agree. The excuse itself is the one of task 38. Changed with
  task 91 for the check of a scan; the position check keeps it.
- Every direction keeps how much of it lies in front of and behind its walls, and how far
  (`inFrontCount`, `behindCount`, `inFrontMedianMeters`, `behindMedianMeters`, in the
  recorder `front=... behind=...`). The rule does not use them yet. They say whether the
  next wall that reads badly has something in front of it or lets the depth sensor through.
- The version of the rule stays 2. Leaving samples out takes evidence away and adds no reason
  against a stored verdict: the door samples of an older file that agreed lay on the plane of
  their wall, and those that did not agree could only make its verdict worse. A stored file
  is judged from its numbers as before (`ScanFindings.today`).

Task 91 (the bug hunt of 2026-11-24: of the 5 scans the iPad called serious in builds 91 to 96, 4 were
furnished rooms whose own numbers looked fine). Two changes, and the version of the rule stays 2 again:
the rule only got more lenient, and `ruleVersion` goes up only when it gets stricter (a higher number would
send every stored scan back to "could not be checked").

- The check of a scan excuses a wall direction that fails unless the numbers show what a frame that is off
  does (`ScanAlignmentCheck.excusedInTheCheckOfAScan`). In the check of a scan the room model and the samples
  come from one session; what the check is for is RoomPlan's turned room (73 to 80 degrees) and a shift. A
  turn moves every wall off, so no axis keeps a clean wall. A shift along one axis moves both walls of that
  axis off, in opposite directions, or leaves nothing on the one wall that was seen. So it stays serious
  when (A) both walls of one axis were judged and both fail, or a wall that fails has less than a quarter of
  its samples on it, (B) fewer than two axes at least 45 degrees apart have a clean wall (at least one half),
  or the floor was judged and does not agree. Every other wall that fails is a small finding
  (`clutteredWall`). Gone for the check of a scan: "all failing directions on one axis" and "the opposite must
  be judged". The overall share of one half, the overall median of 15 cm, "most upright samples face no
  wall", and two directions 45 degrees apart stay. The position check keeps the rule of tasks 38 and 43
  (`excused`), which compares with the scan.
- The floor is the level at the floor of the room model whenever that level (within `floorBandMeters` to
  either side) has `minimumFloorSampleCount` samples and at least as many as lie under it (review of task 91: a small
  level over a much larger floor is no floor); what lies lower is counted under it
  (`underFloorSampleCount`), never taken for the floor (`ScanAlignmentCheck.floorLevel`). "Nothing real lies
  under the floor" was not true: steps going down, a sunken area, and the reflections of a glossy floor lie
  there. Found on the developer copy (2026-11-24 17:36): 43 samples on steps 0.42 m down were the floor while
  352 lay at the floor of the room model; the floor then disagreed, that alone kept a cluttered wall from
  being excused, and after Continue Anyway every position check at the real floor failed with
  `floorHeightChanged`. Only when fewer than 20 samples lie there does the lowest level count, as before. The
  capture screen has no room model and counts the lowest level as before.
- In a position check the floor stays the lowest level (a frame that rose by the height of a seat would
  otherwise find the seat at the floor), unless the check of the scan itself took the level at the floor of
  the room model over a level of 20 samples or more under it (`floorHasALevelUnderIt` in the file, not
  `underFloorSampleCount`, which also counts stray points): then the level at the floor of the scan is the
  floor whenever it was seen, with at least as many samples as lie under it.
- Stored files: `ScanFindings.today` judges a file with sides again from its shares by the rule of task 91,
  so a room an earlier build called serious for furniture reads as small without a new scan. A file whose
  floor was taken from a level more than 5 cm under the floor of the room model while 20 or more samples lay
  at the floor of the room model (`samplesAtModelFloorCount`) has its floor at the floor of the room model
  (`ScanAlignmentRule.floorOfTheScan`, `ScanAlignmentCheck.floorWasTakenFromALevelUnderIt`), and its floor
  agrees today. A suspect file with no finding today passes.

The 10 logged checks of the bug hunt, as made-up rooms with the same numbers per direction
(`FurnishedRoomScanTests`):

| Check | Before | Task 91 | Why |
|---|---|---|---|
| Build 91, 2026-11-23 01:46 | serious | serious | 124 has 0.12 on it, and 124 and 304 both fail: a shift |
| Build 91, 2026-11-23 01:47 | serious | small | 56 and 326 fail with 0.45 and 0.36, their opposites are clean |
| Developer copy, 2026-11-24 17:36 | serious | small | steps 0.42 m down were the floor; 183 fails with 0.30, 3 is clean |
| Developer copy, 2026-11-25 01:27 | serious | serious | 79 has 296 of 610 (under one half) and its opposite was never seen, so only one axis has a clean wall (rule B); 349 has 69 percent of its samples 3.9 m in front of it. The controller's ruling: keep it serious |
| Developer copy, 2026-11-25 01:44, a bedroom | serious | small | two short angled walls at 0.38 and 0.40, opposites never seen, three clean walls on two axes |
| The 5 that passed (2026-11-19, 2026-11-20, 2026-11-24 twice, 2026-11-25) | aligned | aligned | nothing failed |

What the rule of task 91 no longer catches, in the check of a scan only: a shift along an axis where only
one wall was seen and a quarter or more of what stands in front of that wall lands on it after the shift,
while two other axes are clean. At scan time a shift is not expected (one session).

Task 125 (the owner, 2026-11-27: "please investigate whether we can do things to minimize the scan again
message showing up"). His bedroom "Beide" was called serious by build 101: a bed with pillows and two small
cabinets along the wall that faces 3 degrees, a desk and a sofa along the walls that face 183. Those two
walls had 31 and 48 percent on them, their misses 0.36 and 0.43 m in front of them in the median and about a
tenth behind; the other axis had 55 and 86 percent and the floor agreed within 3 cm. A come back a minute
later in the same room passed. Two changes, and the version of the rule stays 2 again (more lenient only):

- What lies on or in the furniture of the room model, in the check of a fresh scan only. A wall sample that
  misses its wall, lies more than twice the tolerance from the wall's plane, and lies in the box of a piece of
  furniture of the room model (grown by the tolerance to the sides and below, and by 30 cm over its top) is
  left out when that wall direction is judged (`ScanAlignmentRule.leavesOutWhatLiesOnFurniture`,
  `ScanAlignmentCheck.FurnitureBox`, `furnitureHeadroomMeters`). Pillows and a headboard over a bed, what
  stands on a desk, and the inside of a shelf lie in the box, and they counted against the wall behind. In the
  bedroom the median misses of both failing walls lay inside the boxes of that furniture. The stored counts
  keep these samples, as before, and the overall share and median count them too; a direction that fails on
  its stored counts and passes without them is marked `isCluttered`, so the file reads as the check judged it.
  Every position check, the check after a correction, and the settle check of a strong come back correction
  keep build-2's behaviour exactly: they never leave such samples out, so they compare with the stored counts
  of the scan the way they always did. (Review of task 125: leaving them out there too would have let a come
  back shifted 25 cm toward a bed pass, `ScanThingsOnFurnitureTests`.)
- Both walls of one axis that fail. Rule A of task 91 took that for a shift. A shift along an axis puts the
  surface of one of its two walls behind that wall, or leaves nothing on it (the quarter rule), while
  furniture along both walls puts the misses of both in front. So in the check of a scan both walls of an
  axis that fail are excused when each keeps a quarter on it and at most a quarter of its misses lie behind it
  (`WallReading.failsLikeAWallWithThingsInFront`, `largestShareBehindOfAClutteredWall`), and only when
  (review of task 125) it is the only such pair, a clean wall stands on the other axis (at least 60 degrees
  from the pair's, with a tenth of the wall samples, so a bay or the side of a chimney breast is no guard),
  and the samples on the walls show no turn: the walls of the pair and their guards, each wall
  fitted by itself and weighted together by their samples, lean against their walls by more than 2 degrees
  (`turnShows`, `TurnFit`): a turned room model. Weighted together, one wall with books on it can't hide the
  turn of the others, and the walls of the pair, which often agree over too short a stretch to show a lean,
  leave it to the guards. A turn about a place in the
  room with the two walls of the pair seen on opposite sides of it puts the misses of both in front, and only
  that lean tells it from furniture (`ScanAxisExcuseTests`). The pair then holds its axis for rule B. The
  position check keeps the rule of tasks 38 and 43.
- Stored files (review 2 of task 125). A file keeps no samples, so neither the lean nor the furniture that the
  check left out can be read again, and its counts hold the misses on furniture in front. So the check of a scan
  writes what it read and decided with each direction: `turnDegrees`, and `excusedWithTheWallOpposite` (true for
  a pair it excused, false for a pair of that shape it refused). A pair read back from a file is excused only
  where the file says true. A file without the mark (every file written before) never gets the axis excuse, so
  the bedroom's file of build 101 stays as it was; a fresh scan of that shape is small. The fields are optional,
  so older builds read the file as before.
- The line under More counts sides when walls of more than one side couldn't be read well ("Walls on two sides
  couldn't be read well", `ScanRules.clutteredWallsNote`; a side can be more than one wall). The message for a
  serious finding says what Scan Again does: the new scan takes this one's place once it's saved, the old
  "If a new scan is cancelled or fails, this one comes back", and a room with things already placed offers
  Scan as New Room, so what was placed before stays in the old room (the vents tapped during this scan go
  with the new one).

The logged checks of builds 88 to 101, as made-up rooms with the same numbers per direction
(`FurnishedRoomScanTests`):

| Check | Build 101 | Task 125 |
|---|---|---|
| Build 91, 2026-11-23 01:46 | serious | serious (124 has 0.12 on it) |
| Build 91, 2026-11-23 01:47 | small | small |
| Developer copy, 2026-11-24 17:36 | small | small |
| Developer copy, 2026-11-25 01:27 | serious | serious (79 has half its misses 1.9 m behind it, its opposite unseen) |
| Developer copy, 2026-11-25 01:44 | small | small |
| 2026-11-26 21:37 and 2026-11-27 20:08 ("Tester") | small | small |
| 2026-11-27 20:10 ("Beide") | serious | old file: unchanged (serious); fresh scan of that shape: small (3 and 183 cluttered) |
| The 6 that passed (2026-11-19, 2026-11-20, 2026-11-24 twice, 2026-11-25 twice) | aligned | aligned |

Since task 39 every finding has a kind (`ScanFindings` in the package, the one place that
says so). A finding is small only when the walls pass. Small findings: one cluttered wall
direction, a wall direction that was hardly seen, a floor that was found at another height
than the floor of the room model, a floor that was not judged, a room model without a floor.
With small findings only, the scan is used as it is: nothing is asked, placing is open, the
completion screen looks like the one of a scan that is fine, and the findings are plain lines
under "More". The verdict and the reason in the file stay what the check found, and the file
gets `findingKind`. A position check that ends with small findings only passes
(`ScanAlignmentResult.passes`); a floor it saw too little of isn't small there (build 79). Everything else is serious. A file of an earlier version is
judged from its numbers (`ScanFindings.today`), so an older "suspect" for one wall or for the
floor, with walls that pass today, is small today.

In a position check the floor is compared with the height at which the check of the SCAN
found it (`ScanAlignmentRule.floorOfTheScanMeters`, from `floorFoundMeters` of the stored
file), not with the floor of the room model. That is where the depth sensor puts the floor of
this room. A floor that lies further from there than the limit says that the iPad's sense of
height has moved since the scan. That is serious whatever the walls say
(`floorHeightChanged`), and the check fails. The limit is 5 cm after a scan whose floor agreed
with the room model, as it was before task 39, and 20 cm after a scan whose floor did not
agree: two scans of the owner's room read its floor 0.155 m apart, and the shift in height
that was found in the field was 0.46 m. Both numbers are constants
(`positionCheckFloorLimitMeters`, `positionCheckFloorLimitWhereTheFloorReadsBadlyMeters`).

Why the floor is small: on the owner's iPad the depth sensor put the floor of one room 0.20 m
and 0.36 m from the floor of the room model in two scans, while the walls agreed within 2 cm
and the room model agreed with itself (walls of 2.43 m, doors of 2.05 to 2.10 m from its
floor). The floor of that room is glossy wood.

It cannot see:

| Case | Why |
|---|---|
| A frame that is shifted in height only, in the check of a scan | The floor is a small finding there, and walls do not show a shift in height. The room model and the positions of a scan come from one session, so a shift in height between them is not what was seen in the field |
| A frame that is shifted in height only, in a position check, when the scan has no floor that was judged (fewer than 20 samples, or a file of an earlier version with a floor that did not agree) | There is nothing to compare the floor with, so it says nothing |
| The same, by less than the limit: 5 cm after a scan whose floor agreed with the room model, 20 cm after one whose floor did not | The limits |
| In the check of a scan: a room model whose floor lies too low, or a floor that was not seen | A level above the floor of the room model can be furniture, so it is not judged. The position check does judge it |
| A shift along one axis in a room where things in front of one wall land on that wall after the shift, and a quarter of the samples of the wall opposite still lie on a wall | The wall opposite is excused as cluttered. It takes furniture at the depth of the shift in front of one wall and an alcove or a second wall at the depth of the shift behind the other |
| In the check of a scan (task 91): a shift along an axis where only one wall was seen, and a quarter of what stands in front of it lands on it after the shift, while two other axes are clean | The wall is excused as cluttered. At scan time a shift is not expected: the room model and the samples come from one session |
| In the check of a scan (task 91): a frame shifted down by the depth of a level that lies under the floor, with 20 samples of that level at the floor of the room model | The level at the floor of the room model is taken for the floor |
| In a position check after a scan that saw a level under its floor: a frame that rose by the height of something flat that lands at the floor of the scan with 20 samples | That thing is taken for the floor |
| A half turn about the middle of a rectangular room | The room lies on itself, with every wall facing the right way |
| A quarter turn about the middle of a square room (sides within about 10 cm) | Same |
| A shift by the distance between two walls that face the same way (a room with an alcove, a row of pillars) | The samples of one land on the other |
| A shift under 10 cm sideways or under 5 cm in height | The tolerances |
| In the check of a scan (task 125): a turn of 2 degrees or less about a place in the room where the two walls of one axis were seen only on opposite sides of that place, each with a quarter on it, while the other axis has a clean wall | Both walls then have their misses in front and are excused as cluttered. The lean of the walls tells a larger turn apart. 2 degrees moves a point 3 m from the turn by the tolerance |
| In the check of a scan with a room model that is off (task 125): the part of a wall within 30 cm over a piece of furniture of the room model, more than twice the tolerance in front of the wall, when the room model's offset put it inside that furniture's box | It is left out with the pillows and what stands on the furniture when that wall is judged. The rest of the wall and the overall share still show it |
| A turn of less than about 3 degrees about the user in a room of 8 by 6 m | More than half of the samples of every wall stay within 10 cm. At 4 m from the user that is an error of 20 cm |
| Slow drift while the iPad reports that all is well | Nothing starts a check |

Doors, windows, and openings of the room model could break the first two cases: a ray that
the depth sensor follows through an open door must not pass through a wall of the model.
Since task 43 what is seen in a door, a window, or an opening of a wall is left out of the
check of that wall. A ray that passes through a wall of the model elsewhere is not looked at.
That is not built. It would take about a day, it helps only where an open door or an opening
is in view, and it makes a good frame fail wherever RoomPlan left an opening out of the model.

The jump detector is the second line only. It misses a break that falls into the quiet time
after the app changed the frame itself (1 s and 5 frames after a run of the configuration,
0.3 s and 3 frames after the origin was put back), and a break between two camera frames that
the monitor read more than 0.1 s apart. The position check is the first line.

A result that was judged by an older rule is never made better by a new one, but it can be
made worse: `ScanAlignmentCheck.verdictToday(of:)`. The room screen and the export go by the
verdict of today. The room screen says what it is worth whether or not the AR session holds
the room (`ScanRules.olderScanNote`). The export writes both verdicts and both rule versions
(docs/EXPORT-FORMAT.md). A scan that was called aligned by an older rule asks for the position
check once before anything is placed (`ScanRules.needsPositionCheckBeforePlacing`). The stored
file stays as it is.

The position check does not use the fixed rule when the scan has numbers of its own. Its
question is "is the frame still the one of the scan", so it passes with 0.8 times the share
that the scan's own check found and with the median of the scan plus 5 cm
(`ScanAlignmentRule.forThePositionCheck`). It never asks more than the fixed rule and never
less than a quarter: the share is max(0.25, min(0.5, 0.8 times the share of the scan)), the
median limit at least 15 cm. Every wall direction is compared with what the scan found for
that direction (`ScanAlignmentResult.directions`), where the scan has it: one wall of
bookcases does not fail a good frame, and a clean wall is not excused by a cluttered one.

Walls that face each other are two directions and are judged apart, in the check of a scan
too. Counted together, shelves in front of one wall that land on it after a shift make up for
the wall opposite, where nothing agrees any more. A direction is judged when it has at least 4
samples and at least 5 percent of all wall samples: a few chair backs that face like a wall
nobody looked at are no wall. A room with many things that are not in the room
model has a low share in its scan and the same low share in every position check. A frame
that is off has next to none.

Shares are counted by weight. Up to 12000 samples of a scan are kept (about four minutes,
all of them). After that samples are thinned by lot, every kind of surface alike, and each
kept sample stands for the number that were taken (`ScanAlignmentSample.weight`). Samples on upright
surfaces that face no wall of the room model (corners, chair backs, people) are not wall
samples. Only when they are more than half of what stands upright is the scan suspect: then
the room is seen at an angle to its model.

## Putting the frame back (task 110: on for come backs, within tight limits)

Task 110 builds the first version of the AR review "Finding the room again"
(`.superpowers/sdd/2026-09-27-indoor-air-mapper/relocation-rethink.md`, option B1, which Eli approved). After
Apple's saved map found the room, the walls and the floor the depth sensor sees are slid onto the saved room
(`FrameCorrectionEstimator`), so a come back measures and removes what is left of the offset instead of only
passing or failing it.

| When | What happens |
|---|---|
| A come back, after the room was found | The position check samples while the pose settles (task 108, the existing 2 s of `PoseSettling`), and the moment the pose is settled the estimate is made from those samples of the steady run, so it adds no wait. Samples from before the steady run began, or from before the frame changed, are not among them. A check whose pose was settled from its start decides after its shortest time (1.5 s). Since task 118 every look estimates from then on until the check corrects, once per check, in every check of a visit (a come back's, one after an interruption, one in the scan's own session; `FrameVerificationAttempt.estimateTheOffset`, `ComeBackCorrection.correctsTheCheck`, `decidesNow`; `ScanAlignmentGate.verifyFrame`) |
| The estimate is within 30 cm and 5 degrees (`ComeBackCorrection.largestShiftMeters`, `largestTurnDegrees`) | The origin is moved by it (`ARSessionManager.putFrameBack(_:forComeBack:)`, `setWorldOrigin`; since task 114 the marker stays and the keeper expects it where the correction put it, `FrameMarkerKeeper`). The check that follows is its confirmation: the strict rule compared with the scan, on views at least 30 degrees from the views the estimate used when its evidence is weak, on any view when it is strong (task 118, below) |
| The confirmation doesn't pass in 10 s, plus the time restarts gave back (task 114) | Weak evidence only (task 118, below): the correction is taken back and the same check goes on as the check of the frame as it was, with its full time (its 10 s and the 30 s of the longest attempt both count from the take-back, `FrameVerificationAttempt.longestFrom`), and no attempt is used up (`FrameVerificationAttempt.correctionWasTakenBack`) |
| Outside the limits, less than 2 cm and 0.3 degrees, or the settle saw too little | No correction: the existing behavior, the true floor shift included |
| The estimate's own evidence is weak (task 118) | No correction (`weakEvidence`, its size and what the evidence lacked in the line): nothing waits for a confirming view, and the check goes on by its ordinary rule. Task 110's skip of a small correction when the check would pass anyway (`passesWithoutIt`) is gone: with the evidence kept, a correction costs no wait (the alignment audit's M2) |
| The session refuses to move the origin at that moment (the camera stalled) | No correction (`sessionNotReady`); the line and the measures say "applied" only once the origin moved (`ComeBackCorrection.decision(_:afterTheOriginMoved:)`) |
| A new frame began while a check slept (Find the Room, Line Up by Corners) | That check's correction went with the old frame: it is never owed in the new one (`FrameCorrectionLedger.generation`, `takeFrameCorrectionBack(_:madeInGeneration:)`). No check starts by itself while Find the Room reads the map |
| A correction was confirmed | The true floor shift is 0 for the visit (`TrueFloorShift.shift(after:inForce:frameWasCorrected:)`): the height was corrected from the floor itself, so nothing is shifted on top |
| Not a come back (an interruption during a visit, a scan) | Nothing changes. The correction after a failing check (0.75 m, 20 degrees) stays off (`FrameCorrectionFeature.isOnByDefault`, `-putFrameBack` for a debug self test) |

Every come back check writes one line: `come back correction: applied shift=0.031 m (x=-0.020 y=0.012 z=0.021)
turn=0.60 degrees wallSamples=412 residual=0.012 m settleSamples=930`, or `come back correction: none
reason=outsideTheLimits shift=0.410 m ...` (or `weakEvidence`, `sessionNotReady`), then `come back correction confirmed` or `come back correction taken
back`, and when placing opens `come back measures: placingOpened=8.4 s found=true foundAfter=5.0 s
correction=... corners=notOffered`. Those lines say for the first time how far off Apple's map really is.

Debug builds switch the come back correction off with `-noComeBackCorrection`, to compare.

The height goes to the floor as the scan's own check found it (`ScanAlignmentRule.floorOfTheScan`), not to the
floor of the room model: everything placed at the scan sits on that floor (task 110; on a glossy floor the two are
up to 0.36 m apart).

### The four faults of review 5, fixed in task 110

| Fault | Fix | Test |
|---|---|---|
| 1. A correction was not always taken back: the take-back went through the guard of the correction, so with the camera off, the screen locked or a configuration run it did nothing, and the next check judged the corrected frame by the ordinary rule | A refused take-back is owed (`FrameCorrectionLedger`). While it is owed no position check runs, and the monitor takes it back as soon as the camera runs and the frame is `unverified` again (since task 114 the keeper holds the corrected origin from the move on, and the take-back goes from what the marker reads then to what it read the moment before the correction, so it still lands on the frame before; a lost frame waits for the session instead of dropping it). A new visit starts with nothing owed | `FrameCorrectionFaultTests` |
| 2. A take-back refused at the time limit was still called `correctionTakenBack` | It is `correctionStillToTakeBack` (`FrameVerificationOutcome.afterTheTakeBack`). It counts as an attempt, starts no quiet check and no automatic check | same |
| 3. The views that didn't count after a correction were every view since the attempt began | Only the views of the samples the estimate rested on (`FrameCorrection.usedSampleIndices`), kept in step with the samples, so a view whose samples were dropped is no view of the estimate. The come back names the views of its settle | same |
| 4. The strict rule after a correction asked 80 percent within 5 cm of every room | It is compared with the scan's own check, as the position check is (`ScanAlignmentRule.afterACorrection(after:)`): 0.8 times the scan's share (at most 0.8, at least a quarter, per direction where the scan has one), the median at most the scan's and 2 cm. The estimate asks the same of its fit (`FrameCorrectionConstants.requiredShare`) | `FrameCorrectionEstimatorTests` |

How the correction itself is worked out and moved is as it was: what goes into `setWorldOrigin` comes from
`WorldOriginChange` and `FrameMarkerKeeper`, for the correction, for taking it back, and for the monitor. Since task
114 the marker stays where it is for the whole visit (see "The correction and the marker keeper" below). Samples are taken only from camera frames captured after the app
last moved the world origin (`isFromAfterTheLastOriginChange`). Other limits of the estimate
(`FrameCorrectionConstants`): at least 40 wall samples, walls of two directions, the floor from at least 20 level
samples and by 20 cm at most, samples on furniture of the room model left out.

### The correction and the marker keeper (task 114)

Found on the owner's iPad with build 99: the come back correction moved the origin by 0.111 m and -0.94 degrees,
ARKit then lined its frame up with the saved map again by itself (a camera jump of 0.155 m: what an origin the app set
looks like when ARKit drops it), the keeper put the origin back by 0.110 m, the position check started over three
times, and after 10 s the correction was taken back by moving the origin by its inverse. Placing opened after 16.5 s.
Before task 114 a correction removed the marker and set a new one on the moved origin 0.2 s later, and the take-back
moved by the inverse of the correction: right only when nothing else moved the origin in between. Had the take-back
come between ARKit's move and the keeper's, the frame would have ended 0.11 m off the other way.

| Moment | What the keeper does (`FrameMarkerKeeper`) |
|---|---|
| A new marker (end of a scan, the corners), a new visit | Expects the marker on the origin, as before |
| A correction is applied | The marker stays; the keeper expects it where the correction put it, from the move on, so it never puts the origin back over the correction. When ARKit drops the corrected origin, the keeper puts the corrected one back |
| The correction is confirmed | Stays expected for the rest of the visit |
| The correction is taken back | The origin moves from what the marker reads now to what it read the moment before the correction: exactly the frame before, whatever ARKit or the keeper did meanwhile. Without a reading (tracking not normal) the keeper's own numbers stand in, which is the inverse of the correction |
| The check of a correction starts over because the frame changed | A restart that throws away the confirmation's new evidence gives back only the time that evidence covered, from its first sample with a new view to the restart, at most 10 s in all (`FrameVerificationAttempt`, review should-fix 2), and the confirmation then needs 1.5 s of samples since the restart before it can pass (second review). The correction's own move of the origin is no restart any more. The "starts over" line says what was given back, and the take-back line how long the confirmation ran since the correction and how much of that restarts gave back |
| A camera frame from up to 0.2 s after the app moved the origin (a correction, a take-back, the self test's shift, the keeper's own put-back) | Not read by the keeper (`FrameMarkerKeeper.look`) and not sampled by the checks (`DepthSampler`), one rule for both (`AppOriginMove`): the pose was measured to show a new origin in the next frame, and 0.2 s is a margin on that; a frame of before would make the keeper move the origin a second time (review must-fix 1) or put a sample under the wrong stamp. A correction, take-back or shift in that window goes from the keeper's own numbers, which are exact right after an app move |
| The keeper puts the origin back while a correction is in force | One recorder line gives how far the marker read from where it was before the correction and from where the correction put it, and names the nearer case ("so ARKit dropped the corrected origin" or "so the map moved") |

How long a come back's check can take, at worst: the correction comes once the pose has settled (at most about 12 s
into the check), its confirmation ends at most 20 s after it (10 s plus at most 10 s given back for evidence that was
thrown away) and never later than 30 s into the check (the longest attempt), and after a take-back the check of the
frame as it was has its full 30 s. That is about 60 s against about 52 s before task 114, and only when the frame
keeps changing under the confirmation. In the build 99 sequence
the restarts give back 2.5 and 1.5 s: a correction that could not be confirmed would be taken back at 57.9 s instead
of 54.0 s (placing about 4 s later than build 99's 16.5 s); one that is confirmed on the views after the restarts
opens placing sooner than build 99 did.

The two corners and the true floor shift don't fight the keeper: the corners move the origin while the session has no
marker and set the marker on the lined-up origin afterwards, so a fresh keeper holds it; the true floor shift moves
only what is drawn, and the keeper's put-back returns the frame the check measured the floor in.
Tests: `FrameMarkerKeeperTests`, with the sequence of the build 99 log.

### Strong corrections are kept (task 118)

Found on the owner's iPad with build 100: a come back measured the saved map 7.7 cm off from 195 wall samples with a
median residual of 8 mm, but the person stood fairly still, so the view 30 degrees away that the confirmation needed
never came. The correction was taken back after 10.1 s, and the ordinary check (median up to 15 cm) passed the frame
as it was, so placing opened with the room 7.7 cm off. Build 99 took back an 11.1 cm correction the same way.

The view 30 degrees away guards against an estimate fitted to something that only looks like the walls. When the
correction's own evidence is strong, that risk is small and the price of the guard is large, so the evidence decides
(`ComeBackCorrection.evidence(of:settleSamples:geometry:scan:)`, in the package):

| Strong evidence needs all of | Why that number (from the sensor and geometry, not from any room) |
|---|---|
| A median residual of at most 1.5 cm (`strongResidualMeters`) | The depth sensor reads a wall 1 to 4 m away to about 1 cm and RoomPlan places a flat wall to about 1 cm: together about 1.4 cm, whose median distance is about 0.95 cm. A fit that followed furniture, the wrong wall or a bent map leaves several centimeters. 1.5 cm is half again a right fit's median, under a third of the strict check's 5 cm |
| At least 150 matched wall samples (`strongWallSamples`), and at least 40 on each of two directions of walls (`strongSamplesPerDirection`, `FrameCorrection.wallSamplesPerDirection`) | Each direction on the floor plan is held by as many samples as the whole estimate needs. 40 samples with 1.4 cm of noise put a direction's shift to about 2 mm, and to about 7 mm even if only one in ten were independent (samples of one camera frame share its error) |
| Every sample of the settle (walls and floor), moved by the correction, passes the rule a confirmation would ask (`ScanAlignmentRule.afterACorrection(after:)`) | The correction's own evidence agrees with the corrected frame as a confirmation would demand |
| Third review (the simpler rule): along every floor-plan axis the correction moves by more than 3 cm, BOTH opposite walls of the axis are seen (40 samples each, door, window and opening samples left out) and each wall's median lies on it after the fit within 1.5 cm, so the two agree on the shift (`ComeBackCorrection.unheldAxes`, `FacingSupport.medianAfter`) | A flat thing the model doesn't have (a bookcase, wardrobe, whiteboard or curtain) in front of one wall fits as well as the wall, and so does a recess, a bay or a glass wall the model drew flat behind it. One wall alone is never proof; the wall opposite pins the shift. Anything less is weak: not applied, and the person is asked to look at the missing wall |

| Moment | Strong evidence | Weak evidence |
|---|---|---|
| A room whose scan frame was measured at the end of its scan (`scanFrameMeasured` strong or within 2 cm): any check of a visit, every look once the pose has settled (the alignment audit's M1 to M3) | The estimate is applied (once per check) and kept: every view counts for its check, the person's own included | Not applied: nothing waits for a confirming view (the flow audit's M1); the check goes on by its ordinary rule and the recorder says `none reason=weakEvidence` with the size and what the evidence lacked |
| A room whose scan frame was not measured (every room scanned before task 118, and weak or missing measurements; review M2) | Build 100's decision rules with task 118's estimator: one correction, once the check has 1.5 s of samples (at the settle, or after a restart), in a come back's checks before the first pass, a small one skipped when the check passes without it, kept only after a view 30 degrees away, else taken back after 10 s; never a correction in the scan's own session (review S4). Rescanning such a room gives it the rule above | same |
| The check after it | Passes by the strict rule on the next samples, 1.5 s after the correction at the soonest (and after the pose settled again, about 2 s: builds 99 and 100 would have opened placing about 2 s after the settle instead of 16.5 and 25.7 s) | |
| A wall clearly votes against it (`ComeBackCorrection.vote`, `CorrectionVote`): its median lies more than 2 cm behind it in the corrected frame and on it before, or 40 of its samples (or a quarter of them) lie more than 5 cm behind it in the corrected frame and on it before (the real wall above or beside furniture the fit took for it) | Taken back at once (the take-back lands on the frame before, task 114) | |
| 10 s (plus what restarts gave back) or the longest attempt without a pass by the strict rule | Kept only when the samples vote for it (review S1): then the check goes on as the check of the corrected frame by the ordinary rule, with its full time, as after a take-back (`strongCorrectionGoesOnPastItsTime`); otherwise taken back, and the frame as it was is judged by the ordinary rule | |
| The frame as it is would pass by the ordinary rule | Not while the session refused a strong correction within the limits (tried again next look; review S3: an estimate over 30 cm never holds anything back), nor, after a strong correction of more than 3 cm was taken back, while the samples since clearly vote for it (review S2: a check that can't tell the two frames apart passes as build 100's did) | Passes as before; the check is logged as measured weakly |

What every check and every scan now records, and the other fixes of the two audits of 2026-11-27
(`audit-placement-alignment.md`, `audit-placement-flow.md`):

| What | Where |
|---|---|
| The end of every scan measures the scan's own depth samples (the frame every raycast of the scan is in) against the room model it saved and logs the full result (`scan frame against the room model: ...`). When that measurement is strong and the two disagree, the offset (sideways and turn; the height is reconciled by `floorOfTheScan` already) is kept in `scan-alignment.json` as `scanFrameOffset`, and every later check and correction of the room lines up with the model moved into the scan's frame (`RoomGeometry.inTheFrameOfTheScan`). So a kept correction never moves raycast-placed things (the CO2 spot, tapped vents, samplers) by the model's own offset. Task 133: the camera screens draw and decide from that same moved model (rule 12); before, they used the model's own numbers, so in such a room the green and the guide lay off the real room by the offset. How the measurement came out is always kept (`scanFrameMeasured`: strong, withinTwoCentimeters, weak, notMeasured; review M2), and an offset beyond 30 cm or 5 degrees is not believed (notMeasured, review m3). Rooms scanned before task 118 have neither and keep build 100's rule (above) until they are scanned again | alignment audit M4; `ScanFrameOffset`, `ScanFlowModel.measureTheScanFrame`, `ScanAlignmentGate.verifyFrame` |
| Every check logs what it measured at its end: the full transform (turn and its standard error, the shift at the origin, the middle of the samples and the shift there, the residual, the samples per direction, facings left out), or `unmeasured (reason)`, and the signed median distance per wall facing (`position check estimate: ...`) | alignment audit M1, m4; `FrameEstimateLines` |
| The turn's standard error comes from the fit's own scatter; a turn known worse than 0.15 degrees (1 cm at 4 m, the sensor's noise) is left out and only the shift applied (`FrameCorrection.turnLeftOut`) | S3; `FrameCorrectionConstants.largestTurnErrorDegrees` |
| Samples well in front of their wall after the fit (more than 10 cm into the room) are taken for furniture along it and left out, as long as most of the wall is on it; a facing that still disagrees is left out only when its opposite wall isn't in view, and with both walls of an axis in view and one of them off, the estimate cannot tell (review M1) | S4; `FrameCorrection.samplesInFrontLeftOut` |
| Each position placed with the camera after a check, and the CO2 sensor's place, keep how the frame was lined up (`frameAlignment`: appliedAndKept, appliedAndTakenBack or none, the size measured, the residual, the evidence, the reason), in `annotations.json`, `co2-sessions.json` and the export; the README says how well later visits line up and names `scanFrameOffset`. A correction kept earlier in the visit stays the record while it is in force (review m2) | flow audit M2; `FrameAlignmentRecord`, `ARSessionManager.frameWasLinedUp`, `AnnotationEditor.setFrameAlignment` |
| The floor shift of a visit is the median of what its passed checks found, from 1.5 cm (one look reads the floor to about 2 cm); readings start over when a correction is kept | S6; `FloorReadings` |
| The corner view (Eli's usual one) in a measured room: when the estimate is weak only because an axis it moves along by more than 3 cm rests on one wall, the check asks once, in its line, "Look at the wall behind you for a moment so the iPad can line the room up" (behind you, on your left, on your right, in front of you, or across the room, from the way the camera looks), keeps estimating, and applies the estimate as usual once it is strong. A pass of the frame as it is waits up to 6 s for that wall, then the check carries on as before (`askForTheOtherWall`, `askForTheOtherWallSeconds`, `AppMessage.annotateLookAtTheOtherWall`, information) | the coordinator's follow-up |
| The room counts as found once ARKit has held the match for 0.5 s without a camera jump (build 99 jumped twice in 52 ms as it lined up with its map) | S7; `RoomMatchSettling` |

The estimate, its evidence and the vote run off the main thread (review m5; about 31 ms a look for 1,200 samples in a test build on the Mac, see the task 118 report).

Second review of task 118 (`task-118-review2.md`), with the coordinator's decisions:

| What | Now |
|---|---|
| (Replaced by the third review's rule below.) The building can fake "seen behind" (a window set back in its wall, blinds in it, a door back in its frame, glass, an alcove the model flattened) | Samples in a door, a window or an opening of the model are left out of the fit and of every count, as the scan's own check does. "Behind" counts only for a wall that moved as a whole (under a quarter of its samples on or in front of it before). An axis with 40 or more samples more than 5 cm behind the fitted wall is not held: the fit sits on something in front of the wall (a bookcase 10 cm deep over a wall that is really 20 cm off) |
| A pass after a wait | The check reports a pass with the stamp its samples were taken in; after the vote's wait and the estimate's it looks again when the frame changed; the end-of-check estimate is logged after the check has ended |
| The vote | A sample votes only when it lies behind its wall in one frame and on it in the other; furniture in front of a wall in both frames (a radiator, shelves) is no vote. Grouped per facing within 15 degrees |
| The ask | Goes through the steady line (`PositionCheckLine`, task 120). Its direction is worked out again on every look; once the camera looks within 45 degrees of the wall asked for, the line is "Hold the iPad on this wall for a moment". When both axes rest on one wall each, the second wall is asked for after the first, with 6 s of its own. At most once per visit. A room scanned before task 118 marks its one estimate done only after it was used |

Third review of task 118 (`task-118-review3.md`), the coordinator's simpler rule, which replaces the "seen behind its
place" proof of the first two reviews:

| What | Now |
|---|---|
| Strong | Only with both opposite walls of every axis the correction moves along by more than 3 cm, 40 samples each, and each wall's median on it after the fit within 1.5 cm. "Held from behind" and its 40-sample guard are gone |
| The vote | Each wall (a facing, within 15 degrees, 40 samples) votes by its median: against when its median lies more than 2 cm behind it in the corrected frame and on it (within 1.5 cm) in the frame before; for the other way round. A noise tail or a model a centimeter or two off never takes a correction back |
| The ask | Shows at once, also over the steady line's hold, and leaves at once; its 6 s count from then; only a new direction within it waits for the hold. Only for a wall the depth sensor can reach from the camera (5 m); a wall out of reach is not asked for and nothing is applied |
| Openings | Out of the estimator's match list, so wall samples beside a door or a window are matched to their wall; only what meets the opening and its 10 cm margin is left out |
| Rooms scanned before task 118 | They follow build 100's decision rules (one estimate at the settle in a come back's check before the first pass, a small correction skipped when the check passes without it, kept only after a view 30 degrees away), with task 118's estimator (the per-facing median fit, openings left out, the opposite-pair rule). Their one estimate waits for the check's 1.5 s of samples, also after a restart, so a single look never spends it |

Left for later, on purpose: holding the visit's correction in the app as one transform instead of in ARKit's origin
(S1), estimating again all the time while placing (S2), saving the map again after a tightly measured visit (S5), and
several anchors (M5). M5's lower keeper triggers wait for the several anchors: with one anchor a lower trigger would make
the room follow that anchor's local refinements more often, the fault M5 describes, and every put-back blanks the
drawing for a quarter second (the flow audit's m11).

The vote (since the third and fourth reviews): every wall sample is put in both frames and measured from the nearest
wall of the room model that faces its way (furniture, doors, windows and openings left out, the opening test along the
camera's ray). Each wall (a facing within 15 degrees, at least 40 samples) votes as a whole: against when its median lies
more than 2 cm behind it in the corrected frame and on it (1.5 cm) in the frame before, or when 40 of its samples, or a
quarter of them, lie more than 5 cm behind it in the corrected frame and on it before; for the other way round by its
median. Furniture in front of a wall in both frames, a noise tail, or a model a centimeter or two off is no vote. A wall
along the correction can't tell the frames apart.

Known limit (fourth review S1): a wardrobe or bookcase over the whole of one wall in view, facing a recess of the same
depth (within about 3 cm) that the model drew flat on the opposite wall, fits as a shift of that depth: both walls'
medians land on their walls, and nothing in view tells it from a real offset. Where any of the real wall shows above or
beside the furniture, its samples lie well behind the fitted wall and refuse it (`FacingSupport.behindAfter`, 40 samples
or a quarter of the wall); only the case where none shows remains. The test
`testKnownLimitAWardrobeOverAWholeWallFacingARecessOfTheSameDepth` records it.

Fourth review, the last fixes: where the wall on the other side is missing from the room model or beyond the sensor's
5 m, nothing is asked, nothing applied, nothing waits, and the recorder says why once per check (`position check asks for
no wall, so nothing is applied: ...`: no wall that way in the room model, the nearest wall that way beyond 5 m, or both
walls of that way in view and disagreeing), so a log tells it apart from a person who didn't turn. A wall with the room on
both sides of it (an L's inner corner, a partition) counts in the reach test. At most two asks per visit; the second shows
at once with its full 6 s, and the ask stays on the line until the look's estimate has decided whether another follows,
so it never flickers between two asks.

Recorder lines: `come back correction: applied ... settleSamples=412 evidence=strong (residual 0.008 m, 195 wall
samples, 106 and 89 per direction, the settle samples agree in the corrected frame)` or `evidence=weak (residual
0.021 m over 0.015 m)`; then `come back correction kept on its own evidence: the samples since it lie closer to the
corrected frame (48 of 48 that tell the two apart, 196 on a wall)`, or `come back correction taken back: the samples
since it lie closer to the frame before (...), so its evidence was wrong`, or for weak evidence `come back correction: none reason=weakEvidence shift=... evidence=weak (residual 0.021 m over 0.015 m)`, or `come back correction stays: its evidence is strong and nothing in the 10.0 s since disagreed; ...`,
or `come back correction taken back: the check ended failed before it was confirmed`, and `position check holds back
a pass of the frame as it was: ...` when the guard holds. The generations, owed take-backs, the marker keeper, the
0.2 s after the app's own move and the 30 s longest attempt are unchanged. Tests: `StrongComeBackCorrectionTests`,
with the build 99 and build 100 visits replayed in a made-up room.

## Lining the room up by two corners (task 110, the second deliberate reset)

When Apple's saved map hasn't found the room 15 s after a come back started, the camera screen adds one quiet line
with a button: "Can't find the room yet? Tap two of its corners to line it up." and "Line Up by Corners"
(`CornerLineUpTexts`). While ARKit looks for the room in its map, tracking stays "relocalizing" (field logs), and
nothing can be measured or placed then, so the taps need a session of their own:

1. Only after the person taps Line Up by Corners, `ARSessionManager.beginLineUpByCorners` runs the session with
   the intent `lineUpByCorners`: a new annotation configuration WITHOUT the saved map, `.resetTracking` and
   `.removeExistingAnchors`, never a pause, with a recorder line that gives the reason. This is the second place,
   next to the come back, where the session is reset on purpose (the coordinator's ruling of 2026-11-25: a reset
   the person starts, that works like `beginComeBack`, fits rule 2). The visit stays a come back (positions placed
   say `placedAfterRelocalization: true`, the map is never saved).
2. Tracking is normal within about a second. The screen says "Tap a corner of the room, right where two walls meet
   the floor." and then asks for a second corner as far from the first as possible. Each tap is a raycast at the
   tapped point and a horizontal raycast there for the live floor (`RaycastService.cornerTap`, a `CornerTap` that
   can never be stored as a position). Depth samples of the walls are taken meanwhile, in the same numbers.
   Task 141: VoiceOver and Switch Control get the same tap as the camera's action "Mark the Corner at the Center"
   (`tapCorner` at the middle of the full screen), with the "+" shown while they run.
3. `CornerLineUp.lineUp` matches the two taps to corners of the saved room (`RoomCorners.floorCorners`, where the
   floor lines of two walls at least 45 degrees apart cross). A pair of saved corners fits when its distance is
   within 10 cm and 2 percent of the distance of the taps; taps less than 1 m apart are refused. Every pair that
   fits, in both orders, gives a turn about the vertical and a shift; the live wall samples decide between them (the
   share that lands on a wall, door, window, opening or side of furniture of the room model within 10 cm). The best
   must have at least 30 percent and lead the next different match by 10 points: an empty rectangular room fits
   itself turned half way round, and the app then says so instead of picking one. The height comes from the live
   floor and the floor of the scan's check.
4. The origin is moved with `setWorldOrigin` (`WorldOriginChange.applying`), the marker is set on it from a camera
   frame after the change, and from there it is a come back whose room was found: the origin onto the marker, 15
   stable readings, `unverified`, and the usual position check before anything can be placed.
5. A check that fails says so calmly: "The room didn't line up. Tap two corners again, or find the room by looking
   around." with Tap Corners Again and Find the Room. Find the Room starts the same visit from the saved map once
   more (`RoomSessionController.beginComeBack(projectID:roomID:again:)`): the camera view that shows stays, the visit
   keeps its measures. Find the Room shows also while the room is being lined up, so a person whose iPad stays
   unsure where it is is never stuck there. While Find the Room reads the saved map, the corner banner stays (its
   taps and buttons do nothing), the offer of the corners doesn't show, and Line Up by Corners can't start
   (`CornerLineUpTexts.isOffered(...mapIsBeingRead:)`, `mayStartTheCorners`), so the corners' run never starts
   under the map's. While the check after the corners runs, the screen shows its usual line ("Checking the walls",
   or what it needs), not the corners' line, and a later check that passes (Try Again, or one that starts by itself)
   ends the corners too.

The vent finder, the camera view and the recorder go on through the run as they do after a come back: the same
session, the same view, `AppLifeRecorder` as the delegate. The recorder has `corner line up: lined up corners=0,1
tapsApart=5.01 m share=0.97 next=0.62 wallSamples=240 turn=70.0 degrees` or `corner line up: refused
reason=noCornersFit ...`; when the room is set it has `corner line up: the room is set from the corners after 4.2 s
since Line Up by Corners, 31.5 s since the come back began ...` in place of `come back: ROOM FOUND`, and the self test
`comeBack set by corners afterSeconds=4.2 sinceComeBackSeconds=31.5` (`ComeBackRecordLines`). A session that refuses
to move the origin after good taps asks for a look at the walls (`CornerLineUp.refusalWhenTheSessionIsNotReady`); a
room model that can't be read has its own line (`roomModelUnreadable`); "too few corners" shows Open Review in 3D
beside Find the Room, since its line names it. Not measured on an iPad yet: how well people tap corners, and how often a room is too
symmetric (CornerLineUpTests has the made-up rooms: lined up, swapped order, the other wall of the same length, a
mirrored room, a distance that fits nothing, an empty rectangle).

## During a capture

Before the capture (task b109): iPadOS's questions come before the room's session starts. The camera question, then,
the first time only, the location question ("When In Use"; the room's location is taken once per scan,
`RoomLocationRecorder`). `ScanFlowModel.start()` waits for the person's answer to that question (at most 30 seconds),
because a system question makes the app inactive, and an inactive app interrupts a running session. It never waits
for the location itself: the iPad listens on its own for up to 15 seconds and saves the fix with the room. Launches
nobody answers questions in take no location and never ask (`RoomLocationSwitch`, fix round 1): the UI tests' stores,
the iPad drive (`-ipadDrive`), the device self test (`-deviceSelfTest`) and `-roomLocationOff`. The fix is saved in
one step of the store (`ProjectStoring.updateRoom`), as are the scan's reset and its completion, so none of them can
undo another.

What can be known during a capture is said during the capture (`ScanCaptureAdvice` in the
package, `ScanFlowModel.captureWarning(at:)` and `finishHint(at:)`): tracking that is lost or
poor for longer than 1.5 seconds, and after 8 seconds what the samples have not covered yet
(walls, walls on a second side, the floor). Only a place that is lost is shown in the look of
a warning during a capture. Every other hint is a plain line. "Finish Room" is disabled only for at most 10 seconds
(`ScanCaptureAdvice.longestFinishLockSeconds`) while the iPad has lost its place or is still getting ready. Task 109
(Eli: "please remove the keep scanning timer"): there is no minimum time and no countdown any more (until build 98
"Finish Room" stayed off for the first 12 seconds with "Keep scanning: 11 s"). What protects a scan that is too short
is what it saw: the hint "Still missing: the walls, the floor." and the question below. A tap on "Finish Room" in the
first 8 seconds, before the hints start, counts what was not seen too (`ScanCaptureAdvice.problems(...,
whenFinishing: true)`), so it asks about the walls and the floor as a later tap would. The check after the scan still
catches a model that came out turned. The look up reminder and the hint for the saved map keep their own time of 12
seconds into the scan (`ScanLookUpReminder.earliestSeconds`, `WorldMapCaptureHint.earliestSeconds`). The completion screen must never be the
first place where the user hears about a problem that was visible during the scan.

"Finish Room" is never off for something that was hardly seen. A tap on it asks then, with
both choices: "The floor was hardly seen. Point the iPad at the floor for a moment, or finish
anyway." with "Keep Scanning" and "Finish Anyway" (`ScanCaptureAdvice.finishQuestion`). The
floor counts as seen from 20 samples on, the number the check of the scan asks for. The count
comes from one function for both (`ScanAlignmentCheck.floorLevel`). During a capture there is
no room model yet, so a table that was seen well while the floor was not counts as the floor
on the capture screen. The check of the scan finds that out and does not judge the floor.

The recording has a line "capture warning" for the first state of every capture, also when
it is "none", and for every change, a line "capture ended" with what was seen and what was
missing, and the question of "Finish Room" with its answer (`ScanCaptureRecord`).

When the position is not confirmed at the end of a scan, the completion screen offers "Check
Position" first and "Scan Again" last (`ScanRules.completionActions`). The scan itself is saved.

From Finish to the completion screen (task 91):

- The vent search rests (`HVACDetectionPipeline.pauseForProcessing`, `HVACFrameDecision.skipPaused`): it keeps
  its candidates and reads no frame until the completion screen shows. In two developer self tests that
  tapped Finish while the vent model still loaded, the camera stopped 1.3 to 2.3 s after Finish
  (`FRAMES STALLED`), and the scan could not be checked. The people check's model is another helper's (it is
  not loaded while a camera screen runs).
- When the place was held all through the capture, under one frame (`ScanFlowModel.watchFrameDuringCapture`,
  `FrameStamp`), and is lost only after Finish, the check of the scan runs on the samples of the capture
  (`ScanRules.samplesForTheCheckOfTheScan`, `captureOnly`): they were taken in the frame of the capture, with the
  room model of the same session. Whether the session is still in that frame is the separate question of the
  position check. Before, every sample of the capture was thrown away ("lost its place in the room at the
  end"). A check that runs later (`prepareForPlacement`) samples for `ScanRules.delayedCheckSeconds` (3 s) at the
  pace of a position check, never one frame, and stays due when the frame changes meanwhile.
- The wait for the processed room (`RoomProcessingWatchdog`, 90 s) counts only while the app is active: leaving
  the app pauses it, coming back starts a fresh one. RoomPlan can't work out the room in the background.

A short moment the app is inactive during a capture (task 83) counts only when the camera stopped. Since
task 91 the newest frame is read once more when the app is active again (`CameraLiveness.framesKeptComing`):
the poll runs every 0.5 s during a capture, so a moment under about 0.7 s had no poll inside it. A moment
under 0.2 s still counted as an interruption: a frame from just after the app went inactive can be one the
camera took before it stopped. Since task 100 (audit SCAN-3) a frame read only when the app is active again, a frame
from after the margin or a newest frame as young as a running camera's (0.1 s at most, about 0.05 s measured),
starts a watch of the frames for a second (`CameraLiveness.verdictWhenActiveAgain`, `verdictWhileWatching`); a frame
already older than 0.25 s at the return counts at once (review 2). The monitor is woken at once and reads the newest
frame on every pass then (every 15 ms); two looks more than 0.17 s apart (a held-up main thread) count the moment as
an interruption, since such a gap could hide a stop and a restart. The watch ends with the capture: Finish, or
RoomPlan ending the capture by itself, gives it one last look before RoomPlan stops (`endInactiveMomentWatch`), and
running the annotation configuration and a come back do too. A newest frame older than 0.25 s during the watch means
the camera stopped in the moment, and the moment counts as an interruption then; frames that keep coming mean it
kept running. The recording names the rule that decided, with the gap between looks and the newest picture's age.
Why this is safe: a camera that stopped can't deliver a new frame before its stall shows (the first frame after a
run of the session came 0.42 s after it), so no frame from after a possible change of the world's origin is read as
one of the same capture. A new inactive moment during the watch counts the one before as an interruption. Not
measured on an iPad: how soon iPadOS restarts a camera it stopped for a moment shorter than 0.2 s. The 0.42 s is the
run of a session; if a camera ever restarts within 0.25 s of stopping, such a moment would be missed
(DEVICE-TEST-CHECKLIST).

Task 129: the measured points of level surfaces (`level-points.json`, docs/EXPORT-FORMAT.md) are copied out of the
mesh anchors of `currentFrameWhileRunning` on the main actor, at two moments: right after the scan is saved (after the
capture view was let go and the annotation configuration ran again) and when the camera screen of the scan's session
closes, before the session ends (`LevelPointsRecorder`). The points are worked out and written in the background; the
session is never run, paused or changed for them. Only the session of the scan, with its place held, writes them;
a come back never does. Reviews 1 and 2 of task 129: nor does the scan's own session once its numbers are no longer
the scan's: with a correction applied or in force, a true floor shift (`trueFloorShiftMeters` not 0), or a position
check that passed since the scan and found the floor more than 1.5 cm or the walls 2 cm or 0.3 degrees off, or didn't
judge the floor, or couldn't tell, the turn included (review 3: an estimate with the turn left out, or from the fit
with the turn held at 0, `FrameCorrectionEstimator.estimateSayingTheTurn`; review 4: or a free fit whose turn error
is unknown or over 0.15 degrees, also when it said "not needed") (`ARSessionManager.passedChecksSinceTheScan`, `PassedChecksSinceTheScan`, cleared
where `hasPassedPositionCheck` is; the gate hands in the estimate of each pass the session counted, once it is worked
out, and until then the check counts as moved). The recorder line says `frameMovedSinceTheScan` with `floorChange=`, `checkShift=` and
`checkTurn=`. A check that found nothing moved (after the screen locked, Control Center) keeps the take. The marker putting the origin back after a run of the session keeps
the scan's frame and doesn't count. The points are the session's raw numbers, the scan's frame, like every position
taken with the camera; the takes of a room are written one after another (`LevelPointsWriter`), and only a new scan of
the same room (`scansBegun(of:)`), not a come back nor a scan of another room, makes a take belong to no scan on disk. RoomPlan's own configuration has no mesh (task 10: no mesh anchors until the annotation
configuration runs), so the first take holds only the seconds after the capture. These points are for offline checks
of the furniture boxes. They never feed a check of the scan or of the position (rule 8b).

## What to show the user

One rule for every message of the app (task 39): a message looks like a warning (a color, a
warning sign, a box, a word like "warning") only when the user has to DO something now, and
it then says what. `MessageKind` in the package has the three kinds, and `AppMessage` lists
every message that the package makes with its kind. A new message without a kind does not
compile.

| Kind | When | Look |
|---|---|---|
| must act | nothing can go on without the user: no camera permission, the storage cannot be written, the place of the iPad is lost and placing is closed, an export that failed | stays a warning |
| should know before going on | going on is fine, and the user would want to know: a serious finding of the scan check, a scan that could not be checked | one line in the normal text color where the user decides. No box, no sign |
| for information | everything else | a plain line, under "More" or "Details", or on the first view where the user acts on it |

A message that is quiet on the screen is still written to the recording and to the files.

Calm does not mean that a screen says two things. The scan completion screen has the green
check mark only for a scan that is fine or has small findings only. A serious finding has a
neutral sign in grey (an arrow in a circle); a scan that could not be checked has the
information sign in grey (`ScanCompletionSign`, `ScanCompletionScreen`). Design batch B: every
saved scan is titled "Room Scanned" (since task b85 with the vents found listed under it, no "Looking for vents"
line), the big
"Place Samplers and Vents" (when going on is the main button) and a plain "Later"; the other
notices fold under "N notes". The line that invited to place now is gone: the button says it.
The words "rescan" and "Scan Again" are on a first view only for "must act" and for a serious
finding of the scan check.

| State | Meaning | What the screen should do |
|---|---|---|
| `worldFrameState == .held` and `isPlacementAllowed` | Positions are in the frame of the scan | Allow placing |
| `worldFrameState == .restoring` | The frame is being verified (after a configuration change or after the app came back to the foreground). Usually under one second | Disable placing, no message needed |
| `isConfirmingPosition` (`isVerifyingFrame`, or the sequence of checks runs) | The app confirms the position: the pose settles, the check runs, a failed check runs again quietly | Show `frameMessage` ("Checking the walls", or "Look around slowly" or "Point the iPad at the floor" when the check asks for it), hide markers, disable placing, no "Try Again". When it ends well, `isFrameVerified` becomes true and the markers return by themselves. Task 80: a check that passed with the floor 1 to 10 cm higher or lower than the check of the scan found it shifts the drawn markers by that much for the visit (`TrueFloorShift`, `ARSessionManager.trueFloorShiftMeters`); the stored positions do not change |
| `worldFrameState == .unverified` | The map of ARKit may have moved against the room | Hide markers, store no camera pose, disable placing. Show `frameMessage` ("Look around slowly at the walls and the floor so the iPad can confirm its place in the room.") with a "Try Again" button that calls `RoomSessionController.prepareForPlacing`. Build 78: the annotation screen also starts that call by itself (`PositionCheckAuto`) |
| `worldFrameState == .lost` and `hasGivenUpOnFrame` | The position could not be confirmed in 3 attempts | Show `frameMessage` ("The iPad couldn't confirm its place on this visit. Close this screen and open the camera again, or place in Review in 3D."). No "Try Again". Closing ends the session, so the next opening starts afresh with the map |
| `worldFrameState == .lost` otherwise | The marker could not be read or kept jumping | Show `frameMessage` ("The iPad lost its place in the room. Tap Try Again, then look around slowly at the walls and the floor (your scan and everything you placed are saved).") with the one button "Try Again", which calls `RoomSessionController.prepareForPlacing` |
| `worldFrameState == .notEstablished` or `activeRoomID != roomID` | This session has no scan of this room (a camera screen was closed, the app was restarted) | A camera screen comes back with the saved map (`beginComeBack`, "Coming back to a room"). Without a map placing in AR is not possible; editing typed positions in the review screen still is |
| `placementBlockMessage != nil` | The room model may not line up with the camera view, or could not be checked, and the user has not chosen to continue. Or the room has no `scan-alignment.json` | Show the message. Offer what the scan completion screen offers: scan again, or continue (`ScanAlignmentGate.recordChoice`, which writes the choice into the file first) |
| `trackingMessage != nil` | The iPad has had trouble knowing where it is for longer than 1.5 seconds (3 seconds while it gets ready) | Show the message as it is. It is one short sentence that says what to do. Whether placing is allowed is a separate question (`isPlacementAllowed`), and the quality is recorded with the position as before |

### Words that never appear on screen

Ruled by the owner: "tracking", "tracking quality", "world frame", "coordinate frame",
"relocalizing", and "features" (in the sense of what the camera sees) never appear on screen.
A message about how well the iPad knows its place is shown only when the user can do something
about it, and then it says what to do. All these texts come from ONE place,
`PositionSensingAdvice` in the package. Do not write your own. A package test
(`PositionSensingAdviceTests`) reads every text of the scan flow, of the frame states, and of
the placement errors for the forbidden words. The stored value `trackingQualityAtPlacement`
and the diagnostics screen are not affected.

| Situation | Text |
|---|---|
| everything fine | none |
| moving too fast for more than 1.5 s | "Move the iPad a bit more slowly." |
| too little detail in view for more than 1.5 s, during a scan | "Point the iPad at something with more detail, like furniture or a doorway." |
| too little detail in view while placing (a vent on a plain ceiling) | none: placing is allowed, and the user cannot look elsewhere while aiming |
| the iPad lost its place for more than 1.5 s | "The iPad lost its place in the room. Point it back at a part of the room you've already scanned." |
| getting ready for more than 3 s | "Getting ready. Move the iPad slowly from side to side." |

## Files

- `IndoorAirMapper/AR/ARSessionManager.swift`: the session, the marker, the monitor.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/WorldFrameMonitor.swift`:
  the decisions (state machine, tolerances, placement policy), unit tested.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/ScanAlignmentCheck.swift`:
  the check of the room model against raycast hits.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/CameraLiveness.swift` and
  `CameraJumpDetector.swift`: whether the camera delivers frames, and whether the frame changed
  under the camera.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Support/FlightRecorder.swift`: the
  file that records what the session did. Every change of state writes a line (`AppLog.record`).
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/FrameVerificationRules.swift`:
  how an attempt to confirm the position is run.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/ComeBackSettling.swift`:
  when the pose is steady enough for a check (`PoseSettling`), and how the checks follow one
  another before Try again is offered (`PositionCheckSequence`). Task 80.
- `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/TrueFloorShift.swift`: by
  how much the camera view draws the markers higher or lower after a position check. Task 80.
- `IndoorAirMapper/App/DeviceSelfTest.swift`: how to run the checks on a real iPad from the Mac
  (debug builds; the top of the file lists every mode, `-deviceSelfTest <mode>`, with its optional arguments).
  `IndoorAirMapper/App/DeviceSelfTestWalk.swift`: the walk test, which needs a person.
