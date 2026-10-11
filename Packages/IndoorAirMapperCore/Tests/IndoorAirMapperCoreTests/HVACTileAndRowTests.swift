import XCTest
@testable import IndoorAirMapperCore

/// Task 55 (review B, I1 and I2). All candidates are made up.
/// I1: a 24 inch square diffuser whose inner core is seen too is not a tile around the core. The
/// tile is set aside for a smaller candidate inside it only when the tile has no grille structure
/// and the smaller one has one; when the larger has the grille, the smaller is its part.
/// I2: plain tiles that touch in a row are not one candidate meters long.
final class HVACTileAndRowTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.7)

    private func inCeiling(x: Float, z: Float = 0, width: Float, height: Float, grille: Double?, sightings: Int = 12) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    private func list(_ candidates: [HVACCandidate]) -> HVACCandidateList {
        HVACCandidateListBuilder.build(candidates: candidates, context: room, annotations: RoomAnnotations(roomID: UUID()))
    }

    func testTheGrilleStructureScoreIsTheChosenOne() {
        XCTAssertEqual(HVACDetectionConstants.grilleStructureMinimumScore, 0.3)
    }

    // MARK: I1

    func testASquareDiffuserWithItsCoreStaysAtItsFullSize() throws {
        let diffuser = inCeiling(x: 0, width: 0.6, height: 0.6, grille: 0.7, sightings: 20)
        let core = inCeiling(x: 0.01, width: 0.35, height: 0.35, grille: 0.6, sightings: 25)
        let selection = HVACCandidateSelection.select([diffuser, core], rules: nil)
        let kept = try XCTUnwrap(selection.kept.first)
        XCTAssertEqual(selection.kept.count, 1)
        XCTAssertEqual(kept.id, diffuser.id)
        XCTAssertEqual(kept.widthMeters, 0.6, accuracy: 0.001)
        XCTAssertEqual(kept.heightMeters, 0.6, accuracy: 0.001)
        XCTAssertEqual(selection.setAside, [HVACSetAsideCandidate(candidate: core, reason: .partOfAnother)])
    }

    func testAPlainTileAroundASlotGivesTheSlot() {
        let tile = inCeiling(x: 0, width: 0.6, height: 0.6, grille: 0.1, sightings: 30)
        let slot = inCeiling(x: 0, width: 0.5, height: 0.05, grille: 0.55, sightings: 8)
        let selection = HVACCandidateSelection.select([tile, slot], rules: nil)
        XCTAssertEqual(selection.kept.map(\.id), [slot.id])
        XCTAssertEqual(selection.setAside, [HVACSetAsideCandidate(candidate: tile, reason: .ceilingTileAroundAnother)])
    }

    func testWhenBothHaveAGrilleTheLargerStays() {
        let outer = inCeiling(x: 0, width: 0.6, height: 0.6, grille: 0.35, sightings: 10)
        let inner = inCeiling(x: 0, width: 0.4, height: 0.4, grille: 0.8, sightings: 40)
        let selection = HVACCandidateSelection.select([outer, inner], rules: nil)
        XCTAssertEqual(selection.kept.map(\.id), [outer.id])
        XCTAssertEqual(selection.kept.first?.widthMeters ?? 0, 0.6, accuracy: 0.001)
    }
}
