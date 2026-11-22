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
    }

    func testAChoiceWithNoUsableReasonKeepsItsSpot() throws {
        let facts = try facts()
        let id = facts.candidates[0].id
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(id, "   ")]), facts: facts))
        XCTAssertEqual(result.choices.map(\.candidateID), [id])
        XCTAssertNil(result.choices[0].reason)
    }

    func testAReasonRepeatedWordForWordIsRemovedButTheSpotStays() throws {
        let facts = try facts()
        let ids = facts.candidates.map(\.id)
        let same = "This spot is near the door and window."
        let review = PlacementAnswerSanitizer.review(answer([(ids[0], "Open floor."), (ids[1], same), (ids[2], "  " + same)]), facts: facts)
        let result = try XCTUnwrap(review.result)
        XCTAssertEqual(result.choices.map(\.candidateID), [ids[0], ids[1], ids[2]])
        XCTAssertEqual(result.choices[1].reason, same)
        XCTAssertNil(result.choices[2].reason)
        XCTAssertTrue(review.removals.contains("The reason for \(ids[2]) was the same as for \(ids[1]) and was removed."), "\(review.removals)")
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

    func testReasonWithOnlyUnmatchedNumbersKeepsTheSpotWithoutAReason() throws {
        let facts = try facts()
        let ids = facts.candidates.map(\.id)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(ids[0], "It is 9.99 m from everything."), (ids[1], "Open space.")]), facts: facts))
        XCTAssertEqual(result.choices.map(\.candidateID), [ids[0], ids[1]])
        XCTAssertNil(result.choices[0].reason)
    }

    func testLongReasonsAreCappedAtAWordBoundary() throws {
        let facts = try facts()
        let long = Array(repeating: "word", count: 100).joined(separator: " ")
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(facts.candidates[0].id, long)], overall: long), facts: facts))
        let reason = try XCTUnwrap(result.choices[0].reason)
        XCTAssertLessThanOrEqual(reason.count, PlacementAnswerSanitizer.maximumReasonLength)
        XCTAssertTrue(reason.hasSuffix("word"))
        XCTAssertLessThanOrEqual(result.overall?.count ?? 0, PlacementAnswerSanitizer.maximumReasonLength)
    }

    func testLongTextEndsAtTheLastFullSentenceThatFits() throws {
        let facts = try facts()
        let first = "The first sentence is short."
        let second = "The second sentence is long enough that the two together no longer fit inside the cap, "
            + "which is one hundred and sixty characters, so the whole of it has to go."
        XCTAssertGreaterThan((first + " " + second).count, PlacementAnswerSanitizer.maximumReasonLength)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(facts.candidates[0].id, first + " " + second)], overall: first + " " + second), facts: facts))
        XCTAssertEqual(result.choices[0].reason, first)
        XCTAssertEqual(result.overall, first)
    }

    func testOneSentenceLongerThanTheCapIsCutAtAWordAndNothingIsAdded() throws {
        let facts = try facts()
        let long = Array(repeating: "word", count: 100).joined(separator: " ") + "."
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([(facts.candidates[0].id, long)]), facts: facts))
        let reason = try XCTUnwrap(result.choices[0].reason)
        XCTAssertLessThanOrEqual(reason.count, PlacementAnswerSanitizer.maximumReasonLength)
        XCTAssertTrue(reason.hasSuffix("word"), reason)
        XCTAssertTrue(long.hasPrefix(reason))
    }

    // MARK: - Numbers are checked against the chosen candidate's own facts

    /// A wall distance of `other` that `candidate` does not share, as the text shows it.
    private func borrowedWallDistance(_ facts: PlacementRoomFacts) throws -> (candidate: PlacementCandidateFacts, number: String) {
        for candidate in facts.candidates {
            let own = Set(PlacementAnswerSanitizer.numbers(in: candidate.lines.joined(separator: " ")))
            let room = Set(PlacementAnswerSanitizer.numbers(in: PlacementFactsText.roomLines(for: facts).joined(separator: " ")))
            for other in facts.candidates where other.id != candidate.id {
                if let wall = other.nearestWallMeters, !own.contains(wall), !room.contains(wall) {
                    return (candidate, PlacementFactsText.meters(wall))
                }
            }
        }
        XCTFail("the made-up room has no candidate pair with different wall distances")
        throw SanitizerFixtureError.noPair
    }

    func testReasonThatBorrowsAnotherCandidatesNumberIsDropped() throws {
        let facts = try facts()
        let borrowed = try borrowedWallDistance(facts)
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (borrowed.candidate.id, "Open floor. It is \(borrowed.number) m from the nearest wall."),
        ]), facts: facts))
        XCTAssertEqual(result.choices[0].reason, "Open floor.")
    }

    func testReasonWithTheCandidatesOwnNumberPasses() throws {
        let facts = try facts()
        let borrowed = try borrowedWallDistance(facts)
        let own = PlacementFactsText.meters(try XCTUnwrap(borrowed.candidate.nearestWallMeters))
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (borrowed.candidate.id, "It is \(own) m from the nearest wall."),
        ]), facts: facts))
        XCTAssertEqual(result.choices[0].reason, "It is \(own) m from the nearest wall.")
    }

    func testRoomLevelNumberPasses() throws {
        let facts = try facts()
        let area = PlacementFactsText.meters(try XCTUnwrap(facts.floorAreaSquareMeters))
        let ceiling = PlacementFactsText.meters(try XCTUnwrap(facts.ceilingHeightMeters))
        let result = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (facts.candidates[0].id, "The room is \(area) square meters with a \(ceiling) m ceiling."),
        ], overall: "The room is \(area) square meters."), facts: facts))
        XCTAssertEqual(result.choices[0].reason, "The room is \(area) square meters with a \(ceiling) m ceiling.")
        XCTAssertEqual(result.overall, "The room is \(area) square meters.")
    }

    func testOverallSentenceMayOnlyUseNumbersOfChosenCandidates() throws {
        let facts = try facts()
        let borrowed = try borrowedWallDistance(facts)
        let own = PlacementFactsText.meters(try XCTUnwrap(borrowed.candidate.nearestWallMeters))
        let dropped = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (borrowed.candidate.id, "Open floor."),
        ], overall: "The other spot is \(borrowed.number) m from a wall."), facts: facts))
        XCTAssertNil(dropped.overall)
        let kept = try XCTUnwrap(PlacementAnswerSanitizer.sanitize(answer([
            (borrowed.candidate.id, "Open floor."),
        ], overall: "The chosen spot is \(own) m from a wall."), facts: facts))
        XCTAssertEqual(kept.overall, "The chosen spot is \(own) m from a wall.")
    }
}

private enum SanitizerFixtureError: Error { case noPair }
