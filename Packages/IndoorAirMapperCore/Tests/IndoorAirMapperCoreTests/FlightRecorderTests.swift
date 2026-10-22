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

    func testAFileStopsGrowingAtTheLimitAndSaysSo() throws {
        let recorder = FlightRecorder(maximumFileBytes: 300)
        recorder.start(in: directory, now: date(0))
        for index in 0..<50 {
            recorder.record("ar", "line number \(index)", now: date(Double(index)))
        }
        let content = try text(of: try files()[0])
        XCTAssertLessThan(content.utf8.count, 300 + 200)
        XCTAssertTrue(content.hasSuffix("| recorder | file is full, nothing more is recorded in this launch\n"), content)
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
}
