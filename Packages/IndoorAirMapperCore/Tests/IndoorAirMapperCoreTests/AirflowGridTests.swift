import XCTest
import simd
@testable import IndoorAirMapperCore

final class AirflowGridTests: XCTestCase {
    func testGeometryWithoutSurfacesGivesNoGrid() {
        let empty = RoomGeometry(source: .fixture, capturedAt: AirflowTestRooms.date)
        XCTAssertNil(AirflowGrid(geometry: empty, resolutionMeters: 0.35))
    }

    func testInvalidResolutionGivesNoGrid() throws {
        let room = try AirflowTestRooms.standardRoom()
        XCTAssertNil(AirflowGrid(geometry: room, resolutionMeters: 0))
        XCTAssertNil(AirflowGrid(geometry: room, resolutionMeters: -1))
        XCTAssertNil(AirflowGrid(geometry: room, resolutionMeters: .nan))
        XCTAssertNil(AirflowGrid(geometry: room, resolutionMeters: .infinity))
    }

    func testResolutionIsClampedToSpecRange() throws {
        let room = try AirflowTestRooms.standardRoom()
        XCTAssertEqual(try XCTUnwrap(AirflowGrid(geometry: room, resolutionMeters: 0.05)).resolutionMeters, 0.25, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(AirflowGrid(geometry: room, resolutionMeters: 3)).resolutionMeters, 0.50, accuracy: 1e-6)
    }

    func testCellCentersFillTheRoomAndAreUsable() throws {
        let grid = try XCTUnwrap(AirflowGrid(geometry: try AirflowTestRooms.standardRoom(), resolutionMeters: 0.5))
        // 8 x 6 x 3 m at 0.5 m gives 16 x 12 x 6 cells.
        XCTAssertEqual(grid.cellCenters.count, 16 * 12 * 6)
        for center in grid.cellCenters {
            XCTAssertTrue(grid.isUsable(center))
            XCTAssertTrue(center.x > -4 && center.x < 4 && center.y > 0 && center.y < 3 && center.z > -3 && center.z < 3)
        }
    }

    func testPointsOutsideTheRoomAreNotUsable() throws {
        let grid = try XCTUnwrap(AirflowGrid(geometry: try AirflowTestRooms.standardRoom(), resolutionMeters: 0.35))
        XCTAssertTrue(grid.isUsable(SIMD3(0, 1.5, 0)))
        XCTAssertFalse(grid.isUsable(SIMD3(4.5, 1.5, 0)))
        XCTAssertFalse(grid.isUsable(SIMD3(0, -0.2, 0)))
        XCTAssertFalse(grid.isUsable(SIMD3(0, 3.2, 0)))
        XCTAssertFalse(grid.isUsable(SIMD3(Float.nan, 1, 0)))
    }

    func testLargeObjectsAreObstaclesAndSmallOnesAreNot() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(2, 1, 0), size: SIMD3(1.0, 2.0, 0.6))
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(-2, 0.4, 0), size: SIMD3(0.5, 0.79, 0.5))
        let room = try AirflowTestRooms.standardRoom(objects: [cabinet, chair])
        let grid = try XCTUnwrap(AirflowGrid(geometry: room, resolutionMeters: 0.25))

        XCTAssertFalse(grid.isUsable(SIMD3(2, 1, 0)))
        XCTAssertTrue(grid.isUsable(SIMD3(-2, 0.4, 0)))
        XCTAssertFalse(grid.cellCenters.contains { abs($0.x - 2) < 0.5 && $0.y < 2 && abs($0.z) < 0.3 })
    }
}
