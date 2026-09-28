import XCTest
@testable import IndoorAirMapperCore

final class OpeningStateTextTests: XCTestCase {
    private let locale = Locale(identifier: "en_US_POSIX")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        calendar.locale = locale
        return calendar
    }

    /// 2026-09-27 21:14 in Chicago.
    private var evening: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 27, hour: 21, minute: 14)) ?? Date()
    }

    private func entry(_ target: OpeningLogTarget, name: String, kind: SurfaceKind?, to value: String, at date: Date, source: OpeningChangeSource = .user) -> OpeningStateLogEntry {
        .change(target: target, targetName: name, surfaceKind: kind, from: nil, to: value, occurredAt: date, recordedAt: date, source: source)
    }

    func testChangesReadAsPlainSentences() {
        let door = OpeningLogTarget.surface(UUID())
        XCTAssertEqual(OpeningStateText.sentence(for: entry(door, name: "Door 2", kind: .door, to: "open", at: evening)), "Door 2 opened")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(door, name: "Door 2", kind: .door, to: "closed", at: evening)), "Door 2 closed")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(door, name: "Door 2", kind: .door, to: "partiallyOpen", at: evening)), "Door 2 partly opened")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(door, name: "Window 3", kind: .window, to: "doesNotOpen", at: evening)), "Window 3 marked as does not open")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(door, name: "Door 2", kind: .door, to: "unknown", at: evening)), "Door 2 set to not known")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(.allDoors, name: "All doors", kind: nil, to: "closed", at: evening)), "All doors closed")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(.allWindows, name: "All windows", kind: nil, to: "open", at: evening)), "All windows opened")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(.hvacRunning, name: "Heating or air conditioning", kind: nil, to: "on", at: evening)), "Heating or air conditioning turned on")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(.hvacRunning, name: "Heating or air conditioning", kind: nil, to: "off", at: evening)), "Heating or air conditioning turned off")
        XCTAssertEqual(OpeningStateText.sentence(for: entry(door, name: "Door 1", kind: .door, to: "closed", at: evening, source: .scan)), "Door 1 closed, from the scan")
    }

    func testTimesSayTodayYesterdayOrTheDate() {
        let now = evening.addingTimeInterval(600)
        XCTAssertEqual(OpeningStateText.time(evening, now: now, calendar: calendar, locale: locale), "Today 9:14 PM")
        XCTAssertEqual(OpeningStateText.time(evening.addingTimeInterval(-86_400), now: now, calendar: calendar, locale: locale), "Yesterday 9:14 PM")
        XCTAssertEqual(OpeningStateText.time(evening.addingTimeInterval(-3 * 86_400), now: now, calendar: calendar, locale: locale), "Sep 24 9:14 PM")
    }

    func testTheChangesListIsNewestFirstWithNotesAndCorrections() throws {
        let doorID = UUID()
        let opened = entry(.surface(doorID), name: "Door 2", kind: .door, to: "open", at: evening)
        let closed = entry(.surface(doorID), name: "Door 2", kind: .door, to: "closed", at: evening.addingTimeInterval(1800))
        let correction = try OpeningStateLogEntry.correction(of: opened, to: "partiallyOpen", recordedAt: evening.addingTimeInterval(3600), note: "It was only ajar")
        let note = try OpeningStateLogEntry.note(on: closed, text: "Closed for the lecture", recordedAt: evening.addingTimeInterval(3700))
        var log = OpeningStateLog(roomID: UUID())
        for item in [opened, closed, correction, note] { log = try log.appending(item) }

        let rows = OpeningStateText.rows(for: log, now: evening.addingTimeInterval(4000), calendar: calendar, locale: locale)
        XCTAssertEqual(rows.map(\.text), [
            "Today 9:44 PM: Door 2 closed",
            "Today 9:14 PM: Correction: Door 2 partly opened",
            "Today 9:14 PM: Door 2 opened",
        ])
        XCTAssertEqual(rows[0].notes, ["Closed for the lecture"])
        XCTAssertEqual(rows[1].notes, ["It was only ajar"])
        XCTAssertTrue(rows[2].isCorrected)
        XCTAssertEqual(rows[2].detail, "Corrected by a later entry")
        XCTAssertEqual(rows.map(\.id), [closed.id, correction.id, opened.id])
    }

    func testStateTitles() {
        XCTAssertEqual(SurfaceOpeningState.allCases.map(OpeningStateText.title), ["Open", "Partly open", "Closed", "Does not open", "Not known"])
        XCTAssertEqual(SurfaceOpeningState.choices(for: .door), [.open, .partiallyOpen, .closed, .unknown])
        XCTAssertEqual(SurfaceOpeningState.choices(for: .window), [.open, .partiallyOpen, .closed, .doesNotOpen, .unknown])
    }
}
