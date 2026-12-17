import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 36: the grille score and the number of sightings count by degree.
final class HVACCandidateScoreByDegreeTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
    private let scorer = HVACCandidateScorer()

    private func onWall(grille: Double?, sightings: Int = 10) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 0, y: 2.2, z: -1.49), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.32, heightMeters: 0.14, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    func testTheGrillePointsRiseStraightFromTwentyToFifty() {
        XCTAssertNil(scorer.score(onWall(grille: nil), context: room).components["grilleStructure"])
        XCTAssertNil(scorer.score(onWall(grille: 0.10), context: room).components["grilleStructure"])
        XCTAssertNil(scorer.score(onWall(grille: 0.20), context: room).components["grilleStructure"])
        XCTAssertEqual(scorer.score(onWall(grille: 0.35), context: room).components["grilleStructure"], 5)
        XCTAssertEqual(scorer.score(onWall(grille: 0.37), context: room).components["grilleStructure"], 6)
        XCTAssertEqual(scorer.score(onWall(grille: 0.46), context: room).components["grilleStructure"], 9)
        XCTAssertEqual(scorer.score(onWall(grille: 0.50), context: room).components["grilleStructure"], 10)
        XCTAssertEqual(scorer.score(onWall(grille: 0.90), context: room).components["grilleStructure"], 10)
    }

    func testSightingsCountByDegreeUpToThirty() {
        XCTAssertEqual(scorer.score(onWall(grille: 0.4, sightings: 4), context: room).components["seenOften"], 2)
        XCTAssertEqual(scorer.score(onWall(grille: 0.4, sightings: 15), context: room).components["seenOften"], 7)
        XCTAssertEqual(scorer.score(onWall(grille: 0.4, sightings: 30), context: room).components["seenOften"], 15)
        XCTAssertEqual(scorer.score(onWall(grille: 0.4, sightings: 154), context: room).components["seenOften"], 15)
    }

    func testACandidateSeenOneHundredTimesScoresAboveOneSeenFiveTimes() {
        let often = scorer.score(onWall(grille: 0.4, sightings: 100), context: room)
        let seldom = scorer.score(onWall(grille: 0.4, sightings: 5), context: room)
        XCTAssertGreaterThan(often.total, seldom.total)
    }

    /// The owner's wooden floor register: 0.31 by 0.07 m, grille 0.46. The register rule of task 33b now
    /// takes a grille of 0.35, and a register's short side is not "too small".
    func testAFloorRegisterWithAGrilleOfThirtyFiveIsARegisterAndNotTooSmall() {
        let register = HVACCandidate(
            center: CodableVector3(x: 0.5, y: 0.07, z: -1.4), normal: CodableVector3(x: 0, y: 1, z: 0),
            widthMeters: 0.31, heightMeters: 0.07, observationCount: 154, positionSpreadMeters: 0.03,
            meanPlaneFitErrorMeters: 0.01, meanGrilleScore: 0.46, firstSeen: 0, lastSeen: 60, status: .stable
        )
        let score = scorer.score(register, context: room)
        XCTAssertEqual(score.components["onFloor"], 0)
        XCTAssertNil(score.components["tooSmall"])
        XCTAssertNotEqual(score.level, .low)

        var weakGrille = register
        weakGrille.meanGrilleScore = 0.34
        XCTAssertEqual(scorer.score(weakGrille, context: room).components["onFloor"], -40)
    }
}
