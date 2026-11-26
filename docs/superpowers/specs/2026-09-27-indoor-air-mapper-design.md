# Indoor Air Mapper: Implementation Design

Date: 2026-09-27
Source spec: `docs/spec/indoor-air-mapper-spec.md` (Eli's 178 section build specification, referenced below as "spec §N")

This document does not restate the spec. It records the decisions needed to turn the spec into code, the answers Eli gave on 2026-09-27, and the places where the implementation differs from the spec's suggestions and why.

## 1. What we are building (understanding)

A native iPad app for field researchers. They scan a room with the iPad's LiDAR, mark where air samplers and HVAC vents are, take reference photos, review everything in 3D, and export a ZIP of machine-readable files. Everything stays on the iPad unless exported.

Success means this path is reliable: scan, place sampler, mark HVAC, review in 3D, save, reopen, export (spec §171). Automation and airflow visuals are extras that must never put that path at risk (spec §135, §176).

## 2. Eli's answers (2026-09-27)

| Question | Answer | Consequence |
|---|---|---|
| iPadOS on the field iPad | iPadOS 26 | Minimum deployment target iPadOS 18.0 |
| Signing | Hoped for a "a second developer team" team | No such team is signed into Xcode on this Mac. Signing lives in `Config/Signing.xcconfig`, defaulting to the a free personal team `` with bundle ID `edu.wisc.pathology.IndoorAirMapper.dev`. Switching teams is a one line change. |
| LiDAR iPad connected this session | No | Device checkpoints (spec §110) cannot be run by the agent. They are delivered as `docs/DEVICE-TEST-CHECKLIST.md` for Eli to run. |
| Optional extras | Airflow Level 1 streamlines, HVAC training-data capture | Both built. ARWorldMap relocalization and tap-to-place in the 3D review are NOT built. |

## 3. Environment facts that shaped the design

- Xcode 26.6, Swift 6.3, iOS 26.5 SDK, XcodeGen 2.44.1 installed.
- No iOS Simulator runtime was installed at the start of the session (Eli started installing one).
- No LiDAR device available.

So the design must let most of the app be tested on the Mac with no simulator and no device.

## 4. Decisions

### D1. Two layers: a pure Swift package plus the app target

```
roomMapper/
├── project.yml                     XcodeGen definition (source of truth for the Xcode project)
├── IndoorAirMapper.xcodeproj       generated, committed so the project opens with a double click
├── Config/Signing.xcconfig
├── Packages/IndoorAirMapperCore/   pure logic, no ARKit/RoomPlan/UIKit imports
│   ├── Sources/IndoorAirMapperCore/
│   │   ├── Models/  Geometry/  HVACDetection/  Airflow/
│   │   ├── Persistence/  Export/  Fixtures/  Support/
│   └── Tests/IndoorAirMapperCoreTests/
├── IndoorAirMapper/                the app (SwiftUI, ARKit, RoomPlan, RealityKit, Vision)
│   ├── App/  AR/  RoomScanning/  HVACDetection/  Airflow/
│   ├── Views/{Projects,Scan,Annotate,Review,Export,Settings}/
│   └── Resources/
├── IndoorAirMapperUITests/
└── docs/
```

This differs from spec §83, which suggests one target. Reason: the package runs its tests on the Mac with `swift test` in seconds, with no simulator and no device. That is what makes test-first development possible here. The folder names inside both layers follow spec §83, so every service the spec names still exists under the same name.

Rule: anything that can be written without importing ARKit, RoomPlan, RealityKit, Vision, or UIKit goes in the package. The app target holds only what needs those frameworks, plus views.

### D2. App-owned room geometry

RoomPlan's `CapturedRoom` cannot be built by hand, so it cannot be used in fixtures, Mac tests, or the simulator. The app converts `CapturedRoom` once, right after the scan, into an app-owned `RoomGeometry` (walls, doors, windows, openings, floors, objects, each with a full transform and dimensions). The 3D review, derived metrics, airflow, and export all read `RoomGeometry`.

The original `captured-room.json`, `captured-room-data.json`, and `room.usdz` are still saved untouched (spec §15 to §17). `RoomGeometry` is saved as `room-geometry.json` next to them. This also satisfies spec §72 (stable app-owned schema).

### D3. One shared ARSession, frames by polling

`ARSessionManager` owns the only `ARSession`. `RoomCaptureView(frame:arSession:)` receives it. When the scan ends the app calls `stop(pauseARSession: false)` and then runs its own world-tracking configuration (scene reconstruction with classification, plane detection) WITHOUT reset options, which keeps the world origin. The annotation screen's `ARView` is handed the same session.

RoomPlan may take over the session's delegate during capture. So the HVAC pipeline never depends on delegate callbacks. It polls `session.currentFrame` on a timer (about 2 per second). This is also the "frame throttler" of spec §45. Frames are processed and released, never stored (spec §150).

### D4. HVAC candidate scoring happens in two steps

During the scan, floor and ceiling heights are not known yet. So:

1. While scanning: Vision rectangles are projected to 3D by raycasting the four corners, then merged by the tracker (spec §32, §33). Only geometry and stability are tracked.
2. After the scan: the scorer scores each stable candidate using floor and ceiling heights from `RoomGeometry` (spec §30, §31).

Scores are shown only as "low", "medium", "high" (spec §31). Rejected candidates are remembered per room so they do not reappear (spec §166).

The "grille-like structure" factor is a small pure function over the luminance samples inside the rectangle (counting regular light/dark alternation). It lives in the package and is tested with synthetic images.

### D5. Persistence

An actor `ProjectStore` implements `ProjectStoring`, using the folder layout of spec §70 under `Application Support/Projects/`. Every JSON root has `schemaVersion` (spec §71). Every write is atomic: encode, write a temp file, decode it back to validate, then replace (spec §95). Decoding goes through `SchemaMigration`, which reads the version first and refuses unknown versions with a clear error (spec §96).

Saves happen at each point listed in spec §94. There is no "Save" button that the user must remember.

### D6. Export and ZIP without third party code

Foundation has no ZIP writer on iOS. The package contains a small `ZipArchiveWriter` and `ZipArchiveReader` (stored and deflate entries, CRC32 from zlib, deflate from the Compression framework). No third party dependencies are added.

Export flow: build a staging folder, write export models (stable schema, not the internal structs), CSVs, README.txt, copy room files and photos, zip it, then re-open the ZIP with the reader and validate it (spec §81). A failed validation throws and deletes the partial archive. The stored project is only ever read during export (spec §134).

`room.usdz` is required for every room whose geometry came from RoomPlan. Demo rooms have no USDZ and the manifest says so explicitly.

### D7. 3D review

RealityKit `RealityView` with a virtual camera (iPadOS 18+). The room is drawn from `RoomGeometry` as simple boxes, which gives per-category visibility toggles (spec §54) for free. Orbit, zoom, pan, reset, top view, and perspective view are driven by an `OrbitCamera` value type whose math lives in the package and is unit tested.

### D8. Editing without live AR

Tap-to-place in the 3D review was declined. After a project is reopened there is no live AR alignment (relocalization was also declined), so in the review screen annotations can be edited (all metadata, plus position as typed X/Y/Z values) and deleted. An annotation whose position was typed gets `placementMethod: manualEntry` so it is never confused with a LiDAR raycast (spec §4).

In the live AR session (same session as the scan), Move means "aim and place again" and Rotate is a yaw stepper.

### D9. Concurrency and language mode

- Package: Swift 6 language mode. Models are `Sendable` value types. The store is an actor.
- App: Swift 5 language mode with `SWIFT_STRICT_CONCURRENCY = complete`, so concurrency problems show up as warnings that must be dealt with (spec §100) without ARKit's non-Sendable types blocking the build.
- Views and view models are `@MainActor`. Vision, JSON, USDZ export, and ZIP run off the main actor (spec §88).

### D10. Feature flags

`FeatureFlags` is a small struct held by `AppEnvironment` (defaults: automatic HVAC on, airflow on with Level 1 on, training-data capture off, world map persistence off and unimplemented). Experimental systems are wrapped so that a thrown error or a disabled flag hides the feature and leaves the core workflow working (spec §92, §134, §135).

### D11. Demo data and mocks

`DemoClassroom` in the package builds the sample project of spec §148 (1 room, 2 samplers, 2 supplies, 1 return, 1 window, 1 door). It can be installed into any store. It is used by tests, by UI tests, and by a "Load Demo Project" button in Settings. JSON fixture files (spec §109) are generated from it and checked in, with a test that they still decode.

`InMemoryProjectStore` (package) is the mock store. `MockHVACDetector` and `MockRoomCaptureService` live in the app target (spec §108).

### D12. Not built (by decision)

ARWorldMap relocalization, tap-to-place in review, multi-room merging with `StructureBuilder`, Core ML detection, photogrammetry, CFD, cloud anything (spec §158, §159). The `worldMapPersistence` flag and the `world-map.data` file slot exist so the feature can be added later without a schema change.

## 5. Verification strategy

| Layer | How it is verified in this session |
|---|---|
| Package logic | `swift test` on the Mac, test-first |
| App compiles against the real iOS SDK | `xcodebuild build` for `generic/platform=iOS` with signing disabled |
| Navigation, persistence, review, export UI | iPad simulator run, UI tests, screenshots (once the simulator runtime finishes installing) |
| RoomPlan, raycast, Vision on live frames, share sheet to Files | NOT verifiable this session. `docs/DEVICE-TEST-CHECKLIST.md` lists the exact steps for Eli (spec §110, §160 to §169). |

The final report will state plainly which items were verified and which were only compiled.

## 6. Risks

| Risk | Mitigation |
|---|---|
| AR code compiles but misbehaves on device | Keep AR code thin, keep logic in the tested package, log with OSLog, diagnostics panel (spec §91), device checklist |
| RoomPlan owns the ARSession delegate | Frame polling (D3) |
| Vision rectangle noise | Stability threshold, dedup, rejected-region memory, scoring, always-available manual path |
| Parallel agents produce mismatched interfaces | All shared types and protocols are fixed in the plan before any parallel work starts |

## 7. Changes made during implementation

This section is written after the fact (Task 15b), once real device evidence existed to compare against the plan above. "Evidence" cites the task report or ruling that established the fact; see `.superpowers/sdd/2026-09-27-indoor-air-mapper/progress.md` for the full ledger of rulings.

| Design said | Built instead | Why | Evidence |
|---|---|---|---|
| D3: after the scan, run a fresh `ARWorldTrackingConfiguration` with no reset options | Run a copy of the configuration RoomPlan was already using, keep a marker anchor on the scan's origin, and continuously verify and restore that origin | On the real iPad, running a brand new configuration restarts tracking from nothing, which is worse than keeping RoomPlan's own configuration going | Task 10 device session; `docs/AR-SESSION-RULES.md` |
| Spec §42: `HVACDetecting` takes an `ARFrame` | Takes a `CVPixelBuffer` and a `CGImagePropertyOrientation` | `ARFrame` is not `Sendable`, and holding one alive while Vision processes it starves ARKit's frame pool | Task 13 report |
| Spec §83: one Xcode target | A pure Swift package (`IndoorAirMapperCore`) plus the app target | Tests run on the Mac with `swift test` in seconds, with no simulator or device, which is what made test-first development practical for every task | Design decision D1 (this document, written before implementation started) |
| Spec §59: the airflow disclaimer has only a Continue button | Continue and Cancel | A person must be able to decline an experimental overlay rather than being forced through it | Ruling in progress.md; surfaced to Eli in the final report as a deliberate deviation from the spec's mockup |
| HVAC `detectionScore` (0 to 100) is exported | Exported instead as `detectionConfidence`: `low`, `medium`, `high`, or `null` | Spec §31 requires that a heuristic score never be presented as if it were a probability or percentage | Ruling in progress.md; `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/HVACDetection/HVACConfidenceLevel+Score.swift` |
| Spec §11: rooms can be rescanned | A room that already has annotations cannot be rescanned in place; "Scan as New Room" is offered instead | A rescan produces a new coordinate frame, which would silently move every existing annotation to the wrong place, since positions are not automatically re-aligned between scans | Task 10 device session; `docs/AR-SESSION-RULES.md` rule 10 |
| (not in the original design) | An alignment check runs after every scan (raycast samples on walls compared against the finished room model), and "Finish Room" was disabled for the first 12 seconds of every scan (removed in task 109 at Eli's request: Finish Room now asks first when the walls or the floor were barely seen, and the check after the scan still catches a turned model) | On the real device, 7 of 11 eight-second scans produced a room model turned 73 to 80 degrees from the true camera frame, with nothing artificial injected; 0 of 3 fifteen-second scans did. The alignment check caught all 7 turned scans and blocked placing in them | Task 10 device session; `docs/AR-SESSION-RULES.md` |
| (not in the original design) | Feature flag toggles (automatic HVAC, airflow, and so on) are saved and reloaded across app launches | A feature switched off in the field must stay off after the app restarts, matching the intent of spec §92 | Ruling in progress.md; `IndoorAirMapper/App/FeatureFlagStorage.swift` |
| (not in the original design) | A ZIP writer and reader (`ZipArchiveWriter`, `ZipArchiveReader`) are implemented directly in the package | No third-party code is allowed, and iOS has no built-in ZIP writer | Design decision D6 (this document, written before implementation started) |

Two smaller points worth recording here even though they were already called out in this document before implementation began: D1 (the two-layer split) and D6 (the in-package ZIP implementation) both turned out exactly as planned, and are listed above only because Task 15b's brief asked for the complete comparison table rather than just the surprises.
