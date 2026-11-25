# Architecture

This describes how Indoor Air Mapper's code is organized and why, for anyone who needs to read or change it later. It assumes no prior familiarity with the codebase, but does assume you know basic Swift.

## The two layers, and why

The codebase has two parts:

1. **`Packages/IndoorAirMapperCore`**, a plain Swift package. It contains every data model, every calculation, all file reading and writing, and the export and ZIP logic. It imports only Foundation, `simd` (a math library for vectors and matrices), `OSLog` (for logging), `Compression`, `zlib`, `CoreGraphics`, `ImageIO`, `CryptoKit` (hashes for the lab's records) and `Darwin` (the iPad's steady clock for the CO2 readings). It never imports ARKit, RoomPlan, RealityKit, Vision, UIKit, or SwiftUI.
2. **`IndoorAirMapper`**, the app target. It contains the SwiftUI screens and every piece of code that needs a real Apple hardware framework: the camera, LiDAR, AR tracking, 3D rendering, and computer vision.

The design document that planned this app (spec §83) originally suggested one single app target. This project uses two instead, for one practical reason: the package's tests run with `swift test` in a few seconds, directly on a Mac, with no iPad and no Simulator. That is what makes it possible to write a failing test, watch it fail, write the code, and watch it pass, dozens of times a day, without ever waiting on a slow Simulator boot or plugging in a device. Anything that can be written without importing an Apple hardware framework belongs in the package; the app target holds only what truly needs one, plus the screens themselves.

## Folder map

```
roomMapper/
├── project.yml                     XcodeGen definition (source of truth for the Xcode project)
├── IndoorAirMapper.xcodeproj       generated from project.yml, committed so the project opens directly
├── Config/Signing.xcconfig         team ID and bundle ID for code signing
├── Packages/IndoorAirMapperCore/
│   ├── Sources/IndoorAirMapperCore/
│   │   ├── Models/        Data types: Project, RoomRecord, annotations, provenance, errors
│   │   ├── Geometry/      Room geometry, derived metrics, camera math, scan alignment, the frame monitor
│   │   ├── HVACDetection/ Candidate scoring, tracking, the room rules, the picture look, the detector's settings
│   │   ├── HVACAnswers/   The user's answers about vents, what is learned from them, marks made during the scan
│   │   ├── Airflow/       The qualitative airflow estimator
│   │   ├── Openings/      The states of doors and windows over time
│   │   ├── Placement/     Where a sampler should stand (docs/PLACEMENT-GUIDANCE.md)
│   │   ├── Persistence/   The on-disk and in-memory project stores, world map and dataset picture files
│   │   ├── Export/        ZIP writing and reading, CSV export, the export package builder, the 3D model exports
│   │   ├── Presentation/  Form validation, number parsing, the annotation editor, every user text (AppMessage), release notes
│   │   ├── Sensors/       The CO2 sensor (Aranet4): readings, sessions, the log, the fresh air method
│   │   ├── Risk/          The CAiMIRA port behind the beta infection estimate (docs/CAIMIRA.md)
│   │   ├── Sync/          Sending to the lab (docs/SYNC.md)
│   │   ├── VentsMovedIn/  Moving a vent saved outside the room model into it (task b85)
│   │   ├── Fixtures/      The built-in "Demo Classroom" sample project
│   │   └── Support/       Shared small pieces: schema version, JSON coding, logging, feature flags
│   └── Tests/IndoorAirMapperCoreTests/   one test file per area above, plus JSON fixtures
├── IndoorAirMapper/                the app target (SwiftUI, ARKit, RoomPlan, RealityKit, Vision)
│   ├── App/                App startup, the shared environment of services, feature flag storage
│   ├── AR/                 The single shared ARSession and the raycast service
│   ├── RoomScanning/       RoomPlan capture and the scan alignment gate
│   ├── HVACDetection/      The live pipeline: rectangle search, trained vent detector, Vision's labels of each picture, feeding the package's tracker
│   ├── Placement/          The on-device language model's part in placement suggestions
│   ├── Airflow/            Turns an AirflowEstimate into 3D arrows and lines to draw
│   ├── Rendering/          RealityKit scene building for the 3D review
│   ├── Resources/          The trained vent detector, release notes, licenses, pictures
│   └── Views/{Projects,Scan,Annotate,Review,Export,Settings,Shared}/   one folder per screen, and the parts they share
├── IndoorAirMapperUITests/         UI tests that drive the app in the Simulator
└── docs/
```

## Which service does what

| Service | Lives in | Responsibility |
|---|---|---|
| `ProjectStoring` (protocol), `ProjectStore`, `InMemoryProjectStore` | Package, `Persistence/` | Reads and writes projects, rooms, annotations, geometry, airflow settings, and raw artifact files (RoomPlan JSON, USDZ, world maps). `ProjectStore` is disk-backed and used by the real app; `InMemoryProjectStore` is used by tests and UI tests, and by the live app as a fallback when its storage can't be opened (the projects screen then says so). |
| `ProjectExporting` (protocol), `ExportService` | Package, `Export/` | Builds a validated ZIP export of a whole project. |
| `AnnotationEditor` | Package, `Presentation/` | The single place where samplers, HVAC features, measurements, reference points, and photos are added, edited, or deleted. Every screen that changes annotations goes through it, so there is exactly one code path that can corrupt or lose annotation data, and it is the one that is most thoroughly tested. |
| `HVACCandidateTracker`, `HVACCandidateScorer`, `GrilleTextureAnalyzer` | Package, `HVACDetection/` | Turn a stream of rectangle observations from the camera into stable, scored HVAC candidates, without ever touching a camera or a frame themselves. |
| `AirflowEstimating` (protocol) | Package, `Airflow/` | Turns room geometry and HVAC positions into a qualitative arrow-and-streamline picture. Produces no numbers that look like a measurement. |
| `ARSessionManager` | App, `AR/` | Owns the single shared `ARSession` (see below). |
| `HVACDetecting` (protocol), `HVACDetectionPipeline` | App, `HVACDetection/` | Runs Vision's rectangle search, and the trained vent detector when its switch is on, on one camera frame at a time, gives each candidate's picture Vision's labels, and hands candidates to the package's tracker. |

## Protocols, and why they exist

Every service the rest of the app depends on is declared as a Swift `protocol` (`ProjectStoring`, `ProjectExporting`, `AirflowEstimating`, `HVACDetecting`, and so on), with at least one real implementation and one mock or in-memory implementation. This is what makes it possible to build and test a screen, like the Export screen or the 3D review, without a live AR session, a real LiDAR scan, or even an iPad: the screen is handed a mock through `@Environment(AppEnvironment.self)`, and it cannot tell the difference. Views never contain this kind of decision themselves; they only display what a service handed them.

## How data flows from scan to export

1. **Scan.** RoomPlan's capture view produces a `CapturedRoom`, Apple's own format for a finished room scan. The app converts this, once, into an app-owned `RoomGeometry` (walls, doors, windows, openings, floors, and furniture, each as a simple box or rectangle with a full 3D transform). `RoomGeometry` is what every other part of the app reads; `CapturedRoom` and the room's USDZ 3D model are still saved untouched alongside it, in case something later needs Apple's own richer representation.
2. **Annotate.** Every sampler, HVAC feature, measurement, and reference point is added through `AnnotationEditor`, which saves immediately through `ProjectStoring`. There is no "Save" button to forget: the app saves at every meaningful point, so a force-quit never loses confirmed data.
3. **Review.** The 3D review screen reads `RoomGeometry` and the current annotations and draws them with RealityKit. Edits go through `AnnotationEditor`. The one change it makes on its own: opening a room moves a vent saved outside the room model into it and saves that (task b85, `vent-moves.json`).
4. **Export.** `ExportService` reads the stored project (never writes to it), builds a versioned JSON and CSV representation of everything (its own export types for the main files; several internal types, among them `AnnotationProvenance`, `RoomGeometry`, `RoomLocation` and the CO2 sessions, are written as they are, so a new field on one of them changes the export and must be added to EXPORT-FORMAT.md, as `provenance.suggestion` was after the audit of 2026-11-24), zips it, then re-opens and validates the ZIP before handing it back. See `docs/EXPORT-FORMAT.md` for the exact file list.

## The shared AR session rule

One of the most important rules in this codebase: the entire app uses a single `ARSession`, for RoomPlan scanning, scene reconstruction, sampler and HVAC placement, measurement, and reference photo poses. Starting a second `ARSession`, or restarting the shared one, would silently move every future annotation into a different coordinate system than the room scan, which would put samplers and vents in the wrong place in the finished model without any error being raised.

What was actually learned building this on a real iPad (an iPad Pro 11-inch, 2nd generation, iPadOS 26.5): running a brand new `ARWorldTrackingConfiguration` after a scan resets tracking from nothing, which is worse than keeping the session RoomPlan already had running. So instead of the fresh configuration the original design called for, the app keeps a marker anchor on the scan's origin and continuously verifies and restores it. RoomPlan also sometimes reported a room turned about 73 to 80 degrees from the true camera coordinate frame, especially in short scans; the app now checks for this directly after every scan by comparing raycast hits against the finished room model, and blocks placing annotations if they disagree too much.

The full set of rules for any code that touches ARKit, RoomPlan, or RealityKit in this app, along with the exact accuracy numbers, lives in [`docs/AR-SESSION-RULES.md`](AR-SESSION-RULES.md). That file was written and is kept up to date by the scanning work; read it before changing anything in `IndoorAirMapper/AR/`, `IndoorAirMapper/RoomScanning/`, or the live HVAC detector.

## Provenance: the vocabulary

Every stored position and classification carries a record of how it was determined, so observed, user-entered, and estimated data are never mixed up as if they were equally certain (spec §4, §73):

| Field | Meaning |
|---|---|
| `placementMethod` | How a position was found: `lidarRaycast` (aimed at a surface with the iPad during the scan), `visionProjection` (found in the camera image and projected onto the scanned surface), `manualEntry` (typed in), `roomModelTap` (placed on the saved 3D room model without AR), or `fixture` (demonstration data). |
| `classificationMethod` | How a type was decided: `userConfirmed` (a person chose the type after an automatic detection), `aiSuggestedUserConfirmed` (software suggested it and the person kept it), `userEntered` (chosen directly by a person), or `unclassified`. |
| `detectionMethod` | How a feature was found: `visionRectangle` (automatic rectangle detection), `manual`, or `notApplicable`. |
| `estimated` | `true` when the value is an estimate rather than something observed. |
| `trackingQualityAtPlacement` | The AR tracking quality at the moment a position was recorded: `normal`, `limited`, `notAvailable`, or `unknown`. |

Two optional keys say more: `placedAfterRelocalization` (a position placed on a later visit, after the app found the room again from its saved map) and `markedDuringScan` (a vent whose outline the person tapped during the scan). The export format page lists them all.

For an automatically found HVAC feature, its heuristic confidence is exported separately as `detectionConfidence`, always as the word `low`, `medium`, or `high`, never as a percentage or probability (spec §31): a score is a judgment about how confident the app's heuristic is, not a measured fact, so it belongs in provenance-like territory rather than being reported as if it were data.

## Feature flags

`FeatureFlags` (in the package) is a small set of on/off switches. The app keeps the researcher's chosen settings across launches (in `FeatureFlagStorage`, using `UserDefaults`), so a feature switched off in the field stays off (spec §92). A stored setting that lacks the key of a newer switch reads it as the default.

| Switch | Default | Where |
|---|---|---|
| Find vents during the scan (`automaticHVACDetection`) | on | Settings > Diagnostics > Developer (shown after 8 taps on the version line) |
| Estimated Air Movement | on | Settings > Diagnostics > Developer (shown after 8 taps on the version line) |
| Air movement streamlines (`airflowStreamlines`) | on, no switch since design D; not read (Less in the Airflow tab draws fewer lines) | stored only |
| Save vent pictures (`hvacTrainingDataCapture`) | off (it is opt-in, since it saves extra images to disk) | Settings > Research pictures |
| Vent type suggestions | on | Settings > Vent types |
| World map saved with each scan (`worldMapPersistence`) | on, no screen switch | stored only |
| Show vent outlines during the scan | on | Settings > Diagnostics > Developer (shown after 8 taps on the version line) |
| Trained vent detector | on | Settings > Diagnostics > Developer (shown after 8 taps on the version line) |
| Save scan pictures (`datasetFrameCapture`) | on | Settings > Research pictures |

Automatic HVAC detection and qualitative airflow are treated as **experimental**, while project creation, scanning, sampler placement, manual HVAC placement, saving, and exporting are treated as **core** (spec §135). If an experimental system throws an error or its flag is off, the app hides that feature and the core workflow keeps working: automatic HVAC failing still allows manual HVAC placement, airflow failing just hides the airflow view, and so on (spec §134).

## Rules of the HVAC candidate detection

The numbers are in `HVACDetectionConstants` and `HVACAnswerLearningConstants` in the package.

- **In a wall, the floor, or the ceiling (task 36).** With a room model, `HVACCandidateRoomRules` keeps a candidate only when its center is within 0.10 m of a wall or the ceiling and it faces into the room from it (within 35 degrees), or at most 0.15 m above the floor (any depth under it, so a register a scan put a little below the floor still counts). Near the floor the measured normal is not trusted: the candidate lies on the floor, or on the foot of a wall when it faces that wall, and takes that surface's normal. A candidate on a window, a door, or an opening is out, and so is one inside the box of a piece of furniture or within 0.05 m of it (stairs are not furniture). A room without a room model keeps the behavior from before. Task 67: a candidate on a wall (its normal within 20 degrees of level) whose center is within 0.15 m of a wall is kept even inside a furniture box that reaches the wall (a wall return behind a sofa); its folded Why says "Behind furniture".
- **Size (task 36).** The longer side is at least 0.12 m and the shorter at least 0.05 m. A candidate seen many times keeps the largest rectangle it saw at least 3 times, not the mean of all sightings: the camera sees parts of a vent (the slat groups of a register) as rectangles of their own. A part merges with the whole when it lies inside it and each side is at least a third of the whole's.
- **Long shapes (task 40).** The rectangle search admits shapes down to a ratio of 0.1 (was 0.2): registers are 2 by 10 to 4 by 14 inches. A candidate longer than 1.5 m (a baseboard, the edge of a board) is set aside as too large; one on a door is out as before.
- **Parts that belong together (task 40).** Groups of slats of one register lie in a row: rectangles in one line in one plane, whose shorter sides agree within 30 percent and whose gaps are under 0.06 m, are one with the size of their union (`HVACPartUnion`). This joins separate candidates in the list (the others are set aside as `partOfAnother`) and, in the tracker, the spots at which one candidate was seen. Task 55: in the list, parts join only when each has grille structure (a grille score of 0.3 or more), or when none has the size of a ceiling tile and their union is at most 1.5 m, so plain tiles in a row stay tiles; the size limit and the tile rule run again on what was joined. A ceiling tile without grille structure around a smaller candidate with it is set aside as `ceilingTileAroundAnother`; a larger one with grille structure (a square diffuser around its core) is the vent, and the smaller one is its part. In the tracker, two spots of one size that overlap by more than half a part are one part whose center drifted, not two parts.
- **A picture is not a vent (task 40).** From each candidate's thumbnail the app computes how many colors it has (0 to 1) and whether it has a frame (`HVACThumbnailFacts`); both are kept in the file and in the answers. Many colors take up to 20 points away by degree (none at 0.2, all at 0.6); a frame around a colorful inside 10 more. A white or wooden grille loses nothing.
- **The middle of a wall (task 40, the controller's choice from common practice).** A candidate in a wall more than 0.5 m above the floor and more than 0.5 m under the ceiling loses 10 points, unless its grille score is 0.5 or more.
- **The same thing twice (task 36).** Candidates within 0.25 m of each other on the same surface are one; the one seen more often stays.
- **Set aside, not deleted (task 36).** A candidate that is out is kept in `hvac-candidates.json` as seen but not shown, with its reason (`setAsideReason`).
- **Fixed score table.** `HVACCandidateScorer` scores each candidate. An up-facing rectangle at the floor gets minus 40, except a floor register: a grille score of at least 0.35 (task 36, was 0.5), a longer side of 0.15 to 0.60 m, and a shorter side of 0.05 to 0.35 m; its short side is not "too small". Tiles, mats, and rugs keep minus 40. A surface at furniture height gets minus 30. The grille pattern counts by degree: nothing at a score of 0.20, all 10 points at 0.50, straight in between. The number of sightings counts by degree too: up to 15 points at 30 sightings.
- **The list (task 36).** At most 6 candidates in the first list, best first (ceiling, then high on a wall, then by score); the rest and the low ones are under "Less likely", closed. An unsteady position no longer moves a candidate there, and no note says so.
- **A vent added by hand finds what the app saw (task 36).** Placed within 0.5 m of a candidate, shown or not, the form offers its picture and size (`HVACSeenCandidateFinder.candidate(near:among:)`). Taking them records the answer as confirmed.
- **What is learned from answers.** Confirmed candidates, rejected ones, and vents placed by hand are kept in `hvac-answers.json`, one file for the whole app. After 8 answers, `HVACAnswerModel` moves a candidate's score up or down by its surface, size, and grille pattern, at most 30 points. The fixed table itself does not change. A rejection the user took back with "Bring Back" counts as no answer. Answers given before the file existed are taken over once, on the first launch.
- **What the room remembers.** A candidate within 0.3 m of a saved vent is not offered (`HVACAnswerLearningConstants.roomMemoryRadiusMeters`; the tracker's join with a saved vent below uses 0.35 m). A candidate within 0.3 m of a rejected one, facing within 30 degrees, is not offered as new; it is listed as "Rejected before" and can be brought back. Rejections are compared only with positions of the same scan (the room's `scanCompletedAt`), because a rescan has a new coordinate frame.
- **Known limit.** Rejections written before task 33 have no scan date. They are still compared with every scan of the room, so after a rescan such an old record can hide a thing at the same numbers.
- **A detector box is laid on one surface (task 65).** The trained vent detector's boxes take the corners of a rectangle found inside them, or are raycast once at their center and laid on that plane at their picture size, so a corner never lands on the wall behind. Details: docs/VENT-DETECTOR.md.
- **A floor register at the foot of a wall (task 65).** A candidate facing up whose center is within 0.20 m of a wall and 0.25 m of the floor is a floor register and keeps the floor's direction.
- **The same vent after it is saved (task 65).** Once a vent is confirmed or placed, listed candidates within 0.35 m of it are set aside as `joinedWithConfirmedVent` and kept in the file with that reason.
- **Candidates seen but not shown.** Candidates that were seen but never offered are kept in the room's `hvac-candidates.json` (status `seenNotShown`, at most 200), so a vent placed by hand later can still be matched to them. The review list never shows them.

## Adding another source of HVAC candidates

The automatic HVAC detection (spec §42) has two sources of candidates. Apple's Vision rectangle search looks for rectangles in the ordinary camera image. The trained vent detector (RF-DETR Nano with one class since build 93, a Create ML detector with six shape labels until build 92; docs/VENT-DETECTOR.md) proposes boxes. Both go through the same steps: filtering and scoring with room geometry (height above the floor, whether they are near the ceiling, and so on), and the tracker. (Until build 87 MobileCLIP's look at the picture counted too; the app no longer carries that model, docs/MOBILECLIP.md.) A further source can be added the same way: turn one camera image into a list of candidate boxes in `IndoorAirMapper/HVACDetection/`, with a new `source` value. Everything downstream (tracking candidates over time, scoring them, deduplicating them, and letting a person confirm or reject them) lives in the package and does not need to change.

## Where a future CFD export would attach

The app's HVAC and airflow data models already carry fields for a future, more rigorous computational fluid dynamics (CFD) integration (spec §69, §175): `measuredVelocityMetersPerSecond`, `measuredFlowCFM`, `temperatureCelsius`, and `pressurePascals` exist on `HVACAnnotation`, always `nil` in this version, reserved for real instrument readings rather than estimates. A CFD export or import would read `RoomGeometry` (for the room's boundary) and the confirmed HVAC positions and dimensions as its boundary conditions, and could write measured or simulated values back into those reserved fields, or into a new export document alongside `airflow.json`, without needing to change how rooms, samplers, or vents are stored.
