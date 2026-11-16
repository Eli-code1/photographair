import XCTest
@testable import IndoorAirMapperCore

/// Design batch A, point 3 (review D, rank 2). The owner: "it is really hard for users to tell
/// what type of vent it is." Three tiles: Air comes out, Air goes in, Not sure. "The system is
/// off" goes (the room form records whether the heating runs); a file that has it still reads.
final class VentThreeTilesTests: XCTestCase {
    func testTheQuestionHasThreeTiles() {
        XCTAssertEqual(VentAirAnswer.asked, [.airComesOut, .airGoesIn, .cannotTell])
        XCTAssertEqual(VentAirAnswer.asked.map(VentAirQuestionText.title), ["Air comes out", "Air goes in", "Not sure"])
        XCTAssertFalse(AppMessage.ventAirQuestion.texts.contains("The system is off"))
        XCTAssertTrue(AppMessage.ventAirQuestion.texts.contains("Not sure"))
    }

    func testNotSureStoresUnknown() {
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .cannotTell, shape: .square), .unknown)
        XCTAssertEqual(VentAirChoice(answer: .cannotTell).storedType(shape: .fan), .unknown)
        XCTAssertEqual(HVACCandidateText.typeChoices.last?.title, "Not Sure", "More's fine type for unknown")
    }

    func testAnOldFileWithTheSystemOffStillReadsAndOpensAsNotSure() throws {
        let decoded = try JSONDecoder().decode([VentAirAnswer].self, from: Data(#"["systemOff","cannotTell"]"#.utf8))
        XCTAssertEqual(decoded, [.systemOff, .cannotTell])
        XCTAssertEqual(VentAirChoice(type: .unknown, answer: .systemOff).answer, .cannotTell)
        XCTAssertEqual(VentAirQuestionText.title(.systemOff), "Not sure")
        XCTAssertEqual(VentAirAnswerRule.storedType(answer: .systemOff, shape: .square), .unknown)
    }

    func testTheSuggestedTileIsPreselectedUntilThePersonChooses() {
        var choice = VentAirChoice()
        choice.preselect(VentAirAnswerRule.likely(surface: .ceiling, shape: .square))
        XCTAssertEqual(choice.answer, .airComesOut)
        XCTAssertTrue(choice.isPreselected)
        XCTAssertEqual(choice.storedType(shape: .square), .supply)
        // A later suggestion moves a preselection, never a choice of the person.
        choice.preselect(.airGoesIn)
        XCTAssertEqual(choice.answer, .airGoesIn)
        choice.choose(.cannotTell)
        XCTAssertFalse(choice.isPreselected)
        choice.preselect(.airComesOut)
        XCTAssertEqual(choice.answer, .cannotTell)
        // Nothing to suggest leaves nothing chosen.
        var none = VentAirChoice()
        none.preselect(nil)
        XCTAssertNil(none.answer)
        // A stored vent is never preselected over.
        var stored = VentAirChoice(type: .returnAir, answer: nil)
        stored.preselect(.airComesOut)
        XCTAssertEqual(stored.answer, .airGoesIn)
    }

    func testTheTypeMenuBeforeAimingAsksTheSameThreeAnswers() {
        XCTAssertEqual(VentAirAnswer.asked.map(VentAirAnswerRule.typeBeforeAiming), [.supply, .returnAir, .unknown])
        XCTAssertEqual(VentAirChoice.chosenBeforeAiming(.unknown), VentAirChoice(answer: .cannotTell))
        XCTAssertEqual(VentAirChoice.chosenBeforeAiming(.supply), VentAirChoice(answer: .airComesOut))
        XCTAssertEqual(VentAirChoice.chosenBeforeAiming(.exhaust), VentAirChoice(answer: .airGoesIn, moreType: .exhaust))
    }
}
