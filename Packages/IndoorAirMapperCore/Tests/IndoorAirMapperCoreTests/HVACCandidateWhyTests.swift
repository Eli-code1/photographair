import XCTest
@testable import IndoorAirMapperCore

/// Task 56: the reasons folded under "Why" in the details of a candidate.
final class HVACCandidateWhyTests: XCTestCase {
    private func score(_ components: [String: Int]) -> HVACCandidateScore {
        HVACCandidateScore(total: 50, level: .medium, surfaceContext: .upperWall, components: components)
    }

    func testTheThreeStrongestByTheSizeOfTheirPointsForAndAgainst() {
        let reasons = HVACCandidateWhy.reasons(for: score([
            "rectangleDetection": 20, "grilleStructure": 10, "looksLikeAVent": 25, "middleOfWall": -20, "planeAgreement": 5, "seenOften": 6,
        ]))
        XCTAssertEqual(reasons, ["Looks like an air vent", "In a wall at picture height", "Grille pattern seen"])
    }

    func testEveryRectangleCountsTheSameSoItIsNoReason() {
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["rectangleDetection": 20, "planeAgreement": 5])), ["Flat on its surface"])
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["rectangleDetection": 20])), [])
    }

    func testNoPointsNoReason() {
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["onFloor": 0, "looksLikeAVent": 0])), [])
    }

    func testTiesKeepOneOrder() {
        let components = ["ceilingLocation": 25, "looksLikeAVent": 25, "stableOverTime": 15, "seenOften": 15]
        let first = HVACCandidateWhy.reasons(for: score(components))
        XCTAssertEqual(first.count, 3)
        for _ in 0..<20 { XCTAssertEqual(HVACCandidateWhy.reasons(for: score(components)), first) }
        XCTAssertEqual(Array(first.prefix(2)), ["On the ceiling", "Looks like an air vent"])
    }

    func testTheSignDecidesTheWords() {
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["looksLikeAVent": -25])), ["Unlike an air vent"])
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["learnedFromAnswers": 12])), ["Like your earlier answers"])
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["learnedFromAnswers": -12])), ["Unlike your earlier answers"])
        XCTAssertEqual(HVACCandidateWhy.reasons(for: score(["likenessToAnswers": -8])), ["Unlike vents you confirmed"])
    }

    func testEveryComponentOfTheScorerHasItsShortReason() {
        let keys = ["stableOverTime", "seenOften", "ceilingLocation", "highWallLocation", "middleOfWall", "onFloor", "furnitureHeightSurface",
                    "plausibleDimensions", "grilleStructure", "looksLikePicture", "manyColors", "framedPicture", "looksLikeAVent",
                    "planeAgreement", "tooSmall", "ceilingTile", "learnedFromAnswers", "likenessToAnswers"]
        for key in keys {
            XCTAssertEqual(HVACCandidateWhy.reasons(for: score([key: 7])).count, 1, key)
            XCTAssertEqual(HVACCandidateWhy.reasons(for: score([key: -7])).count, 1, key)
        }
    }

    /// Short noun phrases. The brief's own example "In a wall at picture height" has six words.
    func testTheReasonsAreShortAndCalm() {
        XCTAssertEqual(HVACCandidateWhy.title, "Why")
        XCTAssertEqual(HVACCandidateWhy.maximumReasons, 3)
        for reason in HVACCandidateWhy.allReasons {
            XCTAssertLessThanOrEqual(reason.split(separator: " ").count, 6, reason)
            XCTAssertFalse(reason.hasSuffix("."), reason)
            XCTAssertFalse(reason.contains("\u{2014}"), reason)
        }
        XCTAssertEqual(Set(HVACCandidateWhy.allReasons).count, HVACCandidateWhy.allReasons.count)
    }

    func testTheRowCarriesItsReasons() throws {
        let vent = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.61, heightMeters: 0.61,
            observationCount: 30, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 5, status: .stable
        )
        let list = HVACCandidateListBuilder.build(candidates: [vent], context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: RoomAnnotations(roomID: UUID()))
        let row = try XCTUnwrap(list.likely.first)
        XCTAssertEqual(row.whyReasons, HVACCandidateWhy.reasons(for: row.score))
        XCTAssertEqual(row.whyReasons.first, "On the ceiling")
    }

    // MARK: - The confirm sheet: the suggestion in one short line

    func testTheSuggestionSaysWhyInOneShortLine() {
        let features = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.6, heightMeters: 0.6, grilleScore: 0.6)
        XCTAssertEqual(VentSuggestionText.shortSuggestedBecause(features), "Suggested because: on the ceiling, roughly square")
        XCTAssertNil(VentSuggestionText.shortSuggestedBecause(VentFeatureSummary(surfaceContext: .unknown)))
    }
}
