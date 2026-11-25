import XCTest
import RoomPlan
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Audit TEST-4: the path from a real scan to the saved room model had no test (the simulator scans with a stand-in
/// that hands over a finished room model). `captured-room-l-shaped.json` is a made-up L-shaped room in RoomPlan's own
/// file format (six walls, a door that stands open, a window, an opening, a floor, a table and a storage unit), read
/// back here with RoomPlan's decoder and converted as a real scan is.
final class CapturedRoomFixtureTests: XCTestCase {
    private var fixtureURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("captured-room-l-shaped.json")
    }

    private func room(_ data: Data, decoder: JSONDecoder = JSONDecoder()) throws -> CapturedRoom {
        do {
            return try decoder.decode(CapturedRoom.self, from: data)
        } catch {
            XCTFail("RoomPlan could not read the made-up room: \(error)")
            throw error
        }
    }

    func testTheLShapedRoomConvertsToTheRoomModel() throws {
        let room = try room(try Data(contentsOf: fixtureURL))
        let geometry = RoomGeometryConverter.convert(room, capturedAt: Date(timeIntervalSince1970: 1_800_000_000))

        let kinds = Dictionary(grouping: geometry.surfaces, by: \.kind).mapValues(\.count)
        XCTAssertEqual(kinds[.wall], 6)
        XCTAssertEqual(kinds[.door], 1)
        XCTAssertEqual(kinds[.window], 1)
        XCTAssertEqual(kinds[.opening], 1)
        XCTAssertEqual(kinds[.floor], 1)
        XCTAssertEqual(geometry.source, .roomPlan)
        // The names every rule of the package matches as text.
        XCTAssertEqual(Set(geometry.objects.map(\.category)), ["table", "storage"])
        let table = try XCTUnwrap(geometry.objects.first { $0.category == "table" })
        XCTAssertEqual(table.dimensions.y, 0.74, accuracy: 0.001)
        XCTAssertEqual(Set(table.attributes ?? []), ["TableShapeType.rectangular", "TableType.unidentified"])
        // The door keeps its wall and that it stands open.
        let door = try XCTUnwrap(geometry.surfaces.first { $0.kind == .door })
        XCTAssertEqual(door.doorIsOpen, true)
        let firstWall = try XCTUnwrap(room.walls.first)
        XCTAssertEqual(door.parentID, firstWall.identifier)
        // Sizes as RoomPlan gave them: the long wall is 6 m, the notch walls 2 m.
        let lengths = geometry.surfaces.filter { $0.kind == .wall }.map { ($0.dimensions.x * 100).rounded() / 100 }.sorted()
        XCTAssertEqual(lengths, [2, 2, 3, 4, 5, 6])
        XCTAssertEqual(ScanResultSaver.counts(in: geometry).walls, 6)
    }

    /// Audit SCAN-9: a number that isn't finite in RoomPlan's result failed the whole scan at the write of
    /// captured-room.json, before the converter could leave that element out.
    func testARoomWithANumberThatIsNotFiniteIsStillWrittenAndTheElementLeftOut() throws {
        // The storage unit's height becomes "NaN", as a JSON reader with the matching strategy reads it.
        var file = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any])
        var objects = try XCTUnwrap(file["objects"] as? [[String: Any]])
        objects[1]["dimensions"] = [0.6, "NaN", 1.0] as [Any]
        file["objects"] = objects
        let text = try JSONSerialization.data(withJSONObject: file)
        let room = try room(text, decoder: ScanResultSaver.capturedRoomDecoder())

        let data = try ScanResultSaver.capturedRoomData(room)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("NaN"))
        // The file as written reads back with the app's own decoder (review of task 95, Low 7).
        XCTAssertEqual(try self.room(data, decoder: ScanResultSaver.capturedRoomDecoder()).objects.count, 2)
        let geometry = RoomGeometryConverter.convert(room, capturedAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(geometry.objects.map(\.category), ["table"], "the storage unit is left out, the room is kept")
    }
}
