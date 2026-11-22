import XCTest
@testable import IndoorAirMapperCore

/// The new method's own rules: the settling skip, the minimum data, good and rough, what the incoming air
/// looks like, and short fast falls. Made-up curves only.
final class AirExchangeMethodTests: XCTestCase {
    private let origin = AirExchangeSyntheticReadings.origin
    private let bedroom = AirExchangeScreening.Room(volumeCubicMeters: 35, people: 1, monitorNearPeople: false)

    private func estimate(_ readings: [AirExchangeReading], room: AirExchangeScreening.Room? = nil) -> AirExchangeResult {
        AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room ?? bedroom)
    }

    func testEitherSideOfTheRateRangeCanBeTooWide() {
        XCTAssertEqual(AirExchangeMethod.rateRangeReason(for: 1.00, range: 0.95...1.34, isOpen: false), .wideRange)
        XCTAssertEqual(AirExchangeMethod.rateRangeReason(for: 1.00, range: 0.66...1.05, isOpen: false), .wideRange)
        XCTAssertNil(AirExchangeMethod.rateRangeReason(for: 1.00, range: 0.80...1.20, isOpen: false))
        XCTAssertEqual(AirExchangeMethod.rateRangeReason(for: 1.00, range: 0.95...1.34, isOpen: true), .rangeOpen)
    }

    func testALongClosedHouseFallIsGoodAndHouseAir() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 1)
        let readings = synthetic.readings(minutes: 330, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.4, excess: 500))
        let result = estimate(readings)
        XCTAssertEqual(result.quality, .good, "\(result.reasons)")
        XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 0.4, accuracy: 0.06)
        XCTAssertEqual(try XCTUnwrap(result.backgroundPPM), 880, accuracy: 30)
        XCTAssertEqual(result.incomingAir, .houseAir)
        XCTAssertEqual(result.stretch?.start, origin.addingTimeInterval(30 * 60))
        XCTAssertEqual(result.settleSkipMinutes, 30)
        XCTAssertTrue(try XCTUnwrap(result.rateRange).contains(try XCTUnwrap(result.ratePerHour)))
    }

    func testAFallTowardOutdoorAirIsOutdoorLike() {
        var synthetic = AirExchangeSyntheticReadings(seed: 2)
        let readings = synthetic.readings(minutes: 240, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 1.2, excess: 1_500))
        let result = estimate(readings)
        XCTAssertEqual(result.quality, .good, "\(result.reasons)")
        XCTAssertEqual(result.incomingAir, .outdoorLike)
    }

    func testAnHourAfterTheSkipIsTheLeast() {
        var synthetic = AirExchangeSyntheticReadings(seed: 3)
        let readings = synthetic.readings(minutes: 80, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 0.5, excess: 2_000))
        let result = estimate(readings)
        XCTAssertEqual(result.settleSkipMinutes, 30)
        XCTAssertEqual(result.quality, .none)
        XCTAssertEqual(result.reasons, [.tooShort])
        XCTAssertNil(result.ratePerHour)
        XCTAssertEqual(result.incomingAir, .unclear)
    }

    /// A fall at 1.5 an hour settles for half its time constant, 20 minutes; one at 3 an hour for the floor of 15
    /// (half its time constant is 10); one at 0.4 an hour for the full 30.
    func testAFastFallSettlesForHalfATimeConstant() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 11)
        let quicker = estimate(synthetic.readings(minutes: 150, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 1.5, excess: 1_000)))
        XCTAssertEqual(quicker.settleSkipMinutes, 20, accuracy: 2)
        let fast = estimate(synthetic.readings(minutes: 120, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 3, excess: 1_000)))
        XCTAssertEqual(fast.settleSkipMinutes, 15)
        XCTAssertEqual(try XCTUnwrap(fast.ratePerHour), 3, accuracy: 0.3)
        let slow = estimate(synthetic.readings(minutes: 330, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.4, excess: 500)))
        XCTAssertEqual(slow.settleSkipMinutes, 30)
        // A curve that isn't a clean fall keeps the full 30.
        let flat = estimate(synthetic.readings(minutes: 120) { _ in 880 })
        XCTAssertEqual(flat.settleSkipMinutes, 30)
    }

    /// One person stayed: the fall heads for the incoming air plus their breath. The rate needs no breathing
    /// rate; the incoming air is the level less one adult's breath at that rate.
    func testAFallWithSomeoneStillThere() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 12)
        let breath = PersilyGeneration.adultAtHome * 3.6e6 / (40 * 1.0)
        let readings = synthetic.readings(minutes: 240, clean: AirExchangeSyntheticReadings.fall(background: 880 + breath, rate: 1, excess: 700))
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil,
                                                room: AirExchangeScreening.Room(volumeCubicMeters: 40, people: 2, monitorNearPeople: false), peopleDuringFall: 1)
        XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 1, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(result.backgroundPPM), 880, accuracy: 40)
        XCTAssertEqual(result.peopleDuringFall, 1)
        XCTAssertEqual(result.incomingAir, .houseAir)
    }

    func testASmallSwingGivesNothing() {
        var synthetic = AirExchangeSyntheticReadings(seed: 4)
        let readings = synthetic.readings(minutes: 300, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.5, excess: 110))
        let result = estimate(readings)
        XCTAssertEqual(result.quality, .none)
        XCTAssertEqual(result.reasons, [.tooLittleChange])
    }

    /// 150 ppm above the background at the fit's start: past the floor, short of the 200 ppm for good.
    func testASmallExcessIsRough() {
        var synthetic = AirExchangeSyntheticReadings(seed: 5)
        let readings = synthetic.readings(minutes: 400, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.6, excess: 150 * exp(0.3)))
        let result = estimate(readings)
        XCTAssertEqual(result.quality, .rough)
        XCTAssertTrue(result.reasons.contains(.smallExcess), "\(result.reasons)")
    }

    /// Two thirds of a time constant after the skip: rough. A quarter: nothing.
    func testShorterThanATimeConstantIsRoughAndUnderHalfIsNothing() {
        var synthetic = AirExchangeSyntheticReadings(seed: 6)
        let shorter = synthetic.readings(minutes: 30 + 160, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.25, excess: 600))
        let shorterResult = estimate(shorter)
        XCTAssertEqual(shorterResult.quality, .rough, "\(shorterResult.reasons)")
        XCTAssertTrue(shorterResult.reasons.contains(.shorterThanATimeConstant) || shorterResult.reasons.contains(.backgroundUnsettled), "\(shorterResult.reasons)")
        let quarter = synthetic.readings(minutes: 30 + 70, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.2, excess: 800))
        let quarterResult = estimate(quarter)
        XCTAssertNotEqual(quarterResult.quality, .good, "\(quarterResult.reasons)")
    }

    /// A slow room read too briefly: a clear curved fall (0.25 an hour from 3000 ppm above the background, with a
    /// quiet sensor so the fit finds that rate) read for just over the 60 minutes after the 30 minute skip covers about a
    /// quarter of a time constant. That gives no rate at all (not a rough one), names that reason, and says to read
    /// longer next time. (With an Aranet4's noise the free background fit reads such a short fall as faster, which
    /// testShorterThanATimeConstantIsRoughAndUnderHalfIsNothing covers.)
    func testUnderHalfATimeConstantIsNoRateAndSaysToReadLonger() {
        var synthetic = AirExchangeSyntheticReadings(seed: 6, bandInDeviations: 30)
        let brief = synthetic.readings(minutes: 30 + 65, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.25, excess: 3_000))
        let result = estimate(brief)
        XCTAssertEqual(result.quality, .none, "\(result.reasons)")
        XCTAssertFalse(result.hasRate)
        XCTAssertEqual(result.reasons, [.shorterThanHalfATimeConstant])
        XCTAssertEqual(AirExchangeText.whyNoRate(result), "Keep reading a few hours after people leave next time, since this room's air changes slowly.")
    }

    /// A fall in two steps (a window opened twice, say, with a pause between): it falls, but no single rate
    /// fits it, so the fit is set aside and kept for Diagnostics.
    func testAPoorFitGivesNothing() {
        var synthetic = AirExchangeSyntheticReadings(seed: 7)
        let readings = synthetic.readings(minutes: 300) { minute in
            switch minute {
            case ..<40: return 1_500
            case ..<130: return 1_100 + 400 * exp(-4 * (minute - 40) / 60)
            default: return 700 + 400 * exp(-4 * (minute - 130) / 60)
            }
        }
        let result = estimate(readings)
        XCTAssertEqual(result.quality, .none)
        XCTAssertEqual(result.reasons, [.poorFit])
        XCTAssertNotNil(result.fit, "the fit stays for Diagnostics and the export")
    }

    /// A fall that turns into a rise nobody marked isn't a fall at all.
    func testARiseAfterTheFallIsNotAFall() {
        var synthetic = AirExchangeSyntheticReadings(seed: 7)
        let readings = synthetic.readings(minutes: 300) { minute in
            minute < 150 ? 900 + 500 * exp(-1.5 * minute / 60) : 900 + 500 * exp(-3.75) + 2.5 * (minute - 150)
        }
        let result = estimate(readings)
        XCTAssertEqual(result.quality, .none)
        XCTAssertEqual(result.reasons, [.notAFall])
        XCTAssertNotNil(result.fit, "the fit stays for Diagnostics and the export")
    }

    /// Missing readings end a window: the longer piece is fitted.
    func testAGapSplitsTheFallAndTheLongerPieceIsUsed() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 8)
        let readings = synthetic.readings(minutes: 400, missingStretches: [60...70], clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.4, excess: 600))
        let result = estimate(readings)
        XCTAssertEqual(result.stretch?.start, origin.addingTimeInterval(71 * 60))
        XCTAssertTrue(result.setAsides.contains { $0.reason == .missingReadings })
        XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 0.4, accuracy: 0.06)
    }

    func testTheMonitorNearPeopleIsNoted() {
        var synthetic = AirExchangeSyntheticReadings(seed: 9)
        let readings = synthetic.readings(minutes: 330, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.4, excess: 500))
        let result = estimate(readings, room: AirExchangeScreening.Room(volumeCubicMeters: 35, people: 1, monitorNearPeople: true))
        XCTAssertTrue(result.monitorNearPeople)
        XCTAssertTrue(result.reasons.contains(.monitorNearPeople))
        XCTAssertEqual(result.quality, .good, "a note, not a downgrade")
    }

    func testIncomingAirByTheSensorsError() {
        XCTAssertEqual(AirExchangeMethod.incomingAir(backgroundPPM: 440, onBound: false), .outdoorLike)
        XCTAssertEqual(AirExchangeMethod.incomingAir(backgroundPPM: 500, onBound: false), .outdoorLike)
        XCTAssertEqual(AirExchangeMethod.incomingAir(backgroundPPM: 560, onBound: false), .houseAir)
        XCTAssertEqual(AirExchangeMethod.incomingAir(backgroundPPM: 880, onBound: false), .houseAir)
        XCTAssertEqual(AirExchangeMethod.incomingAir(backgroundPPM: 880, onBound: true), .unclear)
    }

    /// A fall at more than three times the same day's good long fall (the good one with the longest stretch)
    /// comes off the headline.
    func testShortFastFallsComeOffTheHeadline() {
        func result(_ rate: Double, _ quality: AirExchangeResult.Quality, at hour: Double, hours: Double = 1) -> AirExchangeResult {
            var made = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
            made.quality = quality
            made.reasons = []
            made.ratePerHour = rate
            made.stretch = DateInterval(start: origin.addingTimeInterval(hour * 3600), duration: hours * 3600)
            return made
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let marked = AirExchangeMethod.markingShortFastFalls([result(0.3, .good, at: 1, hours: 4), result(1.5, .good, at: 5), result(0.8, .good, at: 7),
                                                              result(2.5, .good, at: 30)], calendar: calendar)
        XCTAssertEqual(marked.map(\.quality), [.good, .rough, .good, .good])
        XCTAssertEqual(marked[1].reasons, [.shortFastFall])
    }

    func testTheResultSurvivesTheFile() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 10)
        let readings = synthetic.readings(minutes: 330, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.4, excess: 500))
        let result = estimate(readings)
        let back = try JSONDecoder().decode(AirExchangeResult.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(back, result)
    }
}
