import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 53, point 4: positions placed after the app found the room again with the saved map
/// are stored exactly as positions placed after the scan, and their provenance says so.
final class PlacedAfterRelocalizationTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let raycast = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, trackingQualityAtPlacement: .normal)

    private func editor(cameBack: Bool) async throws -> (AnnotationEditor, InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        await editor.setPlacesAfterRelocalization(cameBack)
        return (editor, store, projectID, roomID)
    }

    private func sampler(_ editor: AnnotationEditor, id: String = "AE-1") async throws -> SamplerAnnotation {
        var values = SamplerFormValues()
        values.samplerID = id
        return try await editor.addSampler(values: values, transform: try Support.transform(x: 1), surfaceNormal: SIMD3(0, 1, 0), provenance: raycast, now: Support.date)
    }

    func testAPlacementAfterTheScanSaysNothing() async throws {
        let (editor, _, _, _) = try await editor(cameBack: false)
        let placed = try await sampler(editor)
        XCTAssertNil(placed.provenance.placedAfterRelocalization)
    }

    func testEveryKindOfARPlacementAfterComingBackSaysSo() async throws {
        let (editor, store, projectID, roomID) = try await editor(cameBack: true)
        let placed = try await sampler(editor)
        XCTAssertEqual(placed.provenance.placedAfterRelocalization, true)
        XCTAssertEqual(placed.transform, try Support.transform(x: 1), "stored exactly as after the scan, in the same frame")
        let vent = try await editor.addManualHVAC(type: .supply, transform: try Support.transform(x: 2), surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(vent.provenance.placedAfterRelocalization, true)
        let measurement = try await editor.addMeasurement(pointA: SIMD3(0, 0, 0), pointB: SIMD3(1, 0, 0), label: nil, trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(measurement.provenance.placedAfterRelocalization, true)
        let point = try await editor.addReferencePoint(label: "Door", transform: try Support.transform(x: 3), trackingQuality: .normal, now: Support.date)
        XCTAssertEqual(point.provenance.placedAfterRelocalization, true)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.samplers.first?.provenance.placedAfterRelocalization, true, "and it is saved")
    }

    func testAMoveInARAfterComingBackSaysSoAndATapOnTheRoomModelDoesNot() async throws {
        let (before, store, projectID, roomID) = try await editor(cameBack: false)
        let placed = try await sampler(before)
        let after = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        await after.setPlacesAfterRelocalization(true)
        try await after.relocateSampler(id: placed.id, to: try Support.transform(x: 2), surfaceNormal: nil, trackingQuality: .normal, now: Support.date)
        var current = await after.current
        XCTAssertEqual(current.samplers[0].provenance.placedAfterRelocalization, true)
        try await after.relocateSampler(id: placed.id, to: try Support.transform(x: 3), surfaceNormal: nil, trackingQuality: .notAvailable, now: Support.date, placementMethod: .roomModelTap)
        current = await after.current
        XCTAssertNil(current.samplers[0].provenance.placedAfterRelocalization, "a tap on the room model is no AR placement")
    }

    func testAMoveAfterTheScanTakesTheMarkBack() async throws {
        let (editor, _, _, _) = try await editor(cameBack: true)
        let placed = try await sampler(editor)
        await editor.setPlacesAfterRelocalization(false)
        try await editor.moveSampler(id: placed.id, to: try Support.transform(x: 4), placementMethod: .lidarRaycast, trackingQuality: .normal, now: Support.date)
        let current = await editor.current
        XCTAssertNil(current.samplers[0].provenance.placedAfterRelocalization)
    }

    func testOlderFilesDecodeWithoutTheField() throws {
        let json = #"{"placementMethod":"lidarRaycast","classificationMethod":"userEntered","detectionMethod":"manual","estimated":false,"trackingQualityAtPlacement":"normal"}"#
        let decoded = try JSONCoding.decoder().decode(AnnotationProvenance.self, from: Data(json.utf8))
        XCTAssertNil(decoded.placedAfterRelocalization)
        var marked = decoded
        marked.placedAfterRelocalization = true
        let encoded = String(decoding: try JSONCoding.encoder().encode(marked), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"placedAfterRelocalization\" : true"), encoded)
    }

    func testTheReadmeSaysItInOneLine() {
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        let lines = readme.split(separator: "\n").filter { $0.contains("placedAfterRelocalization") }
        XCTAssertEqual(lines.count, 1)
        XCTAssertLessThanOrEqual(lines.first?.count ?? 0, ExportReadme.lineWidth)
    }
}
