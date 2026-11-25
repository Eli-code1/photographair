import XCTest
@testable import IndoorAirMapperCore

/// Audit TEST-8: "old files still read" was proved with hand-typed snippets. Here a whole room folder as the first
/// build wrote it (the demo files of 2026-09-27, commit 3bad4b21, copied once and never regenerated) is opened with the
/// disk store, and every document of the room is loaded. A new key without a default in a stored type fails here.
final class OldRoomFolderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let source = try XCTUnwrap(Bundle.module.url(forResource: "room-folder-2026-09-27", withExtension: nil, subdirectory: "Fixtures"))
        root = FileManager.default.temporaryDirectory.appendingPathComponent("OldRoomFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: root)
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
}
