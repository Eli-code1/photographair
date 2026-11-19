import XCTest
import simd
@testable import IndoorAirMapperCore

/// Design batch A, point 2 (review D, rank 1). The owner: "no need for as much wording about why a
/// vent is selected". The list says only what the user decides: the title with the count, the
/// picture, where and how big, and the buttons Vent and Not a Vent. No confidence word anywhere.
final class VentListWordsTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 3)
    private let english = Locale(identifier: "en_US")

    private func candidate(_ center: SIMD3<Float>, _ normal: SIMD3<Float>, grille: Double? = 0.8) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal), widthMeters: 0.61, heightMeters: 0.61,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille,
            firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    func testTheTitleCarriesTheCount() {
        XCTAssertEqual(HVACCandidateText.listTitle(count: 3), "Possible Vents (3)")
        XCTAssertEqual(HVACCandidateText.listTitle(count: 0), "Possible Vents (0)")
        let list = HVACCandidateListBuilder.build(
            candidates: [candidate(SIMD3(0, 2.98, 0), SIMD3(0, -1, 0))], context: room, annotations: RoomAnnotations(roomID: UUID()), locale: english
        )
        XCTAssertEqual(list.headline, "Possible Vents (1)")
    }

    func testTheButtonsSayTheDecision() {
        XCTAssertEqual(HVACCandidateText.ventButton, "Vent")
        XCTAssertEqual(HVACCandidateText.notAVentButton, "Not a Vent")
        XCTAssertEqual(HVACCandidateText.showInRoom, "Show in Room")
    }

    func testTheUnsureRowsAreFoldedUnderOthers() {
        XCTAssertEqual(HVACCandidateText.othersTitle(count: 4), "Others (4)")
        let tableTop = candidate(SIMD3(1, 0.75, 1), SIMD3(0, 1, 0), grille: nil)
        let list = HVACCandidateListBuilder.build(candidates: [tableTop], context: room, annotations: RoomAnnotations(roomID: UUID()), locale: english)
        XCTAssertEqual(list.lessLikely.map(\.id), [tableTop.id], "the order and the groups stay by score")
    }

    func testARowHasNoConfidenceLine() throws {
        let list = HVACCandidateListBuilder.build(
            candidates: [candidate(SIMD3(0, 2.98, 0), SIMD3(0, -1, 0))], context: room, annotations: RoomAnnotations(roomID: UUID()), locale: english
        )
        let row = try XCTUnwrap(list.likely.first)
        XCTAssertNil(row.secondLineText, "only a row rejected before has a second line")
        XCTAssertEqual(row.placeAndSizeText, "Ceiling, 61 × 61 cm")
    }

    func testNoScreenTextIsAConfidenceWord() {
        let words = Set(HVACCandidateText.confidenceWords)
        for message in AppMessage.allCases where message.place != .settings {
            for text in message.texts {
                // Task b107: "Possible Vents" is the list's own name, the same for every row in it, not a
                // level of one row. Every other "Possible" on a screen would still be a confidence word.
                let rest = text.replacingOccurrences(of: HVACCandidateText.title, with: "")
                let parts = Set(rest.components(separatedBy: CharacterSet.letters.inverted))
                XCTAssertTrue(parts.isDisjoint(with: words), "\(message.rawValue): \(text)")
            }
        }
    }

    func testTheVentInspectorSaysHowTheVentCameWithoutAConfidence() throws {
        func rows(_ method: DetectionMethod, _ score: Double?) throws -> [ReviewInspectorRow] {
            ReviewInspectorFormatter.hvacRows(HVACAnnotation(
                type: .supply, transform: try SpatialTransform(translation: SIMD3(0, 3, 0)), widthMeters: 0.5, heightMeters: 0.5,
                detectionMethod: method, detectionScore: score, userConfirmed: true,
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
                provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
            ), locale: english)
        }
        XCTAssertEqual(try rows(.visionAutomatic, 82).first { $0.label == "Added" }?.value, "Found during the scan")
        XCTAssertEqual(try rows(.visionAutomatic, .nan).first { $0.label == "Added" }?.value, "Found during the scan")
        XCTAssertEqual(try rows(.manual, nil).first { $0.label == "Added" }?.value, "By hand")
        for row in try rows(.visionAutomatic, 50) {
            XCTAssertFalse((row.label + row.value).lowercased().contains("confidence"), row.value)
        }
    }
}
