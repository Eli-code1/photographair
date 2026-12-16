# Camera startup replay

Run from the repository root on a Mac with Xcode.

```sh
Scripts/ci/scan-replay.sh /tmp/photographair-replay
python3 Scripts/ScanReplay/preview.py /tmp/photographair-replay /tmp/ScanReplay.mp4
```

The first command uses Swift only. It exits unsuccessfully if any expected decision or decision time changes.
The second command is optional and requires Pillow, ffmpeg and Arial. The video compares two synthetic feeds
and shows the wall planner's output on scripted observations. It does not run camera calibration, ML or RoomPlan.

For your own capture event timeline, pass a JSON file as the second argument to the shell script.
All times are milliseconds since the request. Supply ordered observations with a final observation at or after
ten seconds if the scanner never started. Omit frameMS for no known picture. A frozen feed repeats the old timestamp.
Only include observed signals. Absence of camera evidence does not prove there were no frames between observations.

```json
[
  {"ms":0,"started":false,"cancelled":false},
  {"ms":10028,"frameMS":9978,"started":false,"cancelled":false}
]
```

The script emits custom.json. This describes an observation immediately before the timeout action.
A user cancellation is a different input. The CLI reports a decision for custom input without assuming the expected result.
No diagnostic records, camera pictures, or room identifiers are required in the repository.

## Simulator

Use the Debug scheme on an iPad simulator. The existing temporary store and room harness keep this separate from real projects.

```
-uiTestingTemporaryDiskStore -useMockRoomCapture -roomLocationScanHarness -scanReplay=framesOnly
```

Choose normal, delayed, silent, framesOnly, frozen, late or cancelled. The moving line view uses a synthetic
4 m by 3 m room. The mock result is the existing fixture and is never a measurement. The normal case emits
a start at 600 ms. Delayed starts at 9.5 s. Late emits at 10.5 s, after timeout. Frozen delivers one image,
and cancelled stops after 2 s. The simulation never takes over a LiDAR device.

Run ScanEndCO2UITests.testCameraFramesWithoutScannerCannotFinish and testMovingCameraReachesRoomScanned
to capture the UI outcomes in the test result bundle. The screen suite runs those on a release tag or manual dispatch.
The separate Swift-only replay runs with the checks on build-2. Tests remain local until changes are pushed.

## Virtual room benchmark

Run from the repository root with Xcode and Python 3. The first command runs the same regression checks used on build-2.

```sh
Scripts/ci/virtual-rooms.sh /tmp/rooms
Scripts/ci/virtual-rooms.sh /tmp/rooms --render
python3 Scripts/ScanReplay/VirtualRooms/video.py /tmp/rooms /tmp/VirtualRooms.mp4
```

Use a fresh output folder. The optional video requires Pillow, Arial on macOS and ffmpeg.
Use --all for rendering and measurement together. Rendering writes about 324 MiB of raw video to the output folder.
The movie shows the final plan throughout each sweep alongside the points collected so far. The first seed is shown.
The CSV covers all seeds. Look at results.json for polygon coordinates. Each sample file also contains a path,
point cloud and accepted-frame mask. None of these inputs comes from a person's home.

### What runs

The harness compiles the app's debug RGBRoomFit and RGBFurniture files and the capture definitions from
RGBScanProcessing. It generates 48 poses and up to 640 rays per pose in a studio, a narrow gallery and an L-shaped room.
Only the closest surface along each ray is sampled, up to 5 m away. Glass supplies no points. The room fitter receives
positions and camera matrices without a reference polygon, known floor or orientation. Furniture detection uses sparse
voxels, followed by the app's merging step. The opening test supplies simulated plane labels plus a spurious door.
It evaluates placement, not semantic recognition. The video uses the same poses and surfaces to render the camera view.
No physical sensor, ARKit feature extraction, RoomPlan, ML depth inference or RGB image recognition runs in this test.

The normal, dim and blurred conditions respectively retain 78%, 18% and 32% of sample attempts before occlusion
and range filtering. Coordinate jitter per axis is uniform over ±6, ±22.5 or ±32.5 mm. These settings exercise
sensitivity to missing and noisy points. They are assumptions, not a calibrated model of a particular phone.
Tracking loss drops frames 8 through 41 (zero based). Interruption leaves just seven poses. The extra path in the
L-shaped room moves up to 1.6 m right to see the recessed wall. Seeds 17, 61 and 103 vary samples, not room layouts.

### Reading the scores

Overlap is floor-plan intersection divided by union on a 2 cm grid. Maximum wall error samples each segment at
101 positions in both directions and measures distance to the closest opposite segment. Reference X and Y are
outer bounds in world coordinates. Box centers match within 45 cm, at most once per object. Supplied door and window
centers must match within 30 cm by type. A review outcome preserves a partial estimate. No fit leaves the area blank.

The checks in VirtualRooms/check.py use engineering regression limits, not accuracy claims. Observable geometry must
have at least 95% overlap, at most 3% area error and at most 15 cm sampled wall error. The hidden recess has a 75%
overlap floor and must warn when outside those tighter limits. Interrupted runs must decline to fit. Tracking loss
must yield a warning, an accurate fit or no fit. Clean observable runs must recover the known object count and centers.
No false openings are allowed. Degraded furniture misses are reported separately. Before adjusting thresholds, compare
the raw shapes, test the change on additional layouts and retain the original failure as a regression case.
