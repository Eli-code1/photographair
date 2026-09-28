import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 33: what the app learns from the owner's answers about vent candidates.
final class HVACAnswerModelTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 3)
    private let projectID = UUID()
    private let roomID = UUID()
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func entry(_ outcome: HVACAnswerOutcome, _ surface: HVACSurfaceContext, side: Double? = 0.4, grille: Double? = nil, at offset: TimeInterval = 0) -> HVACAnswerEntry {
        HVACAnswerEntry(
            date: start.addingTimeInterval(offset), projectID: projectID, roomID: roomID, outcome: outcome,
            assignedType: outcome == .rejected ? nil : .supply,
            facts: HVACAnswerFacts(surfaceContext: surface, widthMeters: side, heightMeters: side, grilleScore: grille)
        )
    }

    private func candidate(center: SIMD3<Float>, normal: SIMD3<Float>, side: Float = 0.4, grille: Double? = nil) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal), widthMeters: side, heightMeters: side,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille,
            firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    private var floorVent: HVACCandidate { candidate(center: SIMD3(1, 0.01, 1), normal: SIMD3(0, 1, 0)) }
    private var ceilingVent: HVACCandidate { candidate(center: SIMD3(0, 2.98, 0), normal: SIMD3(0, -1, 0)) }
    private var wallGrille: HVACCandidate { candidate(center: SIMD3(3.99, 2.4, 0), normal: SIMD3(-1, 0, 0)) }

    /// 5 confirmed floor vents and 3 rejected ceiling rectangles, as in the brief.
    private var floorLab: HVACAnswerLog {
        HVACAnswerLog(entries: (0..<5).map { entry(.confirmed, .floor, at: Double($0)) } + (0..<3).map { entry(.rejected, .ceiling, at: 10 + Double($0)) })
    }

    // MARK: No answers, no change

    func testWithNoAnswersEveryScoreIsWhatItIsToday() {
        let plain = HVACCandidateScorer()
        let learned = HVACCandidateScorer(answers: HVACAnswerModel(log: HVACAnswerLog()))
        for candidate in [floorVent, ceilingVent, wallGrille] {
            XCTAssertEqual(learned.score(candidate, context: room), plain.score(candidate, context: room))
        }
    }

    func testWithSevenAnswersEveryScoreIsWhatItIsToday() {
        var log = floorLab
        log.entries.removeLast()
        XCTAssertEqual(log.entries.count, 7)
        let plain = HVACCandidateScorer()
        let learned = HVACCandidateScorer(answers: HVACAnswerModel(log: log))
        for candidate in [floorVent, ceilingVent, wallGrille] {
            XCTAssertEqual(learned.score(candidate, context: room), plain.score(candidate, context: room))
            XCTAssertNil(learned.score(candidate, context: room).components["learnedFromAnswers"])
        }
    }

    // MARK: Learning

    func testFloorVentsConfirmedAndCeilingRectanglesRejectedMoveTheScores() throws {
        let model = HVACAnswerModel(log: floorLab)
        let scorer = HVACCandidateScorer(answers: model)
        let floor = try XCTUnwrap(scorer.score(floorVent, context: room).components["learnedFromAnswers"])
        let ceiling = try XCTUnwrap(scorer.score(ceilingVent, context: room).components["learnedFromAnswers"])
        XCTAssertGreaterThan(floor, 0)
        XCTAssertLessThan(ceiling, 0)
        XCTAssertLessThanOrEqual(abs(floor), HVACAnswerLearningConstants.maximumTotalPoints)
        XCTAssertLessThanOrEqual(abs(ceiling), HVACAnswerLearningConstants.maximumTotalPoints)
        // The fixed table is unchanged: the floor penalty is still there.
        XCTAssertEqual(scorer.score(floorVent, context: room).components["onFloor"], -40)
    }

    /// The numbers of the brief: shares smoothed with 4 made-up answers at the overall share,
    /// 10 times the natural logarithm of the odds ratio, rounded.
    func testTheAdjustmentFollowsTheFormula() {
        let model = HVACAnswerModel(log: floorLab)
        // Overall 5 of 8. Floor: (5 + 4 * 5/8) / (5 + 4) = 7.5 / 9.
        let overall = 5.0 / 8.0
        let floorShare = (5 + 4 * overall) / 9
        let expected = Int((10 * log((floorShare / (1 - floorShare)) / (overall / (1 - overall)))).rounded())
        XCTAssertEqual(model.adjustment(surface: .floor, longerSide: 0.4, grilleScore: nil), min(15, expected))
        // Size (all 0.4 m) and grille (all unknown) carry no information: they add nothing.
        XCTAssertEqual(model.factorPoints(.size, surface: .floor, longerSide: 0.4, grilleScore: nil), 0)
    }

    func testAValueNeedsThreeAnswersOfItsOwn() {
        var entries = floorLab.entries
        entries.append(contentsOf: [entry(.confirmed, .upperWall, at: 50), entry(.confirmed, .upperWall, at: 51)])
        let model = HVACAnswerModel(log: HVACAnswerLog(entries: entries))
        XCTAssertEqual(model.factorPoints(.surface, surface: .upperWall, longerSide: 0.4, grilleScore: nil), 0, "2 answers only")
    }

    func testTheLimitsHoldWithAThousandAnswersOfOneKind() {
        let oneKind = HVACAnswerModel(log: HVACAnswerLog(entries: (0..<1000).map { entry(.confirmed, .floor, at: Double($0)) }))
        XCTAssertEqual(oneKind.adjustment(surface: .floor, longerSide: 0.4, grilleScore: nil), 0, "no answer said no vent: nothing to tell apart")

        let floorVents = (0..<1000).map { entry(.confirmed, .floor, side: 0.1, grille: 0.9, at: Double($0)) }
        let ceilingNot = (0..<1000).map { entry(.rejected, .ceiling, side: 0.9, grille: 0.1, at: 2000 + Double($0)) }
        let extreme = HVACAnswerModel(log: HVACAnswerLog(entries: floorVents + ceilingNot))
        for factor in HVACAnswerFactor.allCases {
            XCTAssertLessThanOrEqual(abs(extreme.factorPoints(factor, surface: .floor, longerSide: 0.1, grilleScore: 0.9)), HVACAnswerLearningConstants.maximumFactorPoints)
        }
        XCTAssertEqual(extreme.adjustment(surface: .floor, longerSide: 0.1, grilleScore: 0.9), HVACAnswerLearningConstants.maximumTotalPoints)
        XCTAssertEqual(extreme.adjustment(surface: .ceiling, longerSide: 0.9, grilleScore: 0.1), -HVACAnswerLearningConstants.maximumTotalPoints)
    }

    func testTheConstantsAreTheOnesOfTheBrief() {
        XCTAssertEqual(HVACAnswerLearningConstants.priorAnswers, 4)
        XCTAssertEqual(HVACAnswerLearningConstants.pointsPerLogOdds, 10)
        XCTAssertEqual(HVACAnswerLearningConstants.maximumFactorPoints, 15)
        XCTAssertEqual(HVACAnswerLearningConstants.maximumTotalPoints, 30)
        XCTAssertEqual(HVACAnswerLearningConstants.minimumAnswers, 8)
        XCTAssertEqual(HVACAnswerLearningConstants.minimumAnswersPerValue, 3)
        XCTAssertEqual(HVACAnswerLearningConstants.smallSideLimitMeters, 0.15)
        XCTAssertEqual(HVACAnswerLearningConstants.largeSideLimitMeters, 0.60)
        XCTAssertEqual(HVACAnswerLearningConstants.handAddedMatchRadiusMeters, 0.5)
        XCTAssertEqual(HVACAnswerLearningConstants.roomMemoryRadiusMeters, 0.3)
        XCTAssertEqual(HVACAnswerLearningConstants.roomMemoryFacingDegrees, 30)
    }

    // MARK: Forget

    func testForgetTakesTheAdjustmentToZeroAndKeepsTheEntries() {
        var log = floorLab
        log.countsFrom = start.addingTimeInterval(100)
        XCTAssertEqual(log.entries.count, 8, "the entries stay")
        let model = HVACAnswerModel(log: log)
        XCTAssertEqual(model.answerCount, 0)
        XCTAssertEqual(model.adjustment(surface: .floor, longerSide: 0.4, grilleScore: nil), 0)
        let scorer = HVACCandidateScorer(answers: model)
        XCTAssertEqual(scorer.score(floorVent, context: room), HVACCandidateScorer().score(floorVent, context: room))
    }

    // MARK: Reasons

    func testReasonsSayWhatTheAnswersWere() {
        let model = HVACAnswerModel(log: floorLab)
        XCTAssertEqual(model.reasons(surface: .floor, longerSide: 0.4, grilleScore: nil), ["5 of your 5 answers about things on the floor were vents."])
        XCTAssertEqual(model.reasons(surface: .ceiling, longerSide: 0.4, grilleScore: nil), ["0 of your 3 answers about things on the ceiling were vents."])
        XCTAssertEqual(HVACAnswerModel(log: HVACAnswerLog()).reasons(surface: .floor, longerSide: 0.4, grilleScore: nil), [])
    }

    func testReasonTextsHaveNoNumberOfPointsAndNoDash() {
        let model = HVACAnswerModel(log: floorLab)
        for reason in model.reasons(surface: .floor, longerSide: 0.4, grilleScore: nil) + model.reasons(surface: .ceiling, longerSide: 0.4, grilleScore: nil) {
            XCTAssertFalse(reason.contains("%"))
            XCTAssertFalse(reason.lowercased().contains("point"))
            XCTAssertFalse(reason.contains("\u{2014}"))
        }
    }
}
