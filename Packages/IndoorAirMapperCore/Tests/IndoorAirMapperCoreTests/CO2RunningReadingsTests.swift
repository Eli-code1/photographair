import XCTest
@testable import IndoorAirMapperCore

/// Build 75: one sensor, one running reading across all rooms.
final class CO2RunningReadingsTests: ProjectStoreTestCase {
    private let sensor = "Aranet4 003CA"

    private func session(room: UUID, sensor: String? = nil, startedAt: TimeInterval = 1_000, stoppedAt: TimeInterval? = nil) -> CO2Session {
        var made = CO2Session(roomID: room, sensorID: sensor ?? self.sensor, purpose: .spotReading, startedAt: Date(timeIntervalSince1970: startedAt), placement: .notPlaced(heightMeters: nil), notes: "")
        made.stoppedAt = stoppedAt.map(Date.init(timeIntervalSince1970:))
        return made
    }

    private func running(_ room: UUID, name: String, sensor: String? = nil, startedAt: TimeInterval = 1_000) -> CO2RunningReading {
        CO2RunningReading(projectID: UUID(), roomID: room, roomName: name, session: session(room: room, sensor: sensor, startedAt: startedAt))
    }

    private func draft(_ name: String) -> ProjectDraft {
        ProjectDraft(name: name, date: Date(timeIntervalSince1970: 0))
    }

    private func write(_ sessions: [CO2Session], room: UUID, project: UUID, store: ProjectStore) async throws {
        let url = await store.roomDirectoryURL(projectID: project, roomID: room)
        try CO2SessionsFile.save(sessions, to: XCTUnwrap(url))
    }

    // MARK: The rule

    func testAReadingInAnotherRoomHoldsTheSensor() {
        let here = UUID(), there = UUID()
        let found = CO2OneSensorRule.runningElsewhere(sensorID: sensor, roomID: here, among: [running(there, name: "D893")])
        XCTAssertEqual(found.map(\.roomName), ["D893"])
    }

    func testThisRoomsOwnReadingAndAnotherSensorDoNotCount() {
        let here = UUID(), there = UUID()
        let all = [running(here, name: "A882"), running(there, name: "D893", sensor: "Aranet4 12345")]
        XCTAssertEqual(CO2OneSensorRule.runningElsewhere(sensorID: sensor, roomID: here, among: all), [])
    }

    func testTwoLeftOverReadingsBothCountOldestFirst() {
        let here = UUID()
        let all = [running(UUID(), name: "A882", startedAt: 2_000), running(UUID(), name: "D893", startedAt: 1_000)]
        XCTAssertEqual(CO2OneSensorRule.runningElsewhere(sensorID: sensor, roomID: here, among: all).map(\.roomName), ["D893", "A882"])
    }

    // MARK: Audit CO2UI-9: finished readings still waiting for their log

    /// A setup rewrites the sensor's log; a finished reading of another room whose minutes are still on the sensor
    /// gets them from the same download instead of losing them.
    func testFinishedReadingsOfOtherRoomsStillWaitingForTheirLogAreFound() async throws {
        let store = makeStore()
        let project = try await store.createProject(draft("First"))
        let here = try await store.createRoom(projectID: project.id, name: "B12")
        let there = try await store.createRoom(projectID: project.id, name: "A882")
        var read = session(room: there.id, startedAt: 500, stoppedAt: 900)
        read.logReadAt = Date(timeIntervalSince1970: 950)
        let waiting = session(room: there.id, startedAt: 1_000, stoppedAt: 2_000)
        let otherSensor = session(room: there.id, sensor: "Aranet4 12345", startedAt: 1_000, stoppedAt: 2_000)
        let stillRunning = session(room: there.id, startedAt: 3_000)
        try await write([read, waiting, otherSensor, stillRunning], room: there.id, project: project.id, store: store)
        try await write([session(room: here.id, startedAt: 1_000, stoppedAt: 2_000)], room: here.id, project: project.id, store: store)

        let found = await CO2RunningReadings.waitingForLog(sensorID: sensor, exceptRoom: here.id, store: store)
        XCTAssertEqual(found.map(\.session.id), [waiting.id])
        XCTAssertEqual(found.first?.roomName, "A882")
    }

    // MARK: Looking through the room folders

    func testTheRoomFoldersOfEveryProjectAreLookedThrough() async throws {
        let store = makeStore()
        let first = try await store.createProject(draft("First"))
        let second = try await store.createProject(draft("Second"))
        let d893 = try await store.createRoom(projectID: first.id, name: "D893")
        let a882 = try await store.createRoom(projectID: second.id, name: "A882")
        let done = try await store.createRoom(projectID: second.id, name: "Done")
        try await write([session(room: d893.id, startedAt: 1_000, stoppedAt: 2_000), session(room: d893.id, startedAt: 3_000)], room: d893.id, project: first.id, store: store)
        try await write([session(room: a882.id, startedAt: 2_000)], room: a882.id, project: second.id, store: store)
        try await write([session(room: done.id, stoppedAt: 2_000)], room: done.id, project: second.id, store: store)

        let all = await CO2RunningReadings.all(store: store)

        XCTAssertEqual(Set(all.map(\.roomName)), ["D893", "A882"])
        let d893Reading = try XCTUnwrap(all.first { $0.roomID == d893.id })
        XCTAssertEqual(d893Reading.projectID, first.id)
        XCTAssertEqual(d893Reading.session.startedAt.timeIntervalSince1970, 3_000)
        let ofSecond = await CO2RunningReadings.ofProject(second.id, store: store)
        XCTAssertEqual(ofSecond.map(\.roomName), ["A882"])
    }

    func testAFileThatCannotBeReadCountsAsNoneAndTheOtherRoomsStillCount() async throws {
        let store = makeStore()
        let project = try await store.createProject(draft("First"))
        let broken = try await store.createRoom(projectID: project.id, name: "Broken")
        let good = try await store.createRoom(projectID: project.id, name: "Good")
        let url = await store.roomDirectoryURL(projectID: project.id, roomID: broken.id)
        try Data("not json".utf8).write(to: XCTUnwrap(url).appendingPathComponent(CO2SessionsFile.fileName))
        try await write([session(room: good.id)], room: good.id, project: project.id, store: store)

        let all = await CO2RunningReadings.all(store: store)

        XCTAssertEqual(all.map(\.roomName), ["Good"])
    }

    func testAStoreWithoutFilesAsksWhatTheAppKeeps() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(draft("First"))
        let room = try await store.createRoom(projectID: project.id, name: "D893")
        let kept = [room.id: [session(room: room.id)]]

        let all = await CO2RunningReadings.all(store: store, kept: kept)

        XCTAssertEqual(all.map(\.roomName), ["D893"])
        XCTAssertEqual(all.first?.projectID, project.id)
    }

    // MARK: Before a room or project is deleted

    func testTheReadingsOfARoomOrProjectAreFoundForTheirReminders() async throws {
        let store = makeStore()
        let project = try await store.createProject(draft("First"))
        let one = try await store.createRoom(projectID: project.id, name: "One")
        let two = try await store.createRoom(projectID: project.id, name: "Two")
        let inOne = session(room: one.id), inTwo = session(room: two.id, startedAt: 5_000)
        try await write([inOne], room: one.id, project: project.id, store: store)
        try await write([inTwo], room: two.id, project: project.id, store: store)

        let ofRoom = await CO2RunningReadings.sessions(ofRoom: one.id, projectID: project.id, store: store)
        let ofProject = await CO2RunningReadings.sessions(ofProject: project.id, store: store)

        XCTAssertEqual(ofRoom.map(\.id), [inOne.id])
        XCTAssertEqual(Set(ofProject.map(\.id)), [inOne.id, inTwo.id])
    }

    // MARK: The words

    func testTheLineNamesTheRoomAndIsCalm() {
        let one = CO2SessionText.sensorStillReading(inRooms: ["D893"])
        XCTAssertEqual(one, "This sensor is still reading in D893. Stopping it keeps its readings.")
        XCTAssertEqual(CO2SessionText.stopElsewhereAndStartHere(rooms: 1), "Stop That One and Start Here")
        let two = CO2SessionText.sensorStillReading(inRooms: ["D893", "A882"])
        XCTAssertEqual(two, "This sensor is still reading in D893 and A882. Stopping them keeps their readings.")
        XCTAssertEqual(CO2SessionText.stopElsewhereAndStartHere(rooms: 2), "Stop Those and Start Here")
        XCTAssertEqual(CO2SessionText.chooseWhereItSitsFirst, "Choose where it sits first.")
        let texts = AppMessage.roomCO2ReadingElsewhere.texts
        XCTAssertFalse(texts.isEmpty)
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
        }
        XCTAssertEqual(AppMessage.roomCO2ReadingElsewhere.kind, .shouldKnow)
    }
}
