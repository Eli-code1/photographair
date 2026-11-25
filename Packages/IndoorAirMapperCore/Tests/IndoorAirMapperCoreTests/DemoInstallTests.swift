import XCTest
@testable import IndoorAirMapperCore

/// Audit GEOM-4 and APP-15: Load Demo Project (and Look at the Demo Room) decided "already there" by the project's
/// name. A demo renamed and added to would have been written over (its other rooms unlisted, its samplers gone), and
/// an install cut short (the project saved, the rest not) was never repaired. The demo is now found by its fixed id,
/// and it's whole when its room has its model, which the install saves last.
final class DemoInstallTests: ProjectStoreTestCase {
    func testAFreshStoreGetsTheWholeDemo() async throws {
        let store = makeStore()
        let outcome = try await DemoClassroom.installIfNeeded(into: store, now: PersistenceFixtures.start)
        guard case .installed(let bundle) = outcome else { return XCTFail("expected an install, got \(outcome)") }
        XCTAssertEqual(bundle.project.id, DemoClassroom.projectID)
        XCTAssertEqual(bundle.room.id, DemoClassroom.roomID)
        let geometry = try await store.loadGeometry(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertNotNil(geometry)
        let rooms = try await store.roomSummaries(projectID: DemoClassroom.projectID)
        XCTAssertEqual(rooms.map(\.id), [DemoClassroom.roomID])
    }

    func testADemoThatWasRenamedAndAddedToIsLeftAlone() async throws {
        let store = makeStore()
        _ = try await DemoClassroom.installIfNeeded(into: store, now: PersistenceFixtures.start)
        var project = try await store.loadProject(id: DemoClassroom.projectID)
        project.name = "Practice"
        try await store.saveProject(project)
        let added = try await store.createRoom(projectID: DemoClassroom.projectID, name: "Room 2")
        var annotations = try await store.loadAnnotations(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        annotations.samplers.removeAll()
        try await store.saveAnnotations(annotations, projectID: DemoClassroom.projectID)

        let outcome = try await DemoClassroom.installIfNeeded(into: makeStore(), now: PersistenceFixtures.start)
        XCTAssertEqual(outcome, .alreadyThere)
        let after = try await store.loadProject(id: DemoClassroom.projectID)
        XCTAssertEqual(after.name, "Practice")
        XCTAssertEqual(Set(after.roomIDs), [DemoClassroom.roomID, added.id])
        let kept = try await store.loadAnnotations(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertTrue(kept.samplers.isEmpty, "what the person changed stays")
    }

    func testAnInstallCutShortAfterTheProjectIsRepaired() async throws {
        let store = makeStore()
        let bundle = DemoClassroom.make(now: PersistenceFixtures.start)
        try await store.saveProject(bundle.project)

        let outcome = try await DemoClassroom.installIfNeeded(into: makeStore(), now: PersistenceFixtures.start)
        guard case .repaired = outcome else { return XCTFail("expected a repair, got \(outcome)") }
        let geometry = try await store.loadGeometry(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertNotNil(geometry)
        let annotations = try await store.loadAnnotations(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertEqual(annotations.samplers.count, bundle.annotations.samplers.count)
        let again = try await DemoClassroom.installIfNeeded(into: store, now: PersistenceFixtures.start)
        XCTAssertEqual(again, .alreadyThere)
    }

    func testAnInstallCutShortBeforeTheModelKeepsARoomThePersonAdded() async throws {
        let store = makeStore()
        let bundle = DemoClassroom.make(now: PersistenceFixtures.start)
        try await store.saveProject(bundle.project)
        try await store.saveRoom(bundle.room)
        try await store.saveAnnotations(bundle.annotations, projectID: bundle.project.id)
        let added = try await store.createRoom(projectID: DemoClassroom.projectID, name: "Room 2")

        let outcome = try await DemoClassroom.installIfNeeded(into: store, now: PersistenceFixtures.start)
        guard case .repaired = outcome else { return XCTFail("expected a repair, got \(outcome)") }
        let after = try await store.loadProject(id: DemoClassroom.projectID)
        XCTAssertEqual(Set(after.roomIDs), [DemoClassroom.roomID, added.id], "the project file isn't written over")
        let geometry = try await store.loadGeometry(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertNotNil(geometry)
    }

    /// The model goes last, so a demo whose room has its model has everything before it: an install that stops at
    /// the annotations leaves no model, and the next Load Demo Project repairs it.
    func testTheInstallSavesTheModelLast() async throws {
        let failing = FailingProjectStore()
        await failing.setFailSaveAnnotations(true)
        do {
            _ = try await DemoClassroom.install(into: failing, now: PersistenceFixtures.start)
            XCTFail("the annotations' save fails")
        } catch {}
        let geometry = try await failing.loadGeometry(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertNil(geometry, "nothing after the failed save was written")
        await failing.setFailSaveAnnotations(false)
        let outcome = try await DemoClassroom.installIfNeeded(into: failing, now: PersistenceFixtures.start)
        guard case .repaired = outcome else { return XCTFail("expected a repair, got \(outcome)") }
        let repaired = try await failing.loadGeometry(projectID: DemoClassroom.projectID, roomID: DemoClassroom.roomID)
        XCTAssertNotNil(repaired)
    }
}
