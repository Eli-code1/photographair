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
}
