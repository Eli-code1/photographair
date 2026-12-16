# Local non-LiDAR capture prototype

Base app commit: bfb2949a49d8dbcb38a7d5437c29aa9f13f9a278. This isolated draft does not modify any production app checkout or video work. No RoomPlan, mesh or scene depth. It is not a replacement for LiDAR or for Review in 3D's actual room model yet.

- The camera-only test opens only in Debug builds: from the home screen on a real device without LiDAR, or anywhere with `-rgbPrototype` (`CameraOnlyTestLaunch`). UI tests (`-uiTesting...`), the simulator and an iPad with LiDAR open the ordinary app. Release builds never open it.
- Select an ARKit-capable iPhone or iPad without LiDAR in Xcode for a hardware test. The simulator can compile the build and display the unavailable-camera screen, but it cannot validate capture.
- In a room approved for capture, choose Start Scan. Walk around normally while looking at each surface from at least two positions. Finish Scan shows only the stored ARKit feature points; it should never invent walls. If the capture was too short or tracking limited, try again in a better-lit, textured area.
- Each scan is kept in Application Support, `LocalRGBPrototype/scans/<time>/capture.json` and `result.json`, left out of backups (until 2026-12-15 in Caches, which iOS may clear; scans there move across once, never overwritten or deleted, `LocalScanFolderMove`). `LocalRGBPrototype/last-capture.json` is a second name for the newest capture (a hard link). To copy scans off the phone, use the app container's `Library/Application Support/LocalRGBPrototype/scans`. Each capture holds: sparse XYZ points, at most 32 selected JPEG camera frames in native sensor orientation, timestamps, camera intrinsics for the rescaled images, and ARKit camera-to-world poses. No app project sync or network call is started. The output is private and temporary; no export is initiated.
- Next gate: On the same measured room, compare independent width/height and vent-mark position across repeated captures against the existing LiDAR flow, including reflective and white surfaces. Do not equate sparse visual landmarks with room measurements. No geometry, vent or sampler output should enter the normal app until those workflows have been implemented and measured.
- To compile an unsigned isolated simulator build, run:

      xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$PWD/DerivedData" \
        -jobs 3 CODE_SIGNING_ALLOWED=NO \
        APP_BUNDLE_IDENTIFIER=edu.wisc.pathology.IndoorAirMapper.rgbdev LABKEY_API_KEY= build
