import XCTest
@testable import IndoorAirMapperCore

/// Build 105 (the owner's choices B and Y, 2026-11-28): the answer is two white label and value rows with one footer,
/// and the infection estimate is a value row with its background on a page of its own.
final class AnswerRowsTests: XCTestCase {

    private func fall(rate: Double, background: Double?, incoming: AirExchangeResult.IncomingAir) -> AirExchangeResult {
        var result = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        result.quality = .good
        result.reasons = []
        result.ratePerHour = rate
        result.backgroundPPM = background
        result.incomingAir = incoming
        return result
    }

    // MARK: The answer

    func testLowBackgroundGivesTwoRows() {
        let outdoor = fall(rate: 2.0, background: 431, incoming: .outdoorLike)
        XCTAssertEqual(AirExchangeText.answerRows(outdoor), [
            AirExchangeText.AnswerRow(label: "CO2 dilution", value: "2.0 per hour"),
            AirExchangeText.AnswerRow(label: "Estimated background", value: "430 ppm CO2"),
        ])
    }

    func testElevatedBackgroundDoesNotClaimASource() {
        var house = fall(rate: 0.3, background: 878, incoming: .houseAir)
        house.quality = .rough
        XCTAssertEqual(AirExchangeText.answerRows(house), [
            AirExchangeText.AnswerRow(label: "CO2 dilution", value: "Roughly 0.3 per hour"),
            AirExchangeText.AnswerRow(label: "Estimated background", value: "880 ppm CO2"),
        ], "neither row claims an origin")
        XCTAssertEqual(AirExchangeText.answerValue(house), "Roughly 0.3 per hour",
                       "the value carries only the rate")
    }

    func testUnclearIncomingAirHasNoSecondRow() {
        let unclear = fall(rate: 1.2, background: 600, incoming: .unclear)
        XCTAssertEqual(AirExchangeText.answerRows(unclear).map(\.label), ["CO2 dilution"])
        let noLevel = fall(rate: 1.2, background: nil, incoming: .outdoorLike)
        XCTAssertEqual(AirExchangeText.answerRows(noLevel).map(\.label), ["CO2 dilution"])
    }

    func testARoughAnswerFromTheRiseKeepsItsAbout() {
        var rise = fall(rate: 0.8, background: nil, incoming: .unclear)
        rise.method = .riseAfterPeopleCame
        rise.quality = .rough
        rise.reasons = [.fromARise]
        XCTAssertEqual(AirExchangeText.answerRows(rise), [AirExchangeText.AnswerRow(label: "CO2 dilution", value: "About 0.8 per hour")])
    }

    func testNoRateHasNoRows() {
        let none = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        XCTAssertEqual(AirExchangeText.answerRows(none), [])
    }

    func testTheFooterIsOneParagraph() {
        var house = fall(rate: 0.3, background: 878, incoming: .houseAir)
        house.setAsides = [AirExchangeSetAside(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 600), reason: .breathNearMonitor)]
        XCTAssertEqual(AirExchangeText.footer(house, readings: [], airCleanerRunning: false, roomSizeIsRough: false),
                       "From CO2 falling in the empty room. At this rate, CO2 above background would halve in about 139 minutes. The outdoor share is unknown. A stretch when someone sat close to the sensor was left out.")
        let outdoor = fall(rate: 2.0, background: 431, incoming: .outdoorLike)
        XCTAssertEqual(AirExchangeText.footer(outdoor, readings: [], airCleanerRunning: true, roomSizeIsRough: true),
                       "From CO2 falling in the empty room. At this rate, CO2 above background would halve in about 21 minutes. The outdoor share is unknown. "
                           + CO2SessionText.airCleanerLine + " " + CO2SessionText.roughRoomSizeLine)
    }

    func testARoughAnswersFooterLeavesItsRiseLineToItsOwnParagraph() {
        var rise = fall(rate: 0.8, background: nil, incoming: .unclear)
        rise.method = .riseAfterPeopleCame
        rise.quality = .rough
        rise.reasons = [.fromARise]
        let footer = AirExchangeText.footer(rise, readings: [], airCleanerRunning: false, roomSizeIsRough: false)
        XCTAssertTrue(footer.isEmpty, "A rise has its own explanation and no decay half-time")
        XCTAssertFalse(footer.contains(AirExchangeText.riseAnswerLine))
    }

    // MARK: The infection estimate

    func testTheEstimateIsABandInARow() {
        XCTAssertEqual(CO2SessionText.estimateRowLabel, "One other person catching it")
        XCTAssertEqual(CO2SessionText.riskBand(percent: 0.4), "Fewer than 1 in 100")
        XCTAssertEqual(CO2SessionText.riskBand(percent: 1), "1 to 5 in 100")
        XCTAssertEqual(CO2SessionText.riskBand(percent: 4.9), "1 to 5 in 100")
        XCTAssertEqual(CO2SessionText.riskBand(percent: 5), "5 to 20 in 100")
        XCTAssertEqual(CO2SessionText.riskBand(percent: 20), "More than 20 in 100")
    }

    func testTheCaveatsStayBesideTheNumber() {
        let footer = CO2SessionText.estimateFooter
        XCTAssertTrue(footer.hasPrefix("If one person here had COVID"))
        XCTAssertTrue(footer.contains("A low number doesn't mean no risk, and it can't tell you whether this room is safe."))
        XCTAssertTrue(footer.contains("This isn't medical advice."), "the App Store review note says the page says so")
        XCTAssertEqual(CO2SessionText.aboutEstimateLink, "About This Estimate")
    }

    func testTheBackgroundPageHoldsEveryLineTheGroupHad() {
        let page = CO2SessionText.aboutEstimateSections
        XCTAssertEqual(page.map(\.heading), ["What it means", "What it assumes", "What CERN says", "This app's version", "Source"])
        XCTAssertEqual(page.map(\.text), CO2SessionText.betaLines, "nothing CERN asks for is lost")
        XCTAssertEqual(CO2SessionText.caimiraLicenseLink, "CAiMIRA License")
    }

    func testTheNewTextsPassTheWordChecks() {
        let texts = AirExchangeText.answerExamples + CO2SessionText.allTexts
        for text in [AirExchangeText.incomingRowLabel, "880 ppm CO2", "430 ppm CO2",
                     CO2SessionText.estimateRowLabel, CO2SessionText.estimateFooter, CO2SessionText.aboutEstimateLink,
                     CO2SessionText.caimiraLicenseLink, "Fewer than 1 in 100", "What CERN says"] {
            XCTAssertTrue(texts.contains(text), text)
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }

    // MARK: The chart

    func testTheChartsOutdoorLineIsTheOutdoorAirTheAnswerUses() {
        XCTAssertEqual(CO2ChartRules.outdoorPPM, AirExchangeMethod.outdoorPPM)
        XCTAssertEqual(CO2SessionText.outdoorAir, "Outdoor air (about 420)")
    }
}
