import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 104, the guide's first version (the guide's design note): where on a patch the sensor goes, whether its
/// footprint fits, the ring that closes as the person comes near, the phase of the walk, the arrow at the screen's
/// edge, the chevron strip, and the guide's words. Made-up tops and rooms, none of the owner's.
final class CO2GuideTests: XCTestCase {
    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    /// A level table `width` by `depth` with its top at 0.75 m, centred on (x, z).
    private func table(width: Float, depth: Float, x: Float = 0, z: Float = 0) throws -> RoomObject {
        RoomObject(category: "table", transform: try transform(x, 0.375, z), dimensions: CodableVector3(x: width, y: 0.75, z: depth))
    }

    /// The patches the spot rule makes on `object` when the cells `passes` (column, row) pass, as `find` makes them.
    private func patches(on object: RoomObject, passes: (Int, Int) -> Bool) throws -> [MonitorPlacementPatch] {
        let grid = try XCTUnwrap(TopGrid(object))
        var passing = [Bool](repeating: false, count: grid.columns * grid.rows)
        for row in 0..<grid.rows {
            for column in 0..<grid.columns where passes(column, row) { passing[row * grid.columns + column] = true }
        }
        return grid.patches(passing: passing, objectID: object.id)
    }

    // MARK: - MonitorPlacementTarget

    func testTheTargetOfAnLShapeLiesInsideTheLNotAtItsAverage() throws {
        // A 1 m square top, 20 by 20 cells: an L of two bars 30 cm wide along two edges.
        let top = try table(width: 1, depth: 1)
        let patch = try XCTUnwrap(patches(on: top) { column, row in column < 6 || row < 6 }.first)
        let average = patch.points.reduce(SIMD3<Float>(repeating: 0), +) / Float(patch.points.count)
        XCTAssertFalse(patch.rectangles.contains { $0.contains(average) }, "the made-up L's average lies outside it")
        let target = try XCTUnwrap(MonitorPlacementTarget.target(in: patch, index: 0))
        XCTAssertTrue(patch.rectangles.contains { $0.contains(target.position) }, "inside the L")
        XCTAssertEqual(target.roomMeters, 0.15, accuracy: 0.002, "the middle line of a 30 cm bar of 5 cm cells, between two cells (review m3)")
        XCTAssertTrue(SensorGhost.fits(at: target.position, alongX: target.alongX, in: patch))
        XCTAssertEqual(target.position.y, 0.75, accuracy: 1e-4, "on the top")
        XCTAssertEqual(target.objectID, top.id)
    }

    func testAPatchTooSmallForTheSensorIsDropped() throws {
        let tiny = try XCTUnwrap(patches(on: try table(width: 0.04, depth: 0.04)) { _, _ in true }.first)
        XCTAssertNil(MonitorPlacementTarget.target(in: tiny, index: 0), "4 by 4 cm can't hold a 7 cm sensor")
        let strip = try XCTUnwrap(patches(on: try table(width: 1, depth: 0.08)) { _, _ in true }.first)
        XCTAssertNil(MonitorPlacementTarget.target(in: strip, index: 0), "8 cm deep is less than the footprint with its margin")
        let enough = try XCTUnwrap(patches(on: try table(width: 0.3, depth: 0.15)) { _, _ in true }.first)
        XCTAssertNotNil(MonitorPlacementTarget.target(in: enough, index: 0), "15 cm deep holds 7 cm with 1.5 cm all round")
    }

    /// Review m3: the room was measured from the 5 cm cells' middles, so a patch needed three cells (15 cm) across, not
    /// the 10 cm the rule names. A narrow shelf two cells deep holds the sensor on the line between its cells.
    func testAPatchTwoCellsAcrossHoldsTheSensorBetweenItsCells() throws {
        let shelf = try XCTUnwrap(patches(on: try table(width: 0.4, depth: 0.10)) { _, _ in true }.first)
        let target = try XCTUnwrap(MonitorPlacementTarget.target(in: shelf, index: 0), "10 cm holds 7 cm with 1.5 cm a side")
        XCTAssertEqual(target.position.z, 0, accuracy: 1e-4, "on the line between the two rows of cells")
        XCTAssertEqual(target.roomMeters, 0.05, accuracy: 1e-3)
        XCTAssertTrue(SensorGhost.fits(at: target.position, alongX: target.alongX, in: shelf))
        let square = try XCTUnwrap(patches(on: try table(width: 0.10, depth: 0.10)) { _, _ in true }.first)
        let middle = try XCTUnwrap(MonitorPlacementTarget.target(in: square, index: 0), "two by two cells, 10 cm square")
        XCTAssertEqual(middle.position.x, 0, accuracy: 1e-4, "its middle, where the four cells meet")
        XCTAssertEqual(middle.position.z, 0, accuracy: 1e-4)
        // Task 116: the room's green keeps 5 cm in from a top's edge, so a 10 cm shelf has none (the sensor on its edge
        // cells would hang over); its middle is the room's marked spot instead. From 20 cm deep it is green (two rows of
        // cells in from the edge, the sensor on the line between them).
        let narrow = try table(width: 0.6, depth: 0.10)
        let spots = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: [], objects: [narrow],
                                                                      capturedAt: Date(timeIntervalSince1970: 0)), vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        XCTAssertEqual(spots.fallback?.objectID, narrow.id)
        XCTAssertEqual(spots.fallback?.position.z ?? 1, 0, accuracy: 1e-4, "on its middle line")
        let deeper = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: [], objects: [try table(width: 0.6, depth: 0.20)],
                                                                       capturedAt: Date(timeIntervalSince1970: 0)), vents: [])
        XCTAssertEqual(deeper.patches.count, 1, "a 20 cm shelf is offered")
    }

    func testTheTargetOfAPatchWithAHoleStaysOutOfTheHole() throws {
        // A 60 cm square top, 12 by 12 cells, with a 10 cm hole in its middle (a cup, a lamp).
        let top = try table(width: 0.6, depth: 0.6)
        let patch = try XCTUnwrap(patches(on: top) { column, row in !((5...6).contains(column) && (5...6).contains(row)) }.first)
        let target = try XCTUnwrap(MonitorPlacementTarget.target(in: patch, index: 0))
        XCTAssertGreaterThan(simd_length(SIMD2(target.position.x, target.position.z)), 0.1, "not in the hole")
        XCTAssertTrue(SensorGhost.fits(at: target.position, alongX: target.alongX, in: patch))
        XCTAssertFalse(SensorGhost.fits(at: SIMD3(0, 0.75, 0), alongX: SIMD3(1, 0, 0), in: patch), "over the hole")
    }

    func testTwoEqualPatchesTheFirstIsBestAndAnotherSpotComesRound() throws {
        let left = try table(width: 0.5, depth: 0.5, x: -2)
        let right = try table(width: 0.5, depth: 0.5, x: 2)
        let spots = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: [], objects: [left, right], capturedAt: Date(timeIntervalSince1970: 0)), vents: [])
        XCTAssertEqual(spots.patches.count, 2)
        let targets = MonitorPlacementTarget.targets(of: spots)
        XCTAssertEqual(targets.map(\.objectID), [left.id, right.id], "best first; equal areas keep the scan's order")
        XCTAssertTrue(targets[0].isBest)
        XCTAssertEqual(MonitorPlacementTarget.next(after: 0, in: targets, person: nil), 1)
        XCTAssertEqual(MonitorPlacementTarget.next(after: 1, in: targets, person: nil), 0, "comes round to the best again")
    }

    func testAnotherSpotGoesToTheNextBestAndSkipsSpotsCloseToTheCurrentOne() throws {
        func target(_ x: Float, area: Double, best: Bool = false) -> MonitorPlacementTarget {
            MonitorPlacementTarget(position: SIMD3(x, 0.75, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                   roomMeters: 0.1, areaSquareMeters: area, isBest: best)
        }
        // In order: best, then the next best. A person standing beside the last one.
        let targets = [target(0, area: 0.5, best: true), target(0.3, area: 0.4), target(3, area: 0.3), target(6, area: 0.2)]
        XCTAssertEqual(CO2GuideConstants.anotherSpotOrder, .nextBest, "the owner's open question: next best until they answer")
        XCTAssertEqual(MonitorPlacementTarget.next(after: 0, in: targets, person: SIMD3(6, 1.3, 0)), 2, "the one 0.3 m away is skipped")
        XCTAssertEqual(MonitorPlacementTarget.next(after: 2, in: targets, person: nil), 3)
        XCTAssertEqual(MonitorPlacementTarget.next(after: 0, in: targets, person: SIMD3(6, 1.3, 0), order: .nearestToPerson), 3)
        XCTAssertEqual(MonitorPlacementTarget.next(after: 0, in: [targets[0]], person: nil), 0, "one spot only: it stays")
    }

    func testTheSpotRuleOffersNoPatchTooSmallForTheSensorAndMarksOneSpotInstead() throws {
        // A narrow shelf top, 8 cm deep: every cell passes, but the sensor's footprint can't fit.
        let shelf = try table(width: 1, depth: 0.08)
        let spots = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: [], objects: [shelf], capturedAt: Date(timeIntervalSince1970: 0)), vents: [])
        XCTAssertTrue(spots.patches.isEmpty, "no green that can't hold the sensor")
        XCTAssertEqual(spots.fallback?.objectID, shelf.id, "the best spot in this room is still marked, on the shelf")
        XCTAssertEqual(spots.fallback?.position.z ?? 1, 0, accuracy: 1e-4, "task 116: on its middle line, not by its edge")
        let targets = MonitorPlacementTarget.targets(of: spots)
        XCTAssertEqual(targets.count, 1)
        guard targets.count == 1 else { return }
        XCTAssertTrue(targets[0].isMarkedSpot)
        XCTAssertFalse(targets[0].isOnTheFloor)
    }

    // MARK: - SensorGhost

    func testTheGhostFitsInTheMiddleNotAtTheEdgeNorInTheCornerOfAnL() throws {
        let square = try XCTUnwrap(patches(on: try table(width: 0.5, depth: 0.5)) { _, _ in true }.first)
        let x = SIMD3<Float>(1, 0, 0)
        XCTAssertTrue(SensorGhost.fits(at: SIMD3(0, 0.75, 0), alongX: x, in: square), "middle")
        XCTAssertFalse(SensorGhost.fits(at: SIMD3(0.23, 0.75, 0), alongX: x, in: square), "2 cm from the edge, the footprint hangs over")
        XCTAssertTrue(SensorGhost.fits(at: SIMD3(0.2, 0.75, 0), alongX: x, in: square), "5 cm from the edge holds 3.5 cm")
        let l = try XCTUnwrap(patches(on: try table(width: 1, depth: 1)) { column, row in column < 6 || row < 6 }.first)
        // The L's inside corner is at local (-0.2, -0.2); a point 2 cm out from it diagonally is outside the L.
        XCTAssertFalse(SensorGhost.fits(at: SIMD3(-0.21, 0.75, -0.21), alongX: x, in: l), "over the corner of the L")
        XCTAssertTrue(SensorGhost.fits(at: SIMD3(-0.35, 0.75, 0.3), alongX: x, in: l), "in a bar of the L")
        XCTAssertEqual(SensorGhost.corners(at: .zero, alongX: x).count, 4)
    }

    /// Review S6: up close, before the aim rested, the ghost stood on the spot while Place Here stored the middle of the
    /// screen 25 cm away. From the first look it stands where the aim meets a level surface.
    func testUpCloseTheGhostStandsWherePlaceHereWouldPutTheSensor() {
        XCTAssertEqual(SensorGhost.place(stage: .far, aimIsOnALevelSurface: true), SensorGhost.Place.none)
        XCTAssertEqual(SensorGhost.place(stage: .close, aimIsOnALevelSurface: true), .atTheAim, "before the aim rested too")
        XCTAssertEqual(SensorGhost.place(stage: .onGreen, aimIsOnALevelSurface: true), .atTheAim)
        XCTAssertEqual(SensorGhost.place(stage: .offGreen, aimIsOnALevelSurface: true), .atTheAim)
        XCTAssertEqual(SensorGhost.place(stage: .close, aimIsOnALevelSurface: false), .atTheSpot, "aimed at a wall: it shows where to go")
    }

    /// Review 2, M1: whenever the ghost is shown, Place Here stores where it stands. Up close with the cross on a wall
    /// the ghost stands on the spot, so Place Here takes the top straight down under it, never the wall.
    func testPlaceHereStoresWhereTheGhostStands() {
        for stage in CO2GuidePhase.Stage.allCases {
            for level in [true, false] {
                let ghost = SensorGhost.place(stage: stage, aimIsOnALevelSurface: level)
                let takes = SensorGhost.placeHereTakes(ghost)
                switch ghost {
                case .atTheSpot: XCTAssertEqual(takes, .theTopUnderTheSpot, "\(stage) \(level)")
                case .atTheAim, .none: XCTAssertEqual(takes, .theAim, "\(stage) \(level)")
                }
            }
        }
        let wall = SensorGhost.place(stage: .close, aimIsOnALevelSurface: false)
        XCTAssertEqual(wall, .atTheSpot)
        XCTAssertNotEqual(SensorGhost.placeHereTakes(wall), .theAim, "never the wall behind the desk")
    }

    /// Review 2, M1: the top found straight down under the spot counts only where the ghost stands: level, under it,
    /// at the top's height.
    func testTheTopUnderTheSpotCountsOnlyUnderTheGhost() {
        let spot = SIMD3<Float>(1, 0.75, 2)
        XCTAssertTrue(SensorGhost.isUnderTheSpot(SIMD3(1.005, 0.77, 2), normalY: 0.99, spot: spot))
        XCTAssertFalse(SensorGhost.isUnderTheSpot(SIMD3(1, 0.77, 2), normalY: 0.5, spot: spot), "a slope")
        XCTAssertFalse(SensorGhost.isUnderTheSpot(SIMD3(1, 0.3, 2), normalY: 1, spot: spot), "the floor under the desk")
        XCTAssertFalse(SensorGhost.isUnderTheSpot(SIMD3(1.1, 0.75, 2), normalY: 1, spot: spot), "10 cm to the side")
    }

    /// Review 2, m5: the ghost's fit was tested along the target's top, not the top under the aim. On a table turned
    /// 45 degrees a point 4.5 cm in from its edge holds the sensor square to that table.
    func testTheGhostFitsAlongTheTopUnderItAndIsDrawnSquareToIt() throws {
        let turned = RoomObject(category: "table", transform: try transform(0, 0.375, 0).rotatedAboutWorldY(radians: .pi / 4),
                                dimensions: CodableVector3(x: 0.5, y: 0.75, z: 0.5))
        let patch = try XCTUnwrap(patches(on: turned) { _, _ in true }.first)
        let matrix = turned.transform.simdMatrix
        let axis = simd_normalize(SIMD3(matrix.columns.0.x, 0, matrix.columns.0.z))
        let point = SIMD3<Float>(0, 0.75, 0) + axis * 0.205
        XCTAssertFalse(SensorGhost.fits(at: point, alongX: SIMD3(1, 0, 0), in: patch), "turned the room's way, a corner hangs over")
        let spots = MonitorPlacementSpots(patches: [patch], fallback: nil)
        let fit = try XCTUnwrap(SensorGhost.fit(at: point, in: spots))
        XCTAssertTrue(fit.fits, "square to the table under it")
        XCTAssertEqual(abs(simd_dot(fit.alongX, axis)), 1, accuracy: 1e-4)
        let facing = SensorGhost.squareFacing(toward: simd_normalize(SIMD3<Float>(0.2, 0, 1)), alongX: fit.alongX)
        XCTAssertTrue(abs(simd_dot(facing, axis)) < 1e-4 || abs(abs(simd_dot(facing, axis)) - 1) < 1e-4, "square to the table")
        XCTAssertGreaterThan(simd_dot(facing, simd_normalize(SIMD3<Float>(0.2, 0, 1))), 0.7, "its screen still toward the person")
        XCTAssertNil(SensorGhost.fit(at: SIMD3(3, 0.75, 3), in: spots), "off every patch")
    }

    // MARK: - GuideRing

    func testTheRingClosesFrom30CmAt1Point6MToTheFootprintAt0Point6M() {
        let footprint = CO2GuideConstants.sensorWidthMeters + 2 * CO2GuideConstants.footprintMarginMeters
        XCTAssertEqual(GuideRing.diameter(distanceMeters: 2.5), 0.30, accuracy: 1e-5)
        XCTAssertEqual(GuideRing.diameter(distanceMeters: 1.6), 0.30, accuracy: 1e-5)
        XCTAssertEqual(GuideRing.diameter(distanceMeters: 1.1), (0.30 + footprint) / 2, accuracy: 1e-5, "half way")
        XCTAssertEqual(GuideRing.diameter(distanceMeters: 0.6), footprint, accuracy: 1e-5)
        XCTAssertEqual(GuideRing.diameter(distanceMeters: 0.2), footprint, accuracy: 1e-5, "held there nearer")
    }

    // MARK: - CO2GuidePhase

    func testThePhaseGoesCloseAt1Point6AndFarOnlyPast2() {
        var phase = CO2GuidePhase()
        XCTAssertEqual(phase.update(distanceMeters: 3, aim: .none, now: 0), .far)
        XCTAssertEqual(phase.update(distanceMeters: 1.7, aim: .none, now: 1), .far, "not near enough yet")
        XCTAssertEqual(phase.update(distanceMeters: 1.6, aim: .none, now: 2), .close)
        for (index, distance) in [1.7, 1.9, 2.0, 1.8, 1.99].enumerated() {
            XCTAssertEqual(phase.update(distanceMeters: Float(distance), aim: .none, now: 3 + Double(index)), .close, "no flicker at \(distance) m")
        }
        XCTAssertEqual(phase.update(distanceMeters: 2.1, aim: .none, now: 9), .far)
        XCTAssertEqual(phase.update(distanceMeters: 1.9, aim: .none, now: 10), .far, "back in only at 1.6 m")
        XCTAssertEqual(phase.update(distanceMeters: nil, aim: .none, now: 11), .far, "an unknown distance changes nothing")
    }

    func testTheAimCountsOnlyUpCloseAndOnlyOnceItHasRestedHalfASecond() {
        var phase = CO2GuidePhase()
        XCTAssertEqual(phase.update(distanceMeters: 3, aim: .notGreen, now: 0), .far, "far away nothing under the camera is judged")
        XCTAssertEqual(phase.update(distanceMeters: 3, aim: .notGreen, now: 1), .far)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .green, now: 2), .close, "the green has not rested yet")
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .green, now: 2.3), .close)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .green, now: 2.5), .onGreen)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .notGreen, now: 2.6), .onGreen, "a passing look off the green shows nothing")
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .green, now: 2.8), .onGreen)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .notGreen, now: 3.0), .onGreen)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .notGreen, now: 3.5), .offGreen)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .markedSpot, now: 3.6), .offGreen)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .markedSpot, now: 4.1), .onGreen, "the marked spot is the green of its room")
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .none, now: 4.2), .onGreen)
        XCTAssertEqual(phase.update(distanceMeters: 1, aim: .none, now: 4.7), .close, "after half a second with no surface")
        XCTAssertEqual(phase.update(distanceMeters: 2.5, aim: .green, now: 5), .far)
        XCTAssertFalse(phase.judgesTheAim)
    }

    func testThePhaseSaysOneLineAndTheMarkerLineOnlyOffTheGreen() throws {
        let table = MonitorPlacementTarget(position: SIMD3(0, 0.75, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                           roomMeters: 0.2, areaSquareMeters: 0.3, isBest: true)
        var floor = table
        floor.objectID = nil
        floor.patchIndex = nil
        XCTAssertEqual(CO2GuidePhase.hint(for: .far, target: table), CO2GuideText.goToSpot)
        XCTAssertEqual(CO2GuidePhase.hint(for: .close, target: table), CO2GuideText.setOnGreen)
        XCTAssertEqual(CO2GuidePhase.hint(for: .onGreen, target: table), CO2GuideText.setOnGreen)
        XCTAssertEqual(CO2GuidePhase.hint(for: .offGreen, target: table), CO2GuideText.setOnGreen)
        XCTAssertEqual(CO2GuidePhase.hint(for: .far, target: floor), CO2GuideText.goToSpot)
        XCTAssertEqual(CO2GuidePhase.hint(for: .close, target: floor), CO2GuideText.noTopHere)
        XCTAssertEqual(CO2GuidePhase.hint(for: .far, target: nil), CO2GuideText.noSpot, "review S4: no spot, no going to one")
        XCTAssertEqual(CO2GuidePhase.message(for: .close, target: nil), .co2GuideNoSpot)
        XCTAssertEqual(CO2GuidePhase.message(for: .far, target: table), .co2GuideGoToSpot)
        XCTAssertEqual(CO2GuidePhase.message(for: .close, target: floor), .co2GuideNoTopHere)
        let check = MonitorPlacementCheck.check(position: CodableVector3(.zero), statedHeightMeters: nil, geometry: nil, vents: [])
        let good = MonitorAim(look: .good, check: check, nearestZoneID: nil, symbol: SensorSpotText.goodSymbol, line: SensorSpotText.good)
        let best = MonitorAim(look: .bestInRoom, check: check, nearestZoneID: nil, symbol: SensorSpotText.goodSymbol, line: SensorSpotText.bestInRoom)
        let move = MonitorAim(look: .advice(.raiseToHeadHeight), check: check, nearestZoneID: nil, symbol: "arrow.up", line: SensorSpotText.higher)
        XCTAssertFalse(CO2GuidePhase.showsLine(of: good), "the check mark says it")
        XCTAssertTrue(CO2GuidePhase.showsLine(of: best))
        XCTAssertTrue(CO2GuidePhase.showsLine(of: move))
        XCTAssertEqual(CO2GuideAimState(good), .green)
        XCTAssertEqual(CO2GuideAimState(best), .markedSpot)
        XCTAssertEqual(CO2GuideAimState(move), .notGreen)
        XCTAssertEqual(CO2GuideAimState(nil), CO2GuideAimState.none)
    }

    // MARK: - EdgePointer

    /// A camera at the origin looking along -z, its screen 1000 by 750 points.
    private let camera = ViewCamera(cameraToWorld: matrix_identity_float4x4, verticalFOVRadians: .pi / 3, viewportSize: SIMD2(1000, 750))

    func testTheArrowLeavesOnceTheSpotIsAhead() throws {
        XCTAssertNil(EdgePointer.pointer(camera: camera, target: SIMD3(0.2, -0.3, -3)))
        XCTAssertEqual(EdgePointer.side(camera: camera, target: SIMD3(0.2, -0.3, -3)), .ahead)
    }

    func testTheArrowSitsOnTheSideToTurnTo() throws {
        let inset = CO2GuideConstants.edgeInsetPoints
        let right = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(6, 0, -1)))
        XCTAssertEqual(right.position, SIMD2(1000 - inset, 375))
        XCTAssertEqual(right.angle, 0, accuracy: 1e-4)
        XCTAssertEqual(right.side, .right)
        let left = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(-6, 0, -1)))
        XCTAssertEqual(left.position, SIMD2(inset, 375))
        XCTAssertEqual(abs(left.angle), .pi, accuracy: 1e-4)
        XCTAssertEqual(left.side, .left)
        let above = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(0, 6, -1)))
        XCTAssertEqual(above.position, SIMD2(500, inset))
        XCTAssertEqual(above.angle, -.pi / 2, accuracy: 1e-4, "pointing up")
        XCTAssertEqual(above.side, .ahead)
    }

    func testASpotStraightBehindSitsAtTheBottomMiddleAndOneBehindToTheLeftOnTheLeft() throws {
        let inset = CO2GuideConstants.edgeInsetPoints
        let behind = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(0.3, 0, 3)))
        XCTAssertEqual(behind.position, SIMD2(500, 750 - inset))
        XCTAssertEqual(behind.angle, .pi / 2, accuracy: 1e-4, "pointing down and around")
        XCTAssertEqual(behind.side, .behind)
        let behindLeft = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(-3, 0, 2)))
        XCTAssertEqual(behindLeft.position.x, inset, accuracy: 0.01)
        XCTAssertEqual(abs(behindLeft.angle), .pi, accuracy: 1e-4)
        XCTAssertEqual(behindLeft.side, .left)
    }

    /// Review m8: a spot high up put the arrow 40 pt from the top, over Done and the status line.
    func testTheArrowStaysBelowDoneAtTheTop() throws {
        let top = CO2GuideConstants.topClearancePoints
        let above = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(0, 6, -1),
                                                     bottomInset: CO2GuideConstants.panelClearancePoints, topInset: top))
        XCTAssertEqual(above.position, SIMD2(500, top), "below Done")
        let aboveRight = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(3, 6, -1), topInset: top))
        XCTAssertGreaterThanOrEqual(aboveRight.position.y, top - 0.01)
    }

    func testTheArrowStaysAboveThePanelAtTheBottom() throws {
        let inset = CO2GuideConstants.edgeInsetPoints
        let bottom = CO2GuideConstants.panelClearancePoints
        let behind = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(0, 0, 3), bottomInset: bottom))
        XCTAssertEqual(behind.position, SIMD2(500, 750 - bottom), "above the hint and Place Here")
        let below = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(0, -6, -1), bottomInset: bottom))
        XCTAssertEqual(below.position.y, 750 - bottom, accuracy: 0.01)
        let right = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(6, 0, -1), bottomInset: bottom))
        XCTAssertEqual(right.position.x, 1000 - inset, accuracy: 0.01)
        XCTAssertEqual(right.angle, 0, accuracy: 1e-4, "still straight to the right")
        let above = try XCTUnwrap(EdgePointer.pointer(camera: camera, target: SIMD3(0, 6, -1), bottomInset: bottom))
        XCTAssertEqual(above.position.y, inset, accuracy: 0.01)
    }

    // MARK: - GuideRibbon

    func testTheStripFollowsTheWayFacingUpJustAboveTheFloor() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 0, 2)]
        let ribbon = try XCTUnwrap(GuideRibbon.drawing(along: points, fromMeters: 0.8))
        XCTAssertEqual(ribbon.positions.count, ribbon.textureCoordinates.count)
        XCTAssertEqual(ribbon.triangles.count % 3, 0)
        XCTAssertFalse(ribbon.triangles.isEmpty)
        for position in ribbon.positions { XCTAssertEqual(position.y, GuideRibbon.liftMeters, accuracy: 1e-5, "just above the floor") }
        for index in stride(from: 0, to: ribbon.triangles.count, by: 3) {
            let a = ribbon.positions[Int(ribbon.triangles[index])]
            let b = ribbon.positions[Int(ribbon.triangles[index + 1])]
            let c = ribbon.positions[Int(ribbon.triangles[index + 2])]
            XCTAssertGreaterThanOrEqual(simd_cross(b - a, c - a).y, 0, "faces up")
        }
        // 4 m of way less the 0.8 m before the strip starts; the rounded corner takes a little off.
        XCTAssertLessThanOrEqual(ribbon.lengthMeters, 3.2 + 1e-3)
        XCTAssertGreaterThan(ribbon.lengthMeters, 3.0)
        XCTAssertEqual(ribbon.textureCoordinates[0].x, 0.8 / GuideRibbon.periodMeters, accuracy: 1e-3, "chevrons counted from the way's start, so they don't jump")
        XCTAssertEqual(Set(ribbon.textureCoordinates.map(\.y)), [0, 1])
        for position in ribbon.positions {
            XCTAssertLessThanOrEqual(abs(position.z), 2 + GuideRibbon.widthMeters, "stays along the way")
        }
        XCTAssertNil(GuideRibbon.drawing(along: points, fromMeters: 4.5), "nothing left past the end")
        XCTAssertNil(GuideRibbon.drawing(along: [SIMD3(0, 0, 0)], fromMeters: 0))
    }

    func testTheChevronsMoveTowardTheSpotAboutOneASecond() {
        XCTAssertEqual(GuideRibbon.textureOffset(atSeconds: 0), 0)
        let later = GuideRibbon.textureOffset(atSeconds: 0.25)
        XCTAssertTrue((0..<1).contains(later))
        XCTAssertEqual(GuideRibbon.speedMetersPerSecond / GuideRibbon.periodMeters, 1, accuracy: 0.01, "one chevron a second")
        XCTAssertEqual(GuideRibbon.textureOffset(atSeconds: 1e9).isFinite, true)
    }

    // MARK: - Texts

    func testTheGuideSaysLittleAndCalmly() {
        XCTAssertEqual(CO2GuideText.goToSpot, "Go to the green spot")
        XCTAssertEqual(CO2GuideText.setOnGreen, "Set the sensor on the green")
        XCTAssertEqual(CO2GuideText.noTopHere, "Set it on a table or shelf near here", "task 119, audit m5")
        XCTAssertEqual(CO2GuideText.placeHere, "Place Here")
        XCTAssertEqual(CO2GuideText.anotherSpot, "Another Spot")
        XCTAssertEqual(EdgePointer.Side.allCases.map(CO2GuideText.direction),
                       ["Green spot ahead", "Green spot to your left", "Green spot to your right", "Green spot behind you"])
        XCTAssertEqual(SensorSpotText.good, "Good spot", "shortened: VoiceOver only now, the check mark says it")
        XCTAssertFalse(CO2GuideConstants.playsSounds, "the owner's open question: no sound in the first version")
        XCTAssertEqual(CO2GuideText.findingSpot, "Finding the best spot")
        XCTAssertEqual(CO2GuideText.noSpot, "The iPad can't find a best spot in this room. Set the sensor on a table or shelf, then tap Place Here")
        XCTAssertEqual(AppMessage.co2GuideNoSpot.kind, .shouldKnow, "task 122")
        XCTAssertEqual(CO2GuideText.aimAtTheTop, "Aim at where the sensor sits", "task 120: \"top\" read as the sensor's top, and it may be a shelf")
        XCTAssertEqual(AppMessage.co2GuideAimAtTheTop.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.co2GuideAimAtTheTop.place, .annotationScreen)
        for word in PositionSensingAdviceTests.forbiddenWords + ["frame", "coordinate"] {
            XCTAssertFalse(CO2GuideText.aimAtTheTop.lowercased().contains(word))
        }
        let messages: [AppMessage] = [.co2GuideGoToSpot, .co2GuideSetOnGreen, .co2GuideNoTopHere, .co2GuideDirection, .co2GuideFindingSpot, .co2GuideNoSpot]
        for message in messages {
            XCTAssertEqual(message.kind, message == .co2GuideNoSpot ? .shouldKnow : .information, message.rawValue)
            XCTAssertEqual(message.place, .annotationScreen, message.rawValue)
        }
        let texts = messages.flatMap(\.texts) + [CO2GuideText.placeHere, CO2GuideText.anotherSpot, SensorSpotText.good]
        XCTAssertEqual(AppMessage.co2GuideDirection.texts.count, 4)
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), "no em dash: \(text)")
            for word in PositionSensingAdviceTests.forbiddenWords + ["frame", "coordinate", "score", "point"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in \(text)")
            }
        }
    }
}
