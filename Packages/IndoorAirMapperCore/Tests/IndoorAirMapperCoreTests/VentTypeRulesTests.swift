import XCTest
@testable import IndoorAirMapperCore

/// Every rule of `RuleBasedVentTypeSuggester`, each with a concrete feature summary.
final class VentTypeRulesTests: XCTestCase {
    private let rules = RuleBasedVentTypeSuggester()
    private typealias Label = VentFeatureSummary.ImageLabel

    private func summary(
        _ context: HVACSurfaceContext,
        width: Double?,
        height: Double?,
        grille: Double? = nil,
        labels: [Label] = [],
        text: [String] = [],
        otherVents: [VentFeatureSummary.NearbyVent] = []
    ) -> VentFeatureSummary {
        VentFeatureSummary(
            surfaceContext: context, widthMeters: width, heightMeters: height,
            heightAboveFloorMeters: nil, roomHeightMeters: nil, grilleScore: grille,
            imageLabels: labels, recognizedText: text, otherVents: otherVents
        )
    }

    func testSourceIsAlwaysRules() async {
        let result = await rules.suggest(for: summary(.ceiling, width: 0.6, height: 0.6))
        XCTAssertEqual(result.source, .rules)
    }

    // MARK: Something else

    func testOwnerLikeWindowOnWallIsUnlikelyVent() async {
        let features = VentFeatureSummary(
            surfaceContext: .lowerWall, widthMeters: 1.2, heightMeters: 0.9,
            heightAboveFloorMeters: 1.4, roomHeightMeters: 2.6, grilleScore: 0.1,
            imageLabels: [Label(name: "window", strength: .strong)]
        )
        let result = await rules.suggest(for: features)
        XCTAssertEqual(result.likelihood, .unlikelyVent)
        XCTAssertEqual(result.suggestedType, .unknown)
        XCTAssertEqual(result.confidence, .low)
    }

    func testEveryOtherObjectLabelGivesUnlikelyVent() async {
        let names = ["window", "frame", "painting", "poster", "computer_monitor", "screen", "television",
                     "light", "lamp", "light_bulb", "door", "whiteboard", "clock", "sign", "street_sign"]
        for name in names {
            let result = rules.suggestion(for: summary(.ceiling, width: 0.6, height: 0.6, grille: 0.9, labels: [Label(name: name, strength: .moderate)]))
            XCTAssertEqual(result.likelihood, .unlikelyVent, name)
            XCTAssertEqual(result.suggestedType, .unknown, name)
        }
    }

    func testWeakOtherObjectLabelIsIgnored() {
        let result = rules.suggestion(for: summary(.ceiling, width: 0.6, height: 0.6, labels: [Label(name: "window", strength: .weak)]))
        XCTAssertEqual(result.suggestedType, .supply)
    }

    func testExitSignTextGivesUnlikelyVent() {
        let result = rules.suggestion(for: summary(.upperWall, width: 0.35, height: 0.2, text: ["EXIT"]))
        XCTAssertEqual(result.likelihood, .unlikelyVent)
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    // MARK: Ceiling

    func testSquareCeilingDiffuserIsSupplyMedium() {
        let result = rules.suggestion(for: summary(.ceiling, width: 0.6, height: 0.58, grille: 0.3))
        XCTAssertEqual(result.suggestedType, .supply)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(result.likelihood, .likelyVent)
        XCTAssertTrue(result.reason.lowercased().contains("square ceiling diffuser"), result.reason)
    }

    func testSquareCeilingDiffuserWithStrongGrilleIsStillOnlyMedium() {
        let result = rules.suggestion(for: summary(.ceiling, width: 0.6, height: 0.6, grille: 0.95))
        XCTAssertEqual(result.suggestedType, .supply)
        XCTAssertEqual(result.confidence, .medium)
    }

    func testSquareCeilingWithoutGrilleEvidenceIsSupplyButUnsure() {
        let result = rules.suggestion(for: summary(.ceiling, width: 0.6, height: 0.6, grille: 0.05))
        XCTAssertEqual(result.suggestedType, .supply)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(result.likelihood, .unsure)
    }

    func testSquareBoundsAreInclusive() {
        XCTAssertEqual(rules.suggestion(for: summary(.ceiling, width: 0.30, height: 0.30)).suggestedType, .supply)
        XCTAssertEqual(rules.suggestion(for: summary(.ceiling, width: 0.70, height: 0.70)).suggestedType, .supply)
        XCTAssertEqual(rules.suggestion(for: summary(.ceiling, width: 0.40, height: 0.50)).suggestedType, .supply) // aspect 1.25
        XCTAssertNotEqual(rules.suggestion(for: summary(.ceiling, width: 0.75, height: 0.75)).confidence, .medium)
    }

    func testLinearCeilingSlotIsSupplyLow() {
        let result = rules.suggestion(for: summary(.ceiling, width: 1.2, height: 0.15))
        XCTAssertEqual(result.suggestedType, .supply)
        XCTAssertEqual(result.confidence, .low)
        XCTAssertTrue(result.reason.lowercased().contains("linear slot diffuser"), result.reason)
    }

    func testLinearCeilingSlotWithStrongGrilleIsSupplyMedium() {
        let result = rules.suggestion(for: summary(.ceiling, width: 0.15, height: 0.9, grille: 0.8))
        XCTAssertEqual(result.suggestedType, .supply)
        XCTAssertEqual(result.confidence, .medium)
    }

    // MARK: Return

    func testLargePlainGrilleOnWallIsReturnLow() {
        let result = rules.suggestion(for: summary(.upperWall, width: 0.6, height: 0.4, grille: 0.8))
        XCTAssertEqual(result.suggestedType, .returnAir)
        XCTAssertEqual(result.confidence, .low)
        XCTAssertTrue(result.reason.lowercased().contains("supply and return grilles can look the same"), result.reason)
    }

    func testLargeGrilleOnCeilingThatIsNotSquareIsReturnLow() {
        let result = rules.suggestion(for: summary(.ceiling, width: 1.0, height: 0.5, grille: 0.7))
        XCTAssertEqual(result.suggestedType, .returnAir)
        XCTAssertEqual(result.confidence, .low)
    }

    func testLargeGrilleWithLouverLabelIsNotCalledReturn() {
        let result = rules.suggestion(for: summary(.upperWall, width: 0.6, height: 0.4, grille: 0.8, labels: [Label(name: "louver", strength: .moderate)]))
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    func testLargeWallRectangleWithoutStrongGrilleIsUnknown() {
        let result = rules.suggestion(for: summary(.lowerWall, width: 0.6, height: 0.4, grille: 0.3))
        XCTAssertEqual(result.suggestedType, .unknown)
        XCTAssertEqual(result.likelihood, .unsure)
    }

    // MARK: Exhaust

    func testSmallCeilingGrilleIsExhaustLow() {
        let result = rules.suggestion(for: summary(.ceiling, width: 0.25, height: 0.25))
        XCTAssertEqual(result.suggestedType, .exhaust)
        XCTAssertEqual(result.confidence, .low)
    }

    func testSmallHighWallGrilleIsExhaustLow() {
        let result = rules.suggestion(for: summary(.upperWall, width: 0.2, height: 0.15))
        XCTAssertEqual(result.suggestedType, .exhaust)
        XCTAssertEqual(result.confidence, .low)
    }

    func testSmallLowWallRectangleIsUnknown() {
        let result = rules.suggestion(for: summary(.lowerWall, width: 0.2, height: 0.15))
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    // MARK: Floor and furniture

    func testFloorRectangleIsUnlikelyVent() {
        let result = rules.suggestion(for: summary(.floor, width: 0.3, height: 0.1, grille: 0.2))
        XCTAssertEqual(result.likelihood, .unlikelyVent)
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    func testFurnitureHeightRectangleWithStrongGrilleIsUnsure() {
        let result = rules.suggestion(for: summary(.furnitureHeightSurface, width: 0.3, height: 0.1, grille: 0.9))
        XCTAssertEqual(result.likelihood, .unsure)
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    // MARK: Ambiguous

    func testAmbiguousCaseIsUnknownAndUnsure() {
        let result = rules.suggestion(for: summary(.unknown, width: nil, height: nil))
        XCTAssertEqual(result.suggestedType, .unknown)
        XCTAssertEqual(result.likelihood, .unsure)
        XCTAssertEqual(result.confidence, .low)
    }

    func testCeilingWithoutSizeIsUnknown() {
        let result = rules.suggestion(for: summary(.ceiling, width: nil, height: 0.6))
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    func testNonFiniteSizeIsUnknown() {
        let result = rules.suggestion(for: summary(.ceiling, width: .nan, height: 0.6))
        XCTAssertEqual(result.suggestedType, .unknown)
    }

    // MARK: Nearby vents

    func testNearbySameTypeRaisesLowToMedium() {
        let nearby = [VentFeatureSummary.NearbyVent(type: .exhaust, distanceMeters: 2.0)]
        let result = rules.suggestion(for: summary(.ceiling, width: 0.25, height: 0.25, otherVents: nearby))
        XCTAssertEqual(result.suggestedType, .exhaust)
        XCTAssertEqual(result.confidence, .medium)
    }

    func testNearbySameTypeNeverRaisesToHigh() {
        let nearby = [VentFeatureSummary.NearbyVent(type: .supply, distanceMeters: 1.0)]
        let result = rules.suggestion(for: summary(.ceiling, width: 0.6, height: 0.6, grille: 0.9, otherVents: nearby))
        XCTAssertEqual(result.confidence, .medium)
    }

    func testNearbyVentFartherThanThreeMetersDoesNotRaise() {
        let nearby = [VentFeatureSummary.NearbyVent(type: .exhaust, distanceMeters: 3.5)]
        let result = rules.suggestion(for: summary(.ceiling, width: 0.25, height: 0.25, otherVents: nearby))
        XCTAssertEqual(result.confidence, .low)
    }

    func testNearbyVentOfAnotherTypeDoesNotRaise() {
        let nearby = [VentFeatureSummary.NearbyVent(type: .supply, distanceMeters: 1.0)]
        let result = rules.suggestion(for: summary(.ceiling, width: 0.25, height: 0.25, otherVents: nearby))
        XCTAssertEqual(result.confidence, .low)
    }

    func testReasonsNeverContainPercentOrProbability() {
        let cases = [
            summary(.ceiling, width: 0.6, height: 0.6), summary(.ceiling, width: 1.2, height: 0.15),
            summary(.upperWall, width: 0.6, height: 0.4, grille: 0.8), summary(.ceiling, width: 0.2, height: 0.2),
            summary(.floor, width: 0.3, height: 0.3), summary(.unknown, width: nil, height: nil),
            summary(.lowerWall, width: 1, height: 1, labels: [Label(name: "window", strength: .strong)]),
        ]
        for features in cases {
            let reason = rules.suggestion(for: features).reason
            XCTAssertFalse(reason.contains("%"), reason)
            XCTAssertFalse(reason.lowercased().contains("probab"), reason)
            XCTAssertFalse(reason.isEmpty)
        }
    }
}
