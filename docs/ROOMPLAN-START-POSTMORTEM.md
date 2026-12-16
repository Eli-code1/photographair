# Room scan never starts on iPadOS 27.2.1: fix and postmortem

Written 2026-12-16. Status: fixed in code, NOT yet verified on an iPad. The device check below is still open.

## What happened
- PhotographAir build 107 on an M1 iPad Pro running iPadOS 27.2.1. Start Scan never got the room scanner going, before Finish.
- The app's diagnostics from three launches: 8 scanner runs asked for, 8 failures, and not one event from RoomPlan.
- The last two stopped at the 10 second start limit:
  - one with no camera configuration running and no camera picture;
  - one with the app's own plain world tracking configuration, normal tracking and fresh pictures.
- Neither had RoomPlan's start acknowledgement.
- The same iPad scanned a room with build 105 a few days earlier.

## What the code trace says
- The scan start code is the same in builds 105 and 107 (same Xcode, same SDK, same entitlements). So the change is on the iPad's side (the new iPadOS or the iPad's state), meeting something unusual the app does.
- Both records follow from the app's own code once RoomPlan's run never reaches the app's camera session:
  - **First Start of a launch.** `startFreshFrameIfNeeded` runs nothing, but its `defer` marks the session as run before. Nobody runs the session, so there is no configuration (the first record).
  - **A retry.** The session's configuration is still empty, so the app runs a new plain world tracking configuration with a reset. That gives normal tracking and fresh pictures (the second record).
  - RoomPlan's own configuration never appeared in either.
- The app differs from Apple's usual RoomPlan setup in two ways a newer iPadOS could trip over:
  1. **It assumed RoomPlan adopts the camera session it is given.** `RoomCaptureView(frame: .zero, arSession:)` is made before it is on screen, and nothing checked that its capture session drives that session. In the simulator (iOS 26.5 and 27.2) the view comes back with a capture session on another ARSession; assigning `captureSession.arSession` fixes it. On iPadOS 26 the iPads did adopt it, by the app's own measurements.
  2. **It kept the ARSession's delegate place.** The app's flight recorder took that place at launch and wrapped any other delegate ten times a second, during RoomPlan's start too.

## The fix
- Before RoomPlan's run, the app checks that the capture session runs the app's camera session, hands it over if not, and records whether that took.
  - `RoomPlanStartCheck.mustHandOverTheAppsCameraSession`, `handOverLine`; `RoomCaptureService.startCapture`.
- From the start of a scan until its capture ends, the recorder leaves the delegate place to RoomPlan and gives back anything it wrapped.
  - `SessionListening.action(for:roomPlanCaptures:)`, `AppLifeRecorder.listen(to:roomPlanCaptures:)`; `ARSessionManager.beginRoom`, `sessionWasRun`, `monitorOnce`.
  - The cost: ARKit's own interruption callbacks during a scan go unrecorded. The app's activity changes are still recorded.
- A start that runs out of time now says who ran the camera session (nobody, the app only, or RoomPlan), with the configuration's class and whether the capture session runs the app's session.
  - `RoomPlanStartCheck.whoRan`, `timeoutLine`.
- Not done, on purpose:
  - no longer time limit;
  - camera pictures never count as RoomPlan starting;
  - no retry loop.

## Tests
- Package rules: `SessionListeningTests` and `RoomPlanStartCheckTests`. These were written first and failed to build before the rules existed.
- App, in the simulator:
  - `RoomPlanStartSetupTests` checks the session handed to RoomPlan and the delegate place, without waiting for RoomPlan to say it started.
  - `RoomPlanLifetimeProbeTests` records what RoomPlan's view does with the session it is given.
  - The setup tests were written after the code. The probe runs, which showed the view on another session, are the evidence that came first.
- The simulator can't run RoomPlan (it reports the iPad as unsupported), so no test here can show RoomPlan starting.

## Device check still needed
- Install a build with the fix on an iPad running iPadOS 27.2.1, then tap Start Scan once right after launch and once more after Close.
- Read the flight recorder:
  - "RoomPlan was given the app's camera session before its run" means cause 1 was real.
  - "the recorder left the session's delegate place to RoomPlan" should appear at each Start.
  - A RoomPlan "started" event and a usable room mean the fix worked.
  - A timeout instead says "RoomPlan never ran the camera session (...)" or "RoomPlan ran the camera session but never said it started", which names what is left.
  - One caveat: the timeout line tells RoomPlan's run from the app's by the name of the configuration's class. RoomPlan used its own subclass on iPadOS 26.5. If it runs the plain class on 27.2.1, its run would read as "only the app's own configuration", so read that line together with the hand-over line and the delegate lines.
- Optional: build 105 on the same iPad, to tell whether the new iPadOS alone broke it.

## Why the first investigation missed it
1. Asking RoomPlan to run was taken as proof it ran. No line checked that RoomPlan took the session.
2. "RoomPlan never runs" was filed as a possible framework quirk instead of the leading idea, and the work went to what fakes could prove (an after-Finish fix).
3. Every stand-in scanner set "started" itself, so the real start was never under test. The blind rounds tested the flow around RoomPlan, not RoomPlan's start.
4. The failing build was never compared with the last good one, and the iPadOS update in between was not looked at.
5. The build 107 recorder couldn't show whether the view was on screen, whether RoomPlan took the session, or which configuration ran at the time limit.
6. The simulator can't run RoomPlan, and the release gate had no device step for Start Scan on a new iPadOS.
7. The iPad's own self test (`-deviceSelfTest scan`) logged "roomCaptureStartNotReported" when RoomPlan never confirmed its start, then carried on as if the scan had started. So even the device check could pass with RoomPlan never running. Two more steps had the same gap: the come back's new scan passed on camera frames and normal tracking, and the rescan step went on after RoomPlan's start wait ran out. Both now fail without RoomPlan's start. The first scan step's change is waiting in the working tree and still has to be committed.

## What prevents the next miss
- Every outside call that must "take" is read back, and the recorder says what it found. Asked to run is not started.
- Stand-in scanners have a never-start mode, and tests check what is handed to RoomPlan without waiting for its start.
- For a field failure, the first steps are: compare with the last good build, check the OS version, read the app's own success records.
- The release gate gets a device step: Start Scan to RoomPlan's start acknowledgement on the newest iPadOS, before any upload.
- A self test that can't see the thing it checks fails, never just logs it.
