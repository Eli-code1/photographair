import XCTest
@testable import IndoorAirMapperCore

/// Task 104: the line under the aim changes only once the aim has stayed in its new state for about half a second.
/// In build 97 it flipped every quarter second between four lines while the owner moved the iPad over a counter.
final class SteadyShownTests: XCTestCase {
    /// The screen looks four times a second.
    private let tick: TimeInterval = 0.25

    func testTheFirstValueShowsAtOnce() {
        var steady = SteadyShown<String>()
        XCTAssertEqual(steady.observe("Good spot, place it here", at: 10), "Good spot, place it here")
    }

    func testANewValueShowsOnlyAfterHoldingHalfASecond() {
        var steady = SteadyShown<String>()
        steady.observe("A", at: 0)
        XCTAssertEqual(steady.observe("B", at: 1.0), "A")
        XCTAssertEqual(steady.observe("B", at: 1.25), "A")
        XCTAssertEqual(steady.observe("B", at: 1.5), "B", "held for 0.5 s")
    }

    func testAValueThatComesAndGoesSoonerNeverShows() {
        var steady = SteadyShown<String>()
        steady.observe("A", at: 0)
        steady.observe("B", at: 1.0)
        steady.observe("B", at: 1.25)
        XCTAssertEqual(steady.observe("A", at: 1.5), "A")
        // B again starts its half second over.
        XCTAssertEqual(steady.observe("B", at: 1.75), "A")
        XCTAssertEqual(steady.observe("B", at: 2.0), "A")
        XCTAssertEqual(steady.observe("B", at: 2.25), "B")
    }

    func testNothingToJudgeIsAStateLikeAnyOther() {
        var steady = SteadyShown<String>()
        steady.observe("A", at: 0)
        XCTAssertEqual(steady.observe(nil, at: 1.0), "A")
        XCTAssertNil(steady.observe(nil, at: 1.5))
        XCTAssertEqual(steady.observe("A", at: 1.75), nil)
        steady.reset()
        XCTAssertEqual(steady.observe("A", at: 2.0), "A", "after a reset the next value shows at once")
    }

    /// The shape of the owner's minute (made-up timing of the same shape): the aim crossed from a good counter onto the
    /// floor, near the door and the opening and back, changing every one to three looks. Before, 30 changes in a
    /// minute; now the line changes only where the aim stayed put.
    func testTheFlickerOfFourLinesSettles() {
        let good = "Good spot, place it here", table = "Put it on a table or shelf", door = "Farther from the door", opening = "Farther from the opening"
        // One line per look, a quarter second apart.
        let looks: [String?] = [good, good, good, good, table, nil, door, nil, door, door, door, table, good, good, good, good,
                                table, table, table, table, table, nil, good, good, table, nil, door, door, door, table,
                                door, good, opening, opening, good, good, good, good, good, good, opening, table, opening, door,
                                table, table, table, door, door, table, table, table, good, good, good, good, good, good]
        var raw = 0
        var shownChanges = 0
        var steady = SteadyShown<String>()
        var lastRaw: String?? = .none
        var lastShown: String?? = .none
        for (index, look) in looks.enumerated() {
            let shown = steady.observe(look, at: Double(index) * tick)
            if let previous = lastRaw, previous != look { raw += 1 }
            if let previous = lastShown, previous != shown { shownChanges += 1 }
            lastRaw = look
            lastShown = shown
        }
        XCTAssertGreaterThanOrEqual(raw, 25)
        XCTAssertLessThanOrEqual(shownChanges, 8, "the line settles where the aim stays, not at every look")
        XCTAssertEqual(lastShown, good)
    }

    func testTheAimMarkerKeepsItsLineWhileOnlyTheDistancesMove() throws {
        var steady = SteadyShown<MonitorAim>.aimMarker()
        let near = MonitorPlacementCheck(heightAboveFloorMeters: 0.8, nearestSeatOrBedMeters: nil, nearestWindowOrDoorMeters: 1.4,
                                         nearestSupplyVentMeters: nil, verdict: .fine, monitorNearPeople: false)
        var far = near
        far.nearestWindowOrDoorMeters = 1.6
        let first = MonitorAim(look: .good, check: near, nearestZoneID: nil, symbol: SensorSpotText.goodSymbol, line: SensorSpotText.good)
        let second = MonitorAim(look: .good, check: far, nearestZoneID: nil, symbol: SensorSpotText.goodSymbol, line: SensorSpotText.good)
        steady.observe(first, at: 0)
        XCTAssertEqual(steady.observe(second, at: 0.25)?.check.nearestWindowOrDoorMeters, 1.6, "the same marker, its newest numbers")
        let move = MonitorAim(look: .advice(.raiseToHeadHeight), check: far, nearestZoneID: nil, symbol: "arrow.up", line: SensorSpotText.higher)
        XCTAssertEqual(steady.observe(move, at: 0.5)?.line, SensorSpotText.good)
        XCTAssertEqual(steady.observe(move, at: 1.0)?.line, SensorSpotText.higher)
    }
}
