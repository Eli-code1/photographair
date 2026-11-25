import XCTest
@testable import IndoorAirMapperCore

final class ExportServiceTests: ExportServiceTestCase {
    func testSyntheticProjectExportsAndValidates() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(FileManager.default.fileExists(atPath: result.archiveURL.path))
        XCTAssertEqual(result.archiveFileName, "IndoorAirMapper-Engineering214.zip")
        XCTAssertEqual(result.archiveURL.lastPathComponent, result.archiveFileName)
        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertEqual(result.roomCount, 1)
        XCTAssertEqual(result.samplerCount, 2)
        XCTAssertEqual(result.hvacCount, 2)

        let manifest = try jsonObject(result, "manifest.json")
        XCTAssertEqual(manifest["schemaVersion"] as? Int, 1)
        let annotations = try jsonObject(result, "rooms/room-214/annotations.json")
        XCTAssertEqual((annotations["samplers"] as? [Any])?.count, 2)
        XCTAssertEqual((annotations["hvac"] as? [Any])?.count, 2)
        XCTAssertEqual(csvRecords(try text(result, "rooms/room-214/samplers.csv")).count - 1, 2)
        XCTAssertEqual(csvRecords(try text(result, "rooms/room-214/hvac.csv")).count - 1, 2)
        XCTAssertNoThrow(try entry(result, "rooms/room-214/room-geometry.json"))
    }

    func testCSVUsesRoomFolderNameAndHVACUUID() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)

        let hvac = csvRecords(try text(result, "rooms/room-214/hvac.csv"))
        let saved = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(hvac[0].joined(separator: ","), CSVExporter.hvacHeader)
        XCTAssertEqual(hvac[1][0], "room-214")
        XCTAssertEqual(hvac[1][1], saved.hvac[0].id.uuidString)
        let samplers = csvRecords(try text(result, "rooms/room-214/samplers.csv"))
        XCTAssertEqual(samplers[1][0], "room-214")
        XCTAssertEqual(samplers[1][1], "TEST-001")

        let roomJSON = try jsonObject(result, "rooms/room-214/room.json")
        XCTAssertEqual(roomJSON["id"] as? String, room.id.uuidString)
    }

    func testManifestDescribesEveryRoom() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try jsonObject(result, "manifest.json")
        XCTAssertEqual(manifest["appVersion"] as? String, "1.0-test")
        XCTAssertNotNil(manifest["exportedAt"] as? String)
        XCTAssertEqual(manifest["projectID"] as? String, project.id.uuidString)
        XCTAssertEqual(manifest["projectName"] as? String, "Engineering 214")
        XCTAssertEqual(manifest["coordinateUnits"] as? String, "meters")
        XCTAssertEqual((manifest["skippedRooms"] as? [Any])?.count, 0)
        let rooms = try XCTUnwrap(manifest["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.count, 1)
        let entry = rooms[0]
        XCTAssertEqual(entry["roomID"] as? String, room.id.uuidString)
        XCTAssertEqual(entry["folder"] as? String, "rooms/room-214")
        XCTAssertEqual(entry["hasUSDZ"] as? Bool, false)
        XCTAssertEqual(entry["geometrySource"] as? String, "fixture")
        XCTAssertEqual(entry["samplerCount"] as? Int, 2)
        XCTAssertEqual(entry["hvacCount"] as? Int, 2)
        XCTAssertEqual(entry["photoCount"] as? Int, 0)

        let files = try XCTUnwrap(entry["files"] as? [[String: Any]])
        let sizes = Dictionary(uniqueKeysWithValues: files.compactMap { file -> (String, Int)? in
            guard let path = file["path"] as? String, let bytes = file["bytes"] as? Int else { return nil }
            return (path, bytes)
        })
        XCTAssertEqual(Set(sizes.keys), ["room.json", "annotations.json", "samplers.csv", "hvac.csv", "airflow.json", "room-geometry.json", "opening-states.csv", "opening-states.json", "co2-readings.csv", "co2-sessions.json", "vent-moves.json"])
        XCTAssertEqual(sizes["annotations.json"], try self.entry(result, "rooms/room-214/annotations.json").count)
    }

    /// Audit STORE-2: a scan whose room model couldn't be made is kept on purpose, and it blocked every Export
    /// Project for good (no screen deletes a room). It is exported without its model, as EXPORT-FORMAT.md says.
    func testRoomPlanRoomWithoutUSDZIsExportedWithoutItsModel() async throws {
        let store = makeStore()
        var (project, room) = try await makeProjectAndRoom(store)
        room.geometrySource = .roomPlan
        try await store.saveRoom(room)
        project = try await store.loadProject(id: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertThrowsError(try entry(result, "rooms/room-214/room.usdz"))
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.first?["hasUSDZ"] as? Bool, false)
        XCTAssertEqual(rooms.first?["geometrySource"] as? String, "roomPlan")
    }

    /// Review of task 92, L5: an empty model file still blocked every export.
    func testAnEmptyModelFileIsLeftOutLikeAMissingOne() async throws {
        let store = makeStore()
        var (project, room) = try await makeProjectAndRoom(store)
        room.geometrySource = .roomPlan
        try await store.saveRoom(room)
        try await store.saveArtifact(Data(), kind: .usdz, projectID: project.id, roomID: room.id)
        project = try await store.loadProject(id: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.first?["hasUSDZ"] as? Bool, false)
    }

    /// Review of task 92, L4: the export's README says why room.usdz can be missing.
    func testTheReadmeSaysAModelThatCouldNotBeMadeIsMissingToo() {
        let words = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0)).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        XCTAssertTrue(words.contains("or whose model could not be made"), "the README names both reasons")
    }

    func testUSDZAndCapturedRoomFilesAreCopiedByteForByte() async throws {
        let store = makeStore()
        var (project, room) = try await makeProjectAndRoom(store)
        room.geometrySource = .roomPlan
        try await store.saveRoom(room)
        let usdz = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let captured = Data("{\"walls\":[1,2,3]}".utf8)
        let capturedData = Data("{\"raw\":true}".utf8)
        try await store.saveArtifact(usdz, kind: .usdz, projectID: project.id, roomID: room.id)
        try await store.saveArtifact(captured, kind: .capturedRoom, projectID: project.id, roomID: room.id)
        try await store.saveArtifact(capturedData, kind: .capturedRoomData, projectID: project.id, roomID: room.id)
        project = try await store.loadProject(id: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertEqual(try entry(result, "rooms/room-214/room.usdz"), usdz)
        XCTAssertEqual(try entry(result, "rooms/room-214/captured-room.json"), captured)
        XCTAssertEqual(try entry(result, "rooms/room-214/captured-room-data.json"), capturedData)
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.first?["hasUSDZ"] as? Bool, true)
        XCTAssertEqual(rooms.first?["geometrySource"] as? String, "roomPlan")
    }

    func testPhotosAppearInArchiveAndAnnotations() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let first = Data("photo one".utf8)
        let second = Data("photo two".utf8)
        let firstPath = try await store.savePhoto(first, fileExtension: "heic", projectID: project.id, roomID: room.id)
        let secondPath = try await store.savePhoto(second, fileExtension: "jpg", projectID: project.id, roomID: room.id)
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.photos = [
            PhotoAnnotation(roomID: room.id, relativePath: firstPath, category: .roomOverview, note: "North wall", capturedAt: PersistenceFixtures.start),
            PhotoAnnotation(roomID: room.id, relativePath: secondPath, category: .hvac, capturedAt: PersistenceFixtures.start, cameraTransform: .identity)
        ]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertEqual(firstPath, "photos/001.heic")
        XCTAssertEqual(try entry(result, "rooms/room-214/photos/001.heic"), first)
        XCTAssertEqual(try entry(result, "rooms/room-214/photos/002.jpg"), second)
        let exported = try XCTUnwrap(try jsonObject(result, "rooms/room-214/annotations.json")["photos"] as? [[String: Any]])
        XCTAssertEqual(exported.compactMap { $0["path"] as? String }, ["photos/001.heic", "photos/002.jpg"])
        XCTAssertEqual((exported[1]["cameraTransform"] as? [Any])?.count, 16)
    }

    func testPhotoListedButMissingOnDiskFailsNamingThePhoto() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.photos = [PhotoAnnotation(roomID: room.id, relativePath: "photos/007.heic", category: .other, capturedAt: PersistenceFixtures.start)]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let details = await expectValidationFailure(makeService(store), projectID: project.id)

        XCTAssertTrue(details.contains { $0.contains("photos/007.heic") }, "\(details)")
        XCTAssertEqual(try zipFilesInOutput(), [])
    }

    func testPhotoPathOutsidePhotosFolderIsNeverCopied() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.photos = [PhotoAnnotation(roomID: room.id, relativePath: "room.json", category: .other, capturedAt: PersistenceFixtures.start)]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let details = await expectValidationFailure(makeService(store), projectID: project.id)

        XCTAssertTrue(details.contains { $0.contains("room.json") }, "\(details)")
    }

    func testEmptyRoomExportsWithHeaderOnlyCSVs() async throws {
        let store = makeStore()
        let (project, _) = try await makeProjectAndRoom(store)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertEqual(try text(result, "rooms/room-214/samplers.csv"), CSVExporter.samplerHeader + "\r\n")
        XCTAssertEqual(try text(result, "rooms/room-214/hvac.csv"), CSVExporter.hvacHeader + "\r\n")
        XCTAssertEqual(result.samplerCount, 0)
        XCTAssertThrowsError(try entry(result, "rooms/room-214/room-geometry.json"))

        let airflow = try jsonObject(result, "rooms/room-214/airflow.json")
        XCTAssertTrue(airflow.keys.contains("estimate"))
        XCTAssertTrue(airflow["estimate"] is NSNull)
        XCTAssertNotNil(airflow["settings"] as? [String: Any])
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        XCTAssertTrue(rooms[0]["geometrySource"] is NSNull)
    }

    func testProjectWithNoRoomsExports() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "Empty", date: PersistenceFixtures.start))

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertEqual(result.roomCount, 0)
    }

    func testReadmeDocumentsCoordinatesUnitsProvenanceAndAirflow() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)

        let readme = try text(result, "README.txt")
        XCTAssertTrue(readme.contains("Positions are represented in the ARKit world"))
        XCTAssertTrue(readme.contains("Units are meters."))
        XCTAssertTrue(readme.contains("qualitative"))
        XCTAssertTrue(readme.contains("not a measurement"))
        for term in ["lidarRaycast", "visionProjection", "manualEntry", "fixture", "userConfirmed", "userEntered", "derived", "qualitativePotentialField"] {
            XCTAssertTrue(readme.contains(term), "README lacks \(term)")
        }
        for file in ["manifest.json", "project.json", "room.json", "annotations.json", "samplers.csv", "hvac.csv", "airflow.json", "room.usdz", "room-geometry.json", "captured-room.json", "photos/"] {
            XCTAssertTrue(readme.contains(file), "README lacks \(file)")
        }
        // The README breaks its lines, so the sentences are compared without the line breaks.
        let flowed = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flowed.contains("height_above_floor_m is the height of the sampler's marked position above the floor"))
        XCTAssertTrue(flowed.contains("derived from the room model"))
        XCTAssertTrue(flowed.contains("not typed in and not measured on the device"))
        XCTAssertTrue(flowed.contains("derivedMetrics.heightAboveFloorMeters"))
        XCTAssertFalse(readme.localizedCaseInsensitiveContains("intake"))
        XCTAssertFalse(readme.localizedCaseInsensitiveContains("cartridge"))
        XCTAssertFalse(readme.contains("\u{2014}"))
    }

    func testExportedSamplerHasPositionTransformProvenanceAndDerivedMetrics() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)

        let annotations = try jsonObject(result, "rooms/room-214/annotations.json")
        XCTAssertEqual(annotations["schemaVersion"] as? Int, 1)
        XCTAssertEqual(annotations["coordinateUnits"] as? String, "meters")
        XCTAssertNotNil(annotations["coordinateSystem"] as? String)
        XCTAssertEqual(annotations["roomName"] as? String, "Room 214")
        for key in ["roomID", "measurements", "referencePoints"] { XCTAssertNotNil(annotations[key], key) }

        let sampler = try XCTUnwrap((annotations["samplers"] as? [[String: Any]])?.first)
        XCTAssertEqual(sampler["samplerID"] as? String, "TEST-001")
        let position = try XCTUnwrap(sampler["position"] as? [String: Double])
        XCTAssertEqual(position["x"] ?? .nan, 0.5, accuracy: 1e-6)
        XCTAssertEqual(position["y"] ?? .nan, 1.2, accuracy: 1e-6)
        let transform = try XCTUnwrap(sampler["transform"] as? [Any])
        XCTAssertEqual(transform.count, 16)
        XCTAssertTrue(transform.allSatisfy { $0 is NSNumber })
        let provenance = try XCTUnwrap(sampler["provenance"] as? [String: Any])
        XCTAssertEqual(provenance["placementMethod"] as? String, "lidarRaycast")
        XCTAssertEqual(provenance["estimated"] as? Bool, false)
        let metrics = try XCTUnwrap(sampler["derivedMetrics"] as? [String: Any])
        XCTAssertEqual(metrics["provenance"] as? String, "derived")
        XCTAssertTrue(metrics.keys.contains("nearestWallMeters"))
        XCTAssertTrue(metrics["nearestDoorMeters"] is NSNull, "fixture geometry has no door, so the distance is null, never zero")
        XCTAssertNotNil(metrics["nearestVentMeters"] as? Double)

        // The height above the floor has one place, among the derived values. The stored
        // sampler of this test has a typed intake height and a cartridge ID from an older
        // version of the app. Neither is exported.
        let heightAboveFloor = try XCTUnwrap(metrics["heightAboveFloorMeters"] as? Double)
        for key in ["intakeHeightMeters", "intakeHeightProvenance", "cartridgeID"] {
            XCTAssertNil(sampler[key], "\(key) must not be exported")
        }
        let csv = try text(result, "rooms/room-214/samplers.csv")
        let records = csvRecords(csv)
        XCTAssertEqual(records.first?[6], "height_above_floor_m")
        let csvRow = try XCTUnwrap(records.first { $0[1] == "TEST-001" })
        XCTAssertEqual(Double(csvRow[6]) ?? .nan, heightAboveFloor, accuracy: 1e-4)
        let annotationsText = try text(result, "rooms/room-214/annotations.json")
        for word in ["intake", "cartridge", "CART-TEST-001"] {
            XCTAssertFalse(annotationsText.localizedCaseInsensitiveContains(word), "annotations.json contains \(word)")
            XCTAssertFalse(csv.localizedCaseInsensitiveContains(word), "samplers.csv contains \(word)")
        }

        let hvac = try XCTUnwrap((annotations["hvac"] as? [[String: Any]])?.first)
        for key in ["id", "type", "position", "transform", "provenance", "detectionMethod", "userConfirmed"] { XCTAssertNotNil(hvac[key], key) }
        XCTAssertEqual((hvac["transform"] as? [Any])?.count, 16)
    }

    func testExportNeverContainsAirflowNumbers() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let saved = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        var document = AirflowDocument(roomID: room.id)
        document.settings.isEnabled = true
        document.estimate = AirflowEstimate(
            arrows: [AirflowArrow(hvacID: saved.hvac[0].id, kind: .supplyDischarge, origin: CodableVector3(x: 1, y: 2.7, z: -2), direction: CodableVector3(x: 0, y: -1, z: 0))],
            streamlines: [],
            generatedAt: PersistenceFixtures.start
        )
        try await store.saveAirflow(document, projectID: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        let airflowText = try text(result, "rooms/room-214/airflow.json").lowercased()
        let annotationsText = try text(result, "rooms/room-214/annotations.json").lowercased()
        for forbidden in ["velocity", "cfm", "airchange", "ach\"", "speed", "flowrate", "persecond", "pascal", "temperature"] {
            XCTAssertFalse(airflowText.contains(forbidden), "airflow.json contains \(forbidden)")
            XCTAssertFalse(annotationsText.contains(forbidden), "annotations.json contains \(forbidden)")
        }
        let airflow = try jsonObject(result, "rooms/room-214/airflow.json")
        let estimate = try XCTUnwrap(airflow["estimate"] as? [String: Any])
        XCTAssertEqual(estimate["label"] as? String, "Estimated Air Movement")
        let provenance = try XCTUnwrap(estimate["provenance"] as? [String: Any])
        XCTAssertEqual(provenance["estimated"] as? Bool, true)
        XCTAssertEqual(provenance["measured"] as? Bool, false)
    }

    func testHostileTextIsSanitizedInNamesAndPreservedInContent() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "Eng/214: \"Lab\"", date: PersistenceFixtures.start))
        let first = try await store.createRoom(projectID: project.id, name: "Room 214")
        let second = try await store.createRoom(projectID: project.id, name: "Room 214")
        let notes = "Near door, \"left\" side\nsecond line\r\nthird \u{1F9EA} line"
        var sampler = try PersistenceFixtures.sampler("=SUM(A1)", at: SIMD3(1, 1, 1))
        sampler.notes = notes
        var annotations = RoomAnnotations(roomID: second.id)
        annotations.samplers = [sampler]
        try await store.saveAnnotations(annotations, projectID: project.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertEqual(result.archiveFileName, "IndoorAirMapper-Eng214Lab.zip")
        let paths = try reader(result).entries.map(\.path)
        XCTAssertTrue(paths.contains("IndoorAirMapper-Eng214Lab/rooms/room-214/room.json"))
        XCTAssertTrue(paths.contains("IndoorAirMapper-Eng214Lab/rooms/room-214-2/room.json"))
        XCTAssertEqual(try jsonObject(result, "rooms/room-214/room.json")["id"] as? String, first.id.uuidString)

        let records = csvRecords(try text(result, "rooms/room-214-2/samplers.csv"))
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[1][1], "'=SUM(A1)")
        XCTAssertEqual(records[1][7], notes)
        let exported = try XCTUnwrap((try jsonObject(result, "rooms/room-214-2/annotations.json")["samplers"] as? [[String: Any]])?.first)
        XCTAssertEqual(exported["notes"] as? String, notes)
        XCTAssertEqual(try jsonObject(result, "project.json")["name"] as? String, "Eng/214: \"Lab\"")
    }

    func testRoomWithMissingFolderIsSkippedAndRecorded() async throws {
        let store = makeStore()
        let (project, kept) = try await makeSyntheticProject(store)
        let lost = try await store.createRoom(projectID: project.id, name: "Lost Room")
        try FileManager.default.removeItem(at: roomFolder(project.id, lost.id))

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertEqual(result.roomCount, 1)
        let manifest = try jsonObject(result, "manifest.json")
        let rooms = try XCTUnwrap(manifest["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.compactMap { $0["roomID"] as? String }, [kept.id.uuidString])
        let skipped = try XCTUnwrap(manifest["skippedRooms"] as? [[String: Any]])
        XCTAssertEqual(skipped.count, 1)
        XCTAssertEqual(skipped[0]["roomID"] as? String, lost.id.uuidString)
        XCTAssertFalse((skipped[0]["reason"] as? String ?? "").isEmpty)
    }

    func testTrainingFilesAreExported() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let image = Data("training image".utf8)
        try await store.saveTrainingSample(image: image, fileExtension: "jpg", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertEqual(try entry(result, "rooms/room-214/training/candidate-0001.jpg"), image)
        XCTAssertNoThrow(try entry(result, "rooms/room-214/training/candidate-0001.json"))
    }

    func testProjectFolderIsUnchangedBySuccessfulAndFailedExports() async throws {
        let store = makeStore()
        var (project, room) = try await makeSyntheticProject(store)
        _ = try await store.savePhoto(Data("p".utf8), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let before = try snapshot(projectFolder(project.id))

        _ = try await makeService(store).exportProject(id: project.id)
        XCTAssertEqual(try snapshot(projectFolder(project.id)), before)

        // A photo listed without its file fails the check (audit STORE-2: a room without its model no longer does).
        try await listAMissingPhoto(in: room, project: project, store: store)
        project = try await store.loadProject(id: project.id)
        let beforeFailure = try snapshot(projectFolder(project.id))
        _ = await expectValidationFailure(makeService(store), projectID: project.id)
        XCTAssertEqual(try snapshot(projectFolder(project.id)), beforeFailure)
    }

    func testStagingFolderIsRemovedAfterSuccessAndFailure() async throws {
        let store = makeStore()
        var (project, room) = try await makeSyntheticProject(store)

        _ = try await makeService(store).exportProject(id: project.id)
        XCTAssertEqual(try stagingFolders(), [])

        try await listAMissingPhoto(in: room, project: project, store: store)
        project = try await store.loadProject(id: project.id)
        _ = await expectValidationFailure(makeService(store), projectID: project.id)
        XCTAssertEqual(try stagingFolders(), [])
    }

    private func listAMissingPhoto(in room: RoomRecord, project: Project, store: ProjectStore) async throws {
        var annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        annotations.photos.append(PhotoAnnotation(roomID: room.id, relativePath: "photos/907.heic", category: .other, capturedAt: PersistenceFixtures.start))
        try await store.saveAnnotations(annotations, projectID: project.id)
    }

    func testExportsWithTheSameFileNameKeepBothProjects() async throws {
        let store = makeStore()
        let (first, _) = try await makeSyntheticProject(store, name: "Lab A")
        let (second, _) = try await makeSyntheticProject(store, name: "LabA")
        let service = makeService(store)
        let original = try await service.exportProject(id: first.id)
        let next = try await service.exportProject(id: second.id)

        XCTAssertEqual(original.archiveFileName, next.archiveFileName)
        XCTAssertNotEqual(original.archiveURL, next.archiveURL)
        XCTAssertTrue(try text(original, "manifest.json").contains(first.id.uuidString))
        XCTAssertTrue(try text(next, "manifest.json").contains(second.id.uuidString))
    }

    func testUnknownProjectThrowsExportError() async throws {
        let store = makeStore()
        do {
            _ = try await makeService(store).exportProject(id: UUID())
            XCTFail("expected an error")
        } catch {
            XCTAssertNotNil(error as? ExportError, "got \(error)")
        }
        XCTAssertEqual(try zipFilesInOutput(), [])
    }

    #if os(macOS)
    func testUnzipAcceptsTheArchive() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        _ = try await store.savePhoto(Data(repeating: 7, count: 10_000), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let result = try await makeService(store).exportProject(id: project.id)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-t", result.archiveURL.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, log)
        XCTAssertTrue(log.contains("No errors detected"), log)
    }
    #endif

    func testDemoClassroomExportsAndValidates() async throws {
        let store = makeStore()
        let bundle = try await DemoClassroom.install(into: store, now: PersistenceFixtures.start)

        let result = try await makeService(store).exportProject(id: bundle.project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertEqual(result.archiveFileName, "IndoorAirMapper-DemoClassroom.zip")
        XCTAssertEqual(result.samplerCount, bundle.annotations.samplers.count)
        XCTAssertEqual(result.hvacCount, bundle.annotations.hvac.count)
        let annotations = try jsonObject(result, "rooms/classroom-101/annotations.json")
        let sampler = try XCTUnwrap((annotations["samplers"] as? [[String: Any]])?.first)
        let metrics = try XCTUnwrap(sampler["derivedMetrics"] as? [String: Any])
        XCTAssertNotNil(metrics["heightAboveFloorMeters"] as? Double)
    }

    func testInMemoryStoreExportsJSONAndCSV() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store, now: PersistenceFixtures.start)

        let result = try await makeService(store).exportProject(id: bundle.project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertNoThrow(try entry(result, "rooms/classroom-101/samplers.csv"))
    }
}
