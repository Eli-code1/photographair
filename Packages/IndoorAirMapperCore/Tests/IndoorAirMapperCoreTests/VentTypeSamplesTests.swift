import XCTest
@testable import IndoorAirMapperCore

final class VentTypeSamplesTests: XCTestCase {
    func testTheThreeBuiltInSamplesGiveTheExpectedRuleResults() {
        let rules = RuleBasedVentTypeSuggester()
        let results = VentTypeSamples.builtIn.map { rules.suggestion(for: $0.features) }
        XCTAssertEqual(VentTypeSamples.builtIn.map(\.title), ["Square ceiling diffuser", "Plain wall grille", "Window"])
        XCTAssertEqual(results.map(\.suggestedType), [.supply, .returnAir, .unknown])
        XCTAssertEqual(results.map(\.likelihood), [.likelyVent, .likelyVent, .unlikelyVent])
    }
}
