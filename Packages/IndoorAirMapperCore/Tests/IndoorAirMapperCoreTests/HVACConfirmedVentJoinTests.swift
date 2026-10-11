import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 65 (review C, finding 5 of Q3): once a vent is confirmed or placed, the listed candidates
/// within 0.35 m of it, centre to centre, are the same vent seen again. They are set aside as
/// joined with a confirmed vent: not shown, and kept in hvac-candidates.json with that reason. The
/// review's numbers, as offsets only: the slider register's second candidate lay 0.28 m from the
/// saved vent, the wall-foot register's detector candidate 0.05 m.
final class HVACConfirmedVentJoinTests: XCTestCase {
    private func candidate(_ center: SIMD3<Float>, count: Int = 10) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(SIMD3(0, 1, 0)), widthMeters: 0.3, heightMeters: 0.2,
            observationCount: count, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005,
            meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    private let slider = SIMD3<Float>(-1.7, 0.0, -0.06)
    private let wallFoot = SIMD3<Float>(0.08, 0.075, 2.32)

    func testCandidatesWithinThirtyFiveCentimetresOfAConfirmedVentAreJoinedWithIt() {
        let second = candidate(slider + SIMD3(0, 0, -0.28))
        let duplicate = candidate(wallFoot + SIMD3(0.03, 0.02, -0.035))
        let justInside = candidate(slider + SIMD3(0.34, 0, 0))
        let justOutside = candidate(slider + SIMD3(0.36, 0, 0))
        let elsewhere = candidate(SIMD3(1, 2.4, 0))
        let split = HVACConfirmedVentJoin.split([second, duplicate, justInside, justOutside, elsewhere], ventCenters: [slider, wallFoot])
        XCTAssertEqual(split.kept.map(\.id), [justOutside.id, elsewhere.id])
        XCTAssertEqual(split.joined.map(\.id), [second.id, duplicate.id, justInside.id])
        XCTAssertEqual(HVACConfirmedVentJoin.radiusMeters, 0.35)
        // No vent, nothing joined.
        XCTAssertEqual(HVACConfirmedVentJoin.split([second], ventCenters: []).kept, [second])
    }

    func testTheFileKeepsThemAsSeenButNotShownWithTheReason() throws {
        let second = candidate(slider + SIMD3(0, 0, -0.28), count: 77)
        let other = candidate(SIMD3(1, 2.4, 0))
        let contents = HVACCandidateFileContents.make(
            published: [other], notStable: [], carriedUnshown: [], rules: nil, joinedWithConfirmedVent: [second]
        )
        XCTAssertEqual(contents.shown.map(\.id), [other.id])
        XCTAssertEqual(contents.unshown.map(\.id), [second.id])
        XCTAssertEqual(contents.unshown.first?.status, .seenNotShown)
        XCTAssertEqual(contents.unshown.first?.setAsideReason, .joinedWithConfirmedVent)
        XCTAssertEqual(contents.unshown.first?.observationCount, 77, "kept as it was measured")

        let data = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: UUID(), candidates: contents.shown, unshownCandidates: contents.unshown))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"setAsideReason\" : \"joinedWithConfirmedVent\""))
        XCTAssertEqual(try HVACCandidatesDocument.decode(from: data).unshownCandidates.first?.setAsideReason, .joinedWithConfirmedVent)

        // Saved again: the reason stays, also when the candidate comes back as carried.
        let again = HVACCandidateFileContents.make(published: [other], notStable: [], carriedUnshown: contents.unshown, rules: nil)
        XCTAssertEqual(again.unshown.first?.setAsideReason, .joinedWithConfirmedVent)
    }
}
