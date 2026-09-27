import XCTest
import simd
@testable import IndoorAirMapperCore

/// Annotations placed by tapping the saved room model in the 3D review say so in their provenance,
/// and files written before that placement method existed still decode.
final class RoomModelTapProvenanceTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private func provenanceJSON(placementMethod: String) -> Data {
        Data("""
            {"placementMethod":"\(placementMethod)","classificationMethod":"userEntered","detectionMethod":"manual","estimated":false,"trackingQualityAtPlacement":"notAvailable"}
            """.utf8)
    }

    func testNewPlacementMethodDecodesAndEncodesAsRoomModelTap() throws {
        let decoded = try JSONCoding.decoder().decode(AnnotationProvenance.self, from: provenanceJSON(placementMethod: "roomModelTap"))
        XCTAssertEqual(decoded.placementMethod, .roomModelTap)

        let encoded = try JSONCoding.encoder().encode(decoded)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["placementMethod"] as? String, "roomModelTap")
    }

    func testOldPlacementMethodsStillDecode() throws {
        let expected: [String: PlacementMethod] = ["lidarRaycast": .lidarRaycast, "visionProjection": .visionProjection, "manualEntry": .manualEntry, "fixture": .fixture]
        for (raw, method) in expected {
            let decoded = try JSONCoding.decoder().decode(AnnotationProvenance.self, from: provenanceJSON(placementMethod: raw))
            XCTAssertEqual(decoded.placementMethod, method, raw)
        }
    }

    func testInspectorAndExportReadmeUsePlainWords() {
        XCTAssertEqual(ReviewInspectorFormatter.title(for: .roomModelTap), "Placed on the room model")
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Support.date)
        XCTAssertTrue(readme.contains("roomModelTap"))
        XCTAssertTrue(readme.contains("Placed on the room model"))
    }

    // MARK: Editor

    private func makeEditor() async throws -> (AnnotationEditor, InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        return (editor, store, projectID, roomID)
    }

    func testManualHVACCanRecordTheRoomModelTap() async throws {
        let (editor, store, projectID, roomID) = try await makeEditor()
        _ = try await editor.addManualHVAC(type: .supply, transform: try Support.transform(x: 1, y: 3), surfaceNormal: SIMD3<Float>(0, -1, 0), widthMeters: nil, heightMeters: nil, trackingQuality: .notAvailable, now: Support.date, placementMethod: .roomModelTap)

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac[0]
        XCTAssertEqual(stored.provenance.placementMethod, .roomModelTap)
        XCTAssertEqual(stored.provenance.trackingQualityAtPlacement, .notAvailable)
    }

    func testManualHVACStillDefaultsToLiDARRaycast() async throws {
        let (editor, _, _, _) = try await makeEditor()
        let hvac = try await editor.addManualHVAC(type: .supply, transform: try Support.transform(x: 1), surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(hvac.provenance.placementMethod, .lidarRaycast)
    }

    func testReferencePointCanRecordTheRoomModelTap() async throws {
        let (editor, _, _, _) = try await makeEditor()
        let point = try await editor.addReferencePoint(label: "Door frame", transform: try Support.transform(x: 1), trackingQuality: .notAvailable, now: Support.date, placementMethod: .roomModelTap)
        XCTAssertEqual(point.provenance.placementMethod, .roomModelTap)
        let defaulted = try await editor.addReferencePoint(label: "Corner", transform: try Support.transform(x: 2), trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(defaulted.provenance.placementMethod, .lidarRaycast)
    }

    func testRelocationCanRecordTheRoomModelTap() async throws {
        let (editor, store, projectID, roomID) = try await makeEditor()
        var values = SamplerFormValues()
        values.samplerID = "AE-1"
        let sampler = try await editor.addSampler(values: values, transform: try Support.transform(x: 1), surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        let hvac = try await editor.addManualHVAC(type: .returnAir, transform: try Support.transform(x: 2), surfaceNormal: nil, widthMeters: 0.5, heightMeters: 0.4, trackingQuality: .normal, now: Support.date)

        try await editor.relocateSampler(id: sampler.id, to: try Support.transform(x: 3), surfaceNormal: SIMD3<Float>(0, 1, 0), trackingQuality: .notAvailable, now: Support.date, placementMethod: .roomModelTap)
        try await editor.relocateHVAC(id: hvac.id, to: try Support.transform(x: 4), surfaceNormal: SIMD3<Float>(0, -1, 0), trackingQuality: .notAvailable, now: Support.date, placementMethod: .roomModelTap)

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.samplers[0].provenance.placementMethod, .roomModelTap)
        XCTAssertEqual(stored.samplers[0].provenance.trackingQualityAtPlacement, .notAvailable)
        XCTAssertEqual(stored.hvac[0].provenance.placementMethod, .roomModelTap)
        XCTAssertEqual(stored.hvac[0].widthMeters, 0.5, "A move keeps the size unless asked to clear it")
    }

    // MARK: Height

    func testHeightAboveFloorIsTheSameValueTheSamplerMetricsUse() throws {
        let bundle = DemoClassroom.make(now: Support.date)
        let position = SIMD3<Float>(0.2, 0.75, 0.1)
        let height = try XCTUnwrap(DerivedMetrics.heightAboveFloor(of: position, geometry: bundle.geometry))
        XCTAssertEqual(height, 0.75, accuracy: 1e-5)

        var sampler = try XCTUnwrap(bundle.annotations.samplers.first)
        sampler.transform = try SpatialTransform(translation: position)
        XCTAssertEqual(DerivedMetrics.samplerMetrics(for: sampler, annotations: bundle.annotations, geometry: bundle.geometry).heightAboveFloorMeters, height)
        XCTAssertNil(DerivedMetrics.heightAboveFloor(of: position, geometry: nil))
    }
}
