import XCTest
@testable import IndoorAirMapperCore

/// b87b, item 2 (the owner, 2026-11-07): "once you place it with the camera autofill the height box unless someone
/// decides to change it or has changed it."
final class CO2HeightFieldTests: XCTestCase {
    private func spot(y: Float) -> CodableVector3 { CodableVector3(x: 1, y: y, z: -2) }

    func testPlacingFillsAnEmptyBoxWithTheHeightAboveTheFloorToATenth() {
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        XCTAssertEqual(field.text, "1.2")
        XCTAssertEqual(field.meters, 1.2)
        XCTAssertFalse(field.isTyped)
    }

    func testARePlaceUpdatesAFilledBox() {
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        field.placed(at: spot(y: 0.84), floorY: -1.0)
        XCTAssertEqual(field.text, "1.8", "the box follows the camera, so the two can't disagree")
    }

    func testATypedHeightIsNeverWrittenOver() {
        var field = CO2HeightField()
        field.edited(to: "0.9")
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        XCTAssertEqual(field.text, "0.9")
        XCTAssertTrue(field.isTyped)
        field.placed(at: spot(y: 0.84), floorY: -1.0)
        XCTAssertEqual(field.text, "0.9")
    }

    func testChangingAFilledHeightMakesItTyped() {
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        field.edited(to: "1.25")
        XCTAssertTrue(field.isTyped)
        field.placed(at: spot(y: 0.84), floorY: -1.0)
        XCTAssertEqual(field.text, "1.25")
    }

    func testClearingWhatWasTypedLetsItFillAgain() {
        var field = CO2HeightField()
        field.edited(to: "0.9")
        field.edited(to: "")
        XCTAssertFalse(field.isTyped)
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        XCTAssertEqual(field.text, "1.2")
    }

    func testTheSameTextAsFilledIsNotATypedChange() {
        // SwiftUI may hand the box's own text back; that's no decision of the person's.
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        field.edited(to: "1.2")
        XCTAssertFalse(field.isTyped)
    }

    func testNoFloorOrAnOddHeightLeavesTheBoxAlone() {
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: nil)
        XCTAssertEqual(field.text, "")
        field.placed(at: spot(y: -2), floorY: -1.0)
        XCTAssertEqual(field.text, "", "below the floor")
        field.placed(at: spot(y: 12), floorY: -1.0)
        XCTAssertEqual(field.text, "", "10 m or more is not a height the box takes")
    }

    func testAPlaceThatCantBeReadLeavesAFilledHeightThatNoLongerMatches() {
        // A re-place in a room with no floor: the old filled height would describe the old spot, so it goes.
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        field.placed(at: spot(y: 0.84), floorY: nil)
        XCTAssertEqual(field.text, "")
    }

    func testTheHeightIsTheSameAsThePlacementCheckReads() {
        let floorY: Float = -1.0
        let position = spot(y: 0.13)
        var field = CO2HeightField()
        field.placed(at: position, floorY: floorY)
        let checked = Double(position.y - floorY)
        XCTAssertEqual(field.meters ?? 0, (checked * 10).rounded() / 10, accuracy: 1e-9)
    }

    func testTheBoxReadsCommasAndRefusesNonsense() {
        var field = CO2HeightField()
        field.edited(to: "1,5")
        XCTAssertEqual(field.meters, 1.5)
        field.edited(to: "12")
        XCTAssertNil(field.meters)
        field.edited(to: "abc")
        XCTAssertNil(field.meters)
    }
}
