import XCTest
@testable import IndoorAirMapperCore

/// Review round 1: HVAC confidence level, concurrent publish, skipped-room visibility, and an
/// unreadable training folder.
final class ExportReviewFixTests: ExportServiceTestCase {
    private func exportedHVAC(scores: [Double?]) async throws -> [[String: Any]] {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.hvac = try scores.map { score in
            var hvac = try PersistenceFixtures.hvac()
            hvac.id = UUID()
            if let score {
                hvac.detectionMethod = .visionAutomatic
                hvac.detectionScore = score
            }
            return hvac
        }
        try await store.saveAnnotations(annotations, projectID: project.id)
        let result = try await makeService(store).exportProject(id: project.id)
        return try XCTUnwrap(try jsonObject(result, "rooms/room-214/annotations.json")["hvac"] as? [[String: Any]])
    }

    func testDetectionConfidenceIsExportedAsALevelNeverAScore() async throws {
        let hvac = try await exportedHVAC(scores: [80, 50, 10, nil, 70, 69, 45, 44])

        let levels = hvac.map { $0["detectionConfidence"] }
        XCTAssertEqual(levels[0] as? String, "high")
        XCTAssertEqual(levels[1] as? String, "medium")
        XCTAssertEqual(levels[2] as? String, "low")
        XCTAssertTrue(levels[3] is NSNull, "manual HVAC must export an explicit null")
        XCTAssertTrue(hvac[3].keys.contains("detectionConfidence"))
        XCTAssertEqual(levels[4] as? String, "high")
        XCTAssertEqual(levels[5] as? String, "medium")
        XCTAssertEqual(levels[6] as? String, "medium")
        XCTAssertEqual(levels[7] as? String, "low")
        for object in hvac {
            XCTAssertFalse(object.keys.contains("detectionScore"))
        }
    }

    /// The line review of 2026-12-16: a damaged annotations.json with a score past any whole number stopped the export
    /// (the score was turned into a whole number without a bound). A score past the scale reads as its top or bottom.
    func testADamagedScoreStillExportsALevel() async throws {
        let hvac = try await exportedHVAC(scores: [1e300, -1e300, 101])
        XCTAssertEqual(hvac.map { $0["detectionConfidence"] as? String }, ["high", "low", "high"])
    }

    func testManualHVACWithAStrayScoreStillExportsNull() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var hvac = try PersistenceFixtures.hvac()
        hvac.detectionScore = 90
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.hvac = [hvac]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        let exported = try XCTUnwrap((try jsonObject(result, "rooms/room-214/annotations.json")["hvac"] as? [[String: Any]])?.first)
        XCTAssertTrue(exported["detectionConfidence"] is NSNull)
    }

    func testReadmeExplainsDetectionConfidence() async throws {
        let store = makeStore()
        let (project, _) = try await makeProjectAndRoom(store)
        let result = try await makeService(store).exportProject(id: project.id)

        let readme = try text(result, "README.txt")
        XCTAssertTrue(readme.contains("detectionConfidence"))
        XCTAssertTrue(readme.contains("not a probability"))
        XCTAssertTrue(readme.contains("confirmed by a person"))
    }

    func testConcurrentExportsOfTheSameProjectBothSucceed() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let service = makeService(store)

        let results = try await withThrowingTaskGroup(of: ExportResult.self) { group in
            for _ in 0..<2 {
                group.addTask { try await service.exportProject(id: project.id) }
            }
            var collected: [ExportResult] = []
            for try await result in group { collected.append(result) }
            return collected
        }

        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(Set(results.map(\.archiveURL)).count, 2)
        XCTAssertEqual(try zipFilesInOutput(), ["IndoorAirMapper-Engineering214.zip", "IndoorAirMapper-Engineering214.zip"])
        let expectation = ExportExpectation(
            rootFolderName: "IndoorAirMapper-Engineering214",
            rooms: [ExportExpectedRoom(folderName: "room-214", samplerCount: 2, hvacCount: 2, photoPaths: [], requiresUSDZ: false)]
        )
        XCTAssertTrue(ExportValidator.validate(archiveURL: results[0].archiveURL, expectation: expectation).passed)
    }

    func testSkippedRoomsAppearAsAPassingCheckWithDetails() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let lost = try await store.createRoom(projectID: project.id, name: "Lost Room")
        try FileManager.default.removeItem(at: roomFolder(project.id, lost.id))

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        let check = try XCTUnwrap(result.report.checks.first { $0.name == "Rooms skipped" })
        XCTAssertTrue(check.passed)
        XCTAssertTrue(check.detail?.contains(lost.id.uuidString) == true, check.detail ?? "")
    }

    func testNoSkippedRoomsCheckWhenNothingWasSkipped() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertFalse(result.report.checks.contains { $0.name == "Rooms skipped" })
    }

    func testUnlistableTrainingFolderFailsTheRoom() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveTrainingSample(image: Data("x".utf8), fileExtension: "jpg", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)
        let training = roomFolder(project.id, room.id).appendingPathComponent("training")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: training.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: training.path) }

        do {
            _ = try await makeService(store).exportProject(id: project.id)
            XCTFail("expected roomFileUnreadable")
        } catch {
            // Audit STORE-5: the error names the file, not "the room model".
            XCTAssertEqual(error as? ExportError, .roomFileUnreadable(roomName: "Room 214", file: "training/"))
        }
        XCTAssertEqual(try zipFilesInOutput(), [])
    }
}
