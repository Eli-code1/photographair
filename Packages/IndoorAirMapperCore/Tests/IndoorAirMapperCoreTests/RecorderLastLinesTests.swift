import XCTest
@testable import IndoorAirMapperCore

/// Task 131: Settings > Diagnostics shows the last `visit score:`, `vent score:` and `test walk:` lines of the flight
/// recorder, as plain facts.
final class RecorderLastLinesTests: XCTestCase {
    private func line(_ category: String, _ message: String, time: String = "2026-11-28T20:00:00.000-0600") -> String {
        "\(time) | \(category) | \(message)\n"
    }

    func testTheLastLineOfEachKindWins() {
        let text = line("sensor", "visit score: build=103 found=2.0s")
            + line("hvac", "vent score: shown=3 kept=2")
            + line("sensor", "co2 guide phase far to close")
            + line("sensor", "visit score: build=103 found=4.5s")
            + line("sensor", "test walk: build=103 room=1A2B3C4D visit=1")
        let found = RecorderLastLines.lastMessages(in: text, prefixes: RecorderLastLines.prefixes(testWalk: true))
        XCTAssertEqual(found["visit score:"], "visit score: build=103 found=4.5s")
        XCTAssertEqual(found["vent score:"], "vent score: shown=3 kept=2")
        XCTAssertEqual(found["test walk:"], "test walk: build=103 room=1A2B3C4D visit=1")
    }

    func testALineWithoutItsPrefixAtTheStartIsNotOne() {
        let text = line("sensor", "the visit score: nothing") + "not a recorder line\n" + line("app", "launch build=103")
        XCTAssertEqual(RecorderLastLines.lastMessages(in: text, prefixes: RecorderLastLines.prefixes(testWalk: true)), [:])
    }

    func testTheValueLeavesThePrefixOut() {
        XCTAssertEqual(RecorderLastLines.value(of: "visit score: build=103 found=4.5s", prefix: "visit score:"), "build=103 found=4.5s")
    }

    func testTheNewestFileIsReadFirstAndOlderOnesFillWhatIsMissing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("recorder-last-lines-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try (line("sensor", "visit score: build=101") + line("hvac", "vent score: shown=1"))
            .write(to: directory.appendingPathComponent("flight-2026-11-26T200000-000-0600.log"), atomically: true, encoding: .utf8)
        try (line("sensor", "visit score: build=103") + line("sensor", "test walk: build=103 visit=2"))
            .write(to: directory.appendingPathComponent("flight-2026-11-28T200000-000-0600.log"), atomically: true, encoding: .utf8)
        try "visit score: not a flight file\n".write(to: directory.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let found = RecorderLastLines.lastMessages(inRecorderDirectory: directory, prefixes: RecorderLastLines.prefixes(testWalk: true))
        XCTAssertEqual(found["visit score:"], "visit score: build=103", "the newest launch's")
        XCTAssertEqual(found["test walk:"], "test walk: build=103 visit=2")
        XCTAssertEqual(found["vent score:"], "vent score: shown=1", "from the launch before")
    }

    func testNoDirectoryIsNoLines() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-recorder-\(UUID().uuidString)")
        XCTAssertEqual(RecorderLastLines.lastMessages(inRecorderDirectory: missing, prefixes: RecorderLastLines.prefixes(testWalk: true)), [:])
    }

    /// Review 1, M5: a TestFlight or App Store build has no test walk, so no row for it and nothing looked for.
    func testABuildWithoutTheWalkHasNoTestWalkRow() {
        XCTAssertEqual(RecorderLastLines.prefixes(testWalk: false), ["visit score:", "vent score:"])
        let rows = RecorderLastLines.rows(["test walk:": "test walk: build=103"], testWalk: false)
        XCTAssertEqual(rows.map { $0.label }, ["Visit score", "Vent score"])
    }

    func testTheRowsSayNoneYetWhenThereIsNoLine() {
        let rows = RecorderLastLines.rows(["vent score:": "vent score: shown=3"], testWalk: true)
        XCTAssertEqual(rows.map { $0.label }, ["Visit score", "Vent score", "Test walk"])
        XCTAssertEqual(rows.map { $0.value }, ["None yet", "shown=3", "None yet"])
    }
}
