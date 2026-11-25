import XCTest
import simd
@testable import IndoorAirMapperCore

/// Move in live AR places an annotation again by raycast. The new surface replaces the old one,
/// so a stale normal from the first placement is never kept next to the new position.
class AnnotationEditorRelocationTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private func editorWithSampler() async throws -> (AnnotationEditor, SamplerAnnotation, any ProjectStoring, UUID, UUID) {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        var values = SamplerFormValues()
        values.samplerID = "AE-104"
        let sampler = try await editor.addSampler(values: values, transform: try Support.transform(x: 1), surfaceNormal: SIMD3<Float>(0, 1, 0), provenance: Support.manualProvenance, now: Support.date)
        return (editor, sampler, store, projectID, roomID)
    }

    func testRelocateSamplerReplacesTransformNormalAndProvenanceAndSaves() async throws {
        let (editor, sampler, store, projectID, roomID) = try await editorWithSampler()
        let later = Support.date.addingTimeInterval(60)
        let moved = try Support.transform(x: 2, y: 1, z: -1)

        try await editor.relocateSampler(id: sampler.id, to: moved, surfaceNormal: SIMD3<Float>(0, 0, 1), trackingQuality: .limited, now: later)

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).samplers[0]
        XCTAssertEqual(stored.transform, moved)
        XCTAssertEqual(stored.surfaceNormal, CodableVector3(x: 0, y: 0, z: 1))
        XCTAssertEqual(stored.provenance.placementMethod, .lidarRaycast)
        XCTAssertEqual(stored.provenance.trackingQualityAtPlacement, .limited)
        XCTAssertEqual(stored.createdAt, sampler.createdAt)
        XCTAssertEqual(stored.updatedAt, later)
        XCTAssertEqual(stored.samplerID, "AE-104")
    }

    func testRelocateSamplerWithoutAMeasuredNormalClearsTheOldOne() async throws {
        let (editor, sampler, _, _, _) = try await editorWithSampler()
        try await editor.relocateSampler(id: sampler.id, to: try Support.transform(x: 3), surfaceNormal: nil, trackingQuality: .normal, now: Support.date)
        let current = await editor.current
        XCTAssertNil(current.samplers[0].surfaceNormal)
    }

    func testRelocateHVACReplacesTransformNormalAndProvenance() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let hvac = try await editor.addManualHVAC(type: .supply, transform: try Support.transform(x: 1), surfaceNormal: nil, widthMeters: 0.6, heightMeters: 0.6, trackingQuality: .normal, now: Support.date)
        let placement = try XCTUnwrap(ManualHVACPlacement.make(position: SIMD3<Float>(1, 2.7, 1), normal: SIMD3<Float>(0, -1, 0)))

        try await editor.relocateHVAC(id: hvac.id, to: placement.transform, surfaceNormal: placement.surfaceNormal, trackingQuality: .limited, now: Support.date)

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac[0]
        XCTAssertEqual(stored.transform, placement.transform)
        XCTAssertEqual(stored.surfaceNormal, CodableVector3(x: 0, y: -1, z: 0))
        XCTAssertEqual(stored.provenance.placementMethod, .lidarRaycast)
        XCTAssertEqual(stored.provenance.trackingQualityAtPlacement, .limited)
        XCTAssertEqual(stored.widthMeters, 0.6)
    }

    func testRelocateHVACCanClearTheSize() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let hvac = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: 0.6, heightMeters: 0.4, trackingQuality: .normal, now: Support.date)
        try await editor.relocateHVAC(id: hvac.id, to: try Support.transform(x: 1), surfaceNormal: nil, trackingQuality: .normal, clearsSize: true, now: Support.date)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac[0]
        XCTAssertNil(stored.widthMeters)
        XCTAssertNil(stored.heightMeters)
        XCTAssertNil(stored.sizeSource)
    }

    func testRelocatingSomethingThatIsGoneThrowsAndSavesNothing() async throws {
        let (editor, sampler, _, _, _) = try await editorWithSampler()
        do {
            try await editor.relocateSampler(id: UUID(), to: try Support.transform(x: 9), surfaceNormal: nil, trackingQuality: .normal, now: Support.date)
            XCTFail("expected an error")
        } catch {}
        let current = await editor.current
        XCTAssertEqual(current.samplers, [sampler])
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorRelocationTestsOnDisk: AnnotationEditorRelocationTests {
    override var usesDiskStore: Bool { true }
}
