import XCTest
import simd
@testable import IndoorAirMapperCore

final class AirInterpretationTests: XCTestCase {
    private func fall(offset: Double = 0) -> AirExchangeResult {
        let start = Date(timeIntervalSince1970: 0)
        let samples = (0...240).map { minute in
            let t = Double(minute) / 60
            let co2 = (440 + offset + 800 * exp(-0.75 * t)).rounded()
            return AirExchangeReading(time: start.addingTimeInterval(t * 3600), ppm: co2, temperatureCelsius: 22)
        }
        return AirExchangeMethod.estimate(readings: samples, emptyFrom: start, emptyUntil: nil,
            room: .init(volumeCubicMeters: 150, people: 1, monitorNearPeople: false))
    }

    func testOffsetChangesFittedBackgroundWithoutChangingDilutionOrClaimingAnOrigin() throws {
        let a = fall(), b = fall(offset: 80)
        XCTAssertEqual(try XCTUnwrap(a.ratePerHour), 0.75, accuracy: 0.005)
        XCTAssertEqual(a.ratePerHour, b.ratePerHour)
        XCTAssertEqual(AirExchangeText.headline(a), AirExchangeText.headline(b))
        XCTAssertNotEqual(AirExchangeText.incomingValue(a), AirExchangeText.incomingValue(b))
        for result in [a, b] {
            let rows = AirExchangeText.answerRows(result)
            XCTAssertEqual(rows.map(\.label), ["CO2 dilution", "Estimated background"])
            XCTAssertTrue(AirExchangeText.footer(result, readings: [], airCleanerRunning: false, roomSizeIsRough: false)
                .contains("The outdoor share is unknown."))
            let text = rows.map(\.value).joined(separator: " ")
            XCTAssertFalse(text.contains("outdoor"))
            XCTAssertFalse(text.contains("other rooms"))
        }
    }

    func testAWeakFallIsRoughWithoutBecomingARise() throws {
        var result = fall()
        result.quality = .rough
        XCTAssertEqual(AirExchangeText.answerKind(result), .rough)
        XCTAssertNil(AirExchangeText.methodLine(result))
        XCTAssertTrue(AirExchangeText.footer(result, readings: [], airCleanerRunning: false, roomSizeIsRough: false)
            .contains("falling"))
        result.method = .unknown
        result.quality = .good
        XCTAssertNotEqual(AirExchangeText.answerKind(result), .firm)
        XCTAssertNil(AirExchangeText.methodLine(result))
        XCTAssertNil(AirExchangeText.headline(result))
    }

    func testLegacySourceCodesCannotChangeDisplayedClaimsOrEraseTheSavedResult() throws {
        var result = fall()
        let rows = AirExchangeText.answerRows(result)
        result.incomingAir = .houseAir
        let saved = try JSONCoding.encoder().encode(result)
        let loaded = try JSONCoding.decoder().decode(AirExchangeResult.self, from: saved)
        XCTAssertEqual(loaded.incomingAir, .houseAir)
        XCTAssertEqual(AirExchangeText.answerRows(loaded), rows)
        XCTAssertFalse(AirExchangeText.recorderLine(loaded, caimira: nil).contains("houseAir"))
        result.reasons = [.backgroundUnsettled]
        XCTAssertNil(AirExchangeText.incomingValue(result))
        XCTAssertNil(AirExchangeText.detail(result))
        result.reasons = []
        result.peopleDuringFall = 1
        XCTAssertNil(AirExchangeText.detail(result))
    }

    func testEarlierJetDrawingStillDecodesAndFades() throws {
        let old = AirflowEstimate(provenance: AirflowProvenance(method: "qualitativeJetAndDraw"),
                                  arrows: [], streamlines: [], roomAirMixedLabelPosition: CodableVector3(SIMD3(1, 1, 1)),
                                  generatedAt: Date(timeIntervalSince1970: 0))
        let loaded = try JSONCoding.decoder().decode(AirflowEstimate.self, from: JSONCoding.encoder().encode(old))
        XCTAssertEqual(loaded, old)
        XCTAssertTrue(loaded.fadesWithDistance)
        XCTAssertNotEqual(loaded.provenance.method, AirflowProvenance().method)
    }

    func testSlowRatesStayPositiveAndAnOffsetDoesNotChangeTheDisplayedRate() {
        XCTAssertEqual(AirExchangeText.rateText(0.02), "0.02")
        XCTAssertEqual(AirExchangeText.rateText(0.7491), "0.75")
        XCTAssertEqual(AirExchangeText.rateText(0.5096), "0.51")
    }

    func testDrawingHasNoEvidenceOfMixing() {
        XCTAssertEqual(ReviewAirflowText.roomAirMixedPictureLabel, "Mixing unknown")
        XCTAssertTrue(ReviewAirflowText.legend.contains("if the vents are running"))
    }
}
