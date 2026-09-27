import XCTest
@testable import IndoorAirMapperCore

final class PlacementAnswerSanitizerTests: XCTestCase {
    private func facts() throws -> PlacementRoomFacts {
        let room = try PlacementTestRooms.smallRoom()
        return PlacementTestRooms.facts(room.geometry, room.annotations)
    }

    private func answer(_ choices: [(String, String)], overall: String = "These spots are spread across the room.") -> PlacementReasonerAnswer {
        PlacementReasonerAnswer(choices: choices.map { PlacementReasonerAnswer.Choice(candidateID: $0.0, reason: $0.1) }, overall: overall)
    }

    func testValidAnswerKeepsOrderAndTrimsText() throws {
        let facts = try facts()
        let ids = facts.candidates.map(\.id)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(" \(ids[2]) ", "  It sits in the middle of the room.  "), (ids[0].lowercased(), "Away from D1.")]), facts: facts))
        XCTAssertEqual(result.choices.map(\.candidateID), [ids[2], ids[0]])
        XCTAssertEqual(result.choices[0].reason, "It sits in the middle of the room.")
        XCTAssertEqual(result.overall, "These spots are spread across the room.")
    }

    func testUnknownIDsAndDuplicatesAreDroppedAndAtMostThreeKept() throws {
        let facts = try facts()
        let ids = facts.candidates.map(\.id)
        XCTAssertGreaterThanOrEqual(ids.count, 4)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            ("C99", "Not a real spot."), (ids[1], "First."), (ids[1], "Again."), (ids[0], "Second."), (ids[2], "Third."), (ids[3], "Fourth."),
        ]), facts: facts))
        XCTAssertEqual(result.choices.map(\.candidateID), [ids[1], ids[0], ids[2]])
    }

    func testAnswerWithNoValidChoiceIsRejected() throws {
        let facts = try facts()
        XCTAssertNil(PlacementAnswerSanitizer.sanitize(answer([("C99", "Made up.")]), facts: facts))
        XCTAssertNil(PlacementAnswerSanitizer.sanitize(answer([]), facts: facts))
        XCTAssertNil(PlacementAnswerSanitizer.sanitize(answer([(facts.candidates[0].id, "   ")]), facts: facts))
    }

    func testNumbersThatAreNotInTheFactsAreDropped() throws {
        let facts = try facts()
        let candidate = facts.candidates[0]
        let wall = try XCTUnwrap(candidate.nearestWallMeters)
        let real = PlacementFactsText.meters(wall)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (candidate.id, "It is \(real) m from the nearest wall. It is 7.77 m from the supply."),
        ], overall: "The room holds 42 people."), facts: facts))
        XCTAssertEqual(result.choices[0].reason, "It is \(real) m from the nearest wall.")
        XCTAssertNil(result.overall)
    }

    func testRoundedNumbersAndLabelsCountAsMatching() throws {
        let facts = try facts()
        let candidate = facts.candidates[0]
        let wall = try XCTUnwrap(candidate.nearestWallMeters)
        let rounded = String(format: "%.1f", wall)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (candidate.id, "About \(rounded) m from a wall, and away from D1 and V1."),
        ]), facts: facts))
        XCTAssertEqual(result.choices[0].reason, "About \(rounded) m from a wall, and away from D1 and V1.")
    }

    func testReasonWithOnlyUnmatchedNumbersDropsThatChoice() throws {
        let facts = try facts()
        let ids = facts.candidates.map(\.id)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(ids[0], "It is 9.99 m from everything."), (ids[1], "Open space.")]), facts: facts))
        XCTAssertEqual(result.choices.map(\.candidateID), [ids[1]])
    }

    func testLongReasonsAreCappedAtAWordBoundary() throws {
        let facts = try facts()
        let long = Array(repeating: "word", count: 100).joined(separator: " ")
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(facts.candidates[0].id, long)], overall: long), facts: facts))
        XCTAssertLessThanOrEqual(result.choices[0].reason.count, PlacementAnswerSanitizer.maximumReasonLength)
        XCTAssertTrue(result.choices[0].reason.hasSuffix("word"))
        XCTAssertLessThanOrEqual(result.overall?.count ?? 0, PlacementAnswerSanitizer.maximumReasonLength)
    }
}
