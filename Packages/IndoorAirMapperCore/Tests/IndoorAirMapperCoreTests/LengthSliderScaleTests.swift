import XCTest
@testable import IndoorAirMapperCore

final class LengthSliderScaleTests: XCTestCase {
    func testRangeAndStepAreTheBriefsValues() {
        XCTAssertEqual(LengthSliderScale.minimumCentimeters, 5)
        // Audit PRES-11: slot diffusers of 1.8 to 2.4 m are common, so the sliders reach 3 m (150 cm until task 96).
        XCTAssertEqual(LengthSliderScale.maximumCentimeters, 300)
        XCTAssertEqual(LengthSliderScale.stepCentimeters, 1)
    }

    func testMetersRoundToWholeCentimeters() {
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: 0.61), 61)
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: 0.6149), 61)
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: 0.6151), 62)
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: 0.29), 29, "0.29 * 100 is 28.999... in binary and must still give 29.")
        XCTAssertEqual(LengthSliderScale.meters(fromCentimeters: 61), 0.61)
    }

    func testRepeatedEditsNeverDrift() {
        for start in LengthSliderScale.minimumCentimeters...LengthSliderScale.maximumCentimeters {
            var centimeters = start
            for _ in 0..<50 {
                let meters = LengthSliderScale.meters(fromCentimeters: centimeters)
                centimeters = LengthSliderScale.centimeters(fromMeters: meters)
            }
            XCTAssertEqual(centimeters, start)
            XCTAssertEqual(LengthSliderScale.meters(fromCentimeters: centimeters), Double(start) / 100)
        }
    }

    func testClampingKeepsTheSliderInRange() {
        XCTAssertEqual(LengthSliderScale.clamped(2), 5)
        XCTAssertEqual(LengthSliderScale.clamped(400), 300)
        XCTAssertEqual(LengthSliderScale.clamped(61), 61)
    }

    func testSteppingMovesOneCentimeterAndStaysInRange() {
        XCTAssertEqual(LengthSliderScale.stepped(61, by: 1), 62)
        XCTAssertEqual(LengthSliderScale.stepped(61, by: -1), 60)
        XCTAssertEqual(LengthSliderScale.stepped(180, by: -1), 179, "a 1.80 m slot diffuser steps by one centimeter")
        XCTAssertEqual(LengthSliderScale.stepped(300, by: 1), 300)
        XCTAssertEqual(LengthSliderScale.stepped(5, by: -1), 5)
        XCTAssertEqual(LengthSliderScale.stepped(320, by: -1), 319, "a stored size above the range steps from where it is")
        XCTAssertEqual(LengthSliderScale.stepped(320, by: 1), 320)
    }

    /// A damaged annotations.json can hold any finite size. Opening that vent's edit sheet made centimeters of 1e17 m,
    /// more than a whole number holds, and stopped the app. A size out of the slider's range still stays where it is
    /// (audit PRES-11); only one past `largestCentimeters` is read as that.
    func testAHugeStoredSizeReadsAsTheLargestCentimeters() {
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: 1e17), LengthSliderScale.largestCentimeters)
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: -1e17), -LengthSliderScale.largestCentimeters)
        XCTAssertEqual(LengthSliderScale.centimeters(fromMeters: 4.2), 420, "a stored size above the range is kept")
        let vent = VentSizeForm.unmeasuredAnnotation(transform: .identity)
        var huge = vent
        huge.widthMeters = 1e17
        huge.heightMeters = 0.3
        let form = VentSizeForm(hvac: huge)
        XCTAssertEqual(form.centimeters(.width), LengthSliderScale.largestCentimeters)
        XCTAssertEqual(LengthSliderScale.stepped(form.centimeters(.width), by: 1), LengthSliderScale.largestCentimeters)
    }

    func testTextShownAndSpoken() {
        XCTAssertEqual(LengthSliderScale.displayText(centimeters: 61), "61 cm")
        XCTAssertEqual(LengthSliderScale.spokenText(centimeters: 61), "61 centimeters")
        XCTAssertEqual(LengthSliderScale.spokenText(centimeters: 1), "1 centimeter")
    }

    func testCommonSizesTable() {
        let sizes = VentCommonSizes.all.map { [$0.widthCentimeters, $0.heightCentimeters] }
        XCTAssertEqual(sizes, [[15, 15], [20, 20], [30, 15], [30, 30], [45, 15], [60, 30], [60, 60]])
        XCTAssertEqual(VentCommonSizes.all[2].title, "30 x 15")
        XCTAssertEqual(VentCommonSizes.all[2].spokenTitle, "30 by 15 centimeters")
        XCTAssertEqual(Set(VentCommonSizes.all.map(\.id)).count, VentCommonSizes.all.count)
    }
}
