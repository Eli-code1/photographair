import XCTest
import simd
@testable import IndoorAirMapperCore

/// After "Scan as New Room" the app cannot know where the user stood. From the field: a scan
/// named "Porch (rescan)" holds the walls and the furniture of another room of the project.
/// When the new scan differs clearly from the room it was started from, the app asks.
final class RoomResemblanceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    private func wall(at center: SIMD3<Float>, facingDegrees: Float, width: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: facingDegrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(center, 1)
        return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: 2.6, z: 0))
    }

    private func room(width: Float, length: Float, extraWalls: Int = 0, furniture: [String] = []) throws -> RoomGeometry {
        var surfaces = [
            try wall(at: SIMD3(0, 1.3, -length / 2), facingDegrees: 0, width: width),
            try wall(at: SIMD3(0, 1.3, length / 2), facingDegrees: 180, width: width),
            try wall(at: SIMD3(width / 2, 1.3, 0), facingDegrees: -90, width: length),
            try wall(at: SIMD3(-width / 2, 1.3, 0), facingDegrees: 90, width: length),
        ]
        for index in 0..<extraWalls {
            surfaces.append(try wall(at: SIMD3(Float(index) * 0.3, 1.3, 0), facingDegrees: 0, width: 0.5))
        }
        let floorMatrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floorMatrix), dimensions: CodableVector3(x: width, y: length, z: 0)))
        let objects = try furniture.enumerated().map { index, category in
            RoomObject(category: category, transform: try SpatialTransform(translation: SIMD3(Float(index) * 0.5, 0.4, 0)), dimensions: CodableVector3(x: 0.5, y: 0.8, z: 0.5))
        }
        return RoomGeometry(source: .roomPlan, surfaces: surfaces, objects: objects, capturedAt: now)
    }

    func testTheSameRoomScannedAgainLooksLikeTheSameRoom() throws {
        let first = try room(width: 4, length: 3, furniture: ["table", "chair", "chair", "storage"])
        // A second scan of the same room: a little larger, one wall more, one chair not found.
        let second = try room(width: 4.1, length: 3.1, extraWalls: 1, furniture: ["table", "chair", "storage"])
        XCTAssertEqual(RoomResemblance.differences(between: first, and: second), [])
        XCTAssertFalse(RoomResemblance.looksLikeAnotherRoom(original: first, new: second))
    }

    func testAFloorAreaThatDiffersByMoreThan30PercentLooksLikeAnotherRoom() throws {
        let porch = try room(width: 3, length: 2.5)
        let livingRoom = try room(width: 5, length: 4)
        XCTAssertEqual(RoomResemblance.differences(between: porch, and: livingRoom), [.floorArea])
        XCTAssertTrue(RoomResemblance.looksLikeAnotherRoom(original: porch, new: livingRoom))
        // 25 percent more is within what two scans of one room can differ by.
        XCTAssertFalse(RoomResemblance.looksLikeAnotherRoom(original: try room(width: 4, length: 3), new: try room(width: 5, length: 3)))
        XCTAssertEqual(RoomResemblance.largestFloorAreaDifference, 0.3)
    }

    func testTheSmallerRoomIsComparedWithTheLargerOneEitherWay() throws {
        let small = try room(width: 3, length: 2.5)
        let large = try room(width: 5, length: 4)
        XCTAssertTrue(RoomResemblance.looksLikeAnotherRoom(original: large, new: small))
    }

    func testManyMoreWallsLookLikeAnotherRoom() throws {
        let first = try room(width: 4, length: 3)
        XCTAssertEqual(RoomResemblance.differences(between: first, and: try room(width: 4, length: 3, extraWalls: 3)), [.wallCount])
        XCTAssertEqual(RoomResemblance.differences(between: first, and: try room(width: 4, length: 3, extraWalls: 2)), [])
    }

    func testOtherFurnitureLooksLikeAnotherRoom() throws {
        let porch = try room(width: 4, length: 3, furniture: ["chair", "chair", "table"])
        let kitchen = try room(width: 4, length: 3, furniture: ["refrigerator", "stove", "sink", "storage"])
        XCTAssertEqual(RoomResemblance.differences(between: porch, and: kitchen), [.furniture])
        // Furniture gets moved and is not always found. A room without any says nothing.
        let empty = try room(width: 4, length: 3)
        XCTAssertEqual(RoomResemblance.differences(between: porch, and: empty), [])
        let oneChair = try room(width: 4, length: 3, furniture: ["chair"])
        XCTAssertEqual(RoomResemblance.differences(between: oneChair, and: kitchen), [])
    }

    func testARoomThatWasNeverScannedCannotBeCompared() throws {
        let never = RoomGeometry(source: .roomPlan, capturedAt: now)
        let scanned = try room(width: 4, length: 3)
        XCTAssertFalse(RoomResemblance.looksLikeAnotherRoom(original: never, new: scanned))
        XCTAssertFalse(RoomResemblance.looksLikeAnotherRoom(original: scanned, new: never))
    }

    func testTheTexts() {
        XCTAssertEqual(RoomResemblance.question(originalName: "Porch"), "This scan looks different from Porch. Is it the same room?")
        XCTAssertEqual(RoomResemblance.sameRoomTitle, "Same Room")
        XCTAssertEqual(RoomResemblance.anotherRoomTitle, "Another Room, Give It a Name")
        // The name of the room the scan was started from, not the name with "(rescan)".
        XCTAssertEqual(RoomResemblance.question(originalName: "Porch (rescan)"), "This scan looks different from Porch. Is it the same room?")
    }

    func testANewNameMustSayWhichRoomItIs() {
        let existing = ["Porch", "Porch (rescan)", "Kitchen"]
        XCTAssertEqual(RoomResemblance.usableName("  Living Room ", existingNames: existing, currentName: "Porch (rescan)"), "Living Room")
        XCTAssertNil(RoomResemblance.usableName("   ", existingNames: existing, currentName: "Porch (rescan)"))
        XCTAssertNil(RoomResemblance.usableName("kitchen", existingNames: existing, currentName: "Porch (rescan)"), "the name of another room")
        XCTAssertNil(RoomResemblance.usableName("Porch (rescan)", existingNames: existing, currentName: "Porch (rescan)"), "that is the name it has")
        XCTAssertEqual(
            RoomResemblance.nameNotUsableMessage,
            "Pick a name that no other room in this project has."
        )
    }
}
