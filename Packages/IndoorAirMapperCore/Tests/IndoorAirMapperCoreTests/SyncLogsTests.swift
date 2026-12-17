import XCTest
@testable import IndoorAirMapperCore

/// Task 87: the app's own logs go to the lab. A closed file goes once, whole; the live one goes in
/// pieces, when it has grown by 64 KB or when the session ends.
final class SyncLogsTests: XCTestCase {
    private func logFile(_ name: String, bytes: Int64, live: Bool) -> SyncLogFile {
        SyncLogFile(name: name, url: URL(fileURLWithPath: "/logs/" + name), bytes: bytes, startedAt: SyncTestFixtures.day, isLive: live)
    }

    func testAClosedFileGoesOnceWhole() {
        var record = LogSendRecord()
        let closed = logFile("flight-A.log", bytes: 5000, live: false)
        let sends = SyncLogs.plan([closed], record: record, deviceID: "D", endOfSession: false)
        XCTAssertEqual(sends.count, 1)
        XCTAssertEqual(sends.first?.start, 0)
        XCTAssertEqual(sends.first?.end, 5000)
        XCTAssertEqual(sends.first?.labKeyPath, "devices/D/logs/flight-A.log")
        record.recordSent(sends[0])
        XCTAssertTrue(SyncLogs.plan([closed], record: record, deviceID: "D", endOfSession: true).isEmpty, "never again")
    }

    func testTheLiveFileGoesWhenItHasGrownBy64KB() {
        var record = LogSendRecord()
        let small = logFile("flight-B.log", bytes: 65_535, live: true)
        XCTAssertTrue(SyncLogs.plan([small], record: record, deviceID: "D", endOfSession: false).isEmpty, "not yet")
        let grown = logFile("flight-B.log", bytes: 65_536, live: true)
        let first = SyncLogs.plan([grown], record: record, deviceID: "D", endOfSession: false)
        XCTAssertEqual(first.map(\.labKeyPath), ["devices/D/logs/flight-B.0-65536.log"])
        record.recordSent(first[0])
        let more = logFile("flight-B.log", bytes: 70_000, live: true)
        XCTAssertTrue(SyncLogs.plan([more], record: record, deviceID: "D", endOfSession: false).isEmpty, "4 KB more is not enough")
        let ended = SyncLogs.plan([more], record: record, deviceID: "D", endOfSession: true)
        XCTAssertEqual(ended.map(\.labKeyPath), ["devices/D/logs/flight-B.65536-70000.log"], "the end of the session sends the rest")
        XCTAssertEqual(ended.first?.start, 65_536)
        record.recordSent(ended[0])
        XCTAssertTrue(SyncLogs.plan([more], record: record, deviceID: "D", endOfSession: true).isEmpty, "nothing new")
        // The next launch: the file is closed now and goes once, whole.
        let closed = logFile("flight-B.log", bytes: 70_100, live: false)
        XCTAssertEqual(SyncLogs.plan([closed], record: record, deviceID: "D", endOfSession: false).map(\.labKeyPath), ["devices/D/logs/flight-B.log"])
    }

    /// A damaged record with a sent count below zero stopped the app when the piece was read (a
    /// negative place in the file is a trap). It now means nothing sent yet, so the piece starts at 0.
    func testADamagedNegativeSentCountStillSendsFromTheStart() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("logs-damaged")
        let url = directory.appendingPathComponent("flight-Z.log")
        try Data("launch version=1.0 build=105\nline two\n".utf8).write(to: url)
        let damaged = Data("""
        {"files":{"flight-Z.log":{"sentBytes":-5,"closedSent":false}}}
        """.utf8)
        try damaged.write(to: directory.appendingPathComponent(LogSendRecord.fileName))
        let record = LogSendRecord.load(fromDirectory: directory)
        let file = SyncLogFile(name: "flight-Z.log", url: url, bytes: 38, startedAt: SyncTestFixtures.day, isLive: true)
        let sends = SyncLogs.plan([file], record: record, deviceID: "D", endOfSession: true)
        XCTAssertEqual(sends.map(\.labKeyPath), ["devices/D/logs/flight-Z.0-38.log"])
        XCTAssertEqual(try SyncLogs.bytes(of: sends[0]).count, 38)
    }

    func testAnEmptyFileWaits() {
        XCTAssertTrue(SyncLogs.plan([logFile("flight-C.log", bytes: 0, live: false)], record: LogSendRecord(), deviceID: "D", endOfSession: true).isEmpty)
    }

    func testTheRecordForgetsFilesThatAreGone() {
        var record = LogSendRecord()
        record.recordSent(SyncLogSend(file: logFile("flight-old.log", bytes: 10, live: false), start: 0, end: 10, labKeyPath: "x"))
        record.recordSent(SyncLogSend(file: logFile("flight-new.log", bytes: 10, live: false), start: 0, end: 10, labKeyPath: "y"))
        record.keepOnly(names: ["flight-new.log"])
        XCTAssertEqual(Set(record.files.keys), ["flight-new.log"])
    }

    func testTheRecordIsKeptOnDisk() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("logs-record")
        var record = LogSendRecord()
        record.recordSent(SyncLogSend(file: logFile("flight-A.log", bytes: 10, live: true), start: 0, end: 10, labKeyPath: "x"))
        try record.save(toDirectory: directory)
        XCTAssertEqual(LogSendRecord.load(fromDirectory: directory), record)
        XCTAssertEqual(LogSendRecord.load(fromDirectory: directory.appendingPathComponent("none")), LogSendRecord())
    }

    // Task 139 (store recheck, pass 02): a log was marked sent before its AppLogs row went, so a row the lab refused (or
    // a run that stopped right there) was never tried again. The row is owed in the record until it goes.

    private func owed(_ path: String, sentAt: TimeInterval = 0) -> LogSendRecord.OwedRow {
        LogSendRecord.OwedRow(file: "flight-A.log", filePath: path, startedAt: SyncTestFixtures.day, bytes: 10, warnings: 2, appBuild: "104",
                              sentAt: Date(timeIntervalSince1970: sentAt))
    }

    func testARowIsOwedUntilItWent() {
        var record = LogSendRecord()
        XCTAssertTrue(record.rowsOwed.isEmpty)
        record.owe(owed("devices/D/logs/flight-A.log"))
        record.owe(owed("devices/D/logs/flight-A.log"))
        XCTAssertEqual(record.rowsOwed.map(\.filePath), ["devices/D/logs/flight-A.log"], "one row per piece")
        record.owe(owed("devices/D/logs/flight-B.0-65536.log", sentAt: 5))
        XCTAssertEqual(record.rowsOwed.count, 2)
        record.rowWent(forPath: "devices/D/logs/flight-A.log")
        XCTAssertEqual(record.rowsOwed.map(\.filePath), ["devices/D/logs/flight-B.0-65536.log"])
    }

    func testTheOwedRowIsTheRowThatWouldHaveGone() {
        let row = owed("devices/D/logs/flight-A.log").row(deviceID: "D")
        XCTAssertEqual(row, SyncRows.appLogRow(deviceID: "D", file: "flight-A.log", filePath: "devices/D/logs/flight-A.log", startedAt: SyncTestFixtures.day,
                                               bytes: 10, warnings: 2, appBuild: "104", sentAt: Date(timeIntervalSince1970: 0)))
    }

    /// The flight recorder removes old files; a row owed for one still goes, since the lab holds the file.
    func testAnOwedRowOutlivesItsFile() {
        var record = LogSendRecord()
        record.recordSent(SyncLogSend(file: logFile("flight-A.log", bytes: 10, live: false), start: 0, end: 10, labKeyPath: "devices/D/logs/flight-A.log"))
        record.owe(owed("devices/D/logs/flight-A.log"))
        record.keepOnly(names: [])
        XCTAssertTrue(record.files.isEmpty)
        XCTAssertEqual(record.rowsOwed.count, 1)
    }

    // Review 1 of task 139, I1: a lab outage never lets a row go. Only an answer that says something about the row counts
    // (a 4xx other than 408 and 429), at most once per run, and a row goes only after 5 such refusals spread over at
    // least 24 hours.

    private let hour: TimeInterval = 3600

    func testOnlyARefusalAboutTheRowCounts() {
        for status in [400, 404, 409, 413, 422] {
            XCTAssertTrue(LogSendRecord.countsAsRowRefusal(LabKeyError.refused(status: status, message: "")), "\(status)")
        }
        for status in [408, 429, 500, 502, 503, 504, 302] {
            XCTAssertFalse(LogSendRecord.countsAsRowRefusal(LabKeyError.refused(status: status, message: "")), "\(status)")
        }
        XCTAssertFalse(LogSendRecord.countsAsRowRefusal(LabKeyError.noAnswer("timed out")))
        XCTAssertFalse(LogSendRecord.countsAsRowRefusal(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertFalse(LogSendRecord.countsAsRowRefusal(LabKeyError.setAside(status: 403)))
    }

    func testAnOutageKeepsTheRow() {
        var record = LogSendRecord()
        record.owe(owed("p"))
        // A 503 from the lab's proxy in a run every few minutes for three days.
        for run in 0..<200 {
            let letGo = record.rowRefused(forPath: "p", error: LabKeyError.refused(status: 503, message: "Service Unavailable"),
                                          at: Date(timeIntervalSince1970: Double(run) * 20 * 60), run: UUID())
            XCTAssertFalse(letGo)
        }
        XCTAssertEqual(record.rowsOwed.count, 1)
        XCTAssertEqual(record.rowsOwed.first?.refusals, 0)
    }

    func testARefusalCountsOncePerRun() {
        var record = LogSendRecord()
        record.owe(owed("p"))
        let run = UUID()
        let bad = LabKeyError.refused(status: 400, message: "bad column")
        record.rowRefused(forPath: "p", error: bad, at: Date(timeIntervalSince1970: 0), run: run)
        record.rowRefused(forPath: "p", error: bad, at: Date(timeIntervalSince1970: 10), run: run)
        XCTAssertEqual(record.rowsOwed.first?.refusals, 1)
    }

    func testFiveRefusalsInAnHourKeepTheRow() {
        var record = LogSendRecord()
        record.owe(owed("p"))
        let bad = LabKeyError.refused(status: 400, message: "bad column")
        for run in 0..<10 {
            XCTAssertFalse(record.rowRefused(forPath: "p", error: bad, at: Date(timeIntervalSince1970: Double(run) * 6 * 60), run: UUID()))
        }
        XCTAssertEqual(record.rowsOwed.count, 1, "ten refusals within an hour")
        XCTAssertEqual(LogSendRecord.refusalsBeforeLettingGo, 5)
        XCTAssertEqual(LogSendRecord.lettingGoAfter, 24 * hour)
    }

    func testFiveRefusalsOverADayLetTheRowGo() {
        var record = LogSendRecord()
        record.owe(owed("p"))
        record.owe(owed("q"))
        let bad = LabKeyError.refused(status: 400, message: "bad column")
        for (index, hours) in [0.0, 6, 12, 18].enumerated() {
            XCTAssertFalse(record.rowRefused(forPath: "p", error: bad, at: Date(timeIntervalSince1970: hours * hour), run: UUID()), "refusal \(index + 1)")
        }
        XCTAssertFalse(record.rowRefused(forPath: "p", error: bad, at: Date(timeIntervalSince1970: 23 * hour), run: UUID()), "five, but within a day")
        XCTAssertTrue(record.rowRefused(forPath: "p", error: bad, at: Date(timeIntervalSince1970: 24 * hour), run: UUID()), "a day after the first")
        XCTAssertEqual(record.rowsOwed.map(\.filePath), ["q"], "only that row goes")
    }

    /// Review 1 of task 139, M1: AppLogs is keyed by filePath (one row per piece), so a row the lab already holds (its
    /// answer was lost) answers as there once the lab's list is keyed on it.
    func testAppLogsAreKeyedByTheirFilePath() throws {
        XCTAssertEqual(SyncRows.keyColumn(of: .appLogs), "filePath")
        let row = owed("devices/D/logs/flight-A.log").row(deviceID: "D")
        XCTAssertEqual(SyncRows.uniqueByKey([row, row], list: .appLogs).count, 1)
        let duplicate = Data("duplicate key value violates unique constraint".utf8)
        XCTAssertEqual(try LabKeyClient.insertAnswer(status: 400, body: duplicate, list: .appLogs), .alreadyThere)
    }

    func testOwedRowsAreKeptOnDiskAndAnOlderRecordStillReads() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("logs-owed")
        var record = LogSendRecord()
        record.owe(owed("devices/D/logs/flight-A.log"))
        record.rowRefused(forPath: "devices/D/logs/flight-A.log", error: LabKeyError.refused(status: 400, message: ""),
                          at: Date(timeIntervalSince1970: 0), run: UUID())
        try record.save(toDirectory: directory)
        XCTAssertEqual(LogSendRecord.load(fromDirectory: directory), record)
        // A record written before task 139 has no owed rows.
        let older = #"{"files":{"flight-A.log":{"sentBytes":10,"closedSent":true}}}"#
        try Data(older.utf8).write(to: directory.appendingPathComponent(LogSendRecord.fileName))
        let read = LogSendRecord.load(fromDirectory: directory)
        XCTAssertEqual(read.files["flight-A.log"]?.closedSent, true)
        XCTAssertTrue(read.rowsOwed.isEmpty)
    }

    func testTheFilesOfBothFolders() throws {
        let flight = try SyncTestFixtures.temporaryDirectory("flight")
        let selftest = try SyncTestFixtures.temporaryDirectory("selftest")
        try Data("a\n".utf8).write(to: flight.appendingPathComponent("flight-2026-10-22T101500-000-0500.log"))
        try Data("b\n".utf8).write(to: flight.appendingPathComponent("flight-2026-10-22T111500-000-0500.log"))
        try Data("other".utf8).write(to: flight.appendingPathComponent("notes.txt"))
        try Data("other".utf8).write(to: flight.appendingPathComponent("log-send-record.json"))
        try Data("c\n".utf8).write(to: selftest.appendingPathComponent("hvac-2026-10-21T10-00-00Z.log"))
        try Data("hidden".utf8).write(to: selftest.appendingPathComponent(".hidden.log"))
        let files = SyncLogs.files(flightDirectory: flight, selftestDirectory: selftest, liveNames: ["flight-2026-10-22T111500-000-0500.log"])
        XCTAssertEqual(files.map(\.name), ["flight-2026-10-22T101500-000-0500.log", "flight-2026-10-22T111500-000-0500.log", "hvac-2026-10-21T10-00-00Z.log"])
        XCTAssertEqual(files.map(\.isLive), [false, true, false])
        XCTAssertEqual(files.map(\.bytes), [2, 2, 2])
        XCTAssertTrue(SyncLogs.files(flightDirectory: flight.appendingPathComponent("none"), selftestDirectory: selftest.appendingPathComponent("none"), liveNames: []).isEmpty)
    }

    func testWarningsCountTheLinesThatSayWarningErrorOrFailed() {
        let text = """
        2026 | app | launch version=0.2.0 build=71 device=iPad16,3 os=26.0
        2026 | sync | WARNING the list refused
        2026 | scan | save failed
        2026 | ar | an error and a WARNING on one line
        2026 | app | all fine
        """
        XCTAssertEqual(SyncLogs.warningCount(in: Data(text.utf8)), 3)
        XCTAssertEqual(SyncLogs.appBuild(in: Data(text.utf8)), "71")
        XCTAssertNil(SyncLogs.appBuild(in: Data("SELFTEST start mode=hvac\n".utf8)))
    }

    /// Review 1 of task 127, I3: the launch line also names the release a dev copy belongs to (`releaseBuild=`); the lab
    /// still gets the bundle's own build.
    func testTheLabGetsTheBundlesOwnBuildBesideTheReleaseItBelongsTo() {
        let dev = "2026 | app | launch version=0.1.0 build=1 releaseBuild=102 device=iPad16,3 os=26.5\n"
        XCTAssertEqual(SyncLogs.appBuild(in: Data(dev.utf8)), "1")
        let release = "2026 | app | launch version=0.2.0 build=103 releaseBuild=103 device=iPad16,3 os=26.5\n"
        XCTAssertEqual(SyncLogs.appBuild(in: Data(release.utf8)), "103")
    }

    func testThePieceOfALiveFileIsReadFromItsBytes() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("piece")
        let url = directory.appendingPathComponent("flight-D.log")
        try Data("0123456789".utf8).write(to: url)
        let file = SyncLogFile(name: "flight-D.log", url: url, bytes: 10, startedAt: SyncTestFixtures.day, isLive: true)
        let send = SyncLogSend(file: file, start: 4, end: 8, labKeyPath: "x")
        XCTAssertEqual(try SyncLogs.bytes(of: send), Data("4567".utf8))
    }

    func testLogsAreTheirOwnKind() {
        XCTAssertEqual(SyncFileKind.log.folder, "logs")
        XCTAssertNil(SyncFileKind.log.pictureKind)
    }
}

/// Task 87: what a run did, per list and per kind of file, for the flight recorder, the status line
/// and the check against the lab (`-syncTestAgainstLab`).
final class SyncRunReportTests: XCTestCase {
    func testTheCheckLinesNameEveryListAndKind() {
        var report = SyncRunReport()
        report.record(.devices, .success(.created))
        report.record(.pictures, .success(.created))
        report.record(.pictures, .success(.alreadyThere))
        report.record(.pictures, .success(.created))
        report.record(.roomVersions, .failure(LabKeyError.refused(status: 400, message: "Column 'x' is unknown")))
        report.record(.roomFile, .success(.created))
        report.record(.roomFile, .success(.created))
        let lines = report.checkLines
        XCTAssertTrue(lines.contains("SYNC CHECK list=Devices status=created count=1"), "\(lines)")
        XCTAssertTrue(lines.contains("SYNC CHECK list=Pictures status=created count=2"))
        XCTAssertTrue(lines.contains("SYNC CHECK list=Pictures status=alreadyThere count=1"))
        XCTAssertTrue(lines.contains("SYNC CHECK list=RoomVersions status=refused count=1 code=400 message=Column 'x' is unknown"))
        XCTAssertTrue(lines.contains("SYNC CHECK list=AppLogs status=none"))
        XCTAssertTrue(lines.contains("SYNC CHECK kind=room status=created count=2"))
        XCTAssertTrue(lines.contains("SYNC CHECK kind=logs status=none"))
        XCTAssertEqual(lines.filter { $0.contains("list=") }.count, SyncList.allCases.count + 1, "Pictures has two lines")
        XCTAssertTrue(report.anyRefused)
        XCTAssertEqual(report.refusedLists, [.roomVersions])
    }

    func testAKeyNotAcceptedAndNoAnswer() {
        var report = SyncRunReport()
        report.record(.devices, .failure(LabKeyError.keyNotAccepted(status: 401)))
        report.record(.photo, .failure(LabKeyError.noAnswer("offline")))
        XCTAssertTrue(report.checkLines.contains("SYNC CHECK list=Devices status=keyNotAccepted count=1 code=401"))
        XCTAssertTrue(report.checkLines.contains("SYNC CHECK kind=photos status=noAnswer count=1"))
        XCTAssertTrue(report.anyRefused, "a refused key is a refusal of the lab")
        var quiet = SyncRunReport()
        quiet.record(.photo, .failure(LabKeyError.noAnswer("offline")))
        XCTAssertFalse(quiet.anyRefused, "no answer is the link, not the lab")
    }

    /// Task 150: a 403 the client gives to the key counts as the key refused only when the lab took nothing in the run.
    /// A run where anything went (a row, a file, a duplicate the lab already holds) had its key accepted, so such a 403
    /// there is the key's role, a refusal of the lab like any other. A 401 is always the key (below).
    func testA403IsTheKeyOnlyWhenTheLabTookNothing() {
        var refused = SyncRunReport()
        XCTAssertFalse(refused.keyRefused, "nothing yet")
        refused.record(.devices, .failure(LabKeyError.keyNotAccepted(status: 401)))
        XCTAssertTrue(refused.keyRefused)
        refused.record(.photo, .failure(LabKeyError.noAnswer("offline")))
        XCTAssertTrue(refused.keyRefused)

        var forbidden = SyncRunReport()
        forbidden.record(.photo, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertTrue(forbidden.keyRefused, "a 403 the client gave to the key")

        var tookARow = SyncRunReport()
        tookARow.record(.devices, .success(.created))
        tookARow.record(.photo, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertFalse(tookARow.keyRefused, "the key got a row in")
        XCTAssertTrue(tookARow.anyRefused)

        var alreadyThere = SyncRunReport()
        alreadyThere.record(.roomVersions, .failure(LabKeyError.keyNotAccepted(status: 403)))
        alreadyThere.record(.photo, .success(.alreadyThere))
        XCTAssertFalse(alreadyThere.keyRefused, "a duplicate the lab confirmed means the key was accepted")

        var otherRefusal = SyncRunReport()
        otherRefusal.record(.pictures, .failure(LabKeyError.refused(status: 400, message: "Column 'kind' is required")))
        XCTAssertFalse(otherRefusal.keyRefused, "the lab took the key and refused the rows")
        var waits = SyncRunReport()
        waits.record(.photo, .failure(LabKeyError.setAside(status: 403)))
        XCTAssertFalse(waits.keyRefused, "a file set aside waits; the end of the run decides")
    }

    /// A key that may add but not replace (the second review's `submitter`): the first run took the rows, and the
    /// project's file the lab already holds is refused with a 403 on every retry, where nothing else is left to take.
    /// The lab took this key in an earlier run, so that 403 is the key's role and the status stays "the lab didn't take
    /// the last send" (SettingsUITests on 2026-12-13 caught it saying the connection was away). A 401 is still the key.
    func testA403OnARetryIsTheRoleWhenTheLabTookTheKeyBefore() {
        var retry = SyncRunReport()
        retry.record(.photo, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertTrue(retry.keyRefused(stoppedBy: nil), "on its own a 403 with nothing taken looks like the key")
        XCTAssertFalse(retry.keyRefused(stoppedBy: nil, labTookBefore: true), "the lab took this key in an earlier run")
        XCTAssertFalse(retry.keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 403), labTookBefore: true))
        XCTAssertTrue(retry.keyRefused(stoppedBy: nil, labTookBefore: false), "a key the lab never took")

        var revoked = SyncRunReport()
        revoked.record(.photo, .failure(LabKeyError.keyNotAccepted(status: 401)))
        XCTAssertTrue(revoked.keyRefused(stoppedBy: nil, labTookBefore: true), "a 401 is the key, whatever went before")
        XCTAssertTrue(SyncRunReport().keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 401), labTookBefore: true))

        // Review: only a refused file is excused. Rows refused, or a run stopped before any file was refused (the token
        // refused), is still the key on an iPad that sent before.
        var rows = SyncRunReport()
        rows.record(.devices, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertTrue(rows.keyRefused(stoppedBy: nil, labTookBefore: true), "rows refused are the key")
        XCTAssertTrue(SyncRunReport().keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 403), labTookBefore: true),
                      "the token refused before any file")
        var endOfRun = SyncRunReport()
        endOfRun.record(.photo, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertFalse(endOfRun.keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 403), labTookBefore: true),
                       "the end of a run that only had the held file left")
        var tookSomething = SyncRunReport()
        tookSomething.record(.devices, .success(.created))
        tookSomething.record(.roomVersions, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertFalse(tookSomething.keyRefused(stoppedBy: nil, labTookBefore: true), "as in one run: the key was taken")
    }

    /// Task 150, independent review: a 401 is the key, even after a row and a file went in the same run (the key was
    /// revoked mid-run). A 403 after work went stays the narrower refusal of the lab.
    func testA401IsTheKeyEvenAfterWorkWentInTheSameRun() {
        var revoked = SyncRunReport()
        revoked.record(.devices, .success(.created))
        revoked.record(.photo, .success(.alreadyThere))
        revoked.record(.roomVersions, .failure(LabKeyError.keyNotAccepted(status: 401)))
        XCTAssertTrue(revoked.keyRefused, "a 401 after work went")

        var role = SyncRunReport()
        role.record(.devices, .success(.created))
        role.record(.roomVersions, .failure(LabKeyError.keyNotAccepted(status: 403)))
        XCTAssertFalse(role.keyRefused, "a 403 after work went is the key's role")
    }

    /// Task 150: an error that stopped the run without being written down (the end of the run throws a 403 when every
    /// PUT of the run was set aside) follows the same rule.
    func testAnErrorThatStoppedTheRunFollowsTheSameRule() {
        let nothing = SyncRunReport()
        XCTAssertTrue(nothing.keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 403)), "nothing taken, the end of the run")
        XCTAssertTrue(nothing.keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 401)))
        XCTAssertFalse(nothing.keyRefused(stoppedBy: LabKeyError.noAnswer("offline")))
        XCTAssertFalse(nothing.keyRefused(stoppedBy: nil))
        var took = SyncRunReport()
        took.record(.devices, .success(.created))
        XCTAssertFalse(took.keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 403)), "work went, so a 403 is the role")
        XCTAssertTrue(took.keyRefused(stoppedBy: LabKeyError.keyNotAccepted(status: 401)), "a 401 is the key")
        XCTAssertFalse(took.keyRefused(stoppedBy: LabKeyError.refused(status: 401, message: "invalid security context")),
                       "a stale token is not the key")
    }

    func testTheFlightRecorderLineNamesTheListTheStatusAndWhatTheServerSaid() {
        XCTAssertEqual(SyncRunReport.refusalLine(list: .pictures, error: LabKeyError.refused(status: 400, message: "Column 'kind' is required")),
                       "list refused list=Pictures status=400 message=Column 'kind' is required")
        XCTAssertEqual(SyncRunReport.refusalLine(list: .devices, error: LabKeyError.keyNotAccepted(status: 401)),
                       "list refused list=Devices status=401 message=the key was not accepted")
    }
}
