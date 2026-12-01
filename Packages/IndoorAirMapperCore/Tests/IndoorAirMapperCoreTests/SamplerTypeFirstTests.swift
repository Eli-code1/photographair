import XCTest
@testable import IndoorAirMapperCore

/// Task 147 (the owner, 2026-11-30: "not all of the samplers have the same style of air intake so make sure that's right
/// in the placing air sampler screen"): tapping Sampler asks which sampler first, so the aim hint is that sampler's own
/// and the form starts on it.
final class SamplerTypeFirstTests: XCTestCase {
    func testTheQuestionOffersTheFormsChoicesByTheirNames() {
        XCTAssertEqual(SamplerTypeQuestion.choices, SamplerTypeChoice.allCases, "the same choices as the form's picker")
        XCTAssertEqual(SamplerTypeQuestion.choices.map(SamplerTypeQuestion.title(of:)), ["AerosolSense", "Apollo", "OOTA", "Other"])
        XCTAssertEqual(SamplerTypeQuestion.question, "Which sampler is it?")
    }

    func testEachTypeAimsAtItsOwnIntake() {
        XCTAssertEqual(SamplerTypeQuestion.aimHint(for: .aerosolSense), "Aim at the round white cap on top. That's the air intake.")
        XCTAssertEqual(SamplerTypeQuestion.aimHint(for: .apollo), SamplerCatalog.aimHint(forSamplerType: "Apollo"))
        XCTAssertTrue(SamplerTypeQuestion.aimHint(for: .apollo).contains("grille"))
        XCTAssertEqual(SamplerTypeQuestion.aimHint(for: .oota), "Aim at the filter in the round opening on the front. That's the air intake.")
        XCTAssertEqual(SamplerTypeQuestion.aimHint(for: .other), SamplerCatalog.genericAimHint, "Other gets the general hint")
        XCTAssertNotEqual(SamplerTypeQuestion.aimHint(for: .apollo), SamplerTypeQuestion.aimHint(for: .aerosolSense),
                          "the bug in the owner's video: an Apollo was aimed at with the AerosolSense's hint")
    }

    func testTheFormStartsWithTheChosenType() {
        XCTAssertEqual(SamplerTypeQuestion.formValues(for: .apollo).samplerType, "Apollo")
        XCTAssertEqual(SamplerTypeQuestion.formValues(for: .aerosolSense).samplerType, "AerosolSense")
        XCTAssertEqual(SamplerTypeQuestion.formValues(for: .oota).samplerType, "OOTA")
        XCTAssertNil(SamplerTypeQuestion.formValues(for: .other).samplerType, "Other starts with nothing typed")
        for choice in SamplerTypeChoice.allCases {
            let values = SamplerTypeQuestion.formValues(for: choice)
            XCTAssertEqual(SamplerTypeChoice(samplerType: values.samplerType), choice, "the picker shows the answer")
            XCTAssertEqual(values.samplerID, "")
        }
    }

    /// The last answer is only the one picked out the next time; the question is still asked.
    func testTheLastAnswerIsPickedOutNextTime() {
        XCTAssertEqual(SamplerTypeQuestion.preselected(lastAnswer: nil, lastPlacedType: nil), .aerosolSense, "the lab's usual sampler")
        XCTAssertEqual(SamplerTypeQuestion.preselected(lastAnswer: nil, lastPlacedType: "Apollo"), .apollo)
        XCTAssertEqual(SamplerTypeQuestion.preselected(lastAnswer: nil, lastPlacedType: " oota"), .oota)
        XCTAssertEqual(SamplerTypeQuestion.preselected(lastAnswer: nil, lastPlacedType: "SKC"), .other)
        XCTAssertEqual(SamplerTypeQuestion.preselected(lastAnswer: .oota, lastPlacedType: "Apollo"), .oota, "the answer of this visit wins")
    }

    func testTheQuestionIsAMessageOfTheCameraScreen() {
        let message = AppMessage.annotateWhichSampler
        XCTAssertEqual(message.kind, .information)
        XCTAssertEqual(message.place, .annotationScreen)
        XCTAssertEqual(message.texts.first, SamplerTypeQuestion.question)
        for choice in SamplerTypeChoice.allCases {
            XCTAssertTrue(message.texts.contains(SamplerTypeQuestion.aimHint(for: choice)), choice.rawValue)
        }
        for text in message.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
            XCTAssertLessThanOrEqual(text.filter { $0 == ":" }.count, 1, text)
        }
    }
}
