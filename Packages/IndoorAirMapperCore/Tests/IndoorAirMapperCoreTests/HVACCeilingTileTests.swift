import XCTest
@testable import IndoorAirMapperCore

/// Task 41, point 6: a ceiling tile is not the vent in it. In a suspended ceiling the rectangle
/// search finds the tile around a slot diffuser more easily than the slot. All candidates are
/// made up; the sizes are those of the usual tiles (600 mm and 2 feet).
final class HVACCeilingTileTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.7)

    /// In the ceiling, facing down, the width along x.
    private func inCeiling(x: Float, z: Float, width: Float, height: Float, grille: Double? = 0.1, sightings: Int = 12) -> HVACCandidate {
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

    func testTheSizesOfATile() {
        XCTAssertTrue(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 0.6, height: 0.6)))
        XCTAssertTrue(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 0.56, height: 0.64)))
        XCTAssertTrue(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 1.2, height: 0.6)))
        XCTAssertTrue(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 0.6, height: 1.16)))
        XCTAssertFalse(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 0.45, height: 0.43)))
        XCTAssertFalse(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 0.6, height: 0.9)))
        XCTAssertFalse(HVACCeilingTile.hasTileSides(inCeiling(x: 0, z: 0, width: 0.3, height: 0.3)))
    }

    func testASlotInsideATileIsShownAndTheTileIsSetAside() {
        let tile = inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, sightings: 30)
        let slot = inCeiling(x: 0.02, z: 0.1, width: 0.5, height: 0.05, grille: 0.55, sightings: 8)
        let selection = HVACCandidateSelection.select([tile, slot], rules: nil)
        XCTAssertEqual(selection.kept.map(\.id), [slot.id])
        XCTAssertEqual(selection.setAside, [HVACSetAsideCandidate(candidate: tile, reason: .ceilingTileAroundAnother)])
        let shown = list([tile, slot])
        XCTAssertEqual((shown.likely + shown.lessLikely).map(\.id), [slot.id])
    }

    func testAThingBesideATileIsNotInIt() {
        let tile = inCeiling(x: 0, z: 0, width: 0.6, height: 0.6)
        let beside = inCeiling(x: 0.5, z: 0, width: 0.3, height: 0.3, grille: 0.6)
        XCTAssertEqual(Set(HVACCandidateSelection.select([tile, beside], rules: nil).kept.map(\.id)), [tile.id, beside.id])
    }

    func testATileAloneWithoutAGrilleLosesPointsByDegreeAndStays() {
        let plain = HVACCandidateScorer().score(inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, grille: 0.1), context: room)
        XCTAssertEqual(plain.components["ceilingTile"], -50)
        let some = HVACCandidateScorer().score(inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, grille: 0.35), context: room)
        XCTAssertEqual(some.components["ceilingTile"], -25)
        let unknown = HVACCandidateScorer().score(inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, grille: nil), context: room)
        XCTAssertEqual(unknown.components["ceilingTile"], -50)
        let shown = list([inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, grille: 0.1, sightings: 30)])
        XCTAssertEqual(shown.lessLikely.count, 1, "never removed, only less likely")
    }

    /// An eggcrate return or a square diffuser of the size of a tile is real.
    func testATileAloneWithAGrilleLosesNothing() {
        let eggcrate = HVACCandidateScorer().score(inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, grille: 0.5), context: room)
        XCTAssertNil(eggcrate.components["ceilingTile"])
        XCTAssertEqual(list([inCeiling(x: 0, z: 0, width: 0.6, height: 0.6, grille: 0.6)]).likely.count, 1)
    }

    func testOnlyTheCeilingCounts() {
        var onWall = inCeiling(x: 0, z: 0, width: 0.6, height: 0.6)
        onWall.center = CodableVector3(x: 0, y: 2.4, z: -2)
        onWall.normal = CodableVector3(x: 0, y: 0, z: 1)
        XCTAssertNil(HVACCandidateScorer().score(onWall, context: room).components["ceilingTile"])
    }

    /// His office: the camera found the tiles around the slot, not the slot. One vent, one row.
    func testFiveTilesAroundOneSlotAreNotFiveRows() {
        let slot = inCeiling(x: 0, z: 0, width: 1.1, height: 0.05, grille: 0.55, sightings: 10)
        let tiles = [
            // The long tile the slot is in.
            inCeiling(x: 0, z: 0, width: 1.2, height: 0.6, sightings: 30),
            // Two tiles in a row beside it: one tile of 1.2 m for the part union of task 40.
            inCeiling(x: -0.3, z: 0.6, width: 0.6, height: 0.6, sightings: 20),
            inCeiling(x: 0.3, z: 0.6, width: 0.6, height: 0.6, sightings: 14),
            // Two more at the ends.
            inCeiling(x: -0.9, z: -0.6, width: 0.6, height: 0.6, sightings: 30),
            inCeiling(x: 0.9, z: -0.6, width: 0.6, height: 0.6, sightings: 9),
        ]
        let shown = list(tiles + [slot])
        XCTAssertEqual(shown.likely.map(\.id), [slot.id], "the first list shows the slot alone")
        XCTAssertEqual(shown.lessLikely.count, 3, "the tile around the slot is set aside, two tiles in a row are one")
        XCTAssertTrue(shown.setAside.contains(HVACSetAsideCandidate(candidate: tiles[0], reason: .ceilingTileAroundAnother)))
        XCTAssertTrue(shown.setAside.contains { $0.candidate.id == tiles[2].id && $0.reason == .partOfAnother })
        let joined = shown.lessLikely.first { $0.id == tiles[1].id }
        XCTAssertEqual(Double(joined?.candidate.widthMeters ?? 0), 1.2, accuracy: 0.01)
    }
}
