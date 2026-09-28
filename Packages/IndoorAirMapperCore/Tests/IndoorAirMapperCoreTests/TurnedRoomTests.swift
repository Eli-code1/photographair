import XCTest
import simd
@testable import IndoorAirMapperCore

/// A room whose walls are not along the world axes, as most scans are: its sizes are taken along
/// its own walls, and the review camera frames the room itself, not the box around it.
final class TurnedRoomTests: XCTestCase {
    private func turnedRoom(width: Float = 5.3, length: Float = 5.5, degrees: Float = 30) throws -> RoomGeometry {
        let turn = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3<Float>(0, 1, 0)))
        let surfaces = try AirflowTestRooms.boxSurfaces(width: width, length: length, height: 2.7).map { surface in
            var turned = surface
            turned.transform = try SpatialTransform(validating: turn * surface.transform.simdMatrix)
            return turned
        }
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: AirflowTestRooms.date)
    }

    // MARK: Width and length

    func testATurnedRoomIsMeasuredAlongItsWalls() throws {
        let dimensions = try XCTUnwrap(try turnedRoom().dimensions)
        XCTAssertEqual(dimensions.widthMeters, 5.3, accuracy: 0.01)
        XCTAssertEqual(dimensions.lengthMeters, 5.5, accuracy: 0.01)
    }

    func testEveryTurnGivesTheSameSizes() throws {
        for degrees: Float in [0, 10, 45, 60, 89, 135] {
            let dimensions = try XCTUnwrap(try turnedRoom(degrees: degrees).dimensions)
            XCTAssertEqual(min(dimensions.widthMeters, dimensions.lengthMeters), 5.3, accuracy: 0.01, "\(degrees) degrees")
            XCTAssertEqual(max(dimensions.widthMeters, dimensions.lengthMeters), 5.5, accuracy: 0.01, "\(degrees) degrees")
        }
    }

    func testARoomAlongTheAxesKeepsWidthAlongXAndLengthAlongZ() throws {
        let dimensions = try XCTUnwrap(try AirflowTestRooms.standardRoom().dimensions)
        XCTAssertEqual(dimensions.widthMeters, 8, accuracy: 1e-4)
        XCTAssertEqual(dimensions.lengthMeters, 6, accuracy: 1e-4)
    }

    // MARK: Framing

    private func extent(of points: [SIMD3<Float>], camera: OrbitCamera, aspect: Float) -> Float {
        points.compactMap { ReviewCameraFraming.project($0, camera: camera, viewportAspect: aspect, verticalFOVRadians: 50 * .pi / 180) }
            .map { max(abs($0.x), abs($0.y)) }
            .max() ?? 0
    }

    func testTheRoomFillsEightyPercentOfTheSmallerSideInPortraitAndLandscape() throws {
        let geometry = try turnedRoom()
        let annotations = RoomAnnotations(roomID: UUID())
        let bounds = try XCTUnwrap(ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations))
        let points = ReviewSceneBounds.framingPoints(geometry: geometry, annotations: annotations)
        XCTAssertFalse(points.isEmpty)
        for aspect: Float in [0.72, 1.43] {
            for top in [false, true] {
                let camera = ReviewCameraFraming.camera(
                    boundsMin: bounds.min, boundsMax: bounds.max, fitting: points,
                    viewportAspect: aspect, verticalFOVRadians: 50 * .pi / 180, topView: top
                )
                XCTAssertEqual(extent(of: points, camera: camera, aspect: aspect), ReviewCameraFraming.fillFraction, accuracy: 0.01, "aspect \(aspect), top \(top)")
            }
        }
        XCTAssertEqual(ReviewCameraFraming.fillFraction, 0.8)
    }
}
