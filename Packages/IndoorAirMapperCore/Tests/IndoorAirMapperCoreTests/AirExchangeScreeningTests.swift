import XCTest
@testable import IndoorAirMapperCore

/// The stretches set aside before any fit: breath near the monitor, the monitor carried outdoors, missing
/// readings and a calibration step. Every curve here is made up.
final class AirExchangeScreeningTests: XCTestCase {
    /// A 40 m3 bedroom (4 m by 4 m, 2.5 m high): one person's ceiling is 1.5 x 7.95 = 11.9 ppm a minute.
    private let bedroom = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)

    /// A steady room at 880 ppm with a plume laid over it at minute 120: up 15 ppm a minute for 9 minutes,
    /// then back down over 20 minutes.
    private func plume(minute: Double) -> Double {
        switch minute {
        case 120..<129: return 880 + 15 * (minute - 120)
        case 129..<149: return 1_015 - 135 * (minute - 129) / 20
        default: return 880
        }
    }

    func testTheCeilingIsThePhysicsLimitWithItsMargin() {
        // 1.5 x 60,000 x 1 x 0.0053 / 30 = 15.9 ppm a minute; the stricter rule drops the margin.
        XCTAssertEqual(AirExchangeScreening.breathCeilingPPMPerMinute(people: 1, volumeCubicMeters: 30, monitorNearPeople: false), 15.9, accuracy: 0.01)
        XCTAssertEqual(AirExchangeScreening.breathCeilingPPMPerMinute(people: 1, volumeCubicMeters: 30, monitorNearPeople: true), 10.6, accuracy: 0.01)
        XCTAssertEqual(AirExchangeScreening.breathCeilingPPMPerMinute(people: 0, volumeCubicMeters: 30, monitorNearPeople: false), 15.9, accuracy: 0.01)
        XCTAssertEqual(AirExchangeScreening.breathCeilingPPMPerMinute(people: 2, volumeCubicMeters: 60, monitorNearPeople: false), 15.9, accuracy: 0.01)
    }

    func testBreathNearTheMonitorIsSetAside() throws {
        for seed in 1...5 as ClosedRange<UInt64> {
            var synthetic = AirExchangeSyntheticReadings(seed: seed)
            let readings = synthetic.readings(minutes: 300, clean: plume)
            let breath = AirExchangeScreening.setAsides(readings, room: bedroom).filter { $0.reason == .breathNearMonitor }
            XCTAssertEqual(breath.count, 1, "seed \(seed)")
            let stretch = try XCTUnwrap(breath.first)
            let origin = AirExchangeSyntheticReadings.origin
            XCTAssertLessThanOrEqual(stretch.start, origin.addingTimeInterval(121 * 60), "seed \(seed)")
            // Until 30 minutes after the peak at least.
            XCTAssertGreaterThanOrEqual(stretch.end, origin.addingTimeInterval(158 * 60), "seed \(seed)")
            XCTAssertFalse(stretch.endsAFitWindow)
        }
    }

    /// In a small 20 m3 room one person's ceiling with its margin is 23.9 ppm a minute, so a plume rising 20 ppm
    /// a minute passes; with the monitor within a metre of a bed the stricter ceiling (15.9) catches it, and the
    /// set-aside runs 60 minutes past the peak. The two ceilings are only 1.5 times apart, so this test has no
    /// noise at all (only whole ppm): it is about the two rules, not the noise, which the tests above cover.
    func testAMonitorNearPeopleGetsTheStricterRule() throws {
        let far = AirExchangeScreening.Room(volumeCubicMeters: 20, people: 1, monitorNearPeople: false)
        let near = AirExchangeScreening.Room(volumeCubicMeters: 20, people: 1, monitorNearPeople: true)
        for seed in 21...24 as ClosedRange<UInt64> {
            var synthetic = AirExchangeSyntheticReadings(seed: seed, bandInDeviations: .infinity)
            let readings = synthetic.readings(minutes: 300) { minute in
                switch minute {
                case 120..<129: return 880 + 20 * (minute - 120)
                case 129..<149: return 1_060 - 180 * (minute - 129) / 20
                default: return 880
                }
            }
            XCTAssertTrue(AirExchangeScreening.setAsides(readings, room: far).filter { $0.reason == .breathNearMonitor }.isEmpty, "seed \(seed)")
            let stretch = try XCTUnwrap(AirExchangeScreening.setAsides(readings, room: near).first { $0.reason == .breathNearMonitor }, "seed \(seed)")
            XCTAssertGreaterThanOrEqual(stretch.end, AirExchangeSyntheticReadings.origin.addingTimeInterval(188 * 60), "seed \(seed)")
        }
    }

    /// A fast rise that stays (people came in and stayed) is the room, not a plume.
    func testARiseThatStaysIsNotBreath() {
        var synthetic = AirExchangeSyntheticReadings(seed: 4)
        let readings = synthetic.readings(minutes: 400) { minute in minute < 120 ? 880 : min(880 + 15 * (minute - 120), 1_100) }
        XCTAssertTrue(AirExchangeScreening.setAsides(readings, room: bedroom).filter { $0.reason == .breathNearMonitor }.isEmpty)
    }

    func testNoisySteadyAndFallingRoomsSetNothingAside() {
        for seed in 1...6 as ClosedRange<UInt64> {
            var synthetic = AirExchangeSyntheticReadings(seed: seed * 101)
            let steady = synthetic.readings(minutes: 720) { _ in 880 }
            let falling = synthetic.readings(minutes: 720, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.3, excess: 500))
            let airing = synthetic.readings(minutes: 240, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 4, excess: 600))
            for (name, readings) in [("steady", steady), ("falling", falling), ("airing", airing)] {
                XCTAssertEqual(AirExchangeScreening.setAsides(readings, room: bedroom), [], "\(name) seed \(seed)")
            }
        }
    }

    /// The monitor carried outdoors: readings stop for 15 minutes, then read about 420 ppm at 13.6 C,
    /// then the monitor comes back in and warms up over an hour.
    private func outdoorTrip(seed: UInt64) -> [AirExchangeReading] {
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        return synthetic.readings(minutes: 360, missingStretches: [120...134], clean: { minute in
            switch minute {
            case 135..<155: return 420
            case 155..<165: return 420 + 46 * (minute - 155)
            default: return 880
            }
        }, temperature: { minute in
            switch minute {
            case ..<120: return 19.5
            case 120..<155: return 13.6
            default: return min(13.6 + (minute - 155) * 0.1, 19.5)
            }
        })
    }

    func testTheMonitorCarriedOutdoorsIsSetAside() throws {
        for seed in 1...4 as ClosedRange<UInt64> {
            let setAsides = AirExchangeScreening.setAsides(outdoorTrip(seed: seed), room: bedroom)
            let outdoors = try XCTUnwrap(setAsides.first { $0.reason == .monitorOutdoors }, "seed \(seed)")
            let origin = AirExchangeSyntheticReadings.origin
            XCTAssertLessThanOrEqual(outdoors.start, origin.addingTimeInterval(110 * 60))
            // Temperature back within 1 C (18.5 C) at minute 204, then 30 minutes more.
            XCTAssertGreaterThanOrEqual(outdoors.end, origin.addingTimeInterval(233 * 60))
            XCTAssertTrue(outdoors.endsAFitWindow)
            XCTAssertTrue(setAsides.contains { $0.reason == .missingReadings })
        }
    }

    /// A window opened in winter: the CO2 falls toward outdoor air and the room cools 2 C over half an hour,
    /// with no missing readings. That is an airing, and it stays.
    func testAnAiringIsNotTheMonitorOutdoors() {
        var synthetic = AirExchangeSyntheticReadings(seed: 8)
        let readings = synthetic.readings(minutes: 240, clean: { minute in
            minute < 60 ? 880 : 420 + 460 * exp(-4 * (minute - 60) / 60)
        }, temperature: { minute in minute < 60 ? 19.5 : max(19.5 - (minute - 60) * 2 / 30, 17.5) })
        XCTAssertFalse(AirExchangeScreening.setAsides(readings, room: bedroom).contains { $0.reason == .monitorOutdoors })
    }

    /// Readings 3 intervals apart are a gap; a single lost minute isn't.
    func testMissingReadings() {
        var synthetic = AirExchangeSyntheticReadings(seed: 5)
        let readings = synthetic.readings(minutes: 120, missing: 0, missingStretches: [30...30, 60...62]) { _ in 880 }
        let gaps = AirExchangeScreening.setAsides(readings, room: bedroom).filter { $0.reason == .missingReadings }
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.start, AirExchangeSyntheticReadings.origin.addingTimeInterval(59 * 60))
        XCTAssertEqual(gaps.first?.end, AirExchangeSyntheticReadings.origin.addingTimeInterval(63 * 60))
    }

    /// The sensor's floor moves by 150 ppm from one minute to the next with no change in temperature: the
    /// sensor set itself again, so the readings on either side don't belong to one fit.
    func testACalibrationStepIsSetAside() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 9)
        let readings = synthetic.readings(minutes: 120, missing: 0) { minute in minute < 60 ? 880 : 730 }
        let step = try XCTUnwrap(AirExchangeScreening.setAsides(readings, room: bedroom).first { $0.reason == .calibrationStep })
        XCTAssertEqual(step.end, AirExchangeSyntheticReadings.origin.addingTimeInterval(60 * 60))
        XCTAssertTrue(step.endsAFitWindow)
    }
}
