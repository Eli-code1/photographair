# Scanner audit progress

## 2026-12-16

The startup failure remains open pending verification on a LiDAR iPad. Check both the first scan after launch and a retry. Require a RoomPlan start event and a usable scan. Camera frames alone are insufficient.

The working copy review covered 3,222 of 351,667 text lines at this checkpoint. The denominator includes tests, fixtures and documentation in the active worktree, including concurrent changes outside this branch. The review is incomplete.

A range counts when the exact numbered source appears in review output and has a distinct written assessment. Changed ranges need fresh review. This measures documented inspection only. It cannot establish correctness or replace hardware testing. Raw diagnostics and review transcripts stay local.

## 2026-12-16, second checkpoint

The working copy review now documents 9,000 of 351,765 text lines. The scanner's start path has been read again since the fix changed it: the RoomPlan capture service, its stand-in, the capture protocol, the flight recorder, the camera session manager's start, run and monitor code, the scan screens, the room session controller and the local scan files. The review is incomplete.

Faults found and fixed at this checkpoint:
- The flight recorder's description still said it recorded interruptions during a scan, which the fix stopped. It now says what happens.
- The world map code said its answer comes on the main queue because the recorder sets no queue. The queue belongs to the session, and RoomPlan may set one. The code was already safe on any queue; the comment now says so.
- The camera-only scanner's local files were always saved with complete file protection, which a Mac refuses. One package test failed on the Mac Studio, and the GitHub check runs the same tests on a Mac (not yet seen failing there). The iPad keeps complete protection, and a Mac now saves plainly. The full package suite had 6,565 of 6,566 passing before this fix, and the failing test passes after it.

The fix and what led to it are written up in docs/ROOMPLAN-START-POSTMORTEM.md. The startup failure is still open until an iPad on iPadOS 27.2.1 shows RoomPlan's start acknowledgement, first after launch and again after a retry.

## 2026-12-16, third checkpoint

Every line of the ordinary scan path is now documented: the camera session code, the RoomPlan capture service and its stand-in, the scan screens, the result saver and converter, the position check, and the fix's own rules and tests. What is left in the scanner is the camera-only test (debug builds only) and its scripts.

Found at this checkpoint:
- The delegate rule's description still said the recorder always wraps RoomPlan's delegate. It now says that holds outside a capture only.
- The start timeout line tells RoomPlan's run from the app's by the name of the configuration's class, which was measured on iPadOS 26.5 only. That limit is now stated in the postmortem's device check. The configuration comes back as a copy, so it can't be compared by identity.
- Not changed, for the controller: an unused timing constant in the session status, a few recorder lines that name the wrong reason for a rare exit, and the RoomPlan probe tests, which measure and print but assert nothing and add about 5 seconds to each app test run.

## 2026-12-16, fourth checkpoint

The working copy review now documents 25,747 of 351,866 text lines. The whole scanner is done, the camera-only test included, and so is the app's own folder (the iPad self tests and the iPad drive). The CO2 sensor code is under way. The review is incomplete.

Faults found and fixed at this checkpoint, each with a test that failed first where a test can run:
- A store build didn't compile. Some camera-only test code (debug builds only) used types that exist only in debug builds. All of it is now behind the debug switch, and the store build compiles again.
- In the camera-only test, a point seen before the first picture was tied to the first picture. It now has none.
- A wall length the editor refused also lost the wall's lock. A refusal now leaves the plan exactly as it was.
- A door on a step that was flattened kept a width of zero on a wall of zero length. It now moves to the nearest wall in the same direction that has room.
- Picture labels were turned back to the upright picture with an error of one pixel for three of the four turns. They now turn back whole.
- Three steps of the iPad's own self test went on when RoomPlan never confirmed its start: the first scan's start (that change is still waiting to be committed), the scan after coming back, and the second capture of a rescan. The last two now fail without RoomPlan's start. These run only on an iPad, so they were compile-checked, not run.

Not changed, for the controller: the debug self tests save their projects in the app's real project list (the iPad drive uses a store of its own and refuses a build with a lab key, the self tests do neither); when Bluetooth is off, Open Settings opens the app's own page, which has no Bluetooth switch; and a few test checks that can pass without the thing they check.
