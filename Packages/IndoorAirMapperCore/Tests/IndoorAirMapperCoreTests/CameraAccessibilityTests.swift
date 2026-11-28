import IndoorAirMapperCore
import XCTest

/// Task 141: placing with the camera needs no tap on a point. VoiceOver and Switch Control offer the camera's actions:
/// the place button's own step at the middle of the screen (where the aim already points), the corner at the middle
/// while the room is lined up by its corners, and each placed marker by its name.
final class CameraAccessibilityTests: XCTestCase {
    private let sampler = UUID()
    private let vent = UUID()

    func testThePlaceStepIsOfferedAtTheCenterWhilePlacingIsOpen() {
        let actions = CameraAccessibility.actions(placeTitle: "Place Sampler", canPlace: true, cornerTakesATap: false, markers: [])
        XCTAssertEqual(actions, [CameraAccessibility.Choice(name: "Place Sampler at the Center", action: .placeAtTheCenter)])
    }

    func testPlaceHereKeepsItsName() {
        // Place Here already stores where the aim is (moving a marker, the CO2 sensor).
        XCTAssertEqual(CameraAccessibility.centerActionName(placeTitle: "Place Here"), "Place Here")
        XCTAssertEqual(CameraAccessibility.centerActionName(placeTitle: "Place"), "Place at the Center")
        XCTAssertEqual(CameraAccessibility.centerActionName(placeTitle: "Set Point A"), "Set Point A at the Center")
    }

    func testNothingToPlaceWhilePlacingIsClosed() {
        XCTAssertEqual(CameraAccessibility.actions(placeTitle: "Place Sampler", canPlace: false, cornerTakesATap: false, markers: []), [])
    }

    func testWhileTheCornersAreAskedForTheOnlyActionIsTheCorner() {
        let actions = CameraAccessibility.actions(placeTitle: "Place Here", canPlace: true, cornerTakesATap: true,
                                                  markers: [.init(id: sampler, name: "Sampler A-01")])
        XCTAssertEqual(actions, [CameraAccessibility.Choice(name: CameraAccessibilityText.markTheCorner, action: .markTheCornerAtTheCenter)])
    }

    func testEachMarkerCanBeChosenByItsNameWhenNothingIsPlaced() {
        let actions = CameraAccessibility.actions(placeTitle: nil, canPlace: true, cornerTakesATap: false,
                                                  markers: [.init(id: sampler, name: "Sampler A-01"), .init(id: vent, name: "Supply vent")])
        XCTAssertEqual(actions, [
            CameraAccessibility.Choice(name: "Select Sampler A-01", action: .select(sampler)),
            CameraAccessibility.Choice(name: "Select Supply vent", action: .select(vent)),
        ])
    }

    func testMarkersAreNotOfferedWhilePlacing() {
        let actions = CameraAccessibility.actions(placeTitle: "Place", canPlace: true, cornerTakesATap: false,
                                                  markers: [.init(id: sampler, name: "Sampler A-01")])
        XCTAssertEqual(actions.map(\.action), [.placeAtTheCenter])
    }

    func testTheWordsAreInTheTableAndCalm() {
        let table = Set(AppMessage.allCases.flatMap(\.texts))
        for text in CameraAccessibilityText.all {
            XCTAssertTrue(table.contains(text), "not in AppMessage: \(text)")
        }
        XCTAssertEqual(AppMessage.cameraAccessibility.kind, .information)
        XCTAssertEqual(CameraAccessibilityText.cameraLabel, "Camera")
    }

    func testReviewInThreeDOffersTheSameCenterAndTheViewSteps() {
        XCTAssertEqual(CameraAccessibility.reviewActionNames(isPlacing: true),
                       ["Place at the Center", "Turn Left", "Turn Right", "Zoom In", "Zoom Out"])
        XCTAssertEqual(CameraAccessibility.reviewActionNames(isPlacing: false), ["Turn Left", "Turn Right", "Zoom In", "Zoom Out"])
    }
}
