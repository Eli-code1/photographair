import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 36: what the detection writes to hvac-candidates.json. Candidates the rules set aside are
/// not deleted: they are kept as seen but not shown, with the reason.
final class HVACCandidateFileContentsTests: XCTestCase {
    private func geometry() throws -> RoomGeometry {
        let dresser = try AirflowTestRooms.object("storage", center: SIMD3(1.75, 0.4, 0), size: SIMD3(0.5, 0.8, 1.0))
        return RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), objects: [dresser], capturedAt: AirflowTestRooms.date)
    }

    private func candidate(_ center: SIMD3<Float>, normal: SIMD3<Float>, status: HVACCandidateStatus = .stable, lastSeen: TimeInterval = 5) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal), widthMeters: 0.3, heightMeters: 0.2,
            observationCount: status == .stable ? 10 : 2, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005,
            meanGrilleScore: 0.6, firstSeen: 0, lastSeen: lastSeen, status: status
        )
    }

    func testASetAsideCandidateIsKeptAsSeenButNotShownWithItsReason() throws {
        let fan = candidate(SIMD3(0, 2.47, 0), normal: SIMD3(0, -1, 0))
        let drawer = candidate(SIMD3(1.49, 0.5, 0.1), normal: SIMD3(-1, 0, 0))
        let glimpse = candidate(SIMD3(-1, 2.2, -1.49), normal: SIMD3(0, 0, 1), status: .tracking)
        let contents = HVACCandidateFileContents.make(published: [fan, drawer], notStable: [glimpse], carriedUnshown: [], rules: HVACCandidateRoomRules(geometry: try geometry()))

        XCTAssertEqual(contents.shown, [fan])
        XCTAssertEqual(contents.unshown.map(\.id), [drawer.id, glimpse.id])
        XCTAssertTrue(contents.unshown.allSatisfy { $0.status == .seenNotShown })
        XCTAssertEqual(contents.unshown.map(\.setAsideReason), [.onFurniture, .notSeenEnough])
        // Kept as it was measured.
        XCTAssertEqual(contents.unshown.first?.normal, drawer.normal)
    }

    /// Task 33b kept a candidate as unshown and later, stable, also as shown. Each is kept once.
    func testACandidateThatBecameStableIsNotAlsoKeptAsUnshown() {
        let fan = candidate(SIMD3(0, 2.47, 0), normal: SIMD3(0, -1, 0))
        var earlier = fan
        earlier.status = .seenNotShown
        let contents = HVACCandidateFileContents.make(published: [fan], notStable: [], carriedUnshown: [earlier], rules: nil)
        XCTAssertEqual(contents.shown.map(\.id), [fan.id])
        XCTAssertTrue(contents.unshown.isEmpty)
    }

    func testWithoutARoomModelEveryStableCandidateIsShownAsBefore() {
        let drawer = candidate(SIMD3(1.49, 0.5, 0.1), normal: SIMD3(-1, 0, 0))
        let contents = HVACCandidateFileContents.make(published: [drawer], notStable: [], carriedUnshown: [], rules: nil)
        XCTAssertEqual(contents.shown, [drawer])
    }

    func testAtMostTwoHundredAreKeptTheMostRecentlySeenFirst() {
        let glimpses = (0..<250).map { candidate(SIMD3(Float($0) * 0.01, 1, 0), normal: SIMD3(0, 0, 1), status: .tracking, lastSeen: TimeInterval($0)) }
        let contents = HVACCandidateFileContents.make(published: [], notStable: glimpses, carriedUnshown: [], rules: nil)
        XCTAssertEqual(contents.unshown.count, HVACAnswerLearningConstants.maximumUnshownCandidatesKept)
        XCTAssertEqual(contents.unshown.first?.lastSeen, 249)
    }

    /// Task b98 counts a candidate's times from a moment of this launch, so a candidate carried
    /// from an earlier launch (or an older file with the iPad's uptime) can hold a larger lastSeen
    /// than this launch's. This launch's candidates still come first, so the cap drops the carried.
    func testThisLaunchsCandidatesComeBeforeCarriedOnesWhateverTheirTimes() {
        let fresh = (0..<150).map { candidate(SIMD3(Float($0) * 0.01, 1, 0), normal: SIMD3(0, 0, 1), status: .tracking, lastSeen: TimeInterval($0)) }
        let carried = (0..<150).map { index -> HVACCandidate in
            var old = candidate(SIMD3(Float(index) * 0.01, 2, 0), normal: SIMD3(0, 0, 1), status: .seenNotShown, lastSeen: 900_000 + TimeInterval(index))
            old.setAsideReason = .notSeenEnough
            return old
        }
        let contents = HVACCandidateFileContents.make(published: [], notStable: fresh, carriedUnshown: carried, rules: nil)
        let kept = Set(contents.unshown.map(\.id))
        XCTAssertEqual(contents.unshown.count, HVACAnswerLearningConstants.maximumUnshownCandidatesKept)
        XCTAssertTrue(fresh.allSatisfy { kept.contains($0.id) })
        XCTAssertEqual(contents.unshown.first?.lastSeen, 149)
        XCTAssertEqual(contents.unshown[150].lastSeen, 900_149)
    }

    /// A carried candidate seen again in this launch keeps its place among this launch's.
    func testACarriedCandidateSeenAgainCountsAsThisLaunchs() {
        let fresh = (0..<199).map { candidate(SIMD3(Float($0) * 0.01, 1, 0), normal: SIMD3(0, 0, 1), status: .tracking, lastSeen: TimeInterval($0) + 10) }
        var again = candidate(SIMD3(3, 1, 0), normal: SIMD3(0, 0, 1), status: .tracking, lastSeen: 1)
        var oldCopy = again
        oldCopy.status = .seenNotShown
        oldCopy.lastSeen = 900_000
        let other = candidate(SIMD3(3, 2, 0), normal: SIMD3(0, 0, 1), status: .seenNotShown, lastSeen: 900_001)
        again.status = .tracking
        let contents = HVACCandidateFileContents.make(published: [], notStable: fresh + [again], carriedUnshown: [other, oldCopy], rules: nil)
        let kept = Set(contents.unshown.map(\.id))
        XCTAssertTrue(kept.contains(again.id))
        XCTAssertFalse(kept.contains(other.id))
    }
}
