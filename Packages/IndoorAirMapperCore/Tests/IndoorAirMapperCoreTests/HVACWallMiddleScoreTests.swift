import XCTest
@testable import IndoorAirMapperCore

/// Task 40, the controller's choice from common practice: grilles sit high or low in a wall. A
/// candidate in a wall between 0.5 m above the floor and 0.5 m under the ceiling loses 10 points,
/// unless its grille score is 0.5 or more. It is not removed.
final class HVACWallMiddleScoreTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.43)
    private let scorer = HVACCandidateScorer()

    private func onWall(at height: Float, grille: Double = 0.14, normal: CodableVector3 = CodableVector3(x: 0, y: 0, z: 1)) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 0, y: height, z: -1.49), normal: normal,
            widthMeters: 0.5, heightMeters: 0.4, observationCount: 4, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    /// The owner's framed pictures hang 1.75 to 1.85 m up, the light switch at 1.07 m.
    func testAPictureOrASwitchInTheMiddleOfAWallLosesTenPoints() {
        XCTAssertEqual(scorer.score(onWall(at: 1.80), context: room).components["middleOfWall"], -10)
        XCTAssertEqual(scorer.score(onWall(at: 1.07), context: room).components["middleOfWall"], -10)
    }

    /// The owner's return is 2.24 m up under a ceiling of 2.43 m.
    func testAGrilleHighOrLowInTheWallLosesNothing() {
        XCTAssertNil(scorer.score(onWall(at: 2.24), context: room).components["middleOfWall"])
        XCTAssertNil(scorer.score(onWall(at: 0.30), context: room).components["middleOfWall"])
    }

    func testAClearGrilleInTheMiddleOfAWallLosesNothing() {
        XCTAssertNil(scorer.score(onWall(at: 1.50, grille: 0.5), context: room).components["middleOfWall"])
    }

    func testOnlyWallsCount() {
        let tableTop = onWall(at: 1.2, normal: CodableVector3(x: 0, y: 1, z: 0))
        XCTAssertNil(scorer.score(tableTop, context: room).components["middleOfWall"])
    }
}
