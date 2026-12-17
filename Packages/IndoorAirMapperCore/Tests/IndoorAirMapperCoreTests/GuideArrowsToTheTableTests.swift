import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 119 (the owner, build 100: "why do the arrows seem to get cut off and stopped??"; "as if the arrows are
/// animated within a box and that box has a certain width that means that the arrows do max out of it and appear to be
/// cut off as they move and hit the edge"; and "restyle the co2 monitor a bit to make it more like the white box from
/// before"). Every chevron is drawn whole and fades in and out as a whole at the strip's ends; the strip reaches the
/// table's edge, keeps its strength up close, and doesn't change with the phase; the big arrow holds what it shows for
/// a second; the recorder says what is drawn; the sensor is a white box with a light screen and a soft glow at its base.
/// Made-up rooms, none of the owner's.
final class GuideArrowsToTheTableTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)

    // MARK: - Made-up rooms

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                           dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
    }

    private func floor(width: Float, depth: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(width / 2, 0, depth / 2, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: depth, z: 0))
    }

    private func box(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, height / 2, z), dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    /// 6 by 5 m, a dining table in the middle, the spot's desk at the far wall; optionally a chair in front of the desk.
    private func diningRoom(chair: Bool = false) throws -> (geometry: RoomGeometry, desk: RoomObject, chair: RoomObject?, spot: SIMD3<Float>) {
        let table = try box("table", x: 3, z: 2.5, width: 1.8, depth: 1.0, height: 0.75)
        let desk = try box("table", x: 5.65, z: 2.5, width: 0.6, depth: 1.2, height: 0.75)
        let seat = chair ? try box("chair", x: 5.05, z: 2.7, width: 0.45, depth: 0.45, height: 0.9) : nil
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 5), SIMD2(0, 5)]
        let walls = try corners.indices.map { try wall(from: corners[$0], to: corners[($0 + 1) % 4]) }
        let geometry = RoomGeometry(source: .fixture, surfaces: walls + [try floor(width: 6, depth: 5)],
                                    objects: [table, desk] + (seat.map { [$0] } ?? []), capturedAt: date)
        return (geometry, desk, seat, SIMD3(5.65, 0.75, 2.5))
    }

    /// A way with two corners, like build 100's 1.35 m route, made longer.
    private let bentWay: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1.2, 0, 0), SIMD3(1.2, 0, 1.0), SIMD3(2.4, 0, 1.4)]

    // MARK: - Every chevron whole

    func testEveryChevronIsDrawnWholeBetweenTheStripsStartAndEnd() {
        let trail = GuideChevronTrail(points: bentWay, floorY: 0)
        let ends: [(Float, Float)] = [(0.4, trail.totalMeters), (0.13, trail.totalMeters - 0.07), (1.01, 2.37), (0, 0.9)]
        for (start, end) in ends {
            for step in 0..<60 {
                let seconds = Double(step) * 0.05
                for chevron in trail.chevrons(fromMeters: start, toMeters: end, atSeconds: seconds) {
                    XCTAssertEqual(chevron.toMeters - chevron.fromMeters, GuideChevronTrail.lengthMeters, accuracy: 1e-4,
                                   "a chevron sliced at \(chevron.alongMeters) m (strip \(start) to \(end), \(seconds) s)")
                    XCTAssertGreaterThanOrEqual(chevron.fromMeters, start - 1e-4)
                    XCTAssertLessThanOrEqual(chevron.toMeters, end + 1e-4)
                }
            }
        }
    }

    func testChevronsFadeInAndOutAsAWholeAtTheEnds() throws {
        let trail = GuideChevronTrail(points: [SIMD3(0, 0, 0), SIMD3(3, 0, 0)], floorY: 0)
        let start: Float = 0.4, end: Float = 2.6
        // Over two periods every chevron near an end is faint, never cut; away from the ends it is at full strength.
        for step in 0...400 {
            let seconds = Double(step) * 0.01
            for chevron in trail.chevrons(fromMeters: start, toMeters: end, atSeconds: seconds) {
                let back = chevron.fromMeters - start, front = end - chevron.toMeters
                if back < 0.02 || front < 0.02 {
                    XCTAssertLessThan(chevron.opacity, 0.2, "a chevron right at an end is nearly gone, not cut: \(chevron)")
                }
                if back >= GuideChevronTrail.fadeMeters, front >= GuideChevronTrail.fadeMeters {
                    XCTAssertEqual(chevron.opacity, 1, accuracy: 1e-4, "whole strength away from the ends")
                }
            }
        }
        let still = trail.chevrons(fromMeters: start, toMeters: end, atSeconds: nil)
        XCTAssertFalse(still.isEmpty, "Reduce Motion: still chevrons")
        XCTAssertTrue(still.allSatisfy { $0.opacity >= 0 && $0.opacity <= 1 })
    }

    func testTheTrailHasNoGapsFromStartToEnd() throws {
        let trail = GuideChevronTrail(points: bentWay, floorY: 0)
        let start: Float = 0.4, end = trail.totalMeters
        for step in 0..<30 {
            let chevrons = trail.chevrons(fromMeters: start, toMeters: end, atSeconds: Double(step) * 0.1)
            let first = try XCTUnwrap(chevrons.first), last = try XCTUnwrap(chevrons.last)
            XCTAssertLessThanOrEqual(first.fromMeters - start, GuideRibbon.periodMeters + 1e-4, "the first one near the start")
            XCTAssertLessThanOrEqual(end - last.toMeters, GuideRibbon.periodMeters + 1e-4, "the last one near the end")
            for (a, b) in zip(chevrons, chevrons.dropFirst()) {
                XCTAssertEqual(b.alongMeters - a.alongMeters, GuideRibbon.periodMeters, accuracy: 1e-4, "one every period, none missing")
            }
        }
    }

    func testChevronsLieOnTheRoundedWayInsideTheStripsWidthAndPointAlongIt() {
        XCTAssertLessThanOrEqual(GuideChevronTrail.widthMeters, GuideRibbon.widthMeters)
        XCTAssertLessThan(GuideChevronTrail.lengthMeters, GuideRibbon.periodMeters, "a gap between chevrons")
        let trail = GuideChevronTrail(points: bentWay, floorY: 0.01)
        for chevron in trail.chevrons(fromMeters: 0, toMeters: trail.totalMeters, atSeconds: 0.37) {
            XCTAssertEqual(chevron.center.y, 0.01 + GuideRibbon.liftMeters, accuracy: 1e-5, "on the real floor")
            let flat = SIMD2(chevron.center.x, chevron.center.z)
            let onTheWay = zip(trail.points, trail.points.dropFirst()).map { a, b in
                SensorSpotGuide.distance(flat, toSegment: (SIMD2(a.x, a.z), SIMD2(b.x, b.z)))
            }.min() ?? .infinity
            XCTAssertLessThan(onTheWay, 0.005, "on the rounded way")
            let ahead = trail.place(at: min(chevron.alongMeters + 0.02, trail.totalMeters))!.point
            let behind = trail.place(at: max(chevron.alongMeters - 0.02, 0))!.point
            let tangent = simd_normalize(SIMD3(ahead.x - behind.x, 0, ahead.z - behind.z))
            XCTAssertGreaterThan(simd_dot(tangent, chevron.heading), 0.95, "points along the way toward the spot")
        }
    }

    func testTheChevronsMoveTowardTheSpot() {
        let a = GuideChevronTrail.phaseMeters(atSeconds: 1.0), b = GuideChevronTrail.phaseMeters(atSeconds: 1.1)
        XCTAssertEqual(b - a, GuideRibbon.speedMetersPerSecond * 0.1, accuracy: 1e-4)
        XCTAssertEqual(GuideChevronTrail.phaseMeters(atSeconds: nil), 0)
        XCTAssertTrue(GuideChevronTrail.phaseMeters(atSeconds: 1e9).isFinite)
    }

    func testTheDrawnStartFollowsThePersonSmoothlyAndComesBackAtOnce() {
        // A look moved the start on by 0.3 m: the drawn start follows at most 2 m a second, so a chevron there fades.
        XCTAssertEqual(GuideChevronTrail.followedStart(shown: 1.0, target: 1.3, elapsed: 1.0 / 60), 1.0 + 2.0 / 60, accuracy: 1e-4)
        XCTAssertEqual(GuideChevronTrail.followedStart(shown: 1.0, target: 1.01, elapsed: 1.0 / 60), 1.01, accuracy: 1e-5)
        // Review m1 of task 119: back at the same glide (was at once, which popped whole chevrons in near the feet).
        XCTAssertEqual(GuideChevronTrail.followedStart(shown: 1.0, target: 0.4, elapsed: 1.0 / 60), 1.0 - 2.0 / 60, accuracy: 1e-4, "back gliding")
        XCTAssertEqual(GuideChevronTrail.followedStart(shown: nil, target: 0.4, elapsed: 1), 0.4)
    }

    // MARK: - The strip's state

    func testTheStripKeepsFullStrengthUpCloseAndIsTheSameInEveryPhase() {
        let far = GuideStrip.state(routeMeters: 1.62, progressMeters: 0.3, ownSpaceEndMeters: 1.62, stage: .far, hasSpot: true, isPlaced: false)
        XCTAssertNil(far.hiddenBecause)
        XCTAssertEqual(far.opacity, GuideStrip.opacity)
        XCTAssertGreaterThanOrEqual(far.opacity, 0.85, "full strength")
        XCTAssertEqual(far.endMeters, 1.62, accuracy: 1e-5, "on to the route's end")
        for stage in CO2GuidePhase.Stage.allCases {
            let state = GuideStrip.state(routeMeters: 1.62, progressMeters: 0.3, ownSpaceEndMeters: 1.62, stage: stage, hasSpot: true, isPlaced: false)
            XCTAssertEqual(state, far, "\(stage): the phase changes nothing drawn (build 100 faded it to a quarter and dropped the faint copy)")
        }
        XCTAssertEqual(far.faintEndMeters, 1.62, accuracy: 1e-5, "the faint copy too, up close")
        XCTAssertEqual(far.faintOpacity, GuideStrip.faintOpacity)
    }

    func testTheStripSaysWhyItIsHidden() {
        func state(_ route: Float?, _ progress: Float, hasSpot: Bool = true, placed: Bool = false) -> GuideStrip {
            GuideStrip.state(routeMeters: route, progressMeters: progress, ownSpaceEndMeters: route ?? 0, stage: .close, hasSpot: hasSpot, isPlaced: placed)
        }
        XCTAssertEqual(state(2, 0, hasSpot: false).hiddenBecause, .noSpot)
        XCTAssertEqual(state(2, 0, placed: true).hiddenBecause, .placed)
        XCTAssertEqual(state(nil, 0).hiddenBecause, .noRoute)
        XCTAssertEqual(state(2, 1.9).hiddenBecause, .reachedTheEnd, "not one whole chevron left ahead")
        XCTAssertNil(state(2, 1.8).hiddenBecause, "0.2 m left: one whole chevron")
        XCTAssertEqual(state(2, 0, placed: true).drawnMeters, 0)
    }

    func testTheRecorderSaysWhatIsDrawnOnlyWhenItChanges() {
        var log = GuideStripLog()
        let shown = GuideStrip.state(routeMeters: 1.62, progressMeters: 0, ownSpaceEndMeters: 1.0, stage: .far, hasSpot: true, isPlaced: false)
        let line = log.line(for: shown, now: 0)
        XCTAssertEqual(line, "co2 guide strip drawn start=0.25 end=1.62 ofRoute=1.62 faintTo=1.00 opacity=0.90 hiddenBecause=none")
        XCTAssertNil(log.line(for: shown, now: 0.1), "nothing changed")
        var moved = shown
        moved.startMeters += 0.1
        XCTAssertNil(log.line(for: moved, now: 0.2), "a small step")
        moved.startMeters += 0.2
        XCTAssertNil(log.line(for: moved, now: 0.5), "quiet for a second")
        XCTAssertNotNil(log.line(for: moved, now: 1.1))
        let placed = GuideStrip.state(routeMeters: 1.62, progressMeters: 0, ownSpaceEndMeters: 1.0, stage: .far, hasSpot: true, isPlaced: true)
        XCTAssertEqual(log.line(for: placed, now: 1.15)?.hasSuffix("hiddenBecause=placed"), true, "hidden: at once")
        var newRoute = shown
        newRoute.routeMeters = 2.84
        XCTAssertNotNil(log.line(for: newRoute, now: 1.2), "a new route: at once")
    }

    // MARK: - On to the table's edge

    func testTheStripGoesOnFromTheRoutesEndToTheTablesEdge() throws {
        let room = try diningRoom()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(0.8, 1.3, 2.4)))
        let desk = try XCTUnwrap(SensorSpotGuide.footprint(of: room.desk))
        let wayEnd = try XCTUnwrap(way.points.last)
        XCTAssertGreaterThanOrEqual(desk.distance(to: SIMD2(wayEnd.x, wayEnd.z)), SensorSpotGuideConstants.furnitureClearanceMeters - 1e-3,
                                    "the route itself still ends where a person stands")
        let points = guide.stripPoints(for: way)
        XCTAssertEqual(Array(points.prefix(way.points.count)), way.points, "the route, then the step on")
        let end = try XCTUnwrap(points.last)
        let gap = desk.distance(to: SIMD2(end.x, end.z))
        XCTAssertEqual(gap, SensorSpotGuideConstants.stripEndBeforeTopMeters, accuracy: 0.02, "the arrows reach the desk's edge")
        XCTAssertGreaterThan(gap, 0.05, "never under the desk")
        // Drawn: the last whole chevron's tip lies within a period of the desk's edge.
        let trail = GuideChevronTrail(points: points, floorY: 0)
        for step in 0..<10 {
            let last = try XCTUnwrap(trail.chevrons(fromMeters: 0.4, toMeters: trail.totalMeters, atSeconds: Double(step) * 0.1).last)
            let tip = try XCTUnwrap(trail.place(at: last.toMeters)).point
            XCTAssertLessThanOrEqual(desk.distance(to: SIMD2(tip.x, tip.z)), SensorSpotGuideConstants.stripEndBeforeTopMeters + GuideRibbon.periodMeters + 0.02)
        }
    }

    func testTheStepToTheTableStopsShortOfAChairInTheWay() throws {
        let room = try diningRoom(chair: true)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(0.8, 1.3, 2.4)))
        let chair = try XCTUnwrap(SensorSpotGuide.footprint(of: try XCTUnwrap(room.chair)))
        let points = guide.stripPoints(for: way)
        let wayEnd = try XCTUnwrap(way.points.last)
        let last = try XCTUnwrap(points.last)
        XCTAssertGreaterThan(points.count, way.points.count, "the strip has a step on past the way's end")
        let count = 20
        for step in 0...count {
            let point = wayEnd + (last - wayEnd) * (Float(step) / Float(count))
            XCTAssertGreaterThanOrEqual(chair.distance(to: SIMD2(point.x, point.z)), SensorSpotGuideConstants.stripStepFurnitureMeters - 1e-3,
                                        "the step on never runs over the chair")
        }
    }

    /// The owner walking to the table, as build 100's log shows it (far, then the close phase from 1.6 m, flipping near
    /// the green): the strip is drawn at full strength with whole chevrons from near the feet on to the desk's edge.
    func testWalkingToTheTableTheArrowsStayWholeAndReachTheTable() throws {
        let room = try diningRoom()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(0.8, 1.3, 2.4)))
        let points = guide.stripPoints(for: way)
        let trail = GuideChevronTrail(points: points, floorY: 0)
        let rounded = SensorSpotWay(points: trail.points, chevrons: [])
        let desk = try XCTUnwrap(SensorSpotGuide.footprint(of: room.desk))
        var walked: Float = 0
        var phase = CO2GuidePhase.Stage.far
        while walked < trail.totalMeters {
            var person = rounded.lookAhead(from: trail.points[0], meters: walked)
            person.y = 1.3
            let distance = simd_distance(SIMD2(person.x, person.z), SIMD2(room.spot.x, room.spot.z))
            if distance < CO2GuideConstants.closeEnterMeters { phase = walked.truncatingRemainder(dividingBy: 0.4) < 0.2 ? .onGreen : .close }
            let progress = rounded.progress(of: person).meters
            let strip = GuideStrip.state(routeMeters: trail.totalMeters, progressMeters: progress,
                                         ownSpaceEndMeters: guide.ownSpaceMeters(along: points, from: person), stage: phase,
                                         hasSpot: true, isPlaced: false)
            if trail.totalMeters - progress >= 0.5 {
                XCTAssertNil(strip.hiddenBecause, "at \(walked) m")
                XCTAssertEqual(strip.opacity, GuideStrip.opacity, "full strength at \(distance) m from the spot")
                XCTAssertEqual(strip.faintEndMeters, strip.endMeters, accuracy: 0.05, "the faint copy on to the desk at \(distance) m")
                let chevrons = trail.chevrons(fromMeters: strip.startMeters, toMeters: strip.endMeters, atSeconds: Double(walked))
                XCTAssertGreaterThanOrEqual(chevrons.count, 1, "at \(walked) m")
                XCTAssertTrue(chevrons.allSatisfy { abs($0.toMeters - $0.fromMeters - GuideChevronTrail.lengthMeters) < 1e-4 })
                let end = try XCTUnwrap(trail.place(at: strip.endMeters)).point
                XCTAssertLessThanOrEqual(desk.distance(to: SIMD2(end.x, end.z)), SensorSpotGuideConstants.stripEndBeforeTopMeters + 0.02,
                                         "the strip ends at the desk's edge at \(distance) m")
            }
            walked += 0.1
        }
    }

    // MARK: - The big arrow holds

    private let size = SIMD2<Float>(1194, 834)

    private func cue(_ kind: CO2GuideTurnCue.Kind, x: Float = 100) -> CO2GuideTurnCue.Cue {
        CO2GuideTurnCue.Cue(kind: kind, pointer: EdgePointer.Pointer(position: SIMD2(x, 400), angle: .pi, side: .left))
    }

    func testTheBigArrowNeverFlicksBetweenItsKindsWithinASecond() {
        var timing = CO2GuideTurnCueTiming()
        XCTAssertNil(timing.update(cue(.toTheSpot), now: 0))
        XCTAssertEqual(timing.update(cue(.toTheSpot), now: 0.65)?.kind, .toTheSpot)
        // Build 100's log: toTheSpot, then toTheArrows 70 ms later. Held (second review m1: worked out for the held kind).
        let spotAgain: (CO2GuideTurnCue.Kind) -> CO2GuideTurnCue.Cue? = { _ in self.cue(.toTheSpot) }
        XCTAssertEqual(timing.update(cue(.toTheArrows), now: 0.72, heldKind: spotAgain)?.kind, .toTheSpot, "held")
        XCTAssertEqual(timing.update(cue(.toTheArrows), now: 0.65 + CO2GuideTurnCue.holdSeconds + 0.01)?.kind, .toTheArrows, "after a second it may change")
        XCTAssertNil(timing.update(nil, now: 1.8), "what it points at is in view: gone at once")
        XCTAssertNil(timing.update(cue(.toTheSpot), now: 2.0))
        XCTAssertNil(timing.update(cue(.toTheSpot), now: 2.65), "the usual wait has passed, but not a second since it went")
        XCTAssertEqual(timing.update(cue(.toTheSpot), now: 2.85)?.kind, .toTheSpot)
    }

    func testWhileShownTheBigArrowStillFollowsTheTurnAtOnce() {
        var timing = CO2GuideTurnCueTiming()
        _ = timing.update(cue(.toTheArrows), now: 0)
        _ = timing.update(cue(.toTheArrows), now: 0.7)
        XCTAssertEqual(timing.update(cue(.toTheArrows, x: 140), now: 0.75), cue(.toTheArrows, x: 140))
    }

    func testTheBigArrowLeadsToTheArrowsWhileEnoughOfThemAreDrawn() {
        XCTAssertFalse(CO2GuideTurnCue.leadsToTheSpot(stripMeters: 0.9), "1.4 m from the spot in the close phase, 0.9 m of arrows: to the arrows")
        XCTAssertTrue(CO2GuideTurnCue.leadsToTheSpot(stripMeters: 0.3), "only a chevron left: to the spot")
        XCTAssertTrue(CO2GuideTurnCue.leadsToTheSpot(stripMeters: 0))
    }

    // MARK: - The sensor as the white box

    func testTheSensorIsAWhiteBoxWithALightScreenAndAGlowAtItsBase() {
        XCTAssertGreaterThanOrEqual(SensorGhost.bodyBrightness, 0.9, "a white box, as the real one and the earlier box")
        XCTAssertGreaterThan(SensorGhost.screenBrightness, 0.7, "a light e-ink screen")
        XCTAssertLessThan(SensorGhost.screenBrightness, SensorGhost.bodyBrightness - 0.05, "still told apart from the body")
        let low = SensorGhost.baseGlowOpacity(seconds: 0, reduceMotion: false, reduceTransparency: false)
        let later = SensorGhost.baseGlowOpacity(seconds: 1, reduceMotion: false, reduceTransparency: false)
        XCTAssertNotEqual(low, later, "it breathes gently")
        for seconds in stride(from: 0.0, through: 4, by: 0.1) {
            let opacity = SensorGhost.baseGlowOpacity(seconds: seconds, reduceMotion: false, reduceTransparency: false)
            XCTAssertGreaterThanOrEqual(opacity, 0.45)
            XCTAssertLessThanOrEqual(opacity, 0.95)
        }
        XCTAssertEqual(SensorGhost.baseGlowOpacity(seconds: 0, reduceMotion: true, reduceTransparency: false),
                       SensorGhost.baseGlowOpacity(seconds: 1.3, reduceMotion: true, reduceTransparency: false), "steady with Reduce Motion")
        XCTAssertEqual(SensorGhost.baseGlowOpacity(seconds: 0.5, reduceMotion: false, reduceTransparency: true), 1, "solid with Reduce Transparency")
    }
}
