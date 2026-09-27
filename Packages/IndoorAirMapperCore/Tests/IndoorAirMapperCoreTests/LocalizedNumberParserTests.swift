import XCTest
@testable import IndoorAirMapperCore

final class LocalizedNumberParserTests: XCTestCase {
    private let enUS = Locale(identifier: "en_US")
    private let deDE = Locale(identifier: "de_DE")

    func testAcceptedFormsParseToTheSameValueUnderEnUS() throws {
        for text in ["1.24", "1,24", " 1.24 m", "1.24m"] {
            let parsed = try XCTUnwrap(LocalizedNumberParser.parseMeters(text, locale: enUS), "text: \(text)")
            XCTAssertEqual(parsed, 1.24, accuracy: 0.0001, "text: \(text)")
        }
    }

    func testAcceptedFormsParseToTheSameValueUnderDeDE() throws {
        for text in ["1.24", "1,24", " 1.24 m", "1.24m"] {
            let parsed = try XCTUnwrap(LocalizedNumberParser.parseMeters(text, locale: deDE), "text: \(text)")
            XCTAssertEqual(parsed, 1.24, accuracy: 0.0001, "text: \(text)")
        }
    }

    func testUnparseableTextGivesNil() {
        XCTAssertNil(LocalizedNumberParser.parseMeters("", locale: enUS))
        XCTAssertNil(LocalizedNumberParser.parseMeters("abc", locale: enUS))
        XCTAssertNil(LocalizedNumberParser.parseMeters("1.2.3", locale: enUS))
    }

    func testWhitespaceOnlyGivesNil() {
        XCTAssertNil(LocalizedNumberParser.parseMeters("   ", locale: enUS))
    }

    func testFormatMetersRoundsToFractionDigitsUnderEnUS() {
        XCTAssertEqual(LocalizedNumberParser.formatMeters(1.239, locale: enUS), "1.24 m")
    }

    func testFormatMetersRespectsCustomFractionDigits() {
        XCTAssertEqual(LocalizedNumberParser.formatMeters(1.2, fractionDigits: 0, locale: enUS), "1 m")
    }
}
