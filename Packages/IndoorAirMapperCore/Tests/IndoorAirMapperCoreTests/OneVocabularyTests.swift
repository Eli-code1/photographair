import XCTest
@testable import IndoorAirMapperCore

/// Design batch A, point 1 (review D, rank 3): one vocabulary on every screen. The app is
/// PhotographAir, a vent is a vent, and placing is "with the camera". No text of the table uses a
/// word of the machinery.
final class OneVocabularyTests: XCTestCase {
    static let bannedWords = [
        "feature", "candidate", "ar session", "annotat", "indoor air mapper", "tracking", "frame", "coordinate", "relocaliz",
        // Task b102: the lab's ontology is never named on a screen.
        "ontology",
    ]

    func testNoTextOfTheTableUsesAWordOfTheMachinery() {
        var found: [String] = []
        for message in AppMessage.allCases {
            for text in message.texts {
                for word in Self.bannedWords where text.lowercased().contains(word) {
                    found.append("\(message.rawValue): \"\(word)\" in: \(text)")
                }
            }
        }
        XCTAssertEqual(found, [], found.joined(separator: "\n"))
    }

    func testTheScreensNameTheAppPhotographAir() {
        XCTAssertEqual(AppIdentity.screenName, "PhotographAir")
        XCTAssertTrue(AcknowledgementsText.caimiraUse.hasPrefix("PhotographAir changed it"), AcknowledgementsText.caimiraUse)
        XCTAssertTrue(AppMessage.deviceCannotScan.texts.allSatisfy { !$0.contains("Indoor Air Mapper") })
    }
}
