import XCTest
@testable import IndoorAirMapperCore

class AnnotationEditorHVACTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private func makeCandidate(center: SIMD3<Float> = SIMD3<Float>(1, 2, 3), normal: SIMD3<Float> = SIMD3<Float>(0, 1, 0)) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center),
            normal: CodableVector3(normal),
            widthMeters: 0.61,
            heightMeters: 0.61,
            observationCount: 6,
            positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.01,
            meanGrilleScore: 0.7,
            firstSeen: 0,
            lastSeen: 3,
            status: .stable
        )
    }

    private func makeScore(total: Int = 82) -> HVACCandidateScore {
        HVACCandidateScore(total: total, level: .high, surfaceContext: .ceiling, components: ["ceiling": 25])
    }

    func testAddManualHVACSetsManualDetectionAndProvenance() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let hvac = try await editor.addManualHVAC(
            type: .supply,
            transform: try Support.transform(x: 1, y: 2, z: 3),
            surfaceNormal: SIMD3<Float>(0, -1, 0),
            widthMeters: 0.61,
            heightMeters: 0.61,
            trackingQuality: .normal,
            now: Support.date
        )

        XCTAssertEqual(hvac.detectionMethod, .manual)
        XCTAssertTrue(hvac.userConfirmed)
        XCTAssertNil(hvac.detectionScore)
        XCTAssertEqual(hvac.provenance.placementMethod, .lidarRaycast)
        XCTAssertEqual(hvac.provenance.classificationMethod, .userEntered)
        XCTAssertEqual(hvac.provenance.detectionMethod, .manual)
        XCTAssertFalse(hvac.provenance.estimated)

        let current = await editor.current
        XCTAssertEqual(current.hvac.count, 1)
    }

    func testConfirmCandidateSetsVisionDetectionScoreAndDimensions() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let candidate = makeCandidate()
        let score = makeScore(total: 82)

        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .supply, now: Support.date)

        XCTAssertEqual(hvac.detectionMethod, .visionAutomatic)
        XCTAssertTrue(hvac.userConfirmed)
        XCTAssertEqual(hvac.detectionScore, 82)
        XCTAssertEqual(hvac.widthMeters, Double(candidate.widthMeters))
        XCTAssertEqual(hvac.heightMeters, Double(candidate.heightMeters))
        XCTAssertEqual(hvac.surfaceNormal, candidate.normal)
        XCTAssertEqual(hvac.provenance.placementMethod, .visionProjection)
        XCTAssertEqual(hvac.provenance.classificationMethod, .userConfirmed)
        XCTAssertEqual(hvac.provenance.detectionMethod, .visionRectangle)
        XCTAssertTrue(hvac.provenance.estimated)
    }

    func testConfirmCandidateWithACeilingCandidateAlignsTheTransformToTheObservedNormal() async throws {
        // The Room geometry convention (spec: a rectangle lies in the local XY plane of its
        // transform, normal = local Z) must hold for a vision-confirmed HVAC feature too, or a
        // renderer drawing width/height from this transform would draw the vent flat and wrong.
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let candidate = makeCandidate(center: SIMD3<Float>(2, 3, -1), normal: SIMD3<Float>(0, -1, 0))

        let hvac = try await editor.confirmCandidate(candidate, score: makeScore(), type: .supply, now: Support.date)

        XCTAssertEqual(hvac.transform.position.x, candidate.center.simd.x, accuracy: 1e-5)
        XCTAssertEqual(hvac.transform.position.y, candidate.center.simd.y, accuracy: 1e-5)
        XCTAssertEqual(hvac.transform.position.z, candidate.center.simd.z, accuracy: 1e-5)
        let localZColumn = hvac.transform.simdMatrix.columns.2
        let localZ = SIMD3<Float>(localZColumn.x, localZColumn.y, localZColumn.z)
        XCTAssertEqual(localZ.x, candidate.normal.simd.x, accuracy: 1e-5)
        XCTAssertEqual(localZ.y, candidate.normal.simd.y, accuracy: 1e-5)
        XCTAssertEqual(localZ.z, candidate.normal.simd.z, accuracy: 1e-5)
    }

    func testConfirmCandidateWithNonFiniteCenterThrowsInvalidDataAndSavesNothing() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let candidate = makeCandidate(center: SIMD3<Float>(.nan, 0, 0))

        do {
            _ = try await editor.confirmCandidate(
                candidate, score: makeScore(), type: .supply,
                referencePhoto: HVACReferencePhoto(data: Data([1]), fileExtension: "jpg"), now: Support.date
            )
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.hvac.isEmpty)
        XCTAssertTrue(stored.photos.isEmpty)
        let nextPath = try await store.savePhoto(Data([2]), fileExtension: "jpg", projectID: projectID, roomID: roomID)
        XCTAssertEqual(nextPath, "photos/001.jpg", "an invalid candidate must not reserve or write a picture")
    }

    func testRejectCandidateAppendsToRejectedHVACCandidatesAndPersists() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let candidate = makeCandidate()

        try await editor.rejectCandidate(candidate, now: Support.date)

        let current = await editor.current
        XCTAssertEqual(current.rejectedHVACCandidates.count, 1)
        let rejected = try XCTUnwrap(current.rejectedHVACCandidates.first)
        XCTAssertEqual(rejected.center, candidate.center)
        XCTAssertEqual(rejected.widthMeters, Double(candidate.widthMeters))
        XCTAssertEqual(rejected.heightMeters, Double(candidate.heightMeters))

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.rejectedHVACCandidates.count, 1)
    }

    func testMoveHVACReplacesPlacementMethodAndTrackingQuality() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let hvac = try await editor.addManualHVAC(type: .returnAir, transform: try Support.transform(x: 1), surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)

        let newTransform = try Support.transform(x: 9, y: 9, z: 9)
        try await editor.moveHVAC(id: hvac.id, to: newTransform, placementMethod: .manualEntry, trackingQuality: .limited, now: Support.date.addingTimeInterval(30))

        let current = await editor.current
        let moved = try XCTUnwrap(current.hvac.first { $0.id == hvac.id })
        XCTAssertEqual(moved.transform, newTransform)
        XCTAssertEqual(moved.provenance.placementMethod, .manualEntry)
        XCTAssertEqual(moved.provenance.trackingQualityAtPlacement, .limited)
    }

    func testDeleteHVACRemovesIt() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let hvac = try await editor.addManualHVAC(type: .exhaust, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)

        try await editor.deleteHVAC(id: hvac.id)

        let current = await editor.current
        XCTAssertTrue(current.hvac.isEmpty)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorHVACTestsOnDisk: AnnotationEditorHVACTests {
    override var usesDiskStore: Bool { true }
}
