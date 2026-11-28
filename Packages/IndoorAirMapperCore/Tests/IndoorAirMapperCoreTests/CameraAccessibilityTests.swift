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
                                                  markers: [.init(id: sampler, kind: .sampler("A-01"))])
        XCTAssertEqual(actions, [CameraAccessibility.Choice(name: CameraAccessibilityText.markTheCorner, action: .markTheCornerAtTheCenter)])
    }

    func testEachMarkerCanBeChosenByItsNameWhenNothingIsPlaced() {
        let actions = CameraAccessibility.actions(placeTitle: nil, canPlace: true, cornerTakesATap: false,
                                                  markers: [.init(id: sampler, kind: .sampler("A-01")), .init(id: vent, kind: .vent(.supply))])
        XCTAssertEqual(actions, [
            CameraAccessibility.Choice(name: "Select Sampler A-01", action: .select(sampler)),
            CameraAccessibility.Choice(name: "Select Supply Vent", action: .select(vent)),
        ])
    }

    func testMarkersAreNotOfferedWhilePlacing() {
        let actions = CameraAccessibility.actions(placeTitle: "Place", canPlace: true, cornerTakesATap: false,
                                                  markers: [.init(id: sampler, kind: .sampler("A-01"))])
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

    // MARK: - Fix round 1 (review 1, I1, m3, I2)

    func testTwoVentsOfOneTypeGetNumbersInTheOrderTheyWerePlaced() {
        let first = UUID(), second = UUID(), back = UUID()
        let actions = CameraAccessibility.actions(placeTitle: nil, canPlace: true, cornerTakesATap: false, markers: [
            .init(id: first, kind: .vent(.supply)), .init(id: back, kind: .vent(.returnAir)), .init(id: second, kind: .vent(.supply)),
        ])
        XCTAssertEqual(actions.map(\.name), ["Select Supply Vent 1", "Select Return Vent", "Select Supply Vent 2"])
        XCTAssertEqual(actions.map(\.action), [.select(first), .select(back), .select(second)])
        XCTAssertEqual(Set(actions.map(\.action)).count, 3, "each action is its own, so a list keyed by it keeps all three")
    }

    func testMarkerNamesAreTitleCase() {
        XCTAssertEqual(CameraAccessibility.markerName(.referencePoint("A")), "Reference Point A")
        XCTAssertEqual(CameraAccessibility.markerName(.measurement(meters: 1.2)), "Measurement 1.20 m")
        XCTAssertEqual(CameraAccessibility.markerName(.vent(.exhaust)), "Exhaust Vent")
        XCTAssertEqual(CameraAccessibility.markerName(.sampler("AE-104")), "Sampler AE-104")
        let one = UUID(), two = UUID()
        let names = CameraAccessibility.actions(placeTitle: nil, canPlace: true, cornerTakesATap: false, markers: [
            .init(id: one, kind: .measurement(meters: 1.2)), .init(id: two, kind: .measurement(meters: 1.2)),
        ]).map(\.name)
        XCTAssertEqual(names, ["Select Measurement 1.20 m 1", "Select Measurement 1.20 m 2"])
    }

    func testTheScanOffersALookForAVentOnlyWhileTheOutlinesShow() {
        XCTAssertEqual(CameraAccessibility.scanActionNames(outlinesShow: true), ["Look for a Vent at the Center"])
        XCTAssertEqual(CameraAccessibility.scanActionNames(outlinesShow: false), [])
        XCTAssertTrue(Set(AppMessage.allCases.flatMap(\.texts)).contains(CameraAccessibilityText.lookForAVent))
    }

    func testTheLookTapsTheMiddleOfTheViewAsOftenAsTapsBringAVentUp() {
        let taps = CameraAccessibility.centerTaps(origin: SIMD2(10, 20), size: SIMD2(800, 600))
        XCTAssertEqual(taps.count, ScanTapBringUpConstants.tapsNeeded)
        XCTAssertTrue(taps.allSatisfy { $0 == SIMD2(410, 320) })
        XCTAssertEqual(CameraAccessibility.centerTaps(origin: .zero, size: .zero), [], "no view yet, no taps")
    }
}
