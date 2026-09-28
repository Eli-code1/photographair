import XCTest
@testable import IndoorAirMapperCore

/// Every principle at its limits, just inside and just outside. The limits are read from the guidance table, so
/// these tests follow the table.
final class PlacementPrincipleTests: XCTestCase {
    private let g = PlacementGuidance.generalGuidance
    private let e = 0.01

    private func mark(_ check: PlacementPrincipleCheck) -> PlacementPrincipleMark { check.mark }

    func testBreathingHeight() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.preferredIntakeHeightMeters.lowerBound, g)), .fits)
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.preferredIntakeHeightMeters.upperBound, g)), .fits)
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.preferredIntakeHeightMeters.lowerBound - e, g)), .weak)
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.preferredIntakeHeightMeters.upperBound + e, g)), .weak)
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.acceptableIntakeHeightMeters.lowerBound, g)), .weak)
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.acceptableIntakeHeightMeters.lowerBound - e, g)), .notSuggested)
        XCTAssertEqual(mark(p.breathingHeight(intakeMeters: g.acceptableIntakeHeightMeters.upperBound + e, g)), .notSuggested)
    }

    func testSupplyDistance() {
        func check(_ meters: Double) -> PlacementPrincipleMark {
            mark(PlacementPrinciples.supplyStream(supplies: [PlacementSupplyMeasurement(label: "V1", meters: meters, angleDegrees: nil, lineClear: nil)], g))
        }
        XCTAssertEqual(check(g.supplyNotSuggestedWithinMeters - e), .notSuggested)
        XCTAssertEqual(check(g.supplyNotSuggestedWithinMeters), .weak)
        XCTAssertEqual(check(g.supplyPreferredFromMeters - e), .weak)
        XCTAssertEqual(check(g.supplyPreferredFromMeters), .fits)
        XCTAssertEqual(mark(PlacementPrinciples.supplyStream(supplies: [], g)), .notKnown)
    }

    func testSupplyStreamNeedsAKnownDirectionAClearLineAndTheReach() {
        func check(meters: Double, angle: Double?, clear: Bool?) -> PlacementPrincipleMark {
            mark(PlacementPrinciples.supplyStream(supplies: [PlacementSupplyMeasurement(label: "V1", meters: meters, angleDegrees: angle, lineClear: clear)], g))
        }
        let reach = g.supplyStreamReachMeters
        let half = g.supplyStreamHalfAngleDegrees
        XCTAssertEqual(check(meters: reach, angle: half, clear: true), .notSuggested)
        XCTAssertEqual(check(meters: reach + e, angle: 0, clear: true), .fits)
        XCTAssertEqual(check(meters: 2.5, angle: half + 1, clear: true), .fits)
        XCTAssertEqual(check(meters: 2.5, angle: 0, clear: false), .fits, "an obstacle in between")
        XCTAssertEqual(check(meters: 2.5, angle: nil, clear: true), .fits, "direction not measured")
    }

    func testTowardReturn() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.towardReturn(nearestSinkMeters: nil, nearestSupplyMeters: 2, g)), .notKnown)
        XCTAssertEqual(mark(p.towardReturn(nearestSinkMeters: g.returnPreferredFromMeters, nearestSupplyMeters: 3, g)), .fits)
        XCTAssertEqual(mark(p.towardReturn(nearestSinkMeters: g.returnPreferredFromMeters - e, nearestSupplyMeters: 3, g)), .weak)
        XCTAssertEqual(mark(p.towardReturn(nearestSinkMeters: g.returnWeakWithinMeters - e, nearestSupplyMeters: 3, g)), .weak)
        XCTAssertEqual(mark(p.towardReturn(nearestSinkMeters: 2.0, nearestSupplyMeters: 1.9, g)), .weak, "closer to the supply")
        XCTAssertEqual(mark(p.towardReturn(nearestSinkMeters: 2.0, nearestSupplyMeters: nil, g)), .fits)
    }

    func testNearPeople() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: nil, g)), .notKnown)
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: g.seatNotSuggestedWithinMeters - e, g)), .notSuggested)
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: g.seatNotSuggestedWithinMeters, g)), .weak)
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: g.seatPreferredMeters.lowerBound, g)), .fits)
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: g.seatPreferredMeters.upperBound, g)), .fits)
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: g.seatWeakBeyondMeters, g)), .fits)
        XCTAssertEqual(mark(p.nearPeople(nearestSeatMeters: g.seatWeakBeyondMeters + e, g)), .weak)
    }

    func testDoorsAndWindows() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: nil, nearestWindowMeters: nil, g)), .notKnown)
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: g.doorNotSuggestedWithinMeters - e, nearestWindowMeters: nil, g)), .notSuggested)
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: g.doorNotSuggestedWithinMeters, nearestWindowMeters: nil, g)), .weak)
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: g.doorPreferredFromMeters, nearestWindowMeters: nil, g)), .fits)
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: nil, nearestWindowMeters: g.windowPreferredFromMeters - e, g)), .weak, "windows only weaken")
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: nil, nearestWindowMeters: 0.1, g)), .weak)
        XCTAssertEqual(mark(p.doorsAndWindows(nearestDoorMeters: 3, nearestWindowMeters: g.windowPreferredFromMeters, g)), .fits)
    }

    func testWallsAndCorners() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.wallsAndCorners(nearestWallMeters: g.wallNotSuggestedWithinMeters - e, wallsWithinCornerDistance: 1, g)), .notSuggested)
        XCTAssertEqual(mark(p.wallsAndCorners(nearestWallMeters: g.wallNotSuggestedWithinMeters, wallsWithinCornerDistance: 1, g)), .weak)
        XCTAssertEqual(mark(p.wallsAndCorners(nearestWallMeters: g.wallPreferredFromMeters, wallsWithinCornerDistance: 1, g)), .fits)
        XCTAssertEqual(mark(p.wallsAndCorners(nearestWallMeters: g.wallPreferredFromMeters, wallsWithinCornerDistance: 2, g)), .weak, "corner")
        XCTAssertEqual(mark(p.wallsAndCorners(nearestWallMeters: nil, wallsWithinCornerDistance: 0, g)), .notKnown)
    }

    func testFreeAir() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.freeAir(nearestObjectMeters: g.intakeClearanceMeters - e, overheadGapMeters: nil, g)), .notSuggested)
        XCTAssertEqual(mark(p.freeAir(nearestObjectMeters: g.intakeClearanceMeters, overheadGapMeters: nil, g)), .fits)
        XCTAssertEqual(mark(p.freeAir(nearestObjectMeters: nil, overheadGapMeters: g.overheadClearanceMeters - e, g)), .notSuggested)
        XCTAssertEqual(mark(p.freeAir(nearestObjectMeters: nil, overheadGapMeters: g.overheadClearanceMeters, g)), .fits)
    }

    func testOtherSourcesAndSamplers() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.otherSources(nearestSource: nil, nearestSamplerMeters: nil, g)), .fits)
        XCTAssertEqual(mark(p.otherSources(nearestSource: ("F1 stove", g.sourcePreferredFromMeters - e), nearestSamplerMeters: nil, g)), .weak)
        XCTAssertEqual(mark(p.otherSources(nearestSource: ("F1 stove", g.sourcePreferredFromMeters), nearestSamplerMeters: nil, g)), .fits)
        XCTAssertEqual(mark(p.otherSources(nearestSource: nil, nearestSamplerMeters: g.otherSamplerMinimumMeters - e, g)), .notSuggested)
        XCTAssertEqual(mark(p.otherSources(nearestSource: nil, nearestSamplerMeters: g.otherSamplerMinimumMeters, g)), .fits)
    }

    func testStableAndReachable() {
        let p = PlacementPrinciples.self
        XCTAssertEqual(mark(p.stableAndReachable(intakeMeters: g.maximumReachableIntakeHeightMeters, onFurniture: true, g)), .fits)
        XCTAssertEqual(mark(p.stableAndReachable(intakeMeters: g.maximumReachableIntakeHeightMeters + e, onFurniture: false, g)), .notSuggested)
        XCTAssertTrue(p.stableAndReachable(intakeMeters: 1.2, onFurniture: false, g).sentence.contains("power outlet"))
    }

    func testCentral() {
        XCTAssertEqual(mark(PlacementPrinciples.central(distanceFromMiddleMeters: nil, roomRadiusMeters: nil)), .notKnown)
        let middle = PlacementPrinciples.central(distanceFromMiddleMeters: 0, roomRadiusMeters: 4)
        let edge = PlacementPrinciples.central(distanceFromMiddleMeters: 3, roomRadiusMeters: 4)
        XCTAssertGreaterThan(middle.credit, edge.credit)
    }

    func testEverySentenceIsPlainAndHasNoScore() {
        let checks = [
            PlacementPrinciples.breathingHeight(intakeMeters: 1.2, g),
            PlacementPrinciples.supplyStream(supplies: [PlacementSupplyMeasurement(label: "V1", meters: 2.5, angleDegrees: 10, lineClear: true)], g),
            PlacementPrinciples.towardReturn(nearestSinkMeters: 0.3, nearestSupplyMeters: 2, g),
            PlacementPrinciples.nearPeople(nearestSeatMeters: 0.4, g),
            PlacementPrinciples.doorsAndWindows(nearestDoorMeters: 1.5, nearestWindowMeters: 0.5, g),
            PlacementPrinciples.wallsAndCorners(nearestWallMeters: 0.4, wallsWithinCornerDistance: 2, g),
            PlacementPrinciples.freeAir(nearestObjectMeters: 0.1, overheadGapMeters: 0.1, g),
            PlacementPrinciples.otherSources(nearestSource: ("F1 stove", 0.5), nearestSamplerMeters: 1.0, g),
            PlacementPrinciples.stableAndReachable(intakeMeters: 1.2, onFurniture: false, g),
            PlacementPrinciples.central(distanceFromMiddleMeters: 1, roomRadiusMeters: 3),
        ]
        XCTAssertEqual(checks.map(\.principle), PlacementPrinciple.allCases)
        for check in checks {
            XCTAssertFalse(check.sentence.isEmpty)
            XCTAssertTrue(check.sentence.hasSuffix("."), check.sentence)
            for token in ["%", "score", "\u{2014}", "m/s", "CFM", "ACH"] {
                XCTAssertFalse(check.sentence.contains(token), check.sentence)
            }
        }
    }
}
