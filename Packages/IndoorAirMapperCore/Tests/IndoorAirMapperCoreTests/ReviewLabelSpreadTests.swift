import XCTest
import CoreGraphics
@testable import IndoorAirMapperCore

/// Labels in the 3D review that would cover each other move apart, upward on screen. The first
/// label (the nearest to the camera) keeps its place.
final class ReviewLabelSpreadTests: XCTestCase {
    func testLabelsApartStayWhereTheyAre() {
        let rects = [CGRect(x: 0, y: 100, width: 80, height: 20), CGRect(x: 200, y: 100, width: 80, height: 20)]
        XCTAssertEqual(ReviewLabelSpread.upwardShifts(for: rects), [0, 0])
    }

    func testTwoLabelsOnTopOfEachOtherMoveApart() {
        let rect = CGRect(x: 10, y: 100, width: 80, height: 20)
        let shifts = ReviewLabelSpread.upwardShifts(for: [rect, rect])
        XCTAssertEqual(shifts[0], 0)
        XCTAssertEqual(shifts[1], 20 + ReviewLabelSpread.gapPoints, accuracy: 1e-9)
    }

    func testAStackOfThreeNeverOverlaps() {
        let rects = [CGRect(x: 0, y: 100, width: 80, height: 20), CGRect(x: 30, y: 110, width: 80, height: 20), CGRect(x: 60, y: 95, width: 80, height: 20)]
        let shifts = ReviewLabelSpread.upwardShifts(for: rects)
        let moved = zip(rects, shifts).map { $0.offsetBy(dx: 0, dy: -$1) }
        for i in moved.indices {
            for j in moved.indices where j > i {
                XCTAssertFalse(moved[i].intersects(moved[j]), "\(i) and \(j)")
            }
        }
        XCTAssertTrue(shifts.allSatisfy { $0 >= 0 })
    }

    func testNonFiniteRectsAreLeftAlone() {
        let shifts = ReviewLabelSpread.upwardShifts(for: [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)])
        XCTAssertEqual(shifts, [0, 0])
    }

    /// Task 103: in the Reset view the floor vent's label covered Window 1's name, which was nearer, so it was moved up
    /// over the window. Vent labels are placed first, so the window's name moves instead.
    func testAVentLabelKeepsItsPlaceAndTheNearerNameMoves() {
        let ventLabel = CGRect(x: 100, y: 200, width: 60, height: 20)
        let windowName = CGRect(x: 110, y: 190, width: 70, height: 20)
        let order = ReviewLabelSpread.placingOrder(depths: [9.5, 9.0], keepsPlace: [true, false])
        XCTAssertEqual(order, [0, 1])
        let shifts = ReviewLabelSpread.upwardShifts(for: order.map { [ventLabel, windowName][$0] })
        XCTAssertEqual(shifts[0], 0, "the vent label stays")
        XCTAssertGreaterThan(shifts[1], 0, "the window's name moves up")
    }

    func testThePlacingOrderIsNearestFirstWithinEachGroup() {
        XCTAssertEqual(ReviewLabelSpread.placingOrder(depths: [5, 2, 8, 1], keepsPlace: [true, false, true, false]), [0, 2, 3, 1])
        XCTAssertEqual(ReviewLabelSpread.placingOrder(depths: [3, 3, 1], keepsPlace: [false, false, false]), [2, 0, 1])
        XCTAssertEqual(ReviewLabelSpread.placingOrder(depths: [], keepsPlace: []), [])
    }
}
