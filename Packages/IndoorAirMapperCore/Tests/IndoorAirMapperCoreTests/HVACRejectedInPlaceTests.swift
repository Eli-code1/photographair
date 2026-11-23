import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b119: a row answered Not a Vent stays at its place with its picture crossed out.
final class HVACRejectedInPlaceTests: XCTestCase {
    private func candidate(x: Float) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(SIMD3(x, 2.5, 0)), normal: CodableVector3(SIMD3(0, -1, 0)), widthMeters: 0.3, heightMeters: 0.3,
            observationCount: 20, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.6,
            firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    private func list() throws -> HVACCandidateList {
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 6, length: 3, height: 2.5), objects: [],
            capturedAt: AirflowTestRooms.date
        )
        return HVACCandidateListBuilder.build(
            candidates: [candidate(x: -2), candidate(x: 0), candidate(x: 2)],
            context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry
        )
    }

    func testTheRowAnsweredNotAVentComesBackToItsPlace() throws {
        let before = try list()
        let rows = before.likely + before.lessLikely
        XCTAssertEqual(rows.count, 3)
        let answered = rows[1]
        var places = HVACRejectedInPlace()
        places.remember(answered.id, in: before)

        // What the list builder does with it after the answer: a row rejected before, in Others.
        var after = before
        after.likely.removeAll { $0.id == answered.id }
        after.lessLikely.removeAll { $0.id == answered.id }
        var rejected = answered
        rejected.rejectedBefore = UUID()
        after.lessLikely.append(rejected)

        let shown = places.apply(to: after)
        XCTAssertEqual((shown.likely + shown.lessLikely).map(\.id), rows.map(\.id))
        XCTAssertNotNil((shown.likely + shown.lessLikely)[1].rejectedBefore)
        XCTAssertEqual(shown.count, 2, "a row answered Not a Vent is not counted as a possible vent")
    }

    func testBringBackLetsTheListPlaceTheRow() throws {
        let before = try list()
        let answered = (before.likely + before.lessLikely)[0]
        var places = HVACRejectedInPlace()
        places.remember(answered.id, in: before)
        places.forget(answered.id)
        XCTAssertFalse(places.contains(answered.id))
        XCTAssertEqual(places.apply(to: before), before)
    }

    func testARowThatIsNoLongerRejectedIsLeftAlone() throws {
        let before = try list()
        let answered = (before.likely + before.lessLikely)[2]
        var places = HVACRejectedInPlace()
        places.remember(answered.id, in: before)
        XCTAssertEqual(places.apply(to: before), before, "only a row that the list shows as rejected moves")
    }

    /// Review finding 7: likely A, B, C; B answered Not a Vent, then A answered Vent and gone. B stays above C.
    func testTheRowStaysAboveTheRowsItWasAboveWhenARowAboveItLeaves() throws {
        let built = try list()
        let rows = built.likely + built.lessLikely
        XCTAssertEqual(rows.count, 3)
        let (a, b, c) = (rows[0], rows[1], rows[2])
        var places = HVACRejectedInPlace()
        places.remember(b.id, in: HVACCandidateList(likely: [a, b, c]))
        var rejected = b
        rejected.rejectedBefore = UUID()
        let shown = places.apply(to: HVACCandidateList(likely: [c], lessLikely: [rejected]))
        XCTAssertEqual(shown.likely.map(\.id), [b.id, c.id])
        XCTAssertEqual(shown.lessLikely, [])
    }
}
