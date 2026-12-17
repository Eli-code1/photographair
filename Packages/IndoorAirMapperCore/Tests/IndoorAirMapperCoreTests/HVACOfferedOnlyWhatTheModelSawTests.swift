import XCTest
@testable import IndoorAirMapperCore

/// Task 89 (the owner's build 96 scan, 2026-11-24: "there were SOOOO many vent popups that I rejected in post"; then
/// "Seems like maybe we ought to just ditch or deprecate the rectangle finder here?"): of the 7 they rejected after the
/// scan, 5 came from Apple's rectangle search alone and 1 more the vent model saw once. The rectangle search stays as
/// a ruler (corners, size, slant of what the vent model finds) but finds nothing by itself: after the scan only what
/// the vent model saw at least twice is offered, plus whatever was tapped during the scan.
final class HVACOfferedOnlyWhatTheModelSawTests: XCTestCase {
    private func candidate(modelSightings: Int, look: Double? = nil) -> HVACCandidate {
        var c = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.4, z: 0), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.5, heightMeters: 0.3, observationCount: 27, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.2, firstSeen: 0, lastSeen: 1, status: .stable
        )
        c.seenByDetector = modelSightings
        c.ventLook = look
        return c
    }

    func testARectangleTheModelNeverSawIsNotOffered() {
        let poster = candidate(modelSightings: 0)
        XCTAssertEqual(HVACCandidateOffer.offered([poster], marked: []).count, 0)
    }

    func testOneSightingByTheModelIsNotEnough() {
        XCTAssertEqual(HVACCandidateOffer.offered([candidate(modelSightings: 1)], marked: []).count, 0)
    }

    func testWhatTheModelSawTwiceIsOffered() {
        let vent = candidate(modelSightings: 2)
        XCTAssertEqual(HVACCandidateOffer.offered([vent], marked: []).map(\.id), [vent.id])
    }

    func testATappedOneIsAlwaysOffered() {
        let tapped = candidate(modelSightings: 0)
        XCTAssertEqual(HVACCandidateOffer.offered([tapped], marked: [tapped.id]).map(\.id), [tapped.id])
    }

    func testAnOlderCandidateWithALookKeepsItsOwnRule() {
        // Files from before build 88 carry a MobileCLIP look, which judged their rectangles.
        let looked = candidate(modelSightings: 0, look: 0.9)
        XCTAssertEqual(HVACCandidateOffer.offered([looked], marked: []).map(\.id), [looked.id])
    }

    func testTheOrderIsKept() {
        let a = candidate(modelSightings: 3), b = candidate(modelSightings: 0), c = candidate(modelSightings: 5)
        XCTAssertEqual(HVACCandidateOffer.offered([a, b, c], marked: []).map(\.id), [a.id, c.id])
    }
}
