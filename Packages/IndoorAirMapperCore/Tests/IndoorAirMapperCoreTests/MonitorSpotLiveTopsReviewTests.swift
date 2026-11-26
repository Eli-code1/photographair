import XCTest
import simd
@testable import IndoorAirMapperCore

/// The review of task 108: things standing on a top, a monitor riser, the sensor itself or a sink's basin never set the
/// green's height (M1); the ring, the pin, the see-through sensor and Place Here use the green's agreed height (S1); a
/// room whose green tops are all refused leads nowhere wrong (S2); a change of the room's position starts the readings
/// again (S3); a top whose real surface can't be found is drawn on its box after a while (S5); and no line sends the
/// person to a green that isn't drawn yet, nor is the see-through sensor green before it is (m2, m5). Made-up rooms of
/// the shapes the review names, none of the owner's.
final class MonitorSpotLiveTopsReviewTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let floorY: Float = -1.25
    private let up = SIMD3<Float>(0, 1, 0)

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// Walls 2.4 m high around a 3 m by 3 m floor (x 0 to 3, z 0 to 3).
    private func walls() throws -> [RoomSurface] {
        let middle = floorY + 1.2
        return [
            RoomSurface(kind: .wall, transform: try transform(1.5, middle, 0), dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(1.5, middle, 3), dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, middle, 1.5).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(3, middle, 1.5).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(1.5, floorY, 1.5), dimensions: CodableVector3(x: 3, y: 3, z: 0)),
        ]
    }

    private func standing(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, floorY + height / 2, z),
                   dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    private func room(_ objects: [RoomObject]) throws -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: try walls(), objects: objects, capturedAt: date)
    }

    /// A desk 1.2 m by 0.6 m, 0.75 m high, in the middle of the room (x 0.9 to 2.1, z 1.2 to 1.8).
    private func desk() throws -> RoomObject {
        try standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
    }

    /// The vanity of the owner's bathroom shape: 0.9 by 0.55 m, 0.78 m high, a sink set into its left half.
    private func vanityRoom() throws -> (geometry: RoomGeometry, vanity: RoomObject, sink: RoomObject, boxTopY: Float) {
        let vanity = try standing("storage", x: 1.5, z: 0.525, width: 0.9, depth: 0.55, height: 0.78)
        let sink = RoomObject(category: "sink", transform: try transform(1.27, floorY + 0.78 - 0.1, 0.52),
                              dimensions: CodableVector3(x: 0.42, y: 0.2, z: 0.38))
        return (try room([sink, vanity]), vanity, sink, floorY + 0.78)
    }

    /// The reading of a level surface at (x, y, z).
    private func at(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3(x, y, z) }

    // MARK: - M1, things on a top

    func testAMonitorRiserOnTheDeskNeverSetsTheGreensHeight() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.contains { $0.objectID == desk.id }, "the desk has green")
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let riserY = deskY + 0.12
        // A riser 60 by 25 cm at the back of the desk (x 1.2 to 1.8, z 1.55 to 1.8): six places, 20 and 15 cm apart.
        for x: Float in [1.25, 1.45, 1.65] {
            for z: Float in [1.6, 1.75] { live.read(at(x, riserY, z), normal: up) }
        }
        // Four places on the desk in front of it and beside it.
        live.read(at(1.0, deskY, 1.3), normal: up)
        live.read(at(1.3, deskY + 0.003, 1.3), normal: up)
        live.read(at(1.7, deskY, 1.3), normal: up)
        live.read(at(2.0, deskY + 0.002, 1.45), normal: up)
        guard case .found(let y) = live.state(of: desk.id) else { return XCTFail("the desk is found") }
        XCTAssertEqual(y, deskY, accuracy: 0.004, "the desk, not the riser 12 cm above it")
        // More readings on the riser never lift it.
        for x: Float in [1.3, 1.5, 1.7] { live.read(at(x, riserY + 0.001, 1.68), normal: up) }
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004)
    }

    func testTheRealSensorOnTheTableAimedAtDoesNotSetTheHeight() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let sensorTop = deskY + 0.08
        // The cross held still on the sensor's top, across a 5 cm cell edge (x 1.525), and moved over it a little.
        live.read(at(1.524, sensorTop, 1.5), normal: up, from: .aim)
        live.read(at(1.526, sensorTop, 1.5), normal: up, from: .aim)
        live.read(at(1.56, sensorTop + 0.002, 1.54), normal: up, from: .aim)
        live.read(at(1.49, sensorTop, 1.46), normal: up)
        XCTAssertEqual(live.state(of: desk.id), .looking, "a 10 cm sensor is no top")
        // The desk round it.
        live.read(at(1.0, deskY, 1.3), normal: up)
        live.read(at(1.3, deskY, 1.7), normal: up)
        live.read(at(1.9, deskY + 0.002, 1.35), normal: up)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004)
    }

    func testTheSinksBasinUnderTheCounterIsNotTheTop() throws {
        let vanity = try vanityRoom()
        let spots = MonitorPlacementSpots.find(geometry: vanity.geometry, vents: [])
        XCTAssertTrue(spots.patches.contains { $0.objectID == vanity.vanity.id })
        var live = MonitorSpotLiveTops(spots: spots, geometry: vanity.geometry)
        let counterY = vanity.boxTopY + 0.09
        let basinY = counterY - 0.15
        // The real basin is a little wider than the scan's sink box (x 1.06 to 1.48): its bottom reads at the box's
        // edge, over the green, and inside the box.
        for z: Float in [0.35, 0.52, 0.69] { live.read(at(1.51, basinY, z), normal: up) }
        for z: Float in [0.4, 0.6] { live.read(at(1.3, basinY + 0.003, z), normal: up) }
        XCTAssertEqual(live.state(of: vanity.vanity.id), .looking, "the basin is not the counter")
        // The counter to its right.
        live.read(at(1.6, counterY, 0.3), normal: up)
        live.read(at(1.9, counterY + 0.002, 0.45), normal: up)
        live.read(at(1.7, counterY, 0.75), normal: up)
        XCTAssertEqual(live.state(of: vanity.vanity.id).drawnY ?? 0, counterY, accuracy: 0.004)
    }

    func testAimReadingsAloneNeverFindATop() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        for (x, z) in [(1.0, 1.3), (1.3, 1.7), (1.9, 1.35), (1.6, 1.6)] as [(Float, Float)] {
            live.read(at(x, deskY, z), normal: up, from: .aim)
        }
        XCTAssertEqual(live.state(of: desk.id), .looking, "the aim alone can rest on anything")
        live.read(at(1.5, deskY, 1.5), normal: up)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004, "one look of its own and the desk is found")
    }

    func testTwoGroupsOfTheSameSizeTheLowerStaysAndTheGreenDoesNotJump() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let booksY = deskY + 0.05
        // A wide stack of books on the left half, the desk on the right half: three places each.
        for (x, z) in [(1.0, 1.3), (1.2, 1.7), (1.25, 1.35)] as [(Float, Float)] { live.read(at(x, booksY, z), normal: up) }
        for (x, z) in [(1.7, 1.3), (2.0, 1.7), (1.95, 1.35)] as [(Float, Float)] { live.read(at(x, deskY, z), normal: up) }
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004)
        // One more place on the books.
        live.read(at(1.1, booksY, 1.5), normal: up)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004, "the green stays on the desk")
    }

    // MARK: - S1, one height for the ring, the pin, the see-through sensor and Place Here

    func testTheSpotStandsOnTheGreensAgreedHeightNotOnABookUnderIt() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == desk.id })
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertEqual(live.spot(for: target), target.position, "before the top is found: the scan's box")
        let deskY = floorY + 0.03 + 0.75
        // A book lies on the spot: the reading straight down under it.
        live.read(target.position + SIMD3(0, 0.07, 0), normal: up)
        XCTAssertEqual(live.spot(for: target).y, target.position.y, accuracy: 1e-5, "one reading is no height")
        live.read(at(1.0, deskY, 1.3), normal: up)
        live.read(at(1.3, deskY, 1.7), normal: up)
        live.read(at(1.9, deskY, 1.35), normal: up)
        let drawn = try XCTUnwrap(live.state(of: desk.id).drawnY)
        XCTAssertEqual(live.spot(for: target).y, drawn, accuracy: 1e-6, "the same number as the green")
        XCTAssertEqual(SIMD2(live.spot(for: target).x, live.spot(for: target).z), SIMD2(target.position.x, target.position.z))
    }

    // MARK: - S2, every green top refused

    func testRefusedTopsAreNoGreenWaitingSoTheAimIsJudgedAsInARoomWithoutGreen() throws {
        // A coffee table whose box says 0.52 m but whose real top reads 0.44 m: the room's only top.
        let coffee = try standing("table", x: 1.5, z: 2.4, width: 0.8, depth: 0.5, height: 0.52)
        let geometry = try room([coffee])
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        XCTAssertTrue(zones.spots.patches.contains { $0.objectID == coffee.id })
        var live = MonitorSpotLiveTops(spots: zones.spots, geometry: geometry)
        for (x, z) in [(1.2, 2.25), (1.8, 2.3), (1.5, 2.55)] as [(Float, Float)] { live.read(at(x, floorY + 0.44, z), normal: up) }
        XCTAssertTrue(live.state(of: coffee.id).isRefused)
        let shown = live.shown(zones.spots)
        XCTAssertFalse(shown.isDrawn)
        XCTAssertFalse(shown.hasGreen, "a refused top is no green waiting to show")
        // A shelf the scan missed, at 0.95 m by the wall: the aim gets its check mark there.
        let shelf = at(1.5, floorY + 0.95, 0.6)
        XCTAssertEqual(zones.showing(shown).aim(at: shelf)?.look, .good)
    }

    func testEveryTargetRefusedLeavesTheGuideWithNoSpotAndOneAllowedAgainBringsItBack() {
        let a = MonitorPlacementTarget(position: SIMD3(0, 0.5, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                       roomMeters: 0.2, areaSquareMeters: 0.4, isBest: true)
        var b = a
        b.objectID = UUID()
        b.patchIndex = 1
        b.position = SIMD3(1.5, 0.5, 0)
        b.isBest = false
        var targeting = CO2GuideTargeting(targets: [a, b])
        var refused: Set<UUID?> = [a.objectID, b.objectID]
        XCTAssertEqual(targeting.leaveARefusedSpot({ refused.contains($0.objectID) }, person: nil, now: 1), .everyLiveTopRefused)
        XCTAssertNil(targeting.target, "the guide leads to no refused top")
        XCTAssertTrue(targeting.judgesTheAim, "as in a room with no spot to lead to")
        XCTAssertFalse(targeting.canGoToAnotherSpot)
        XCTAssertEqual(CO2GuidePhase.message(for: targeting.stage, target: targeting.target), .co2GuideNoSpot)
        XCTAssertNil(targeting.leaveARefusedSpot({ refused.contains($0.objectID) }, person: nil, now: 2), "nothing new")
        refused = [a.objectID]
        XCTAssertEqual(targeting.leaveARefusedSpot({ refused.contains($0.objectID) }, person: nil, now: 3), .liveTopAllowed)
        XCTAssertEqual(targeting.target?.objectID, b.objectID)
    }

    // MARK: - S3, the room's position checked again

    func testStartingAgainForgetsTheReadingsOfTheOldPosition() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let places: [(Float, Float)] = [(1.0, 1.3), (1.3, 1.7), (1.9, 1.35), (1.6, 1.6), (1.1, 1.65)]
        for (x, z) in places { live.read(at(x, deskY, z), normal: up) }
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004)
        // The check passed again with the true floor 3 cm different.
        live.startAgain()
        XCTAssertFalse(live.isSettled, "its points are looked at again")
        XCTAssertNotNil(live.nextProbe(at: 100))
        live.read(at(1.0, deskY - 0.03, 1.3), normal: up)
        live.read(at(1.3, deskY - 0.03, 1.7), normal: up)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004, "drawn where it was until new readings agree")
        live.read(at(1.9, deskY - 0.03, 1.35), normal: up)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY - 0.03, accuracy: 1e-4,
                       "only the new readings count: the old five would have held it")
    }

    func testTheReadingsStartAgainWhenThePositionIsCheckedAgainOrCorrected() {
        let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0)
        let first = MonitorSpotLiveTops.Frame(stamp: stamp, trueFloorShiftMeters: -0.015, originMoves: 0)
        XCTAssertFalse(MonitorSpotLiveTops.Frame.startsAgain(from: first, to: first, verifiedAgain: false))
        XCTAssertTrue(MonitorSpotLiveTops.Frame.startsAgain(from: first, to: first, verifiedAgain: true), "the check passed again")
        var shifted = first
        shifted.trueFloorShiftMeters = 0.015
        XCTAssertTrue(MonitorSpotLiveTops.Frame.startsAgain(from: first, to: shifted, verifiedAgain: false))
        var moved = first
        moved.originMoves = 1
        XCTAssertTrue(MonitorSpotLiveTops.Frame.startsAgain(from: first, to: moved, verifiedAgain: false), "the marker put the origin back")
        var newEpoch = first
        newEpoch.stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 4, disturbance: 0)
        XCTAssertTrue(MonitorSpotLiveTops.Frame.startsAgain(from: first, to: newEpoch, verifiedAgain: false))
    }

    // MARK: - S5, a top whose real surface isn't found

    func testATopNotFoundAfterEightSecondsInViewIsDrawnOnItsBox() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        // A glass top: every ray goes through to the floor, far under the box.
        var now: TimeInterval = 10
        var changed = false
        while now < 10 + MonitorSpotLiveTops.giveUpSeconds - 0.2 {
            if let probe = live.nextProbe(at: now) {
                live.read(SIMD3(probe.point.x, floorY, probe.point.z), normal: up)
                changed = live.probeLooked(probe, inView: true, at: now) || changed
            }
            now += 0.1
        }
        XCTAssertFalse(changed)
        XCTAssertEqual(live.state(of: desk.id), .looking)
        while now < 10 + MonitorSpotLiveTops.giveUpSeconds + 0.5 {
            if let probe = live.nextProbe(at: now) { changed = live.probeLooked(probe, inView: true, at: now) || changed }
            now += 0.1
        }
        XCTAssertTrue(changed)
        let box = try XCTUnwrap(spots.patches.first { $0.objectID == desk.id }).topY
        XCTAssertEqual(live.state(of: desk.id), .onTheBox(y: box), "drawn on the box as before")
        XCTAssertFalse(live.shown(spots).drawings.isEmpty)
        XCTAssertTrue(live.isSettled)
        // Second review S-new-3: from afar no more looks for it; up close it is still read once a second.
        XCTAssertNil(live.nextProbe(at: now + 5, from: SIMD3(1.5, 0, -3.5)), "no more looks for it from afar")
        XCTAssertNotNil(live.nextProbe(at: now + 5, from: SIMD3(1.5, 0, 0.6)), "read again up close")
        // The aim on the real top 12 cm above the box is judged on the green under it.
        let aimed = SIMD3<Float>(1.5, box + 0.12, 1.5)
        XCTAssertEqual(live.onItsBox(aimed)?.y ?? 0, box, accuracy: 1e-5)
        XCTAssertNil(live.onItsBox(SIMD3(2.6, box, 0.4)), "off the green")
        XCTAssertNil(live.onItsBox(SIMD3(1.5, box + 0.3, 1.5)), "too far over it")
    }

    func testTimeOffTheScreenDoesNotCount() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        var now: TimeInterval = 0
        while now < 30 {
            if let probe = live.nextProbe(at: now) { live.probeLooked(probe, inView: false, at: now) }
            now += 0.1
        }
        XCTAssertEqual(live.state(of: desk.id), .looking, "the person hasn't looked at it")
    }

    func testAFoundTopIsNoLongerLookedForOnceItsPointsWereReadTwice() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        var now: TimeInterval = 0
        var looks = 0
        while now < 20 {
            if let probe = live.nextProbe(at: now) {
                looks += 1
                live.read(SIMD3(probe.point.x, deskY, probe.point.z), normal: up)
            }
            now += 0.1
        }
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 1e-4)
        XCTAssertTrue(live.isSettled)
        XCTAssertLessThanOrEqual(looks, 2 * MonitorSpotLiveTops.probePointsPerTop, "two rounds of its points, then no more")
    }

    func testTheMarkedSpotOnATopHasEnoughPointsToBeFound() throws {
        // A narrow shelf, 8 cm deep: no green fits the sensor, so one spot on it is marked.
        let shelf = try standing("table", x: 1.5, z: 0.3, width: 1, depth: 0.08, height: 0.9)
        let geometry = try room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.fallback?.objectID, shelf.id)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let shelfY = floorY + 0.9 + 0.04
        var points: [SIMD3<Float>] = []
        var now: TimeInterval = 0
        while now < 3 {
            if let probe = live.nextProbe(at: now) {
                points.append(probe.point)
                live.read(SIMD3(probe.point.x, shelfY, probe.point.z), normal: up)
            }
            now += 0.1
        }
        XCTAssertGreaterThanOrEqual(Set(points.map { SIMD2($0.x, $0.z) }).count, 5, "more than its one middle point")
        XCTAssertEqual(live.state(of: shelf.id).drawnY ?? 0, shelfY, accuracy: 1e-4, "found from its own looks")
    }

    // MARK: - m2 and m5, nothing green before the green shows

    func testNoLineSendsThePersonToAGreenNotDrawnYet() {
        let table = MonitorPlacementTarget(position: SIMD3(0, 0.75, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                           roomMeters: 0.2, areaSquareMeters: 0.3, isBest: true)
        for stage in CO2GuidePhase.Stage.allCases {
            XCTAssertEqual(CO2GuidePhase.message(for: stage, target: table, greenIsShown: false), .co2GuideFindingSpot)
        }
        XCTAssertEqual(CO2GuidePhase.message(for: .far, target: table, greenIsShown: true), .co2GuideGoToSpot)
        XCTAssertEqual(CO2GuidePhase.message(for: .close, target: table, greenIsShown: true), .co2GuideSetOnGreen)
        XCTAssertEqual(CO2GuidePhase.message(for: .close, target: nil, greenIsShown: false), .co2GuideNoSpot)
    }

    func testTheSeeThroughSensorIsGreenOnlyOnceItsTopsGreenShows() throws {
        let desk = try desk()
        let geometry = try room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertFalse(live.showsGreen(under: target))
        let deskY = floorY + 0.75
        for (x, z) in [(1.0, 1.3), (1.3, 1.7), (1.9, 1.35)] as [(Float, Float)] { live.read(at(x, deskY, z), normal: up) }
        XCTAssertTrue(live.showsGreen(under: target))
        var floor = target
        floor.objectID = nil
        floor.patchIndex = nil
        XCTAssertTrue(MonitorSpotLiveTops(spots: spots, geometry: geometry).showsGreen(under: floor), "the floor's marked spot is drawn at once")
    }
}
