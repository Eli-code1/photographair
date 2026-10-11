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

    // MARK: I2

    func testThreePlainTilesInARowStayThreeAndLosePointsAsTiles() {
        let tiles = [-0.6, 0, 0.6].map { inCeiling(x: Float($0), width: 0.6, height: 0.6, grille: 0.1, sightings: 20) }
        let selection = HVACCandidateSelection.select(tiles, rules: nil)
        XCTAssertEqual(Set(selection.kept.map(\.id)), Set(tiles.map(\.id)))
        XCTAssertTrue(selection.kept.allSatisfy { abs($0.widthMeters - 0.6) < 0.001 })
        let shown = list(tiles)
        XCTAssertEqual(shown.lessLikely.count, 3)
        XCTAssertTrue(shown.lessLikely.allSatisfy { $0.score.components["ceilingTile"] == -50 })
    }

    func testFourPlainTilesInARowGiveNothingLongerThanTheSizeLimit() {
        let tiles = [-0.9, -0.3, 0.3, 0.9].map { inCeiling(x: Float($0), width: 0.6, height: 0.6, grille: nil, sightings: 20) }
        let kept = HVACCandidateSelection.select(tiles, rules: nil).kept
        XCTAssertFalse(kept.contains { max($0.widthMeters, $0.heightMeters) > HVACDetectionConstants.maximumPlausibleSideMeters })
    }

    func testTwoSlatGroupsOfARegisterStillJoin() throws {
        let left = inCeiling(x: 0.425, width: 0.17, height: 0.07, grille: 0.64, sightings: 50)
        let right = inCeiling(x: 0.575, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let selection = HVACCandidateSelection.select([left, right], rules: nil)
        XCTAssertEqual(selection.kept.count, 1)
        XCTAssertEqual(try XCTUnwrap(selection.kept.first).widthMeters, 0.32, accuracy: 0.005)
    }

    func testSmallPlainPartsStillJoinUnderTheSizeLimit() throws {
        let left = inCeiling(x: 0.0, width: 0.3, height: 0.1, grille: 0.1, sightings: 20)
        let right = inCeiling(x: 0.32, width: 0.3, height: 0.1, grille: 0.1, sightings: 10)
        let selection = HVACCandidateSelection.select([left, right], rules: nil)
        XCTAssertEqual(selection.kept.count, 1)
        XCTAssertEqual(try XCTUnwrap(selection.kept.first).widthMeters, 0.62, accuracy: 0.005)
    }

    func testSmallPlainPartsPastTheSizeLimitAreNotJoined() {
        let parts = (0..<5).map { inCeiling(x: Float($0) * 0.4, width: 0.4, height: 0.1, grille: 0.1, sightings: 20) }
        let kept = HVACCandidateSelection.select(parts, rules: nil).kept
        XCTAssertEqual(kept.count, 5, "a union of 2 m is no vent")
    }

    func testGrilledPartsJoinedPastTheSizeLimitAreSetAsideAsTooLarge() {
        let parts = (0..<4).map { inCeiling(x: Float($0) * 0.5, width: 0.5, height: 0.1, grille: 0.6, sightings: 20 + $0) }
        let selection = HVACCandidateSelection.select(parts, rules: nil)
        XCTAssertTrue(selection.kept.isEmpty)
        XCTAssertEqual(selection.setAside.filter { $0.reason == .tooLarge }.count, 1)
    }
}
