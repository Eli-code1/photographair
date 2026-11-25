import XCTest
@testable import IndoorAirMapperCore

/// Review of task 91, finding 7, follow-up: a candidate brought back (Bring Back on a dismissal or a Not a Vent) stayed
/// offered only on the screen where it was brought back; the next opening of the list filtered it again, since task 89
/// offers only what the vent model saw at least twice. Now the candidate itself says so in hvac-candidates.json. It is
/// not a scan mark: a tapped vent is saved as it was when the scan ends, a brought-back candidate is only offered.
final class HVACBroughtBackTests: XCTestCase {
    private func rectangleOnly() -> HVACCandidate {
        HVACCandidate(
            id: UUID(), center: CodableVector3(SIMD3(0, 2.2, 0)), normal: CodableVector3(SIMD3(0, -1, 0)), widthMeters: 0.3,
            heightMeters: 0.2, observationCount: 7, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005,
            meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    func testACandidateBroughtBackIsOfferedAtEveryOpening() {
        var candidate = rectangleOnly()
        XCTAssertTrue(HVACCandidateOffer.offered([candidate], marked: []).isEmpty)
        candidate.broughtBack = true
        XCTAssertEqual(HVACCandidateOffer.offered([candidate], marked: []).map(\.id), [candidate.id])
    }

    func testBringingBackADismissedCandidateMarksIt() {
        let candidate = rectangleOnly()
        var dismissed = [candidate]
        var candidates: [HVACCandidate] = []
        HVACDismissedCandidates.bringBack(candidate.id, from: &dismissed, into: &candidates)
        XCTAssertTrue(dismissed.isEmpty)
        XCTAssertEqual(candidates.first?.broughtBack, true)
    }

    func testTheMarkIsKeptInTheFileAndLeftOutWhenNotSet() throws {
        var candidate = rectangleOnly()
        let plain = String(decoding: try JSONEncoder().encode(candidate), as: UTF8.self)
        XCTAssertFalse(plain.contains("broughtBack"), "older readers see nothing new")
        candidate.broughtBack = true
        let read = try JSONDecoder().decode(HVACCandidate.self, from: try JSONEncoder().encode(candidate))
        XCTAssertEqual(read.broughtBack, true)
    }
    // MARK: - The vent search writes its own copy

    func testTheFlagCarriesOverWhenTheVentSearchWritesItsOwnCopy() {
        // The tracker's copy of a candidate that was brought back has no flag. The file it replaces had it.
        var onDisk = rectangleOnly()
        onDisk.broughtBack = true
        let other = rectangleOnly()
        let before = HVACCandidatesDocument(roomID: UUID(), candidates: [onDisk, other])
        let flagged = HVACBroughtBack.flaggedIDs(in: before)
        XCTAssertEqual(flagged, [onDisk.id])

        var trackersCopy = onDisk
        trackersCopy.broughtBack = nil
        trackersCopy.observationCount += 3
        let unshownCopy = { () -> HVACCandidate in var copy = trackersCopy; copy.status = .seenNotShown; return copy }()
        let written = HVACBroughtBack.carryOver(flagged, into: HVACCandidatesDocument(roomID: before.roomID, candidates: [trackersCopy, other], unshownCandidates: []))
        XCTAssertEqual(written.candidates.first { $0.id == onDisk.id }?.broughtBack, true)
        XCTAssertEqual(written.candidates.first { $0.id == onDisk.id }?.observationCount, trackersCopy.observationCount, "the rest is the new copy")
        XCTAssertNil(written.candidates.first { $0.id == other.id }?.broughtBack)
        let unshown = HVACBroughtBack.carryOver(flagged, into: HVACCandidatesDocument(roomID: before.roomID, candidates: [], unshownCandidates: [unshownCopy]))
        XCTAssertEqual(unshown.unshownCandidates.first?.broughtBack, true)
    }

    func testAFlagInTheNewCopyIsKeptAndCounted() {
        var candidate = rectangleOnly()
        candidate.broughtBack = true
        let document = HVACCandidatesDocument(roomID: UUID(), candidates: [candidate])
        XCTAssertEqual(HVACBroughtBack.carryOver([], into: document).candidates.first?.broughtBack, true)
        XCTAssertEqual(HVACBroughtBack.flaggedIDs(in: document), [candidate.id])
    }
}
