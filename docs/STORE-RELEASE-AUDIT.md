# PhotographAir public release audit

**Status: superseded by the recheck below (task 138, build 103).** This audit's first verdict, for build 90, was to hold public submission. The audit started from build 90 at `3ec2a99a` on `build-2`, the current integration branch. The repository's `main` was still at build 62. The changes below are on `codex/store-release-audit`. The build 90 TestFlight archive and the release branches were left in place.

Twenty independent reviewers inspected the same source snapshot. The test runs used BuildQueue and synthetic fixtures. The existing TestFlight gate and the independent audit runs are listed separately so a passing older run cannot be mistaken for evidence about a changed binary.

## Recheck for version 1.0 (task 138, 2026-11-28, build 103)

Every "Still open" item, pass and gate above was checked again against build 103's code. Builds 91 to 103 fixed most of
the code items: partial CO2 history (211e2e67), session save failures (d8ead9f9), room volume for irregular rooms
(781eaad1), positions after a floor height correction (2cdaafae), explicit vent marks (400b75df, fab74398), one frame
counted twice (e4dff5ed), old pictures on a newer pose (6b791603), versioned airflow (22943247), late Bluetooth
callbacks (ffdc4269, 7c11db0c), stale sensors, the demo kept out of the lab and repaired after an interruption
(bfeeb587), double taps on Scan as New Room, and quiet test skips (76d6bed6). Task 138 added two: deleting a project
cancels the big uploads the system still holds for it (a5fb7390), and Diagnostics no longer shows rows nothing fills in
(f0e69fdc).

Still open in code, all low: the AppLogs index row has no retry of its own; the Aranet4 V1 log read writes its command
before notifications are confirmed on; closing the scan after Scan as New Room lands on the old room; one floor and one
ceiling height per room in the vent rules; parts of pass 13 accessibility; a dataset
picture written as Scan Again starts can share a number. The lab redirect contract, the narrowed key role, signed
device checks, provenance and the store listing stay with the owner and the lab. The full table is in the task 138
report in the controller's ledger.

Task 143 closed the pass 12 placement items: both throws of a two-way vent in the facts, a vent of unknown type kept out
of the facing, walls between a vent and the spot (the way round them), a register set into its own cabinet, the device
sitting fully on its top at the suggested facing, and grids bounded for rooms saved with sizes no room has
(docs/PLACEMENT-GUIDANCE.md).

## Review handoff

| Area | Repaired in this branch | Still open |
|---|---|---|
| Lab upload | An HTTP 405, 409, or unverified 403 leaves the exact file pending. Staged bytes must match their planned checksum. The app sends known research files, removes sensitive fields from old scan sidecars, and keeps unchecked photo annotations and references local. The foreground client rejects redirects and applies cellular and Low Data Mode preferences. | Verify a real submission-only account and an affirmative duplicate response. Previously false receipts and data already received by the lab need separate reconciliation. A project deletion can leave a queued system upload. The background session follows redirects independently of the foreground delegate. Log files and their index rows still need independent retry state. |
| Picture approval | The grid keeps direct tap-to-mark and automatic suggestions. An optional preview shows the whole image. Done approves all pictures marked to go and preserves holds. Earlier decisions carry forward, and an unreadable decision file blocks project export and preserves its contents. Research Pictures ZIPs keep independent paths, verify staged picture approvals, and strip private photo annotations. | Verify the preview, second-scan reminders and actual sharing on real devices. Bring the hosted privacy page up to date before submission. |
| Scans and placement | RoomPlan and optional ARKit map operations have deadlines. Markerless maps are rejected. Replacement clears the completed state before removing old artifacts. An invalid vent no longer writes a reference image. Scan locations are committed with the capture that acquired them. Closing a capture before completion leaves its location unsaved. | Verify real permission and camera transitions, including denied location on replacement and handoff under a stalled disk write. Correct live-to-saved positions after a floor-height correction. Preserve explicit vent marks through candidate merging and safe reloads. |
| CO₂ and scientific results | History timestamps are tied to the sensor age read. Failed reading writes leave recovery pending. A sensor interval change requires a durable backup, and a newer session schema is held without rewriting it. Both confidence bounds now count toward the precision label. | Handle partial history and retries without overwriting valid live CO₂. Surface session JSON write failures. Correct volume for irregular rooms. Review the claim of outdoor air and the beta risk model's occupancy and duration assumptions before public use. |
| Export and room editing | ZIP outputs with the same filename have independent URLs. CSV notes can contain pasted CRLF line breaks. Windows-reserved room names are adjusted. Room edits are serialized and pending values are flushed before a reload. | Validate representative USDZ files in receiving apps, and run the share sheet end to end on hardware. An edit still needs time to reach disk before a hard kill. |
| Distribution | The script has an explicit public upload choice with confirmation and archive export validates the requested identity. Release ignores the three test launch overrides, and since task 100 (audit APP-5) also `-putFrameBack`, `-useMockRoomCapture`, the room location switches and `-uiTestingSlowConfirmation`. Ordinary startup and privacy navigation have a smoke test. | Record test-to-archive provenance, test the signed candidate on hardware, verify the live listing, and choose whether public launch includes lab sync. |
| Research viewer | Each picture matches only its exact version's sidecar. | Align viewer CO₂ sensor, time and missing-data semantics with the app. Surface failed reads, and use blinded, randomized human labeling for accuracy estimates. |

## Twenty independent passes

| Pass | Perspective | Evidence and follow-up |
|---|---|---|
| 01 | Persistence and migrations | Interrupted replacement, future session data, and location ownership were addressed. Handle session-save failure and guard multiple taps during Scan as New Room. [Scan saver](../IndoorAirMapper/RoomScanning/ScanResultSaver.swift) |
| 02 | Lab delivery and retries | Ambiguous upload receipts, stale hashes and legacy sidecar disclosure were addressed. Test independent AppLogs row recovery and reconcile old false receipts. [Delivery rules](../Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Sync/RefusedPutRule.swift) |
| 03 | Privacy and consent | Source policy and shipped policy matched at baseline. Approval and annotations were repaired. Verify existing backups, server retention and deletion, and the hosted policy. [Privacy policy](PRIVACY-POLICY.md) |
| 04 | RoomPlan and AR session | Added startup and processing deadlines, a deadline for optional map capture, and map marker checks. Test close and immediate reopen in the same room on an iPad. [Room session](../IndoorAirMapper/RoomScanning/RoomSessionController.swift) |
| 05 | Aranet and Bluetooth | Corrected timestamps and difficult write paths. Partial history, late disconnects from an older peripheral, V1 notification subscription ordering, and stale discoveries remain. [Aranet scanner](../IndoorAirMapper/Sensors/AranetScanner.swift) |
| 06 | ZIP, CSV and USDZ | Repaired colliding ZIP output, CRLF and Windows-reserved names. Check USDZ container integrity and open exports using external readers. [Export format](EXPORT-FORMAT.md) |
| 07 | Signing and distribution | Confirmed the existing archive's version, bundle, manifest and model. The tracked upload default was internal TestFlight. Added a public choice. Confirm sync mode and sign/export a traceable store candidate. |
| 08 | CO₂ math and confidence | Both bounds of a confidence interval must meet the precision rule. Partial history can still erase good measurements. Review what the model can infer about outdoor air and exposure. [Air exchange method](../Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Sensors/AirExchange/AirExchangeMethod.swift) |
| 09 | Geometry and coordinate changes | Correct heights on camera revisits, calculate L-shaped room area and volume from reliable boundaries, and bound floor and ceiling placement on partial scans. [Room geometry metrics](../Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/RoomGeometryMetrics.swift) |
| 10 | Vent detection and feedback | Confirmed explicit marks can be lost during final selection, two detections can count one frame twice, an old image can be projected from a newer camera pose, and a crop can attach to a neighboring vent. Clear stale selectable outlines after camera stalls. [Vent detection](../IndoorAirMapper/HVACDetection/HVACDetectionPipeline.swift) |
| 11 | 3D review and interaction | Version async airflow results so stale work cannot replace newer settings or geometry. Keep disabled layers out of VoiceOver and nonselectable marker shapes out of hit detection. An existing observer clears the opening inspector when a marker is selected. [Review model](../IndoorAirMapper/Views/Review/RoomReviewModel.swift) |
| 12 | Airflow and placement advice | Account for both throws, trace obstruction between vents, and check that a sampler's rotated footprint fits its support. Bound solver loops and allocations for extreme saved dimensions. [Placement geometry](../Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Placement/PlacementGeometry.swift) |
| 13 | Accessibility | Test manual placement without point gestures, add usable alternatives to drag-only controls, announce meaningful scan warnings, and verify vent chooser and CO₂ chart layout at large text sizes. [Scan controls](../IndoorAirMapper/Views/Scan/ScanCaptureView.swift) |
| 14 | App lifecycle and navigation | Fixed room edit ordering. Still trace late Bluetooth callbacks after navigation, full-store scans on the UI actor, demo installation after interruption, and continuation to the actual room after Scan as New Room. Keep synthetic demo records outside production lab intake or label them. [Room detail](../IndoorAirMapper/Views/Projects/RoomDetailView.swift) |
| 15 | Test strategy | Count test results and skips directly. Existing fixture setups can skip geometry checks, and existing simulator tests do not exercise real permissions, hardware, or a recipient opening the actual share. [Room location test](../IndoorAirMapperUITests/RoomLocationUITests.swift) |
| 16 | Lab viewer and research tools | Reproduced and repaired wrong sidecar pairing offline. Keep browser and app CO₂ computations aligned, and make partial load errors visible. [Viewer](../Tools/lab-viewer/index.html) |
| 17 | Concurrency and performance | Research picture shares now publish independently. Late camera writes can collide with the next scan, and queued opening changes can record stale state. Measure large-project persistence with representative fixtures. [Dataset recorder](../IndoorAirMapper/RoomScanning/DatasetFrameRecorder.swift) |
| 18 | Defensive security | Foreground redirect handling, network preferences and file allowlisting were addressed. The app still needs an approved credential model, deletion-aware background cancellation, and a verified redirect contract for the system-managed transport. [Network client](../Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Sync/LabKeyClient.swift) |
| 19 | Bundled resources and claims | The model's full hash and 1,000 iterations are recorded. All current illustration files and the CAiMIRA license were present. Validate the model on real rooms outside the owner's dataset. [Model provenance](VENT-DETECTOR.md) |
| 20 | Independent release gate | Requires test-to-artifact evidence, signed device checks on supported form factors, a same-bundle update, and store and lab confirmation. The older distinct app identity starts with its own store. [Physical-device checklist](DEVICE-TEST-CHECKLIST.md) |

## BuildQueue evidence

| Check | Result |
|---|---|
| Build 90 release gate before this audit | BuildQueue `8x5b6gemf` records 4,582 package tests and 235 screen tests on the Studio. This is historical evidence. |
| Independent clean logic baseline | BuildQueue `8x7c30m3c` completed all 4,582 tests on the Mac Studio. |
| New regression tests on the original implementation | BuildQueue `8x7cy7azz` and `8x7fohf0h` reproduced four failing cases for HTTP PUT outcomes, CRLF and a future CO₂ schema. |
| Lab viewer | Eight offline assertions passed for pairing versioned, missing, and legacy sidecars, preserving manual-photo metadata and unique IDs. |
| Unsigned iOS Release compile | BuildQueue `8x7mx6bwm` succeeded on the Studio for `41d290ad`. |
| Earlier iPad and iPhone simulator jobs | BuildQueue `8x7cfq3qn`, `8x7mpn0nh` and `8x7ncfqe6` were stopped before completing. |
| Follow-up package verification | BuildQueue `8x8yp71by` completed 4,596 selected tests with no failures on the Studio. The package is identical between its test checkpoint `17d2768c` and the app checkpoint `93dedc3c`. |
| Final unsigned iOS Release compile | BuildQueue `8x90ijlve` succeeded for `93dedc3c` with lab sync disabled. |
| Grid review verification | BuildQueue `8x971z7wg` ran 69 focused approval and research share tests with no failures on the grid behavior at `8d466af0`. |
| Focused iPad verification | BuildQueue `8x972gob8` passed five tests on the Studio's iOS 27.2 iPad simulator. They cover direct grid marks, optional preview, saving untouched marks with Done, the project reminder, and location after finished and cancelled scans. The tested app and UI test checkpoint is `aa2cb391`. |
| LabKey system receipts | Claude's read-only review of the earlier live validation records found HTTP 201 Created for uploads with the app's current account. The proposed add-only account still needs its own validation. |

Claude leads release integration from its separate checkout. Its test refinement at `d381db59` is included in its test-only follow-up at `76d6bed6`, which turns unexpected skips into failures during release checks. Its skip-aware package run completed 4,582 tests with no failures. The trial merge found overlapping changes in `CO2SessionTests.swift`. Keep the future-schema regression when resolving that conflict. Verify the merged package and screen suites, then rerun `PictureReviewUITests.testCheckPicturesOpensWithTheMarksAlreadyOn` alone if the parallel run times out.

## Public submission gates

1. Resolve the remaining data and science blockers for features enabled in the public build. Pick and verify an explicit lab sync mode. If enabled, validate the exact submission-only role, conditional retries, deletion and consent revocation in a designated test destination using synthetic data.
2. Test a signed Release candidate on LiDAR iPad and iPhone, a non-LiDAR device, the declared iOS/iPadOS 18 minimum, and an upgrade of the matching UW bundle. Exercise canceled and replacement scans, denied and approximate location, a second picture review, an Aranet recovery, and export opened by a recipient.
3. Tie the signed archive and any store upload to a clean reviewed commit, Xcode and OS versions, test result bundles, archive and dSYM UUIDs, and the exported file hash. Check the live support and privacy pages, store disclosure, screenshots, and App Review instructions for the same build.
