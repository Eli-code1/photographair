# Indoor Air Mapper Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Use superpowers:test-driven-development inside every task (write the failing test, watch it fail, implement, watch it pass, commit).

**Goal:** A native iPad app that scans a room with LiDAR, records air sampler and HVAC positions with provenance, reviews them in 3D, and exports a validated ZIP of JSON, CSV, and USDZ.

**Architecture:** A pure Swift package (`IndoorAirMapperCore`) holds all models, persistence, export, HVAC scoring, airflow, and presentation logic, and is tested on the Mac with `swift test`. A thin SwiftUI app target holds ARKit, RoomPlan, RealityKit, Vision, and views, and talks to the package through protocols. One shared `ARSession` is used for scanning and annotation.

**Tech Stack:** Swift 6.3, SwiftUI, RoomPlan, ARKit, RealityKit, Vision, XCTest, OSLog, XcodeGen. No third party dependencies.

**Spec:** `docs/spec/indoor-air-mapper-spec.md` (referenced as "spec §N") and `docs/superpowers/specs/2026-09-27-indoor-air-mapper-design.md` (decisions D1 to D12). Executors read both.

## Global Constraints

- Minimum deployment target: iPadOS 18.0. iPad only. Package platforms: `.iOS(.v18), .macOS(.v15)`.
- No third party packages. Nothing is installed with brew, pip, npm, or SPM remote dependencies.
- Package code must NOT import ARKit, RoomPlan, RealityKit, Vision, UIKit, or SwiftUI. Allowed: Foundation, simd, OSLog, Observation, Compression, zlib, CoreGraphics.
- Package uses Swift 6 language mode. App uses Swift 5 language mode with `SWIFT_STRICT_CONCURRENCY = complete`. New concurrency warnings must be fixed, not ignored (spec §100).
- All lengths are meters. All coordinates are ARKit world space from the capture session (spec §146, §147).
- Every JSON root written to disk or to an export contains `"schemaVersion": 1` (spec §71).
- Store the full 4x4 transform for every spatial annotation, never only XYZ (spec §23).
- Never store a position that was not actually determined. A failed raycast is a handled state. `(0,0,0)` is never written as a fallback. Non-finite values are rejected (spec §138).
- No force unwraps (`!`), no `try!`, no `fatalError` in non-test code (spec §93).
- Never display or export invented airflow numbers: no m/s, CFM, ACH (spec §67). Airflow is always labeled "Estimated Air Movement" (spec §57).
- HVAC scores are shown only as "low", "medium", "high". Never as a percent or probability (spec §31).
- Provenance (observed, user-entered, estimated) is kept on every annotation and in every export (spec §4, §73).
- Logging uses `AppLog` (OSLog) with categories app, scan, ar, hvac, persistence, export, airflow. Never log photo data or the text of user notes (spec §90).
- Numbers in CSV and JSON always use "." as the decimal separator regardless of device locale.
- User-facing text: plain language, no em dashes. Error messages say what happened, that the project is still saved (when true), and what to do next (spec §140).
- Exact user-facing strings quoted in the spec (§8, §14, §59, §81, §137, §138, §139, §140, §153) are used verbatim.
- Git: small logical commits with messages like `feat: add project persistence` (spec §141). Do NOT add any `Co-Authored-By` trailer or any mention of Claude or AI to commits. Never push.
- Views contain no domain logic. Logic lives in the package (spec §84).
- Magic numbers live in constants enums (`HVACDetectionConstants`, `AirflowConstants`) (spec §145).

## Commands

| Purpose | Command (run from repo root unless noted) |
|---|---|
| Package tests | `cd Packages/IndoorAirMapperCore && swift test 2>&1 \| tail -40` |
| One test class | `cd Packages/IndoorAirMapperCore && swift test --filter SpatialTransformTests 2>&1 \| tail -40` |
| Regenerate Xcode project (only if `project.yml` changed) | `xcodegen generate` |
| App compile check (no simulator needed) | `xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'generic/platform=iOS' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO build 2>&1 \| grep -E "error:\|warning:\|BUILD" \| sort -u \| tail -40` |

A task is not complete until its own tests pass, the full package test suite passes, and (for app tasks) the app compile check prints `BUILD SUCCEEDED`.

## Review Focus

Failure modes the spec implies but does not spell out. Each has tests in the task that owns the code.

1. **Storage failure or corrupt file** (app killed mid-write, disk full, hand-edited JSON). Expected: the previous good file survives, other projects still list and open, the user sees a clear error. Tests in Task 2.
2. **Hostile text** (project named `Eng/214: "Lab"`, two rooms with the same name, notes containing commas, quotes, newlines, emoji). Expected: export file names are sanitized and unique, CSV is correctly escaped, nothing is lost. Tests in Tasks 6 and 9.
3. **Degenerate geometry** (NaN transform, zero-size rectangle, collinear corners, candidate seen once). Expected: rejected with a handled error, never stored, never scored high. Tests in Tasks 1, 4, 7.
4. **Empty room** (no geometry, no samplers, no HVAC, no photos). Expected: metrics return nil instead of zero, airflow returns an empty estimate, export succeeds with header-only CSV files. Tests in Tasks 3, 5, 9.
5. **Locale** (device set to a region that writes 1,24 instead of 1.24). Expected: forms accept the local format, files always use ".". Tests in Tasks 6 and 7.

---

## Shared Contract

These declarations are fixed. Every task codes against them exactly. Bodies are written by Task 1 unless marked with another task number. All types are `public` with public memberwise initializers (default values where shown).

### Support

```swift
public enum SchemaVersion { public static let current = 1 }
public enum CoordinateUnits { public static let meters = "meters" }

public enum JSONCoding {
    /// prettyPrinted, sortedKeys, ISO 8601 dates (whole seconds).
    public static func encoder() -> JSONEncoder
    public static func decoder() -> JSONDecoder
}

public enum AppLog {
    public static let app, scan, ar, hvac, persistence, export, airflow: Logger   // subsystem "edu.wisc.pathology.IndoorAirMapper"
}

public struct FeatureFlags: Codable, Equatable, Sendable {
    public var automaticHVACDetection = true
    public var qualitativeAirflow = true
    public var airflowStreamlines = true
    public var hvacTrainingDataCapture = false     // opt-in (spec §44)
    public var worldMapPersistence = false         // reserved, not implemented
    public static let defaults = FeatureFlags()
}
```

### Spatial primitives

```swift
public struct CodableVector3: Codable, Hashable, Sendable {
    public var x: Float; public var y: Float; public var z: Float
    public init(x: Float, y: Float, z: Float)
    public init(_ vector: SIMD3<Float>)
    public var simd: SIMD3<Float> { get }
}

public enum SpatialTransformError: Error, Equatable {
    case invalidElementCount(Int)
    case nonFiniteElement(index: Int)
}

/// 16 Floats, column-major, same order as simd_float4x4 columns.
public struct SpatialTransform: Codable, Hashable, Sendable {
    public let matrix: [Float]
    public init(matrix: [Float]) throws            // throws SpatialTransformError
    public init(validating simdMatrix: simd_float4x4) throws
    public init(translation: SIMD3<Float>) throws
    public static let identity: SpatialTransform
    public var simdMatrix: simd_float4x4 { get }
    public var position: SIMD3<Float> { get }       // column 3
    public func settingPosition(_ position: SIMD3<Float>) throws -> SpatialTransform
    public func rotatedAboutWorldY(radians: Float) -> SpatialTransform   // rotates orientation in place, position unchanged
}
// Decoding a matrix with count != 16 or a non-finite element throws DecodingError.dataCorrupted.
// All three initializers throw. There is no way to build an invalid SpatialTransform.

public enum SpatialMath {
    public static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float
    /// Returns the intersection point if segment a->b crosses the rectangle (4 coplanar corners in order).
    public static func segmentIntersection(from a: SIMD3<Float>, to b: SIMD3<Float>, rectangleCorners: [SIMD3<Float>]) -> SIMD3<Float>?
}
```

### Provenance

```swift
public enum PlacementMethod: String, Codable, Sendable, CaseIterable { case lidarRaycast, visionProjection, manualEntry, fixture }
public enum ClassificationMethod: String, Codable, Sendable, CaseIterable { case userConfirmed, userEntered, unclassified }
public enum ProvenanceDetectionMethod: String, Codable, Sendable, CaseIterable { case visionRectangle, manual, notApplicable }
public enum TrackingQuality: String, Codable, Sendable, CaseIterable { case normal, limited, notAvailable, unknown }

public struct AnnotationProvenance: Codable, Hashable, Sendable {
    public var placementMethod: PlacementMethod
    public var classificationMethod: ClassificationMethod
    public var detectionMethod: ProvenanceDetectionMethod
    public var estimated: Bool
    public var trackingQualityAtPlacement: TrackingQuality   // default .unknown
}
```

### Annotations

```swift
public struct SamplerAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var samplerID: String
    public var samplerType: String?
    public var transform: SpatialTransform
    public var surfaceNormal: CodableVector3?
    public var intakeHeightMeters: Double?
    public var cartridgeID: String?
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var provenance: AnnotationProvenance
}

public enum HVACType: String, Codable, Sendable, CaseIterable { case supply, returnAir, exhaust, unknown }
public enum DetectionMethod: String, Codable, Sendable, CaseIterable { case visionAutomatic, manual }
public enum DischargePattern: String, Codable, Sendable, CaseIterable { case downward, fourWay, linear, custom, unknown }

public struct HVACAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var type: HVACType
    public var transform: SpatialTransform
    public var widthMeters: Double?
    public var heightMeters: Double?
    public var surfaceNormal: CodableVector3?        // plane normal pointing into the room. NOT the airflow direction (spec §40)
    public var direction: CodableVector3?            // user-chosen discharge direction (spec §41)
    public var dischargePattern: DischargePattern    // default .unknown
    public var detectionMethod: DetectionMethod
    public var detectionScore: Double?               // heuristic 0...100, nil for manual
    public var userConfirmed: Bool
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var provenance: AnnotationProvenance
    // Reserved for future instruments. Always nil in this version (spec §68).
    public var measuredVelocityMetersPerSecond: Double?
    public var measuredFlowCFM: Double?
    public var temperatureCelsius: Double?
    public var pressurePascals: Double?
    public var areaSquareMeters: Double? { get }     // width * height when both exist
}

public enum PhotoCategory: String, Codable, Sendable, CaseIterable { case roomOverview, sampler, hvac, doorway, window, other }

public struct PhotoAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var roomID: UUID
    public var relativePath: String                  // "photos/001.heic"
    public var category: PhotoCategory
    public var note: String?
    public var capturedAt: Date
    public var cameraTransform: SpatialTransform?
}

public struct MeasurementAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var label: String?
    public var pointA: CodableVector3
    public var pointB: CodableVector3
    public var createdAt: Date
    public var provenance: AnnotationProvenance
    public var distanceMeters: Double { get }        // computed from the points, also encoded for readers
}

public struct ReferencePointAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var label: String
    public var transform: SpatialTransform
    public var notes: String?
    public var createdAt: Date
    public var provenance: AnnotationProvenance
}

public struct RejectedHVACCandidate: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var center: CodableVector3
    public var widthMeters: Double
    public var heightMeters: Double
    public var rejectedAt: Date
}

/// Root of annotations.json
public struct RoomAnnotations: Codable, Equatable, Sendable {
    public var schemaVersion: Int                    // SchemaVersion.current
    public var coordinateUnits: String               // "meters"
    public var roomID: UUID
    public var samplers: [SamplerAnnotation]
    public var hvac: [HVACAnnotation]
    public var photos: [PhotoAnnotation]
    public var measurements: [MeasurementAnnotation]
    public var referencePoints: [ReferencePointAnnotation]
    public var rejectedHVACCandidates: [RejectedHVACCandidate]
    public init(roomID: UUID)                        // everything else empty
}
```

### Project and room

```swift
public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var site: String?
    public var investigator: String?
    public var date: Date
    public var notes: String?
    public var roomIDs: [UUID]                       // display order
    public var createdAt: Date
    public var updatedAt: Date
}

public struct ProjectDraft: Equatable, Sendable {
    public var name: String
    public var site: String?
    public var investigator: String?
    public var date: Date
    public var notes: String?
}

public enum OpeningState: String, Codable, Sendable, CaseIterable { case open, closed, partiallyOpen, unknown }
public enum HVACOperatingState: String, Codable, Sendable, CaseIterable { case on, off, unknown }
public enum ScanStatus: String, Codable, Sendable { case notScanned, complete }
public enum GeometrySource: String, Codable, Sendable { case roomPlan, fixture }

/// Root of room.json
public struct RoomRecord: Codable, Identifiable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: UUID
    public var projectID: UUID
    public var name: String
    public var roomNumber: String?
    public var building: String?
    public var floor: String?
    public var approximateOccupancy: Int?
    public var activity: String?
    public var notes: String?
    public var doorState: OpeningState               // default .unknown
    public var windowState: OpeningState             // default .unknown
    public var hvacOperatingState: HVACOperatingState // default .unknown
    public var scanStatus: ScanStatus                // default .notScanned
    public var geometrySource: GeometrySource?       // nil until geometry exists
    public var scanCompletedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
}

public struct ProjectSummary: Identifiable, Equatable, Sendable {
    public var project: Project
    public var roomCount: Int
    public var samplerCount: Int
    public var hvacCount: Int
    public var id: UUID { project.id }
}

public struct RoomSummary: Identifiable, Equatable, Sendable {
    public var room: RoomRecord
    public var samplerCount: Int
    public var hvacCount: Int
    public var photoCount: Int
    public var id: UUID { room.id }
}
```

### Room geometry

```swift
public enum SurfaceKind: String, Codable, Sendable, CaseIterable { case wall, door, window, opening, floor }
public enum CaptureConfidence: String, Codable, Sendable { case low, medium, high, unknown }

/// A rectangle lying in the local XY plane of `transform`, centered on its origin.
/// dimensions.x = width (local X), dimensions.y = height (local Y), dimensions.z = thickness (usually 0).
/// The surface normal is the local Z axis. This matches RoomPlan's CapturedRoom.Surface convention.
public struct RoomSurface: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: SurfaceKind
    public var transform: SpatialTransform
    public var dimensions: CodableVector3
    public var confidence: CaptureConfidence
    public var doorIsOpen: Bool?                     // only for doors, from RoomPlan when available
    public var parentID: UUID?
    public var worldCorners: [SIMD3<Float>] { get }  // 4 corners, counter-clockwise seen from +Z
    public var worldNormal: SIMD3<Float> { get }     // unit length
}

/// A box centered on `transform`. dimensions = full extents along local X, Y, Z.
public struct RoomObject: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var category: String                      // RoomPlan category name, for example "table", "storage"
    public var transform: SpatialTransform
    public var dimensions: CodableVector3
    public var confidence: CaptureConfidence
}

/// Root of room-geometry.json
public struct RoomGeometry: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var coordinateUnits: String
    public var source: GeometrySource
    public var surfaces: [RoomSurface]
    public var objects: [RoomObject]
    public var capturedAt: Date
}
```

### Airflow

```swift
public struct AirflowSettings: Codable, Equatable, Sendable {
    public var isEnabled = false
    public var disclaimerAcknowledged = false
    public var showStreamlines = true
    public var gridResolutionMeters: Double = 0.35   // spec §60 range 0.25...0.50
}

public struct AirflowProvenance: Codable, Equatable, Sendable {
    public var method = "qualitativePotentialField"
    public var estimated = true
    public var measured = false
}

public enum AirflowArrowKind: String, Codable, Sendable { case supplyDischarge, returnIntake, exhaustIntake }

public struct AirflowArrow: Codable, Hashable, Sendable {
    public var hvacID: UUID
    public var kind: AirflowArrowKind
    public var origin: CodableVector3
    public var direction: CodableVector3             // unit length, dimensionless
}

public enum StreamlineTermination: String, Codable, Sendable { case reachedSink, hitWall, leftRoom, maximumLength, stagnated }

public struct AirflowStreamline: Codable, Hashable, Sendable {
    public var sourceHVACID: UUID
    public var points: [CodableVector3]
    public var termination: StreamlineTermination
}

public struct AirflowEstimate: Codable, Equatable, Sendable {
    public var label = "Estimated Air Movement"
    public var provenance = AirflowProvenance()
    public var arrows: [AirflowArrow]
    public var streamlines: [AirflowStreamline]
    public var generatedAt: Date
}

/// Root of airflow.json
public struct AirflowDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var settings: AirflowSettings
    public var estimate: AirflowEstimate?
    public init(roomID: UUID)
}

public struct AirflowInput: Sendable {
    public var geometry: RoomGeometry?
    public var hvac: [HVACAnnotation]
    public var settings: AirflowSettings
    public var includeStreamlines: Bool
}

public protocol AirflowEstimating: Sendable {
    func estimate(_ input: AirflowInput) throws -> AirflowEstimate
}
```

### Errors

```swift
public enum ScanError: Error, Equatable, LocalizedError {
    case unsupportedDevice
    case cameraPermissionDenied
    case trackingFailed
    case roomProcessingFailed(reason: String)
}

public enum PlacementError: Error, Equatable, LocalizedError {
    case raycastMissed                 // message: spec §138 text verbatim
    case trackingTooPoor               // message: spec §137 text verbatim
    case invalidTransform
}

public enum PersistenceError: Error, Equatable, LocalizedError {
    case projectNotFound(UUID)
    case roomNotFound(UUID)
    case unsupportedSchemaVersion(found: Int, file: String)
    case corruptFile(file: String)
    case writeFailed(file: String, reason: String)
    case invalidData(reason: String)
}

public enum ExportError: Error, Equatable, LocalizedError {
    case failedToEncodeMetadata(file: String)
    case failedToExportRoom(roomName: String)      // message: spec §140 text
    case failedToCreateArchive(reason: String)
    case validationFailed(details: [String])       // message: spec §81 text with details listed
}
```

### Store and export protocols

```swift
public enum RoomArtifact: String, Sendable, CaseIterable {
    case capturedRoom, capturedRoomData, usdz, worldMap, hvacCandidates
    public var fileName: String { get }   // "captured-room.json", "captured-room-data.json", "room.usdz", "world-map.data", "hvac-candidates.json"
}

public struct HVACTrainingSample: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var accepted: Bool
    public var assignedType: HVACType?
    public var boundingBox: [Double]                 // normalized x, y, width, height in the source image
    public var widthMeters: Double?
    public var heightMeters: Double?
    public var surfaceContext: String
    public var capturedAt: Date
}

public protocol ProjectStoring: Sendable {
    func listProjects() async throws -> [ProjectSummary]          // newest first. Corrupt projects are skipped and logged, never thrown.
    func createProject(_ draft: ProjectDraft) async throws -> Project
    func loadProject(id: UUID) async throws -> Project
    func saveProject(_ project: Project) async throws
    func deleteProject(id: UUID) async throws

    func createRoom(projectID: UUID, name: String) async throws -> RoomRecord
    func roomSummaries(projectID: UUID) async throws -> [RoomSummary]
    func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord
    func saveRoom(_ room: RoomRecord) async throws
    func deleteRoom(projectID: UUID, roomID: UUID) async throws

    func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations   // returns empty annotations if the file does not exist yet
    func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws

    func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry?
    func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws

    func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument       // returns default document if missing
    func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws

    func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws
    func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws
    func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL?   // nil if the file does not exist

    func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String   // returns "photos/001.heic"
    func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws
    func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL?

    func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws
    func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL?                    // nil for stores with no disk backing
}

public struct ExportValidationReport: Equatable, Sendable {
    public var checks: [ExportCheck]                 // each: name, passed, detail
    public var passed: Bool { get }
}
public struct ExportCheck: Equatable, Sendable { public var name: String; public var passed: Bool; public var detail: String? }

public struct ExportResult: Equatable, Sendable {
    public var archiveURL: URL
    public var archiveFileName: String               // "IndoorAirMapper-Engineering214.zip"
    public var report: ExportValidationReport
    public var roomCount: Int
    public var samplerCount: Int
    public var hvacCount: Int
}

public protocol ProjectExporting: Sendable {
    func exportProject(id: UUID) async throws -> ExportResult   // throws ExportError
}
```

### HVAC detection (Task 4)

```swift
public enum HVACDetectionConstants {
    public static let minimumStableObservations = 4
    public static let mergeDistanceMeters: Float = 0.20
    public static let mergeNormalAngleDegrees: Float = 25
    public static let mergeSizeRatioLimit: Float = 2.0          // sides may differ by at most this factor
    public static let maximumPositionSpreadMeters: Float = 0.10  // above this a candidate is "unstable"
    public static let minimumPlausibleSideMeters: Float = 0.10
    public static let maximumPlausibleSideMeters: Float = 1.50
    public static let obviouslyTooSmallSideMeters: Float = 0.08
    public static let maximumPlaneFitErrorMeters: Float = 0.03
    public static let ceilingProximityMeters: Float = 0.30
    public static let highWallMinimumHeightMeters: Float = 1.80
    public static let highWallMinimumHeightFraction: Float = 0.60
    public static let floorProximityMeters: Float = 0.15
    public static let furnitureHeightRangeMeters: ClosedRange<Float> = 0.30...1.20
    public static let staleCandidateSeconds: TimeInterval = 10
    public static let rejectedSuppressionRadiusMeters: Float = 0.35
    public static let frameIntervalSeconds: TimeInterval = 0.5
    public static let highConfidenceMinimumScore = 70
    public static let mediumConfidenceMinimumScore = 45
}

/// A rectangle found in the camera image. Corners are normalized 0...1 with the origin at the TOP LEFT of the image.
public struct HVACImageCandidate: Equatable, Sendable {
    public var topLeft, topRight, bottomRight, bottomLeft: CGPoint
    public var visionConfidence: Float
    public var grilleScore: Double?                  // 0...1
}

public struct HVACWorldObservation: Equatable, Sendable {
    public var center: SIMD3<Float>
    public var normal: SIMD3<Float>                  // unit, pointing toward the camera side
    public var widthMeters: Float
    public var heightMeters: Float
    public var planeFitErrorMeters: Float
    public var visionConfidence: Float
    public var grilleScore: Double?
    public var timestamp: TimeInterval
}

public enum WorldRectangleEstimator {
    /// corners in order topLeft, topRight, bottomRight, bottomLeft. Returns nil for non-finite, collinear, or zero-size input.
    public static func estimate(corners: [SIMD3<Float>], cameraPosition: SIMD3<Float>, visionConfidence: Float, grilleScore: Double?, timestamp: TimeInterval) -> HVACWorldObservation?
}

public enum HVACCandidateStatus: String, Codable, Sendable { case tracking, stable }

public struct HVACCandidate: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var center: CodableVector3                // running mean
    public var normal: CodableVector3                // running mean, normalized
    public var widthMeters: Float                    // running mean
    public var heightMeters: Float
    public var observationCount: Int
    public var positionSpreadMeters: Float           // max distance of any observation from the mean
    public var meanPlaneFitErrorMeters: Float
    public var meanGrilleScore: Double?
    public var firstSeen: TimeInterval
    public var lastSeen: TimeInterval
    public var status: HVACCandidateStatus
}

public struct HVACCandidateTracker: Sendable {
    public init(rejected: [RejectedHVACCandidate] = [])
    public mutating func ingest(_ observation: HVACWorldObservation)
    public mutating func reject(candidateID: UUID, at date: Date) -> RejectedHVACCandidate?
    public mutating func remove(candidateID: UUID)               // after confirmation
    public mutating func pruneStale(now: TimeInterval)
    public var candidates: [HVACCandidate] { get }
    public var stableCandidates: [HVACCandidate] { get }
}

public struct RoomSpatialContext: Equatable, Sendable {
    public var floorY: Float?
    public var ceilingY: Float?
}

public enum HVACSurfaceContext: String, Codable, Sendable { case ceiling, upperWall, lowerWall, floor, furnitureHeightSurface, unknown }
public enum HVACConfidenceLevel: String, Codable, Sendable { case low, medium, high }

public struct HVACCandidateScore: Equatable, Sendable {
    public var total: Int                             // 0...100
    public var level: HVACConfidenceLevel
    public var surfaceContext: HVACSurfaceContext
    public var components: [String: Int]              // factor name to points, for diagnostics
}

public struct HVACCandidateScorer: Sendable {
    public init()
    public func score(_ candidate: HVACCandidate, context: RoomSpatialContext) -> HVACCandidateScore
}

public enum GrilleTextureAnalyzer {
    /// luminance: row-major 8 bit samples. Returns 0...1. Regular stripes score high, flat or random areas score low.
    public static func score(luminance: [UInt8], width: Int, height: Int) -> Double
}
```

### Geometry metrics, camera, demo data (Task 3)

```swift
public struct RoomDimensions: Equatable, Sendable {
    public var widthMeters: Double                    // bounding box X extent
    public var lengthMeters: Double                   // bounding box Z extent
    public var heightMeters: Double?                  // ceilingY - floorY
    public var floorAreaSquareMeters: Double?
    public var volumeCubicMeters: Double?
    public var volumeIsApproximate: Bool              // true when floor area came from the bounding box
}

public extension RoomGeometry {
    var boundsMin: SIMD3<Float>? { get }              // nil when there are no surfaces
    var boundsMax: SIMD3<Float>? { get }
    var floorY: Float? { get }
    var ceilingY: Float? { get }
    var dimensions: RoomDimensions? { get }
    var spatialContext: RoomSpatialContext { get }
}

public struct SamplerMetrics: Equatable, Sendable {
    public var heightAboveFloorMeters: Double?
    public var nearestVentMeters: Double?
    public var nearestSupplyMeters: Double?
    public var nearestReturnMeters: Double?
    public var nearestWallMeters: Double?
    public var nearestDoorMeters: Double?
}

public enum DerivedMetrics {
    public static func samplerMetrics(for sampler: SamplerAnnotation, annotations: RoomAnnotations, geometry: RoomGeometry?) -> SamplerMetrics
    public static func supplyToReturnDistances(annotations: RoomAnnotations) -> [(supplyID: UUID, returnID: UUID, meters: Double)]
}

public struct OrbitCamera: Equatable, Sendable {
    public var target: SIMD3<Float>
    public var distance: Float
    public var azimuthRadians: Float
    public var elevationRadians: Float
    public static func framing(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) -> OrbitCamera   // perspective default
    public static func topView(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) -> OrbitCamera
    public mutating func orbit(deltaAzimuth: Float, deltaElevation: Float)   // elevation clamped to -5...89.9 degrees
    public mutating func zoom(scale: Float)                                  // distance clamped to 0.3...60
    public mutating func pan(deltaRight: Float, deltaUp: Float)
    public var position: SIMD3<Float> { get }
    public var transformMatrix: simd_float4x4 { get }                         // camera looking at target, +Y up
}

public struct DemoProjectBundle: Sendable {
    public var project: Project
    public var room: RoomRecord
    public var geometry: RoomGeometry
    public var annotations: RoomAnnotations
    public var airflow: AirflowDocument
}

public enum DemoClassroom {
    public static let projectName = "Demo Classroom"
    public static func make(now: Date = Date()) -> DemoProjectBundle
    @discardableResult public static func install(into store: any ProjectStoring, now: Date = Date()) async throws -> DemoProjectBundle
}
```

### Presentation (Task 7)

```swift
public enum LocalizedNumberParser {
    /// Accepts "1.24", "1,24", " 1.24 m". Returns nil for empty or unparseable text.
    public static func parseMeters(_ text: String, locale: Locale = .current) -> Double?
    public static func formatMeters(_ value: Double, fractionDigits: Int = 2, locale: Locale = .current) -> String   // "1.24 m"
}

public struct SamplerFormValues: Equatable, Sendable {
    public var samplerID = ""
    public var samplerType: String? = nil
    public var intakeHeightText = ""
    public var cartridgeID = ""
    public var notes = ""
}

public enum SamplerFormIssue: Equatable, Sendable { case samplerIDRequired, duplicateSamplerID(String), intakeHeightNotANumber, intakeHeightOutOfRange }

public enum SamplerFormValidator {
    public static let knownSamplerTypes = ["AerosolSense", "Other"]
    /// duplicate ID is a warning (allowed to save). The other issues block saving.
    public static func issues(for values: SamplerFormValues, existingSamplerIDs: [String], locale: Locale = .current) -> [SamplerFormIssue]
    public static func isBlocking(_ issue: SamplerFormIssue) -> Bool
}

/// The single place where annotations are changed and saved (spec §94). One instance per open room.
public actor AnnotationEditor {
    public init(store: any ProjectStoring, projectID: UUID, roomID: UUID)
    public func load() async throws -> RoomAnnotations
    public var current: RoomAnnotations { get }

    @discardableResult public func addSampler(values: SamplerFormValues, transform: SpatialTransform, surfaceNormal: SIMD3<Float>?, provenance: AnnotationProvenance, now: Date) async throws -> SamplerAnnotation
    public func updateSampler(id: UUID, values: SamplerFormValues, now: Date) async throws
    public func moveSampler(id: UUID, to transform: SpatialTransform, placementMethod: PlacementMethod, trackingQuality: TrackingQuality, now: Date) async throws
    public func deleteSampler(id: UUID) async throws

    @discardableResult public func addManualHVAC(type: HVACType, transform: SpatialTransform, surfaceNormal: SIMD3<Float>?, widthMeters: Double?, heightMeters: Double?, trackingQuality: TrackingQuality, now: Date) async throws -> HVACAnnotation
    @discardableResult public func confirmCandidate(_ candidate: HVACCandidate, score: HVACCandidateScore, type: HVACType, now: Date) async throws -> HVACAnnotation
    public func rejectCandidate(_ candidate: HVACCandidate, now: Date) async throws
    public func updateHVAC(_ annotation: HVACAnnotation, now: Date) async throws
    public func moveHVAC(id: UUID, to transform: SpatialTransform, placementMethod: PlacementMethod, trackingQuality: TrackingQuality, now: Date) async throws
    public func deleteHVAC(id: UUID) async throws

    @discardableResult public func addMeasurement(pointA: SIMD3<Float>, pointB: SIMD3<Float>, label: String?, trackingQuality: TrackingQuality, now: Date) async throws -> MeasurementAnnotation
    public func deleteMeasurement(id: UUID) async throws
    @discardableResult public func addReferencePoint(label: String, transform: SpatialTransform, trackingQuality: TrackingQuality, now: Date) async throws -> ReferencePointAnnotation
    public func deleteReferencePoint(id: UUID) async throws

    /// Saves the image first, then the annotation. If the image save throws, annotations are unchanged (spec §134).
    @discardableResult public func addPhoto(imageData: Data, fileExtension: String, category: PhotoCategory, note: String?, cameraTransform: SpatialTransform?, now: Date) async throws -> PhotoAnnotation
    public func deletePhoto(id: UUID) async throws
}
```

### Archive and CSV (Task 6)

```swift
public struct ZipEntry: Equatable, Sendable {
    public var path: String                           // forward slashes, no leading slash
    public var uncompressedSize: Int
    public var crc32: UInt32
}

public enum ZipArchiveError: Error, Equatable { case invalidPath(String), cannotReadSource(String), cannotWrite(String), notAZipFile, truncated, checksumMismatch(path: String), unsupportedCompression(path: String), entryNotFound(String) }

public enum ZipArchiveWriter {
    /// Zips the CONTENTS of `directory` so that every entry path starts with `rootFolderName/`.
    public static func createArchive(at archiveURL: URL, fromDirectory directory: URL, rootFolderName: String) throws
}

public struct ZipArchiveReader: Sendable {
    public init(url: URL) throws
    public var entries: [ZipEntry] { get }
    public func data(forEntryPath path: String) throws -> Data   // verifies CRC
}

public enum CSVExporter {
    public static let samplerHeader = "room_id,sampler_id,sampler_type,x_m,y_m,z_m,intake_height_m,notes"
    public static let hvacHeader = "room_id,hvac_id,type,x_m,y_m,z_m,width_m,height_m,detection_method,user_confirmed"
    public static func escape(_ field: String) -> String
    public static func samplersCSV(roomID: String, samplers: [SamplerAnnotation]) -> String
    public static func hvacCSV(roomID: String, hvac: [HVACAnnotation]) -> String
}
// Line ending "\r\n" (RFC 4180). Numbers: fixed 4 decimal places, "." separator. Empty optional = empty field. Booleans "true"/"false".
```

### App target fixed entry points

These view initializers are fixed so that tasks can replace a stub without touching navigation. Every view reads services from `@Environment(AppEnvironment.self)`.

```swift
struct ScanFlowView: View { init(projectID: UUID, roomID: UUID) }               // full screen. Task 10
struct AnnotateView: View { init(projectID: UUID, roomID: UUID) }               // full screen. Task 12
struct HVACCandidateReviewView: View { init(projectID: UUID, roomID: UUID) }    // Task 13
struct RoomReviewView: View { init(projectID: UUID, roomID: UUID) }             // Task 11
struct ExportView: View { init(projectID: UUID) }                               // Task 14
```

---

## File ownership

| Task | Owns (creates or edits) |
|---|---|
| 1 | `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/{Models,Support}/**`, `Persistence/ProjectStoring.swift`, `Persistence/InMemoryProjectStore.swift`, `Export/ProjectExporting.swift`, `Airflow/AirflowEstimating.swift`, matching tests |
| 2 | `Persistence/{FileStore,SchemaMigration,ProjectSerializer,ProjectStore,ProjectManifest}.swift`, tests |
| 3 | `Geometry/**`, `Fixtures/**`, `Tests/.../Fixtures/*.json`, tests |
| 4 | `HVACDetection/**`, tests |
| 5 | `Airflow/**` except `AirflowEstimating.swift`, tests |
| 6 | `Export/{ZipArchiveWriter,ZipArchiveReader,CSVExporter}.swift`, tests |
| 7 | `Presentation/**`, tests |
| 8 | `IndoorAirMapper/App/**`, `IndoorAirMapper/Views/{Projects,Settings}/**`, stub files for the five fixed entry points |
| 9 | `Export/{ExportService,ProjectPackager,ExportModels,ExportValidator,ExportReadme}.swift`, tests |
| 10 | `IndoorAirMapper/AR/**`, `IndoorAirMapper/RoomScanning/**`, `IndoorAirMapper/Views/Scan/**`, `IndoorAirMapper/HVACDetection/HVACDetectionPipeline.swift` (stub) |
| 11 | `IndoorAirMapper/Views/Review/**`, `IndoorAirMapper/Airflow/**`, `IndoorAirMapper/Rendering/**` |
| 12 | `IndoorAirMapper/Views/Annotate/**` |
| 13 | `IndoorAirMapper/HVACDetection/**`, `IndoorAirMapper/Views/Annotate/HVACCandidateReviewView.swift` |
| 14 | `IndoorAirMapper/Views/Export/**` |
| 15 | `IndoorAirMapper/Views/Settings/{Diagnostics,SystemStatus}*.swift`, `IndoorAirMapperUITests/**`, `README.md`, `docs/DEVICE-TEST-CHECKLIST.md` |

A task that needs a change outside the files it owns makes the smallest possible change and lists it in its report.

## Execution waves

| Wave | Tasks | How |
|---|---|---|
| 0 | Bootstrap (spec Phase 0) | Controller, inline |
| 1 | 1 | One agent on `main` |
| 2 | 2, 3, 4, 5, 6, 7, 8 | Parallel, one git worktree each, merged by the controller |
| 3 | 9, 10, 11 | Parallel worktrees |
| 4 | 12, 13, 14 | Parallel worktrees |
| 5 | 15, full verification, final review | Controller plus agents |

---

## Task 0: Repository bootstrap (spec §112)

**Files:** `project.yml`, `Config/Signing.xcconfig`, `IndoorAirMapper/App/IndoorAirMapperApp.swift`, `IndoorAirMapper/Resources/Assets.xcassets`, `Packages/IndoorAirMapperCore/Package.swift`, one placeholder source and test, `README.md`, `.gitignore`.

- [ ] Package skeleton builds and its one test passes with `swift test`.
- [ ] `xcodegen generate` produces `IndoorAirMapper.xcodeproj` using synced folders, so adding a Swift file never requires regenerating the project.
- [ ] App compile check prints `BUILD SUCCEEDED`.
- [ ] Commit: `chore: bootstrap repository, package, and Xcode project`.

## Task 1: Core contract

**Interfaces:** Produces everything in the Shared Contract sections Support, Spatial primitives, Provenance, Annotations, Project and room, Room geometry, Airflow (types and protocol only), Errors, Store and export protocols, plus `InMemoryProjectStore` (an actor that implements all of `ProjectStoring` in memory, returns `nil` URLs, numbers photos `photos/001.<ext>` upward).

**Required tests (XCTest, one file per type group):**

- `SpatialTransformTests`
  - A matrix with translation (1.5, -2.25, 3) and a 30 degree yaw encodes to JSON and decodes to an equal value, element by element.
  - `init(matrix:)` with 15 elements throws `.invalidElementCount(15)`.
  - `init(matrix:)` with `Float.nan` at index 7 throws `.nonFiniteElement(index: 7)`. Same for `.infinity`.
  - Decoding `{"matrix":[1,2,3]}` throws `DecodingError`.
  - `position` returns column 3. `settingPosition` changes only column 3.
  - `rotatedAboutWorldY(radians: .pi / 2)` leaves position unchanged and maps the local X axis to world -Z (within 1e-5).
  - Encoded JSON has exactly one key, `matrix`, holding 16 numbers.
- `SpatialMathTests`
  - distance((0,0,0), (3,4,0)) == 5 (spec §103).
  - A segment from (0,1,-1) to (0,1,1) crosses a 2x2 rectangle centered at (0,1,0) in the XY plane and returns (0,1,0).
  - A segment that stops short of the plane returns nil. A segment that crosses the plane outside the rectangle returns nil. A segment parallel to the plane returns nil. Fewer than 4 corners returns nil.
- `RoomSurfaceGeometryTests`
  - Identity transform, dimensions (4, 2.5, 0): corners are (±2, ±1.25, 0), normal is (0,0,1).
  - A floor built by rotating -90 degrees about X has normal (0,1,0) within 1e-5.
- `ModelCodingTests`
  - Round trip of fully populated `SamplerAnnotation`, `HVACAnnotation`, `RoomAnnotations`, `RoomRecord`, `Project`, `RoomGeometry`, `AirflowDocument` (dates with whole seconds) gives equal values.
  - Encoded `RoomAnnotations`, `RoomRecord`, `Project`, `RoomGeometry`, `AirflowDocument` each contain `"schemaVersion" : 1`.
  - Encoded `HVACAnnotation` for `.returnAir` contains `"returnAir"`. The four reserved measurement fields are absent or null when nil.
  - Encoded provenance contains the keys `placementMethod`, `classificationMethod`, `detectionMethod`, `estimated` (spec §73).
  - Encoded `AirflowEstimate` provenance is `method: qualitativePotentialField, estimated: true, measured: false`.
  - `MeasurementAnnotation` from (0,0,0) to (3,4,0) has `distanceMeters == 5` and the encoded JSON contains `distanceMeters`.
  - `JSONCoding.encoder()` refuses to encode a Double `.nan` (throws), so bad numbers can never reach disk.
- `ErrorMessageTests`
  - `PlacementError.raycastMissed.errorDescription` contains "Couldn't determine that 3D position."
  - `ExportError.validationFailed(details: ["annotations.json failed validation."]).errorDescription` contains "Export could not be completed." and the detail.
  - `ExportError.failedToExportRoom(roomName: "214").errorDescription` contains "Your project is still saved."
  - `ScanError.unsupportedDevice.errorDescription` contains "requires a LiDAR-equipped".
  - No error description contains an em dash.
- `InMemoryProjectStoreTests`
  - Create project, create room, save annotations with one sampler: `listProjects()` returns roomCount 1 and samplerCount 1.
  - `loadAnnotations` for a room with nothing saved returns empty annotations with the right roomID.
  - `loadProject` with an unknown ID throws `.projectNotFound`.
  - `deleteRoom` removes the room from `project.roomIDs`.
  - Two photos saved give `photos/001.heic` then `photos/002.heic`.

**Commits:** one per type group, for example `feat: add spatial transform with validation`.

## Task 2: Persistence (spec §70, §74, §94, §95, §96)

**Interfaces:** Consumes Task 1. Produces:

```swift
public struct FileStore: Sendable {
    public init()
    /// encode, write "<name>.tmp-<uuid>" in the same directory, decode it back as T to validate, then replace the destination.
    public func writeAtomically<T: Codable & Sendable>(_ value: T, to url: URL) throws
    public func writeAtomically(data: Data, to url: URL) throws
    public func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T    // goes through SchemaMigration
}
public enum SchemaMigration {
    public static func schemaVersion(in data: Data, file: String) throws -> Int
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data, file: String) throws -> T   // switch on version: 1 decodes, anything else throws unsupportedSchemaVersion
}
public struct ProjectManifest: Codable, Equatable, Sendable { schemaVersion, projectID, appVersion, updatedAt, rooms: [ManifestRoom(roomID, name, files: [String])] }
public actor ProjectStore: ProjectStoring {
    public init(rootDirectory: URL)     // creates "<root>/Projects" on first use
    public static func defaultRootDirectory() throws -> URL   // Application Support
}
```

Disk layout is exactly spec §70, plus `room-geometry.json` and `training/` inside each room folder. `manifest.json` is rewritten whenever a project or room is saved.

**Required tests (`ProjectStoreTests`, `FileStoreTests`, `SchemaMigrationTests`), each using a fresh temp directory:**

- Create "Project A" with a store, make a NEW store instance on the same directory, `listProjects()` contains "Project A" with equal fields (spec §113).
- Full round trip through a new store instance: room, annotations (3 samplers TEST-001, TEST-002, TEST-003 with distinct transforms), geometry, airflow settings, artifact bytes, photo bytes all come back equal (spec §119).
- Files exist at the exact paths of spec §70.
- Every JSON file written contains `"schemaVersion" : 1`.
- A file with `"schemaVersion": 99` throws `.unsupportedSchemaVersion(found: 99, ...)`. A file with no schemaVersion throws `.corruptFile`.
- Truncated JSON in one project's `project.json`: `listProjects()` still returns the other project and does not throw. `loadProject` for the broken one throws `.corruptFile`.
- `writeAtomically` when the destination directory is read-only throws `.writeFailed` and the previous file content is unchanged.
- After any successful or failed write, no `*.tmp-*` files remain in the directory.
- Saving annotations whose roomID has no room throws `.roomNotFound`.
- Photos: save three, delete `photos/002.heic`, save another, new one is `photos/004.heic` (numbers are never reused).
- `importArtifact` copies a file from another directory and replaces an older artifact.
- `deleteRoom` removes the folder and the ID from `project.roomIDs`. `deleteProject` removes the project folder.
- 50 concurrent `saveAnnotations` calls leave a file that decodes.
- `saveTrainingSample` writes `training/candidate-0001.<ext>` and `training/candidate-0001.json`.
- `listProjects()` is sorted by `updatedAt`, newest first.

## Task 3: Geometry metrics, orbit camera, demo classroom

**Interfaces:** Consumes Task 1. Produces the "Geometry metrics, camera, demo data" contract.

Demo classroom: 8 m (X) by 6 m (Z) by 3 m (Y) room, floor at y = 0, centered on the origin. 4 walls, 1 floor surface, 1 door (0.9 x 2.1) in the -Z wall, 1 window (1.5 x 1.2) in the +X wall, 1 table object (1.6 x 0.75 x 0.8) and 1 storage object. Samplers `AE-104` at (1.0, 0.95, 0.5) and `AE-105` at (-2.0, 1.2, -1.0). Supplies at (-2.5, 3.0, 0) and (1.5, 3.0, 1.5) on the ceiling, 0.61 x 0.61, normal (0,-1,0), discharge `.fourWay` and `.downward`. One return at (3.99, 2.4, -2.0) on the +X wall, 0.84 x 0.25, normal (-1,0,0). All provenance `placementMethod: .fixture`. Geometry source `.fixture`.

**Required tests:**

- `RoomGeometryMetricsTests`: demo geometry gives floorY 0, ceilingY 3, width 8, length 6, height 3, floor area 48, volume 144, `volumeIsApproximate == false`. Geometry with walls but no floor surface gives volume 144 with `volumeIsApproximate == true`. Geometry with no surfaces gives `dimensions == nil`, `floorY == nil`.
- `DerivedMetricsTests`: sampler at (0,1,0), supply at (3,1,4), return at (0,1,-2): nearestSupply 5, nearestReturn 2, nearestVent 2. No HVAC gives nil for all three. No geometry gives nil height above floor. Demo sampler AE-104 has heightAboveFloor 0.95. Nearest wall distance for a sampler at (3,1,0) in the demo room is 1.0.
- `OrbitCameraTests`: `framing` looks at the bounds center, and all 8 bounds corners are in front of the camera. `topView` has elevation at the clamp maximum and position directly above the center. Orbit beyond the limit clamps. Zoom clamps at 0.3 and 60. `transformMatrix` has no NaN when looking straight down. Pan moves target and position by the same vector.
- `DemoClassroomTests`: counts are exactly 1 room, 2 samplers, 2 supplies, 1 return, 1 window, 1 door (spec §148). `install(into:)` an `InMemoryProjectStore` then `listProjects()` shows it. Every annotation position lies inside the room bounds.
- `FixtureFileTests`: `sample-project.json`, `sample-room.json`, `sample-annotations.json`, `sample-hvac-candidates.json`, `sample-room-geometry.json` exist in the test bundle and decode to the contract types (spec §109). The fixture files are generated once from `DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000))`.

## Task 4: HVAC detection core (spec §29 to §33, §104)

**Interfaces:** Consumes Task 1. Produces the "HVAC detection" contract.

Scoring rules (all values from `HVACDetectionConstants`):

| Factor | Points | Condition |
|---|---|---|
| rectangleDetection | +20 | always (a candidate exists only because a rectangle was detected) |
| stableOverTime | +15 | observationCount >= minimumStableObservations AND positionSpread <= maximumPositionSpread |
| ceilingLocation | +25 | normal points down (normal.y < -0.8) AND center within ceilingProximity of ceilingY |
| highWallLocation | +15 | wall-like (abs(normal.y) < 0.3) AND height above floor >= max(1.80, 0.60 x room height) |
| plausibleDimensions | +10 | both sides within 0.10...1.50 m |
| grilleStructure | +10 | meanGrilleScore >= 0.5 |
| planeAgreement | +5 | meanPlaneFitError <= 0.03 |
| onFloor | -40 | normal up (normal.y > 0.8) AND within floorProximity of floorY |
| furnitureHeightSurface | -30 | normal up AND height above floor within 0.30...1.20 |
| tooSmall | -20 | either side < 0.08 |

Total is clamped to 0...100. Level: high >= 70, medium >= 45, else low. When floorY or ceilingY is nil the location factors score 0 and the context is `.unknown`.

Tracker rules: an observation merges into an existing candidate when center distance <= 0.20 m AND angle between normals <= 25 degrees AND each side ratio is within 1/2...2. Otherwise it starts a new candidate. An observation within 0.35 m of a rejected candidate's center is dropped. A candidate becomes `.stable` at 4 observations with spread <= 0.10 m. `pruneStale` removes `.tracking` candidates not seen for 10 s. Stable candidates are never pruned.

**Required tests:**

- `WorldRectangleEstimatorTests`: a 0.6 x 0.4 rectangle on the ceiling (y = 3) seen from a camera at (0,1.5,0) gives width 0.6, height 0.4, normal (0,-1,0), plane fit error about 0. Moving one corner 0.05 m off the plane gives plane fit error > 0.01. Collinear corners return nil. A NaN corner returns nil. Three corners return nil. Two identical corners return nil.
- `HVACCandidateTrackerTests`: the three observations of spec §33 give ONE candidate with count 3. Observations 1.0 m apart give two candidates (spec §103). Same center, normals 90 degrees apart, give two. Same center, size 0.6 vs 0.1, give two. Status is `.tracking` at 3 observations and `.stable` at 4 (spec §32). After `reject`, 10 more observations at that place create no candidate (spec §166). Rejected candidates passed to `init(rejected:)` suppress too. `pruneStale` removes a 1-observation candidate after 10 s and keeps a stable one. Running mean of centers is within 0.005 m of the arithmetic mean.
- `HVACCandidateScorerTests`: ceiling, 0.6 x 0.6, 6 observations, grille 0.8, fit error 0.01, room floor 0 and ceiling 3: total 85, level high, context ceiling (spec §104). Rectangle on a table at y = 0.75 facing up, 0.4 x 0.3, 6 observations: level low, context furnitureHeightSurface (spec §104). Upper wall at y = 2.4: context upperWall, level medium or high. Floor rectangle: level low. Single observation on the ceiling: no stability points, level below high. Side of 0.05 m: tooSmall applied. Context with nil floor and ceiling: context unknown, no crash. Total never leaves 0...100 for 500 random candidates.
- `GrilleTextureAnalyzerTests`: 64 x 64 image of 4 pixel wide black and white stripes scores >= 0.6 (both horizontal and vertical stripes). Flat gray scores <= 0.1. Seeded random noise scores < 0.5. Empty array, or width x height not matching the count, returns 0.

## Task 5: Airflow core (spec §57 to §67, §105)

**Interfaces:** Consumes Task 1. Produces:

```swift
public enum AirflowConstants {   // dimensionless or meters. No speeds exist anywhere in this module.
    public static let decayDistanceMeters: Float = 1.5
    public static let sinkClampDistanceMeters: Float = 0.30
    public static let streamlineStepMeters: Float = 0.10
    public static let streamlineMaximumLengthMeters: Float = 15
    public static let streamlineSeedOffsetMeters: Float = 0.25
    public static let stagnationThreshold: Float = 1e-4
    public static let obstacleMinimumSizeMeters: Float = 0.80
    public static let intakeArrowStandoffMeters: Float = 0.60
    public static let fourWayDownwardTiltDegrees: Float = 45
}
public struct AirflowGrid: Sendable { init?(geometry: RoomGeometry, resolutionMeters: Double); var cellCenters; func isUsable(_ point: SIMD3<Float>) -> Bool }
public struct QualitativeAirflowEstimator: AirflowEstimating { public init(); public func fieldDirection(at point: SIMD3<Float>, input: AirflowInput) -> SIMD3<Float>? }
public enum StreamlineGenerator { public static func streamlines(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> [AirflowStreamline] }
```

Rules: spec §61 to §64. Supply discharge direction is `direction` if set, else by pattern (`downward`: (0,-1,0). `fourWay`: four arrows tilted 45 degrees down along the vent's local +X, -X, +Y, -Y. `linear`, `custom`, `unknown`: `surfaceNormal`, or (0,-1,0) if that is missing too). Returns and exhausts are sinks. HVAC of type `.unknown` produces no arrows and no influence. A streamline segment that crosses a wall surface terminates with `.hitWall` at the crossing point, unless the crossing point lies inside an `opening` surface or a door with `doorIsOpen == true`, in which case it terminates with `.leftRoom`. Objects whose largest side is >= 0.80 m are obstacles: cells inside them are unusable and streamlines stop at them with `.hitWall`.

**Required tests:**

- Supply at the left (x = -3), return at the right (x = 3), no obstacles, 8 x 6 x 3 room: field direction at the room center has a positive X component greater than its absolute Y and Z components (spec §105).
- Same setup with a full height wall surface at x = 0: no streamline contains two consecutive points on opposite sides of x = 0, and at least one streamline has termination `.hitWall` (spec §105).
- Same wall with an `opening` surface covering the crossing point: streamline terminates `.leftRoom`, not `.hitWall`.
- A streamline from a supply 2 m from a return with nothing between ends with `.reachedSink`.
- Field direction is finite when the query point equals the sink position exactly (clamp works).
- No HVAC at all: empty arrows, empty streamlines, no throw. Geometry nil: arrows are still produced from HVAC annotations, streamlines are empty.
- Supplies only (no sinks): streamlines end with `.maximumLength`, `.hitWall`, or `.stagnated`, and every point is inside the room bounds.
- `fourWay` supply gives exactly 4 arrows, each unit length, each with negative Y. `downward` gives exactly 1. A return gives 1 arrow that points toward the vent.
- `.unknown` type HVAC gives no arrows.
- Every streamline has at most 151 points and no two consecutive points are more than 0.11 m apart.
- `includeStreamlines: false` gives arrows only.
- The JSON of any produced `AirflowEstimate`, lowercased, contains none of: "velocity", "speed", "cfm", "ach", "m/s" (spec §67).
- Demo classroom input runs in under 1 second and yields at least 3 streamlines.

## Task 6: ZIP archive and CSV (spec §79)

**Interfaces:** Consumes Task 1. Produces the "Archive and CSV" contract.

ZIP details: local file headers, central directory, end of central directory record. Method 8 (deflate through the Compression framework's `COMPRESSION_ZLIB`, which is raw deflate) when it makes the entry smaller, otherwise method 0 (stored). CRC32 from zlib. General purpose bit 11 set (UTF-8 names). Entries are written in sorted path order so output is deterministic. DOS timestamps use a fixed date when `SOURCE_DATE_EPOCH`-style determinism is needed by tests (writer takes an optional `modificationDate` parameter, default now). Directories are not written as separate entries. Archives and single files above 4 GB are rejected with `.cannotWrite` (no ZIP64).

**Required tests:**

- `ZipArchiveTests`: a directory with `a.txt`, `nested/b.json`, `nested/deep/c.bin` (1 MB of seeded random bytes), and an empty file round trips through `ZipArchiveReader` byte for byte, and every entry path starts with the root folder name. On macOS (`#if os(macOS)`) `/usr/bin/unzip -t <archive>` exits 0, and `/usr/bin/unzip` into a temp folder reproduces identical files. A file named `room ü 214/notes é.txt` round trips. A highly compressible 1 MB file produces an archive smaller than 100 KB. Flipping one byte inside an entry's data makes `data(forEntryPath:)` throw `.checksumMismatch`. A file cut to half its length makes `init(url:)` throw `.truncated` or `.notAZipFile`. A non-ZIP file throws `.notAZipFile`. `data(forEntryPath:)` for a missing path throws `.entryNotFound`. An empty source directory produces a valid archive with zero entries. A missing source directory throws `.cannotReadSource`.
- `CSVExporterTests`: header strings are exactly the spec §79 column lists joined with commas. Two samplers give 3 lines (header plus 2). A sampler at (3.42, 1.27, -1.87) writes `3.4200,1.2700,-1.8700`. Notes `He said "hi", twice` become `"He said ""hi"", twice"`. Notes with a newline are quoted and the newline is kept. A field starting with `=`, `+`, `-`, or `@` in a TEXT column is prefixed with `'` so spreadsheet apps do not run it as a formula (numeric columns are not affected). nil sampler type, nil intake height, nil notes give empty fields and the column count stays 8. HVAC row for a confirmed automatic return writes `returnAir`, `visionAutomatic`, `true`, and has 10 columns. Empty arrays give the header line only. Output is identical under `Locale(identifier: "de_DE")`.

## Task 7: Annotation editing and forms (spec §21, §25, §94, §134)

**Interfaces:** Consumes Task 1 (uses `InMemoryProjectStore` in tests). Produces the "Presentation" contract.

**Required tests:**

- `LocalizedNumberParserTests`: "1.24", "1,24", " 1.24 m", "1.24m" all parse to 1.24 under en_US and de_DE. "", "abc", "1.2.3" give nil. `formatMeters(1.239)` is "1.24 m" under en_US.
- `SamplerFormValidatorTests`: empty or whitespace-only ID gives `.samplerIDRequired` (blocking). "AE-104" when "ae-104 " already exists gives `.duplicateSamplerID` (not blocking). Intake "abc" gives `.intakeHeightNotANumber` (blocking). Intake "-1" or "12" gives `.intakeHeightOutOfRange` (blocking, allowed range 0...10). Empty intake text gives no issue.
- `AnnotationEditorTests`:
  - `addSampler` then a NEW editor on the same store loads the sampler with an equal transform (spec §118). The store was saved without any explicit save call.
  - Three samplers added in a row are all present with distinct IDs and distinct transforms (spec §119).
  - `addSampler` with blocking form issues throws `PersistenceError.invalidData` and saves nothing.
  - The sampler ID is stored trimmed.
  - `moveSampler` with `.manualEntry` changes the transform and sets provenance `placementMethod` to `.manualEntry`, and leaves `createdAt` unchanged while `updatedAt` changes.
  - `addManualHVAC` sets `detectionMethod: .manual`, `userConfirmed: true`, `detectionScore: nil`, provenance `placementMethod: .lidarRaycast`, `classificationMethod: .userEntered`, `detectionMethod: .manual`, `estimated: false`.
  - `confirmCandidate` sets `detectionMethod: .visionAutomatic`, `userConfirmed: true`, `detectionScore` equal to the score total, width and height from the candidate, `surfaceNormal` from the candidate, provenance `placementMethod: .visionProjection`, `classificationMethod: .userConfirmed`, `detectionMethod: .visionRectangle`, `estimated: true`.
  - `rejectCandidate` appends to `rejectedHVACCandidates` and persists.
  - `addMeasurement` with two identical points throws `invalidData`. With (0,0,0) and (3,4,0) the saved distance is 5.
  - `addPhoto` when the store's `savePhoto` throws (use a failing store double): the call throws, and samplers and HVAC in the store are unchanged (spec §134).
  - `deletePhoto` removes the annotation and calls the store's `deletePhoto`.
  - When `saveAnnotations` throws, `current` is rolled back to the last saved state.
  - Deleting an unknown ID throws `invalidData` and changes nothing.

## Task 8: App shell (spec §9, §10, §11, §48 to §52, §112 to §114, §153)

**Interfaces:** Consumes Task 1 (`ProjectStoring`, `InMemoryProjectStore`, models, `FeatureFlags`). Produces:

```swift
@MainActor @Observable final class AppEnvironment {
    let projectStore: any ProjectStoring
    var featureFlags: FeatureFlags
    let isLiDARSupported: Bool
    init(projectStore: any ProjectStoring, featureFlags: FeatureFlags, isLiDARSupported: Bool)
    static func live() -> AppEnvironment                 // Wave 2: uses InMemoryProjectStore. The controller swaps in ProjectStore after the merge.
    static func forLaunchArguments(_ arguments: [String]) -> AppEnvironment
}
enum AppRoute: Hashable { case project(UUID), room(projectID: UUID, roomID: UUID), review(projectID: UUID, roomID: UUID), hvacCandidates(projectID: UUID, roomID: UUID), export(projectID: UUID), settings }
```

Launch arguments: `-uiTestingInMemoryStore` (fresh in-memory store), `-seedDemoProject` (installs `DemoClassroom` if the environment can reference it, otherwise creates a plain project named "Demo Classroom").

Screens:

- `ProjectsListView`: title "Indoor Air Mapper", heading "Projects", card per project (name, date, "1 room • 2 samplers" with correct plurals), "New Project" button, empty state, settings button, swipe to delete with a confirmation dialog.
- `NewProjectView` (sheet): name (required, Create disabled while empty), building/site, investigator, date, notes. Saves through the store immediately (spec §94).
- `ProjectDetailView`: "Rooms" list per spec §11 with scan status, sampler and HVAC counts, "View Room", "Scan Another Room" (asks for a room name, creates the room, opens it), "Export Project".
- `RoomDetailView`: editable room metadata form (spec §48 to §52, saved on change with a short debounce), and buttons: "Scan Room" (presents `ScanFlowView` full screen. Disabled with the spec §8 message when `isLiDARSupported` is false), "Annotate in AR" (presents `AnnotateView`), "HVAC Candidates", "Review in 3D".
- `SettingsView`: privacy text of spec §153 verbatim, feature flag toggles, "Load Demo Project" button, app version.
- Stubs at their final paths for `ScanFlowView`, `AnnotateView`, `HVACCandidateReviewView`, `RoomReviewView`, `ExportView`, each showing its name and a Close button.

Accessibility identifiers (used by UI tests): `projects.newProjectButton`, `projects.list`, `projects.card.<name>`, `newProject.nameField`, `newProject.createButton`, `project.roomsList`, `project.addRoomButton`, `project.exportButton`, `room.scanButton`, `room.annotateButton`, `room.reviewButton`, `room.unsupportedDeviceMessage`, `settings.loadDemoButton`, `settings.privacyText`.

View logic that can be tested goes in the package under `Presentation/` as plain functions (for example `ProjectCardFormatter.subtitle(roomCount:samplerCount:)` with tests for 0, 1, 2 of each). 

**Verification:** package tests pass, app compile check prints `BUILD SUCCEEDED` with no new warnings.

## Task 9: Export service (spec §72, §77 to §81, §106, §134, §147)

**Interfaces:** Consumes Tasks 1, 2, 3, 6. Produces `ExportService: ProjectExporting`:

```swift
public struct ExportService: ProjectExporting {
    public init(store: any ProjectStoring, outputDirectory: URL, appVersion: String)
}
public enum ExportNaming {
    public static func archiveBaseName(projectName: String) -> String     // "Engineering 214" -> "IndoorAirMapper-Engineering214"
    public static func roomFolderNames(for rooms: [RoomRecord]) -> [UUID: String]   // "Room 214" -> "room-214", duplicates get "-2", "-3"
}
public enum ExportValidator { public static func validate(archiveURL: URL, expectation: ExportExpectation) -> ExportValidationReport }
```

Export layout is spec §78 plus `room-geometry.json`, and `captured-room-data.json` and `training/` when they exist. `annotations.json` in the export is built from dedicated `Export*` structs (stable schema, spec §72), which include for every sampler and HVAC: id, human fields, `position {x,y,z}`, the 16 element `transform`, provenance, and for samplers the derived metrics block with its own provenance `"derived"`. Root keys: `schemaVersion`, `coordinateUnits`, `coordinateSystem`, `roomID`, `roomName`, `samplers`, `hvac`, `photos`, `measurements`, `referencePoints`.

`README.txt` explains every file, contains the spec §147 coordinate statement verbatim, states that airflow content is a qualitative estimate and not a measurement, and lists the provenance vocabulary.

`manifest.json`: schemaVersion, appVersion, exportedAt, project ID and name, per room: folder, file list with byte sizes, `hasUSDZ`, geometry source, sampler count, HVAC count, photo count.

Validation (spec §81) reads the finished ZIP with `ZipArchiveReader`: manifest exists and parses, project.json parses, room count matches, each room's annotations.json parses and sampler and HVAC counts match, CSV row counts match, every photo listed exists, `room.usdz` exists and is non-empty for every room whose `geometrySource` is `.roomPlan`. On failure the archive is deleted and `ExportError.validationFailed(details:)` is thrown. The staging folder is always deleted.

**Required tests:**

- Synthetic project of spec §106 (1 room, 2 samplers, 2 HVAC, saved with `ProjectStore` in a temp directory, geometry source `.fixture`): archive exists, manifest exists and parses, annotations parses, `samplers.csv` has 2 data rows, `hvac.csv` has 2 data rows, report passed.
- Archive name for "Engineering 214" is `IndoorAirMapper-Engineering214.zip`. Project name `Eng/214: "Lab"` gives a name with only letters, digits, and hyphens after the prefix. An empty or all-symbol name gives `IndoorAirMapper-Project`.
- Two rooms both named "Room 214" give folders `room-214` and `room-214-2`.
- A room with `geometrySource: .roomPlan` and no `room.usdz`: throws `.validationFailed` whose details mention `room.usdz`, and no `.zip` file remains in the output directory.
- A room with a USDZ artifact and a captured-room artifact: both are in the archive, byte for byte.
- Photos: two saved photos appear under `photos/` and in `annotations.json`.
- A room with no annotations and no geometry exports successfully with header-only CSVs (Review Focus 4).
- `README.txt` contains "Positions are represented in the ARKit world" and "Units are meters."
- Exported `annotations.json` sampler entry has keys `position`, `transform`, `provenance`, and `transform` has 16 numbers.
- The project directory is byte for byte identical before and after an export (compare a recursive listing with sizes and modification dates), both for a successful and a failed export (spec §134).
- Exporting an unknown project ID throws `ExportError`, not a crash.
- On macOS, `/usr/bin/unzip -t` accepts the archive.
- Demo classroom (installed into a `ProjectStore`) exports and validates.

## Task 10: AR session and RoomPlan scanning (spec §7, §8, §12 to §18, §115, §116, §137)

**Interfaces:** Consumes Tasks 1, 2, 8. Produces (app target):

```swift
@MainActor @Observable final class ARSessionManager {
    let session: ARSession                               // the ONLY ARSession in the app
    private(set) var activeRoomID: UUID?                 // room whose coordinate frame the session currently holds
    private(set) var trackingQuality: TrackingQuality
    private(set) var trackingMessage: String?            // spec §137 text when quality is reduced
    private(set) var meshAnchorCount: Int
    private(set) var worldMappingStatusDescription: String
    static var isLiDARSupported: Bool { get }            // spec §8 check
    func beginRoom(_ roomID: UUID)                       // marks the frame owner before RoomPlan starts
    func runAnnotationConfiguration()                    // world tracking + meshWithClassification + planes, NO reset options
    func pause()
    func endRoom()
    var currentFrame: ARFrame? { get }
    var isPlacementAllowed: Bool { get }                 // false when tracking is notAvailable
}

struct RaycastHit { let transform: SpatialTransform; let position: SIMD3<Float>; let normal: SIMD3<Float>? }
protocol Raycasting { @MainActor func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError> ; @MainActor func raycastFromScreenCenter() -> Result<RaycastHit, PlacementError> }
@MainActor final class RaycastService: Raycasting { init(sessionManager: ARSessionManager) }

enum RoomGeometryConverter { static func convert(_ room: CapturedRoom, capturedAt: Date) -> RoomGeometry }

protocol RoomCapturing: AnyObject { ... }                 // so MockRoomCaptureService can exist (spec §108)
@MainActor final class RoomCaptureService: RoomCapturing  // wraps RoomCaptureView + RoomCaptureSession
final class RoomCaptureCoordinator: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate, NSCoding
struct RoomPlanView: UIViewRepresentable
@MainActor final class HVACDetectionPipeline { func start(projectID: UUID, roomID: UUID); func stop(); private(set) var stableCandidates: [HVACCandidate] }   // stub here, real body in Task 13
```

`AppEnvironment` gains `arSessionManager`, `raycaster: any Raycasting`, `hvacPipeline`.

Flow of `ScanFlowView`: guidance sheet with the spec §14 text verbatim and a Start button, then the RoomPlan capture with "Cancel" and "Finish Room" and the hint "Scan walls, ceiling, doors, windows" (spec §13), then a processing state, then the completion screen with the spec §18 text and "Continue to Annotation".

On finish: `captureSession.stop(pauseARSession: false)`. When RoomPlan delivers the result, off the main actor: encode `CapturedRoom` to `captured-room.json`, encode `CapturedRoomData` to `captured-room-data.json` (failure here is logged and does not fail the scan, spec §16), export `room.usdz` to a temp URL and import it, convert to `RoomGeometry` and save, initialize `doorState` from RoomPlan door categories when all doors agree, set `scanStatus = .complete`, `geometrySource = .roomPlan`, `scanCompletedAt`. Each file is saved as soon as it is ready. A USDZ export failure is reported to the user and the room is still saved with its JSON and geometry (spec §134). Then `runAnnotationConfiguration()`.

Camera permission denied, unsupported device, and RoomPlan errors each show a specific message and a way back. Cancel leaves the room unchanged.

Simulator and "Designed for iPad" on Mac: the code must compile for the simulator SDK. Anything unavailable there is guarded so the app runs and shows the unsupported device message.

**Verification:** app compile check `BUILD SUCCEEDED` for `generic/platform=iOS` AND for `generic/platform=iOS Simulator`. Device behavior is verified later by Eli with the device checklist. State this limit in the task report.

## Task 11: 3D review (spec §53 to §59, §66, §75, §117, D7, D8)

**Interfaces:** Consumes Tasks 1, 3, 5, 7, 8. Replaces the `RoomReviewView` stub. `AppEnvironment` gains `airflowEstimator: any AirflowEstimating`.

- `AnnotationMarkerFactory` (`IndoorAirMapper/Rendering/AnnotationMarkerFactory.swift`, RealityKit): `static func samplerMarker(for: SamplerAnnotation) -> Entity`, `hvacMarker(for: HVACAnnotation) -> Entity`, `measurementMarker(for: MeasurementAnnotation) -> Entity`, `referencePointMarker(for: ReferencePointAnnotation) -> Entity`. Each returned entity is named with the annotation's UUID string, is positioned by the annotation's full transform, and has collision and input target components so it can be tapped. Task 12 reuses this factory in the live AR view.
- `RoomSceneBuilder` (app, RealityKit): builds one entity tree from `RoomGeometry`, `RoomAnnotations`, and an optional `AirflowEstimate`. Category parent entities named `walls`, `doors`, `windows`, `openings`, `floor`, `furniture`, `samplers`, `hvac`, `airflow`, `measurements`, `referencePoints`, so visibility is a single `isEnabled` switch each. Walls are semi-transparent. Sampler marker per spec §24 (label with the sampler ID, small box, stem, point at the exact anchor). HVAC markers are flat rectangles of the recorded size, colored by type, labeled "SUPPLY", "RETURN", "EXHAUST", "HVAC". Airflow arrows and streamlines are thin tubes with arrow heads, in one distinct color, never with numbers.
- `RoomReviewView`: `RealityView` with a virtual camera driven by `OrbitCamera`. One finger drag orbits, pinch zooms, two finger drag pans. Buttons: Reset, Top, Perspective. Segments Room, Samplers, HVAC, Airflow (spec §53). "Show" menu with the seven toggles and defaults of spec §54.
- Tapping a sampler or HVAC marker opens an inspector (spec §55) with values from `DerivedMetrics`, and Edit and Delete. Edit allows all metadata and typed X/Y/Z. Position edits go through `AnnotationEditor.moveSampler`/`moveHVAC` with `.manualEntry`. HVAC edit includes type, width, height, discharge pattern (asked when type is supply, spec §41), and notes.
- Room summary panel: room dimensions and volume from `RoomGeometry.dimensions`, marked "approximate" when `volumeIsApproximate`.
- Airflow: hidden entirely when `featureFlags.qualitativeAirflow` is false. First time it is switched on for a room, show the spec §59 disclaimer verbatim with Continue, then store `disclaimerAcknowledged`. The estimate is computed off the main actor, saved to `airflow.json`, and shown under the heading "Estimated Air Movement". If estimation throws, airflow is hidden and a short note is shown. The rest of the review keeps working (spec §134). Streamlines only when `featureFlags.airflowStreamlines` and `settings.showStreamlines`.
- A room with no geometry shows the annotations alone with a note "No room scan yet".

Package additions allowed in this task (with tests): pure helpers such as `ReviewInspectorFormatter` (formats positions as "X 3.42 m", distances, and "Not available" for nil).

**Verification:** package tests, app compile check for device and simulator destinations. When a simulator is available: launch with `-uiTestingInMemoryStore -seedDemoProject`, open the demo room review, take a screenshot, confirm the room, markers, and airflow toggle render.

## Task 12: AR annotation (spec §19 to §25, §36, §39, §46, §118 to §121, §124, §137, §138)

**Interfaces:** Consumes Tasks 1, 7, 10. Replaces the `AnnotateView` stub.

- `AnnotateView`: full screen `ARView` using `arSessionManager.session` (`automaticallyConfigureSession = false`). Comment explaining the shared session rule (spec §144 example). If `arSessionManager.activeRoomID != roomID`, show: "Live AR annotation is available right after scanning this room. To change annotations later, use Review in 3D." with a Close button.
- Center reticle. Bottom toolbar `[ Sampler ] [ HVAC ] [ Measure ] [ Photo ]` plus a More menu with Reference Point and HVAC Candidates (spec §19).
- Sampler: hint "Aim at the sampler", "Place Sampler" button, raycast from the screen center. On success show the spec §21 form (validated by `SamplerFormValidator`), save through `AnnotationEditor.addSampler` with `.lidarRaycast` and the current tracking quality. On failure show the spec §138 text verbatim. Nothing is stored on failure.
- Placement buttons are disabled while `isPlacementAllowed` is false, and the spec §137 banner is shown whenever tracking quality is reduced.
- HVAC: choose Supply, Return, Exhaust, Unknown HVAC, aim, "Place". Optional "Measure size" step that raycasts two opposite corners to fill width and height. For Supply ask the discharge pattern (spec §41).
- Measure: tap "Set Point A", "Set Point B", shows a line and "Distance: 0.612 m" (3 decimals), Save or Discard (spec §39).
- Photo: captures `currentFrame.capturedImage`, converts to HEIC off the main actor (JPEG fallback if HEIC encoding is unavailable), asks category and optional note, saves through `AnnotationEditor.addPhoto` with the camera transform (spec §46). The pixel buffer is released right after encoding.
- Markers: reuse `AnnotationMarkerFactory` from Task 11 (`IndoorAirMapper/Rendering/AnnotationMarkerFactory.swift`). Do not write a second marker builder. Markers for all saved annotations of the room are shown on entry.
- Selecting a marker (tap) offers Move (aim and place again), Rotate (15 degree yaw steps), Edit, Delete with confirmation (spec §25).
- Every change is saved immediately through `AnnotationEditor` (spec §94).

**Verification:** app compile check for device and simulator destinations. Device behavior is verified later with the device checklist. State this limit in the task report.

## Task 13: Automatic HVAC pipeline (spec §26 to §36, §42 to §45, §122, §139, §150, §165, §166)

**Interfaces:** Consumes Tasks 1, 4, 7, 10.

```swift
protocol HVACDetecting: Sendable { func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) async throws -> [HVACImageCandidate] }
// Differs from spec §42 (which passes ARFrame) on purpose: ARFrame is not Sendable and retaining it starves ARKit of frames. The pixel buffer is the only part the detector needs.
struct RectangleHVACDetector: HVACDetecting      // VNDetectRectanglesRequest, runs off the main actor
struct MockHVACDetector: HVACDetecting           // returns a fixed list, for previews and tests (spec §108)
```

`HVACDetectionPipeline` real body: a timer every `frameIntervalSeconds` reads `session.currentFrame`, skips if a detection is still running (drop frames, never queue them), skips when tracking is not normal, runs the detector, converts Vision corners (origin bottom left) to ARKit normalized image points (origin top left), raycasts the four corners through `Raycasting`, builds an observation with `WorldRectangleEstimator`, computes the grille score from the luminance plane inside the rectangle (downsampled to at most 64 x 64), feeds `HVACCandidateTracker`, and publishes `stableCandidates`. Any thrown error stops the pipeline, logs once, and sets `lastError`. It never affects scanning or manual annotation (spec §135). Disabled entirely when `featureFlags.automaticHVACDetection` is false. Started by `ScanFlowView` and `AnnotateView`, stopped when they close.

`HVACCandidateReviewView`: "HVAC Features", "Possible features detected: N", one row per stable candidate with context text ("Ceiling", "Upper wall", ...), "Approx. 0.61 × 0.61 m", "Candidate confidence: high", Confirm and Reject (spec §34). Medium and high first. Low ones in a collapsed "Less likely" section. Confirm asks the type with Unknown HVAC preselected (spec §35), and the discharge pattern for supplies, then `AnnotationEditor.confirmCandidate`. Reject calls `AnnotationEditor.rejectCandidate` and `tracker.reject`. Empty state is the spec §139 text verbatim with "Add HVAC Feature". "Add Missed HVAC Feature" is always visible (spec §36). Candidates found during a scan are kept in memory by the pipeline per room and are also saved to `hvac-candidates.json` in the room folder so they survive a restart. The file is written with `saveArtifact(_:kind: .hvacCandidates, ...)` and its root is `{ "schemaVersion": 1, "roomID": ..., "candidates": [HVACCandidate] }`.

Training data (spec §44): when `featureFlags.hvacTrainingDataCapture` is on, on confirm or reject the pipeline saves the most recent crop for that candidate and an `HVACTrainingSample` through `saveTrainingSample`. The pipeline keeps at most ONE small crop per tracked candidate in memory (spec §150). When the flag is off no image data is retained at all.

**Verification:** package tests, app compile check for device and simulator destinations. Live detection is verified later with the device checklist. State this limit in the task report.

## Task 14: Export screen (spec §77, §80, §81, §140)

**Interfaces:** Consumes Tasks 8, 9. Replaces the `ExportView` stub. `AppEnvironment` gains `exportService: any ProjectExporting`.

- Shows what will be exported (rooms, samplers, HVAC, photos counts), an "Export Project" button, progress while exporting (export runs off the main actor), then the validation checklist with a check mark per passed check, the archive name and size, and a Share button that opens the native share sheet (`ShareLink` or `UIActivityViewController`) for the ZIP file.
- On `ExportError`: show `errorDescription`, the details list, the sentence "Your project is still saved.", and "Try Export Again" (spec §81, §140).
- Old archives in the export output directory are removed when a new export starts for the same project.

**Verification:** package tests, app compile check. When a simulator is available: export the demo project, confirm the checklist shows, pull the ZIP from the simulator container, and inspect it with `unzip -l`.

## Task 15: Diagnostics, status, UI tests, documentation (spec §91, §97, §107, §136)

- `SystemStatusView` in Settings (spec §136): LiDAR, camera permission, scene reconstruction, storage available (free space, warns under 500 MB), project store writable, Automatic HVAC "Experimental", Airflow "Experimental".
- `DiagnosticsView` (shown in DEBUG builds, or after enabling "Developer diagnostics" in Settings): the fields of spec §91, fed by a `DiagnosticsModel` that services update.
- UI tests (spec §107) using `-uiTestingInMemoryStore`: launch shows Projects. New Project opens the form. Create makes the project appear. Opening it shows the room list. With `-seedDemoProject`: demo project card shows "1 room • 2 samplers", the room opens, Review opens.
- `README.md` with every heading of spec §97.
- `docs/DEVICE-TEST-CHECKLIST.md`: spec §102, §110, §129 to §133, and acceptance tests A to I (§160 to §169) as check boxes, written in plain language, with what to look for and what to send back if something fails.

**Verification:** everything in the Commands table, plus UI tests on an iPad simulator when one is available.
