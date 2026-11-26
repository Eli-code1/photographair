import XCTest
import simd
@testable import IndoorAirMapperCore

final class ScanRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let roomID = UUID()

    private var provenance: AnnotationProvenance {
        AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
    }

    // MARK: - Rescan in place

    func testARoomWithoutAnnotationsMayBeRescannedInPlace() {
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: roomID)))
    }

    func testASamplerBlocksRescanInPlace() throws {
        let sampler = SamplerAnnotation(
            samplerID: "AE-1",
            transform: try SpatialTransform(translation: SIMD3(1, 1, 1)),
            createdAt: now,
            updatedAt: now,
            provenance: provenance
        )
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: roomID, samplers: [sampler])))
    }

    func testAnHVACAnnotationBlocksRescanInPlace() throws {
        let hvac = HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform(translation: SIMD3(1, 2.5, 1)),
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: provenance
        )
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: roomID, hvac: [hvac])))
    }

    func testAMeasurementBlocksRescanInPlace() {
        let measurement = MeasurementAnnotation(
            pointA: CodableVector3(x: 0, y: 0, z: 0),
            pointB: CodableVector3(x: 1, y: 0, z: 0),
            createdAt: now,
            provenance: provenance
        )
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: roomID, measurements: [measurement])))
    }

    func testAReferencePointBlocksRescanInPlace() throws {
        let point = ReferencePointAnnotation(
            label: "Door corner",
            transform: try SpatialTransform(translation: SIMD3(0, 0, 1)),
            createdAt: now,
            provenance: provenance
        )
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: roomID, referencePoints: [point])))
    }

    func testAPhotoBlocksRescanInPlace() {
        let photo = PhotoAnnotation(roomID: roomID, relativePath: "photos/001.heic", category: .roomOverview, capturedAt: now)
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: roomID, photos: [photo])))
    }

    func testRejectedHVACCandidatesAloneDoNotBlockRescanInPlace() {
        // A rejected candidate is only a note to the detector. Nothing the user placed is lost.
        let rejected = RejectedHVACCandidate(
            center: CodableVector3(x: 1, y: 2, z: 3),
            widthMeters: 0.4,
            heightMeters: 0.4,
            rejectedAt: now
        )
        let annotations = RoomAnnotations(roomID: roomID, rejectedHVACCandidates: [rejected])
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: annotations))
    }

    // MARK: - Missing model file

    func testModelFileNoteIsShownOnlyForAScannedRoomWithoutTheFile() {
        XCTAssertTrue(ScanRules.isModelFileMissing(geometrySource: .roomPlan, hasModelFile: false, storeKeepsFiles: true))
        XCTAssertFalse(ScanRules.isModelFileMissing(geometrySource: .roomPlan, hasModelFile: true, storeKeepsFiles: true))
        // Demo rooms never have a model file, and a room that was not scanned has nothing to miss.
        XCTAssertFalse(ScanRules.isModelFileMissing(geometrySource: .fixture, hasModelFile: false, storeKeepsFiles: true))
        XCTAssertFalse(ScanRules.isModelFileMissing(geometrySource: nil, hasModelFile: false, storeKeepsFiles: true))
        // A store without files (tests, previews) cannot say whether the file exists.
        XCTAssertFalse(ScanRules.isModelFileMissing(geometrySource: .roomPlan, hasModelFile: false, storeKeepsFiles: false))
    }

    func testModelFileNoteText() {
        XCTAssertEqual(
            ScanRules.modelFileMissingNote,
            // Audit STORE-2 (rest): the export goes without the model since task 92, so the line no longer says it needs it.
            "Scan the room again as a new room if you need its 3D model file: this room has none, and Export leaves it out until then."
        )
    }

}
