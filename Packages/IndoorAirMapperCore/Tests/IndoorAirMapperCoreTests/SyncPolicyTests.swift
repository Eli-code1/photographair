import XCTest
@testable import IndoorAirMapperCore

/// Task 81: when the iPad sends, how long it waits after a failure, how big a batch is, and what Settings says.
final class SyncPolicyTests: XCTestCase {
    private let ready = SyncConditions(hasKey: true, consented: true, paused: false, onWiFi: true, onCellular: false, cellularAllowed: false, lowDataMode: false, batteryFraction: 0.8, onPower: false)

    func testOnWiFiWithChargeItSends() {
        XCTAssertNil(SyncPolicy.hold(ready))
    }

    func testNoKeyPausedAndNoConnectionComeFirstInThatOrder() {
        var conditions = ready
        conditions.hasKey = false
        conditions.paused = true
        XCTAssertEqual(SyncPolicy.hold(conditions), .notSetUp)
        conditions.hasKey = true
        XCTAssertEqual(SyncPolicy.hold(conditions), .paused)
        conditions.paused = false
        conditions.onWiFi = false
        XCTAssertEqual(SyncPolicy.hold(conditions), .noConnection)
    }

    func testCellularOnlyWithTheSwitch() {
        var conditions = ready
        conditions.onWiFi = false
        conditions.onCellular = true
        XCTAssertEqual(SyncPolicy.hold(conditions), .wiFiOnly)
        conditions.cellularAllowed = true
        XCTAssertNil(SyncPolicy.hold(conditions))
    }

    func testLowDataModeIsRespected() {
        var conditions = ready
        conditions.lowDataMode = true
        XCTAssertEqual(SyncPolicy.hold(conditions), .lowDataMode)
    }

    func testUnderTwentyPercentWaitsForPower() {
        var conditions = ready
        conditions.batteryFraction = 0.19
        XCTAssertEqual(SyncPolicy.hold(conditions), .lowBattery)
        conditions.onPower = true
        XCTAssertNil(SyncPolicy.hold(conditions))
        conditions.onPower = false
        conditions.batteryFraction = 0.2
        XCTAssertNil(SyncPolicy.hold(conditions), "20 percent itself is enough")
        conditions.batteryFraction = -1
        XCTAssertNil(SyncPolicy.hold(conditions), "an unknown level (the simulator) does not hold")
    }

    func testTheRetryWaitsGrowAndStopAtAnHour() {
        XCTAssertEqual(SyncPolicy.retryWaitsSeconds, [60, 300, 900, 3600])
        XCTAssertEqual(SyncPolicy.retryWait(afterFailures: 1), 60)
        XCTAssertEqual(SyncPolicy.retryWait(afterFailures: 2), 300)
        XCTAssertEqual(SyncPolicy.retryWait(afterFailures: 3), 900)
        XCTAssertEqual(SyncPolicy.retryWait(afterFailures: 4), 3600)
        XCTAssertEqual(SyncPolicy.retryWait(afterFailures: 40), 3600, "no limit on tries, the wait stays an hour")
        XCTAssertEqual(SyncPolicy.retryWait(afterFailures: 0), 0)
    }

    private func file(_ name: String, bytes: Int64) -> SyncFile {
        SyncFile(kind: .scanPicture, localURL: URL(fileURLWithPath: "/tmp/" + name), relativePath: name, sha256: name, bytes: bytes, labKeyPath: "x/" + name, picture: nil)
    }

    func testBatchesHoldAtMost200FilesOr500MB() {
        let many = (0..<450).map { file("f\($0)", bytes: 10) }
        let batches = SyncPolicy.batches(many)
        XCTAssertEqual(batches.map(\.count), [200, 200, 50])
        XCTAssertEqual(batches.flatMap { $0 }, many, "the order is kept")

        let big = [file("a", bytes: 300_000_000), file("b", bytes: 300_000_000), file("c", bytes: 100_000_000), file("d", bytes: 600_000_000), file("e", bytes: 1)]
        let byBytes = SyncPolicy.batches(big)
        XCTAssertEqual(byBytes.map { $0.map(\.relativePath) }, [["a"], ["b", "c"], ["d"], ["e"]], "a file bigger than a batch still goes, alone")
        XCTAssertEqual(SyncPolicy.batches([]), [])
    }

    func testTheStatusLines() {
        XCTAssertEqual(SyncText.statusLine(.everythingSent), "Everything sent")
        XCTAssertEqual(SyncText.statusLine(.sending(filesLeft: 42)), "Sending, 42 files left")
        XCTAssertEqual(SyncText.statusLine(.sending(filesLeft: 1)), "Sending, 1 file left")
        XCTAssertEqual(SyncText.statusLine(.waitingForWiFi), "Waiting for Wi-Fi")
        XCTAssertEqual(SyncText.statusLine(.paused), "Paused")
        XCTAssertEqual(SyncText.statusLine(.notSetUp), "Sync is not set up in this build")
        XCTAssertEqual(SyncText.statusLine(.held(.noConnection, filesLeft: 3)), "Waiting for a connection, 3 files left")
        XCTAssertEqual(SyncText.statusLine(.held(.lowBattery, filesLeft: 3)), "Waiting for power, 3 files left")
        XCTAssertEqual(SyncText.statusLine(.held(.lowDataMode, filesLeft: 3)), "Waiting for Low Data Mode to end, 3 files left")
        XCTAssertEqual(SyncText.statusLine(.held(.wiFiOnly, filesLeft: 3)), "Waiting for Wi-Fi")
        XCTAssertEqual(SyncText.statusLine(.tryingAgain(filesLeft: 7)), "7 files left, trying again soon")
    }

    func testTheStatusFollowsTheHoldAndTheCount() {
        XCTAssertEqual(SyncStatus(hold: .notSetUp, filesLeft: 0, isSending: false, failedBefore: false), .notSetUp)
        XCTAssertEqual(SyncStatus(hold: .paused, filesLeft: 9, isSending: false, failedBefore: false), .paused)
        XCTAssertEqual(SyncStatus(hold: .wiFiOnly, filesLeft: 0, isSending: false, failedBefore: false), .everythingSent, "nothing to send: no waiting")
        XCTAssertEqual(SyncStatus(hold: .wiFiOnly, filesLeft: 4, isSending: false, failedBefore: false), .waitingForWiFi)
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 4, isSending: false, failedBefore: false), .held(.noConnection, filesLeft: 4))
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: true, failedBefore: false), .sending(filesLeft: 4))
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: false, failedBefore: true), .tryingAgain(filesLeft: 4))
        // Task 99 (audit TEST-6): a run that stopped before it counted the files (the key refused at the first
        // request, no connection) has 0 files left, and that never reads as "Everything sent".
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: true), .tryingAgain(filesLeft: 0))
        XCTAssertEqual(SyncText.statusLine(.tryingAgain(filesLeft: 0)), "The last send didn't finish, so the iPad will try again.")
        XCTAssertEqual(SyncText.statusLine(.tryingAgain(filesLeft: 7)), "7 files left, trying again soon")
        XCTAssertTrue(SyncText.allTexts.contains(SyncText.statusLine(.tryingAgain(filesLeft: 0))))
    }

    /// Review of task 99: until this launch has counted the files, 0 files left means nothing. On a first launch with no
    /// network the hold's own line shows, without a count, never "Everything sent".
    func testAFirstLaunchWithNoNetworkWaitsForAConnection() {
        let status = SyncStatus(hold: .noConnection, filesLeft: 0, isSending: false, failedBefore: false, counted: false)
        XCTAssertEqual(status, .heldUncounted(.noConnection))
        XCTAssertEqual(SyncText.statusLine(status), "Waiting for a connection")
        XCTAssertEqual(SyncText.look(of: status), .waiting)
        XCTAssertEqual(SyncText.statusLine(.heldUncounted(.lowBattery)), "Waiting for power")
        XCTAssertEqual(SyncText.statusLine(.heldUncounted(.lowDataMode)), "Waiting for Low Data Mode to end")
        XCTAssertEqual(SyncText.statusLine(.heldUncounted(.cameraScreen)), "Waiting for the camera to close")
        XCTAssertEqual(SyncStatus(hold: .wiFiOnly, filesLeft: 0, isSending: false, failedBefore: false, counted: false), .waitingForWiFi)
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 0, isSending: false, failedBefore: false, counted: true), .everythingSent,
                       "counted and nothing left: everything is sent, whatever the hold")
        XCTAssertTrue(SyncText.allTexts.contains("Waiting for a connection"))
    }

    /// Review of task 99: under a hold the hold's line comes first, also after a run that stopped (it names what the
    /// person can change). Without a hold the stopped line shows.
    func testUnderAHoldTheHoldsLineComesFirstAfterARunThatStopped() {
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 0, isSending: false, failedBefore: true), .heldUncounted(.noConnection))
        XCTAssertEqual(SyncStatus(hold: .wiFiOnly, filesLeft: 0, isSending: false, failedBefore: true), .waitingForWiFi)
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 3, isSending: false, failedBefore: true), .held(.noConnection, filesLeft: 3))
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: true, counted: false), .tryingAgain(filesLeft: 0))
    }

    /// Review of task 99: a relaunch after a run that stopped. The run's work left is saved; until this launch has
    /// counted, the status says the last send didn't finish (or the hold's line under a hold).
    func testARelaunchAfterARunThatStoppedSaysSoUntilItCounts() {
        let stopped = SyncBackgroundSchedule.workLeft(filesLeft: 0, failed: true, rowsRefused: false, logsDone: false)
        XCTAssertTrue(SyncStatus.lastRunStopped(savedAtLaunch: stopped, counted: false))
        XCTAssertFalse(SyncStatus.lastRunStopped(savedAtLaunch: stopped, counted: true), "once counted, this launch knows")
        XCTAssertFalse(SyncStatus.lastRunStopped(savedAtLaunch: .nothing, counted: false), "the last run finished")
        let failedBefore = SyncStatus.lastRunStopped(savedAtLaunch: stopped, counted: false)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: failedBefore, counted: false), .tryingAgain(filesLeft: 0))
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 0, isSending: false, failedBefore: failedBefore, counted: false), .heldUncounted(.noConnection))
    }

    /// Second review of task 99 (M4): without a hold, until this run has counted the files, the line never says
    /// "Everything sent" (a save waits a few seconds for its run) or "Sending, 0 files left" (a run before its count).
    func testWithoutAHoldNothingCountedReadsSendingWithoutACount() {
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: false, counted: false), .sendingUncounted)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: true, failedBefore: false, counted: false), .sendingUncounted)
        XCTAssertEqual(SyncText.statusLine(.sendingUncounted), "Sending")
        XCTAssertEqual(SyncText.look(of: .sendingUncounted), .sending)
        XCTAssertTrue(SyncText.allTexts.contains("Sending"))
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: true, failedBefore: false, counted: true), .sending(filesLeft: 4), "counted: the count shows")
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: false, counted: true), .everythingSent)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: true, counted: false), .tryingAgain(filesLeft: 0), "a stopped run says so")
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: true, lastRefused: true, counted: false), .labRefused)
    }

    /// Task 87: the lab refused the last send. The line says so until a send goes through.
    func testARefusedSendShowsItsOwnLine() {
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: false, failedBefore: true, lastRefused: true), .labRefused)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: true, lastRefused: true), .labRefused, "rows can be refused when every file is in")
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: true, failedBefore: true, lastRefused: true), .sending(filesLeft: 4))
        XCTAssertEqual(SyncStatus(hold: .paused, filesLeft: 4, isSending: false, failedBefore: true, lastRefused: true), .paused)
        XCTAssertEqual(SyncStatus(hold: .wiFiOnly, filesLeft: 0, isSending: false, failedBefore: true, lastRefused: true), .labRefused)
        XCTAssertEqual(SyncText.statusLine(.labRefused), "The lab didn't take the last send, so the iPad will try again.")
    }

    /// Task 150: LabKey refused the key itself (401, or a 403 the client calls the key's). The line says the connection
    /// is away for now, never the status or the server's words, and the rest of the app goes on. It wins over the lab's
    /// other refusals, never over a hold that names what the person can change, and it goes once a run gets through.
    func testARefusedKeyShowsTheConnectionIsAwayForNow() {
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: false, failedBefore: true, keyRefused: true), .labKeyUnavailable)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true), .labKeyUnavailable)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true, counted: false), .labKeyUnavailable,
                       "refused at the first request, before the files were counted")
        XCTAssertEqual(SyncStatus(hold: .wiFiOnly, filesLeft: 0, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true), .labKeyUnavailable)
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 0, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true), .labKeyUnavailable)
        XCTAssertEqual(SyncStatus(hold: .noConnection, filesLeft: 3, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true), .held(.noConnection, filesLeft: 3))
        XCTAssertEqual(SyncStatus(hold: .paused, filesLeft: 4, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true), .paused)
        XCTAssertEqual(SyncStatus(hold: .noConsent, filesLeft: 4, isSending: false, failedBefore: true, lastRefused: true, keyRefused: true), .notSending)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 4, isSending: true, failedBefore: true, lastRefused: true, keyRefused: true), .sending(filesLeft: 4), "trying again")
        XCTAssertEqual(SyncText.statusLine(.labKeyUnavailable), "LabKey connection is temporarily unavailable.")
        // Recovery: the next run got through, so the refusal is gone and the usual lines come back.
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 0, isSending: false, failedBefore: false, keyRefused: false), .everythingSent)
        XCTAssertEqual(SyncStatus(hold: nil, filesLeft: 2, isSending: false, failedBefore: true, keyRefused: false), .tryingAgain(filesLeft: 2))
    }
}
