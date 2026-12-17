# Indoor Air Mapper: Complete Native iPad Build Specification

> Source of truth, supplied by the owner on 2026-09-27. Section numbers are referenced
> throughout the design doc, the plan, and code comments as "spec §N".
> Implementation decisions and approved deviations live in
> `docs/superpowers/specs/2026-09-27-indoor-air-mapper-design.md`.

## 1. Mission
Build a native iPad application for documenting indoor air-sampling deployments using only the sensors built into a LiDAR-equipped iPad.

The app should create a spatially accurate, machine-readable model of: the room, major room geometry, doors and windows, major furniture/obstructions, HVAC supply/return/exhaust locations, air-sampler locations, sampler metadata, reference photographs, and an optional qualitative estimate of likely air movement.

The system must work in the field without: external LiDAR hardware, external airflow meters, external positioning hardware, cloud reconstruction, an internet connection, external cameras, or a server.

The iPad is the complete field-capture device. The app is not intended to be a general-purpose 3D scanner. It is: a spatial documentation and analysis tool for indoor air-sampling deployments.

## 2. Core user outcome
A field researcher should be able to walk into a room and do this:

Create Project → Scan Room → App builds room geometry → App identifies possible HVAC vents → Researcher confirms HVAC → Researcher points at sampler → Tap "Place Sampler" → Enter sampler ID → Review room in 3D → Optionally view estimated air movement → Export everything.

The entire ordinary workflow should feel closer to taking photographs than using engineering CAD software.

## 3. Primary outputs
Every completed room should contain:

- Geometry: walls, floor, ceiling, doors, windows, openings, room dimensions, room volume where derivable, major RoomPlan objects, optional ARKit mesh.
- Scientific annotations: air sampler(s), sampler IDs, sampler type, sampler XYZ, sampler transform/orientation, intake height, HVAC features, HVAC type, HVAC dimensions, HVAC orientation, annotation provenance.
- Context: reference photographs, room notes, occupancy estimate, window state, door state, HVAC apparent operating state.
- Optional derived data: distance sampler → nearest supply, distance sampler → nearest return, height above floor, approximate room volume, qualitative airflow visualization.

## 4. Scientific design principle
The application must distinguish observed, user-entered, and estimated information. For example:

| Item | SOURCE |
|---|---|
| Wall position | RoomPlan / LiDAR |
| Sampler position | AR raycast |
| Possible vent | Vision + LiDAR heuristic |
| Vent type | user confirmation |
| Vent dimensions | AR/LiDAR estimate |
| Estimated airflow | qualitative software model |

Do not collapse these into the same conceptual category. The exported data should retain this provenance.

## 5. Technical stack
Use native Apple technologies: Swift, SwiftUI, RoomPlan, ARKit, RealityKit, Vision, Core ML-compatible architecture, Codable, XCTest, OSLog, local filesystem storage, ZIP/archive export, native Share Sheet.

Do not build a web application for the field-capture portion. Do not use React Native for today's version. Do not implement custom SLAM. Do not implement custom LiDAR reconstruction. Do not implement photogrammetry as the primary reconstruction pipeline.

## 6. Why LiDAR rather than photogrammetry
LiDAR/RoomPlan should be the authoritative spatial representation. LiDAR → geometry. RoomPlan → semantic room structure. RGB camera → visual context + HVAC recognition.

Photogrammetry is not necessary for the primary scientific goal and would introduce more capture time, more processing, a second reconstruction system, difficult coordinate alignment, failure on blank walls, reflective surfaces, windows, repetitive textures, and unnecessary model complexity. Reference photographs can solve most of the visual-documentation problem.

## 7. Core architecture rule: one AR session
This is one of the most important implementation decisions. Use a single shared `ARSession` for: RoomPlan, scene reconstruction, sampler placement, HVAC placement, measurement, reference photo pose capture, optional AR world-map persistence.

Apple supports initializing `RoomCaptureView` with an existing `ARSession`, preserving the existing world-tracking context. Do not accidentally create separate coordinate systems for scanning, annotations, and HVAC detection.

## 8. Device support
Require a LiDAR-capable iPad for the MVP. At startup, check:

```swift
ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
```

If unsupported, show:

```
Indoor Air Mapper requires a LiDAR-equipped
iPad for spatial room scanning.
```

Do not silently run a degraded fake-LiDAR mode.

## 9. Application navigation
```
Projects
   ├── Project
   │     ├── Rooms
   │     │    ├── Scan
   │     │    ├── Annotate
   │     │    └── Review
   │     └── Export
   └── Settings/About
```
Keep navigation simple.

## 10. Projects screen
Title "INDOOR AIR MAPPER", heading "Projects", a card per project showing name, date, and "N room(s) • N sampler(s)", and a "+ New Project" button.

Project fields: project name (required), building/site (optional), investigator (optional), date, notes.

## 11. Room organization
Project detail shows "ROOMS", one entry per room with "✓ Scan complete", "N samplers", "N HVAC features", a "View Room" button, then "+ Scan Another Room" and "Export Project".

The data model should support multiple rooms from the beginning. However, single-room capture must work reliably before multi-room workflow is optimized. RoomPlan includes `StructureBuilder` for combining multiple nearby room scans into a larger captured structure.

## 12. Room scan
Use Apple's RoomPlan capture UI initially. `RoomCaptureView` already provides capture feedback, room-model generation, guidance, scanning coaching, and a live model preview. Do not spend today's build rewriting functionality Apple already provides.

## 13. Scan interface
Top bar: "Cancel" (left), "Finish Room" (right). Center: RoomPlan capture. Bottom hint: "Scan walls, ceiling, doors, windows".

## 14. Scan guidance
Before scanning, show:

```
For best results:

• Walk around the entire room.
• Capture every wall.
• Point toward both the floor and ceiling.
• Scan doors and windows.
• Walk around major furniture when possible.
• Slowly view each visible HVAC vent.
• Keep the iPad moving smoothly.
• Keep the room reasonably well lit.
```

HVAC instruction matters because automatic HVAC recognition relies partly on RGB imagery.

## 15. RoomPlan capture lifecycle
After capture, obtain the RoomPlan results. `CapturedRoom` represents RoomPlan's post-processed room and conforms to both `Encodable` and `Decodable`; Apple also supports exporting it as USD/USDZ. The app should persist the structured room representation rather than only a rendered screenshot or 3D asset.

## 16. Save raw and processed scan information
Where practical, save `CapturedRoomData` and `CapturedRoom`. `CapturedRoomData` represents RoomPlan's raw scan result and can itself be serialized for later processing. Suggested:

```
room/
├── captured-room-data.json
├── captured-room.json
└── room.usdz
```

If saving raw scan data complicates the MVP, processed `CapturedRoom` is P0 and raw data is P1.

## 17. USD export
RoomPlan supports exporting a captured room as USD using export options, including mesh output. For each room generate `room.usdz`. The app's JSON metadata remains the authoritative scientific record.

## 18. Transition from scanning to annotation
After a scan:

```
Room scan complete

Room geometry captured.

Searching for possible HVAC features...

[ Continue to Annotation ]
```

Keep the shared AR session alive if possible. Apple explicitly provides a `stop(pauseARSession:)` pattern for workflows where an AR session needs to remain active across RoomPlan capture stages.

## 19. Main annotation interface
Bottom toolbar: `[ Sampler ] [ HVAC ] [ Measure ] [ Photo ]`

Or an "+ ADD" menu: Air Sampler, Supply Vent, Return, Exhaust, Unknown HVAC, Reference Point.

## 20. Adding an air sampler
User taps "+ Air Sampler". UI shows a center reticle "+", the hint "Aim at the sampler", and a "Place Sampler" button. Perform an AR raycast against reconstructed geometry. Capture: world position, full transform, nearby geometry, optional surface normal.

## 21. Sampler metadata
After placement, show an "AIR SAMPLER" form: Sampler ID (e.g. AE-104), Type (picker, e.g. AerosolSense), Intake Height (e.g. 1.24 m), Cartridge ID, Notes, Save. Only sampler ID should be strictly required.

## 22. Sampler data model
```swift
struct SamplerAnnotation: Codable, Identifiable {
    var id: UUID
    var samplerID: String
    var samplerType: String?
    var transform: SpatialTransform
    var intakeHeightMeters: Double?
    var cartridgeID: String?
    var notes: String?
    var createdAt: Date
    var provenance: AnnotationProvenance
}
```

## 23. Store complete transforms
Do not save only XYZ. Store the complete 4×4 transform.

```swift
struct SpatialTransform: Codable {
    var matrix: [Float]
}
```

Export may additionally derive x, y, z for human readability.

## 24. Sampler marker
Use a simple RealityKit object: a label with the sampler ID, a small box marked "AS", a stem, and a point marker. The point marker should communicate the precise anchor location. No need to model the sampler photorealistically today.

## 25. Manual sampler correction
After placement offer: Move, Rotate, Edit, Delete. Raycasts are not infallible. The app should not force researchers to accept a bad initial position.

## 26. Automatic HVAC recognition
The app should attempt automatic HVAC candidate detection. However: detection is advisory. It must never prevent manual completion.

Pipeline: RGB Camera → Vision Detection → 2D Candidate → ARKit Projection → 3D Candidate → LiDAR / Room Context → Candidate Scoring → User Confirmation.

## 27. HVAC recognition v1
Do not train a custom model for today's MVP. Use Vision rectangle detection initially. `VNDetectRectanglesRequest` finds projected rectangular regions and reports rectangle vertices and confidence. This is enough to generate candidate regions.

## 28. Why rectangle detection alone is insufficient
It will also find lights, ceiling tiles, windows, monitors, posters, framed pictures, signs. Therefore RGB geometry must be combined with spatial context.

## 29. Candidate projection into 3D
For each rectangle:

1. obtain its four image-space corners,
2. convert them into view coordinates,
3. raycast into the AR environment,
4. derive a 3D plane,
5. calculate physical dimensions,
6. identify nearby ARKit mesh classification where possible.

## 30. HVAC geometry/context filtering
Candidate confidence increases when: on ceiling, high on wall, approximately planar, rectangular, physically plausible size, detected repeatedly, spatially stable, internally contains grille-like edges.

Candidate confidence decreases when: on floor, on table, on seating, obviously too small, extremely unstable, only present in one frame.

## 31. Candidate heuristic
Example internal score:

| Factor | Points |
|---|---|
| Rectangle detection | +20 |
| Stable over time | +15 |
| Ceiling location | +25 |
| High wall location | +15 |
| Plausible dimensions | +10 |
| Internal grille-like structure | +10 |
| Good plane agreement | +5 |
| Maximum | 100 |

This is a heuristic score. Do not label it "87% probability of HVAC" unless it is genuinely calibrated. Instead: "Candidate confidence: high".

## 32. Spatial stability
Do not immediately display every Vision rectangle. Require candidate stability: a rectangle detected in frame 1, a similar rectangle in frame 2, projecting to the same 3D location in frame 3, still stable in frame 4, and only then SHOW HVAC CANDIDATE. This dramatically reduces UI noise.

## 33. Deduplicate candidates
The same vent will appear across many camera frames. Cluster candidates using world center, plane orientation, dimensions. For example A (2.13, 2.71, -1.20), B (2.15, 2.70, -1.18), C (2.14, 2.72, -1.21) → one HVAC candidate.

## 34. HVAC review
After scan, show "HVAC FEATURES", "Possible features detected: N", and per candidate: location context (e.g. "Ceiling", "Upper wall"), "Approx. 0.61 × 0.61 m", and `[ Confirm ] [ Reject ]`.

## 35. HVAC classification
When confirmed, ask "What is this?": Supply, Return, Exhaust, Unknown HVAC (default), then Save. Do not require automatic supply-vs-return recognition today.

## 36. Manual HVAC fallback
Always offer "+ Add Missed HVAC Feature", then Supply / Return / Exhaust / Unknown HVAC, and let the user point and place manually. Automatic detection must never be the only workflow.

## 37. HVAC data model
```swift
enum HVACType: String, Codable {
    case supply
    case returnAir
    case exhaust
    case unknown
}

enum DetectionMethod: String, Codable {
    case visionAutomatic
    case manual
}

struct HVACAnnotation: Codable, Identifiable {
    var id: UUID
    var type: HVACType
    var transform: SpatialTransform
    var widthMeters: Double?
    var heightMeters: Double?
    var direction: CodableVector3?
    var detectionMethod: DetectionMethod
    var detectionScore: Double?
    var userConfirmed: Bool
    var notes: String?
    var provenance: AnnotationProvenance
}
```

## 38. Vent dimensions
Attempt to estimate vent dimensions using LiDAR. Take the four rectangle corner raycasts and derive width, height, area. Example: "SUPPLY, Width 0.61 m, Height 0.61 m, Area 0.372 m²". Allow manual correction.

## 39. Manual AR measurement
Provide a generic measurement tool: Point A, Point B, "Distance: 0.612 m". Useful for vent size, sampler height, sampler-wall distance, sampler-vent distance, furniture dimensions.

## 40. Vent orientation
Derive a vent-plane surface normal where possible. But: surface normal is not necessarily the actual airflow direction.

## 41. Supply direction
Once a candidate is classified as a supply, ask "Approximate discharge pattern": Downward, Four-way, Linear / directional, Custom, Unknown (default). Allow manual rotation or direction adjustment.

## 42. HVAC detector abstraction
Make HVAC detection replaceable.

```swift
protocol HVACDetecting {
    func detect(frame: ARFrame) async throws -> [HVACImageCandidate]
}
```

Today's implementation: `RectangleHVACDetector`. Future: `CoreMLHVACDetector`.

## 43. Future Core ML HVAC recognition
Apple Vision can run Core ML image models through `VNCoreMLRequest`. Future classes might include supply_diffuser, return_grille, exhaust, linear_slot_diffuser, unknown_hvac. Do not train this model today.

## 44. Training-data collection
Optionally save confirmed/rejected candidates:

```
training/
├── candidate-0001.heic
├── candidate-0001.json
├── candidate-0002.heic
└── candidate-0002.json
```

Metadata can include accepted/rejected, bounding box, assigned class, dimensions, wall/ceiling context. Make this opt-in.

## 45. Vision performance
Do not run expensive Vision processing synchronously on every frame. Use: AR camera → frame throttler → background Vision queue → candidate tracker → UI. Apple recommends performing resource-intensive Vision work off the main queue.

## 46. Reference photographs
Allow "+ Add Room Photo". Suggested categories: room overview, sampler, HVAC, doorway, window, other. Store: image, timestamp, room ID, optional note, camera transform if available.

## 47. No photogrammetry for MVP
Do not reconstruct a second photogrammetric room. RoomPlan/LiDAR = spatial truth. RGB photographs = visual truth.

## 48. Room metadata
Allow optional: room name, room number, building, floor, approximate occupancy, activity, notes.

## 49. Door state
Allow Door: Open, Closed, Partially open, Unknown (default). If RoomPlan already provides useful door-state information, initialize from it and allow user correction.

## 50. Window state
Allow Window: Open, Closed, Partially open, Unknown (default).

## 51. HVAC operating state
The iPad cannot reliably determine whether HVAC is running. Ask "HVAC appears:" On, Off, Unknown (default). Do not infer this as fact.

## 52. Occupancy
Optional: "Approximate occupants: [ 24 ]", "Activity: [ Classroom / seated ▼ ]".

## 53. 3D review screen
"ROOM REVIEW" with segments `[ Room ] [ Samplers ] [ HVAC ] [ Airflow ]`, a 3D view showing the room, furniture, supply/return markers, and sampler markers. Allow: orbit, zoom, pan, reset camera, top view, perspective view.

## 54. Visibility controls
SHOW: Walls (on), Doors (on), Windows (on), Furniture (on), Samplers (on), HVAC (on), Airflow estimate (off).

## 55. Object inspection
Tap a sampler to see: sampler ID, Type, Position X/Y/Z in meters, Intake height, Nearest supply distance, Nearest return distance, and an Edit button.

## 56. Derived spatial metrics
Possible automatic calculations: room width/length, room height, room volume, sampler height above floor, sampler → wall, sampler → nearest vent, sampler → nearest supply, sampler → nearest return, sampler → door, supply → return. These are valuable and relatively inexpensive once geometry exists.

## 57. Airflow philosophy
The airflow feature must be explicitly labeled: Estimated Air Movement. It must not claim to measure actual airflow. An iPad scan alone does not provide m/s velocity, CFM, duct pressure, room pressure, fan speed, ACH, supply temperature, turbulence, return flow rate.

## 58. Airflow Level 0
Implement simple directional visualization first: arrows leaving supplies, arrows heading toward returns, sampler shown in context. This gives researchers useful spatial context without pretending to be CFD.

## 59. Airflow disclaimer
When enabled, show:

```
ESTIMATED AIR MOVEMENT

This visualization is a qualitative estimate
based on room geometry and annotated HVAC
locations.

It is not a measurement of airflow speed or
ventilation rate.

[ Continue ]
```

## 60. Airflow Level 1
Only after the main application works. Represent the usable room space as a coarse grid. Suggested resolution: 0.25–0.50 m. Inputs: room boundaries, supplies, supply direction, returns, exhausts, walls, large obstacles.

## 61. Qualitative field
For each point:

```
estimatedDirection =
    supplyInfluence
  + returnInfluence
  + exhaustInfluence
  + obstacleCorrection
```

This is a vector field for visualization. It is not Navier-Stokes CFD.

## 62. Supply influence
```
supplyInfluence = suppliedDirection × distanceDecay × angularWeight
```
Influence is strongest near vent, decays with distance, favors the selected discharge direction. Use relative weights.

## 63. Return/exhaust influence
Treat returns/exhausts as sinks.
```
sinkInfluence = normalized(directionToSink) × distanceDecay
```
Clamp near the sink to avoid numerical instability.

## 64. Walls
Estimated paths should not visibly pass through walls. At minimum: reject cells outside room bounds, test streamline segments for wall collision, redirect/terminate when appropriate.

## 65. Furniture
Large objects may be treated as obstacles. Do not spend excessive development effort modeling every chair. Prioritize walls, large tables, cabinets, partitions.

## 66. Airflow rendering
Prefer several readable streamlines over thousands of arrows.

## 67. No fake airflow numbers
Never display "0.73 m/s", "125 CFM", "6.2 ACH" unless those values come from actual measurements or explicit user input. Allowed: "Estimated pathway", "Relative influence", "Qualitative direction".

## 68. Future airflow measurements
Reserve optional fields:

```swift
var measuredVelocityMetersPerSecond: Double?
var measuredFlowCFM: Double?
var temperatureCelsius: Double?
var pressurePascals: Double?
```

They remain `nil` in the iPad-only MVP.

## 69. Future CFD path
Later: room geometry + HVAC surfaces + actual flow rates + temperatures + boundary conditions → external CFD solver → velocity / age-of-air / contaminant transport. Do not run a CFD solver inside the MVP.

## 70. Project persistence
Suggested filesystem:

```
Projects/
└── <project-id>/
    ├── project.json
    ├── rooms/
    │   └── <room-id>/
    │       ├── room.json
    │       ├── captured-room.json
    │       ├── captured-room-data.json
    │       ├── room.usdz
    │       ├── annotations.json
    │       ├── airflow.json
    │       ├── world-map.data
    │       └── photos/
    │           ├── 001.heic
    │           └── 002.heic
    └── manifest.json
```

## 71. Data schema versioning
Every JSON root should contain `{ "schemaVersion": 1 }`. Do this immediately. Do not wait until schema v2 exists.

## 72. Stable application-owned schema
Do not expose the app's entire internal Swift object graph as the long-term export contract. Define stable export models. Example:

```json
{
  "schemaVersion": 1,
  "coordinateUnits": "meters",
  "samplers": [],
  "hvac": []
}
```

## 73. Annotation provenance
```json
{
  "provenance": {
    "placementMethod": "lidarRaycast",
    "classificationMethod": "userConfirmed",
    "detectionMethod": "visionRectangle",
    "estimated": false
  }
}
```

Airflow:

```json
{
  "provenance": {
    "method": "qualitativePotentialField",
    "estimated": true,
    "measured": false
  }
}
```

## 74. Persistence requirement
The following must survive force-quitting the application: project, room, RoomPlan model, sampler positions, sampler metadata, HVAC positions, HVAC metadata, photos, airflow settings. This is non-negotiable.

## 75. Stored-model alignment
When a project is reopened in normal 3D model view, annotations must still align correctly with the room. This does not require live AR relocalization. The stored coordinate frame is sufficient for model review.

## 76. Physical-room relocalization
Reopening the project in the actual physical room and recovering the exact AR coordinate frame is a separate feature. ARKit provides `ARWorldMap`, which can be serialized and later supplied as an `initialWorldMap` to attempt persistent AR relocalization. Support this eventually. Do not make it a P0 requirement.

## 77. Export project
Main button: "Export Project". Generate `IndoorAirMapper-Engineering214.zip`.

## 78. Export structure
```
IndoorAirMapper-Engineering214/
├── README.txt
├── manifest.json
├── project.json
└── rooms/
    └── room-214/
        ├── room.usdz
        ├── captured-room.json
        ├── room.json
        ├── annotations.json
        ├── samplers.csv
        ├── hvac.csv
        ├── airflow.json
        └── photos/
```

## 79. CSV export
`samplers.csv` columns: `room_id, sampler_id, sampler_type, x_m, y_m, z_m, intake_height_m, notes`

`hvac.csv` columns: `room_id, hvac_id, type, x_m, y_m, z_m, width_m, height_m, detection_method, user_confirmed`

## 80. Share
Use native iPad sharing. Allow Save to Files, AirDrop, Mail, Messages, compatible installed apps. No backend required.

## 81. Export validation
After creating an export, validate before presenting it. Check:

```
✓ manifest.json exists
✓ room.usdz exists
✓ annotations.json parses
✓ expected room count matches
✓ expected sampler count matches
```

If validation fails:

```
Export could not be completed.

Details:
annotations.json failed validation.

[ Try Again ]
```

Do not silently generate incomplete archives.

## 82. Maintainability philosophy
The app must not become a 9,000 line `ContentView.swift`. Separate responsibilities aggressively enough that individual systems can be tested and replaced.

## 83. Recommended source structure
```
IndoorAirMapper/
├── App/            IndoorAirMapperApp.swift, AppEnvironment.swift
├── Models/         Project, RoomRecord, SpatialTransform, SamplerAnnotation,
│                   HVACAnnotation, PhotoAnnotation, AnnotationProvenance, AirflowEstimate
├── AR/             ARSessionManager, RaycastService, SceneMeshService,
│                   AnchorManager, WorldMapService
├── RoomScanning/   RoomCaptureService, RoomCaptureCoordinator, RoomPlanView
├── HVACDetection/  HVACDetector, RectangleHVACDetector, HVACCandidate,
│                   HVACCandidateTracker, HVACCandidateScorer
├── Airflow/        AirflowEstimator, AirflowGrid, StreamlineGenerator, AirflowRenderer
├── Persistence/    ProjectStore, ProjectSerializer, FileStore, SchemaMigration
├── Export/         ExportService, CSVExporter, ProjectPackager
├── Views/          Projects/, Scan/, Annotate/, Review/, Export/
└── Tests/
```

## 84. Single responsibility
Each major service gets one job. RoomCaptureService → RoomPlan capture. RaycastService → screen → world position. RectangleHVACDetector → image → possible rectangles. HVACCandidateTracker → temporal/spatial candidate merging. ProjectStore → persistence. ExportService → exports. AirflowEstimator → qualitative vector field. Views should not contain large blocks of domain logic.

## 85. Dependency injection
Avoid hidden singletons everywhere. Use an application environment such as:

```swift
@MainActor
final class AppEnvironment {
    let arSessionManager: ARSessionManager
    let projectStore: ProjectStore
    let exportService: ExportService
    let hvacDetector: any HVACDetecting
}
```

This makes services replaceable during testing.

## 86. Protocol boundaries
Use protocols where components will likely change. Especially: `ProjectStoring`, `HVACDetecting`, `ProjectExporting`, `AirflowEstimating`, `Raycasting`.

## 87. Avoid premature abstraction
Do not create 40 protocols just because protocols are possible. Use them where there is a realistic alternative implementation. Good: `HVACDetecting`, because heuristic detection will later become ML detection. Less useful: `UUIDGeneratingProtocolFactory`. Do not overengineer today's MVP.

## 88. Concurrency
Clearly define concurrency boundaries. UI → `@MainActor`. AR session interaction → controlled AR/session manager. Vision → background task. JSON/filesystem → background task where appropriate. Export packaging → background task.

Do not block the UI while encoding large models, exporting USDZ, detecting rectangles, generating ZIP files.

## 89. Error types
Define domain-specific errors.

```swift
enum ScanError: Error {
    case unsupportedDevice
    case trackingFailed
    case roomProcessingFailed
}

enum ExportError: Error {
    case failedToEncodeMetadata
    case failedToExportRoom
    case failedToCreateArchive
    case validationFailed
}
```

Avoid giant piles of `catch { print(error) }`.

## 90. Logging
Use `OSLog` / `Logger`. Categories: app, scan, ar, hvac, persistence, export, airflow. Do not log sensitive room photographs or full user notes.

## 91. Debug mode
Add a development-only diagnostics panel. Useful fields: AR tracking state, world mapping status, mesh anchor count, RoomPlan state, HVAC candidate count, current project ID, current room ID, last save status, last export status.

## 92. Feature flags
Experimental systems should be easy to disable.

```swift
struct FeatureFlags {
    static let automaticHVACDetection = true
    static let qualitativeAirflow = false
    static let worldMapPersistence = false
}
```

If automatic HVAC crashes tomorrow morning, the rest of the application should still work.

## 93. No force unwraps in core workflows
Avoid `thing!` for RoomPlan results, project files, raycasts, current AR frame, export URLs. A failed optional should become a handled state, not an app crash.

## 94. Saving strategy
Save progressively. Do not only save when the user taps Done. Recommended save points: project created, room scan completed, sampler added, sampler edited, HVAC confirmed, photo captured, room metadata changed. Atomic writes are preferable.

## 95. Atomic persistence
When updating important JSON: encode new version → write temporary file → validate → replace existing file. Avoid corrupting the only copy if the app is terminated during write.

## 96. Data migrations
Start with `schemaVersion = 1`. Define migration infrastructure even if only one version exists.

```swift
switch schemaVersion {
case 1:
    decodeV1()
default:
    throw unsupportedSchema
}
```

Future schema changes should not make old studies unreadable.

## 97. README
Repository must contain a real `README.md`. Include: purpose, required hardware, required Xcode/iOS versions, how to build, how to run, app architecture, known limitations, data/export format, testing instructions, troubleshooting. An agent should update it as implementation changes.

## 98. BUILD VERIFICATION IS MANDATORY
The coding agent must not equate "I wrote the files" with "the feature works". Every implementation stage has a verification gate. The loop is: WRITE → BUILD → FIX BUILD ERRORS → RUN TESTS → INSTALL / LAUNCH → EXERCISE FEATURE → CHECK OUTPUT → ONLY THEN CONTINUE.

## 99. Clean build gate
Frequently run an actual Xcode build (`xcodebuild`) against the project/scheme. At minimum verify BUILD SUCCEEDED. No feature is considered finished while the project does not compile.

## 100. Treat warnings seriously
Warnings are not always fatal, but do not allow warning counts to explode. Particularly investigate concurrency warnings, Sendable violations, actor-isolation warnings, deprecated APIs, unused state that indicates incomplete implementation.

## 101. Simulator limitations
The simulator can be useful for navigation, basic UI, JSON persistence, export logic, unit tests. It cannot prove the LiDAR workflow works. Therefore RoomPlan/ARKit acceptance testing must happen on a real supported iPad.

## 102. Device smoke test
1. Build project. 2. Install on iPad. 3. Launch. 4. App reaches Projects screen. 5. Create project. 6. Start room scan. 7. Camera opens. 8. RoomPlan begins detecting geometry. 9. Finish scan. 10. App does not crash. Do this before writing advanced features.

## 103. Automated unit tests
Use XCTest for logic that does not need physical AR hardware. Examples:

- Transform serialization: matrix → encode → decode → same matrix.
- Distance calculation: A = (0,0,0), B = (3,4,0), distance = 5.
- Candidate clustering: two nearby candidates → one tracked vent. Far candidates → two tracked vents.
- Project serialization: project → disk → reload → identical important fields.
- CSV export: verify correct headers, units, escaping, row counts.

## 104. HVAC algorithm tests
Candidate scoring should be testable without a camera. Fixture: ceiling rectangle, 0.6 × 0.6 m, stable for six observations → high score. Another: rectangle on table, 0.4 × 0.3 m → low score.

## 105. Airflow logic tests
Even qualitative airflow should have sanity tests. Supply at left, return at right, no obstacles: vector near middle should generally point right. And: wall between source and target, streamline should not cross wall.

## 106. Export tests
Create a synthetic test project: 1 room, 2 samplers, 2 HVAC features. Export. Programmatically verify: archive exists, manifest exists, annotations parses, 2 sampler rows, 2 HVAC rows.

## 107. UI tests
A few basic UI tests are worthwhile. Launch → Projects screen. Tap New Project → project form. Create → project appears. Open project → room list appears. Do not attempt to completely automate RoomPlan capture in UI tests.

## 108. Mock services
Mocks should enable UI development without carrying an iPad everywhere: `MockRoomCaptureService`, `MockHVACDetector`, `MockProjectStore`. The review screen should be testable with a sample room fixture.

## 109. Development fixtures
Check test fixtures into the project:

```
Fixtures/
├── sample-project.json
├── sample-room.json
├── sample-annotations.json
└── sample-hvac-candidates.json
```

This is especially useful to agents working without immediate access to physical hardware.

## 110. Real-device verification checkpoints
Do not wait until the end to test hardware. Required device checks: (1) RoomPlan opens. (2) Room scan completes. (3) AR raycast places sampler. (4) Sampler stays aligned while moving around room. (5) HVAC detection gets camera frames. (6) Export opens outside app.

## 111. Build workflow for the coding agent
At every meaningful checkpoint: git status → build → tests → fix → build again → commit/checkpoint. Do not accumulate 25 unrelated features before testing.

## 112. PHASE 0: Repository bootstrap
Create Xcode project, SwiftUI app, repository structure, README, `.gitignore`. Then BUILD. Success condition: app launches to placeholder Projects screen. Do not proceed if this does not work.

## 113. PHASE 1: Project persistence
Implement Project model, project list, create project, local save, load. Verification: create Project A, force quit, reopen, Project A still exists. Then unit-test serialization.

## 114. PHASE 2: Device capability
Implement LiDAR capability check. On supported iPad: scanning enabled. On unsupported environment: clear unsupported-device message.

## 115. PHASE 3: RoomPlan
Implement shared AR session, RoomCaptureView, start, stop, receive CapturedRoom, save CapturedRoom. Apple's RoomPlan capture view can directly reuse an app-created world-tracking session. Verification on real iPad: scan room, finish, see completed room. Stop here and fix everything if this does not work.

## 116. PHASE 4: Room persistence
Save room record, CapturedRoom, USDZ. Verification: scan, save, force quit, reopen, room model still available.

## 117. PHASE 5: 3D review
Build minimal model viewer. Must support room visible, orbit, zoom, reset. No annotations required yet. Verification: saved room renders after app restart.

## 118. PHASE 6: Sampler placement
Implement AR raycast, sampler marker, sampler form, persistent transform. Verification: place TEST-001 on desk, walk around desk, marker remains correctly positioned. Then save, reopen stored model, TEST-001 is correctly aligned.

## 119. PHASE 7: Multiple samplers
Add several sampler records (TEST-001, TEST-002, TEST-003). All remain distinct and persistent.

## 120. PHASE 8: Manual HVAC
Implement first supply, return, exhaust, unknown, before automatic recognition. Verification: manually add one supply, manually add one return, review in 3D, save/reopen. This ensures HVAC functionality works even if computer vision fails.

## 121. PHASE 9: Measurement
Implement two-point AR measurement. Verification against a real known object, such as approximately 0.61 m. Compare against a tape measure if one happens to be available during development, but the field app itself must not require one.

## 122. PHASE 10: Automatic HVAC candidate detection
Implement Vision rectangle detection → 3D projection → candidate scoring → deduplication → confirmation. Verification in several rooms. Do not declare it successful after one ceiling vent.

## 123. PHASE 11: Export
Implement annotations JSON, CSV, room USDZ, ZIP/archive, share sheet. Verification: export a real project and inspect every file.

## 124. PHASE 12: Photographs
Implement room reference photos. Verification: take photo, save, restart, photo remains, export, photo present.

## 125. PHASE 13: Airflow Level 0
Only now implement supply arrows, return arrows, disclaimer. Verification: no numeric velocity values appear.

## 126. PHASE 14: Airflow Level 1
Optional. Implement qualitative field/streamlines. If it destabilizes the application, disable with feature flag and ship Level 0.

## 127. PHASE 15: ARWorldMap
Optional. Save and restore AR world maps for persistent AR. Do not prioritize this ahead of basic reliability.

## 128. Continuous smoke test
After every 2–3 meaningful features, manually run: launch app, open project, open room, view model, add something, save, return to home, reopen, export. This catches integration problems early.

## 129. "Does it run?" checklist
- [ ] Project compiles
- [ ] No fatal build errors
- [ ] App installs
- [ ] App launches
- [ ] Home screen loads
- [ ] Existing projects load
- [ ] New project creation works
- [ ] No crash on basic navigation

## 130. "Does scanning work?" checklist
- [ ] Camera permission requested
- [ ] RoomPlan starts
- [ ] LiDAR geometry appears
- [ ] User can finish scan
- [ ] Scan callback fires
- [ ] CapturedRoom generated
- [ ] Room stored
- [ ] Room review opens

## 131. "Does sampler placement work?" checklist
- [ ] Placement mode opens
- [ ] Raycast works
- [ ] Marker appears
- [ ] Marker remains spatially stable
- [ ] Sampler form saves
- [ ] Metadata persists
- [ ] Marker appears in model review

## 132. "Does HVAC work?" checklist
- [ ] Manual supply can be added
- [ ] Manual return can be added
- [ ] Automatic detector receives frames
- [ ] Candidates appear
- [ ] False positive can be rejected
- [ ] Candidate can be confirmed
- [ ] Type can be assigned
- [ ] Duplicates are merged
- [ ] Saved HVAC survives restart

## 133. "Does export work?" checklist
- [ ] Export button works
- [ ] Archive generated
- [ ] USDZ exists
- [ ] JSON exists
- [ ] JSON parses
- [ ] sampler CSV exists
- [ ] HVAC CSV exists
- [ ] correct row counts
- [ ] Share Sheet opens

## 134. Field failure recovery
The app must not lose an entire room because one subsystem fails. Automatic HVAC fails → use manual HVAC. Airflow fails → hide airflow. World-map saving fails → project still saves. Photo saving fails → scan and annotations remain intact. Export fails → original project remains unchanged.

## 135. Crash-risk hierarchy
Avoid making optional systems dependencies of the main workflow. Core: Project, Room, Sampler, Manual HVAC, Save, Export. Experimental: Automatic HVAC, Airflow, AR relocalization, ML. If experimental systems fail, the core must survive.

## 136. Field-use readiness screen
Consider a debug/release checklist in Settings:

```
SYSTEM STATUS

LiDAR                     ✓
Camera                    ✓
Scene reconstruction      ✓
Storage available         ✓
Current project writable  ✓

Automatic HVAC            Experimental
Airflow                   Experimental
```

## 137. Tracking quality feedback
If AR tracking becomes poor:

```
Tracking quality reduced.

Move the iPad slowly and point it toward
previously scanned surfaces.
```

Do not let researchers unknowingly place scientific annotations during catastrophically poor tracking.

## 138. Raycast failure
If sampler placement fails:

```
Couldn't determine that 3D position.

Move closer or aim at a visible surface
near the sampler and try again.
```

Never silently store `(0,0,0)`.

## 139. HVAC no-detection case
If automatic detector finds nothing:

```
No HVAC features were detected automatically.

You can add them manually.

[ Add HVAC Feature ]
```

This is a normal state.

## 140. Export failure
Provide actionable errors. Bad: "Error 17". Good:

```
The room model could not be added to the
export package.

Your project is still saved.

[ Try Export Again ]
```

## 141. Git discipline
Use small logical commits, e.g. `feat: add project persistence`, `feat: integrate RoomPlan capture`, `feat: add sampler AR placement`, `feat: add manual HVAC annotations`, `feat: add HVAC rectangle candidates`, `fix: preserve sampler transforms after reload`. Avoid one giant "finished app" commit.

## 142. Checkpoints before risky work
Before automatic HVAC: commit working manual HVAC version. Before airflow: commit working scan/export version. Before AR relocalization: commit working persistent model version. This makes rollback practical.

## 143. Code readability
Prefer `func saveSampler(_ sampler: SamplerAnnotation) async throws` over deeply nested closures. Use descriptive names. Avoid abbreviations such as svc2, mgrThing, tmpX, foo for long-lived production code.

## 144. Comments
Comments should explain why something unusual exists, coordinate-system assumptions, ARKit/RoomPlan quirks, heuristic choices, scientific limitations. Do not comment obvious syntax. Good:

```swift
// RoomPlan and annotations must share the same ARSession;
// starting a new session here would invalidate the common
// world-coordinate frame.
```

## 145. Scientific constants
Centralize them.

```swift
enum HVACDetectionConstants {
    static let minimumStableObservations = 3
    static let mergeDistanceMeters: Float = 0.20
}
```

Do not scatter magic numbers throughout views.

## 146. Unit conventions
Internally use SI. Canonical internal length unit: meters. Canonical coordinates: meters in ARKit world space. Display can later offer meters or feet/inches, but exports should clearly identify units.

## 147. Coordinate-system documentation
Document the coordinate convention in export README:

```
Positions are represented in the ARKit world
coordinate system established during the room
capture session.

Units are meters.
```

## 148. Test project
Maintain a reusable internal sample dataset: "Demo Classroom" with 1 room, 2 samplers, 2 supply vents, 1 return, 1 window, 1 door. This should populate the UI without requiring a live scan.

## 149. Performance targets
Do not chase formal benchmarks today, but aim for responsive UI, no visible freezing during Vision analysis, no multi-second UI block during routine saves, RoomPlan operating at native responsiveness, manageable memory use.

## 150. Memory handling
Do not retain every raw RGB frame. Automatic HVAC detector should process frames and discard them unless specifically saving a confirmed training crop.

## 151. Photo handling
Store full reference photographs as files. Do not embed huge binary blobs inside JSON. JSON should reference `photos/001.heic`.

## 152. Model-view performance
If raw LiDAR mesh becomes too heavy: render RoomPlan model for default review, load dense scene mesh only when specifically needed.

## 153. Security/privacy
All room data remains local unless user explicitly exports it. Do not automatically upload room geometry, photographs, sampler metadata. Display something like:

```
Room scans remain on this iPad unless you
choose to export or share them.
```

## 154. MVP priorities: P0, must work
1. Project creation
2. Project persistence
3. LiDAR capability detection
4. Shared AR session
5. RoomPlan capture
6. Save room
7. 3D room review
8. Sampler placement
9. Sampler ID/metadata
10. Multiple samplers
11. Sampler persistence
12. Manual HVAC placement
13. Save/reopen
14. USDZ export
15. Annotation JSON export
16. Share/export

If these do not work, the MVP is not complete.

## 155. P1: strongly desired
17. HVAC dimensions
18. Manual measurement
19. Return/exhaust support
20. Vent direction
21. CSV export
22. Reference photos
23. Better room metadata
24. Export validation

## 156. P1.5: automatic HVAC
25. Vision rectangle detection
26. 2D → 3D projection
27. Geometry filtering
28. Candidate scoring
29. Temporal stability
30. Spatial deduplication
31. Confirmation interface
32. Rejected-candidate handling
33. Manual fallback

Automatic HVAC is worth doing, but never at the expense of a functioning manual workflow.

## 157. P2: qualitative airflow
34. Supply arrows
35. Return arrows
36. Airflow disclaimer
37. Airflow toggle
38. Coarse vector field
39. Streamlines
40. Wall collision avoidance

## 158. P3: future/optional
41. ARWorldMap relocalization
42. Multi-room structure merging
43. Core ML HVAC model
44. Automatic sampler recognition
45. Custom sampler USDZ models
46. External measurement support
47. CFD backend integration

## 159. Explicit non-goals for today
Do not spend today's critical development time on: photogrammetry, full CFD, Navier-Stokes, cloud accounts, authentication, cloud synchronization, Android, automatic sampler ML, perfect HVAC classification, automatic building maps, BIM conversion, highly polished animations, elaborate branding, multiplayer AR, real-time aerosol dispersion modeling.

## 160. Acceptance Test A: launch
1. Clean build. 2. Install on LiDAR iPad. 3. Launch. 4. Projects screen appears. 5. No crash. PASS required.

## 161. Acceptance Test B: room scan
1. Create project "Test". 2. Start room scan. 3. Walk around ordinary room. 4. Finish. 5. Room processes. 6. 3D model appears. 7. Save. PASS required.

## 162. Acceptance Test C: persistence
1. Scan room. 2. Save. 3. Force quit app. 4. Relaunch. 5. Open project. 6. Open room. 7. Room still exists. PASS required.

## 163. Acceptance Test D: sampler
Physical sampler on table. 1. Enter sampler mode. 2. Place TEST-001. 3. Move around room. 4. Marker remains spatially correct. 5. Save. 6. Reopen stored project. 7. Marker remains correctly aligned in model. PASS required.

## 164. Acceptance Test E: manual HVAC
1. Add supply. 2. Add return. 3. Save. 4. Review model. 5. Restart. 6. Features remain. PASS required.

## 165. Acceptance Test F: automatic HVAC
Room with visible diffuser. 1. View diffuser from multiple angles. 2. Candidate becomes stable. 3. Candidate appears. 4. User confirms. 5. User labels Supply. 6. Dimensions are plausible. 7. Saved HVAC appears in review. If detection fails, manual placement must still succeed.

## 166. Acceptance Test G: false positives
Point at ceiling tile, light fixture, monitor, picture frame, window. Verify: app does not instantly declare them HVAC, candidate can be rejected, rejected object does not immediately reappear continuously.

## 167. Acceptance Test H: export
1. Project has room. 2. Project has sampler. 3. Project has HVAC. 4. Export. 5. Save ZIP to Files. 6. Open ZIP. 7. Inspect contents. 8. Parse JSON. 9. Check CSV. 10. Open USDZ. PASS required.

## 168. Acceptance Test I: airflow
Supply → Sampler → Return. Enable airflow. Verify: arrows/streamlines appear, walls are respected, sampler remains visible, no m/s, no CFM, clearly labeled estimated.

## 169. Full end-to-end field test
Before deployment, START FROM FRESH INSTALL: create project → scan real room → finish scan → confirm/add HVAC → place sampler → add sampler ID → take photo → review room → save → force quit → reopen → confirm data → export → open export outside app. Do this in a real room on the actual deployment iPad.

## 170. Definition of "done"
A feature is not done because the code looks plausible. A feature is done when: it builds, automated tests pass where applicable, it launches, it was exercised, output was inspected, failure states were considered.

## 171. Definition of MVP success
If development time becomes extremely limited, the project is still successful if this workflow is rock solid: SCAN ROOM → PLACE SAMPLER → MARK HVAC → REVIEW IN 3D → SAVE → REOPEN → EXPORT. Everything beyond that is enhancement.

## 172. Long-term product architecture
Indoor room → iPad scan → (RoomPlan geometry + RGB/ML HVAC) → spatial room model → (samplers, HVAC, occupancy) → sampling results → (qualitative airflow, CFD backend) → spatial exposure model.

## 173. Future automatic sampler recognition
Eventually: Camera → Core ML → "AerosolSense" → ARKit/LiDAR → 3D position → user confirms sampler ID. But manual sampler placement is preferable today because there are relatively few samplers and their location matters scientifically.

## 174. Future HVAC ML
Today: Vision rectangle detector + LiDAR/context heuristics → user confirmation. Later: Core ML HVAC detector + LiDAR geometry validation → user confirmation. RGB tells the app what is this. LiDAR tells the app where is it. That division should remain.

## 175. Future CFD
Today's outputs should make later CFD possible. Preserve: room geometry, vent geometry, vent planes, vent orientation, room boundaries, sampler positions, doors/windows, coordinate units. Later measurements can provide CFM, velocity, temperature, pressure, ACH, occupancy loads. Then external CFD software can solve the real airflow problem.

## 176. Final product principle
The application should never favor impressive-looking output over trustworthy spatial data. The hierarchy is: RELIABLE DATA → RELIABLE SAVING → RELIABLE EXPORT → GOOD FIELD UX → AUTOMATION → ADVANCED VISUALIZATION.

## 177. Final engineering principle
The agent building this application should work in small, verifiable increments. Never: implement everything → hope it builds. Always: implement one vertical slice → compile → test → run → inspect → commit → continue.

## 178. Final same-day target
The strongest realistic version by the end of the development session is: native Swift iPad app → RoomPlan + LiDAR room scanning → persistent structured room model → AR sampler placement → manual HVAC placement + experimental automatic HVAC candidates → 3D review → reference photographs → JSON + CSV + USDZ export → optional qualitative airflow arrows.

If this entire path has been run successfully on a real LiDAR-equipped iPad, the application is ready for a first field deployment. If some experimental components are incomplete, ship with them disabled rather than sacrificing the reliability of: scan → annotate → save → reopen → export.
