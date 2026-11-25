import XCTest
@testable import IndoorAirMapperCore

final class FlightRecorderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("flight-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + seconds)
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    private func text(of name: String) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    func testEveryLineIsInTheFileRightAfterItWasRecorded() throws {
        let recorder = FlightRecorder()
        recorder.start(in: directory, now: date(0))
        recorder.record("ar", "session started", now: date(1.5))
        recorder.record("scan", "phase capturing", now: date(2.25))

        let names = try files()
        XCTAssertEqual(names.count, 1)
        // Read while the recorder is still open: a crash right now must not lose these lines.
        let lines = try text(of: names[0]).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasSuffix(" | ar | session started"), lines[0])
        XCTAssertTrue(lines[1].hasSuffix(" | scan | phase capturing"), lines[1])
    }

    /// Task 87: the sync sends the file of this launch in pieces, so it asks which one it is.
    func testTheRecorderSaysWhichFileItWritesTo() throws {
        let recorder = FlightRecorder()
        XCTAssertNil(recorder.currentFileURL, "nothing before start")
        recorder.start(in: directory, now: date(0))
        let names = try files()
        XCTAssertEqual(recorder.currentFileURL?.lastPathComponent, names.first)
    }

    func testLinesStartWithTheTimeToTheMillisecond() throws {
        let recorder = FlightRecorder()
        recorder.start(in: directory, now: date(0))
        recorder.record("ar", "a", now: date(1.5))
        let line = try XCTUnwrap(try text(of: try files()[0]).split(separator: "\n").first)
        XCTAssertTrue(line.hasPrefix("2027-01-15T08:00:01.500Z"), String(line))
    }

    func testLineBreaksInAMessageDoNotMakeNewLines() throws {
        let recorder = FlightRecorder()
        recorder.start(in: directory, now: date(0))
        recorder.record("ar", "one\ntwo\rthree", now: date(1))
        let lines = try text(of: try files()[0]).split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasSuffix("one two three"))
    }

    func testNothingIsWrittenBeforeStart() throws {
        let recorder = FlightRecorder()
        recorder.record("ar", "too early", now: date(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testEveryStartMakesANewFileAndOnlyTheNewestAreKept() throws {
        for launch in 0..<(FlightRecorder.keptFileCount + 3) {
            let recorder = FlightRecorder()
            recorder.start(in: directory, now: date(Double(launch) * 60))
            recorder.record("app", "launch \(launch)", now: date(Double(launch) * 60 + 1))
        }
        let names = try files()
        XCTAssertEqual(names.count, FlightRecorder.keptFileCount)
        XCTAssertTrue(try text(of: try XCTUnwrap(names.last)).contains("launch \(FlightRecorder.keptFileCount + 2)"))
        XCTAssertFalse(try names.contains { try text(of: $0).contains("launch 0\n") })
    }

    /// Audit APP-8: at the limit the launch went on with no record at all (a launch can last days). A second file
    /// takes over once; after it, nothing more.
    func testAFileAtTheLimitGoesOnInASecondFileThenStops() throws {
        let recorder = FlightRecorder(maximumFileBytes: 300)
        recorder.start(in: directory, now: date(0))
        for index in 0..<50 {
            recorder.record("ar", "line number \(index)", now: date(Double(index)))
        }
        let names = try files()
        XCTAssertEqual(names.count, 2)
        let first = try text(of: names[0])
        XCTAssertLessThan(first.utf8.count, 300 + 200)
        XCTAssertTrue(first.hasSuffix("| recorder | file is full, this launch goes on in the next file\n"), first)
        let second = try text(of: names[1])
        XCTAssertTrue(second.contains("line number"), second)
        XCTAssertTrue(second.hasSuffix("| recorder | file is full, nothing more is recorded in this launch\n"), second)
        XCTAssertEqual(recorder.currentFileURL?.lastPathComponent, names[1])
    }

    /// Audit APP-7: with the iPad's clock set back, eight files of later names than this launch's made the recorder
    /// remove the file it had just opened.
    func testTheFileJustOpenedIsKeptWhenOlderLaunchesHaveLaterNames() throws {
        for launch in 0..<FlightRecorder.keptFileCount {
            let recorder = FlightRecorder()
            recorder.start(in: directory, now: date(Double(launch + 1000) * 60))
        }
        let recorder = FlightRecorder()
        recorder.start(in: directory, now: date(0))
        recorder.record("app", "after the clock went back", now: date(1))
        let current = try XCTUnwrap(recorder.currentFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        XCTAssertTrue(try text(of: current.lastPathComponent).contains("after the clock went back"))
        XCTAssertEqual(try files().count, FlightRecorder.keptFileCount)
    }

    func testOtherFilesInTheDirectoryAreLeftAlone() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        for launch in 0..<(FlightRecorder.keptFileCount + 2) {
            FlightRecorder().start(in: directory, now: date(Double(launch) * 60))
        }
        XCTAssertTrue(try files().contains("notes.txt"))
    }

    func testRecordingFromManyThreadsLosesNothing() throws {
        let recorder = FlightRecorder()
        recorder.start(in: directory, now: date(0))
        let time = date(1)
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            recorder.record("ar", "message \(index)", now: time)
        }
        let lines = try text(of: try files()[0]).split(separator: "\n")
        XCTAssertEqual(lines.count, 200)
        XCTAssertEqual(Set(lines).count, 200)
    }

    /// Review of task 93, F5: the count of lost lines was cleared before the write that reported it, so a failure of
    /// that write too made "1 lines were lost" out of two.
    func testLostLinesAreCountedUntilAWriteReportsThem() throws {
        let recorder = FlightRecorder()
        recorder.start(in: directory, now: date(0))
        recorder.failNextWritesForTesting(2)
        recorder.record("app", "first", now: date(1))
        recorder.record("app", "second", now: date(2))
        recorder.record("app", "third", now: date(3))
        let content = try text(of: try files()[0])
        XCTAssertTrue(content.contains("| recorder | 2 lines were lost, a write failed"), content)
        XCTAssertTrue(content.contains("| app | third"), content)
    }
}
