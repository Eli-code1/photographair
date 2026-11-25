import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88 (code audit SYNC-8): one file the lab kept refusing (a 400, 409, 413 or 507) stopped the walk at that file in
/// every run, so every newer room and project waited for good, and the file went up whole again every hour. Now a refused
/// file is set aside, the walk goes on, and that one file waits longer after each refusal.
final class SyncRefusedFilesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testARefusedFileWaitsLongerEachTime() {
        var refused = SyncRefusedFiles()
        XCTAssertTrue(refused.triesAgain("a", now: start), "never refused")
        refused.refused("a", at: start)
        XCTAssertFalse(refused.triesAgain("a", now: start.addingTimeInterval(60)))
        XCTAssertTrue(refused.triesAgain("a", now: start.addingTimeInterval(SyncRefusedFiles.waitsSeconds[0])))
        refused.refused("a", at: start)
        XCTAssertFalse(refused.triesAgain("a", now: start.addingTimeInterval(SyncRefusedFiles.waitsSeconds[0])))
        XCTAssertTrue(refused.triesAgain("a", now: start.addingTimeInterval(SyncRefusedFiles.waitsSeconds[1])))
        for _ in 0..<10 { refused.refused("a", at: start) }
        XCTAssertTrue(refused.triesAgain("a", now: start.addingTimeInterval(SyncRefusedFiles.waitsSeconds.last!)), "never longer than a day")
        XCTAssertTrue(refused.triesAgain("b", now: start), "other files go on")
        refused.delivered("a")
        XCTAssertTrue(refused.triesAgain("a", now: start))
    }

    func testOnlyARefusalOfTheFileSetsItAside() {
        // Review B: only refusals about the file itself; a lab that is down or busy stops the walk as before.
        for status in [400, 409, 413, 415, 422] {
            XCTAssertTrue(SyncRefusedFiles.setsAside(LabKeyError.refused(status: status, message: "about the file")), "\(status)")
        }
        for status in [408, 429, 500, 502, 503, 504, 507] {
            XCTAssertFalse(SyncRefusedFiles.setsAside(LabKeyError.refused(status: status, message: "the lab")), "\(status) stops the walk")
        }
        XCTAssertFalse(SyncRefusedFiles.setsAside(LabKeyError.keyNotAccepted(status: 401)), "a refused key stops the run")
        XCTAssertFalse(SyncRefusedFiles.setsAside(URLError(.notConnectedToInternet)), "a lost link stops the run")
    }
}
