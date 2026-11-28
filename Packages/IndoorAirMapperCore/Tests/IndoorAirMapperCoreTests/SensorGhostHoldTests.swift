import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 127 (A3, the owner on build 102: "It looked like the green thing was way. way off the table"): while he stood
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
}
