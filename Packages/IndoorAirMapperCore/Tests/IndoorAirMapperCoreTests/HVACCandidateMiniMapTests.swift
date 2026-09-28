import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// The small map in "Show in Room" (fix round 3): the room from above, turned so the longest
/// wall is horizontal, fitted into the map without clipping.
final class HVACCandidateMiniMapTests: XCTestCase {
    private let degree: Float = .pi / 180
    private let size = CGSize(width: 160, height: 160)
    private let room = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry

    private func assertInside(_ point: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(point.x, -1e-3, file: file, line: line)
        XCTAssertGreaterThanOrEqual(point.y, -1e-3, file: file, line: line)
        XCTAssertLessThanOrEqual(point.x, size.width + 1e-3, file: file, line: line)
        XCTAssertLessThanOrEqual(point.y, size.height + 1e-3, file: file, line: line)
    }

    private func rotated(_ geometry: RoomGeometry, degrees: Float) throws -> RoomGeometry {
        var copy = geometry
        let turn = SpatialTransform.identity.rotatedAboutWorldY(radians: degrees * degree).simdMatrix
        for index in copy.surfaces.indices {
            copy.surfaces[index].transform = try SpatialTransform(validating: turn * copy.surfaces[index].transform.simdMatrix)
        }
        return copy
    }

    func testRoomFitsAndTheLongestWallIsHorizontal() throws {
        let map = try XCTUnwrap(HVACCandidateMiniMap.layout(room: room, markers: [], camera: nil, size: size))
        XCTAssertGreaterThanOrEqual(map.outline.count, 4)
        map.outline.forEach { assertInside($0) }
        let longest = try XCTUnwrap(map.longestWall)
        XCTAssertEqual(longest.0.y, longest.1.y, accuracy: 0.5, "longest wall horizontal")
        // 8 m by 6 m: wider than tall on the map.
        let xs = map.outline.map(\.x), ys = map.outline.map(\.y)
        XCTAssertGreaterThan((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    /// The owner's rooms were turned about 77 degrees: the map turns them back and nothing is clipped.
    func testRotatedRoomFitsWithoutClippingAndIsTurnedBack() throws {
        let turned = try rotated(room, degrees: 77)
        let turn = SpatialTransform.identity.rotatedAboutWorldY(radians: 77 * degree).simdMatrix
        let corner = turn * SIMD4<Float>(3.5, 2.9, 2.5, 1)
        let marker = HVACCandidateMiniMap.Marker(id: UUID(), number: 1, position: SIMD3(corner.x, corner.y, corner.z), isHighlighted: true)
        let camera = HVACCandidateMiniMap.CameraMark(position: .zero, forward: SIMD3(1, 0, 0))
        let map = try XCTUnwrap(HVACCandidateMiniMap.layout(room: turned, markers: [marker], camera: camera, size: size))
        map.outline.forEach { assertInside($0) }
        map.dots.forEach { assertInside($0.point) }
        assertInside(map.camera?.point ?? .zero)
        let longest = try XCTUnwrap(map.longestWall)
        XCTAssertEqual(longest.0.y, longest.1.y, accuracy: 0.5)
        XCTAssertEqual(map.dots.first?.number, 1)
        XCTAssertEqual(map.dots.first?.isHighlighted, true)
    }

    func testDoorsAndWindowsAreMarksOnTheOutline() throws {
        let map = try XCTUnwrap(HVACCandidateMiniMap.layout(room: room, markers: [], camera: nil, size: size))
        XCTAssertEqual(map.doors.count, room.surfaces.filter { $0.kind == .door }.count)
        XCTAssertEqual(map.windows.count, room.surfaces.filter { $0.kind == .window }.count)
        (map.doors + map.windows).flatMap { [$0.0, $0.1] }.forEach { assertInside($0) }
    }

    /// The wedge points where the camera looks, in map coordinates.
    func testCameraDirectionFollowsTheSameTurnAsTheRoom() throws {
        let camera = HVACCandidateMiniMap.CameraMark(position: SIMD3(0, 1.5, 0), forward: SIMD3(1, 0, 0))
        let map = try XCTUnwrap(HVACCandidateMiniMap.layout(room: room, markers: [], camera: camera, size: size))
        let mark = try XCTUnwrap(map.camera)
        // The longest walls of the demo room run along X, so world +X stays along the map's x axis.
        XCTAssertEqual(abs(cos(mark.angleRadians)), 1, accuracy: 0.01)
        XCTAssertEqual(mark.point.x, size.width / 2, accuracy: 1)
    }

    func testNoWallsGivesNoMap() {
        var empty = room
        empty.surfaces = []
        XCTAssertNil(HVACCandidateMiniMap.layout(room: empty, markers: [], camera: nil, size: size))
    }
}
