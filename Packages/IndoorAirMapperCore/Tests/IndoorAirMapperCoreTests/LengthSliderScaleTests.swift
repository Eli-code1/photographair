import XCTest
@testable import IndoorAirMapperCore

final class LengthSliderScaleTests: XCTestCase {
    func testRangeAndStepAreTheBriefsValues() {
        XCTAssertEqual(LengthSliderScale.minimumCentimeters, 5)
        XCTAssertEqual(LengthSliderScale.maximumCentimeters, 150)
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
        XCTAssertEqual(LengthSliderScale.clamped(400), 150)
        XCTAssertEqual(LengthSliderScale.clamped(61), 61)
    }

    func testSteppingMovesOneCentimeterAndStaysInRange() {
        XCTAssertEqual(LengthSliderScale.stepped(61, by: 1), 62)
        XCTAssertEqual(LengthSliderScale.stepped(61, by: -1), 60)
        XCTAssertEqual(LengthSliderScale.stepped(150, by: 1), 150)
        XCTAssertEqual(LengthSliderScale.stepped(5, by: -1), 5)
        XCTAssertEqual(LengthSliderScale.stepped(200, by: 1), 150, "A stored size above the range steps from the end of the slider.")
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
