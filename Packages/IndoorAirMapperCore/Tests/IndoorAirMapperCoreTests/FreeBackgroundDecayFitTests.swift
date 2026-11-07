import XCTest
@testable import IndoorAirMapperCore

/// The three-number fall fit (rate, background, starting excess) on clean and noisy curves.
final class FreeBackgroundDecayFitTests: XCTestCase {
    private func curve(background: Double, excess: Double, rate: Double, hours: Double, step: Double = 5.0 / 60) -> (hours: [Double], ppm: [Double]) {
        let times = stride(from: 0.0, through: hours, by: step).map { $0 }
        return (times, times.map { background + excess * exp(-rate * $0) })
    }

    func testACleanCurveGivesBackItsNumbers() throws {
        let (hours, ppm) = curve(background: 880, excess: 400, rate: 0.3, hours: 4)
        let fit = try XCTUnwrap(FreeBackgroundDecayFit.fit(hours: hours, ppm: ppm, backgroundBounds: 380...(ppm.last! + 5)))
        XCTAssertEqual(fit.ratePerHour, 0.3, accuracy: 0.003)
        XCTAssertEqual(fit.backgroundPPM, 880, accuracy: 1)
        XCTAssertEqual(fit.startExcessPPM, 400, accuracy: 2)
        XCTAssertFalse(fit.backgroundOnBound)
        XCTAssertLessThan(fit.rootMeanSquarePPM, 0.5)
        XCTAssertGreaterThan(fit.rSquared, 0.999)
        XCTAssertTrue(fit.rateRange.contains(fit.ratePerHour))
    }

    func testTheRangeWidensWithNoise() throws {
        let (hours, clean) = curve(background: 880, excess: 400, rate: 0.3, hours: 4)
        var synthetic = AirExchangeSyntheticReadings(seed: 7)
        let noisy = clean.map { $0 + 8 * synthetic.gaussian() }
        let cleanFit = try XCTUnwrap(FreeBackgroundDecayFit.fit(hours: hours, ppm: clean, backgroundBounds: 380...(clean.last! + 5)))
        let noisyFit = try XCTUnwrap(FreeBackgroundDecayFit.fit(hours: hours, ppm: noisy, backgroundBounds: 380...(noisy.last! + 30)))
        let cleanWidth = cleanFit.rateRange.upperBound - cleanFit.rateRange.lowerBound
        let noisyWidth = noisyFit.rateRange.upperBound - noisyFit.rateRange.lowerBound
        XCTAssertGreaterThan(noisyWidth, cleanWidth)
        XCTAssertTrue(noisyFit.rateRange.contains(0.3), "\(noisyFit.rateRange)")
    }

    /// A fall that doesn't bend at all (a straight line) would take a background ever lower and a rate ever
    /// slower: the background lands on its floor of 380 ppm. One that levels
    /// off and then sinks again at the end would take a background above where it ended: its ceiling.
    func testABackgroundPushedOntoItsBoundIsSaid() throws {
        let hours = stride(from: 0.0, through: 1.0, by: 5.0 / 60).map { $0 }
        let straight = hours.map { 1_300 - 100 * $0 }
        let flat = try XCTUnwrap(FreeBackgroundDecayFit.fit(hours: hours, ppm: straight, backgroundBounds: 380...1_210))
        XCTAssertTrue(flat.backgroundOnBound)
        XCTAssertEqual(flat.backgroundPPM, 380, accuracy: 5)
        let longer = stride(from: 0.0, through: 3.0, by: 5.0 / 60).map { $0 }
        let sinking = longer.map { 900 + 400 * exp(-3 * $0) - ($0 > 2.3 ? 60 * ($0 - 2.3) : 0) }
        let ceiling = sinking.last! + 10
        let sunk = try XCTUnwrap(FreeBackgroundDecayFit.fit(hours: longer, ppm: sinking, backgroundBounds: 380...ceiling))
        XCTAssertTrue(sunk.backgroundOnBound)
        XCTAssertEqual(sunk.backgroundPPM, ceiling, accuracy: 0.5)
    }

    func testARiseIsNotAFall() {
        let (hours, ppm) = curve(background: 880, excess: -300, rate: 0.5, hours: 3)
        let fit = FreeBackgroundDecayFit.fit(hours: hours, ppm: ppm, backgroundBounds: 380...1_200)
        XCTAssertTrue(fit == nil || fit!.startExcessPPM <= 0)
    }

    func testTooFewPointsGiveNothing() {
        XCTAssertNil(FreeBackgroundDecayFit.fit(hours: [0, 1], ppm: [900, 880], backgroundBounds: 380...880))
    }

    /// The t quantile the range is built on, against the table.
    func testStudentQuantile() {
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 9), 2.262, accuracy: 0.002)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 30), 2.042, accuracy: 0.002)
        XCTAssertEqual(FreeBackgroundDecayFit.studentT975(degreesOfFreedom: 1_000), 1.962, accuracy: 0.002)
    }

    /// Five-minute means: each needs three readings, and stands at the mean time of its readings.
    func testFiveMinuteMeans() {
        let start = AirExchangeSyntheticReadings.origin
        var readings: [(time: Date, ppm: Double)] = []
        for minute in 0..<10 where ![6, 7, 8].contains(minute) {
            readings.append((time: start.addingTimeInterval(Double(minute) * 60), ppm: Double(900 - minute)))
        }
        let means = AirExchangeBins.means(readings, origin: start)
        XCTAssertEqual(means.count, 1)
        XCTAssertEqual(means[0].ppm, 898, accuracy: 1e-9)
        XCTAssertEqual(means[0].hours, 2.0 / 60, accuracy: 1e-9)
    }

    func testMinuteNoiseIsTheSpreadOfTheMinuteSteps() {
        var synthetic = AirExchangeSyntheticReadings(seed: 11)
        let readings = (0..<600).map { 900 - Double($0) * 0.5 + 10 * synthetic.gaussian() }
        XCTAssertEqual(AirExchangeBins.minuteNoisePPM(readings), 10, accuracy: 1.5)
        XCTAssertEqual(AirExchangeBins.minuteNoisePPM(Array(repeating: 900, count: 50)), AirExchangeBins.noiseFloorPPM)
    }
}
