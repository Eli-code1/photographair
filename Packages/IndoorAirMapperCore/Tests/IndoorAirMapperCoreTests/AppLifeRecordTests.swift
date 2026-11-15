import XCTest
@testable import IndoorAirMapperCore

/// The flight recorder tells what the app went through, at all times.
///
/// From the owner's iPad on 2026-09-29: the camera picture of the annotation screen was black
/// on the scans after the iPad had slept between two rooms. The recording could not show that
/// it had slept: the life of the app was recorded only while a room was active, and the only
/// hint was a frame 2197 s old after 2 h 14 min on the clock.
final class AppLifeRecordTests: XCTestCase {
    private let launchClock = Date(timeIntervalSince1970: 1_790_000_000)

    private func moment(uptime: TimeInterval, clockAfterLaunch: TimeInterval) -> AppLifeRecord.Moment {
        AppLifeRecord.Moment(uptime: uptime, clock: launchClock.addingTimeInterval(clockAfterLaunch))
    }

    private func record() -> AppLifeRecord {
        AppLifeRecord(launch: moment(uptime: 1000, clockAfterLaunch: 0))
    }

    func testTheGapBetweenTwoMomentsSaysWhetherTheIPadSlept() {
        // The uptime does not count while the iPad sleeps, the clock does.
        let before = moment(uptime: 1000, clockAfterLaunch: 0)
        let slept = AppLifeRecord.Gap(from: before, to: moment(uptime: 2778, clockAfterLaunch: 3660))
        XCTAssertEqual(slept.uptimeSeconds, 1778, accuracy: 0.001)
        XCTAssertEqual(slept.clockSeconds, 3660, accuracy: 0.001)
        XCTAssertTrue(slept.slept)

        let awake = AppLifeRecord.Gap(from: before, to: moment(uptime: 1065, clockAfterLaunch: 65))
        XCTAssertFalse(awake.slept)
    }

    func testAGapOfSixtySecondsOrLessIsNoSleep() {
        let before = moment(uptime: 1000, clockAfterLaunch: 0)
        XCTAssertFalse(AppLifeRecord.Gap(from: before, to: moment(uptime: 1010, clockAfterLaunch: 70)).slept)
        XCTAssertTrue(AppLifeRecord.Gap(from: before, to: moment(uptime: 1010, clockAfterLaunch: 70.5)).slept)
    }

    func testTheFirstScanOfALaunchIsMeasuredFromTheLaunch() {
        let line = record().scanStartLine(at: moment(uptime: 1100, clockAfterLaunch: 100))
        XCTAssertTrue(line.contains("since the launch"), line)
        XCTAssertTrue(line.contains("uptime=100.0s"), line)
        XCTAssertTrue(line.contains("clock=100.0s"), line)
        XCTAssertTrue(line.contains("slept=false"), line)
    }

    func testALaterScanIsMeasuredFromTheLastEndOfARoom() {
        var life = record()
        life.roomEnded(at: moment(uptime: 1200, clockAfterLaunch: 200))
        // The owner's second scan: 2 h 14 min on the clock, 2197 s of uptime.
        let line = life.scanStartLine(at: moment(uptime: 3397, clockAfterLaunch: 200 + 8040))
        XCTAssertTrue(line.contains("since the last end of a room"), line)
        XCTAssertTrue(line.contains("uptime=2197.0s"), line)
        XCTAssertTrue(line.contains("clock=8040.0s"), line)
        XCTAssertTrue(line.contains("slept=true"), line)
    }

    func testEveryEventOfTheAppIsCountedAndItsLineHasTheUptimeAndTheClock() {
        var life = record()
        let line = life.note(.background, at: moment(uptime: 1300, clockAfterLaunch: 300))
        XCTAssertTrue(line.hasPrefix("app background"), line)
        XCTAssertTrue(line.contains("sinceLaunch=300.0s"), line)
        XCTAssertTrue(line.contains("clock="), line)
        _ = life.note(.background, at: moment(uptime: 1400, clockAfterLaunch: 400))
        XCTAssertEqual(life.count(of: .background), 2)
        XCTAssertEqual(life.count(of: .memoryWarning), 0)
    }

    func testComingBackSaysWhetherTheIPadSleptSinceTheEventBefore() {
        var life = record()
        _ = life.note(.background, at: moment(uptime: 1300, clockAfterLaunch: 300))
        let line = life.note(.foreground, at: moment(uptime: 1350, clockAfterLaunch: 3900))
        XCTAssertTrue(line.contains("since background"), line)
        XCTAssertTrue(line.contains("slept=true"), line)
    }

    func testADetailIsAddedToTheLine() {
        var life = record()
        let line = life.note(.sessionFailed, at: moment(uptime: 1300, clockAfterLaunch: 300), detail: "ARError 102")
        XCTAssertTrue(line.contains("ARError 102"), line)
    }

    func testTheThermalStateIsRecordedOnlyWhenItChanges() {
        var life = record()
        XCTAssertNil(life.noteThermalState("nominal", at: moment(uptime: 1010, clockAfterLaunch: 10)))
        let line = life.noteThermalState("serious", at: moment(uptime: 1020, clockAfterLaunch: 20))
        XCTAssertEqual(line.map { $0.hasPrefix("thermal state nominal to serious") }, true, line ?? "nil")
        XCTAssertNil(life.noteThermalState("serious", at: moment(uptime: 1030, clockAfterLaunch: 30)))
    }

    func testTheFactsForABlackPictureSayWhatHappenedBeforeIt() {
        var life = record()
        life.roomEnded(at: moment(uptime: 1200, clockAfterLaunch: 200))
        _ = life.note(.background, at: moment(uptime: 1300, clockAfterLaunch: 300))
        _ = life.note(.foreground, at: moment(uptime: 1350, clockAfterLaunch: 3900))
        _ = life.note(.sessionInterrupted, at: moment(uptime: 1360, clockAfterLaunch: 3910))
        _ = life.note(.memoryWarning, at: moment(uptime: 1370, clockAfterLaunch: 3920))
        let facts = life.facts(at: moment(uptime: 1400, clockAfterLaunch: 3950))
        XCTAssertTrue(facts.contains("since the last end of a room: uptime=200.0s clock=3750.0s slept=true"), facts)
        XCTAssertTrue(facts.contains("background=1"), facts)
        XCTAssertTrue(facts.contains("sessionInterrupted=1"), facts)
        XCTAssertTrue(facts.contains("memoryWarning=1"), facts)
        XCTAssertTrue(facts.contains("thermal=nominal"), facts)
        XCTAssertTrue(facts.contains("last event: memoryWarning"), facts)
    }

    /// Task b98 (App Store review N10): the logs go to the lab, and the time since the iPad started tells the lab when
    /// the iPad was switched on, so no line holds it. A line holds the seconds since this launch; the gaps between two
    /// moments (differences, which Apple's reason 35F9.1 allows) keep the sleep check.
    func testNoLineHoldsTheTimeSinceTheIPadStarted() {
        var life = record()
        let lines = [
            life.note(.background, at: moment(uptime: 1300, clockAfterLaunch: 300)),
            life.note(.foreground, at: moment(uptime: 1350, clockAfterLaunch: 3900)),
            life.noteThermalState("serious", at: moment(uptime: 1360, clockAfterLaunch: 3910)) ?? "",
            life.scanStartLine(at: moment(uptime: 1400, clockAfterLaunch: 3950)),
            life.facts(at: moment(uptime: 1400, clockAfterLaunch: 3950)),
        ]
        for line in lines {
            for absolute in ["1000.0", "1300.0", "1350.0", "1360.0", "1400.0"] {
                XCTAssertFalse(line.contains(absolute), "\(absolute) in: \(line)")
            }
        }
        XCTAssertTrue(lines[1].contains("sinceLaunch=350.0s"), lines[1])
        XCTAssertTrue(lines[1].contains("since background: uptime=50.0s clock=3600.0s slept=true"), lines[1])
        XCTAssertTrue(lines[2].contains("sinceLaunch=360.0s"), lines[2])
    }
}
