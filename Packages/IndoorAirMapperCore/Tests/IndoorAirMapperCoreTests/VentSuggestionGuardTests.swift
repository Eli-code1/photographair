import XCTest
@testable import IndoorAirMapperCore

/// The model sees the same text features as the rules and no image, so it may move a suggestion
/// toward caution but never make it bolder than the rules' evidence allows.
final class VentSuggestionGuardTests: XCTestCase {
    private func make(_ type: HVACType, _ likelihood: VentLikelihood, _ confidence: HVACConfidenceLevel, _ source: VentSuggestionSource) -> VentTypeSuggestion {
        VentTypeSuggestion(suggestedType: type, likelihood: likelihood, confidence: confidence, reason: "Reason.", source: source)
    }

    func testAgreeingModelKeepsItsReasonButNotMoreConfidenceThanRules() {
        let rules = make(.returnAir, .likelyVent, .low, .rules)
        let model = make(.returnAir, .likelyVent, .medium, .appleIntelligence)
        let result = VentSuggestionSanitizer.guarded(model, rules: rules)
        XCTAssertEqual(result.suggestedType, .returnAir)
        XCTAssertEqual(result.confidence, .low)
        XCTAssertEqual(result.source, .appleIntelligence)
    }

    func testModelCannotTurnRulesUnknownIntoAType() {
        let rules = make(.unknown, .unsure, .low, .rules)
        let model = make(.supply, .likelyVent, .medium, .appleIntelligence)
        XCTAssertEqual(VentSuggestionSanitizer.guarded(model, rules: rules), rules)
    }

    func testModelCannotRaiseLikelihood() {
        let rules = make(.unknown, .unlikelyVent, .low, .rules)
        let model = make(.unknown, .likelyVent, .low, .appleIntelligence)
        XCTAssertEqual(VentSuggestionSanitizer.guarded(model, rules: rules), rules)
    }

    func testModelMayLowerLikelihoodAndChooseUnknown() {
        let rules = make(.supply, .likelyVent, .medium, .rules)
        let model = make(.unknown, .unlikelyVent, .low, .appleIntelligence)
        let result = VentSuggestionSanitizer.guarded(model, rules: rules)
        XCTAssertEqual(result.suggestedType, .unknown)
        XCTAssertEqual(result.likelihood, .unlikelyVent)
        XCTAssertEqual(result.source, .appleIntelligence)
    }

    func testModelSwitchingBetweenTwoTypesShowsTheRulesResult() {
        let rules = make(.supply, .likelyVent, .medium, .rules)
        let model = make(.returnAir, .likelyVent, .medium, .appleIntelligence)
        XCTAssertEqual(VentSuggestionSanitizer.guarded(model, rules: rules), rules)
    }

    func testAgreeingOnUnknownIsLowConfidence() {
        let rules = make(.unknown, .unsure, .low, .rules)
        let model = make(.unknown, .unsure, .medium, .appleIntelligence)
        XCTAssertEqual(VentSuggestionSanitizer.guarded(model, rules: rules).confidence, .low)
    }
}
