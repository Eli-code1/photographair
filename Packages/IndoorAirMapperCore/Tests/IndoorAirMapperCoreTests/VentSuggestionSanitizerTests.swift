import XCTest
@testable import IndoorAirMapperCore

final class VentSuggestionSanitizerTests: XCTestCase {
    private let fallback = VentTypeSuggestion(
        suggestedType: .unknown, likelihood: .unsure, confidence: .low,
        reason: "Fallback reason.", source: .rules
    )

    private func raw(_ type: HVACType = .supply, _ likelihood: VentLikelihood = .likelyVent, _ confidence: HVACConfidenceLevel = .medium, reason: String) -> VentTypeSuggestion {
        VentTypeSuggestion(suggestedType: type, likelihood: likelihood, confidence: confidence, reason: reason, source: .appleIntelligence)
    }

    func testPercentProbabilityWordingIsRemoved() {
        let result = VentSuggestionSanitizer.sanitize(raw(reason: "There is an 87% probability this is a supply. It is a square ceiling diffuser."), fallback: fallback)
        XCTAssertFalse(result.reason.contains("%"), result.reason)
        XCTAssertFalse(result.reason.lowercased().contains("probab"), result.reason)
        XCTAssertTrue(result.reason.contains("square ceiling diffuser"), result.reason)
    }

    func testReasonMadeOnlyOfPercentWordingFallsBackToAPlainReason() {
        let result = VentSuggestionSanitizer.sanitize(raw(reason: "Probability 0.9, 90 percent sure."), fallback: fallback)
        XCTAssertFalse(result.reason.contains("%"))
        XCTAssertFalse(result.reason.lowercased().contains("percent"))
        XCTAssertFalse(result.reason.lowercased().contains("probab"))
        XCTAssertEqual(result.reason, VentSuggestionText.noReasonGiven)
    }

    func testLongReasonIsCapped() {
        let long = String(repeating: "word ", count: 400)
        let result = VentSuggestionSanitizer.sanitize(raw(reason: long), fallback: fallback)
        XCTAssertLessThanOrEqual(result.reason.count, VentSuggestionSanitizer.maximumReasonLength)
        XCTAssertFalse(result.reason.isEmpty)
    }

    func testLineBreaksAreRemovedAndTextTrimmed() {
        let result = VentSuggestionSanitizer.sanitize(raw(reason: "  Looks like a diffuser.\nOn the ceiling.\r\n\n "), fallback: fallback)
        XCTAssertEqual(result.reason, "Looks like a diffuser. On the ceiling.")
    }

    func testUnlikelyVentBecomesUnknown() {
        let result = VentSuggestionSanitizer.sanitize(raw(.supply, .unlikelyVent, .medium, reason: "Probably a window."), fallback: fallback)
        XCTAssertEqual(result.suggestedType, .unknown)
        XCTAssertEqual(result.confidence, .low)
    }

    func testUnknownTypeAlwaysHasLowConfidence() {
        let result = VentSuggestionSanitizer.sanitize(raw(.unknown, .unsure, .high, reason: "Not sure."), fallback: fallback)
        XCTAssertEqual(result.confidence, .low)
    }

    func testModelConfidenceIsCappedAtMedium() {
        let result = VentSuggestionSanitizer.sanitize(raw(.supply, .likelyVent, .high, reason: "Square diffuser."), fallback: fallback)
        XCTAssertEqual(result.confidence, .medium)
    }

    func testSourceIsKept() {
        let result = VentSuggestionSanitizer.sanitize(raw(reason: "Square diffuser."), fallback: fallback)
        XCTAssertEqual(result.source, .appleIntelligence)
    }

    func testRawNamesOutsideTheVocabularyAreRejected() {
        let result = VentSuggestionSanitizer.sanitize(
            typeName: "diffuser", likelihoodName: "likelyVent", confidenceName: "medium",
            reason: "A diffuser.", source: .appleIntelligence, fallback: fallback
        )
        XCTAssertEqual(result, fallback)
        let badLikelihood = VentSuggestionSanitizer.sanitize(
            typeName: "supply", likelihoodName: "maybe", confidenceName: "medium",
            reason: "A diffuser.", source: .appleIntelligence, fallback: fallback
        )
        XCTAssertEqual(badLikelihood, fallback)
    }

    func testRawNamesInsideTheVocabularyAreParsedAndSanitized() {
        let result = VentSuggestionSanitizer.sanitize(
            typeName: " returnAir ", likelihoodName: "likelyVent", confidenceName: "low",
            reason: "Large grille.\n", source: .appleIntelligence, fallback: fallback
        )
        XCTAssertEqual(result.suggestedType, .returnAir)
        XCTAssertEqual(result.likelihood, .likelyVent)
        XCTAssertEqual(result.confidence, .low)
        XCTAssertEqual(result.reason, "Large grille.")
        XCTAssertEqual(result.source, .appleIntelligence)
    }
}
