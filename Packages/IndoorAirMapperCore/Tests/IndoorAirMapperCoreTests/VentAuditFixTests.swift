import XCTest
import simd
@testable import IndoorAirMapperCore

/// The code audit of build 96 (CODE-AUDIT-2026-11-24.md), the findings about vents, placement and airflow, one
/// section each. Made-up rooms only; the owner's rooms never enter the repository.
final class VentAuditFixTests: XCTestCase {
    private func inCeiling(x: Float, width: Float, height: Float, grille: Double?, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    private func info(_ id: UUID, _ confidence: Float) -> HVACCandidateThumbnailInfo {
        HVACCandidateThumbnailInfo(candidateID: id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: confidence)
    }

    // MARK: H7. A room's pictures survive the vent search of another room

    /// The pictures written in this session join the room's carried ones before the search moves to another room, so
    /// returning to the room finds them (its file and its list are built from the carried ones).
    func testThePicturesWrittenInASessionAreCarriedWithTheRoom() {
        let a = UUID(), b = UUID(), c = UUID()
        let merged = HVACCandidateThumbnailInfo.carrying([info(a, 0.5), info(b, 0.6)], written: [info(b, 0.9), info(c, 0.7)])
        XCTAssertEqual(merged.map(\.candidateID), [a, b, c])
        XCTAssertEqual(merged.map(\.visionConfidence), [0.5, 0.9, 0.7], "a picture written later replaces the carried one")
    }

    // MARK: H8. A vent joined from parts keeps its whole size in the file

    func testAVentJoinedFromPartsIsWrittenAtTheSizeOfTheWhole() throws {
        let left = inCeiling(x: 0.425, width: 0.17, height: 0.07, grille: 0.64, sightings: 50)
        let right = inCeiling(x: 0.575, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let contents = HVACCandidateFileContents.make(published: [left, right], notStable: [], carriedUnshown: [], rules: nil)
        let shown = try XCTUnwrap(contents.shown.first)
        XCTAssertEqual(contents.shown.count, 1)
        XCTAssertEqual(shown.widthMeters, 0.32, accuracy: 0.005, "the whole register, as the list showed it")
        XCTAssertEqual(shown.center.x, 0.5, accuracy: 0.005)
        XCTAssertEqual(shown.normal, left.normal, "its measured facing stays as it was")
        XCTAssertEqual(contents.unshown.map(\.setAsideReason), [.partOfAnother])
        // After a restart only the shown one is read back: it is offered whole.
        let again = HVACCandidateSelection.select(contents.shown, rules: nil)
        XCTAssertEqual(try XCTUnwrap(again.kept.first).widthMeters, 0.32, accuracy: 0.005)
    }
}
