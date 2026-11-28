import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 128: the offline checks C1 to C5 (`FrozenRoomChecks`) on made-up rooms, none of the owner's. The owner's frozen
/// rooms are only read by `FrozenRoomChecksTests`, and only when `IAM_FROZEN_ROOMS` names their folder.
final class FrozenRoomCheckRulesTests: XCTestCase {
    private let floorY: Float = -1.25
    private let date = Date(timeIntervalSince1970: 0)

    /// A room `width` by `depth` from the corner at `from` (by default the origin: the scan started in that corner),
    /// its floor 1.25 m under the origin.
    private func room(width: Float, depth: Float, from corner: SIMD2<Float> = .zero, _ objects: [RoomObject]) throws -> RoomGeometry {
        let middle = floorY + 1.2
        let x0 = corner.x, z0 = corner.y
        let surfaces = [
            RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(x0 + width / 2, middle, z0), dimensions: CodableVector3(x: width, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(x0 + width / 2, middle, z0 + depth), dimensions: CodableVector3(x: width, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(x0, middle, z0 + depth / 2).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: depth, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(x0 + width, middle, z0 + depth / 2).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: depth, y: 2.4, z: 0)),
            RoomSurface(kind: .floor, transform: try LiveTopsRoom.flat(x0 + width / 2, floorY, z0 + depth / 2),
                        dimensions: CodableVector3(x: width, y: depth, z: 0)),
        ]
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: date)
    }

    private func box(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float,
                     confidence: CaptureConfidence = .high) throws -> RoomObject {
        RoomObject(category: category, transform: try LiveTopsRoom.transform(x, floorY + height / 2, z),
                   dimensions: CodableVector3(x: width, y: height, z: depth), confidence: confidence)
    }

    // MARK: - Which rooms are checked

    func testARoomWithFewerThanFourWallsOrNoFloorIsSkipped() throws {
        let full = try room(width: 3, depth: 3, [])
        XCTAssertNil(FrozenRoomChecks.skipReason(full))
        var threeWalls = full
        threeWalls.surfaces.removeFirst()
        XCTAssertEqual(FrozenRoomChecks.skipReason(threeWalls), "3 walls")
        var noFloor = full
        noFloor.surfaces.removeAll { $0.kind == .floor }
        XCTAssertEqual(FrozenRoomChecks.skipReason(noFloor), "no floor")
        XCTAssertEqual(FrozenRoomChecks.skipReason(nil), "no room-geometry.json")
    }

    func testRoomsAreNamedByLetterInTheOrderOfTheirFolders() {
        XCTAssertEqual(FrozenRoomChecks.label(0), "Room A")
        XCTAssertEqual(FrozenRoomChecks.label(25), "Room Z")
        XCTAssertEqual(FrozenRoomChecks.label(26), "Room AA")
    }

    // MARK: - C1, the arrows replay

    func testTheReplaySeesALegThatCrossesAWall() {
        let wall = (SIMD2<Float>(1, -1), SIMD2<Float>(1, 1))
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(0.5, 0, 0), SIMD3(1.5, 0, 0)]
        XCTAssertEqual(GuideRouteReplay.crossings(points, pieces: [wall]), [1], "only the second leg crosses")
    }

    func testTheReplayOfAPlainRoomHasStartsNoFaultsAndPositiveClearances() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        let target = try XCTUnwrap(FrozenRoomChecks.choice(in: geometry).target)
        let result = try XCTUnwrap(GuideRouteReplay(geometry: geometry)?.replay(to: target))
        XCTAssertGreaterThan(result.starts, 20)
        XCTAssertEqual(result.failingCount, 0)
        XCTAssertGreaterThan(try XCTUnwrap(result.worstWallClearanceMeters), GuideRouteReplay.onAWallMeters)
        XCTAssertNil(result.worstFurnitureClearanceMeters, "the only furniture is the spot's own table")
        XCTAssertGreaterThan(try XCTUnwrap(result.worstOwnTopClearanceMeters), 0, "review 1, M6: the spot's own top is measured apart")
        XCTAssertGreaterThan(try XCTUnwrap(result.meanRouteMeters), 0)
    }

    /// Review 1 of task 128, I3: a closet with no door holds the second spot, so no start reaches it: from inside the
    /// closet the spot is already within reach, and from outside no way goes through its walls.
    func testASpotNoStartReachesFailsTheArrowsCheck() throws {
        let table = try box("table", x: 1.5, z: 1.2, width: 1.2, depth: 0.6, height: 0.75)
        let inTheCloset = try box("table", x: 3.6, z: 2.6, width: 0.5, depth: 0.5, height: 0.75)
        var geometry = try room(width: 4, depth: 3, [table, inTheCloset])
        let middle = floorY + 1.2
        geometry.surfaces += [
            RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(3.6, middle, 2.2), dimensions: CodableVector3(x: 0.8, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(3.2, middle, 2.6).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 0.8, y: 2.4, z: 0)),
        ]
        let choice = FrozenRoomChecks.choice(in: geometry)
        XCTAssertEqual(choice.targets.map(\.objectID), [table.id, inTheCloset.id], "the larger table first, the closet's second")
        let arrows = FrozenRoomChecks.arrows(in: geometry, choice: choice)
        XCTAssertGreaterThan(try XCTUnwrap(arrows.spots.first?.result).starts, 0)
        XCTAssertEqual(try XCTUnwrap(arrows.spots.last?.result).starts, 0)
        XCTAssertEqual(arrows.failures, ["spot 2: no start reaches it"])
    }

    func testASpotWhoseGuideCantBeMadeFailsTheArrowsCheck() {
        let arrows = FrozenRoomChecks.Arrows(spots: [FrozenRoomChecks.SpotArrows(number: 1, result: nil)])
        XCTAssertEqual(arrows.failures, ["spot 1: the guide can't be made"])
    }

    // MARK: - C2, the spot's error budget

    func testTheBudgetIsTheScanLimitAtTheSpotsDistancePlusTenCentimetresForTheComeBack() {
        let limit = WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: 5.6)
        XCTAssertEqual(FrozenRoomChecks.budgetMeters(distanceFromOriginMeters: 5.6), limit + 0.10, accuracy: 1e-6)
        XCTAssertEqual(FrozenRoomChecks.budgetMeters(distanceFromOriginMeters: 0), 0.13, accuracy: 1e-6)
    }

    func testAWideTableNearTheOriginKeepsTheGreensMiddleOnTheGreen() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75, confidence: .medium)
        let geometry = try room(width: 3, depth: 3, [table])
        let choice = FrozenRoomChecks.choice(in: geometry)
        let budget = try XCTUnwrap(FrozenRoomChecks.budget(of: try XCTUnwrap(choice.target), in: choice.spots, geometry: geometry))
        XCTAssertEqual(budget.distanceFromOriginMeters, 2.12, accuracy: 0.06)
        XCTAssertEqual(budget.greenDepthMeters, 0.5, accuracy: 0.011, "60 cm less the 5 cm margin on each side")
        XCTAssertEqual(budget.greenWidthMeters, 1.1, accuracy: 0.011)
        XCTAssertEqual(budget.greenRoomMeters, 0.25, accuracy: 0.03, "about half the green's depth")
        XCTAssertEqual(budget.topRoomMeters, budget.greenRoomMeters + MonitorPlacementSpots.edgeMarginMeters, accuracy: 0.011)
        XCTAssertEqual(budget.budgetMeters, FrozenRoomChecks.budgetMeters(distanceFromOriginMeters: budget.distanceFromOriginMeters), accuracy: 1e-6)
        XCTAssertEqual(budget.verdict, .onTheGreen)
        XCTAssertEqual(budget.confidence, "medium")
    }

    func testAFarNarrowCounterPutsTheGreensMiddleOffTheTopAndANearerWiderTableIsOffered() throws {
        // The counter has the most green, so it is chosen; it is 30 cm deep and 7 m from where the scan began.
        let counter = try box("storage", x: 6.0, z: 3.65, width: 3.0, depth: 0.3, height: 0.9, confidence: .low)
        let table = try box("table", x: 1.5, z: 1.5, width: 0.6, depth: 0.6, height: 0.75)
        let geometry = try room(width: 8, depth: 4, [counter, table])
        let choice = FrozenRoomChecks.choice(in: geometry)
        let target = try XCTUnwrap(choice.target)
        XCTAssertEqual(target.objectID, counter.id)
        let budget = try XCTUnwrap(FrozenRoomChecks.budget(of: target, in: choice.spots, geometry: geometry))
        XCTAssertEqual(budget.greenDepthMeters, 0.2, accuracy: 0.011)
        XCTAssertEqual(budget.topRoomMeters, 0.15, accuracy: 0.011)
        XCTAssertGreaterThan(budget.budgetMeters, budget.topRoomMeters)
        XCTAssertEqual(budget.verdict, .offTheTop)
        XCTAssertEqual(budget.confidence, "low")
        let better = try XCTUnwrap(FrozenRoomChecks.betterTop(than: target, choice: choice, geometry: geometry))
        XCTAssertEqual(better.target.objectID, table.id)
        XCTAssertEqual(better.budget.verdict, .onTheGreen)
        XCTAssertTrue(better.isNearer && better.isWider)
    }

    /// Review 1, M2: a table turned 30 degrees with a television standing on its right end, so the spot lies off the
    /// table's middle. Worked out by hand in the table's own frame: the green runs from 5 cm in at the left end (x -0.55)
    /// to the television (x 0.2), and 5 cm in from the long sides (z -0.25 to 0.25). Task 132: the spot is the point
    /// with the most room to the table's real edges (its end, the television, its long sides): 30 cm across, from x
    /// -0.3 to -0.1, and the middle of those, x -0.2, z 0 (before task 132, the green's middle, x -0.175). From there it
    /// is 25 cm to the green's edge (across) and 30 cm to the top's edge (across), however the table is turned.
    func testTheBudgetOfATurnedTableIsMeasuredInTheTablesOwnFrame() throws {
        let turn: Float = .pi / 6
        let middle = SIMD3<Float>(1.5, floorY + 0.375, 1.5)
        let table = RoomObject(category: "table", transform: try LiveTopsRoom.transform(middle.x, middle.y, middle.z).rotatedAboutWorldY(radians: turn),
                               dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.6), confidence: .high)
        let along = simd_quatf(angle: turn, axis: SIMD3<Float>(0, 1, 0))
        let tvMiddle = middle + along.act(SIMD3(0.4, 0, 0)) + SIMD3(0, 0.375 + 0.15, 0)
        let television = RoomObject(category: "television",
                                    transform: try LiveTopsRoom.transform(tvMiddle.x, tvMiddle.y, tvMiddle.z).rotatedAboutWorldY(radians: turn),
                                    dimensions: CodableVector3(x: 0.4, y: 0.3, z: 0.6))
        let geometry = try room(width: 3, depth: 3, [table, television])
        let choice = FrozenRoomChecks.choice(in: geometry)
        let target = try XCTUnwrap(choice.target)
        XCTAssertEqual(target.objectID, table.id)
        let local = table.transform.simdMatrix.inverse * SIMD4<Float>(target.position, 1)
        XCTAssertEqual(local.x, -0.2, accuracy: 0.011, "off the table's middle")
        XCTAssertEqual(local.z, 0, accuracy: 0.011)
        let budget = try XCTUnwrap(FrozenRoomChecks.budget(of: target, in: choice.spots, geometry: geometry))
        XCTAssertEqual(budget.topRoomMeters, 0.30, accuracy: 0.006)
        XCTAssertEqual(budget.greenRoomMeters, 0.25, accuracy: 0.006)
        XCTAssertEqual(budget.greenDepthMeters, 0.5, accuracy: 0.011)
        XCTAssertEqual(budget.greenWidthMeters, 0.75, accuracy: 0.011)
        XCTAssertEqual(budget.verdict, .onTheGreen)
    }

    /// Review 1, M1: the room to the green's edge counts every direction. Four things standing on a table's corners
    /// leave a plus shaped green; from its middle the four rays run down the arms, but a corner of a notch is nearer.
    func testTheRoomToTheGreensEdgeCountsANotchsCornerOffTheFourRays() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 1.2, height: 0.75)
        let corners = try [(-1, -1), (-1, 1), (1, -1), (1, 1)].map { a, b in
            try box("television", x: 1.5 + Float(a) * 0.4, z: 1.5 + Float(b) * 0.4, width: 0.4, depth: 0.4, height: 0.75 + 0.3)
        }
        let geometry = try room(width: 3, depth: 3, [table] + corners)
        let choice = FrozenRoomChecks.choice(in: geometry)
        let target = try XCTUnwrap(choice.target)
        XCTAssertEqual(target.position.x, 1.5, accuracy: 0.011)
        XCTAssertEqual(target.position.z, 1.5, accuracy: 0.011)
        let budget = try XCTUnwrap(FrozenRoomChecks.budget(of: target, in: choice.spots, geometry: geometry))
        // The arms run 0.55 m to the green's edge; the notches' corners lie 0.2 m along and 0.2 m across: 0.28 m away.
        XCTAssertEqual(budget.greenRoomMeters, (0.2 * 0.2 * 2 as Float).squareRoot(), accuracy: 0.011)
        XCTAssertEqual(budget.greenWidthMeters, 1.1, accuracy: 0.011, "the rays still give the width")
    }

    func testNoBetterTopIsOfferedWhenTheChosenOneHoldsTheGreen() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        let choice = FrozenRoomChecks.choice(in: geometry)
        XCTAssertNil(FrozenRoomChecks.betterTop(than: try XCTUnwrap(choice.target), choice: choice, geometry: geometry))
    }

    func testTheConfidenceComesFromCapturedRoomWhenItIsThere() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75, confidence: .high)
        let json = """
        {"objects":[{"identifier":"\(table.id.uuidString)","confidence":{"low":{}},"category":{"table":{}}}]}
        """
        let confidences = try FrozenRoomChecks.confidences(fromCapturedRoom: Data(json.utf8))
        XCTAssertEqual(confidences[table.id], "low")
    }

    // MARK: - C3, robustness against box error

    func testEveryBoxMovesFiveCentimetresAndTurnsTwoDegreesAboutItsOwnMiddle() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        let variant = FrozenRoomChecks.Variant(shift: SIMD3(0.05, 0, 0), turnDegrees: 2)
        let moved = try XCTUnwrap(FrozenRoomChecks.moved(geometry, by: variant).objects.first)
        XCTAssertEqual(moved.id, table.id, "the box keeps its identity")
        XCTAssertEqual(moved.transform.position.x, 1.55, accuracy: 1e-5)
        XCTAssertEqual(moved.transform.position.z, 1.5, accuracy: 1e-5)
        let x = moved.transform.simdMatrix.columns.0
        XCTAssertEqual(atan2(-x.z, x.x) * 180 / .pi, 2, accuracy: 1e-3)
        XCTAssertEqual(FrozenRoomChecks.moved(geometry, by: variant).surfaces, geometry.surfaces, "walls stay")
        XCTAssertEqual(FrozenRoomChecks.variants.count, 20, "6 directions with no turn and either turn, and either turn alone")
    }

    func testAWideTableHoldsUpAgainstBoxError() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        let results = FrozenRoomChecks.robustness(geometry: geometry, choice: FrozenRoomChecks.choice(in: geometry))
        XCTAssertEqual(results.count, 2 * FrozenRoomChecks.variants.count, "every box together, then the top alone")
        XCTAssertEqual(results.filter(\.alone).count, FrozenRoomChecks.variants.count)
        XCTAssertTrue(results.allSatisfy(\.sameTop))
        XCTAssertTrue(results.allSatisfy(\.sensorOnTheMovedTop))
        XCTAssertGreaterThanOrEqual(results.map(\.greenShareOnTheMovedTop).min() ?? 0, FrozenRoomChecks.greenShareToReport)
    }

    func testTheGreenOfALongNarrowShelfPartlyLeavesTheMovedShelf() throws {
        let shelf = try box("storage", x: 1.5, z: 1.5, width: 2.4, depth: 0.2, height: 0.9)
        let geometry = try room(width: 3, depth: 3, [shelf])
        let results = FrozenRoomChecks.robustness(geometry: geometry, choice: FrozenRoomChecks.choice(in: geometry))
        let worst = try XCTUnwrap(results.min { $0.greenShareOnTheMovedTop < $1.greenShareOnTheMovedTop })
        XCTAssertLessThan(worst.greenShareOnTheMovedTop, FrozenRoomChecks.greenShareToReport, "a 2 degree turn swings the shelf's ends past the 5 cm shift")
        XCTAssertNotEqual(worst.variant.turnDegrees, 0)
        XCTAssertTrue(worst.sensorOnTheMovedTop, "the sensor in the middle still stands on it")
    }

    func testATopRaisedPastTheHighestTopChangesTheChosenTop() throws {
        let high = try box("storage", x: 1.0, z: 1.0, width: 1.0, depth: 1.0, height: 1.22)
        let low = try box("table", x: 2.2, z: 2.2, width: 0.8, depth: 0.8, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [high, low])
        let choice = FrozenRoomChecks.choice(in: geometry)
        XCTAssertEqual(choice.target?.objectID, high.id)
        let results = FrozenRoomChecks.robustness(geometry: geometry, choice: choice)
        let up = try XCTUnwrap(results.first { $0.variant.shift.y > 0 && $0.variant.turnDegrees == 0 })
        XCTAssertFalse(up.sameTop)
        XCTAssertEqual(up.chosenTopID, low.id)
        XCTAssertTrue(results.filter { $0.variant.shift.y <= 0 }.allSatisfy(\.sameTop))
    }

    /// Review 1, M5: the chosen top moved on its own, the rest of the room as scanned.
    func testTheChosenTopCanMoveAlone() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let chair = try box("chair", x: 1.5, z: 2.3, width: 0.5, depth: 0.5, height: 0.9)
        let geometry = try room(width: 3, depth: 3, [table, chair])
        let variant = FrozenRoomChecks.Variant(shift: SIMD3(0.05, 0, 0), turnDegrees: 0)
        let moved = FrozenRoomChecks.moved(geometry, by: variant, only: table.id)
        XCTAssertEqual(moved.objects[0].transform.position.x, 1.55, accuracy: 1e-5)
        XCTAssertEqual(moved.objects[1], chair, "the chair stays where it was scanned")
        let together = FrozenRoomChecks.moved(geometry, by: variant)
        XCTAssertEqual(together.objects[1].transform.position.x, 1.55, accuracy: 1e-5)
    }

    // MARK: - C4, the same answer as last build

    func testTheFirstRunMakesTheBaselineAndTheNextOneListsWhatChanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("frozen-results-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        // The scan began inside this room, a metre in from its corner.
        let geometry = try room(width: 4, depth: 4, from: SIMD2(-1, -1), [table])
        let result = try XCTUnwrap(FrozenRoomChecks.roomResult(geometry: geometry, choice: FrozenRoomChecks.choice(in: geometry)))
        XCTAssertEqual(result.spotTop, table.id.uuidString)
        XCTAssertEqual(result.spotCategory, "table")
        XCTAssertEqual(result.patches, 1)
        XCTAssertEqual(result.chosenPatchAreaSquareMeters, 0.55, accuracy: 0.01)
        XCTAssertNotNil(result.routeFromOriginMeters)

        let first = FrozenRoomChecks.ResultsFile(savedAt: "2026-11-27T10:00:00Z", label: "one", rooms: ["room-1": result])
        let firstURL = try FrozenRoomChecks.write(first, to: folder, stamp: "20261127-100000")
        XCTAssertNil(FrozenRoomChecks.newestEarlier(in: folder, than: firstURL), "nothing to compare with: this is the baseline")

        var changed = result
        changed.spotX += 0.12
        changed.routeFromOriginMeters = (changed.routeFromOriginMeters ?? 0) + 0.4
        changed.chosenPatchAreaSquareMeters -= 0.05
        let second = FrozenRoomChecks.ResultsFile(savedAt: "2026-11-28T10:00:00Z", label: "two", rooms: ["room-1": changed, "room-2": result])
        let secondURL = try FrozenRoomChecks.write(second, to: folder, stamp: "20261128-100000")
        XCTAssertEqual(FrozenRoomChecks.newestEarlier(in: folder, than: secondURL), firstURL)
        let earlier = try FrozenRoomChecks.read(firstURL)
        XCTAssertEqual(earlier, first)
        let changes = FrozenRoomChecks.changes(from: earlier, to: second, labels: ["room-1": "Room A", "room-2": "Room B"])
        XCTAssertEqual(changes, [
            "Room A: spot moved 12 cm on the same top",
            "Room A: route from the scan's start 40 cm longer",
            "Room A: chosen green 0.050 m2 smaller",
            "Room B: new room, no earlier result",
        ])
        XCTAssertEqual(FrozenRoomChecks.changes(from: first, to: first, labels: [:]), [])
    }

    /// Review 1, I1: no folder name is ever printed, whether a room's folder is gone or it is skipped this run.
    func testAChangeLineNeverNamesAFolder() {
        let one = FrozenRoomChecks.RoomResult(spotTop: "A", spotCategory: "table", spotX: 0, spotY: 0, spotZ: 0,
                                              routeFromOriginMeters: nil, meanRouteMeters: nil, chosenPatchAreaSquareMeters: 0.5,
                                              greenAreaSquareMeters: 0.5, patches: 1)
        let old = FrozenRoomChecks.ResultsFile(savedAt: "", label: "", rooms: ["room-gone-1": one, "room-gone-2": one, "room-skipped": one,
                                                                                "room-kept": one, "room-lost-its-spot": one])
        let new = FrozenRoomChecks.ResultsFile(savedAt: "", label: "", rooms: ["room-kept": one])
        // Review 2, m1: a checked room with no spot is a change of its own, not a skipped folder.
        let changes = FrozenRoomChecks.changes(from: old, to: new, labels: ["room-kept": "Room A", "room-skipped": "Room B", "room-lost-its-spot": "Room C"],
                                               skipReasons: ["room-skipped": "1 wall"])
        XCTAssertEqual(changes, [
            "Room B: not checked this run (1 wall)",
            "Room C: checked, no spot this time, was on a table",
            "A room no longer in the folder (1 of 2): no result this time",
            "A room no longer in the folder (2 of 2): no result this time",
        ])
        XCTAssertFalse(changes.contains { $0.contains("room-") })
    }

    /// Review 1, M7: two runs never share a file, and stamps to the millisecond sort after the first run's.
    func testAResultsFileIsNeverReplacedAndStampsSortByTime() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("frozen-results-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = FrozenRoomChecks.ResultsFile(savedAt: "", label: "", rooms: [:])
        let first = try FrozenRoomChecks.write(file, to: folder, stamp: "20261128-061533")
        XCTAssertThrowsError(try FrozenRoomChecks.write(file, to: folder, stamp: "20261128-061533"))
        let later = try FrozenRoomChecks.write(file, to: folder, stamp: "20261128-061533-120")
        let latest = try FrozenRoomChecks.write(file, to: folder, stamp: "20261129-000000-000")
        XCTAssertEqual(FrozenRoomChecks.newestEarlier(in: folder, than: later), first)
        XCTAssertEqual(FrozenRoomChecks.newestEarlier(in: folder, than: latest), later)
        XCTAssertEqual(FrozenRoomChecks.stamp(for: Date(timeIntervalSince1970: 1.25)), "19700101-000001-250")
    }

    func testASpotOnAnotherTopIsNamedAsSuch() throws {
        let one = FrozenRoomChecks.RoomResult(spotTop: "A", spotCategory: "table", spotX: 0, spotY: 0, spotZ: 0,
                                              routeFromOriginMeters: nil, meanRouteMeters: nil, chosenPatchAreaSquareMeters: 0.5,
                                              greenAreaSquareMeters: 0.5, patches: 1)
        var two = one
        two.spotTop = "B"
        two.spotCategory = "storage"
        two.patches = 2
        two.greenAreaSquareMeters = 0.9
        let changes = FrozenRoomChecks.changes(from: .init(savedAt: "", label: "", rooms: ["r": one]),
                                               to: .init(savedAt: "", label: "", rooms: ["r": two]), labels: ["r": "Room C"])
        XCTAssertEqual(changes, ["Room C: spot moved from a table to a storage", "Room C: 2 patches, were 1", "Room C: all green 0.400 m2 larger"])
    }

    // MARK: - C5, the box against measured points

    func testTheLevelPointsFileReadsInTheAgreedFormat() throws {
        let json = #"{"version":1,"savedAt":"2026-11-27T10:00:00Z","points":[[1.0,-0.5,2.0],[1.1,-0.49,2.0]]}"#
        let points = try FrozenRoomChecks.levelPoints(from: Data(json.utf8))
        XCTAssertEqual(points, [SIMD3(1.0, -0.5, 2.0), SIMD3(1.1, -0.49, 2.0)])
    }

    /// Review 1, I2: a file C5 can't read whole is an error, never a quiet pass.
    func testAPointsFileThatCantBeReadWholeIsAnError() {
        func words(_ json: String) -> String? {
            do { _ = try FrozenRoomChecks.levelPoints(from: Data(json.utf8)); return nil } catch let error as FrozenRoomChecks.LevelPointsError {
                return error.words
            } catch { return "other" }
        }
        XCTAssertEqual(words(#"{"version":1,"savedAt":"2026-11-28","points":[[1,2,3],[4,5"#), "level-points.json isn't the agreed JSON")
        XCTAssertEqual(words(#"{"version":2,"savedAt":"2026-11-28","points":[[1,2,3]]}"#), "level-points.json has version 2, C5 reads version 1")
        XCTAssertEqual(words(#"{"version":1,"savedAt":"2026-11-28","points":[[1,2,3],[4,5],[6,7,8,9]]}"#),
                       "level-points.json has 2 of 3 points that aren't three numbers")
        XCTAssertNil(words(#"{"version":1,"savedAt":"2026-11-28","points":[]}"#))
    }

    func testARoomWithAnUnreadablePointsFileSaysWhy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("frozen-rooms-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let roomFolder = folder.appendingPathComponent("room-A")
        try FileManager.default.createDirectory(at: roomFolder, withIntermediateDirectories: true)
        try JSONCoding.encoder().encode(try room(width: 3, depth: 3, [table])).write(to: roomFolder.appendingPathComponent("room-geometry.json"))
        try Data(#"{"version":1,"savedAt":"2026-11-28","points":[[1,2,3],[4,5"#.utf8).write(to: roomFolder.appendingPathComponent("level-points.json"))
        let room = try XCTUnwrap(FrozenRoomChecks.rooms(in: folder).first)
        XCTAssertTrue(room.hasLevelPointsFile)
        XCTAssertNil(room.levelPoints)
        XCTAssertEqual(room.levelPointsError, "level-points.json isn't the agreed JSON")
        XCTAssertEqual(FrozenRoomChecks.supportLine(for: room), "level-points.json isn't the agreed JSON")
    }

    /// Review 2, m3: points on a 6 cm grid along the room's axes, over a table turned 45 degrees. The green's 5 cm cells
    /// are smaller than the grid, so some hold no point however well the table was measured; a cell that looks half a
    /// grid step wider on each side always meets one. The spacing comes from `gridMeters`, else from the points.
    func testCellsLookAsWideAsTheGridThePointsWereWrittenOn() throws {
        let turn: Float = .pi / 4
        let table = RoomObject(category: "table", transform: try LiveTopsRoom.transform(1.5, floorY + 0.375, 1.5).rotatedAboutWorldY(radians: turn),
                               dimensions: CodableVector3(x: 1.0, y: 0.75, z: 0.6), confidence: .high)
        let geometry = try room(width: 3, depth: 3, [table])
        let patch = try XCTUnwrap(FrozenRoomChecks.choice(in: geometry).spots.patches.first)
        let topY = floorY + 0.75
        let points = stride(from: Float(0.5), through: 2.5, by: 0.06).flatMap { x in
            stride(from: Float(0.5), through: 2.5, by: 0.06).map { z in SIMD3<Float>(x, topY, z) }
        }.filter { FrozenRoomChecks.isOver(table, $0) }
        XCTAssertLessThan(FrozenRoomChecks.supportShare(of: patch, points: FrozenRoomChecks.PointIndex(points, spacingMeters: 0)), 0.95,
                          "5 cm cells alone miss some of a 6 cm grid")
        XCTAssertEqual(FrozenRoomChecks.supportShare(of: patch, points: FrozenRoomChecks.PointIndex(points, spacingMeters: 0.06)), 1, accuracy: 1e-9)
        let measured = FrozenRoomChecks.PointIndex(points)
        XCTAssertEqual(measured.spacingMeters, 0.06, accuracy: 0.001, "measured from the points when the file doesn't say")
        XCTAssertEqual(FrozenRoomChecks.supportShare(of: patch, points: measured), 1, accuracy: 1e-9)
    }

    func testThePointsFilesGridIsReadWhenItIsThere() throws {
        let with = try FrozenRoomChecks.levelPointsFile(from: Data(#"{"version":1,"savedAt":"2026-11-28","gridMeters":0.04,"points":[[1,2,3]]}"#.utf8))
        XCTAssertEqual(with.gridMeters, 0.04)
        XCTAssertEqual(with.points, [SIMD3(1, 2, 3)])
        XCTAssertNil(try FrozenRoomChecks.levelPointsFile(from: Data(#"{"version":1,"savedAt":"2026-11-28","points":[]}"#.utf8)).gridMeters)
        XCTAssertThrowsError(try FrozenRoomChecks.levelPointsFile(from: Data(#"{"version":1,"savedAt":"2026-11-28","gridMeters":0,"points":[]}"#.utf8)))
    }

    func testTheShareOfAGreenWithMeasuredPointsAtItsHeight() throws {
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        let patch = try XCTUnwrap(FrozenRoomChecks.choice(in: geometry).spots.patches.first)
        let topY = floorY + 0.75
        // A measured point every 2 cm over the whole table: the left half at the box's height (1 cm low), the right half
        // 5 cm lower, as a box that sits 5 cm above the real top would show.
        var points: [SIMD3<Float>] = []
        for x in stride(from: Float(0.9), through: 2.1, by: 0.02) {
            for z in stride(from: Float(1.2), through: 1.8, by: 0.02) {
                points.append(SIMD3(x, x < 1.5 ? topY - 0.01 : topY - 0.05, z))
            }
        }
        let half = FrozenRoomChecks.supportShare(of: patch, points: FrozenRoomChecks.PointIndex(points))
        XCTAssertEqual(half, 0.5, accuracy: 0.06)
        let all = FrozenRoomChecks.supportShare(of: patch, points: FrozenRoomChecks.PointIndex(points.map { SIMD3($0.x, topY + 0.02, $0.z) }))
        XCTAssertEqual(all, 1, accuracy: 1e-9)
        XCTAssertEqual(FrozenRoomChecks.supportShare(of: patch, points: FrozenRoomChecks.PointIndex([])), 0)
        XCTAssertEqual(FrozenRoomChecks.minimumSupportShare, 0.8)
    }

    func testAMadeUpRoomFolderWithAPointsFileIsReadAndOneWithoutSaysNoMeasuredPoints() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("frozen-rooms-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        for name in ["room-B", "room-A", "room-C"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in ["room-A", "room-B"] {
            try JSONCoding.encoder().encode(geometry).write(to: folder.appendingPathComponent(name).appendingPathComponent("room-geometry.json"))
        }
        let topY = floorY + 0.75
        let points = stride(from: Float(0.9), through: 2.1, by: 0.02).flatMap { x in
            stride(from: Float(1.2), through: 1.8, by: 0.02).map { z in "[\(x),\(topY),\(z)]" }
        }
        try Data(#"{"version":1,"savedAt":"2026-11-27T10:00:00Z","points":[\#(points.joined(separator: ","))]}"#.utf8)
            .write(to: folder.appendingPathComponent("room-B").appendingPathComponent("level-points.json"))

        let rooms = try FrozenRoomChecks.rooms(in: folder)
        XCTAssertEqual(rooms.map(\.folderName), ["room-A", "room-B", "room-C"])
        XCTAssertEqual(rooms.map(\.label), ["Room A", "Room B", "Room C"])
        XCTAssertNil(rooms[0].skipReason)
        XCTAssertEqual(rooms[2].skipReason, "no room-geometry.json")
        XCTAssertNil(rooms[0].levelPoints)
        XCTAssertEqual(FrozenRoomChecks.supportLine(for: rooms[0]), "no measured points")
        let line = try XCTUnwrap(FrozenRoomChecks.supportLine(for: rooms[1]))
        XCTAssertTrue(line.hasPrefix("chosen green 100% on measured points"), line)
        XCTAssertEqual(try XCTUnwrap(FrozenRoomChecks.chosenSupportShare(for: rooms[1])), 1, accuracy: 1e-9)
    }

    /// The coordinator's note from task 129's review: the measured points are in the scan's own frame, the room model
    /// is not when scan-alignment.json has an offset. Since task 133 the app draws the green on the model moved into the
    /// scan's frame (`CameraRoomModel`), so C5 judges it there, and also says how the green at the model's own numbers
    /// (where build 102 drew it) would do.
    func testWithAScanFrameOffsetTheGreenIsMeasuredWhereItIsDrawnAndWhereItsBoxLiesInTheScansFrame() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("frozen-rooms-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let table = try box("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try room(width: 3, depth: 3, [table])
        let roomFolder = folder.appendingPathComponent("room-A")
        try FileManager.default.createDirectory(at: roomFolder, withIntermediateDirectories: true)
        try JSONCoding.encoder().encode(geometry).write(to: roomFolder.appendingPathComponent("room-geometry.json"))
        // From the scan's frame to the model's: turn 3 degrees and shift 30 cm along x and -10 cm along z.
        let offset = ScanFrameOffset(turnDegrees: 3, shiftXMeters: 0.30, shiftZMeters: -0.10, turnErrorDegrees: 0.1, residualMeters: 0.01, wallSamples: 200)
        let result = ScanAlignmentResult(sampleCount: 200, agreeingCount: 180, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned)
        var document = ScanAlignmentDocument(roomID: UUID(), checkedAt: date, result: result)
        document.scanFrameOffset = offset
        document.scanFrameMeasured = .strong
        try JSONCoding.encoder().encode(document).write(to: roomFolder.appendingPathComponent("scan-alignment.json"))
        // The real table measured in the scan's frame: a point of the model's table at m lies at turn(-3)(m - shift).
        let topY = floorY + 0.75
        let back = simd_quatf(angle: -3 * .pi / 180, axis: SIMD3<Float>(0, 1, 0))
        let points = stride(from: Float(0.9), through: 2.1, by: 0.02).flatMap { x in
            stride(from: Float(1.2), through: 1.8, by: 0.02).map { z -> String in
                let scan = back.act(SIMD3(x, topY, z) - SIMD3(0.30, 0, -0.10))
                return "[\(scan.x),\(scan.y),\(scan.z)]"
            }
        }
        try Data(#"{"version":1,"savedAt":"2026-11-28T10:00:00Z","points":[\#(points.joined(separator: ","))]}"#.utf8)
            .write(to: roomFolder.appendingPathComponent("level-points.json"))

        let room = try XCTUnwrap(FrozenRoomChecks.rooms(in: folder).first)
        XCTAssertEqual(room.scanFrameOffset, offset)
        // Task 133: the camera draws the green on the model moved into the scan's frame, so it lies on the measured table.
        let drawn = try XCTUnwrap(FrozenRoomChecks.chosenSupportShare(for: room))
        XCTAssertEqual(drawn, 1, accuracy: 1e-9, "drawn on the model in the scan's frame, the green lies on the measured table")
        let unmoved = try XCTUnwrap(FrozenRoomChecks.chosenSupportShare(for: room, in: .atTheModelsNumbers))
        XCTAssertLessThan(unmoved, FrozenRoomChecks.minimumSupportShare, "at the model's own numbers (before task 133) it lies off the measured table")
        let line = try XCTUnwrap(FrozenRoomChecks.supportLine(for: room))
        XCTAssertTrue(line.hasPrefix(String(format: "chosen green 100%% on measured points where it is drawn, %.0f%% at the model's own numbers before task 133", unmoved * 100)), line)

        // Without the offset the two frames are one.
        var plain = room
        plain.scanFrameOffset = nil
        XCTAssertEqual(FrozenRoomChecks.chosenSupportShare(for: plain, in: .atTheModelsNumbers), FrozenRoomChecks.chosenSupportShare(for: plain))
        XCTAssertFalse(try XCTUnwrap(FrozenRoomChecks.supportLine(for: plain)).contains("offset"))
    }
}
