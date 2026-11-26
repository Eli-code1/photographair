import XCTest
@testable import IndoorAirMapperCore

/// Audit TEST-8: "old files still read" was proved with hand-typed snippets. Here a whole room folder as the first
/// build wrote it (the demo files of 2026-09-27, commit 3bad4b21, copied once and never regenerated) is opened with the
/// disk store, and every document of the room is loaded. A new key without a default in a stored type fails here.
final class OldRoomFolderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try copy("room-folder-2026-09-27")
    }

    /// A copy of a fixture folder in the temporary folder, so the test can write into it.
    private func copy(_ name: String) throws -> URL {
        let source = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("OldRoomFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: copy)
        addTeardownBlock { try? FileManager.default.removeItem(at: copy) }
        return copy
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testTheFirstBuildsRoomFolderOpensWithEveryDocument() async throws {
        let store = ProjectStore(rootDirectory: root)
        let projects = try await store.listProjects()
        XCTAssertEqual(projects.count, 1)
        let project = try XCTUnwrap(projects.first?.project)
        let rooms = try await store.roomSummaries(projectID: project.id)
        XCTAssertEqual(rooms.count, 1)
        let room = try XCTUnwrap(rooms.first?.room)
        XCTAssertEqual(room.scanStatus, .complete)

        let annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(annotations.samplers.count, 2)
        XCTAssertEqual(annotations.hvac.count, 3)
        let geometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        XCTAssertEqual(geometry?.surfaces.filter { $0.kind == .wall }.count, 4)
        let maybeCandidates = await store.loadArtifact(.hvacCandidates, projectID: project.id, roomID: room.id)
        let candidates = try XCTUnwrap(maybeCandidates)
        XCTAssertEqual(try HVACCandidatesDocument.decode(from: candidates).candidates.count, 3)
        // Files the first build didn't write read as empty.
        let airflow = try await store.loadAirflow(projectID: project.id, roomID: room.id)
        XCTAssertNil(airflow.estimate)
        let log = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertTrue(log.entries.isEmpty)
        let alignment = await store.loadArtifact(.scanAlignment, projectID: project.id, roomID: room.id)
        XCTAssertNil(alignment)
        // And the store can write into it.
        let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
        _ = try await editor.addReferencePoint(label: "Corner", transform: .identity, trackingQuality: .normal, now: Date(timeIntervalSince1970: 1_800_000_000))
        let reread = try await ProjectStore(rootDirectory: root).loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(reread.referencePoints.count, 1)
        XCTAssertEqual(reread.samplers, annotations.samplers)
    }

    /// Task 99 (audit TEST-8): the Demo Classroom as build 96's own code wrote it (tag build-96, written once with
    /// `Tools/MakeOldRoomFolder.swift.txt`, never regenerated), with every kind of file a room had then. Today's store
    /// and readers open each one.
    func testBuild96sRoomFolderOpensWithEveryDocument() async throws {
        let root = try copy("room-folder-build-96")
        let store = ProjectStore(rootDirectory: root)
        let projects = try await store.listProjects()
        let project = try XCTUnwrap(projects.first?.project)
        let rooms = try await store.roomSummaries(projectID: project.id)
        let room = try XCTUnwrap(rooms.first?.room)
        let p = project.id, r = room.id
        XCTAssertEqual(room.scanStatus, .complete)
        let annotations = try await store.loadAnnotations(projectID: p, roomID: r)
        XCTAssertEqual(annotations.samplers.count, 2)
        XCTAssertFalse(annotations.hvac.isEmpty)
        let geometry = try await store.loadGeometry(projectID: p, roomID: r)
        XCTAssertNotNil(geometry)
        let airflow = try await store.loadAirflow(projectID: p, roomID: r)
        XCTAssertEqual(airflow.settings.detail, .normal, "the demo saved its airflow settings, no picture")
        let candidates = await store.loadArtifact(.hvacCandidates, projectID: p, roomID: r)
        XCTAssertFalse(try HVACCandidatesDocument.decode(from: try XCTUnwrap(candidates)).candidates.isEmpty)
        let alignment = await store.loadArtifact(.scanAlignment, projectID: p, roomID: r)
        XCTAssertEqual(try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: try XCTUnwrap(alignment)).result.verdict, .aligned)
        let map = await store.loadArtifact(.worldMapRecord, projectID: p, roomID: r)
        XCTAssertEqual(try JSONCoding.decoder().decode(WorldMapRecord.self, from: try XCTUnwrap(map)).roomID, r)
        let marks = try await HVACScanMarkFiles.load(store: store, projectID: p, roomID: r)
        XCTAssertEqual(marks?.count, 1)
        let openings = try await store.loadOpeningStateLog(projectID: p, roomID: r)
        XCTAssertEqual(openings.entries.count, 1)
        let maybeDirectory = await store.roomDirectoryURL(projectID: p, roomID: r)
        let directory = try XCTUnwrap(maybeDirectory)
        XCTAssertEqual(try CO2SessionsFile.load(from: directory).count, 1)
        XCTAssertFalse(try CO2ReadingsFile.load(from: directory).isEmpty)
        XCTAssertFalse(SendRecord.load(fromDirectory: directory).entries.isEmpty)
        let answers = try await store.loadHVACAnswerLog()
        XCTAssertEqual(answers.entries.count, 1)
        // Review of task 99: the chosen sensor, the vent moved in, the picture, the scan picture and the picture check.
        XCTAssertEqual(ChosenCO2Sensor.load(from: directory)?.sensorID, "Sample sensor")
        let moves = try await store.loadVentMoveLog(projectID: p, roomID: r)
        XCTAssertEqual(moves.records.map(\.outcome), [.moved])
        XCTAssertEqual(annotations.photos.map(\.relativePath), ["photos/001.jpg"])
        XCTAssertEqual(DatasetFrames.savedCount(inRoomDirectory: directory), 1)
        let book = try XCTUnwrap(SyncPeopleBook.loadIfReadable(fromDirectory: directory), "build 96's picture check reads")
        let photoSHA = try SyncManifest.sha256(ofFileAt: directory.appendingPathComponent("photos/001.jpg"))
        XCTAssertTrue(book.keepsOnThisIPad(sha256: photoSHA), "the picture marked to stay on the iPad still stays")
        // And today's store writes into it.
        let editor = AnnotationEditor(store: store, projectID: p, roomID: r)
        _ = try await editor.addReferencePoint(label: "Corner", transform: .identity, trackingQuality: .normal, now: Date(timeIntervalSince1970: 1_800_000_000))
        let reread = try await ProjectStore(rootDirectory: root).loadAnnotations(projectID: p, roomID: r)
        XCTAssertEqual(reread.referencePoints.count, 1)
    }

    /// Review of task 99: today's send plan of build 96's room. The picture marked to stay on the iPad is left out. The
    /// scan picture build 96's book says "send" for (nobody's tap, the checks of build 96) is looked at again by today's
    /// checks; task 107 (the owner's decision of 2026-11-25): nothing flagged it, so it goes as marked, and a flag found
    /// before it uploads holds it. Of what build 96 already sent, only the vent list goes again, once, without the feature
    /// prints of candidate pictures (build 97), and the scan picture goes for the first time.
    func testBuild96sPictureMarkedToStayIsLeftOutOfTheSend() async throws {
        let root = try copy("room-folder-build-96")
        let store = ProjectStore(rootDirectory: root)
        let plan = try await SyncPlan.make(store: store, deviceID: "DEMO-DEVICE", onlyCheckedPictures: true, includesTheDemo: true)
        let room = try XCTUnwrap(plan.projects.first?.rooms.first)
        let planned = room.manifest.map(\.relativePath)
        XCTAssertFalse(planned.contains("photos/001.jpg"), "the picture stays on the iPad")
        XCTAssertTrue(planned.contains("dataset-frames/frame-0001.jpg"), "the scan picture goes as marked")
        XCTAssertEqual(room.picturesKeptBack, 1)
        let book = try XCTUnwrap(SyncPeopleBook.loadIfReadable(fromDirectory: room.directory))
        let frameSHA = try SyncManifest.sha256(ofFileAt: room.directory.appendingPathComponent("dataset-frames/frame-0001.jpg"))
        XCTAssertTrue(book.lets(sha256: frameSHA))
        XCTAssertTrue(PicturePrecheckRule.needsALook(sha256: frameSHA, book: book), "today's checks still look at it")
        let sentBefore = Set(SendRecord.load(fromDirectory: room.directory).entries.map(\.labKeyPath))
        XCTAssertFalse(sentBefore.isEmpty)
        XCTAssertTrue(room.unsent.allSatisfy { !sentBefore.contains($0.labKeyPath) })
        XCTAssertEqual(room.unsent.map(\.relativePath), [RoomArtifact.hvacCandidates.fileName, "dataset-frames/frame-0001.jpg", "dataset-frames/frame-0001.json"],
                       "nothing else build 96 sent goes again")
    }

    /// Every room folder kept in Fixtures opens, the ones added at later builds too.
    func testEveryKeptRoomFolderOpens() async throws {
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: fixtures.path).filter { $0.hasPrefix("room-folder-") }.sorted()
        XCTAssertGreaterThanOrEqual(names.count, 2)
        for name in names {
            let store = ProjectStore(rootDirectory: try copy(name))
            let projects = try await store.listProjects()
            XCTAssertFalse(projects.isEmpty, name)
            for summary in projects {
                for room in try await store.roomSummaries(projectID: summary.project.id) {
                    _ = try await store.loadAnnotations(projectID: summary.project.id, roomID: room.room.id)
                    _ = try await store.loadGeometry(projectID: summary.project.id, roomID: room.room.id)
                    _ = try await store.loadAirflow(projectID: summary.project.id, roomID: room.room.id)
                    _ = try await store.loadOpeningStateLog(projectID: summary.project.id, roomID: room.room.id)
                }
            }
        }
    }
}
