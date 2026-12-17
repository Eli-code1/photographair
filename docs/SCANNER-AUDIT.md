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

## 2026-12-16, fifth checkpoint

The working copy review now documents 81,404 of 352,153 text lines (about 23 percent). Since the fourth checkpoint it has covered the package's geometry code, the doors and windows, the vents moved into the room, the developer reports, the demo room and the code that learns from vent answers. The rest of the package, its tests, the app's screens, the tools, the docs and the settings files are still to come. The review is incomplete.

Faults found and fixed at this checkpoint, each with a test that failed first:
- Starting a CO2 reading in one room after stopping one elsewhere was refused while another sensor was being set up.
- Settings still counted the pictures of a deleted project.
- When a vent's facts changed, the question about its type took the answer given for the old facts.
- The rings of the suggested spots and the selection ring were wound the wrong way, so they didn't show from above. They now face up.
- A suggested spot's ring and arrow sat under the stand's unturned foot as the ghost turned. They now follow the turned foot.
- A damaged room heights file or a huge vent size crashed the vent search. A number no room reaches now gives no answer instead.
- The export notes gave the old wall rule (10 percent of the points). They now give the rule the check uses: half the points on their walls, and half of those within 15 cm.
- A new capture could write over a vent marks file the app couldn't read. It now leaves that file as it was, as a tap already did.

Checked before this update: the iPad screen tests of the changed screens (10 of 10 passed), the package tests of the changed rules (96 of 96 passed) and a store build compile (no errors).

Not changed, for the controller: a few thresholds whose notes say they came from test rooms, to be checked again on other buildings; some unused code and stale comments; a few messages that aren't yet written as the app's calm message type; and a vent the camera measured high under a vaulted ceiling stays where it was, which the export notes don't mention yet.

The scan start fault itself still needs its iPad check: install a build with the fix, tap Start Scan right after launch and again after closing a scan, and look in the flight log for RoomPlan's own start or for the new timeout line that names who ran the camera.

## 2026-12-17, sixth checkpoint

Every file of the repository has now been read line by line once, except the parts set aside: the infection risk estimate and the airflow code, with the risk estimate's test data and the scripts that make it. Those stay unreviewed. The fixes below changed about 160 files, and a changed part of a file counts again only after it is read again, so the working copy review documents 246,055 of 353,052 text lines (about 70 percent) at this checkpoint, with about 40,600 changed lines to read again. The review is incomplete.

Faults found and fixed since the fifth checkpoint, each with a test that failed first:
- A damaged file stopped the app or ran it out of memory in many places: a level points file, a photo number, a spot near furniture far away, a vent score, an upload or log record with a count below zero, CO2 readings with numbers the sensor can't give, a huge sensor interval, a reading's start or stop years off, a huge vent size in Review in 3D and its edit sheet, huge furniture, walls very far apart, a room name ending in a huge rescan number, and a point far outside any room in the frozen room checks.
- Putting back a set-aside scan that stopped halfway deleted the restored room model on the retry at launch.
- The sampler spot panel said the supply air was not considered when a vent of unknown type was taken as a supply, and the advice didn't trace the line from such a vent.
- The line from a supply through an open door or window counted as blocked by the wall around it.
- A failed save of the vent candidates waited for the next change before it was tried again.
- A saved camera map whose record failed to save kept an older record beside it.
- Level points written while a new scan began were kept. They are now taken back.
- A renewed lab sign-in could be replaced by an older one that finished later.
- Forgetting a room kept the note that its marks file couldn't be read, so taps after a put back were lost.
- On an iPad without LiDAR, a demo room that didn't open said so only in the log.
- The lab viewer stalled on a room with a damaged wall, hung on a session whose stop was years away, and kept pictures that arrived after they were let go.
- The iPad drive (debug builds only) now takes its sensor's name when it starts, so no sensor serial is in the code.

Also changed: public text no longer names the owner, their rooms, lab members or home folders; the lab's server is a placeholder in the docs and tests; stale facts in the docs are brought up to date; screen texts follow the app's voice; tests that could pass without checking now check; and three unused members are gone.

Checked before this update: the full package suite (6,602 of 6,602 passed) and the app compile for the iPad. The screen tests of the changed texts weren't run in the simulator at this checkpoint; they belong to the next full screen test run.

Not changed, for the controller: the vent picture rules, which were measured again on public photos of other buildings on their own branch and wait for the owner's decision; files with another agent's work in progress that still need the same text fixes; whether the app is offered in the United States only; training pictures in an export, which skip the check photos get; and the parts set aside above.

The scan start fault itself still needs its iPad check, as the fifth checkpoint says.

Later the same day the changed parts were read again: the review now documents 286,835 of 353,098 text lines (about 81 percent), and everything left is in the parts set aside. That pass found one more fault, fixed with a check that failed first: the lab viewer showed no height above the floor for vents and samplers in rooms the app sent itself, since the app stores their place as a transform. A door or window set to Not Sure also reads that way in its change history now. The full package suite passed again (6,602 of 6,602).
