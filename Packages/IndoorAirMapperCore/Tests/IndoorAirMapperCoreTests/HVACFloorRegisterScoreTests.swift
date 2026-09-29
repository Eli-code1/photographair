import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 33b ruling: a floor register (a rectangle on the floor with a grille and the size of a
/// register) is not penalized for being on the floor. Floor tiles, mats, and rugs still are.
final class HVACFloorRegisterScoreTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 3)
    private let scorer = HVACCandidateScorer()

    private func onFloor(width: Float, height: Float, grille: Double?) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 1, y: 0.01, z: 1), normal: CodableVector3(x: 0, y: 1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    func testAFloorRegisterWithAGrilleIsAtLeastMedium() {
        let register = scorer.score(onFloor(width: 0.42, height: 0.11, grille: 0.8), context: room)
        XCTAssertEqual(register.components["onFloor"], 0)
        XCTAssertEqual(register.surfaceContext, .floor)
        XCTAssertNotEqual(register.level, .low)
    }

    func testARugAndATileWithoutAGrilleStayLow() {
        let rug = scorer.score(onFloor(width: 1.2, height: 0.8, grille: nil), context: room)
        let tile = scorer.score(onFloor(width: 0.3, height: 0.3, grille: 0.2), context: room)
        XCTAssertEqual(rug.components["onFloor"], -40)
        XCTAssertEqual(tile.components["onFloor"], -40)
        XCTAssertEqual(rug.level, .low)
        XCTAssertEqual(tile.level, .low)
    }

    /// Outside the register size a grille does not help: a large grated panel on the floor keeps
    /// the penalty, and so does a narrow strip.
    func testOutsideTheRegisterSizeTheFloorPenaltyStays() {
        XCTAssertEqual(scorer.score(onFloor(width: 0.9, height: 0.3, grille: 0.8), context: room).components["onFloor"], -40)
        XCTAssertEqual(scorer.score(onFloor(width: 0.4, height: 0.04, grille: 0.8), context: room).components["onFloor"], -40)
        XCTAssertEqual(scorer.score(onFloor(width: 0.4, height: 0.4, grille: 0.8), context: room).components["onFloor"], -40)
    }

    func testTheFurnitureHeightPenaltyIsUnchanged() {
        var table = onFloor(width: 0.42, height: 0.11, grille: 0.8)
        table.center = CodableVector3(x: 1, y: 0.75, z: 1)
        XCTAssertEqual(scorer.score(table, context: room).components["furnitureHeightSurface"], -30)
    }

    func testTheNumbersAreInTheConstants() {
        XCTAssertEqual(HVACDetectionConstants.floorRegisterLongerSideMeters, 0.15...0.60)
        XCTAssertEqual(HVACDetectionConstants.floorRegisterShorterSideMeters, 0.05...0.35)
        XCTAssertEqual(HVACDetectionConstants.floorRegisterMinimumGrilleScore, 0.35)
    }
}
