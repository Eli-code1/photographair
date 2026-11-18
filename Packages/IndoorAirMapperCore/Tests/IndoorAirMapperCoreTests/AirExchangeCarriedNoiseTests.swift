import XCTest
@testable import IndoorAirMapperCore

/// Task b86: the poor-fit rule on noise that carries from minute to minute (the re-review's concern 1), the t at few
/// degrees of freedom (M1) and the lowest breathing for "breathing doesn't fit" (M2). Made-up readings only.
final class AirExchangeCarriedNoiseTests: XCTestCase {
    private let origin = AirExchangeSyntheticReadings.origin

    /// Noise with a sill of `deviation` squared that carries `carry` from one minute to the next, one a minute.
    private func carriedNoise(seed: UInt64, minutes: Int, deviation: Double, carry: Double) -> [(time: Date, ppm: Double)] {
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        var carried = 0.0
        return (0..<minutes).map { minute in
            carried = carry * carried + (1 - carry * carry).squareRoot() * synthetic.gaussian()
            return (time: origin.addingTimeInterval(Double(minute) * 60), ppm: deviation * carried)
        }
    }

    // MARK: The noise of a five-minute mean

    /// The variance of a mean of five from an AR(1), by hand: (s / 25) x (5 + 2 x sum of (5 - k) carry^k).
    func testAMeanOfFiveFollowsTheCarry() {
        XCTAssertEqual(AirExchangeBins.meanVariance(sill: 1, carry: 0), 0.2, accuracy: 1e-12)
        let carried: Double = (5 + 2 * (4 * 0.7 + 3 * 0.49 + 2 * 0.343 + 0.2401)) / 25
        XCTAssertEqual(AirExchangeBins.meanVariance(sill: 1, carry: 0.7), carried, accuracy: 1e-12)
        XCTAssertEqual(AirExchangeBins.meanVariance(sill: 4, carry: 0.7), 4 * carried, accuracy: 1e-12)
    }

    /// Independent minutes: the mean's noise is the minute noise over the square root of five, as before.
    func testIndependentMinutesGiveTheOldNoise() throws {
        let residuals = carriedNoise(seed: 70, minutes: 400, deviation: 12, carry: 0)
        let found = try XCTUnwrap(AirExchangeBins.meanNoise(residuals: residuals))
        XCTAssertEqual(found.meanNoisePPM, 12 / 5.0.squareRoot(), accuracy: 0.2 * 12 / 5.0.squareRoot())
        XCTAssertLessThan(found.carry, 0.2)
    }

    /// Minutes that carry 0.7: the steps between readings see only about half the noise, so the old rule read the
    /// mean's noise at about 0.3 of its size. The short lags see it.
    func testNoiseThatCarriesIsSeenByTheShortLags() throws {
        let residuals = carriedNoise(seed: 71, minutes: 400, deviation: 12, carry: 0.7)
        let found = try XCTUnwrap(AirExchangeBins.meanNoise(residuals: residuals))
        let truth: Double = (144 * AirExchangeBins.meanVariance(sill: 1, carry: 0.7)).squareRoot()
        XCTAssertEqual(found.meanNoisePPM, truth, accuracy: 0.2 * truth)
        XCTAssertEqual(found.carry, 0.7, accuracy: 0.15)
        let old: Double = AirExchangeBins.minuteNoisePPM(residuals.map(\.ppm)) / 5.0.squareRoot()
        XCTAssertLessThan(old, 0.5 * found.meanNoisePPM, "the old rule's noise, for the record")
    }

    /// A gap: no pair spans it, and too few pairs give nothing (the caller falls back to the old noise).
    func testTooFewPairsGiveNothing() {
        let residuals = carriedNoise(seed: 72, minutes: 8, deviation: 12, carry: 0)
        XCTAssertNil(AirExchangeBins.meanNoise(residuals: residuals))
    }

    /// A 40 ppm wave left in the residuals (round 1's bend, a period of about 94 minutes) moves the short lags only
    /// part way: the mean's noise rises by about half (8.1 against 5.4 ppm here, read as a little carry), so three
    /// times it stays under the wave's own size and the wave still counts against the fit.
    func testABendStillCountsAgainstTheFit() throws {
        let noise = carriedNoise(seed: 73, minutes: 330, deviation: 12, carry: 0)
        let waved = noise.enumerated().map { minute, value in (time: value.time, ppm: value.ppm + 40 * sin(Double(minute) / 15)) }
        let found = try XCTUnwrap(AirExchangeBins.meanNoise(residuals: waved))
        print("BEND | mean noise \(found.meanNoisePPM) | carry \(found.carry) | white \(12 / 5.0.squareRoot())")
        XCTAssertLessThan(found.meanNoisePPM, 2 * 12 / 5.0.squareRoot(), "carry \(found.carry)")
        XCTAssertLessThan(3 * found.meanNoisePPM, 40 / 2.0.squareRoot(), "the wave's own size passes the limit")
    }

    /// For the report: waves of 20 to 50 ppm on round 1's fall, 10 seeds each, judged by the old rule (the minute
    /// noise over the square root of five) and the new one. Only round 1's 40 ppm must stay a poor fit.
    func testWavesOldRuleAndNew() {
        let room = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)
        print("WAVES | amplitude ppm | poor fit, old rule | poor fit, new rule | median fit error | median new limit | median old limit |")
        for amplitude in [20.0, 30, 40, 50] {
            var old = 0, new = 0
            var errors: [Double] = [], limits: [Double] = [], olds: [Double] = []
            let origin = self.origin
            let results = sideBySide(10) { index in
                var synthetic = AirExchangeSyntheticReadings(seed: 200 + UInt64(index))
                let readings = synthetic.readings(minutes: 330, clean: { minute in 880 + 600 * exp(-0.4 * minute / 60) + amplitude * sin(minute / 15) })
                return AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room)
            }
            for result in results {
                guard let fit = result.fit, let minute = result.minuteNoisePPM else { continue }
                let oldLimit = AirExchangeMethod.poorFitLimitPPM(minuteNoise: minute)
                if fit.rootMeanSquarePPM > oldLimit || fit.rSquared < AirExchangeMethod.poorFitRSquared { old += 1 }
                if result.reasons.first == .poorFit { new += 1 }
                errors.append(fit.rootMeanSquarePPM)
                olds.append(oldLimit)
                if let mean = result.meanNoisePPM { limits.append(AirExchangeMethod.poorFitLimitPPM(meanNoise: mean)) }
            }
            print(String(format: "WAVES | %.0f | %d of 10 | %d of 10 | %.1f | %.1f | %.1f |", amplitude, old, new,
                         AirExchangeBins.median(errors), AirExchangeBins.median(limits), AirExchangeBins.median(olds)))
            if amplitude == 40 { XCTAssertEqual(new, 10, "round 1's wave stays a poor fit") }
        }
    }

    /// The method saves the mean's noise and the carry, and Diagnostics shows them.
    func testTheMethodSavesTheMeansNoise() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 74, correlation: 0.7)
        let readings = synthetic.readings(minutes: 391, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.25, excess: 400))
        let room = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(-1800), emptyUntil: nil, room: room)
        XCTAssertTrue(result.hasRate, "\(result.reasons)")
        let meanNoise = try XCTUnwrap(result.meanNoisePPM)
        XCTAssertGreaterThan(meanNoise, try XCTUnwrap(result.minuteNoisePPM) / 5.0.squareRoot())
        XCTAssertEqual(try XCTUnwrap(result.minuteCarry), 0.7, accuracy: 0.2)
        let labels = AirExchangeText.diagnosticsRows(result, caimira: nil).map(\.label)
        XCTAssertTrue(labels.contains("Mean noise ppm"))
        XCTAssertTrue(labels.contains("Minute carry"))
    }

    // MARK: M1: Student's t under 3 degrees of freedom

    /// Exact 97.5 percent points (from the t distribution's integral) where the expansion reads low.
    func testTheTAtFewDegreesOfFreedom() {
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 1), 12.706, accuracy: 0.002)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 1.5), 6.017, accuracy: 0.02)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 2), 4.303, accuracy: 0.002)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 2.5), 3.575, accuracy: 0.01)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 3), 3.182, accuracy: 0.002)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 4.5), 2.659, accuracy: 0.005)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 12), 2.179, accuracy: 0.002)
        // Never below one degree of freedom, and it falls as they rise.
        var last = Double.infinity
        for tenth in 10...300 {
            let t = FreeBackgroundDecayFit.studentT975(degreesOfFreedom: Double(tenth) / 10)
            XCTAssertLessThan(t, last, "\(tenth)")
            last = t
        }
    }

    // MARK: M2: "breathing doesn't fit" only when even the lowest breathing doesn't

    /// A child (0.002 L/s) in a 20 m3 room at 0.3 an hour with house air at 600: at an adult's rate the level would be
    /// under 380 ppm, but at the lowest breathing it is 600, which is plausible. So unclear, never "doesn't fit".
    func testAChildInASmallRoomIsUnclearNotADoesNotFit() throws {
        let child = 0.002 * 3.6e6 / (20 * 0.3)
        var synthetic = AirExchangeSyntheticReadings(seed: 75)
        let readings = synthetic.readings(minutes: 420, clean: AirExchangeSyntheticReadings.fall(background: 600 + child, rate: 0.3, excess: 500))
        let small = AirExchangeScreening.Room(volumeCubicMeters: 20, people: 1, monitorNearPeople: false)
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: small, peopleDuringFall: 1)
        XCTAssertTrue(result.hasRate, "\(result.reasons)")
        let span = try XCTUnwrap(result.incomingAirSpanPPM)
        XCTAssertLessThan(span.lowerBound, AirExchangeMethod.lowestBackgroundPPM)
        XCTAssertGreaterThan(span.upperBound, AirExchangeMethod.lowestBackgroundPPM)
        XCTAssertFalse(result.reasons.contains(.breathingDoesNotFit), "\(result.reasons)")
        XCTAssertEqual(result.incomingAir, .unclear)
        XCTAssertNil(result.backgroundPPM)
    }

    // MARK: M4, M5, the beta's words and the Beta tag

    /// M4: the poor-fit reason doesn't blame the form; it says what an emptied room's CO2 does.
    func testThePoorFitReasonSaysWhatAnEmptiedRoomDoes() {
        var none = AirExchangeResult.nothing(reason: .poorFit, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        none.reasons = [.poorFit]
        let line = AirExchangeText.whyNoRate(none) ?? ""
        XCTAssertEqual(line, "Check when people left and when a window or door changed, since CO2 didn't fall the way it does in an emptied room.")
        XCTAssertFalse(line.contains("form"))
    }

    /// M5: on the past list the row says to open the reading first; the reading's own page keeps its line.
    func testThePastRowSaysToOpenTheReading() {
        let air = CO2SessionAir(peopleChanges: [], estimate: CO2SessionAir.Estimate(volumeCubicMeters: 40, airChangesPerHour: [0.1], litersPerSecond: [1.1],
                                                                                   exhalationRate: 0, rootMeanSquarePPM: 9, readingsUsed: 120, fitsTheReadings: true,
                                                                                   infectionRiskPercent: nil, exposedPeople: 1, modelVersion: "test"))
        var session = CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: origin, placement: .notPlaced(heightMeters: nil), notes: "")
        session.stoppedAt = origin.addingTimeInterval(7200)
        session.logReadAt = origin.addingTimeInterval(7260)
        session.air = air
        XCTAssertEqual(AirExchangeText.legacyRowLine, "Open this reading and tap Work Out the Air Exchange.")
        XCTAssertEqual(CO2SessionText.pastRowAirLine(session, whyNot: nil), AirExchangeText.legacyRowLine)
        XCTAssertEqual(AirExchangeText.legacyLine, "Tap Work Out the Air Exchange to see this reading's answer.", "the page keeps its line")
        XCTAssertTrue(AirExchangeText.answerExamples.contains(AirExchangeText.legacyRowLine))
    }

    /// The beta says what is true now: the estimate uses the new method's answer, and only with outdoor-like air.
    func testTheBetaSaysWhatIsTrueNow() {
        let text = CO2SessionText.betaOurVersion
        XCTAssertFalse(text.contains("first reading"), text)
        XCTAssertFalse(text.contains("starts from outdoor air"), text)
        XCTAssertTrue(text.contains("outdoor air"), text)
        XCTAssertTrue(text.contains("CERN hasn't reviewed or endorsed this app."), text)
        XCTAssertFalse(text.contains("\u{2014}"))
    }

    /// The Beta tag beside the CO2 row and the page's title: the same word as the infection estimate's label.
    func testTheBetaTagIsTheSameWord() {
        XCTAssertEqual(CO2SessionText.betaTag, "Beta")
        XCTAssertTrue(CO2SessionText.betaLabel.contains("(" + CO2SessionText.betaTag.lowercased() + ")"))
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.betaTag))
    }
}
