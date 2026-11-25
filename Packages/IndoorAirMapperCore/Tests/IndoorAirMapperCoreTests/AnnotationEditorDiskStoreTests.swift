import XCTest
@testable import IndoorAirMapperCore

/// Audit TEST-9: the annotation editor was tested only on the in-memory store, which never encodes. Here the same edits
/// run on the disk store, a second store opened on the same folder reads them back, and a value the disk can't save (a
/// size or a measured value that isn't a number) is refused cleanly on either store, before anything is written.
final class AnnotationEditorDiskStoreTests: ProjectStoreTestCase {
    private let now = AnnotationEditorTestSupport.date

    private func vent(_ editor: AnnotationEditor) async throws -> HVACAnnotation {
        try await editor.addManualHVAC(
            type: .supply, transform: try AnnotationEditorTestSupport.transform(x: 1, y: 2.4), surfaceNormal: SIMD3(0, -1, 0),
            widthMeters: 0.3, heightMeters: 0.3, trackingQuality: .normal, now: now
        )
    }

    func testEveryKindOfAnnotationSurvivesTheDiskAndAReopen() async throws {
        let store = ProjectStore(rootDirectory: root)
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.addSampler(
            values: SamplerFormValues(samplerID: "AE-104", samplerType: "AerosolSense", notes: "By the window"),
            transform: try AnnotationEditorTestSupport.transform(x: 0.5, y: 0.75), surfaceNormal: SIMD3(0, 1, 0),
            provenance: AnnotationEditorTestSupport.manualProvenance, now: now
        )
        var supply = try await vent(editor)
        supply.measuredFlowCFM = 120
        supply.temperatureCelsius = 17.5
        try await editor.updateHVAC(supply, now: now)
        _ = try await editor.addMeasurement(pointA: SIMD3(0, 0, 0), pointB: SIMD3(2, 0, 0), label: "Width", trackingQuality: .normal, now: now)
        _ = try await editor.addReferencePoint(label: "Door corner", transform: try AnnotationEditorTestSupport.transform(x: -1), trackingQuality: .limited, now: now)
        _ = try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "jpg", category: .roomOverview, note: nil, cameraTransform: nil, now: now)
        let saved = await editor.current

        let reopened = try await ProjectStore(rootDirectory: root).loadAnnotations(projectID: projectID, roomID: roomID)

        XCTAssertEqual(reopened, saved)
        XCTAssertEqual(reopened.hvac.first?.measuredFlowCFM, 120)
        XCTAssertEqual(reopened.samplers.first?.samplerID, "AE-104")
        XCTAssertEqual(reopened.measurements.count, 1)
        XCTAssertEqual(reopened.referencePoints.count, 1)
        XCTAssertEqual(reopened.photos.count, 1)
    }

    func testAValueThatIsNotANumberIsRefusedOnEitherStore() async throws {
        let stores: [any ProjectStoring] = [InMemoryProjectStore(), ProjectStore(rootDirectory: root)]
        for store in stores {
            let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: now))
            let room = try await store.createRoom(projectID: project.id, name: "Room 214")
            let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
            let saved = try await vent(editor)

            for change in [
                { (vent: inout HVACAnnotation) in vent.measuredFlowCFM = .infinity },
                { (vent: inout HVACAnnotation) in vent.temperatureCelsius = .nan },
                { (vent: inout HVACAnnotation) in vent.widthMeters = .nan },
            ] {
                var broken = saved
                change(&broken)
                do {
                    try await editor.updateHVAC(broken, now: now)
                    XCTFail("\(store): a value that isn't a number was saved")
                } catch let error as PersistenceError {
                    guard case .invalidData = error else { return XCTFail("\(store): \(error)") }
                }
                let stored = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
                XCTAssertEqual(stored.hvac, [saved], "\(store): nothing was written")
                let current = await editor.current
                XCTAssertEqual(current.hvac, [saved], "\(store): the editor keeps what is saved")
            }
            do {
                _ = try await editor.addManualHVAC(
                    type: .returnAir, transform: try AnnotationEditorTestSupport.transform(x: 2), surfaceNormal: nil,
                    widthMeters: .infinity, heightMeters: 0.2, trackingQuality: .normal, now: now
                )
                XCTFail("\(store): a size that isn't a number was saved")
            } catch is PersistenceError {}
        }
    }
}
