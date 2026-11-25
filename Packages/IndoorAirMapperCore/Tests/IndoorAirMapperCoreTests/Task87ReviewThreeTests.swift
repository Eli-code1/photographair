import XCTest
import simd
@testable import IndoorAirMapperCore

/// The third review of task 87 (task-87-review-3.md), fixed on task 96's branch.
final class Task87ReviewThreeTests: XCTestCase {
    private func inCeiling(x: Float, z: Float = 0, width: Float, height: Float, grille: Double?, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    private func onWall(z: Float, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: -2, y: 0.3, z: z), normal: CodableVector3(x: 1, y: 0, z: 0),
            widthMeters: 0.20, heightMeters: 0.12, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 0, y: 0, z: 1)
        )
    }

    // MARK: N1. Only what the list folded into a row is settled with it

    func testTheXOnATileNeverSettlesTheDiffuserTappedInsideIt() {
        let tile = inCeiling(x: 0, width: 0.6, height: 0.6, grille: nil, sightings: 40)
        let diffuser = inCeiling(x: 0, width: 0.3, height: 0.3, grille: nil, sightings: 20)
        XCTAssertEqual(HVACCandidateSelection.foldedInto(tile, among: [tile, diffuser], rules: nil, marked: [diffuser.id]).map(\.id), [],
                       "a tapped vent is always kept")
    }

    func testTwoRegistersThirtyCentimetersApartAreTwoRows() {
        let first = onWall(z: 0, sightings: 30)
        let second = onWall(z: 0.3, sightings: 20)
        let selection = HVACCandidateSelection.select([first, second], rules: nil)
        XCTAssertEqual(Set(selection.kept.map(\.id)), [first.id, second.id], "two rows")
        XCTAssertEqual(HVACCandidateSelection.foldedInto(first, among: [first, second], rules: nil).map(\.id), [])
        XCTAssertEqual(HVACCandidateSelection.foldedInto(second, among: [first, second], rules: nil).map(\.id), [])
    }

    func testEveryPartOfAFourPartRegisterIsSettledWithItsRow() throws {
        let parts = (0..<4).map { inCeiling(x: Float($0) * 0.15, width: 0.17, height: 0.07, grille: 0.64, sightings: 50 - $0) }
        let elsewhere = inCeiling(x: 2.5, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let all = parts + [elsewhere]
        let row = try XCTUnwrap(HVACCandidateSelection.select(all, rules: nil).kept.first { $0.id == parts[0].id })
        XCTAssertEqual(row.widthMeters, 0.62, accuracy: 0.005, "the row is the whole register")
        XCTAssertEqual(Set(HVACCandidateSelection.foldedInto(row, among: all, rules: nil).map(\.id)), Set(parts.dropFirst().map(\.id)))
    }
}
