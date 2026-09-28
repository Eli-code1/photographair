import XCTest
@testable import IndoorAirMapperCore

final class ReviewSceneBoundsTests: XCTestCase {
    func testUsesGeometryBoundsWhenThereIsGeometry() throws {
        let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
        let bounds = try XCTUnwrap(ReviewSceneBounds.bounds(geometry: bundle.geometry, annotations: bundle.annotations))
        XCTAssertEqual(bounds.min.x, -4, accuracy: 0.001)
        XCTAssertEqual(bounds.max.x, 4, accuracy: 0.001)
        XCTAssertEqual(bounds.min.y, 0, accuracy: 0.001)
        XCTAssertEqual(bounds.max.y, 3, accuracy: 0.001)
    }

    func testFallsBackToAnnotationsWhenThereIsNoGeometry() throws {
        let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
        let bounds = try XCTUnwrap(ReviewSceneBounds.bounds(geometry: nil, annotations: bundle.annotations))
        // Samplers at x = 0.5 and -2, vents at x = -2.5, 1.5, 3.99: X spans more than the minimum. In Y the
        // points span 1.118 (AE-104 on the table) to 3.0 (the ceiling vents), less than the minimum of
        // 2 m, so Y is padded to 2 m around its middle.
        XCTAssertEqual(bounds.min.x, -2.5, accuracy: 0.001)
        XCTAssertEqual(bounds.max.x, 3.99, accuracy: 0.001)
        XCTAssertEqual(bounds.max.y, (1.118 + 3) / 2 + ReviewSceneBounds.minimumHalfExtentMeters, accuracy: 0.001)
    }

    func testEmptyGeometryAlsoFallsBackToAnnotations() throws {
        let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
        let empty = RoomGeometry(source: .fixture, capturedAt: Date(timeIntervalSince1970: 0))
        let bounds = try XCTUnwrap(ReviewSceneBounds.bounds(geometry: empty, annotations: bundle.annotations))
        XCTAssertEqual(bounds.max.x, 3.99, accuracy: 0.001)
    }

    func testASingleAnnotationGetsAUsableBox() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [SamplerAnnotation(
            samplerID: "A",
            transform: try SpatialTransform(translation: SIMD3(1, 1, 1)),
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .manualEntry, classificationMethod: .userEntered, detectionMethod: .notApplicable, estimated: false)
        )]
        let bounds = try XCTUnwrap(ReviewSceneBounds.bounds(geometry: nil, annotations: annotations))
        XCTAssertEqual(bounds.max.x - bounds.min.x, 2 * ReviewSceneBounds.minimumHalfExtentMeters, accuracy: 0.001)
        XCTAssertEqual((bounds.max + bounds.min).x / 2, 1, accuracy: 0.001, "Padding keeps the box centered on the annotation.")
    }

    func testNothingToShowGivesNil() {
        XCTAssertNil(ReviewSceneBounds.bounds(geometry: nil, annotations: RoomAnnotations(roomID: UUID())))
    }
}
