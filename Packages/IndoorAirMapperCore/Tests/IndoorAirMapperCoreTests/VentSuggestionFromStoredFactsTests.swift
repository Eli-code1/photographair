import XCTest
@testable import IndoorAirMapperCore

/// Task 61: the suggestion of the confirm sheet is made from what is stored (the candidate, its
/// score, the room, the labels of its stored picture), with no camera frame, and when the rules
/// cannot tell the type the sheet says so plainly instead of naming "Unknown HVAC" as a type.
final class VentSuggestionFromStoredFactsTests: XCTestCase {
    /// The owner's wall grille of 2026-10-11 16:16:30 (hvac-answers.json): upper wall, 0.32 by 0.12 m.
    private func ownersWallGrille() -> VentFeatureSummary {
        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.24, z: -1.5), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.323, heightMeters: 0.124, observationCount: 7, positionSpreadMeters: 0.10,
            meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.134, firstSeen: 0, lastSeen: 2, status: .stable
        )
        let score = HVACCandidateScore(total: 50, level: .medium, surfaceContext: .upperWall)
        return VentFeatureSummary(
            candidate: candidate, score: score, context: RoomSpatialContext(floorY: 0, ceilingY: 2.6),
            savedVents: [], imageLabels: [], recognizedText: []
        )
    }

    func testTheSuggestionCompletesFromTheStoredFactsAlone() async {
        let suggestion = await RuleBasedVentTypeSuggester().suggest(for: ownersWallGrille())
        XCTAssertEqual(suggestion.suggestedType, .unknown)
        XCTAssertEqual(suggestion.likelihood, .unsure)
        XCTAssertEqual(suggestion.source, .rules)
    }

    func testTheSheetSaysPlainlyWhenTheTypeCannotBeTold() {
        let unknown = VentTypeSuggestion(suggestedType: .unknown, likelihood: .unsure, confidence: .low, reason: "R.", source: .rules)
        XCTAssertEqual(VentSuggestionText.headline(for: unknown), "The app cannot tell the type of this vent from what it saw. Choose it below.")
        XCTAssertFalse(VentSuggestionText.headline(for: unknown).contains("Unknown HVAC"))
    }

    func testAKnownTypeIsStillNamed() {
        let supply = VentTypeSuggestion(suggestedType: .supply, likelihood: .likelyVent, confidence: .medium, reason: "R.", source: .rules)
        XCTAssertEqual(VentSuggestionText.headline(for: supply), VentSuggestionText.suggestedType(.supply))
    }

    func testTheNewLineHasItsKindAndNoForbiddenWord() {
        XCTAssertEqual(AppMessage.ventSuggestionCannotTell.kind, .information)
        XCTAssertEqual(AppMessage.ventSuggestionCannotTell.place, .ventCandidates)
        let text = VentSuggestionText.cannotTellType.lowercased()
        for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}"] {
            XCTAssertFalse(text.contains(word), word)
        }
    }
}
