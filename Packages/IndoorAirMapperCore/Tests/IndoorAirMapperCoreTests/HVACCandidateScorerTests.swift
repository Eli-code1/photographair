import XCTest
import simd
@testable import IndoorAirMapperCore

final class HVACCandidateScorerTests: XCTestCase {
    private let scorer = HVACCandidateScorer()

    private func candidate(
        center: SIMD3<Float>,
        normal: SIMD3<Float>,
        width: Float,
        height: Float,
        observationCount: Int,
        positionSpread: Float,
        planeFitError: Float,
        grilleScore: Double? = nil
    ) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center),
            normal: CodableVector3(normal),
            widthMeters: width,
            heightMeters: height,
            observationCount: observationCount,
            positionSpreadMeters: positionSpread,
            meanPlaneFitErrorMeters: planeFitError,
            meanGrilleScore: grilleScore,
            firstSeen: 0,
            lastSeen: 5,
            status: observationCount >= HVACDetectionConstants.minimumStableObservations ? .stable : .tracking
        )
    }

    /// spec §104 ceiling fixture: 20 (rectangle) + 15 (stable) + 25 (ceiling) + 10 (plausible)
    /// + 10 (grille) + 5 (plane agreement) = 85, plus 3 since task 36 for 6 of 30 sightings.
    func testCeilingFixtureScoresEightyEightAndHigh() {
        let candidate = candidate(
            center: SIMD3(0, 2.95, 0),
            normal: SIMD3(0, -1, 0),
            width: 0.6,
            height: 0.6,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01,
            grilleScore: 0.8
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertEqual(score.total, 88)
        XCTAssertEqual(score.level, .high)
        XCTAssertEqual(score.surfaceContext, .ceiling)
        XCTAssertEqual(score.components, [
            "rectangleDetection": 20,
            "stableOverTime": 15,
            "seenOften": 3,
            "ceilingLocation": 25,
            "plausibleDimensions": 10,
            "grilleStructure": 10,
            "planeAgreement": 5,
        ])
    }

    func testTableSurfaceScoresLowAndFurnitureHeightContext() {
        let candidate = candidate(
            center: SIMD3(1, 0.75, 1),
            normal: SIMD3(0, 1, 0),
            width: 0.4,
            height: 0.3,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertEqual(score.level, .low)
        XCTAssertEqual(score.surfaceContext, .furnitureHeightSurface)
    }

    func testUpperWallScoresAtLeastMedium() {
        let candidate = candidate(
            center: SIMD3(2, 2.4, 0),
            normal: SIMD3(1, 0, 0),
            width: 0.5,
            height: 0.5,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertEqual(score.surfaceContext, .upperWall)
        XCTAssertGreaterThanOrEqual(score.total, HVACDetectionConstants.mediumConfidenceMinimumScore)
    }

    func testFloorRectangleScoresLow() {
        let candidate = candidate(
            center: SIMD3(0, 0.05, 0),
            normal: SIMD3(0, 1, 0),
            width: 0.5,
            height: 0.5,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertEqual(score.level, .low)
        XCTAssertEqual(score.surfaceContext, .floor)
        XCTAssertEqual(score.components["onFloor"], -40)
    }

    func testSingleObservationOnCeilingGetsNoStabilityPointsAndIsBelowHigh() {
        let candidate = candidate(
            center: SIMD3(0, 2.95, 0),
            normal: SIMD3(0, -1, 0),
            width: 0.6,
            height: 0.6,
            observationCount: 1,
            positionSpread: 0,
            planeFitError: 0.01
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertNil(score.components["stableOverTime"])
        XCTAssertNotEqual(score.level, .high)
    }

    func testTinySideTriggersTooSmallPenalty() {
        let candidate = candidate(
            center: SIMD3(0, 2.95, 0),
            normal: SIMD3(0, -1, 0),
            width: 0.05,
            height: 0.5,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertEqual(score.components["tooSmall"], -20)
    }

    func testMissingFloorAndCeilingGivesUnknownContextWithoutCrashing() {
        let candidate = candidate(
            center: SIMD3(0, 2.95, 0),
            normal: SIMD3(0, -1, 0),
            width: 0.6,
            height: 0.6,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01
        )

        let score = scorer.score(candidate, context: RoomSpatialContext())

        XCTAssertEqual(score.surfaceContext, .unknown)
        XCTAssertNil(score.components["ceilingLocation"])
        XCTAssertNil(score.components["highWallLocation"])
        XCTAssertNil(score.components["onFloor"])
        XCTAssertNil(score.components["furnitureHeightSurface"])
    }

    /// A zero-length normal carries no orientation at all. It must not be read as "wall-like"
    /// just because 0 happens to fall inside the wall-like Y range: no location factor should
    /// apply, and the surface context must be unknown rather than a guess.
    func testZeroVectorNormalGivesUnknownContextAndNoLocationFactors() {
        let candidate = candidate(
            center: SIMD3(0, 2.95, 0),
            normal: SIMD3(0, 0, 0),
            width: 0.6,
            height: 0.6,
            observationCount: 6,
            positionSpread: 0.05,
            planeFitError: 0.01
        )
        let context = RoomSpatialContext(floorY: 0, ceilingY: 3)

        let score = scorer.score(candidate, context: context)

        XCTAssertEqual(score.surfaceContext, .unknown)
        XCTAssertNil(score.components["ceilingLocation"])
        XCTAssertNil(score.components["highWallLocation"])
        XCTAssertNil(score.components["onFloor"])
        XCTAssertNil(score.components["furnitureHeightSurface"])
    }

    func testTotalStaysWithinZeroToOneHundredForRandomCandidates() {
        var generator = SeededGenerator(seed: 42)

        for _ in 0..<500 {
            let center = SIMD3<Float>(
                Float.random(in: -20...20, using: &generator),
                Float.random(in: -5...20, using: &generator),
                Float.random(in: -20...20, using: &generator)
            )
            let normal = SIMD3<Float>(
                Float.random(in: -3...3, using: &generator),
                Float.random(in: -3...3, using: &generator),
                Float.random(in: -3...3, using: &generator)
            )
            let width = Float.random(in: 0...5, using: &generator)
            let height = Float.random(in: 0...5, using: &generator)
            let observationCount = Int.random(in: 0...50, using: &generator)
            let positionSpread = Float.random(in: 0...2, using: &generator)
            let planeFitError = Float.random(in: 0...1, using: &generator)
            let grilleScore: Double? = Bool.random(using: &generator)
                ? Double.random(in: 0...1, using: &generator)
                : nil
            let hasFloorAndCeiling = Bool.random(using: &generator)
            let floorY: Float? = hasFloorAndCeiling ? Float.random(in: -1...1, using: &generator) : nil
            let ceilingY: Float? = hasFloorAndCeiling ? Float.random(in: 2...5, using: &generator) : nil

            let fuzzedCandidate = candidate(
                center: center,
                normal: normal,
                width: width,
                height: height,
                observationCount: observationCount,
                positionSpread: positionSpread,
                planeFitError: planeFitError,
                grilleScore: grilleScore
            )
            let context = RoomSpatialContext(floorY: floorY, ceilingY: ceilingY)

            let score = scorer.score(fuzzedCandidate, context: context)

            XCTAssertGreaterThanOrEqual(score.total, 0)
            XCTAssertLessThanOrEqual(score.total, 100)
        }
    }
}
