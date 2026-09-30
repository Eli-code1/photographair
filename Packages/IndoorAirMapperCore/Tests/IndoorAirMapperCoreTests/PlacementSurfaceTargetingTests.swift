import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 45, point 1: where a tap lands is chosen, not guessed. The demo classroom: walls at x = +/-4
/// and z = +/-3, 3 m high, the floor at y = 0, a table 1.6 by 0.8 m at the middle with its top at
/// 0.75 m, a storage unit at (-3.5, 0.9, 2.5).
final class PlacementSurfaceTargetingTests: XCTestCase {
    private let room = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry
    private let down = SIMD3<Float>(0, -1, 0)

    private func assertEqual(_ actual: SIMD3<Float>?, _ expected: SIMD3<Float>, accuracy: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return XCTFail("no vector", file: file, line: line) }
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: accuracy, file: file, line: line)
    }

    private func target(from origin: SIMD3<Float>, toward point: SIMD3<Float>, _ surface: PlacementSurface?, plan: Bool = false, wallHeight: Float? = nil, in geometry: RoomGeometry? = nil) -> PlacementTargetResult {
        PlacementTargeting.target(origin: origin, direction: point - origin, surface: surface, geometry: geometry ?? room, isPlanView: plan, wallHeight: wallHeight)
    }

    private func hit(_ result: PlacementTargetResult, file: StaticString = #filePath, line: UInt = #line) throws -> RoomModelHit {
        guard case .hit(let hit) = result else {
            XCTFail("expected a hit, got \(result)", file: file, line: line)
            throw XCTSkip("no hit")
        }
        return hit
    }

    private var eastWall: RoomSurface? { room.surfaces.first { $0.kind == .wall && $0.transform.position.x > 3 } }

    // MARK: The choices

    func testTheChoicesMakeSenseForWhatIsPlaced() {
        XCTAssertEqual(PlacementSurfaceChoice.choices(for: .hvac(.supply)), [.ceiling, .wall, .floor])
        XCTAssertEqual(PlacementSurfaceChoice.choices(for: .moveHVAC), [.ceiling, .wall, .floor])
        // Guidance version 5: an AerosolSense stands on a surface only.
        XCTAssertEqual(PlacementSurfaceChoice.choices(for: .sampler), [.tableOrShelf, .floor])
        XCTAssertEqual(PlacementSurfaceChoice.choices(for: .moveSampler), [.tableOrShelf, .floor])
        XCTAssertEqual(PlacementSurfaceChoice.choices(for: .referencePoint), [], "a reference point lands where the tap hits, as today")
        XCTAssertEqual(PlacementSurface.allCases.map(\.title), ["Ceiling", "Wall", "Floor", "Table or shelf"])
    }

    func testTheChoiceStartsWithTheLikelyOne() {
        XCTAssertEqual(PlacementSurfaceChoice.initial(for: .hvac(.returnAir), viewMode: .top), .ceiling)
        XCTAssertNil(PlacementSurfaceChoice.initial(for: .hvac(.returnAir), viewMode: .threeD), "otherwise what the tap hits, as today")
        XCTAssertNil(PlacementSurfaceChoice.initial(for: .sampler, viewMode: .top))
        XCTAssertNil(PlacementSurfaceChoice.initial(for: .referencePoint, viewMode: .top))
        XCTAssertNil(PlacementSurfaceChoice.initial(for: .moveHVAC, viewMode: .top), "a vent that is moved may be on a wall")
    }

    func testTheSurfaceOfAHitForADragThatStartsWithoutAChoice() {
        XCTAssertEqual(PlacementSurfaceChoice.surface(of: .ceiling), .ceiling)
        XCTAssertEqual(PlacementSurfaceChoice.surface(of: .surface(kind: .wall, id: UUID())), .wall)
        XCTAssertEqual(PlacementSurfaceChoice.surface(of: .surface(kind: .window, id: UUID())), .wall)
        XCTAssertEqual(PlacementSurfaceChoice.surface(of: .surface(kind: .floor, id: UUID())), .floor)
        XCTAssertEqual(PlacementSurfaceChoice.surface(of: .object(category: "table", id: UUID(), face: .top)), .tableOrShelf)
        XCTAssertNil(PlacementSurfaceChoice.surface(of: .object(category: "table", id: UUID(), face: .side)))
    }

    // MARK: Ceiling

    func testCeilingFromAboveLandsOnTheCeilingNotOnTheTable() throws {
        let landed = try hit(target(from: SIMD3(0.2, 12, 0.1), toward: SIMD3(0.2, 0, 0.1), .ceiling, plan: true))
        assertEqual(landed.position, SIMD3(0.2, 3, 0.1))
        assertEqual(landed.normal, down, accuracy: 1e-5)
        XCTAssertEqual(landed.target, .ceiling)
        XCTAssertEqual(landed.distance, 9, accuracy: 1e-3)
    }

    func testCeilingFromBelow() throws {
        let landed = try hit(target(from: SIMD3(1, 1, 1), toward: SIMD3(2, 3, 1), .ceiling))
        assertEqual(landed.position, SIMD3(2, 3, 1))
        XCTAssertEqual(landed.target, .ceiling)
    }

    func testCeilingFromOutsideTheWallsLookingIn() throws {
        // A camera outside the room, above the top of the walls, looking in.
        let landed = try hit(target(from: SIMD3(-9, 6, 0), toward: SIMD3(1, 3, 0.5), .ceiling))
        assertEqual(landed.position, SIMD3(1, 3, 0.5))
    }

    func testCeilingOutsideTheWallsIsRefused() {
        XCTAssertEqual(target(from: SIMD3(6, 12, 0), toward: SIMD3(6, 0, 0), .ceiling, plan: true), .miss(.outsideTheWalls))
    }

    // MARK: Floor and tops

    func testFloorUnderTheTable() throws {
        let landed = try hit(target(from: SIMD3(0.1, 12, 0.1), toward: SIMD3(0.1, 0, 0.1), .floor, plan: true))
        assertEqual(landed.position, SIMD3(0.1, 0, 0.1))
        guard case .surface(.floor, _) = landed.target else { return XCTFail("\(landed.target)") }
        assertEqual(landed.normal, SIMD3(0, 1, 0), accuracy: 1e-5)
    }

    func testTableOrShelfLandsOnTheTopUnderTheTap() throws {
        let table = try hit(target(from: SIMD3(0.3, 12, 0.2), toward: SIMD3(0.3, 0, 0.2), .tableOrShelf, plan: true))
        assertEqual(table.position, SIMD3(0.3, 0.75, 0.2))
        guard case .object("table", _, .top) = table.target else { return XCTFail("\(table.target)") }
        let storage = try hit(target(from: SIMD3(-3.5, 12, 2.5), toward: SIMD3(-3.5, 0, 2.5), .tableOrShelf, plan: true))
        assertEqual(storage.position, SIMD3(-3.5, 1.8, 2.5))
    }

    func testTableOrShelfWithNoTopUnderTheTap() {
        XCTAssertEqual(target(from: SIMD3(2, 12, -2), toward: SIMD3(2, 0, -2), .tableOrShelf, plan: true), .miss(.noTopThere))
    }

    /// A ray from low in the room hits the side of the table first; the top beyond is still found.
    func testTableOrShelfFindsTheTopBehindTheSideTheRayMeetsFirst() throws {
        let landed = try hit(target(from: SIMD3(3, 0.8, 0), toward: SIMD3(0.4, 0.75, 0), .tableOrShelf))
        assertEqual(landed.position, SIMD3(0.4, 0.75, 0), accuracy: 1e-2)
    }

    // MARK: Wall

    func testWallInTopIsTheWallNearestTheTappedPointAtTheStartHeight() throws {
        let landed = try hit(target(from: SIMD3(3.7, 12, 1), toward: SIMD3(3.7, 0, 1), .wall, plan: true))
        // 0.3 m under the ceiling.
        assertEqual(landed.position, SIMD3(4, 2.7, 1))
        assertEqual(landed.normal, SIMD3(-1, 0, 0), accuracy: 1e-4)
        XCTAssertEqual(landed.target, .surface(kind: .wall, id: try XCTUnwrap(eastWall?.id)))
    }

    func testWallInTopKeepsTheHeightTheArrowsGave() throws {
        let landed = try hit(target(from: SIMD3(1, 12, -2.8), toward: SIMD3(1, 0, -2.8), .wall, plan: true, wallHeight: 1.2))
        assertEqual(landed.position, SIMD3(1, 1.2, -3))
        assertEqual(landed.normal, SIMD3(0, 0, 1), accuracy: 1e-4)
    }

    func testWallInTheThreeDViewIsWhereTheRayMeetsIt() throws {
        let landed = try hit(target(from: SIMD3(0, 1.5, 0), toward: SIMD3(4, 2.3, 0.5), .wall))
        assertEqual(landed.position, SIMD3(4, 2.3, 0.5))
        assertEqual(landed.normal, SIMD3(-1, 0, 0), accuracy: 1e-4)
    }

    func testWallSeenFromOutsideFacesIntoTheRoom() throws {
        let landed = try hit(target(from: SIMD3(10, 1.5, 0.5), toward: SIMD3(4, 1.5, 0.5), .wall))
        assertEqual(landed.position, SIMD3(4, 1.5, 0.5))
        assertEqual(landed.normal, SIMD3(-1, 0, 0), accuracy: 1e-4)
    }

    func testWallInTheThreeDViewWhenTheRayGoesToTheFloor() throws {
        // From high above the room, onto the floor near the north wall: the nearest wall is taken.
        let landed = try hit(target(from: SIMD3(0, 9, 0), toward: SIMD3(-1, 0, 2.9), .wall))
        XCTAssertEqual(landed.position.z, 3, accuracy: 1e-3)
        XCTAssertEqual(landed.position.y, 2.7, accuracy: 1e-3)
        assertEqual(landed.normal, SIMD3(0, 0, -1), accuracy: 1e-4)
    }

    func testWallFarOutsideTheWallsIsRefused() {
        XCTAssertEqual(target(from: SIMD3(6, 12, 0), toward: SIMD3(6, 0, 0), .wall, plan: true), .miss(.outsideTheWalls))
    }

    // MARK: No choice

    func testWithoutAChoiceTheTapHitsWhatItHitsAsToday() throws {
        let landed = try hit(target(from: SIMD3(0.2, 12, 0.1), toward: SIMD3(0.2, 0, 0.1), nil, plan: true))
        guard case .object("table", _, .top) = landed.target else { return XCTFail("\(landed.target)") }
        XCTAssertEqual(target(from: SIMD3(0, 12, 0), toward: SIMD3(0, 20, 0), nil), .miss(.nothingHit))
    }

    /// RoomPlan reports one floor rectangle under an L-shaped room, reaching behind its walls.
    func testWithoutAChoiceAFloorBehindTheWallsIsRefused() throws {
        let wide = room
        let big = RoomSurface(kind: .floor, transform: try XCTUnwrap(wide.surfaces.first { $0.kind == .floor }?.transform), dimensions: CodableVector3(x: 14, y: 12, z: 0))
        let geometry = RoomGeometry(source: .fixture, surfaces: wide.surfaces.filter { $0.kind != .floor } + [big], objects: [], capturedAt: wide.capturedAt)
        XCTAssertEqual(target(from: SIMD3(6, 12, 0), toward: SIMD3(6, 0, 0), nil, plan: true, in: geometry), .miss(.outsideTheWalls))
        XCTAssertEqual(target(from: SIMD3(6, 12, 0), toward: SIMD3(6, 0, 0), .floor, plan: true, in: geometry), .miss(.outsideTheWalls))
    }

    // MARK: Texts

    func testTheLinesOfARefusedTapArePlainAndCalm() {
        for miss in [PlacementTargetMiss.nothingHit, .outsideTheWalls, .noTopThere] {
            XCTAssertFalse(miss.message.contains("\u{2014}"))
            XCTAssertFalse(miss.message.contains("!"))
            XCTAssertLessThan(miss.message.count, 80, miss.message)
        }
        XCTAssertEqual(PlacementTargetMiss.nothingHit.message, RoomModelPlacementText.missMessage)
        XCTAssertEqual(AppMessage.reviewOutsideTheWalls.kind, .information)
        XCTAssertEqual(AppMessage.reviewOutsideTheWalls.texts, [PlacementTargetMiss.outsideTheWalls.message, PlacementTargetMiss.noTopThere.message])
    }
}
