import XCTest
@testable import IndoorAirMapperCore

/// Where the candidate review sends the user to place a vent by hand: never to an action the
/// room does not offer (Task 12b).
final class HVACCandidateManualNoteTests: XCTestCase {
    func testPointsToAnnotateInAROnlyWhileTheSessionHoldsTheRoom() {
        XCTAssertEqual(HVACCandidateText.manualPlacementNote(sessionHoldsRoom: true), "Use Place Samplers and Vents to place a vent by hand.")
        XCTAssertEqual(HVACCandidateText.manualPlacementNote(sessionHoldsRoom: false), "To place a vent by hand, use Review in 3D.")
    }

    func testNoTechnicalWords() {
        for holds in [true, false] {
            let text = HVACCandidateText.manualPlacementNote(sessionHoldsRoom: holds)
            for word in ["tracking", "limited", "frame", "\u{2014}"] {
                XCTAssertFalse(text.lowercased().contains(word), word)
            }
        }
    }
}
