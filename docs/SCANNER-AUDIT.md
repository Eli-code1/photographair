# Scanner audit progress

## 2026-12-16

The startup failure remains open pending verification on a LiDAR iPad. Check both the first scan after launch and a retry. Require a RoomPlan start event and a usable scan. Camera frames alone are insufficient.

The working copy review covered 3,222 of 351,667 text lines at this checkpoint. The denominator includes tests, fixtures and documentation in the active worktree, including concurrent changes outside this branch. The review is incomplete.

A range counts when the exact numbered source appears in review output and has a distinct written assessment. Changed ranges need fresh review. This measures documented inspection only. It cannot establish correctness or replace hardware testing. Raw diagnostics and review transcripts stay local.

## 2026-12-16, second checkpoint

The working copy review now documents 5,191 of 351,760 text lines. The scanner's start path has been read again since the fix changed it: the RoomPlan capture service, its stand-in, the capture protocol, the flight recorder, the camera session manager's start, run and monitor code, the scan screens, the room session controller and the local scan files. The review is incomplete.

Faults found and fixed at this checkpoint:
- The flight recorder's description still said it recorded interruptions during a scan, which the fix stopped. It now says what happens.
- The world map code said its answer comes on the main queue because the recorder sets no queue. The queue belongs to the session, and RoomPlan may set one. The code was already safe on any queue; the comment now says so.
- The camera-only scanner's local files were always saved with complete file protection, which a Mac refuses. One package test failed on the Mac Studio, and the GitHub check runs the same tests on a Mac (not yet seen failing there). The iPad keeps complete protection, and a Mac now saves plainly. The full package suite had 6,565 of 6,566 passing before this fix, and the failing test passes after it.

The fix and what led to it are written up in docs/ROOMPLAN-START-POSTMORTEM.md. The startup failure is still open until an iPad on iPadOS 27.2.1 shows RoomPlan's start acknowledgement, first after launch and again after a retry.
