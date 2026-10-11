import XCTest
@testable import IndoorAirMapperCore

/// Task 53, point 1: the world map of a room is part of the export, with its size and status.
final class ExportWorldMapTests: ExportServiceTestCase {
    private func manifestRoom(_ result: ExportResult) throws -> [String: Any] {
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        return try XCTUnwrap(rooms.first)
    }

    func testARoomWithAMapExportsItWithItsSizeAndStatus() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let record = WorldMapRecord(
            roomID: room.id, savedAt: Date(timeIntervalSince1970: 1_790_000_000), mappingStatus: .extending,
            bytes: 5, anchorCount: 12, includesTheMarker: true, secondsToGetTheMap: 0.4
        )
        try await WorldMapFiles.save(mapData: Data([1, 2, 3, 4, 5]), record: record, store: store, projectID: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertEqual(try entry(result, "rooms/room-214/world-map.arworldmap"), Data([1, 2, 3, 4, 5]))
        let exportedRecord = try JSONCoding.decoder().decode(WorldMapRecord.self, from: try entry(result, "rooms/room-214/world-map.json"))
        XCTAssertEqual(exportedRecord, record)
        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["worldMapStatus"] as? String, "extending")
        XCTAssertEqual(manifest["worldMapBytes"] as? Int, 5)
        let files = try XCTUnwrap(manifest["files"] as? [[String: Any]])
        XCTAssertTrue(files.contains { $0["path"] as? String == "world-map.arworldmap" && $0["bytes"] as? Int == 5 })
        XCTAssertTrue(result.report.passed)
    }

    func testARoomWithoutAMapExportsAsBefore() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertTrue(manifest.keys.contains("worldMapStatus"), "written also when null, so a reader sees there is none")
        XCTAssertTrue(manifest["worldMapStatus"] is NSNull)
        XCTAssertTrue(manifest["worldMapBytes"] is NSNull)
        let files = try XCTUnwrap(manifest["files"] as? [[String: Any]])
        XCTAssertFalse(files.contains { ($0["path"] as? String)?.hasPrefix("world-map") == true })
        XCTAssertTrue(result.report.passed)
    }

    func testAMapWithoutItsRecordHasItsSizeAndNoStatus() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        try await store.saveArtifact(Data([7, 7]), kind: .worldMap, projectID: project.id, roomID: room.id)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertTrue(manifest["worldMapStatus"] is NSNull)
        XCTAssertEqual(manifest["worldMapBytes"] as? Int, 2)
    }

    func testTheReadmeNamesTheFiles() {
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("world-map.arworldmap"))
        XCTAssertTrue(readme.contains("world-map.json"))
        for line in readme.split(separator: "\n") {
            XCTAssertLessThanOrEqual(line.count, ExportReadme.lineWidth, String(line))
        }
    }
}
