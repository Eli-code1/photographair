import XCTest
import simd
@testable import IndoorAirMapperCore

/// Design batch C: placing in 3D with half the controls, and Suggest a Spot without the hedges.
final class DesignCPlacingTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private var demoGeometry: RoomGeometry { DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry }

    // MARK: The gesture hint, once

    func testTheGestureHintShowsUntilItWasSeenOnce() {
        XCTAssertTrue(ReviewGestureHint.shows(seenBefore: false))
        XCTAssertFalse(ReviewGestureHint.shows(seenBefore: true))
        XCTAssertEqual(ReviewGestureHint.text, "Drag to turn the view, pinch to zoom.")
    }

    func testThePlacingThatShowedTheHintMarksItSeen() {
        XCTAssertTrue(ReviewGestureHint.seenAfterPlacing(seenBefore: false, wasShown: true))
        XCTAssertFalse(ReviewGestureHint.seenAfterPlacing(seenBefore: false, wasShown: false), "Never shown, so not seen")
        XCTAssertTrue(ReviewGestureHint.seenAfterPlacing(seenBefore: true, wasShown: false))
        XCTAssertFalse(ReviewGestureHint.storageKey.isEmpty)
    }

    // MARK: The raise and lower column

    func testTheColumnShowsTheHeightAboveTheFloorBetweenTheArrows() {
        let hit = RoomModelHit(position: SIMD3<Float>(0, 0, 0), normal: SIMD3<Float>(0, 1, 0), target: .surface(kind: .floor, id: UUID()), distance: 3)
        var placement = RoomModelPlacement(hit: hit)
        for _ in 0..<12 { placement.nudge(.up, cameraRight: SIMD3<Float>(1, 0, 0), geometry: nil) }
        XCTAssertEqual(placement.position.y, 12 * RoomModelPlacement.nudgeStepMeters, accuracy: 1e-5, "twelve steps up lifted it 12 cm")
        let floorY = (demoGeometry.spatialContext.floorY ?? 0)
        let lifted = RoomModelPlacement(hit: RoomModelHit(position: SIMD3<Float>(0, floorY + 1.2, 0), normal: SIMD3<Float>(0, 1, 0), target: .surface(kind: .floor, id: UUID()), distance: 3))
        XCTAssertEqual(ReviewHeightColumn.value(of: lifted, geometry: demoGeometry, locale: english), "1.20 m")
        XCTAssertEqual(ReviewHeightColumn.value(of: placement, geometry: nil, locale: english), ReviewInspectorFormatter.unknown)
        XCTAssertEqual(ReviewHeightColumn.label, "Height above the floor")
    }

    func testTheHintNoLongerNamesTheNudgePad() {
        XCTAssertFalse(RoomModelPlacementText.adjustHint.contains("Nudge"))
        XCTAssertEqual(RoomModelPlacementText.adjustHint, "Drag it, or tap somewhere else.")
    }

    // MARK: Typed positions only for repairs

    func testTypedPositionsAreOffUnlessDiagnosticsTurnsThemOn() {
        XCTAssertFalse(TypedPositionRepair.isOnByDefault)
        XCTAssertFalse(TypedPositionRepair.storageKey.isEmpty)
        XCTAssertEqual(TypedPositionRepair.switchTitle, "Type positions in the edit sheets")
        for text in [TypedPositionRepair.switchTitle, TypedPositionRepair.switchFooter, TypedPositionRepair.movesOnTheModel] {
            for banned in ["coordinate", "tracking", "frame", "relocalize", "features", "\u{2014}"] {
                XCTAssertFalse(text.lowercased().contains(banned), "\(text) contains \(banned)")
            }
        }
    }
}
