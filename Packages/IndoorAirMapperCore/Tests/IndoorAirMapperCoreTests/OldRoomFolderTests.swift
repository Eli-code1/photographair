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
        // And today's store writes into it.
        let editor = AnnotationEditor(store: store, projectID: p, roomID: r)
        _ = try await editor.addReferencePoint(label: "Corner", transform: .identity, trackingQuality: .normal, now: Date(timeIntervalSince1970: 1_800_000_000))
        let reread = try await ProjectStore(rootDirectory: root).loadAnnotations(projectID: p, roomID: r)
        XCTAssertEqual(reread.referencePoints.count, 1)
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
