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

    // MARK: Task b92

    func testASpotJustBelowTheFloorShowsZeroNotMinusZero() {
        for y: Float in [-1.001, -1.02, -1.049] {
            var field = CO2HeightField()
            field.placed(at: spot(y: y), floorY: -1.0)
            XCTAssertEqual(field.text, "0.0", "y \(y)")
            XCTAssertEqual(field.meters, 0)
            XCTAssertEqual(field.meters?.sign, .plus, "y \(y)")
            XCTAssertEqual(CO2SessionText.placement(.notPlaced(heightMeters: field.meters)), "0 m up")
        }
    }

    func testASavedMinusZeroOrAHairBelowZeroShowsZero() {
        XCTAssertEqual(CO2SessionText.placement(.notPlaced(heightMeters: -0.0)), "0 m up")
        XCTAssertEqual(CO2SessionText.placement(.notPlaced(heightMeters: -0.004)), "0 m up")
        XCTAssertEqual(CO2SessionText.placement(.notPlaced(heightMeters: 1.2)), "1.2 m up")
    }

    func testTypingMinusZeroSavesZero() {
        var field = CO2HeightField()
        field.edited(to: "-0.0")
        XCTAssertEqual(field.meters?.sign, .plus)
        XCTAssertEqual(field.meters, 0)
    }

    func testNotPlacedClearsACameraFilledHeight() {
        var field = CO2HeightField()
        field.placed(at: spot(y: 0.17), floorY: -1.0)
        XCTAssertEqual(field.text, "1.2")
        field.choseNotPlaced()
        XCTAssertEqual(field.text, "", "the camera's height described a spot that isn't the reading's any more")
        XCTAssertNil(field.meters)
        XCTAssertFalse(field.isTyped)
        field.placed(at: spot(y: 0.84), floorY: -1.0)
        XCTAssertEqual(field.text, "1.8", "placing again fills it again")
    }

    func testNotPlacedKeepsATypedHeight() {
        var field = CO2HeightField()
        field.edited(to: "0.9")
        field.choseNotPlaced()
        XCTAssertEqual(field.text, "0.9")
        XCTAssertTrue(field.isTyped)
        var changed = CO2HeightField()
        changed.placed(at: spot(y: 0.17), floorY: -1.0)
        changed.edited(to: "1.3")
        changed.choseNotPlaced()
        XCTAssertEqual(changed.text, "1.3", "a filled height the person changed is theirs")
    }

    func testNotPlacedOnAnEmptyBoxLeavesItEmpty() {
        var field = CO2HeightField()
        field.choseNotPlaced()
        XCTAssertEqual(field, CO2HeightField())
    }

    /// Audit CO2UI-14: a height the box can't read ("1.2 m", "4 ft", "120") was dropped without a word.
    func testAHeightTheBoxCannotReadSaysSo() {
        var field = CO2HeightField()
        XCTAssertNil(field.issue, "an empty box is no height, not an issue")
        for text in ["1.2 m", "4 ft", "120", "1.5.2"] {
            field.edited(to: text)
            XCTAssertEqual(field.issue, CO2SessionText.heightNotRead, text)
        }
        field.edited(to: "1,2")
        XCTAssertNil(field.issue)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.heightNotRead))
    }
}
