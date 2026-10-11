import XCTest
@testable import IndoorAirMapperCore

/// Task 61: the language model is asked only while no camera of a room runs. While it runs, the
/// rules answer at once, from the stored picture and the stored facts.
final class VentSuggestionRoutingTests: XCTestCase {
    func testTheModelIsAskedWhenItIsAvailableAndNoCameraRuns() {
        XCTAssertEqual(VentSuggestionRouting.suggester(availability: .available, cameraRunsInARoom: false), .languageModel)
    }

    func testTheRulesAnswerWhileTheCameraOfARoomRuns() {
        XCTAssertEqual(VentSuggestionRouting.suggester(availability: .available, cameraRunsInARoom: true), .rules)
    }

    func testTheRulesAnswerWhenTheModelIsNotAvailable() {
        for availability in VentSuggestionAvailability.allCases where availability != .available {
            XCTAssertEqual(VentSuggestionRouting.suggester(availability: availability, cameraRunsInARoom: false), .rules, "\(availability)")
            XCTAssertEqual(VentSuggestionRouting.suggester(availability: availability, cameraRunsInARoom: true), .rules, "\(availability)")
        }
    }

    func testTheRecorderLinesSayWhoAnsweredAndHowLong() {
        let id = UUID(uuidString: "2D682CC1-0000-0000-0000-000000000000")!
        XCTAssertEqual(
            VentSuggestionRouting.askedLine(candidateID: id, suggester: .rules, availability: .available, cameraRunsInARoom: true),
            "suggestion asked candidate=2D682CC1 by=rules availability=available cameraRunsInARoom=true"
        )
        let suggestion = VentTypeSuggestion(suggestedType: .unknown, likelihood: .unsure, confidence: .low, reason: "R.", source: .rules)
        XCTAssertEqual(
            VentSuggestionRouting.answeredLine(candidateID: id, suggestion: suggestion, seconds: 0.0412),
            "suggestion answered candidate=2D682CC1 type=unknown likelihood=unsure source=rules seconds=0.04"
        )
    }
}
