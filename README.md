# PhotographAir (Indoor Air Mapper)

A native iPad and iPhone app for documenting indoor air-sampling deployments. Room scanning uses a LiDAR-equipped device.

## 1. What this app is

Indoor Air Mapper helps a field researcher record a machine-readable model of a room during an air-sampling deployment. You scan the room with LiDAR, mark where air samplers and HVAC vents are, take reference photos, and export a folder of files that another program or colleague can read. Scanning and export work offline. Builds set up for lab sync send automatically after you agree.

What it is not:
- It is not a general-purpose 3D scanner. It only models what an air-sampling deployment needs: walls, doors, windows, furniture outlines, HVAC vents, and sampler positions.
- The airflow drawing is a qualitative estimate from a software model. The separate CO₂ workflow can estimate air exchange from readings taken with an Aranet4.

## 2. What you need

- **An iPad with a LiDAR scanner.** LiDAR is a small laser sensor on the back camera bump that measures depth. Development and device testing used an iPad Pro 11-inch (2nd generation). If you are not sure whether a different iPad model has LiDAR, check Apple's specifications page for that model before relying on it; on an iPad without one the app opens to a screen that says it needs LiDAR (see Troubleshooting).
- **iPhones work too** (in portrait): scanning a room needs LiDAR, so that is an iPhone Pro model. Any other iPhone opens to the same "PhotographAir Needs LiDAR" screen as an iPad without LiDAR, whose way in is **Look at the Demo Room**.
- **iPadOS 18 or later** on that iPad. (The iPad used during development runs iPadOS 26.)
- **A Mac with Xcode 27.1** to build and install the app (Xcode 26.6 stopped working with macOS 27.2).
- **XcodeGen**, only if you need to regenerate the Xcode project file (for example after editing `project.yml`). Most of the time you will not need this: `IndoorAirMapper.xcodeproj` is already checked into the repository.

## 3. How to install it on your iPad

These steps assume a fresh clone of this repository and a Mac with Xcode 27.1 installed.

1. Open `IndoorAirMapper.xcodeproj` in Xcode (double-click it, or `open IndoorAirMapper.xcodeproj` from Terminal).
2. In Xcode, select the "IndoorAirMapper" scheme and your iPad as the run destination.
3. Choose your developer team. By default the project signs with a free personal Apple account (see "Signing" below). If Xcode reports a signing problem, open the project settings, go to the "IndoorAirMapper" target's "Signing & Capabilities" tab, and pick a team you are signed into (Xcode > Settings > Accounts is where you add an Apple ID).
4. Plug the iPad into the Mac with a cable (or use wireless debugging if you have already paired the iPad in Xcode).
5. Press Run (the triangle button, or Cmd-R). Xcode builds the app and installs it on the iPad.
6. The first time you install an app signed with your own developer account, iPadOS will not open it until you trust the developer profile. On the iPad, go to **Settings > General > VPN & Device Management**, find your Apple ID or team name under "Developer App", tap it, and tap "Trust".
7. Launch the app from the iPad's Home Screen.

### Signing

The bundle ID (the app's unique identifier) lives in `Config/Signing.xcconfig`. No team ID is kept in the repository: put yours in `Config/Signing.local.xcconfig` (ignored by git), which `Config/Signing.xcconfig` reads when it exists.

To switch to another Apple developer team (for example your own personal team):

1. In Xcode, go to Settings > Accounts and add that team's Apple ID.
2. Make `Config/Signing.local.xcconfig` with two lines: `DEVELOPMENT_TEAM = <that team's 10-character ID>` and `APP_BUNDLE_IDENTIFIER = <the bundle ID you want to sign under>`.

**A free personal team's builds stop opening after 7 days.** iPadOS will refuse to launch the app once the week is up, and you will need to plug the iPad back into Xcode and run it again to reinstall it. A paid Apple Developer Program membership does not have this limit.

**Deleting the app from the iPad deletes its data.** All of a project's scans, photos, and annotations live in the app's private storage on the iPad. If you delete the app (including when a 7-day free build expires and you reinstall instead of just re-running), that data is gone unless you exported it first. Export every project you care about before removing or reinstalling the app.

## 4. How to use it in the field

The ordinary workflow, from opening the app to exporting your data:

1. On the Projects screen, tap **New Project**. Fill in a name (required), and optionally the building or site, the investigator's name, and notes. Tap Create.
2. Open the project, tap **Add Room**, and give the room a name (for example "Room 214"). On a LiDAR iPad the scan guidance opens at once. A room that is not scanned yet has a **Scan Room** button on its row in the project and one big **Scan Room** button at the top of its screen.
3. Read the scan guidance (below), then scan the room.
4. Tap **Finish Room** when you are done walking the room. If the iPad has barely seen the walls or the floor, it asks first, so you can keep scanning or finish anyway (see the safety box below).
5. The app builds the room's geometry from the scan. While you scan, if automatic HVAC detection is turned on, it looks for vents. A vent it is fairly sure of gets a thin outline over the camera picture. Tap inside an outline to keep that vent. Tap its X to dismiss it.
6. After the scan, the vents you kept are saved with the room, and **Vents Kept** says how many. A kept vent has one question: does air come out of it, or go in? Three pictures, one tap ("Air comes out", "Air goes in", "Not sure"). A vent with no answer is saved as unknown, and its question waits in its edit sheet in Review in 3D. The other candidates are listed below (the same list as **Possible Vents** on the room screen), each with **Vent**, **Not a Vent** and **Show in Room**. "More" opens the finer types (Supply Air, Return Air, Exhaust Air, Not Sure).
7. Tap **Place Samplers and Vents** (a row of a scanned room, when the app can find the room with the camera). Point the iPad at a sampler, tap to place a marker, and enter the sampler's ID, its type, and notes. Repeat for every sampler and for any HVAC vents you want to add by hand. The app marks the sampler at its air intake; the export does not carry a typed intake height or a cartridge ID.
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

A scanned room has **Scan Again** as a plain row on its screen. When the room already has samplers or vents, Scan Again is refused and **Scan as New Room** is offered instead (see rule 3 below).

> **Three scan safety rules**
>
> 1. **Scan slowly, and really walk around the room.** Short scans measurably produce room models that come out rotated and wrong (see Known Limitations). There is no timer: while you scan, the screen says what is still missing (the walls, the floor), and Finish Room asks first when the iPad has barely seen them. The check after the scan catches a model that came out turned.
> 2. **If the app says the room model may not line up with the camera view, scan the room again.** Do not continue placing samplers or vents in a room the app has flagged this way unless you deliberately choose to continue anyway, knowing positions may be off.
> 3. **A room that already has samplers or vents placed in it cannot be rescanned in place.** Rescanning creates a new coordinate frame, which would silently move every existing annotation to the wrong spot. Use **Scan as New Room** instead, and start annotating the new scan from scratch.

## 5. What the app checks for you

| Check | What it does | Where you see it |
|---|---|---|
| Alignment check after each scan | Compares depth-sensor samples on the walls and the floor against the finished room model. If they do not line up well enough, placing samplers or vents is locked until you rescan or explicitly choose to continue. | A message on the scan result screen, and `scan-alignment.json` in each room's data |
| Position check while annotating | While you are annotating, the app watches the shared AR coordinate frame. If it cannot confirm the iPad's place in the room, markers are hidden and placing is disabled until it can (Try Again, then look around slowly). An offset of more than 3 cm or 0.5 degrees from the marker set at the end of the scan is put back by the app itself, and placing waits until the frame is steady again; the other correction, from the room model, is switched off (see `docs/AR-SESSION-RULES.md`). | A message during annotation |
| Tracking quality | If ARKit's tracking becomes unreliable (for example from fast motion or a blank wall), the app tells you and, in bad cases, will not let you place a new annotation. | A message during scanning or annotation |
| Export validation | After building an export, the app re-opens the ZIP file and checks that every expected file exists, every JSON file parses, and every CSV file has the right number of rows, before offering it to you. | The Export screen |
| Storage warning | If the app's storage could not be opened (for example the iPad is nearly out of space), it tells you to free up space and restart the app, since what you make now won't be kept. | A line on the Projects screen and in Settings > Diagnostics > System Status |
| What's new | On the first launch of a newer build the Projects screen shows a "What's new in PhotographAir" card with the build's highlights (up to three, each a picture, a title and a text). The notes live in `IndoorAirMapper/Resources/ReleaseNotes.json` (build, date, version from 1.0 on, title, lines, highlights); the controller adds one entry per build, and the notes of the test builds 46 to 103 are in `docs/release-history.json`. The pictures live in `IndoorAirMapper/Resources/Assets.xcassets/WhatsNew`: each is a crop of the one control that changed, at most 880 pixels wide at 2x, shown at its own size. The Release Notes page was cut in design batch E; TestFlight's notes and docs/release-history.json keep the history. | The Projects screen, once per build |

## 6. Data and privacy

You can export or share your work directly. If the build supports lab sync and you agree, it can also send research records, diagnostic logs, and pictures you explicitly approve. The [privacy policy](docs/PRIVACY-POLICY.md) describes both paths.

While **Save scan pictures** is on (Settings > Research pictures; it is on by default), each scan also saves a camera picture every 2 seconds, at most 150 per scan, into the room's folder on the iPad. They are for the research team's vent picture set. They are never part of an export. Deleting the room deletes them. Settings > Research pictures says how many each project has and shares them. See `docs/VENT-DETECTOR.md`.

On disk, project data lives in the app's private Application Support folder (not visible in the Files app, and not touched by "Delete unused apps" style cleanup, but it is removed if you delete the app). Nothing is written anywhere else on the device, and nothing leaves the device except through the Export and Share features described below and the sending to the research lab (docs/SYNC.md), which sends only the pictures a person has checked.

## 7. Export format

Exporting a project builds a single ZIP file containing the room model, every annotation, CSV summaries, reference photos, the answers about vents, and a README that explains the coordinate system and every file. The Export screen also offers the 3D room models alone, or with the samplers and vents drawn in, as `.usdz` files. See [`docs/EXPORT-FORMAT.md`](docs/EXPORT-FORMAT.md) for the full file-by-file, field-by-field reference.

## 8. Architecture

The codebase is split into a plain Swift package with no Apple frameworks beyond Foundation (all of the app's logic, data models, and file formats), and an app target that adds the SwiftUI screens and the ARKit, RoomPlan, RealityKit, and Vision code that needs real Apple hardware frameworks. This split is what lets most of the app be tested on a Mac in seconds, with no iPad or simulator required. See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the full breakdown.

## 9. Testing

| Command | What it proves |
|---|---|
| `cd Packages/IndoorAirMapperCore && swift test 2>&1 \| tail -40` | Runs every unit test for the app's logic (persistence, geometry, HVAC scoring, airflow, export, CSV, ZIP, and more) on the Mac. No iPad or simulator needed. |
| `cd Packages/IndoorAirMapperCore && swift test --filter <TestClassName> 2>&1 \| tail -40` | Runs just one test class while you are working on it. |
| `xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'generic/platform=iOS' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO build 2>&1 \| grep -E "error:\|warning:\|BUILD" \| sort -u \| tail -40` | Compiles the whole app against the real iOS SDK, without needing a simulator or a signing certificate. Confirms the app still builds. |
| `xcodebuild test -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'platform=iOS Simulator,name=<a simulator name installed on your Mac>' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO` | Runs the UI tests (navigation, project and room creation, the Export screen, Settings) in the iPad Simulator. Replace `<a simulator name installed on your Mac>` with a simulator you have installed, for example "iPad mini (A17 Pro)". |

This Mac builds one heavy job at a time, so these commands go through the build queue described in `CLAUDE.md`. RoomPlan, ARKit, live camera Vision detection, and the Share Sheet cannot be tested in the Simulator or on the Mac at all; those are only provable on the real iPad. Debug builds also have a device self test that runs scans on an iPad with nobody touching it (`-deviceSelfTest <mode>`, the modes are listed at the top of `IndoorAirMapper/App/DeviceSelfTest.swift`). See [`docs/DEVICE-TEST-CHECKLIST.md`](docs/DEVICE-TEST-CHECKLIST.md) for the steps to verify those by hand.

## 10. Known limitations

These are honest, as-of-now limitations, not a wish list:

- **Everything that needs a person holding the iPad is unverified in this repository's automated tests.** RoomPlan scanning, AR raycast placement, live Vision-based HVAC detection, and the Share Sheet were only tested with the iPad standing still or by a person during development; see `docs/DEVICE-TEST-CHECKLIST.md` for what still needs a real run in a real room.
- **Automatic HVAC detection makes suggestions, not decisions.** Apple's rectangle search and a vent detector (RF-DETR Nano since build 93, one class, trained on labelled public photos checked by eye) propose candidates, and the app scores them on their place, size, grille and sightings; since build 96 the scan outlines only what the vent model saw at least twice. Expect lights, ceiling tiles, and picture frames to be suggested now and then. Always confirm or reject candidates by eye, and use manual HVAC placement when detection is not helpful. See `docs/VENT-DETECTOR.md`.
- **Airflow is a qualitative picture, not a simulation.** Air leaves each supply as a fan of short lines, and a return draws from about one grille width. The picture never draws a path from a supply to a return, and it says nothing about speed. When fewer than a third of the places in a room can be estimated, it says so in one line. Treat any airflow visualization as a rough, illustrative guess.
- **Floor area for rooms that are not simple rectangles is an estimate**, based on the room's bounding box rather than its true footprint.
- **Position accuracy has a known error while annotating.** Positions can drift slightly relative to the original scan. The app measures the shift against the saved room model and corrects it within limits (docs/AR-SESSION-RULES.md, "Strong corrections are kept"); it checks the iPad's place against the saved room model before anything is placed, and closes placing for the room after three failed checks. `docs/AR-SESSION-RULES.md` is the source of truth for the numbers.
- **Coming back to a room depends on ARKit finding it again.** Every scan saves ARKit's map of the room. On a later visit (also after a restart) the camera screen ("Place with the Camera") starts from that map and asks you to look around slowly. Whether ARKit finds the room, and how long it takes, can only be shown on a real iPad. A room scanned before the map was saved cannot come back; you can still edit annotations and type new X/Y/Z positions in the 3D review screen.
- **`captured-room-data.json` (RoomPlan's raw capture data) is not saved.** On the iPad used for development, Apple's own encoder failed to save this optional file ("Invalid data"). The app logs this and continues; nothing else is affected, since this file is optional supporting data, not the room model itself.
- **Free personal team builds expire after 7 days** (see the Signing section above).

## 11. Troubleshooting

| Problem | Likely cause | What to do |
|---|---|---|
| The app will not open after installing, or stops opening after about a week | The developer profile is not trusted yet, or a free personal team build has expired (7 days) | Go to Settings > General > VPN & Device Management on the iPad and trust the profile. If a week has passed, reinstall from Xcode. |
| The app opens to "PhotographAir Needs LiDAR" | The iPad or iPhone does not have a LiDAR scanner | Use an iPad Pro or an iPhone Pro model. Look at the Demo Room shows the app's screens on the demo room; scanning genuinely needs the LiDAR sensor. |
| The app asks for camera access, or scanning fails because access was denied | Camera permission was denied | Go to Settings > Indoor Air Mapper on the iPad and allow camera access, then try again. Your project is not lost. |
| "The room model may not line up with the camera view" | The scan alignment check found that raycast samples do not agree with the finished room model closely enough (this can happen especially on short scans) | Scan the room again, moving slowly for at least 15 seconds. You can also choose to continue anyway, but positions may then be wrong. |
| Export fails with an error message | A file could not be written, encoded, or the finished ZIP failed validation | The error message tells you which file or step failed. Your project itself is unaffected and still saved; try exporting again, and check the iPad has free storage space. |
| A storage line appears | The app's on-disk storage could not be opened (for example the iPad is almost out of space) | Anything made while this line shows isn't kept. Free up storage space on the iPad and restart the app. |
| The "Scan Room" button is disabled | You are running the app in the iOS Simulator | This is expected: the Simulator has no LiDAR hardware, so scanning cannot work there (a device without LiDAR opens to the needs LiDAR screen instead). Use a real LiDAR iPad for anything involving scanning, and use the Simulator only for navigation, forms, export, and Settings. |

## License

The code is under the Apache License 2.0 (see `LICENSE` and `NOTICE`). The vent model the app carries is also on
[Hugging Face](https://huggingface.co/elioconnor/photographair-vent-detector). Work from CERN's CAiMIRA and Roboflow's
RF-DETR keeps its own Apache 2.0 license (in `IndoorAirMapper/Resources`).
