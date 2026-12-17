import XCTest
@testable import IndoorAirMapperCore

/// Task 66, point 3: the type as one picture question. The owner: "it is really hard for users to
/// tell what type of vent it is." Only out or in changes anything downstream.
final class VentAirAnswerTests: XCTestCase {
    func testTheQuestionAndTheThreeAnswersAreTheBriefsWords() {
        XCTAssertEqual(VentAirQuestionText.question, "Does air come out of it, or go in?")
        XCTAssertEqual(VentAirAnswer.asked.map(VentAirQuestionText.title), ["Air comes out", "Air goes in", "Not sure"])
        XCTAssertEqual(VentAirQuestionText.more, "More")
    }

    func testEachAnswerIsStoredAsAType() {
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .airComesOut, shape: .rectangle), .supply)
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .airGoesIn, shape: .rectangle), .returnAir)
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .airGoesIn, shape: .wall), .returnAir)
        // A fan pulls the air out of the room: a bathroom or kitchen exhaust.
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .airGoesIn, shape: .fan), .exhaust)
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .cannotTell, shape: .square), .unknown)
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .systemOff, shape: .floor), .unknown)
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: nil, shape: .square), .unknown)
    }

    func testMoreIsNeverRequiredAndWinsWhenChosen() {
        var choice = VentAirChoice()
        XCTAssertEqual(choice.storedType(shape: .rectangle), .unknown)
        choice.choose(.airGoesIn)
        XCTAssertEqual(choice.storedType(shape: .rectangle), .returnAir)
        choice.chooseMore(.exhaust)
        XCTAssertEqual(choice.answer, .airGoesIn)
        XCTAssertEqual(choice.storedType(shape: .rectangle), .exhaust)
        // A finer type that says the other way changes the answer to agree with it.
        choice.chooseMore(.supply)
        XCTAssertEqual(choice.answer, .airComesOut)
        XCTAssertEqual(choice.storedType(shape: .rectangle), .supply)
        // A new answer lets go of a finer type that does not fit it.
        choice.choose(.airGoesIn)
        XCTAssertNil(choice.moreType)
        XCTAssertEqual(choice.storedType(shape: .rectangle), .returnAir)
        choice.chooseMore(.unknown)
        XCTAssertEqual(choice.answer, .cannotTell)
        choice.choose(.systemOff)
        XCTAssertEqual(choice.moreType, .unknown, "unknown fits an older answer of the system being off")
        XCTAssertEqual(choice.storedType(shape: .rectangle), .unknown)
    }

    func testAStoredVentOpensWithItsAnswer() {
        XCTAssertEqual(VentAirChoice(type: .supply, answer: nil), VentAirChoice(answer: .airComesOut, moreType: nil))
        XCTAssertEqual(VentAirChoice(type: .returnAir, answer: nil), VentAirChoice(answer: .airGoesIn, moreType: nil))
        XCTAssertEqual(VentAirChoice(type: .exhaust, answer: nil), VentAirChoice(answer: .airGoesIn, moreType: .exhaust))
        XCTAssertEqual(VentAirChoice(type: .unknown, answer: nil), VentAirChoice(answer: nil, moreType: nil))
        XCTAssertEqual(VentAirChoice(type: .unknown, answer: .systemOff), VentAirChoice(answer: .cannotTell, moreType: nil), "design A: an older answer opens as Not sure")
        XCTAssertEqual(VentAirChoice(type: .unknown, answer: .cannotTell).storedType(shape: .rectangle), .unknown)
    }

    func testTheLikelyAnswerComesFromThePlaceAndTheShape() {
        // A ceiling or high wall diffuser: air comes out.
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .ceiling, shape: .square), .airComesOut)
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .ceiling, shape: .round), .airComesOut)
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .upperWall, shape: .slot), .airComesOut)
        // A floor register: comes out.
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .floor, shape: .rectangle), .airComesOut)
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .unknown, shape: .floor), .airComesOut)
        // A low wall grille: goes in.
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .lowerWall, shape: .rectangle), .airGoesIn)
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .lowerWall, shape: .wall), .airGoesIn)
        // A bathroom ceiling fan: goes in.
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .ceiling, shape: .fan), .airGoesIn)
        // Nothing to go by: nothing is outlined.
        XCTAssertNil(VentAirAnswerRule.likely(surface: .ceiling, shape: .rectangle))
        XCTAssertNil(VentAirAnswerRule.likely(surface: .unknown, shape: .rectangle))
        XCTAssertNil(VentAirAnswerRule.likely(surface: .furnitureHeightSurface, shape: .rectangle))
    }

    func testTheSuggestedTypeOutlinesAnAnswerWhenThePlaceAndShapeSayNothing() {
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .ceiling, shape: .rectangle, suggestedType: .supply), .airComesOut)
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .upperWall, shape: .rectangle, suggestedType: .returnAir), .airGoesIn)
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .upperWall, shape: .rectangle, suggestedType: .exhaust), .airGoesIn)
        XCTAssertNil(VentAirAnswerRule.likely(surface: .upperWall, shape: .rectangle, suggestedType: .unknown))
        // The place and the shape go first.
        XCTAssertEqual(VentAirAnswerRule.likely(surface: .lowerWall, shape: .rectangle, suggestedType: .supply), .airGoesIn)
    }

    func testAVentPlacedByHandIsPlacedByItsFacingAndHeight() {
        XCTAssertEqual(VentAirAnswerRule.surface(normal: SIMD3(0, -1, 0), heightAboveFloorMeters: 2.7), .ceiling)
        XCTAssertEqual(VentAirAnswerRule.surface(normal: SIMD3(0, 1, 0), heightAboveFloorMeters: 0), .floor)
        XCTAssertEqual(VentAirAnswerRule.surface(normal: SIMD3(1, 0, 0), heightAboveFloorMeters: 0.2), .lowerWall)
        XCTAssertEqual(VentAirAnswerRule.surface(normal: SIMD3(1, 0, 0), heightAboveFloorMeters: 2.2), .upperWall)
        XCTAssertEqual(VentAirAnswerRule.surface(normal: SIMD3(1, 0, 0), heightAboveFloorMeters: 1.2), .unknown)
        XCTAssertEqual(VentAirAnswerRule.surface(normal: SIMD3(1, 0, 0), heightAboveFloorMeters: nil), .unknown)
        XCTAssertEqual(VentAirAnswerRule.surface(normal: nil, heightAboveFloorMeters: 0.2), .unknown)
        XCTAssertEqual(VentAirAnswerRule.likely(position: SIMD3(0, 0.3, 0), normal: SIMD3(0, 0, 1), floorY: 0.1), .airGoesIn)
        XCTAssertEqual(VentAirAnswerRule.likely(position: SIMD3(0, 0.1, 0), normal: SIMD3(0, 1, 0), floorY: 0.1), .airComesOut)
        XCTAssertNil(VentAirAnswerRule.likely(position: SIMD3(0, 0.3, 0), normal: SIMD3(0, 0, 1), floorY: nil))
    }

    func testTheAnswerIsKeptWithTheVentAndAnOlderFileReadsWithout() throws {
        var vent = HVACAnnotation(
            type: .unknown, transform: .identity, detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        let plain = try JSONCoding.encoder().encode(vent)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("airAnswer"), "left out when there is none")
        XCTAssertNil(try JSONCoding.decoder().decode(HVACAnnotation.self, from: plain).airAnswer)
        vent.airAnswer = .systemOff
        let kept = try JSONCoding.decoder().decode(HVACAnnotation.self, from: JSONCoding.encoder().encode(vent))
        XCTAssertEqual(kept.airAnswer, .systemOff)
        XCTAssertEqual(kept.type, .unknown)
    }

    func testTheExportSaysTheAnswerAndTheReadmeSaysTheFourAnswersInOneLine() throws {
        var vent = HVACAnnotation(
            type: .unknown, transform: .identity, detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        vent.airAnswer = .cannotTell
        let json = String(decoding: try JSONCoding.encoder().encode(ExportHVAC(vent)), as: UTF8.self)
        XCTAssertTrue(json.contains("\"airAnswer\" : \"cannotTell\"") || json.contains("\"airAnswer\":\"cannotTell\""), json)
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("airAnswer"))
        let line = readme.components(separatedBy: "\n").first { $0.contains(VentAirAnswer.airComesOut.rawValue) }
        XCTAssertNotNil(line)
        for answer in VentAirAnswer.allCases {
            XCTAssertTrue(line?.contains(answer.rawValue) == true, "\(answer) is not in the line")
        }
    }

    func testTheTextsAreInTheMessageTableAsInformation() {
        XCTAssertEqual(AppMessage.ventAirQuestion.kind, .information)
        XCTAssertEqual(AppMessage.ventAirQuestion.place, .ventCandidates)
        XCTAssertEqual(AppMessage.ventAirQuestion.texts, [VentAirQuestionText.question] + VentAirAnswer.asked.map(VentAirQuestionText.title) + [VentAirQuestionText.more])
    }
}
