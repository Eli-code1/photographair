import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 127 (A3, the owner on build 102: "It looked like the green thing was way. way off the table"): while they stood
/// near the spot, the white sensor flipped every look for about 10 s between the spot and wherever the aim met a level
/// surface (the floor, the bed). Made-up readings, none of the owner's.
final class SensorGhostHoldTests: XCTestCase {
    private let floorY: Float = -1.25
    private let tableY: Float = -1.25 + 0.75

    // MARK: - The hold

    func testTheGhostKeepsItsPlaceWhileTheAimFlipsEveryLook() {
        var hold = SensorGhostHold()
        XCTAssertEqual(hold.update(.atTheSpot, aimY: nil, now: 0), .atTheSpot, "the first look up close shows at once")
        // The aim meets the bed one look and nothing level the next, 70 ms apart, for 10 s.
        var now: TimeInterval = 0
        var places: Set<SensorGhost.Place> = []
        for index in 1...140 {
            now += 0.07
            let newest: SensorGhost.Place = index % 2 == 0 ? .atTheAim : .atTheSpot
            places.insert(hold.update(newest, aimY: floorY + 0.72, now: now))
        }
        XCTAssertEqual(places, [.atTheSpot], "it never moved")
        XCTAssertEqual(hold.moves, 0)
    }

    func testTheGhostGoesToTheAimOnceTheAimHasHeldThereForAboutAThirdOfASecond() {
        var hold = SensorGhostHold()
        hold.update(.atTheSpot, aimY: nil, now: 0)
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY, now: 1.0), .atTheSpot)
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY, now: 1.2), .atTheSpot, "0.2 s: not yet")
        XCTAssertFalse(hold.followsTheAim, "held on the spot, so Place Here doesn't take the cross")
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY + 0.01, now: 1.0 + CO2GuideConstants.ghostHoldSeconds), .atTheAim)
        XCTAssertTrue(hold.followsTheAim)
        XCTAssertEqual(hold.moves, 1)
        XCTAssertEqual(CO2GuideConstants.ghostHoldSeconds, 0.3, accuracy: 1e-9)
    }

    func testTheGhostGoesBackToTheSpotOnlyAfterTheAimHasLeftItsSurfaceForAThirdOfASecond() {
        var hold = SensorGhostHold()
        hold.update(.atTheAim, aimY: tableY, now: 0)
        XCTAssertTrue(hold.followsTheAim)
        XCTAssertEqual(hold.update(.atTheSpot, aimY: nil, now: 0.1), .atTheAim, "the cross slipped onto the wall for a moment")
        XCTAssertFalse(hold.followsTheAim, "it stands where it stood, not under the cross")
        XCTAssertEqual(hold.heldSurfaceY, tableY)
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY, now: 0.2), .atTheAim)
        XCTAssertTrue(hold.followsTheAim, "back on its surface, it follows the cross again")
        XCTAssertEqual(hold.update(.atTheSpot, aimY: nil, now: 0.3), .atTheAim)
        XCTAssertEqual(hold.update(.atTheSpot, aimY: nil, now: 0.61), .atTheSpot, "the wall held for 0.31 s")
        XCTAssertEqual(hold.moves, 1)
    }

    func testAnAimThatJumpsToAnotherSurfaceWaitsAsLongAsASwitch() {
        var hold = SensorGhostHold()
        hold.update(.atTheAim, aimY: tableY, now: 0)
        // On the same top the LiDAR's reading wanders a few centimetres: the ghost follows at once.
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY + 0.025, now: 0.07), .atTheAim)
        XCTAssertTrue(hold.followsTheAim)
        // A stool 25 cm lower: another surface.
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY - 0.25, now: 0.14), .atTheAim)
        XCTAssertFalse(hold.followsTheAim, "it stays on the table while the stool is new")
        XCTAssertEqual(hold.heldSurfaceY ?? 0, tableY + 0.025, accuracy: 1e-6)
        hold.update(.atTheAim, aimY: tableY - 0.25, now: 0.3)
        hold.update(.atTheAim, aimY: tableY - 0.25, now: 0.45)
        XCTAssertTrue(hold.followsTheAim, "after 0.31 s on the stool it stands there")
        XCTAssertEqual(hold.heldSurfaceY ?? 0, tableY - 0.25, accuracy: 1e-6)
        XCTAssertEqual(hold.moves, 1)
    }

    func testFarAwayThereIsNoGhostAtOnce() {
        var hold = SensorGhostHold()
        hold.update(.atTheAim, aimY: tableY, now: 0)
        XCTAssertEqual(hold.update(.none, aimY: nil, now: 0.05), SensorGhost.Place.none)
        XCTAssertFalse(hold.followsTheAim)
        XCTAssertEqual(hold.update(.atTheSpot, aimY: nil, now: 0.1), .atTheSpot, "close again: it shows at once")
    }

    func testAPauseInTheLooksStartsTheWaitAgain() {
        var hold = SensorGhostHold()
        hold.update(.atTheSpot, aimY: nil, now: 0)
        hold.update(.atTheAim, aimY: tableY, now: 0.1)
        // No looks for 2 s (the place wasn't confirmed, nothing was drawn), then the same aim once.
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY, now: 2.1), .atTheSpot, "two looks 2 s apart are not 0.3 s of holding")
        XCTAssertEqual(hold.update(.atTheAim, aimY: tableY, now: 2.41), .atTheAim)
    }

    // MARK: - Where the ghost may stand at the aim

    func testTheGhostNeverGoesToTheFloorWhileTheSpotIsOnATop() {
        XCTAssertFalse(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.03, floorY: floorY, targetIsOnTheFloor: false),
                       "the floor while the spot is on a top")
        XCTAssertFalse(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.38, floorY: floorY, targetIsOnTheFloor: false),
                       "a low step or a stool: under the check's breathing zone")
        XCTAssertTrue(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.72, floorY: floorY, targetIsOnTheFloor: false), "a bed at 72 cm")
        XCTAssertTrue(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.49, floorY: floorY, targetIsOnTheFloor: false),
                      "a top the live tops allow at 50 cm, read a centimetre low")
        XCTAssertTrue(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 1.27, floorY: floorY, targetIsOnTheFloor: false),
                      "the highest top the green is drawn on, read 2 cm high")
        XCTAssertFalse(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 1.4, floorY: floorY, targetIsOnTheFloor: false), "too high for the green")
        XCTAssertTrue(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.03, floorY: floorY, targetIsOnTheFloor: true),
                      "a room with no tops: its marked spot is on the floor")
        XCTAssertTrue(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.03, floorY: nil, targetIsOnTheFloor: false), "no floor known: as before")
        XCTAssertTrue(SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.4, floorY: floorY, targetIsOnTheFloor: false, onDrawnGreen: true),
                      "drawn green always takes it")
    }

    func testAnAimOnTheFloorKeepsTheGhostOnTheSpotAndPlaceHereTakesTheTopUnderIt() {
        let canTake = SensorGhost.aimCanTakeTheSensor(aimY: floorY + 0.03, floorY: floorY, targetIsOnTheFloor: false)
        let newest = SensorGhost.place(stage: .close, aimIsOnALevelSurface: canTake)
        XCTAssertEqual(newest, .atTheSpot)
        var hold = SensorGhostHold()
        let shown = hold.update(newest, aimY: floorY + 0.03, now: 0)
        XCTAssertEqual(SensorGhost.placeHereTakes(shown, followsTheAim: hold.followsTheAim), .theTopUnderTheSpot)
    }

    /// Review 2, M1 of task 104 kept: Place Here stores where the ghost stands, also while it is held.
    func testPlaceHereStoresWhereTheHeldGhostStands() {
        XCTAssertEqual(SensorGhost.placeHereTakes(.none, followsTheAim: false), .theAim, "no ghost: the cross, as far away")
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheAim, followsTheAim: true), .theAim, "the ghost is under the cross")
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheAim, followsTheAim: false), .theSurfaceUnderTheGhost,
                       "held where the aim was: the surface straight down under it, never the cross")
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheSpot, followsTheAim: false), .theTopUnderTheSpot)
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheSpot, followsTheAim: true), .theTopUnderTheSpot)
    }

    func testTheSurfaceUnderAHeldGhostCountsOnlyWhereItStands() {
        let stood = SIMD3<Float>(1, tableY, 2)
        XCTAssertTrue(SensorGhost.isUnderTheGhost(stood + SIMD3(0.01, 0.02, 0), normalY: 1, ghost: stood))
        XCTAssertFalse(SensorGhost.isUnderTheGhost(stood + SIMD3(0, 0.06, 0), normalY: 1, ghost: stood), "a book on it is another surface")
        XCTAssertFalse(SensorGhost.isUnderTheGhost(stood + SIMD3(0.05, 0, 0), normalY: 1, ghost: stood), "5 cm aside")
        XCTAssertFalse(SensorGhost.isUnderTheGhost(stood, normalY: 0.5, ghost: stood), "not level")
    }

    // MARK: - Review 1

    private func aim(_ x: Float, _ y: Float, _ z: Float, patch: Int? = nil, green: Bool = false) -> SensorGhostHold.Look {
        SensorGhostHold.Look(.atTheAim, aim: SIMD3(x, y, z), patch: patch, onTheTargetsGreen: green)
    }

    /// I1: a desk at 0.75 m and the bed beside it at 0.72 m are two surfaces, though their heights agree.
    func testADeskAndTheBedBesideItAtOneHeightAreTwoSurfaces() {
        let desk = aim(0, floorY + 0.75, 0, patch: 0, green: true)
        let bed = aim(1, floorY + 0.72, 0)
        for start in [desk, SensorGhostHold.Look(.atTheSpot)] {
            var hold = SensorGhostHold()
            hold.update(start, now: 0)
            var now: TimeInterval = 0
            var places: Set<SensorGhost.Place> = []
            var heldX: Set<Float> = []
            for index in 1...143 {
                now += 0.07
                places.insert(hold.update(index % 2 == 0 ? desk : bed, now: now))
                if let x = hold.heldAim?.x { heldX.insert(x) }
            }
            XCTAssertEqual(places, [start.place], "the desk and the bed take turns for 10 s: it never moves")
            XCTAssertEqual(hold.moves, 0)
            XCTAssertTrue(heldX.allSatisfy { $0 == 0 }, "never drawn on the bed")
            // Then a steady 0.3 s on the bed: one move.
            for _ in 0..<5 { now += 0.07; hold.update(bed, now: now) }
            XCTAssertEqual(hold.place, .atTheAim)
            XCTAssertEqual(hold.heldAim?.x, 1)
            XCTAssertEqual(hold.moves, 1)
        }
    }

    func testACrossSweepingOverOneTableIsFollowedAtOnce() {
        var hold = SensorGhostHold()
        hold.update(aim(0, tableY, 0), now: 0)
        // 3 cm a look across a 2 m counter with no green: the ghost follows every look.
        for index in 1...60 {
            hold.update(aim(Float(index) * 0.03, tableY + (index % 2 == 0 ? 0.01 : -0.01), 0), now: Double(index) / 15)
            XCTAssertTrue(hold.followsTheAim, "look \(index)")
        }
        XCTAssertEqual(hold.moves, 0)
        // Across one patch of green a jump of more than the step is the same surface.
        hold.update(aim(0, tableY, 0, patch: 2), now: 5)
        XCTAssertFalse(hold.followsTheAim, "back 1.8 m in one look: another place, it waits")
        hold.forget()
        hold.update(aim(0, tableY, 0, patch: 2), now: 6)
        hold.update(aim(0.6, tableY, 0.1, patch: 2), now: 6.07)
        XCTAssertTrue(hold.followsTheAim, "on one drawn patch")
    }

    /// I2: on the bed, then the cross on the target's green flips level, not level, every look: the ghost leaves the bed
    /// in 0.3 to 0.4 s.
    func testTheGhostLeavesTheBedWhileTheCrossFlipsOnTheGreen() {
        var hold = SensorGhostHold()
        let bed = aim(1, floorY + 0.72, 0)
        hold.update(bed, now: 0)
        let green = aim(-1, floorY + 0.97, 0.5, patch: 0, green: true)
        var now: TimeInterval = 0
        var leftAt: TimeInterval?
        for index in 1...20 {
            now += 0.07
            hold.update(index % 2 == 1 ? green : SensorGhostHold.Look(.atTheSpot), now: now)
            if leftAt == nil, hold.heldAim?.x != 1 { leftAt = now }
        }
        // Measured from the first look on the green.
        let left = (leftAt ?? 9) - 0.07
        XCTAssertGreaterThanOrEqual(left, 0.3 - 1e-6)
        XCTAssertLessThanOrEqual(left, 0.4 + 1e-6)
        XCTAssertNotEqual(hold.heldAim?.x, 1)
    }

    /// I2: two places taking turns that both differ from the held one, and neither on the green: back to the spot once
    /// the held place hasn't been seen for 0.3 s.
    func testTheHoldNeverGetsStuckBetweenTwoNewPlaces() {
        var hold = SensorGhostHold()
        hold.update(aim(1, floorY + 0.72, 0), now: 0)
        let desk = aim(-1, floorY + 0.75, 1)
        var now: TimeInterval = 0
        var places: [SensorGhost.Place] = []
        for index in 1...10 {
            now += 0.07
            places.append(hold.update(index % 2 == 1 ? desk : SensorGhostHold.Look(.atTheSpot), now: now))
        }
        XCTAssertEqual(hold.place, .atTheSpot, "after 0.3 s without the bed")
        XCTAssertEqual(places.prefix(4), [.atTheAim, .atTheAim, .atTheAim, .atTheAim])
    }

    func testPlaceHereRefusesAHeldGhostOffTheScreen() {
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheAim, followsTheAim: false, heldGhostOnScreen: false), .nothing)
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheAim, followsTheAim: false, heldGhostOnScreen: true), .theSurfaceUnderTheGhost)
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheAim, followsTheAim: true, heldGhostOnScreen: false), .theAim,
                       "under the cross it is where the cross is")
        XCTAssertEqual(SensorGhost.placeHereTakes(.atTheSpot, followsTheAim: false, heldGhostOnScreen: false), .theTopUnderTheSpot)
    }

    /// Minor 2: a forgotten hold keeps nothing of before; the next look shows at once.
    func testAForgottenHoldShowsTheNextLookAtOnce() {
        var hold = SensorGhostHold()
        hold.update(aim(1, tableY, 0), now: 0)
        hold.update(SensorGhostHold.Look(.atTheSpot), now: 0.1)
        hold.forget()
        XCTAssertEqual(hold.place, SensorGhost.Place.none)
        XCTAssertNil(hold.heldAim)
        XCTAssertFalse(hold.followsTheAim)
        XCTAssertEqual(hold.update(SensorGhostHold.Look(.atTheSpot), now: 0.15), .atTheSpot, "at once, no wait left from before")
        XCTAssertEqual(hold.moves, 0)
    }

    /// The open point: the soft bed never held, so the ghost stayed on the spot; the recorder can say where the cross was.
    func testTheNewestUnheldAimIsKeptForTheRecorder() {
        var hold = SensorGhostHold()
        hold.update(SensorGhostHold.Look(.atTheSpot), now: 0)
        hold.update(aim(1, floorY + 0.72, 0), now: 0.07)
        XCTAssertEqual(hold.place, .atTheSpot)
        XCTAssertEqual(hold.newestUnheldAim, SIMD3(1, floorY + 0.72, 0))
        hold.update(SensorGhostHold.Look(.atTheSpot), now: 0.14)
        XCTAssertNil(hold.newestUnheldAim)
    }

    // MARK: - Review 2

    /// Minor 1: from a desk (not the target), one look on the floor on the way, then steady on the bed: straight to the
    /// bed, one move, never by way of the spot.
    func testAMoveBetweenTwoSurfacesGoesStraightThere() {
        var hold = SensorGhostHold()
        hold.update(aim(0, floorY + 0.75, 0), now: 0)
        hold.update(SensorGhostHold.Look(.atTheSpot), now: 0.07)
        var now: TimeInterval = 0.07
        var places: [SensorGhost.Place] = []
        while hold.heldAim?.x != 1, now < 1 {
            now += 0.07
            places.append(hold.update(aim(1, floorY + 0.72, 0), now: now))
        }
        XCTAssertEqual(hold.heldAim?.x, 1)
        XCTAssertLessThanOrEqual(now, 0.5, "the bed's 0.3 s (the first look after 0.44 s) wins before the drop back at 0.57 s")
        XCTAssertFalse(places.contains(.atTheSpot), "never by way of the spot")
        XCTAssertEqual(hold.moves, 1)
        XCTAssertEqual(CO2GuideConstants.ghostDropBackSeconds, 0.5, accuracy: 1e-9)
    }

    /// Minor 2: the ghost follows from the desk's green onto the bed's edge beside it; the desk's far end is then
    /// another surface (the patch went with the reading), so it waits.
    func testAHeldPatchNeverOutlivesTheReadingItCameFrom() {
        var hold = SensorGhostHold()
        hold.update(aim(0, tableY, 0, patch: 0), now: 0)
        hold.update(aim(0.2, tableY - 0.02, 0), now: 0.07)
        XCTAssertTrue(hold.followsTheAim, "the bed's edge 20 cm on, at one height: followed")
        XCTAssertNil(hold.heldPatch)
        hold.update(aim(-1, tableY, 0, patch: 0), now: 0.14)
        XCTAssertFalse(hold.followsTheAim, "the desk's far end a metre back waits")
        XCTAssertEqual(hold.heldAim?.x, 0.2)
    }
}
