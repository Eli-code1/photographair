import XCTest
@testable import IndoorAirMapperCore

/// Task 81: what a room owns that is worth sending, in the design's order. Task 88: named by name and hash.
final class SyncManifestTests: XCTestCase {
    static let helloSHA256 = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"

    func testTheFilesComeInTheOrderOfTheDesign() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("order"))
        let files = SyncTestFixtures.roomFiles(in: room)
        XCTAssertEqual(files.map(\.relativePath), [
            "annotations.json", "hvac-candidates.json", "room.json",
            "answered-pictures/\(SyncTestFixtures.answerID.uuidString).jpg", "answered-pictures/\(SyncTestFixtures.answerID.uuidString).json",
            "photos/001.heic",
            "dataset-frames/frame-0001.jpg", "dataset-frames/frame-0001.json",
            "world-map.arworldmap", "room.usdz",
        ])
        XCTAssertEqual(files.map(\.kind), [
            .roomFile, .roomFile, .roomFile, .answeredPicture, .answeredPictureSidecar, .photo, .scanPicture, .scanPictureSidecar, .worldMap, .model,
        ])
    }

    /// Task 82: the readings come right after the room's files, as their own kind.
    func testTheCO2ReadingsFollowTheRoomFilesAsKindSensor() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("sensor"))
        try Data(CO2ReadingsFile.csv([CO2ReadingsTests.reading(0)]).utf8).write(to: room.appendingPathComponent(CO2ReadingsFile.fileName))
        let files = SyncTestFixtures.roomFiles(in: room)
        XCTAssertEqual(files.map(\.relativePath).prefix(5), ["annotations.json", "hvac-candidates.json", "room.json", "co2-readings.csv", "answered-pictures/\(SyncTestFixtures.answerID.uuidString).jpg"])
        let readings = try XCTUnwrap(files.first { $0.kind == .sensor })
        XCTAssertEqual(readings.relativePath, CO2ReadingsFile.fileName)
        XCTAssertTrue(readings.labKeyPath.contains("/sensor/"), readings.labKeyPath)
        XCTAssertTrue(readings.labKeyPath.hasSuffix(".csv"), readings.labKeyPath)
        XCTAssertNil(readings.picture)
        XCTAssertNil(SyncFileKind.sensor.pictureKind)
    }

    func testWhatStaysOut() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("out"))
        for name in [ChosenCO2Sensor.fileName, "co2-sessions-unreadable-20261122T183000Z.json", "local-preferences.json", CO2SessionsFile.fileName] {
            try Data("{}".utf8).write(to: room.appendingPathComponent(name))
        }
        let paths = SyncTestFixtures.roomFiles(in: room).map(\.relativePath)
        XCTAssertFalse(paths.contains("dataset-frames/frame-0002.jpg"), "a picture without its sidecar is what a stopped save left")
        XCTAssertFalse(paths.contains(SendRecord.fileName), "the record of what was sent is the iPad's own")
        XCTAssertFalse(paths.contains { $0.contains(".tmp-") }, "a half written file")
        XCTAssertFalse(paths.contains { $0.hasPrefix(".") }, "hidden files")
        XCTAssertTrue(paths.contains(CO2SessionsFile.fileName))
        XCTAssertFalse(paths.contains(ChosenCO2Sensor.fileName))
        XCTAssertFalse(paths.contains { $0.contains("unreadable") || $0 == "local-preferences.json" })
    }

    /// Task 111: the CO2 sensor's spot placed on the Room Scanned screen goes to the lab with its own bytes: nothing in
    /// it stays on the iPad.
    func testTheSpotPlacedAfterTheScanGoesAsItIs() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("spot"))
        let spot = CO2SensorSpotFromTheScan(position: CodableVector3(x: 0.4, y: 0.76, z: 0.1), placedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                            scanCapturedAt: Date(timeIntervalSince1970: 1_800_000_000))
        try spot.save(to: room)
        let bytes = try Data(contentsOf: room.appendingPathComponent(CO2SensorSpotFromTheScan.fileName))
        let file = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == CO2SensorSpotFromTheScan.fileName })
        XCTAssertEqual(file.kind, .roomFile)
        XCTAssertNil(SyncManifest.keysKeptOnTheIPad[CO2SensorSpotFromTheScan.fileName], "nothing to strip")
        XCTAssertEqual(file.bytes, Int64(bytes.count), "sent with its own bytes")
    }

    /// Task 129 (review 1): the measured points of level surfaces go to the lab with the room's files, with their own
    /// bytes. A decision, not a side effect of `RoomArtifact.allCases`.
    func testTheLevelPointsGoWithTheRoomFilesAsTheyAre() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("level-points"))
        let data = LevelPointsFile(savedAt: Date(timeIntervalSince1970: 1_800_000_000), points: [SIMD3(1, 0.75, -2)]).encoded()
        try data.write(to: room.appendingPathComponent(LevelPointsFile.fileName))
        let file = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == "level-points.json" })
        XCTAssertEqual(file.kind, .roomFile)
        XCTAssertNil(SyncManifest.keysKeptOnTheIPad[LevelPointsFile.fileName], "nothing to strip")
        XCTAssertEqual(file.bytes, Int64(data.count), "sent with its own bytes")
    }

    /// Task 88: a name a person can read in the lab's file browser, the original name with 12 of the
    /// hash before the extension, so a second send of the same bytes still lands on the same name.
    func testEveryFileKeepsItsNameWithTwelveOfTheHashUnderTheRoomFolder() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("names"))
        let files = SyncTestFixtures.roomFiles(in: room)
        let folder = "devices/DEVICE-1/projects/\(SyncTestFixtures.projectID.uuidString)/rooms/\(SyncTestFixtures.roomID.uuidString)"
        XCTAssertEqual(SyncManifest.roomFolder(deviceID: "DEVICE-1", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID), folder)
        let picture = try XCTUnwrap(files.first { $0.relativePath == "dataset-frames/frame-0001.jpg" })
        XCTAssertEqual(picture.sha256, Self.helloSHA256)
        XCTAssertEqual(picture.bytes, 5)
        XCTAssertEqual(picture.labKeyPath, folder + "/dataset-frames/frame-0001.2cf24dba5fb0.jpg")
        let roomFile = try XCTUnwrap(files.first { $0.relativePath == "room.json" })
        XCTAssertEqual(roomFile.labKeyPath, folder + "/room/room." + roomFile.sha256.prefix(12) + ".json")
        XCTAssertEqual(try XCTUnwrap(files.first { $0.kind == .worldMap }).labKeyPath.hasPrefix(folder + "/worldmap/world-map."), true)
        XCTAssertEqual(try XCTUnwrap(files.first { $0.kind == .model }).labKeyPath.hasPrefix(folder + "/model/room."), true)
        XCTAssertEqual(try XCTUnwrap(files.first { $0.kind == .model }).labKeyPath.hasSuffix(".usdz"), true)
        XCTAssertEqual(try XCTUnwrap(files.first { $0.kind == .photo }).labKeyPath.hasPrefix(folder + "/photos/001."), true)
        XCTAssertEqual(Set(files.map(\.labKeyPath)).count, files.count, "no two files share a name")
    }

    func testTheLabNameIsTheStemTwelveOfTheHashAndTheExtension() {
        let hash = "22b98a45e061" + String(repeating: "0", count: 52)
        XCTAssertEqual(SyncManifest.labFileName(for: "room-geometry.json", sha256: hash), "room-geometry.22b98a45e061.json")
        XCTAssertEqual(SyncManifest.labFileName(for: "frame-0012.JPG", sha256: "3f9a01c2b7de" + hash), "frame-0012.3f9a01c2b7de.jpg")
        XCTAssertEqual(SyncManifest.labFileName(for: "notes", sha256: hash), "notes.22b98a45e061", "no extension, none added")
        XCTAssertEqual(SyncManifest.labFileName(for: "scan.part.bin", sha256: hash), "scan.part.22b98a45e061.bin", "only the last dot starts the extension")
        XCTAssertEqual(SyncManifest.labFileName(for: ".json", sha256: hash), "22b98a45e061.json", "a name that is only an extension keeps the hash")
    }

    func testASidecarIsNamedAfterItsPicture() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("sidecar"))
        let files = SyncTestFixtures.roomFiles(in: room)
        let sidecar = try XCTUnwrap(files.first { $0.kind == .scanPictureSidecar })
        XCTAssertTrue(sidecar.labKeyPath.hasSuffix("/dataset-frames/frame-0001.2cf24dba5fb0.json"), "the sidecar lands next to its picture under the picture's name")
        XCTAssertNotEqual(sidecar.sha256, Self.helloSHA256, "its own hash is still its own")
        XCTAssertNil(sidecar.picture, "no Pictures row for a sidecar")
    }

    func testLegacyScanSidecarStagesWithoutItsDeviceUptime() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("old-sidecar"))
        let source = room.appendingPathComponent("dataset-frames/frame-0001.json")
        var old = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
        old["schemaVersion"] = 1
        old["secondsSinceScanStart"] = nil
        old["frameTimestamp"] = 1234.5
        let legacy = try JSONSerialization.data(withJSONObject: old)
        try legacy.write(to: source)
        let original = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.kind == .scanPicture })
        try PictureReview.recordAsTapped([original.sha256: .send], directory: room)
        let checked = SyncPeopleFilter.apply(SyncTestFixtures.roomFiles(in: room), directory: room)
        let sidecar = try XCTUnwrap(checked.manifest.first { $0.kind == .scanPictureSidecar })
        let staged = room.appendingPathComponent(".staged-sidecar")
        try sidecar.stageUpload(at: staged)
        let data = try Data(contentsOf: staged)
        let decoded = try JSONCoding.decoder().decode(DatasetFrameSidecar.self, from: data)
        XCTAssertEqual(decoded.schemaVersion, 2)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("frameTimestamp"))
        XCTAssertEqual(decoded.savedAt, SyncTestFixtures.laterDay)
        XCTAssertEqual(try SyncManifest.sha256(ofFileAt: staged), sidecar.sha256)
        XCTAssertEqual(try Data(contentsOf: source), legacy)
    }

    /// Review 2 of task 101 (should fix 1): an answered vent picture's sidecar holds the candidate's feature print in its
    /// facts. It goes without it, under the same name as before (its picture's name and hash), so nothing is sent again.
    func testAnAnsweredPictureSidecarGoesWithoutItsFeaturePrintUnderTheSameName() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("answered-print"))
        let before = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.kind == .answeredPictureSidecar })
        XCTAssertEqual(before.sha256, try SyncManifest.sha256(ofFileAt: before.localURL), "a sidecar without a print goes as it is")

        var entry = SyncTestFixtures.answeredSidecar()
        entry.facts.featurePrint = HVACFeaturePrint(revision: 1, values: [0.25, 0.5])
        entry.facts.widthMeters = 0.6
        let source = before.localURL
        let withPrint = try JSONCoding.encoder().encode(entry)
        try withPrint.write(to: source)
        XCTAssertTrue(String(decoding: withPrint, as: UTF8.self).contains("featurePrint"))

        let picture = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.kind == .answeredPicture })
        try PictureReview.recordAsTapped([picture.sha256: .send], directory: room)
        let checked = SyncPeopleFilter.apply(SyncTestFixtures.roomFiles(in: room), directory: room)
        let sidecar = try XCTUnwrap(checked.manifest.first { $0.kind == .answeredPictureSidecar })
        XCTAssertEqual(sidecar.labKeyPath, before.labKeyPath, "named by its picture's hash, so the lab name stays")
        let staged = room.appendingPathComponent(".staged-answered")
        try sidecar.stageUpload(at: staged)
        let sent = String(decoding: try Data(contentsOf: staged), as: UTF8.self)
        XCTAssertFalse(sent.contains("featurePrint"), sent)
        XCTAssertTrue(sent.contains("surfaceContext") && sent.contains("widthMeters"), "the rest of the facts go")
        XCTAssertEqual(try SyncManifest.sha256(ofFileAt: staged), sidecar.sha256)
        XCTAssertEqual(try Data(contentsOf: source), withPrint, "the iPad's own file keeps it")
    }

    func testFileReplacedAfterPlanningCannotBeStagedUnderItsOldHash() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("changed-file"))
        let planned = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.kind == .photo })
        let staged = room.appendingPathComponent(".staged-photo")
        try Data("the photo changed".utf8).write(to: planned.localURL, options: .atomic)
        XCTAssertThrowsError(try planned.stageUpload(at: staged)) { error in
            XCTAssertEqual(error as? SyncUploadDeferred, .sourceChanged)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func testAPictureCarriesTheFactsOfItsSidecar() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("facts"))
        let files = SyncTestFixtures.roomFiles(in: room)
        let scan = try XCTUnwrap(files.first { $0.kind == .scanPicture }?.picture)
        XCTAssertEqual(scan.pose?.count, 16)
        XCTAssertEqual(scan.pose?[12], 1)
        XCTAssertEqual(scan.pose?[14], 3)
        XCTAssertEqual(scan.takenAt, SyncTestFixtures.laterDay)
        XCTAssertNil(scan.answer)
        let answered = try XCTUnwrap(files.first { $0.kind == .answeredPicture }?.picture)
        XCTAssertEqual(answered.answer, "confirmed supply")
        XCTAssertEqual(answered.takenAt, SyncTestFixtures.laterDay)
        XCTAssertNil(answered.pose)
        let photo = try XCTUnwrap(files.first { $0.kind == .photo }?.picture)
        XCTAssertEqual(photo.takenAt, SyncTestFixtures.laterDay, "from annotations.json")
        XCTAssertEqual(photo.pose?[12], 7)
        XCTAssertNil(files.first { $0.kind == .roomFile }?.picture)
    }

    func testAnEmptyRoomFolderGivesNothingAndAMissingOneToo() throws {
        let empty = try SyncTestFixtures.temporaryDirectory("empty")
        XCTAssertEqual(SyncTestFixtures.roomFiles(in: empty), [])
        XCTAssertEqual(SyncTestFixtures.roomFiles(in: empty.appendingPathComponent("missing")), [])
    }

    func testTheProjectFileGoesUnderTheProjectFolder() throws {
        let project = try SyncTestFixtures.temporaryDirectory("project")
        try JSONCoding.encoder().encode(SyncTestFixtures.project()).write(to: project.appendingPathComponent("project.json"))
        try Data("{}".utf8).write(to: project.appendingPathComponent(SendRecord.fileName))
        let files = SyncManifest.files(forProjectDirectory: project, deviceID: "DEVICE-1", projectID: SyncTestFixtures.projectID)
        XCTAssertEqual(files.map(\.relativePath), ["project.json"])
        XCTAssertEqual(files.first?.kind, .projectFile)
        XCTAssertEqual(files.first?.labKeyPath, "devices/DEVICE-1/projects/\(SyncTestFixtures.projectID.uuidString)/project/project.\(files.first?.sha256.prefix(12) ?? "").json")
    }

    func testTheHashIsSHA256OfTheBytes() throws {
        let folder = try SyncTestFixtures.temporaryDirectory("hash")
        let file = folder.appendingPathComponent("a.bin")
        try Data("hello".utf8).write(to: file)
        XCTAssertEqual(try SyncManifest.sha256(ofFileAt: file), Self.helloSHA256)
        let big = folder.appendingPathComponent("big.bin")
        try Data(repeating: 7, count: 3_000_000).write(to: big)
        XCTAssertEqual(try SyncManifest.sha256(ofFileAt: big).count, 64)
    }
}
