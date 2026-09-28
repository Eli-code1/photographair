import XCTest
import simd
@testable import IndoorAirMapperCore

final class PlacementRoomFactsTests: XCTestCase {
    /// Judgement words that would turn measurements into advice. The facts must never contain them.
    static let forbiddenWords = [
        "good", "bad", "ideal", "best", "better", "worse", "worst", "too", "optimal", "recommended", "recommend",
        "should", "avoid", "suitable", "unsuitable", "poor", "excellent", "preferred", "acceptable", "safe", "unsafe",
        "risky", "great", "close", "far", "near",
    ]

    static func judgementWords(in text: String) -> [String] {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return forbiddenWords.filter { words.contains($0) }
    }

    func testGoldenFactsForTheSmallRoom() throws {
        let room = try PlacementTestRooms.smallRoom()
        let facts = PlacementTestRooms.facts(room.geometry, room.annotations)
        let expected = try String(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "placement-facts-small-room", withExtension: "txt", subdirectory: "Fixtures")), encoding: .utf8)
        XCTAssertEqual(facts.text, expected)
        XCTAssertEqual(PlacementTestRooms.facts(room.geometry, room.annotations).text, facts.text)
    }

    func testFactsAreMeasurementsOnly() throws {
        let room = try PlacementTestRooms.smallRoom()
        for kind in ["Apollo", "AerosolSense", nil] as [String?] {
            let facts = PlacementTestRooms.facts(room.geometry, room.annotations, kind: kind)
            XCTAssertEqual(Self.judgementWords(in: facts.text), [])
            // The instructions state the task in the owner's words ("best sample the air"), so they are checked for
            // guidance instead: no distances, heights, or other numbers beyond the example id.
            XCTAssertEqual(PlacementAnswerSanitizer.numbers(in: SamplerPlacementPrompt.instructions), [])
            XCTAssertFalse(SamplerPlacementPrompt.instructions.contains(" m "))
            for token in ["%", "m/s", "CFM", "ACH", "\u{2014}"] {
                XCTAssertFalse(facts.text.contains(token))
                XCTAssertFalse(SamplerPlacementPrompt.instructions.contains(token))
            }
        }
    }

    func testUnconfirmedVentsAndUserTextNeverAppear() throws {
        var room = try PlacementTestRooms.smallRoom()
        room.annotations.hvac[0].notes = "secret vent note"
        room.annotations.samplers = [SamplerAnnotation(
            samplerID: "SECRET-ID", transform: try SpatialTransform(translation: SIMD3(1.5, 0.8, 1)), notes: "secret sampler note",
            createdAt: PlacementTestRooms.date, updatedAt: PlacementTestRooms.date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )]
        let facts = PlacementTestRooms.facts(room.geometry, room.annotations)
        XCTAssertFalse(facts.text.lowercased().contains("secret"))
        XCTAssertEqual(facts.vents.count, 2)
        XCTAssertTrue(facts.text.contains("Placed samplers: 1 (P1)."))
    }

    func testUnknownValuesSayNotMeasured() throws {
        let walls = try AirflowTestRooms.boxSurfaces(width: 5, length: 4, height: 2.5).filter { $0.kind == .wall }
        let geometry = RoomGeometry(source: .fixture, surfaces: walls, capturedAt: PlacementTestRooms.date)
        let facts = PlacementTestRooms.facts(geometry, RoomAnnotations(roomID: PlacementTestRooms.roomID), kind: nil)
        XCTAssertTrue(facts.text.contains("Floor area: not measured."))
        XCTAssertTrue(facts.text.contains("Room outline: estimated from the walls, no floor was scanned."))
        XCTAssertTrue(facts.text.contains("Sampler: type not given, footprint taken as"))
        XCTAssertTrue(facts.text.contains("HVAC features: none confirmed."))
    }

    func testDischargeAngleOnlyWhenDirectionWasMeasuredAndLineOfSightIsChecked() throws {
        let room = try PlacementTestRooms.smallRoom()
        let facts = PlacementTestRooms.facts(room.geometry, room.annotations)
        for candidate in facts.candidates {
            let supply = try XCTUnwrap(candidate.vents.first { $0.label == "V1" })
            let angle = try XCTUnwrap(supply.dischargeAngleDegrees)
            let offset = candidate.position.simd - SIMD3<Float>(0, 2.5, 0)
            let expected = acos(simd_dot(simd_normalize(offset), SIMD3(0, -1, 0))) * 180 / .pi
            XCTAssertEqual(Double(angle), Double(expected), accuracy: 0.5)
            let returnVent = try XCTUnwrap(candidate.vents.first { $0.label == "V2" })
            XCTAssertNil(returnVent.dischargeAngleDegrees)
            XCTAssertNil(returnVent.lineFromSupply)
            XCTAssertNotNil(supply.lineFromSupply)
        }
        // A floor spot straight under the table is not a candidate, but the table top is, and the line from the
        // ceiling supply down to a floor spot beside the table is clear.
        XCTAssertTrue(facts.candidates.contains { $0.vents.first?.lineFromSupply == .clear })
    }

    func testLineFromSupplyThroughFurnitureIsBlocked() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 1.0, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(-2.5, 0.9, 0), size: SIMD3(0.5, 1.8, 3.0))
        let geometry = try AirflowTestRooms.standardRoom(objects: [cabinet])
        let annotations = RoomAnnotations(roomID: PlacementTestRooms.roomID, hvac: [supply])
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: annotations))
        XCTAssertEqual(room.lineFromSupply(SIMD3(-3.9, 1.0, 0), to: SIMD3(0, 0.8, 0), supportingObjectID: nil), .blocked(by: "F1"))
        XCTAssertEqual(room.lineFromSupply(SIMD3(-3.9, 1.0, 0), to: SIMD3(-3.0, 0.8, 1.0), supportingObjectID: nil), .clear)
    }

    func testRealisticRotatedPartialScanGivesCandidatesInsideTheFloor() throws {
        let geometry = try SamplerPlacementRealisticRooms.porchLikeRoom()
        let facts = PlacementTestRooms.facts(geometry, RoomAnnotations(roomID: PlacementTestRooms.roomID), kind: "AerosolSense")
        let footprint = try XCTUnwrap(PlacementFootprint(geometry: geometry))
        XCTAssertFalse(facts.candidates.isEmpty)
        for candidate in facts.candidates {
            XCTAssertTrue(footprint.contains(SIMD2(candidate.position.x, candidate.position.z)))
            XCTAssertGreaterThanOrEqual(candidate.surfaceHeightAboveFloorMeters, 0)
        }
        XCTAssertEqual(Self.judgementWords(in: facts.text), [])
        XCTAssertTrue(facts.text.contains("Top of F3 table"), facts.text)
    }
}
