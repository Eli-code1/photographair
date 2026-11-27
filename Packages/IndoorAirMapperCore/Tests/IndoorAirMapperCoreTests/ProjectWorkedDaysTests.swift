import XCTest
@testable import IndoorAirMapperCore

/// Task 123 (the owner, 2026-11-27): a project with rooms made and changed on other days shows every day it was worked
/// on, "November 24-27, 2026". Local calendar days; a plain hyphen in English; never an em dash.
final class ProjectWorkedDaysTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// Noon on a day in Los Angeles, far from either midnight.
    private func noon(_ year: Int, _ month: Int, _ day: Int, zone: String = "America/Los_Angeles") -> Date {
        calendar(zone).date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func instant(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private func text(_ first: Date, _ last: Date, zone: String = "America/Los_Angeles", locale: Locale? = nil) -> String {
        ProjectWorkedDays.text(WorkedDays(first: first, last: last), calendar: calendar(zone), locale: locale ?? english)
    }

    private func spoken(_ first: Date, _ last: Date, zone: String = "America/Los_Angeles", locale: Locale? = nil) -> String {
        ProjectWorkedDays.spokenText(WorkedDays(first: first, last: last), calendar: calendar(zone), locale: locale ?? english)
    }

    // MARK: The words

    func testOneDayReadsAsBefore() {
        XCTAssertEqual(text(noon(2026, 11, 24), noon(2026, 11, 24)), "November 24, 2026")
        let morning = calendar("America/Los_Angeles").date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 1))!
        let evening = calendar("America/Los_Angeles").date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 23))!
        XCTAssertEqual(text(morning, evening), "November 24, 2026", "two times on one day are one day")
    }

    func testDaysInOneMonthShareTheMonthAndYear() {
        XCTAssertEqual(text(noon(2026, 11, 24), noon(2026, 11, 27)), "November 24-27, 2026")
    }

    func testDaysAcrossMonthsNameBothMonths() {
        XCTAssertEqual(text(noon(2026, 11, 30), noon(2026, 12, 2)), "November 30-December 2, 2026")
    }

    func testDaysAcrossYearsNameBothYears() {
        XCTAssertEqual(text(noon(2026, 12, 30), noon(2027, 1, 2)), "December 30, 2026-January 2, 2027")
    }

    func testTheOrderOfTheTwoDatesDoesNotMatter() {
        XCTAssertEqual(text(noon(2026, 11, 27), noon(2026, 11, 24)), "November 24-27, 2026")
    }

    func testEnglishNeverHasALongDashOrSpacesAroundTheHyphen() {
        let pairs = [(noon(2026, 11, 24), noon(2026, 11, 27)), (noon(2026, 11, 30), noon(2026, 12, 2)), (noon(2026, 12, 30), noon(2027, 1, 2))]
        for locale in ["en_US", "en_GB", "en_CA", "en_AU"].map(Locale.init(identifier:)) {
            for (first, last) in pairs {
                let line = text(first, last, locale: locale)
                XCTAssertFalse(line.contains("\u{2014}"), "an em dash in \(line)")
                XCTAssertFalse(line.contains("\u{2013}"), "an en dash in \(line)")
                XCTAssertTrue(line.contains("-"), line)
                XCTAssertFalse(line.contains(" -") || line.contains("- "), "spaces around the hyphen in \(line)")
                XCTAssertNil(line.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{2009}\u{202F}\u{00A0}")), "a thin space in \(line)")
            }
        }
    }

    func testBritishEnglishKeepsItsOwnOrder() {
        XCTAssertEqual(text(noon(2026, 11, 24), noon(2026, 11, 27), locale: Locale(identifier: "en_GB")), "24-27 November 2026")
    }

    func testOtherLanguagesUseTheirOwnMonthNamesAndNoEmDash() {
        let french = text(noon(2026, 11, 24), noon(2026, 11, 27), locale: Locale(identifier: "fr_FR"))
        XCTAssertTrue(french.contains("novembre"), french)
        XCTAssertTrue(french.contains("24") && french.contains("27") && french.contains("2026"), french)
        XCTAssertFalse(french.contains("\u{2014}"), french)
        let german = text(noon(2026, 11, 30), noon(2026, 12, 2), locale: Locale(identifier: "de_DE"))
        XCTAssertTrue(german.contains("November") && german.contains("Dezember"), german)
        XCTAssertFalse(german.contains("\u{2014}"), german)
        XCTAssertEqual(text(noon(2026, 11, 24), noon(2026, 11, 24), locale: Locale(identifier: "fr_FR")), "24 novembre 2026")
    }

    // MARK: What VoiceOver reads

    func testVoiceOverReadsTheRangeWithTo() {
        XCTAssertEqual(spoken(noon(2026, 11, 24), noon(2026, 11, 27)), "November 24 to 27, 2026")
        XCTAssertEqual(spoken(noon(2026, 11, 30), noon(2026, 12, 2)), "November 30 to December 2, 2026")
        XCTAssertEqual(spoken(noon(2026, 12, 30), noon(2027, 1, 2)), "December 30, 2026 to January 2, 2027")
        XCTAssertEqual(spoken(noon(2026, 11, 24), noon(2026, 11, 24)), "November 24, 2026")
    }

    func testVoiceOverInOtherLanguagesReadsWhatIsShown() {
        let first = noon(2026, 11, 24), last = noon(2026, 11, 27)
        let french = Locale(identifier: "fr_FR")
        XCTAssertEqual(spoken(first, last, locale: french), text(first, last, locale: french))
    }

    // MARK: Local days near midnight

    func testDaysAreTheLocalCalendarDaysNotTheUTCOnes() {
        // 11:30 at night and half past midnight in Los Angeles: two days there, one day (November 25) in UTC.
        let lateEvening = instant("2026-11-25T07:30:00Z")
        let afterMidnight = instant("2026-11-25T08:30:00Z")
        XCTAssertEqual(text(lateEvening, afterMidnight, zone: "America/Los_Angeles"), "November 24-25, 2026")
        XCTAssertEqual(text(lateEvening, afterMidnight, zone: "UTC"), "November 25, 2026")
    }

    func testAnHourApartAcrossUTCMidnightIsOneDayInTokyo() {
        let before = instant("2026-11-24T23:30:00Z")
        let after = instant("2026-11-25T00:30:00Z")
        XCTAssertEqual(text(before, after, zone: "UTC"), "November 24-25, 2026")
        XCTAssertEqual(text(before, after, zone: "Asia/Tokyo"), "November 25, 2026")
    }

    func testNewYearsEveNearMidnightNamesBothYearsOnlyWhereTheDaysDiffer() {
        let before = instant("2027-01-01T07:30:00Z") // December 31, 11:30 at night in Los Angeles
        let after = instant("2027-01-01T08:30:00Z")  // January 1, half past midnight there
        XCTAssertEqual(text(before, after, zone: "America/Los_Angeles"), "December 31, 2026-January 1, 2027")
        XCTAssertEqual(text(before, after, zone: "UTC"), "January 1, 2027")
    }

    // MARK: Which days count

    private let projectID = UUID()
    private let roomID = UUID()

    private func room(created: Date, updated: Date? = nil, scanned: Date? = nil) -> RoomRecord {
        RoomRecord(id: roomID, projectID: projectID, name: "Room 1", scanStatus: scanned == nil ? .notScanned : .complete,
                   scanCompletedAt: scanned, createdAt: created, updatedAt: updated ?? created)
    }

    private func project(date: Date) -> Project {
        Project(id: projectID, name: "Library", date: date, roomIDs: [roomID], createdAt: date, updatedAt: date)
    }

    private func sampler(created: Date, updated: Date) -> SamplerAnnotation {
        var sampler = DemoClassroom.make(now: created).annotations.samplers[0]
        sampler.createdAt = created
        sampler.updatedAt = updated
        return sampler
    }

    func testARoomCountsFromItsCreatedDateToItsLastChange() {
        let days = ProjectWorkedDays.room(room(created: noon(2026, 11, 24), updated: noon(2026, 11, 26)))
        XCTAssertEqual(days, WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 26)))
    }

    func testARoomsScanCounts() {
        let days = ProjectWorkedDays.room(room(created: noon(2026, 11, 24), updated: noon(2026, 11, 24), scanned: noon(2026, 11, 25)))
        XCTAssertEqual(days.last, noon(2026, 11, 25))
    }

    func testVentsSamplersPicturesAndRejectedOutlinesCount() {
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.samplers = [sampler(created: noon(2026, 11, 25), updated: noon(2026, 11, 26))]
        annotations.photos = [PhotoAnnotation(roomID: roomID, relativePath: "photos/001.heic", category: .other, capturedAt: noon(2026, 11, 28))]
        let days = ProjectWorkedDays.room(room(created: noon(2026, 11, 24)), annotations: annotations)
        XCTAssertEqual(days, WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 28)))

        var vents = RoomAnnotations(roomID: roomID)
        vents.hvac = [DemoClassroom.make(now: noon(2026, 11, 29)).annotations.hvac[0]]
        XCTAssertEqual(ProjectWorkedDays.room(room(created: noon(2026, 11, 24)), annotations: vents).last, noon(2026, 11, 29))
    }

    func testACO2ReadingCountsFromItsStartToWhenItsLogWasRead() {
        var session = CO2Session(roomID: roomID, sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: noon(2026, 11, 25),
                                 placement: .notPlaced(heightMeters: 1.1), notes: "")
        session.stoppedAt = noon(2026, 11, 26)
        session.logReadAt = noon(2026, 11, 27)
        let days = ProjectWorkedDays.room(room(created: noon(2026, 11, 24)), co2Sessions: [session])
        XCTAssertEqual(days, WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 27)))
    }

    func testAnOpeningStateCountsOnTheDayItWasRecorded() {
        let entry = OpeningStateLogEntry.change(target: .allDoors, targetName: "Doors", surfaceKind: nil, from: nil, to: OpeningState.open.rawValue,
                                                occurredAt: noon(2026, 11, 25), recordedAt: noon(2026, 11, 26), source: .user)
        let log = OpeningStateLog(roomID: roomID, entries: [entry])
        let days = ProjectWorkedDays.room(room(created: noon(2026, 11, 24)), openingLog: log)
        XCTAssertEqual(days.last, noon(2026, 11, 26))
    }

    func testTheProjectRunsFromItsOwnDateThroughEveryRoom() {
        let rooms = [WorkedDays(first: noon(2026, 11, 25), last: noon(2026, 11, 26)), WorkedDays(first: noon(2026, 11, 25), last: noon(2026, 11, 27))]
        XCTAssertEqual(ProjectWorkedDays.project(project(date: noon(2026, 11, 24)), rooms: rooms),
                       WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 27)))
    }

    func testARoomMadeBeforeTheTypedDateStartsTheRange() {
        let rooms = [WorkedDays(first: noon(2026, 11, 22), last: noon(2026, 11, 22))]
        XCTAssertEqual(ProjectWorkedDays.project(project(date: noon(2026, 11, 24)), rooms: rooms),
                       WorkedDays(first: noon(2026, 11, 22), last: noon(2026, 11, 24)))
    }

    func testAProjectWithoutRoomsIsItsOwnDate() {
        let date = noon(2026, 11, 24)
        XCTAssertEqual(ProjectWorkedDays.project(project(date: date), rooms: []), WorkedDays(first: date, last: date))
        XCTAssertEqual(ProjectSummary(project: project(date: date), roomCount: 0, samplerCount: 0, hvacCount: 0).workedDays,
                       WorkedDays(first: date, last: date))
    }

    func testTheTypedDateStaysAsItIs() {
        let typed = noon(2026, 11, 24)
        let summary = ProjectSummary(project: project(date: typed), roomCount: 1, samplerCount: 0, hvacCount: 0,
                                     workedDays: WorkedDays(first: typed, last: noon(2026, 11, 27)))
        XCTAssertEqual(summary.project.date, typed)
    }

    // MARK: The stores

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectWorkedDays-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testTheDiskStoreListsTheDaysOfEveryRoomFile() async throws {
        let start = noon(2026, 11, 24)
        let store = ProjectStore(rootDirectory: try temporaryRoot(), now: { start })
        let made = try await store.createProject(ProjectDraft(name: "Library", date: noon(2026, 11, 24)))
        let first = try await store.createRoom(projectID: made.id, name: "Room 1")
        let second = try await store.createRoom(projectID: made.id, name: "Room 2")

        var annotations = RoomAnnotations(roomID: first.id)
        annotations.photos = [PhotoAnnotation(roomID: first.id, relativePath: "photos/001.heic", category: .other, capturedAt: noon(2026, 11, 25))]
        try await store.saveAnnotations(annotations, projectID: made.id)

        var session = CO2Session(roomID: second.id, sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: noon(2026, 11, 26),
                                 placement: .notPlaced(heightMeters: nil), notes: "")
        session.stoppedAt = noon(2026, 11, 26)
        let secondFolder = await store.roomDirectoryURL(projectID: made.id, roomID: second.id)
        let folder = try XCTUnwrap(secondFolder)
        try CO2SessionsFile.save([session], to: folder)

        let entry = OpeningStateLogEntry.change(target: .allWindows, targetName: "Windows", surfaceKind: nil, from: nil, to: OpeningState.closed.rawValue,
                                                occurredAt: noon(2026, 11, 27), recordedAt: noon(2026, 11, 27), source: .user)
        try await store.saveOpeningStateLog(OpeningStateLog(roomID: second.id, entries: [entry]), projectID: made.id)

        let listed = try await store.projectListing().projects
        XCTAssertEqual(listed.first?.workedDays, WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 27)))
        let rooms = try await store.roomListing(projectID: made.id).rooms
        XCTAssertEqual(rooms.map(\.workedDays), [WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 25)),
                                                 WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 27))])
    }

    func testADamagedReadingsFileLeavesTheRoomListed() async throws {
        let start = noon(2026, 11, 24)
        let store = ProjectStore(rootDirectory: try temporaryRoot(), now: { start })
        let made = try await store.createProject(ProjectDraft(name: "Library", date: noon(2026, 11, 24)))
        let room = try await store.createRoom(projectID: made.id, name: "Room 1")
        let roomFolder = await store.roomDirectoryURL(projectID: made.id, roomID: room.id)
        let folder = try XCTUnwrap(roomFolder)
        try Data("not json".utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        try Data("not json".utf8).write(to: folder.appendingPathComponent(OpeningStateLog.fileName))
        let rooms = try await store.roomListing(projectID: made.id).rooms
        XCTAssertEqual(rooms.map(\.workedDays), [WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 24))])
    }

    func testTheMemoryStoreListsTheDaysToo() async throws {
        let start = noon(2026, 11, 24)
        let store = InMemoryProjectStore(now: { start })
        let made = try await store.createProject(ProjectDraft(name: "Library", date: noon(2026, 11, 24)))
        let room = try await store.createRoom(projectID: made.id, name: "Room 1")
        var annotations = RoomAnnotations(roomID: room.id)
        annotations.samplers = [sampler(created: noon(2026, 11, 26), updated: noon(2026, 11, 26))]
        try await store.saveAnnotations(annotations, projectID: made.id)
        let listed = try await store.listProjects()
        XCTAssertEqual(listed.first?.workedDays, WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 26)))
        let rooms = try await store.roomSummaries(projectID: made.id)
        XCTAssertEqual(rooms.first?.workedDays, WorkedDays(first: noon(2026, 11, 24), last: noon(2026, 11, 26)))
    }
}
