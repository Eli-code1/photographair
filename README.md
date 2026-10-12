# Indoor Air Mapper

A native iPad app for documenting indoor air-sampling deployments, using only the sensors built into a LiDAR-equipped iPad.

## 1. What this app is

Indoor Air Mapper helps a field researcher record a spatially accurate, machine-readable model of a room during an air-sampling deployment. You scan the room with the iPad's LiDAR (a laser sensor that measures distance and shape), mark where air samplers and HVAC vents are, take reference photos, and export a folder of files that another program (or a colleague) can read. Everything stays on the iPad until you choose to export it. The app works with no internet connection, no external hardware, and no server.

What it is not:
- It is not a general-purpose 3D scanner. It only models what an air-sampling deployment needs: walls, doors, windows, furniture outlines, HVAC vents, and sampler positions.
- It is not an airflow measurement tool. Any airflow picture it shows is a rough, qualitative guess from a simple software model, never a measurement. It never shows speeds, flow rates, or air changes per hour.

## 2. What you need

- **An iPad with a LiDAR scanner.** LiDAR is a small laser sensor on the back camera bump that measures depth. Development and device testing used an iPad Pro 11-inch (2nd generation). If you are not sure whether a different iPad model has LiDAR, check Apple's specifications page for that model before relying on it; the app itself will refuse to scan and tell you plainly if the iPad it is running on does not have one (see Troubleshooting).
- **iPadOS 18 or later** on that iPad. (The iPad used during development runs iPadOS 26.)
- **A Mac with Xcode 26** to build and install the app.
- **XcodeGen**, only if you need to regenerate the Xcode project file (for example after editing `project.yml`). Most of the time you will not need this: `IndoorAirMapper.xcodeproj` is already checked into the repository.

## 3. How to install it on your iPad

These steps assume a fresh clone of this repository and a Mac with Xcode 26 installed.

1. Open `IndoorAirMapper.xcodeproj` in Xcode (double-click it, or `open IndoorAirMapper.xcodeproj` from Terminal).
2. In Xcode, select the "IndoorAirMapper" scheme and your iPad as the run destination.
3. Choose your developer team. By default the project signs with a free personal Apple account (see "Signing" below). If Xcode reports a signing problem, open the project settings, go to the "IndoorAirMapper" target's "Signing & Capabilities" tab, and pick a team you are signed into (Xcode > Settings > Accounts is where you add an Apple ID).
4. Plug the iPad into the Mac with a cable (or use wireless debugging if you have already paired the iPad in Xcode).
5. Press Run (the triangle button, or Cmd-R). Xcode builds the app and installs it on the iPad.
6. The first time you install an app signed with your own developer account, iPadOS will not open it until you trust the developer profile. On the iPad, go to **Settings > General > VPN & Device Management**, find your Apple ID or team name under "Developer App", tap it, and tap "Trust".
7. Launch the app from the iPad's Home Screen.

### Signing

The team ID and bundle ID (the app's unique identifier) live in `Config/Signing.xcconfig`. By default this file signs the app with the a free personal team free personal account, using the bundle ID `edu.wisc.pathology.IndoorAirMapper.dev`. This keeps the real production bundle ID (`edu.wisc.pathology.IndoorAirMapper`, without `.dev`) from ever being claimed by a personal account by accident.

To switch to another Apple developer team (for example a "a second developer team" organization account):

1. In Xcode, go to Settings > Accounts and add that team's Apple ID.
2. Open `Config/Signing.xcconfig` and replace `DEVELOPMENT_TEAM` with that team's 10-character ID.
3. Change `APP_BUNDLE_IDENTIFIER` to the bundle ID you want to ship under.

**A free personal team's builds stop opening after 7 days.** iPadOS will refuse to launch the app once the week is up, and you will need to plug the iPad back into Xcode and run it again to reinstall it. A paid Apple Developer Program membership does not have this limit.

**Deleting the app from the iPad deletes its data.** All of a project's scans, photos, and annotations live in the app's private storage on the iPad. If you delete the app (including when a 7-day free build expires and you reinstall instead of just re-running), that data is gone unless you exported it first. Export every project you care about before removing or reinstalling the app.

## 4. How to use it in the field

The ordinary workflow, from opening the app to exporting your data:

1. On the Projects screen, tap **New Project**. Fill in a name (required), and optionally the building or site, the investigator's name, and notes. Tap Create.
2. Open the project, tap **Scan Another Room**, and give the room a name (for example "Room 214").
3. Tap **Scan Room**. Read the scan guidance (below), then scan the room.
4. Tap **Finish Room** when you are done walking the room (this button is disabled for the first 12 seconds of every scan; see the safety box below).
5. The app builds the room's geometry from the scan and, if automatic HVAC detection is turned on, looks for possible vents while you scan.
6. If candidate vents were found, open **HVAC Candidates** to confirm or reject each one and say whether it is a supply, return, exhaust, or unknown vent.
7. Tap **Annotate in AR**. Point the iPad at a sampler, tap to place a marker, and enter the sampler's ID and any metadata (type, intake height, cartridge ID, notes). Repeat for every sampler and for any HVAC vents you want to add by hand.
8. Take reference photos of the room, the samplers, and the vents from inside the same screen.
9. Tap **Review in 3D** to check the room model and every annotation. You can also fill in room details here (door and window state, HVAC operating state, occupancy, activity).
10. Optionally turn on **Estimated Air Movement** to see a qualitative picture of likely airflow. It is always labeled as an estimate, never a measurement.
11. Tap **Export Project** to build a ZIP file of everything, and share it with the Share Sheet (Save to Files, AirDrop, Mail, and so on).

### Scan guidance

Before you start scanning, the app shows this guidance. Follow it for the best results:

- Walk around the entire room.
- Capture every wall.
- Point toward both the floor and ceiling.
- Scan doors and windows.
- Walk around major furniture when possible.
- Slowly view each visible HVAC vent.
- Keep the iPad moving smoothly.
- Keep the room reasonably well lit.

The HVAC instruction matters because automatic vent recognition depends partly on the ordinary camera image, not just LiDAR.

> **Three scan safety rules**
>
> 1. **Scan slowly, and really walk around the room.** The Finish Room button stays disabled for the first 12 seconds of every scan on purpose: short scans measurably produce room models that come out rotated and wrong (see Known Limitations).
> 2. **If the app says the room model may not line up with the camera view, scan the room again.** Do not continue placing samplers or vents in a room the app has flagged this way unless you deliberately choose to continue anyway, knowing positions may be off.
> 3. **A room that already has samplers or vents placed in it cannot be rescanned in place.** Rescanning creates a new coordinate frame, which would silently move every existing annotation to the wrong spot. Use **Scan as New Room** instead, and start annotating the new scan from scratch.

## 5. What the app checks for you

| Check | What it does | Where you see it |
|---|---|---|
| Alignment check after each scan | Compares LiDAR raycast samples on walls against the finished room model. If they do not line up well enough, placing samplers or vents is locked until you rescan or explicitly choose to continue. | A message on the scan result screen, and `scan-alignment.json` in each room's data |
| Continuous position frame check | While you are annotating, the app watches the shared AR coordinate frame and corrects small drifts. If the frame is lost, placing is disabled until it can be re-established. | A banner during annotation |
| Tracking quality | If ARKit's tracking becomes unreliable (for example from fast motion or a blank wall), the app tells you and, in bad cases, will not let you place a new annotation. | A message during scanning or annotation |
| Export validation | After building an export, the app re-opens the ZIP file and checks that every expected file exists, every JSON file parses, and every CSV file has the right number of rows, before offering it to you. | The Export screen |
| Storage warning | If the app's storage could not be opened (for example the iPad is nearly out of space), it warns you that anything you do now will be lost when the app closes. | A banner on the Projects screen and in Settings > System Status |
| Release notes | What changed in each build, newest first. The notes live in `IndoorAirMapper/Resources/ReleaseNotes.json` (build, date, title, lines); the controller adds one entry per build. On the first launch of a newer build the Projects screen shows a "What's new in PhotographAir" card with the build's highlights (up to three, each a picture, a title and a text) and a link to this page. The pictures live in `IndoorAirMapper/Resources/Assets.xcassets/WhatsNew`; the controller adds highlights per build. | Settings > About > Release Notes |

## 6. Data and privacy

Indoor Air Mapper never uploads anything on its own. Room scans, photographs, sampler and vent metadata, and every other piece of data you record stay on the iPad unless you deliberately export or share them. The app shows this reminder:

```
Room scans remain on this iPad unless you
choose to export or share them.
```

On disk, project data lives in the app's private Application Support folder (not visible in the Files app, and not touched by "Delete unused apps" style cleanup, but it is removed if you delete the app). Nothing is written anywhere else on the device, and nothing leaves the device unless you use the Export and Share features described below.

## 7. Export format

Exporting a project builds a single ZIP file containing the room model, every annotation, CSV summaries, reference photos, and a README that explains the coordinate system and every file. See [`docs/EXPORT-FORMAT.md`](docs/EXPORT-FORMAT.md) for the full file-by-file, field-by-field reference.

## 8. Architecture

The codebase is split into a plain Swift package with no Apple frameworks beyond Foundation (all of the app's logic, data models, and file formats), and an app target that adds the SwiftUI screens and the ARKit, RoomPlan, RealityKit, and Vision code that needs real Apple hardware frameworks. This split is what lets most of the app be tested on a Mac in seconds, with no iPad or simulator required. See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the full breakdown.

## 9. Testing

| Command | What it proves |
|---|---|
| `cd Packages/IndoorAirMapperCore && swift test 2>&1 \| tail -40` | Runs every unit test for the app's logic (persistence, geometry, HVAC scoring, airflow, export, CSV, ZIP, and more) on the Mac. No iPad or simulator needed. |
| `cd Packages/IndoorAirMapperCore && swift test --filter <TestClassName> 2>&1 \| tail -40` | Runs just one test class while you are working on it. |
| `xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'generic/platform=iOS' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO build 2>&1 \| grep -E "error:\|warning:\|BUILD" \| sort -u \| tail -40` | Compiles the whole app against the real iOS SDK, without needing a simulator or a signing certificate. Confirms the app still builds. |
| `xcodebuild test -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'platform=iOS Simulator,name=<a simulator name installed on your Mac>' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO` | Runs the UI tests (navigation, project and room creation, the Export screen, Settings) in the iPad Simulator. Replace `<a simulator name installed on your Mac>` with a simulator you have installed, for example "iPad mini (A17 Pro)". |

All package tests and the app build were run as part of finishing this app (all package tests passing, the app build succeeding with `BUILD SUCCEEDED`, verified on Mac unit tests and the app compile check as part of this documentation task). The UI test command above was run and passed on an iPad Simulator as part of earlier development tasks; it was not re-run for this documentation update, since building this documentation did not touch any app code or use a simulator. RoomPlan, ARKit, live camera Vision detection, and the Share Sheet cannot be tested in the Simulator or on the Mac at all; those are only provable on the real iPad. See [`docs/DEVICE-TEST-CHECKLIST.md`](docs/DEVICE-TEST-CHECKLIST.md) for the steps to verify those by hand.

## 10. Known limitations

These are honest, as-of-now limitations, not a wish list:

- **Everything that needs a person holding the iPad is unverified in this repository's automated tests.** RoomPlan scanning, AR raycast placement, live Vision-based HVAC detection, and the Share Sheet were only tested with the iPad standing still or by a person during development; see `docs/DEVICE-TEST-CHECKLIST.md` for what still needs a real run in a real room.
- **Automatic HVAC detection finds rectangles, not vents.** It will suggest lights, ceiling tiles, and picture frames along with real vents. Its scoring thresholds are untuned. Always expect to confirm or reject candidates by eye, and use manual HVAC placement when detection is not helpful.
- **Airflow is a qualitative picture, not a simulation.** Streamlines drawn from a ceiling supply vent currently stop at the floor instead of curving toward a return vent. Treat any airflow visualization as a rough, illustrative guess.
- **Floor area for rooms that are not simple rectangles is an estimate**, based on the room's bounding box rather than its true footprint.
- **Position accuracy has a known, bounded error while annotating.** Positions can drift slightly relative to the original scan; small drifts are not corrected, and the app tells you when the drift crosses a threshold it does correct. (Verify the exact numbers against `docs/AR-SESSION-RULES.md` after the scanning branch is merged; that file is the source of truth for these figures.)
- **No relocalization.** Once the app is restarted, you can no longer walk into the physical room and have the iPad recognize exactly where it is; you can still edit annotation metadata and type new X/Y/Z positions in the 3D review screen, but you cannot place a new annotation in live AR until you scan again.
- **`captured-room-data.json` (RoomPlan's raw capture data) is not saved.** On the iPad used for development, Apple's own encoder failed to save this optional file ("Invalid data"). The app logs this and continues; nothing else is affected, since this file is optional supporting data, not the room model itself.
- **Free personal team builds expire after 7 days** (see the Signing section above).

## 11. Troubleshooting

| Problem | Likely cause | What to do |
|---|---|---|
| The app will not open after installing, or stops opening after about a week | The developer profile is not trusted yet, or a free personal team build has expired (7 days) | Go to Settings > General > VPN & Device Management on the iPad and trust the profile. If a week has passed, reinstall from Xcode. |
| The app shows "Indoor Air Mapper requires a LiDAR-equipped iPad for spatial room scanning." | The iPad (or Simulator) does not have a LiDAR scanner | Use a LiDAR-equipped iPad. There is no degraded mode; scanning genuinely needs the LiDAR sensor. |
| The app asks for camera access, or scanning fails because access was denied | Camera permission was denied | Go to Settings > Indoor Air Mapper on the iPad and allow camera access, then try again. Your project is not lost. |
| "The room model may not line up with the camera view" | The scan alignment check found that raycast samples do not agree with the finished room model closely enough (this can happen especially on short scans) | Scan the room again, moving slowly for at least 15 seconds. You can also choose to continue anyway, but positions may then be wrong. |
| Export fails with an error message | A file could not be written, encoded, or the finished ZIP failed validation | The error message tells you which file or step failed. Your project itself is unaffected and still saved; try exporting again, and check the iPad has free storage space. |
| A storage warning banner appears | The app's on-disk storage could not be opened (for example the iPad is almost out of space) | Anything created while this banner is showing will be lost when the app closes. Free up storage space on the iPad and restart the app. |
| The "Scan Room" button is disabled | You are running the app in the iOS Simulator, or on a non-LiDAR iPad | This is expected: the Simulator has no LiDAR hardware, so scanning cannot work there. Use a real LiDAR iPad for anything involving scanning, and use the Simulator only for navigation, forms, export, and Settings. |
