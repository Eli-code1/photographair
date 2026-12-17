import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b120, the owner's build 92 iPad test: a vent they tapped and answered Not Sure seemed gone. The scan was flagged, so
/// placing waited, and the tapped vent waited unsaved with it; the screens never said so. And its row read "Location
/// unknown": the trained detector's candidate faced down 0.44 m under the ceiling (a duct), outside the ceiling distance.
final class HVACPendingMarkTextTests: XCTestCase {
    /// Audit VENT-18: since task 86 a tapped vent is saved while placing waits, so a marked row is left only when its
    /// save didn't happen (it failed, or the camera screen hadn't found the room yet). Continue Anyway doesn't end that
    /// wait: the list's next opening saves it.
    func testTheWaitSaysWhatEndsIt() {
        XCTAssertNil(HVACScanMarks.waitingNote(count: 0))
        XCTAssertEqual(HVACScanMarks.waitingNote(count: 1), "The iPad couldn't save the vent you marked yet, so it tries again the next time this list opens.")
        XCTAssertEqual(HVACScanMarks.waitingNote(count: 2), "The iPad couldn't save the 2 vents you marked yet, so it tries again the next time this list opens.")
        for count in 1...3 { XCTAssertFalse(HVACScanMarks.waitingNote(count: count)?.contains("Continue Anyway") ?? true) }
    }

    func testTheWaitIsAMessageToKnow() {
        XCTAssertEqual(AppMessage.ventsMarkedWaiting.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.ventsMarkedWaiting.texts, [HVACScanMarks.waitingNote(count: 1), HVACScanMarks.waitingNote(count: 2)].compactMap { $0 })
    }

    private func list(_ candidate: HVACCandidate) throws -> HVACCandidateList {
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), objects: [],
            capturedAt: AirflowTestRooms.date
        )
        return HVACCandidateListBuilder.build(
            candidates: [candidate], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()),
            geometry: geometry, marked: [candidate.id]
        )
    }

    private func candidate(y: Float, normal: SIMD3<Float>) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(SIMD3(-0.4, y, 0.3)), normal: CodableVector3(normal), widthMeters: 0.25, heightMeters: 0.12,
            observationCount: 10, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.3,
            firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    func testADownFacingVentUnderTheCeilingSaysSo() throws {
        let rows = try list(candidate(y: 2.06, normal: SIMD3(0, -1, 0)))
        XCTAssertEqual((rows.likely + rows.lessLikely).first?.placeAndSizeText, "Under the ceiling, 25 × 12 cm")
    }

    func testOnlyADownFacingOneIsNamedSo() throws {
        let rows = try list(candidate(y: 1.0, normal: SIMD3(0, 1, 0)))
        XCTAssertNotEqual((rows.likely + rows.lessLikely).first?.placeAndSizeText.hasPrefix("Under the ceiling"), true)
    }
}
