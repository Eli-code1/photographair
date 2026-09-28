import XCTest
import simd
@testable import IndoorAirMapperCore

/// Field report: a floor register under a piece of furniture got no pathway at all, and the review said
/// nothing. A RoomPlan object box is not proof of a solid, a vent a few centimeters outside the simplified
/// room model is still a vent in the room, and a room with vents and no pathways must say why.
final class AirflowFurnitureAndPlacementTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()
    /// The floor height of the reported room.
    private static let floorY: Float = -0.639

    /// A 9 x 7 m room, 2.5 m high, floor at the reported height, no ceiling surface (RoomPlan reports none).
    private func room(objects: [RoomObject] = [], extraSurfaces: [RoomSurface] = []) throws -> RoomGeometry {
        let surfaces = try AirflowTestRooms.boxSurfaces(width: 9, length: 7, height: 2.5).map { surface in
            var moved = surface
            moved.transform = try surface.transform.settingPosition(surface.transform.position + SIMD3(0, Self.floorY, 0))
            return moved
        }
        return RoomGeometry(source: .fixture, surfaces: surfaces + extraSurfaces, objects: objects, capturedAt: AirflowTestRooms.date)
    }

    /// The reported register: automatic detection, 0.42 x 0.11 m, 1.3 cm above the floor, facing up and a little sideways.
    private func floorRegister() throws -> HVACAnnotation {
        var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(3.2, -0.626, -1.8), pattern: .unknown, surfaceNormal: SIMD3(-0.156, 0.987, -0.033))
        vent.widthMeters = 0.42
        vent.heightMeters = 0.11
        vent.detectionMethod = .visionAutomatic
        return vent
    }

    /// A return and an exhaust tapped onto walls.
    private func wallVents() throws -> [HVACAnnotation] {
        [
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(-4.5, 1.2, 1), surfaceNormal: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.exhaust, at: SIMD3(0, 1.4, 3.5), surfaceNormal: SIMD3(0, 0, -1)),
        ]
    }

    /// A box standing on the floor over the register.
    private func furniture(_ category: String) throws -> RoomObject {
        try AirflowTestRooms.object(category, center: SIMD3(3.2, Self.floorY + 0.4, -1.8), size: SIMD3(2.0, 0.8, 1.0))
    }

    private func estimate(_ geometry: RoomGeometry?, _ hvac: [HVACAnnotation], detail: AirflowDetail = .normal) throws -> AirflowEstimate {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true))
    }

    private func assertHeadsForASink(_ lines: [AirflowStreamline], sinks: [HVACAnnotation], file: StaticString = #filePath, line: UInt = #line) {
        let positions = sinks.map(\.transform.position)
        func nearest(_ point: SIMD3<Float>) -> Float { positions.map { simd_distance($0, point) }.min() ?? .infinity }
        XCTAssertTrue(lines.contains { streamline in
            guard let first = streamline.points.first?.simd, let last = streamline.points.last?.simd else { return false }
            return streamline.termination == .reachedSink || nearest(last) < nearest(first) - 1
        }, "no pathway reaches or heads toward the return or the exhaust", file: file, line: line)
    }

    // MARK: Furniture over a vent

    func testFloorRegisterUnderASofaStillGetsPathwaysTowardTheSinks() throws {
        let register = try floorRegister()
        let result = try estimate(try room(objects: [try furniture("sofa")]), [register] + (try wallVents()))
        let fromSupply = result.streamlines.filter { $0.sourceHVACID == register.id }
        XCTAssertFalse(fromSupply.isEmpty)
        assertHeadsForASink(fromSupply, sinks: try wallVents())
        XCTAssertEqual(result.ventNotes?.filter { $0.hvacID == register.id }.map(\.kind), [.insideFurniture])
    }

    func testFloorRegisterUnderATableStillGetsPathways() throws {
        let register = try floorRegister()
        let result = try estimate(try room(objects: [try furniture("table")]), [register] + (try wallVents()))
        let fromSupply = result.streamlines.filter { $0.sourceHVACID == register.id }
        XCTAssertFalse(fromSupply.isEmpty)
        assertHeadsForASink(fromSupply, sinks: try wallVents())
    }

    func testAPathwayLeavingFurnitureItStartedInCannotReenterIt() throws {
        let register = try floorRegister()
        let sofa = try furniture("sofa")
        let result = try estimate(try room(objects: [sofa]), [register] + (try wallVents()))
        let obstacle = try XCTUnwrap(AirflowObstacle(sofa))
        for streamline in result.streamlines where streamline.sourceHVACID == register.id {
            guard let exitIndex = streamline.points.firstIndex(where: { !obstacle.contains($0.simd) }) else { continue }
            XCTAssertFalse(streamline.points[exitIndex...].contains { obstacle.contains($0.simd) }, "a pathway went back into the sofa after leaving it")
        }
    }

    func testFurnitureOverOneVentStillBlocksAnotherVentsPathways() throws {
        // A storage unit over the register, and a second supply beside it blowing straight at it.
        let storage = try furniture("storage")
        let beside = try AirflowTestRooms.vent(.supply, at: SIMD3(0.5, 0, -1.8), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let result = try estimate(try room(objects: [storage]), [try floorRegister(), beside], detail: .less)
        let obstacle = try XCTUnwrap(AirflowObstacle(storage))
        for streamline in result.streamlines where streamline.sourceHVACID == beside.id {
            XCTAssertFalse(streamline.points.contains { obstacle.contains($0.simd) }, "another vent's pathway went through the storage unit")
        }
    }

    func testObstacleRuleByCategory() throws {
        let floor = Self.floorY
        // A table is a top slab on legs: air passes between the legs, never through the top.
        let table = try XCTUnwrap(AirflowObstacle(try furniture("table")))
        XCTAssertFalse(table.contains(SIMD3(3.2, floor + 0.2, -1.8)))
        XCTAssertTrue(table.contains(SIMD3(3.2, floor + 0.78, -1.8)))
        // A chair is a seat slab at 45 percent of its height and a back panel, on legs.
        let chair = try XCTUnwrap(AirflowObstacle(try furniture("chair")))
        XCTAssertFalse(chair.contains(SIMD3(3.2, floor + 0.1, -1.8)), "under the seat")
        XCTAssertTrue(chair.contains(SIMD3(3.2, floor + 0.36, -1.8)), "the seat")
        XCTAssertFalse(chair.contains(SIMD3(3.2, floor + 0.6, -1.8)), "above the seat, in front of the back")
        XCTAssertTrue(chair.contains(SIMD3(3.2, floor + 0.6, -1.8 - 0.48)), "the back panel")
        // Closed bodies, including a bed, the television, and categories this version does not know.
        for category in ["storage", "refrigerator", "sofa", "bed", "television", "somethingNew"] {
            let obstacle = try XCTUnwrap(AirflowObstacle(try furniture(category)), category)
            XCTAssertTrue(obstacle.contains(SIMD3(3.2, floor + 0.1, -1.8)), category)
        }
    }

    func testRegisterUnderATableLeavesSidewaysUnderTheTopAndNeverCrossesIt() throws {
        let register = try floorRegister()
        let table = try furniture("table")
        let result = try estimate(try room(objects: [table]), [register] + (try wallVents()))
        let slabBottom = Self.floorY + 0.8 - AirflowConstants.furnitureSlabThicknessMeters
        func underTable(_ point: CodableVector3) -> Bool { abs(point.x - 3.2) <= 1.0 && abs(point.z + 1.8) <= 0.5 }
        let lines = result.streamlines.filter { $0.sourceHVACID == register.id }
        XCTAssertFalse(lines.isEmpty)
        for streamline in lines {
            for (a, b) in zip(streamline.points, streamline.points.dropFirst()) where underTable(a) || underTable(b) {
                XCTAssertFalse(a.y < slabBottom && b.y > slabBottom + AirflowConstants.furnitureSlabThicknessMeters, "\(a) -> \(b) crosses the table top")
            }
        }
        XCTAssertTrue(lines.contains { streamline in
            streamline.points.contains { !underTable($0) && $0.y < slabBottom }
        }, "air should spread out from under the table")
        XCTAssertNil(result.ventNotes, "a table is not a closed body, so nothing needs saying")
    }

    func testPathwayAimedAtStorageGoesAroundIt() throws {
        let storage = try AirflowTestRooms.object("storage", center: SIMD3(0, 1, 0), size: SIMD3(0.6, 2.0, 1.2))
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 1, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1, 1.5), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        let result = try estimate(try AirflowTestRooms.standardRoom(objects: [storage]), vents, detail: .less)
        let obstacle = try XCTUnwrap(AirflowObstacle(storage))
        let streamline = try XCTUnwrap(result.streamlines.first)
        XCTAssertFalse(streamline.points.contains { obstacle.contains($0.simd) })
        XCTAssertGreaterThan(try XCTUnwrap(streamline.points.last).x, 0.3, "the pathway should get past the storage unit")
    }

    func testPathwayAtTableTopHeightGoesAroundOrOverAndAtLegHeightPassesUnder() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 1.2))
        let obstacle = try XCTUnwrap(AirflowObstacle(table))
        for (height, passesUnder) in [(Float(0.73), false), (0.3, true)] {
            let vents = [
                try AirflowTestRooms.vent(.supply, at: SIMD3(-3, height, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0)),
                try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1.5, 1), surfaceNormal: SIMD3(-1, 0, 0)),
            ]
            let result = try estimate(try AirflowTestRooms.standardRoom(objects: [table]), vents, detail: .less)
            let streamline = try XCTUnwrap(result.streamlines.first, "height \(height)")
            XCTAssertFalse(streamline.points.contains { obstacle.contains($0.simd) }, "height \(height)")
            XCTAssertGreaterThan(try XCTUnwrap(streamline.points.last).x, 0.8, "height \(height)")
            let underTop = streamline.points.contains { abs($0.x) < 0.8 && abs($0.z) < 0.6 && $0.y < 0.7 }
            XCTAssertEqual(underTop, passesUnder, "height \(height)")
        }
    }

    // MARK: The owner's room "Frog", second report

    /// A register under a long table whose far side stands against a wall, like the owner's room: the air rises
    /// to the underside of the top, slides toward the wall, and must find its way out and on to a return or
    /// exhaust instead of ending in the corner under the table, where nothing of it can be seen.
    func testRegisterUnderATableAgainstAWallReachesTheReturnOrExhaustAtEveryDetail() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(-3.55, Self.floorY + 0.38, 0), size: SIMD3(1.9, 0.76, 0.9))
        var register = try AirflowTestRooms.vent(.supply, at: SIMD3(-4.2, Self.floorY + 0.013, 0), pattern: .unknown, surfaceNormal: SIMD3(-0.156, 0.987, -0.033))
        register.widthMeters = 0.42
        register.heightMeters = 0.11
        register.detectionMethod = .visionAutomatic
        let sinks = [
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(-3.5, 0.8, -3.5), surfaceNormal: SIMD3(0, 0, 1)),
            try AirflowTestRooms.vent(.exhaust, at: SIMD3(-1.0, 0.6, 3.5), surfaceNormal: SIMD3(0, 0, -1)),
        ]
        let geometry = try room(objects: [table])
        for detail in AirflowDetail.allCases {
            let result = try estimate(geometry, [register] + sinks, detail: detail)
            let fromSupply = result.streamlines.filter { $0.sourceHVACID == register.id }
            XCTAssertFalse(fromSupply.isEmpty, "\(detail)")
            XCTAssertTrue(fromSupply.contains { line in
                guard line.termination == .reachedSink, let last = line.points.last?.simd else { return false }
                return sinks.contains { simd_distance($0.transform.position, last) <= AirflowConstants.sinkClampDistanceMeters + 1e-4 }
            }, "\(detail): no pathway from the register ends at the return or the exhaust")
        }
    }

    /// As in the owner's room, the return hangs on the wall just above the table the register is under. Some
    /// pathways of the bundle get out from under the table to the return and some do not. At Less, the one
    /// pathway shown must be one that gets out, not one that ends out of sight under the table.
    func testLessShowsThePathwayThatGetsOutFromUnderTheTable() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(-3.55, Self.floorY + 0.38, 0), size: SIMD3(1.9, 0.76, 0.9))
        var register = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, Self.floorY + 0.013, 0.1), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0))
        register.widthMeters = 0.8
        register.heightMeters = 0.3
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(-4.49, 1.4, -0.45), surfaceNormal: SIMD3(1, 0, 0))
        let input = AirflowInput(geometry: try room(objects: [table]), hvac: [register, returnVent], settings: AirflowSettings(detail: .less), includeStreamlines: true)
        let result = StreamlineGenerator.pathways(input: input, estimator: estimator)
        XCTAssertTrue(result.traced.contains { $0.termination == .reachedSink }, "the bundle has a way out")
        XCTAssertNotEqual(result.traced.first?.termination, .reachedSink, "and the first pathway traced is not it")

        let shown = result.drawn.filter { $0.sourceHVACID == register.id }
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown.first?.termination, .reachedSink)
    }

    /// The return straight above the table that covers the register: no pathway gets out from under the table.
    /// Something is still drawn, so the vent says in plain words why its air is drawn only a short way.
    func testRegisterWhoseAirCannotLeaveTheFurnitureOverItSaysSo() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(-3.55, Self.floorY + 0.38, 0), size: SIMD3(1.9, 0.76, 0.9))
        var register = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, Self.floorY + 0.013, 0.1), pattern: .unknown, surfaceNormal: SIMD3(-0.156, 0.987, -0.033))
        register.widthMeters = 0.42
        register.heightMeters = 0.11
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(-4.49, 1.4, 0), surfaceNormal: SIMD3(1, 0, 0))
        for detail in AirflowDetail.allCases {
            let result = try estimate(try room(objects: [table]), [register, returnVent], detail: detail)
            XCTAssertFalse(result.streamlines.filter { $0.sourceHVACID == register.id }.isEmpty, "\(detail): something is drawn")
            XCTAssertEqual(result.ventNotes?.filter { $0.hvacID == register.id }.map(\.kind), [.coveredByFurniture], "\(detail)")
        }
    }

    func testRegisterWhoseAirGetsOutFromUnderTheFurnitureHasNoCoveredNote() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(-3.55, Self.floorY + 0.38, 0), size: SIMD3(1.9, 0.76, 0.9))
        var register = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, Self.floorY + 0.013, 0.1), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0))
        register.widthMeters = 0.8
        register.heightMeters = 0.3
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(-4.49, 1.4, -0.45), surfaceNormal: SIMD3(1, 0, 0))
        let result = try estimate(try room(objects: [table]), [register, returnVent], detail: .less)
        XCTAssertNil(result.ventNotes)
    }

    func testCoveredNoteReadsPlainly() {
        XCTAssertEqual(ReviewAirflowText.noteText(.coveredByFurniture), "The air from this supply is drawn only a short way, because furniture covers the vent.")
    }

    // MARK: Floor register chain

    func testFloorRegisterPathwaysStayUnderTheTopOfTheRoomAndTurnAlongIt() throws {
        let register = try floorRegister()
        // No sinks: straight up is all the field says, so pathways must end or turn at the top, never leave.
        var tilted = register
        tilted.surfaceNormal = CodableVector3(x: -0.3, y: 0.95, z: 0)
        let result = try estimate(try room(), [tilted])
        let lines = result.streamlines.filter { $0.sourceHVACID == register.id }
        XCTAssertEqual(lines.count, AirflowConstants.pathwaysPerVentMinimum)
        let top = Self.floorY + 2.5
        for streamline in lines {
            XCTAssertNotEqual(streamline.termination, .leftRoom)
            XCTAssertTrue(streamline.points.allSatisfy { $0.y <= top + 1e-3 && $0.y >= Self.floorY - 1e-3 })
        }
        XCTAssertTrue(lines.contains { $0.points.filter { abs($0.y - top) < 0.01 }.count >= 3 }, "a pathway should run along the top of the room")
    }

    // MARK: Vents just outside the room model

    func testVentJustBehindAWallIsMovedOntoItForTheEstimateOnly() throws {
        let behind = try AirflowTestRooms.vent(.supply, at: SIMD3(-4.56, 1.2, 0), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0))
        let result = try estimate(try room(), [behind] + (try wallVents()))
        XCTAssertFalse(result.streamlines.filter { $0.sourceHVACID == behind.id }.isEmpty)
        XCTAssertEqual(result.ventNotes?.filter { $0.hvacID == behind.id }.map(\.kind), [.movedOntoRoomSurface])
        let arrow = try XCTUnwrap(result.arrows.first { $0.hvacID == behind.id })
        XCTAssertGreaterThan(arrow.origin.x, -4.5)
        XCTAssertLessThan(arrow.origin.x, -4.5 + AirflowConstants.mountingSurfaceToleranceMeters)
    }

    func testVentUnderTheFloorIsMovedOntoIt() throws {
        let under = try AirflowTestRooms.vent(.supply, at: SIMD3(1, Self.floorY - 0.06, 1), pattern: .unknown, surfaceNormal: SIMD3(0, 1, 0))
        let result = try estimate(try room(), [under])
        XCTAssertFalse(result.streamlines.filter { $0.sourceHVACID == under.id }.isEmpty)
        XCTAssertEqual(result.ventNotes?.map(\.kind), [.movedOntoRoomSurface])
    }

    func testVentFarBehindAWallIsNotMovedAndSaysWhy() throws {
        let far = try AirflowTestRooms.vent(.supply, at: SIMD3(-4.8, 1.2, 0), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0))
        let result = try estimate(try room(), [far] + (try wallVents()))
        XCTAssertTrue(result.streamlines.filter { $0.sourceHVACID == far.id }.isEmpty)
        XCTAssertEqual(result.ventNotes?.filter { $0.hvacID == far.id }.map(\.kind), [.noPathwayOutsideRoom])
    }

    // MARK: No silent nothing

    func testSupplyWithNoPathwaySaysWhy() throws {
        // Aimed straight into its own wall.
        let intoWall = try AirflowTestRooms.vent(.supply, at: SIMD3(-4.49, 1.2, 0), pattern: .linear, direction: SIMD3(-1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let result = try estimate(try room(), [intoWall])
        XCTAssertTrue(result.streamlines.isEmpty)
        XCTAssertEqual(result.ventNotes?.map(\.kind), [.noPathwayBlocked])
        XCTAssertEqual(result.ventNotes?.first?.hvacID, intoWall.id)
    }

    func testNoRoomModelSaysWhy() throws {
        let result = try estimate(nil, [try floorRegister()])
        XCTAssertEqual(result.ventNotes?.map(\.kind), [.noRoomModel])
    }

    func testEveryNoteHasPlainTextWithoutNumbers() {
        for kind in AirflowVentNoteKind.allCases {
            let text = ReviewAirflowText.noteText(kind)
            XCTAssertFalse(text.isEmpty)
            XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), text)
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }

    func testAnEstimateWithPathwaysForEverySupplyHasNoNotes() throws {
        let result = try estimate(try AirflowTestRooms.standardRoom(), try AirflowTestRooms.leftSupplyRightReturn())
        XCTAssertNil(result.ventNotes)
    }

    func testStreamlinesTurnedOffGiveNoNotes() throws {
        let result = try estimator.estimate(AirflowInput(geometry: try room(), hvac: [try floorRegister()], includeStreamlines: false))
        XCTAssertNil(result.ventNotes)
    }
}
