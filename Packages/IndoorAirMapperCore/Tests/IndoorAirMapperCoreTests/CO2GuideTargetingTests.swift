import XCTest
import simd
@testable import IndoorAirMapperCore

/// Review M2, S1 and m4 of task 104: which spot the guide leads to. Another Spot is never undone at once by an aim that
/// still rests on the old spot's green; a person who walked to a spot they like more takes it by aiming at its green;
/// Another Spot shows only when it goes somewhere. Made-up spots, none of the owner's.
final class CO2GuideTargetingTests: XCTestCase {
    private func target(_ x: Float, _ z: Float = 0, patch: Int, best: Bool = false) -> MonitorPlacementTarget {
        MonitorPlacementTarget(position: SIMD3(x, 0.75, z), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: patch,
                               roomMeters: 0.1, areaSquareMeters: best ? 0.5 : 0.2, isBest: best)
    }

    /// Looks 15 times a second from `start` for `seconds`, with the same person and aim. Returns the time after.
    @discardableResult
    private func look(_ targeting: inout CO2GuideTargeting, person: SIMD3<Float>, aim: CO2GuideAimState, patch: Int?,
                      from start: TimeInterval, seconds: TimeInterval) -> TimeInterval {
        var now = start
        while now < start + seconds - 1e-9 {
            targeting.update(person: person, aim: aim, aimedPatch: patch, now: now)
            now += 1.0 / 15
        }
        return now
    }

    func testAnotherSpotStaysOnTheNextSpotWhileTheAimStillRestsOnTheOldOne() {
        // A desk and a dresser 1.5 m apart; the person at the desk looking at its green.
        var targeting = CO2GuideTargeting(targets: [target(0, patch: 0, best: true), target(1.5, patch: 1)])
        let person = SIMD3<Float>(0, 1.3, 0.5)
        var now = look(&targeting, person: person, aim: .green, patch: 0, from: 0, seconds: 1)
        XCTAssertEqual(targeting.stage, .onGreen)
        XCTAssertTrue(targeting.anotherSpot(person: person, now: now))
        XCTAssertEqual(targeting.index, 1)
        now = look(&targeting, person: person, aim: .green, patch: 0, from: now, seconds: 3)
        XCTAssertEqual(targeting.index, 1, "the aim still on the desk's green doesn't take the target back")
        // The aim leaves the desk and comes back to rest on it: that is a choice, and the guide follows it.
        now = look(&targeting, person: person, aim: .none, patch: nil, from: now, seconds: 0.3)
        now = look(&targeting, person: person, aim: .green, patch: 0, from: now, seconds: 0.3)
        XCTAssertEqual(targeting.index, 1, "not before half a second on it")
        look(&targeting, person: person, aim: .green, patch: 0, from: now, seconds: 0.4)
        XCTAssertEqual(targeting.index, 0)
    }

    func testAfterAChangeTheAimMustRestOnTheNewPatchFromThatMoment() {
        var targeting = CO2GuideTargeting(targets: [target(0, patch: 0, best: true), target(1.5, patch: 1), target(0.8, 1, patch: 2)])
        let person = SIMD3<Float>(0.5, 1.3, 0.5)
        var now = look(&targeting, person: person, aim: .green, patch: 2, from: 0, seconds: 0.3)
        XCTAssertTrue(targeting.anotherSpot(person: person, now: now))
        XCTAssertEqual(targeting.index, 1)
        now = look(&targeting, person: person, aim: .green, patch: 2, from: now, seconds: 0.3)
        XCTAssertEqual(targeting.index, 1, "the aim was on the third spot before the change: held off until it leaves")
        now = look(&targeting, person: person, aim: .none, patch: nil, from: now, seconds: 0.2)
        now = look(&targeting, person: person, aim: .green, patch: 2, from: now, seconds: 0.4)
        XCTAssertEqual(targeting.index, 1, "a rest under half a second")
        look(&targeting, person: person, aim: .green, patch: 2, from: now, seconds: 0.2)
        XCTAssertEqual(targeting.index, 2)
    }

    func testAPersonFarFromTheTargetTakesTheSpotTheyAimAtUpClose() {
        // The desk is the best; the person prefers a shelf 3 m away and walks there.
        var targeting = CO2GuideTargeting(targets: [target(0, patch: 0, best: true), target(3, patch: 1)])
        var now = look(&targeting, person: SIMD3(1.5, 1.3, 2), aim: .none, patch: nil, from: 0, seconds: 1)
        let atTheShelf = SIMD3<Float>(3, 1.3, 0.8)
        now = look(&targeting, person: atTheShelf, aim: .none, patch: nil, from: now, seconds: 5)
        XCTAssertEqual(targeting.stage, .far, "3 m from the desk")
        XCTAssertEqual(targeting.index, 0, "standing near the shelf alone moves nothing: the person may be passing")
        XCTAssertTrue(targeting.judgesTheAim, "the aim is judged near the shelf")
        now = look(&targeting, person: atTheShelf, aim: .green, patch: 1, from: now, seconds: 0.6)
        XCTAssertEqual(targeting.index, 1, "the aim rested on the shelf's green")
        look(&targeting, person: atTheShelf, aim: .green, patch: 1, from: now, seconds: 0.6)
        XCTAssertEqual(targeting.stage, .onGreen)
    }

    func testFarFromEverySpotNothingIsJudged() {
        var targeting = CO2GuideTargeting(targets: [target(0, patch: 0, best: true), target(3, patch: 1)])
        look(&targeting, person: SIMD3(1.5, 1.3, 3), aim: .green, patch: 1, from: 0, seconds: 2)
        XCTAssertFalse(targeting.judgesTheAim)
        XCTAssertEqual(targeting.index, 0)
    }

    func testAnotherSpotShowsOnlyWhenItGoesSomewhere() {
        XCTAssertFalse(CO2GuideTargeting(targets: [target(0, patch: 0, best: true), target(0.3, patch: 1)]).canGoToAnotherSpot,
                       "the only other spot is within 0.5 m")
        XCTAssertTrue(CO2GuideTargeting(targets: [target(0, patch: 0, best: true), target(1.5, patch: 1)]).canGoToAnotherSpot)
        XCTAssertFalse(CO2GuideTargeting(targets: [target(0, patch: 0, best: true)]).canGoToAnotherSpot)
        var none = CO2GuideTargeting(targets: [])
        XCTAssertTrue(none.judgesTheAim, "with no spot to lead to, the marker judges the aim as before the guide")
        XCTAssertFalse(none.anotherSpot(person: nil, now: 0))
        XCTAssertNil(none.update(person: .zero, aim: .green, aimedPatch: nil, now: 0))
    }
}
