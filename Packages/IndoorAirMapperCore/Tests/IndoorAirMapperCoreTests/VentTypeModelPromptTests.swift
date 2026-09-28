import XCTest
@testable import IndoorAirMapperCore

final class VentTypeModelPromptTests: XCTestCase {
    func testInstructionsCarryTheRequiredWarnings() {
        let text = VentTypeModelPrompt.instructions
        XCTAssertTrue(text.contains("Supply and return grilles can look identical"))
        XCTAssertTrue(text.contains("unknown is the right answer when the evidence is thin"))
        XCTAssertTrue(text.contains("You may disagree with the starting guess"))
        XCTAssertFalse(text.contains("—"))
    }

    func testPromptContainsFeaturesAndRulesResultButNoPercent() {
        let features = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.6, heightMeters: 0.6, grilleScore: 0.9)
        let rules = RuleBasedVentTypeSuggester().suggestion(for: features)
        let prompt = VentTypeModelPrompt.prompt(for: features, rulesResult: rules)
        XCTAssertTrue(prompt.contains(features.promptDescription))
        XCTAssertTrue(prompt.contains("type supply"))
        XCTAssertNil(prompt.range(of: #"\d\s*%"#, options: .regularExpression))
    }

    func testAllowedNamesMatchTheSanitizerVocabulary() {
        XCTAssertEqual(Set(VentTypeModelPrompt.typeNames), ["supply", "returnAir", "exhaust", "unknown"])
        XCTAssertEqual(Set(VentTypeModelPrompt.likelihoodNames), ["likelyVent", "unsure", "unlikelyVent"])
        for name in VentTypeModelPrompt.confidenceNames { XCTAssertNotNil(HVACConfidenceLevel(rawValue: name)) }
    }
}
