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
        XCTAssertGreaterThan(try XCTUnwrap(result.meanRouteMeters), 0)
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
        XCTAssertEqual(results.count, FrozenRoomChecks.variants.count)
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
    /// is not when scan-alignment.json has an offset. The app draws the green at the model's numbers in a live world held
    /// on the scan's frame, so C5 judges it there, and also says how it would do moved by the offset, as the position
    /// check moves the model.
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
        let moved = try XCTUnwrap(FrozenRoomChecks.chosenSupportShare(for: room, in: .movedIntoTheScansFrame))
        XCTAssertEqual(moved, 1, accuracy: 1e-9, "moved as the position check moves the model, the green lies on the measured table")
        let drawn = try XCTUnwrap(FrozenRoomChecks.chosenSupportShare(for: room))
        XCTAssertLessThan(drawn, FrozenRoomChecks.minimumSupportShare, "drawn at the model's numbers, it lies off the measured table")
        let line = try XCTUnwrap(FrozenRoomChecks.supportLine(for: room))
        XCTAssertTrue(line.hasPrefix(String(format: "chosen green %.0f%% on measured points where it is drawn, 100%% moved by the scan frame offset", drawn * 100)), line)

        // Without the offset the two frames are one.
        var plain = room
        plain.scanFrameOffset = nil
        XCTAssertEqual(FrozenRoomChecks.chosenSupportShare(for: plain, in: .movedIntoTheScansFrame), FrozenRoomChecks.chosenSupportShare(for: plain))
        XCTAssertFalse(try XCTUnwrap(FrozenRoomChecks.supportLine(for: plain)).contains("offset"))
    }
}
