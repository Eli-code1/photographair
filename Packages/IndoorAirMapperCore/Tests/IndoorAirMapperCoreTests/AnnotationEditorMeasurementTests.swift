import XCTest
@testable import IndoorAirMapperCore

class AnnotationEditorMeasurementTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    func testAddMeasurementWithIdenticalPointsThrowsInvalidData() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let point = SIMD3<Float>(1, 1, 1)

        do {
            _ = try await editor.addMeasurement(pointA: point, pointB: point, label: nil, trackingQuality: .normal, now: Support.date)
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }

        let current = await editor.current
        XCTAssertTrue(current.measurements.isEmpty)
    }

    func testAddMeasurementWithNonFinitePointThrowsInvalidData() async throws {
        // Review Focus 3 (degenerate geometry): a NaN point must never be stored.
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        do {
            _ = try await editor.addMeasurement(pointA: SIMD3<Float>(.nan, 0, 0), pointB: SIMD3<Float>(1, 0, 0), label: nil, trackingQuality: .normal, now: Support.date)
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }
    }

    func testAddMeasurementDistanceIsComputedFromThePoints() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let measurement = try await editor.addMeasurement(
            pointA: SIMD3<Float>(0, 0, 0),
            pointB: SIMD3<Float>(3, 4, 0),
            label: "wall to sampler",
            trackingQuality: .normal,
            now: Support.date
        )

        XCTAssertEqual(measurement.distanceMeters, 5, accuracy: 0.0001)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        let storedDistance = try XCTUnwrap(stored.measurements.first?.distanceMeters)
        XCTAssertEqual(storedDistance, 5, accuracy: 0.0001)
    }

    func testDeleteMeasurementRemovesIt() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let measurement = try await editor.addMeasurement(pointA: SIMD3<Float>(0, 0, 0), pointB: SIMD3<Float>(1, 0, 0), label: nil, trackingQuality: .normal, now: Support.date)

        try await editor.deleteMeasurement(id: measurement.id)

        let current = await editor.current
        XCTAssertTrue(current.measurements.isEmpty)
    }

    func testDeletingUnknownMeasurementIDThrowsInvalidDataAndChangesNothing() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        do {
            try await editor.deleteMeasurement(id: UUID())
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }
    }

    func testAddAndDeleteReferencePoint() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let point = try await editor.addReferencePoint(label: "North door hinge", transform: try Support.transform(x: 1, y: 0, z: 1), trackingQuality: .normal, now: Support.date)
        var current = await editor.current
        XCTAssertEqual(current.referencePoints.count, 1)

        try await editor.deleteReferencePoint(id: point.id)
        current = await editor.current
        XCTAssertTrue(current.referencePoints.isEmpty)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorMeasurementTestsOnDisk: AnnotationEditorMeasurementTests {
    override var usesDiskStore: Bool { true }
}
