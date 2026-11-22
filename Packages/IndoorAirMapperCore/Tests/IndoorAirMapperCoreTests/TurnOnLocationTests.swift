import XCTest
@testable import IndoorAirMapperCore

/// Task b116 (the owner, 2026-11-22: "Turn on location should be added."): the room screen offers a way to the iPad's
/// Settings when the person said no to the location question and the room has none saved.
final class TurnOnLocationTests: XCTestCase {
    private let place = RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: Date(timeIntervalSince1970: 0))

    func testDeniedWithNoSavedLocationOffersIt() {
        XCTAssertTrue(TurnOnLocationRule.offers(savedLocation: nil, permission: .denied, mode: .live))
    }

    func testASavedLocationNeverOffersIt() {
        XCTAssertFalse(TurnOnLocationRule.offers(savedLocation: place, permission: .denied, mode: .live))
    }

    func testOnlyDeniedOffersIt() {
        XCTAssertFalse(TurnOnLocationRule.offers(savedLocation: nil, permission: .notDetermined, mode: .live))
        XCTAssertFalse(TurnOnLocationRule.offers(savedLocation: nil, permission: .restricted, mode: .live))
        XCTAssertFalse(TurnOnLocationRule.offers(savedLocation: nil, permission: .allowed, mode: .live))
    }

    func testAnOffLaunchNeverOffersIt() {
        XCTAssertFalse(TurnOnLocationRule.offers(savedLocation: nil, permission: .denied, mode: .off))
        XCTAssertFalse(TurnOnLocationRule.offers(savedLocation: nil, permission: .denied, mode: .simulated(latitude: 1, longitude: 2)))
    }

    func testTheWordsAreCalmAndPlain() {
        XCTAssertEqual(TurnOnLocationText.button, "Turn On Location")
        XCTAssertEqual(AppMessage.roomLocationOff.kind, .information)
        XCTAssertEqual(AppMessage.roomLocationOff.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomLocationOff.texts, TurnOnLocationText.allTexts)
        for text in TurnOnLocationText.allTexts {
            XCTAssertFalse(text.contains("—"))
            XCTAssertFalse(text.lowercased().contains("please"))
        }
    }
}
