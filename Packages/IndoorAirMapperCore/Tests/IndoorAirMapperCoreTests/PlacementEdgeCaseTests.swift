import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 143, the placement items of the store audit's pass 12: both throws of a vent, walls and furniture between a
/// vent and the spot, the device turned on a narrow top, and rooms saved with sizes no room has. The rooms are made up:
/// the standard room is 8 m (X) by 6 m (Z) by 3 m, centered on the origin, floor at y = 0.
final class PlacementEdgeCaseTests: XCTestCase {
    private let g = PlacementGuidance.generalGuidance
    private let degree: Float = .pi / 180
    private let roomID = PlacementTestRooms.roomID
    private let date = PlacementTestRooms.date

    private func room(_ geometry: RoomGeometry, hvac: [HVACAnnotation] = []) throws -> PlacementGeometry {
        try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: hvac)))
    }

    /// A spot on a stand with its intake at `intake`.
    private func standSpot(_ intake: SIMD3<Float>) -> PlacementGuidanceSpot {
        let base = SIMD3<Float>(intake.x, 0, intake.z)
        return PlacementGuidanceSpot(
            candidate: PlacementCandidate(position: base, surfaceHeightAboveFloorMeters: 0, supportingObject: nil),
            baseHeightAboveFloorMeters: 0, intakeHeightAboveFloorMeters: Double(intake.y), onStand: true,
            basePosition: base, intakePosition: intake
        )
    }

    private func check(_ spot: PlacementGuidanceSpot, in room: PlacementGeometry, _ principle: PlacementPrinciple) throws -> PlacementPrincipleCheck {
        try XCTUnwrap(PlacementGuidanceMeasure.checks(for: spot, in: room, sampler: SamplerDimensions.apollo, guidance: g).first { $0.principle == principle })
    }

    // MARK: - 1. Both throws

    /// The facts for the on-device model gave the angle to the picked side of a vent that blows to two sides only, so a
    /// spot right in the other throw read as 180 degrees off it.
    func testTheFactsMeasureTheAngleFromBothSidesOfATwoWayVent() throws {
        let position = SIMD3<Float>(0, 2.9, 0)
        var twoWay = try AirflowTestRooms.vent(.supply, at: position, pattern: .custom, direction: SIMD3(1, 0, 0))
        twoWay.blowsBothWays = true
        let facts = PlacementTestRooms.facts(try AirflowTestRooms.standardRoom(), RoomAnnotations(roomID: roomID, hvac: [twoWay]))
        let west = facts.candidates.filter { $0.position.x < -1 }
        XCTAssertFalse(west.isEmpty)
        for candidate in west {
            let angle = try XCTUnwrap(candidate.vents.first?.dischargeAngleDegrees)
            let offset = simd_normalize(candidate.position.simd - position)
            let toTheOtherSide = Int((acos(simd_dot(offset, SIMD3(-1, 0, 0))) * 180 / .pi).rounded())
            XCTAssertEqual(angle, toTheOtherSide, "the throw to -X points at \(candidate.id)")
            XCTAssertLessThan(angle, 90)
        }
    }

    /// A vent whose type isn't set is taken as a supply by the air stream rule (audit H14), so the facing keeps its front
    /// out of it as it does for a supply.
    func testTheFacingTurnsAwayFromAVentOfUnknownTypeAsFromASupply() throws {
        let geometry = try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("chair", center: SIMD3(3, 0.45, 0), size: SIMD3(0.5, 0.9, 0.5))])
        let intake = SIMD3<Float>(0, 1.2, 0)
        func facing(_ type: HVACType) throws -> PlacementFacingAdvice {
            let vent = try AirflowTestRooms.vent(type, at: SIMD3(2, 2.5, 0))
            return PlacementFacing.advise(intake: intake, supportingObjectID: nil, samplerKind: "Apollo", room: try room(geometry, hvac: [vent]), guidance: g)
        }
        let supply = try XCTUnwrap(try facing(.supply).yawRadians)
        XCTAssertGreaterThan(abs(supply - .pi / 2), 30 * degree, "turned away from the supply")
        let unknown = try facing(.unknown)
        XCTAssertEqual(try XCTUnwrap(unknown.yawRadians), supply, accuracy: 1e-5, unknown.sentence)
        XCTAssertTrue(unknown.sentence.contains("away from"), unknown.sentence)
    }

    // MARK: - 2. Walls and furniture between a vent and the spot

    /// A partition from the west wall to x = 1, along z = 0: the north and south halves meet only east of x = 1.
    private func partialPartition() throws -> RoomSurface {
        try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(-1.5, 1.5, 0), width: 5, height: 3, yaw: 0)
    }

    func testAReturnBehindAWallCountsByTheWayAroundIt() throws {
        let geometry = try AirflowTestRooms.standardRoom(extraSurfaces: [try partialPartition()])
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(-2, 2.2, -2.99), surfaceNormal: SIMD3(0, 0, 1))
        let room = try room(geometry, hvac: [returnVent])
        // Its own side: straight.
        let near = try check(standSpot(SIMD3(-2, 1.2, -1)), in: room, .towardReturn)
        XCTAssertEqual(try XCTUnwrap(near.measuredMeters), Double(simd_distance(SIMD3(-2, 1.2, -1), returnVent.transform.position)), accuracy: 0.01)
        XCTAssertFalse(near.sentence.contains("around"), near.sentence)
        // Behind the partition: 4.1 m in a straight line, about 7.7 m round its end at x = 1.
        let behind = try check(standSpot(SIMD3(-2, 1.2, 1)), in: room, .towardReturn)
        let meters = try XCTUnwrap(behind.measuredMeters)
        XCTAssertGreaterThan(meters, 7.4, behind.sentence)
        XCTAssertLessThan(meters, 8.2, behind.sentence)
        XCTAssertNotEqual(behind.mark, .fits)
        XCTAssertTrue(behind.sentence.contains("around a wall"), behind.sentence)
    }

    func testAReturnInAPartClosedOffByAWallDoesNotCount() throws {
        let geometry = try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 8, height: 3, yaw: 0)])
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(-2, 2.2, -2.99), surfaceNormal: SIMD3(0, 0, 1))
        let room = try room(geometry, hvac: [returnVent])
        let behind = try check(standSpot(SIMD3(-2, 1.2, 1.5)), in: room, .towardReturn)
        XCTAssertEqual(behind.mark, .weak)
        XCTAssertNil(behind.measuredMeters)
        XCTAssertEqual(behind.credit, g.returnFarCredit, accuracy: 1e-9)
        XCTAssertTrue(behind.sentence.contains("other side of a wall"), behind.sentence)
    }

    func testASupplyBehindAWallIsMeasuredByTheWayAroundIt() throws {
        let geometry = try AirflowTestRooms.standardRoom(extraSurfaces: [try partialPartition()])
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-2, 2.9, -0.5), pattern: .downward, direction: SIMD3(0, -1, 0))
        let room = try room(geometry, hvac: [supply])
        // 2.1 m in a straight line through the partition, far more round its end: no longer closer than the 1.0 m and
        // 2.0 m of the rule.
        let behind = try check(standSpot(SIMD3(-2, 1.2, 0.3)), in: room, .supplyStream)
        XCTAssertGreaterThan(try XCTUnwrap(behind.measuredMeters), 5)
        XCTAssertEqual(behind.mark, .fits, behind.sentence)
        XCTAssertTrue(behind.sentence.contains("around a wall"), behind.sentence)
    }

    /// A register set into a cabinet (a toe kick, a window seat) lies inside the cabinet's box. The box held its own air
    /// back, so a spot straight in its throw was never in the stream.
    func testASupplyInsideItsOwnCabinetStillThrowsAtTheSpot() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 0.45, -2.7), size: SIMD3(2.0, 0.9, 0.6))
        let geometry = try AirflowTestRooms.standardRoom(objects: [cabinet])
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.85, -2.45), pattern: .custom, direction: SIMD3(0, 0, 1), surfaceNormal: SIMD3(0, 0, 1))
        let room = try room(geometry, hvac: [supply])
        let spot = try check(standSpot(SIMD3(0, 1.2, -0.5)), in: room, .supplyStream)
        XCTAssertEqual(spot.mark, .notSuggested)
        XCTAssertTrue(spot.sentence.contains("air stream"), spot.sentence)
    }

    // MARK: - 3. The device turned on its top

    /// The four corners of the device as drawn, seen from above, with its intake at `intake` and its front turned `yaw`.
    private func drawnCorners(_ kind: SamplerKind, intake: SIMD3<Float>, yaw: Float) throws -> [SIMD2<Float>] {
        let description = try XCTUnwrap(SamplerCatalog.description(for: kind, onTripod: false))
        let box = SamplerCatalog.boundingBox(of: description.parts)
        let local = [SIMD2(box.min.x, box.min.z), SIMD2(box.max.x, box.min.z), SIMD2(box.max.x, box.max.z), SIMD2(box.min.x, box.max.z)]
            .map { $0 - SIMD2(description.intakePoint.x, description.intakePoint.z) }
        return local.map { p in SIMD2(intake.x + p.x * cos(yaw) + p.y * sin(yaw), intake.z - p.x * sin(yaw) + p.y * cos(yaw)) }
    }

    private func assertOnTheTop(_ corners: [SIMD2<Float>], _ top: RoomObject, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let center = top.transform.position
        let half = simd_abs(top.dimensions.simd) / 2
        for corner in corners {
            XCTAssertLessThanOrEqual(abs(corner.x - center.x), half.x + 1e-4, "hangs over the side: \(message)", file: file, line: line)
            XCTAssertLessThanOrEqual(abs(corner.y - center.z), half.z + 1e-4, "hangs over the front or back: \(message)", file: file, line: line)
        }
    }

    /// An Apollo on a 13 cm deep console table with the seats off to one side: turned toward them it hung over the edge.
    func testTheFacingKeepsAnApolloOnANarrowTable() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.2, 0.75, 0.13))
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(2, 0.45, 2), size: SIMD3(0.5, 0.9, 0.5))
        let geometry = try AirflowTestRooms.standardRoom(objects: [table, chair])
        let facing = PlacementFacing.advise(intake: SIMD3(0, 0.75 + 0.067, 0), supportingObjectID: table.id, samplerKind: "Apollo", room: try room(geometry), guidance: g)
        let yaw = try XCTUnwrap(facing.yawRadians, facing.sentence)
        // The device's own footprint, centered on the spot, turned the suggested way.
        let size = SIMD2(Float(SamplerDimensions.apollo.widthMeters), Float(SamplerDimensions.apollo.depthMeters))
        let across = abs(size.x * sin(yaw)) + abs(size.y * cos(yaw))
        XCTAssertLessThanOrEqual(across / 2 + Float(PlacementSamplerFootprint.marginMeters), 0.13 / 2 + 1e-4, "yaw \(yaw / degree): \(facing.sentence)")
        XCTAssertTrue(facing.sentence.hasPrefix("Front toward the seats"), facing.sentence)
    }

    /// An AerosolSense on a 40 cm deep shelf against a wall: its intake is at the back of its top, so a box drawn with its
    /// intake on the middle of the shelf, its work side toward the room, stood 7 cm forward of the middle and over the edge.
    func testASuggestedAerosolSenseStandsFullyOnANarrowShelf() throws {
        let shelf = try AirflowTestRooms.object("storage", center: SIMD3(0, 0.45, 2.78), size: SIMD3(2.4, 0.9, 0.40))
        let geometry = try AirflowTestRooms.standardRoom(objects: [shelf])
        let result = PlacementGuidanceAdvisor.advise(roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID), samplerKind: "AerosolSense", now: date)
        let onShelf = result.suggestions.filter { $0.supportingObjectID == shelf.id }
        XCTAssertFalse(onShelf.isEmpty, result.summary)
        for suggestion in onShelf {
            let yaw = try XCTUnwrap(suggestion.facingYawRadians, suggestion.facing?.sentence ?? "")
            assertOnTheTop(try drawnCorners(.aerosolSense, intake: suggestion.intakePosition.simd, yaw: yaw), shelf, "yaw \(yaw / degree)")
        }
    }

    func testASuggestedApolloStandsFullyOnANarrowTable() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.2, 0.75, 0.13))
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(2, 0.45, 2), size: SIMD3(0.5, 0.9, 0.5))
        let geometry = try AirflowTestRooms.standardRoom(objects: [table, chair])
        let result = PlacementGuidanceAdvisor.advise(roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID), samplerKind: "Apollo", standAvailable: false, now: date)
        let onTable = result.suggestions.filter { $0.supportingObjectID == table.id }
        XCTAssertFalse(onTable.isEmpty, result.summary)
        for suggestion in onTable {
            let yaw = try XCTUnwrap(suggestion.facingYawRadians, suggestion.facing?.sentence ?? "")
            assertOnTheTop(try drawnCorners(.apollo, intake: suggestion.intakePosition.simd, yaw: yaw), table, "yaw \(yaw / degree)")
        }
    }

    // MARK: - 4. Sizes no room has

    /// A saved room or top kilometres across (a corrupt file) gave grids of millions of steps per side: the advice hung
    /// and filled the memory. Past the limit an axis gets no grid at all.
    func testAGridAxisHasAtMostTheLimitOfSteps() {
        XCTAssertEqual(PlacementFootprint.centeredSteps(from: 0, to: 10, spacing: 0.5).count, 21)
        XCTAssertTrue(PlacementFootprint.centeredSteps(from: 0, to: 1e7, spacing: 0.5).isEmpty)
        XCTAssertTrue(PlacementFootprint.centeredSteps(from: -1e30, to: 1e30, spacing: 0.25).isEmpty)
        XCTAssertTrue(PlacementFootprint.centeredSteps(from: 0, to: .infinity, spacing: 0.25).isEmpty)
        XCTAssertTrue(PlacementFootprint.centeredSteps(from: 0, to: .nan, spacing: 0.25).isEmpty)
    }

    func testTheDirectionArrowsOfAHugeRoomStayFew() {
        XCTAssertEqual(AirflowDirectionGrid.positions(from: 0, to: 7.5).count, 10)
        let huge = AirflowDirectionGrid.positions(from: 0, to: 1e7)
        XCTAssertLessThanOrEqual(huge.count, AirflowConstants.maximumDirectionGridPerAxis)
        XCTAssertTrue(AirflowDirectionGrid.positions(from: -3e38, to: 3e38).count <= AirflowConstants.maximumDirectionGridPerAxis)
    }

    /// The middle of the floor walked a running sum across the room; a few kilometres out the sum stopped growing, so
    /// the loop never ended.
    func testTheFloorMiddleGridStaysSmallAndEnds() {
        XCTAssertEqual(AirflowWallOutline.floorMiddleSteps(from: 0, to: 2).count, 8, "0.25 m apart in a room")
        XCTAssertEqual(AirflowWallOutline.floorMiddleSteps(from: 1e9, to: 1e9 + 2e6).count, AirflowConstants.maximumFloorMiddleStepsPerAxis)
        XCTAssertTrue(AirflowWallOutline.floorMiddleSteps(from: -3e38, to: 3e38).isEmpty)
    }

    /// Rooms saved with sizes no room has, as a corrupt file might hold them: the advice, the facing and the airflow
    /// picture all come back, with a bounded amount of work, instead of hanging or filling the memory.
    func testHugeSavedRoomsGiveAnAnswerWithBoundedWork() throws {
        for side: Float in [5e3, 1e6, 1e30] {
            let surfaces = try AirflowTestRooms.boxSurfaces(width: side, length: side, height: 3)
            let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(side / 2, 0.75, side / 3))
            let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [table], capturedAt: date)
            let hvac = [
                try AirflowTestRooms.vent(.supply, at: SIMD3(1, 2.9, 1), pattern: .fourWay),
                try AirflowTestRooms.vent(.returnAir, at: SIMD3(-1, 2.9, -1)),
            ]
            var work = PlacementGuidanceMeasure.Work()
            let result = PlacementGuidanceAdvisor.evaluate(
                roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
                samplerKind: "Apollo", standHeightRange: nil, guidance: g, now: date, work: &work
            )
            XCTAssertLessThanOrEqual(work.spots, 2 * PlacementFootprint.maximumGridPoints, "side \(side)")
            XCTAssertLessThanOrEqual(result.suggestions.count, g.maximumSuggestions)
            let estimate = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: .more), includeStreamlines: true))
            XCTAssertLessThanOrEqual(estimate.gridArrows?.count ?? 0, AirflowConstants.maximumDirectionGridPerAxis * AirflowConstants.maximumDirectionGridPerAxis)
        }
    }

    /// The line review of 2026-12-16: a suggestion's id counts the spot's position in whole millimeters, and a table saved
    /// a hundred thousand billion metres away (a corrupt file, in a room with a floor and no walls) overflowed that count
    /// and stopped the app. The id is still the same for the same spot.
    func testASpotSavedFarPastAnyRoomStillGetsAnID() throws {
        let far = SamplerPlacementAdvisor.deterministicID(roomID: roomID, position: SIMD3(1e20, 0, -3e38))
        XCTAssertEqual(far, SamplerPlacementAdvisor.deterministicID(roomID: roomID, position: SIMD3(1e20, 0, -3e38)))
        XCTAssertNotEqual(far, SamplerPlacementAdvisor.deterministicID(roomID: roomID, position: SIMD3(0, 0, 0)))
        let floor = try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3).filter { $0.kind == .floor }
        let table = try AirflowTestRooms.object("table", center: SIMD3(1e17, 0.375, 0), size: SIMD3(1.2, 0.75, 0.8))
        let geometry = RoomGeometry(source: .fixture, surfaces: floor, objects: [table], capturedAt: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID),
                                                     samplerKind: "Apollo", now: date)
        XCTAssertLessThanOrEqual(result.suggestions.count, g.maximumSuggestions)
    }

    func testAVentSavedWithAnEndlessSizeGetsTheMostPathways() throws {
        var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.9, 0), pattern: .fourWay)
        vent.widthMeters = 1e200
        vent.heightMeters = 1e200
        XCTAssertEqual(AirflowPathwaySeeds.pathwayCount(for: vent), AirflowConstants.pathwaysPerVentMaximum)
    }

    // MARK: - Review 1 of task 143

    /// A wall from `a` to `b` seen from above (x, z), `height` tall.
    private func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>, height: Float = 3) throws -> RoomSurface {
        let along = b - a
        let middle = (a + b) / 2
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, height / 2, middle.y), width: simd_length(along), height: height, yaw: atan2(-along.y, along.x))
    }

    private func returnCheck(_ extra: [RoomSurface], vent: HVACAnnotation, spot: SIMD3<Float>) throws -> PlacementPrincipleCheck {
        try check(standSpot(spot), in: try room(try AirflowTestRooms.standardRoom(extraSurfaces: extra), hvac: [vent]), .towardReturn)
    }

    private let southReturn = SIMD3<Float>(-2, 2.2, -2.99)

    /// Review 1, I1: a doorway, an opening or an open window in a wall lets the air through. RoomPlan's wall runs across
    /// it, so the wall alone was solid and the spot beyond read closed off.
    func testTheWayGoesThroughAnOpeningOrADoorInAWall() throws {
        let fullWall = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 8, height: 3, yaw: 0)
        let spot = SIMD3<Float>(-2, 1.2, 1.5)
        let vent = try AirflowTestRooms.vent(.returnAir, at: southReturn, surfaceNormal: SIMD3(0, 0, 1))
        let straight = Double(simd_distance(spot, southReturn))
        let throughs: [(String, RoomSurface)] = [
            ("opening", try AirflowTestRooms.verticalSurface(.opening, center: SIMD3(-2, 1.0, 0), width: 1.2, height: 2.0, yaw: 0)),
            ("open door", try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0.03), width: 0.9, height: 2.0, yaw: 0, doorIsOpen: true)),
            ("closed door", try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0), width: 0.9, height: 2.0, yaw: 0, doorIsOpen: false)),
            ("open window", try AirflowTestRooms.verticalSurface(.window, center: SIMD3(-2, 1.4, 0), width: 1.0, height: 1.0, yaw: 0, doorIsOpen: true)),
        ]
        for (name, through) in throughs {
            let result = try returnCheck([fullWall, through], vent: vent, spot: spot)
            XCTAssertEqual(try XCTUnwrap(result.measuredMeters, "\(name): \(result.sentence)"), straight, accuracy: 0.01, name)
            XCTAssertFalse(result.sentence.contains("around") || result.sentence.contains("other side"), "\(name): \(result.sentence)")
        }
        // Off to the side of the opening the way goes through it.
        let opening = throughs[0].1
        let aside = try returnCheck([fullWall, opening], vent: vent, spot: SIMD3(2, 1.2, 1.5))
        XCTAssertGreaterThan(try XCTUnwrap(aside.measuredMeters), Double(simd_distance(SIMD3(2, 1.2, 1.5), southReturn)), aside.sentence)
        XCTAssertTrue(aside.sentence.contains("around a wall"), aside.sentence)
        // A closed window is no way through.
        let window = try AirflowTestRooms.verticalSurface(.window, center: SIMD3(-2, 1.4, 0), width: 1.0, height: 1.0, yaw: 0, doorIsOpen: false)
        XCTAssertTrue(try returnCheck([fullWall, window], vent: vent, spot: spot).sentence.contains("other side of a wall"))
    }

    /// Review 1, I2: a vent saved a little behind its own wall (a grille set into it, a visit lined up a few cm off) is
    /// still in the room: its wall doesn't cut it off.
    func testAVentSavedJustBehindItsWallStillReachesTheRoom() throws {
        let spot = SIMD3<Float>(-2, 1.2, 1.5)
        for behind: Float in [0.12, 0.25] {
            let position = SIMD3<Float>(-2, 2.2, -3 - behind)
            let result = try returnCheck([], vent: try AirflowTestRooms.vent(.returnAir, at: position, surfaceNormal: SIMD3(0, 0, 1)), spot: spot)
            XCTAssertEqual(try XCTUnwrap(result.measuredMeters, result.sentence), Double(simd_distance(spot, position)), accuracy: 0.01, "\(behind) m behind")
            XCTAssertFalse(result.sentence.contains("around") || result.sentence.contains("other side"), result.sentence)
        }
        // Behind the partial partition it still goes round its end.
        let partition = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(-1.5, 1.5, 0), width: 5, height: 3, yaw: 0)
        let round = try returnCheck([partition], vent: try AirflowTestRooms.vent(.returnAir, at: SIMD3(-2, 2.2, -3.12), surfaceNormal: SIMD3(0, 0, 1)), spot: SIMD3(-2, 1.2, 1))
        XCTAssertTrue(round.sentence.contains("around a wall"), round.sentence)
    }

    /// Review 1, M1: a half wall (a kitchen bar wall, a stair wall) leaves the air free above it.
    func testALowWallDoesNotBlockTheWay() throws {
        let spot = SIMD3<Float>(-2, 1.2, 1.5)
        let low = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(-1.5, 0.5, 0), width: 5, height: 1.0, yaw: 0)
        let result = try returnCheck([low], vent: try AirflowTestRooms.vent(.returnAir, at: southReturn, surfaceNormal: SIMD3(0, 0, 1)), spot: spot)
        XCTAssertEqual(try XCTUnwrap(result.measuredMeters), Double(simd_distance(spot, southReturn)), accuracy: 0.01, result.sentence)
    }

    /// Review 1, M3: a vent on one face of a free-standing partition doesn't reach straight through it.
    func testAVentOnAPartitionGoesRoundItToTheOtherSide() throws {
        let partition = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 3, height: 3, yaw: 0)
        let position = SIMD3<Float>(0, 2.2, -0.02)
        let vent = try AirflowTestRooms.vent(.returnAir, at: position, surfaceNormal: SIMD3(0, 0, -1))
        let behind = try returnCheck([partition], vent: vent, spot: SIMD3(0, 1.2, 1))
        XCTAssertTrue(behind.sentence.contains("around a wall"), behind.sentence)
        XCTAssertGreaterThan(try XCTUnwrap(behind.measuredMeters), 3)
        // On its own face: straight.
        let front = try returnCheck([partition], vent: vent, spot: SIMD3(0, 1.2, -1.5))
        XCTAssertEqual(try XCTUnwrap(front.measuredMeters), Double(simd_distance(SIMD3(0, 1.2, -1.5), position)), accuracy: 0.01, front.sentence)
    }

    /// Review 1, M8: the facts for the on-device model measure a vent behind a wall the same way round.
    func testTheFactsMeasureTheWayRoundAWallToo() throws {
        let partition = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(-1.5, 1.5, 0), width: 5, height: 3, yaw: 0)
        let vent = try AirflowTestRooms.vent(.returnAir, at: southReturn, surfaceNormal: SIMD3(0, 0, 1))
        let facts = PlacementTestRooms.facts(try AirflowTestRooms.standardRoom(extraSurfaces: [partition]), RoomAnnotations(roomID: roomID, hvac: [vent]))
        let behind = facts.candidates.filter { $0.position.z > 0.3 && $0.position.x < 0 }
        XCTAssertFalse(behind.isEmpty)
        for candidate in behind {
            let meters = try XCTUnwrap(candidate.vents.first?.meters)
            XCTAssertGreaterThan(meters, Double(simd_distance(candidate.position.simd, southReturn)) + 0.5, candidate.id)
        }
    }

    /// Review 1, M4: the way round costs at most one straight test and a few tries round per vent and spot, even in a
    /// room of 64 walls (15 pillars), so a search done again for every spot fails here.
    func testTheWayRoundStaysCheapInARoomOfManyWalls() throws {
        var surfaces = try [
            wall(SIMD2(-20, -15), SIMD2(20, -15)), wall(SIMD2(20, -15), SIMD2(20, 15)),
            wall(SIMD2(20, 15), SIMD2(-20, 15)), wall(SIMD2(-20, 15), SIMD2(-20, -15)),
        ]
        for i in 0..<5 {
            for j in 0..<3 {
                let c = SIMD2<Float>(-16 + Float(i) * 8, -8 + Float(j) * 8)
                let h: Float = 0.25
                surfaces += try [
                    wall(c + SIMD2(-h, -h), c + SIMD2(h, -h)), wall(c + SIMD2(h, -h), c + SIMD2(h, h)),
                    wall(c + SIMD2(h, h), c + SIMD2(-h, h)), wall(c + SIMD2(-h, h), c + SIMD2(-h, -h)),
                ]
            }
        }
        XCTAssertEqual(surfaces.count, 64)
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: date)
        let hvac = try [
            AirflowTestRooms.vent(.supply, at: SIMD3(-12, 2.9, -12), pattern: .fourWay), AirflowTestRooms.vent(.supply, at: SIMD3(12, 2.9, 12), pattern: .fourWay),
            AirflowTestRooms.vent(.returnAir, at: SIMD3(-19.9, 2.9, 0)), AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 2.9, 14.9)),
        ]
        var work = PlacementGuidanceMeasure.Work()
        _ = PlacementGuidanceAdvisor.evaluate(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
            samplerKind: "Apollo", standHeightRange: nil, guidance: g, now: date, work: &work
        )
        print("task 143 review 1, M4: \(work.spots) spots, \(work.airWayTests) wall crossings tried")
        XCTAssertGreaterThan(work.spots, 1000)
        // Per vent and spot: one straight test of the 64 walls, and on average fewer than 8 tries round.
        XCTAssertLessThan(work.airWayTests, work.spots * hvac.count * 64 * 9)
    }

    /// Review 2 of task 143, M2: a door in an outer wall leads out of the room, so the way never leaves through one
    /// door and comes back through another. An L-shaped room with a door in each wall at its inner corner measures as
    /// the same room without them.
    func testTheWayNeverLeavesTheRoomThroughAnOuterDoor() throws {
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 3), SIMD2(3, 3), SIMD2(3, 6), SIMD2(0, 6)]
        let walls = try corners.indices.map { try wall(corners[$0], corners[($0 + 1) % corners.count]) }
        func door(_ a: SIMD2<Float>, _ b: SIMD2<Float>, open: Bool) throws -> RoomSurface {
            let shape = try wall(a, b, height: 2.0)
            return RoomSurface(kind: .door, transform: shape.transform, dimensions: shape.dimensions, doorIsOpen: open)
        }
        let vent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(5.99, 2.2, 2.5), surfaceNormal: SIMD3(-1, 0, 0))
        let spot = SIMD3<Float>(1.0, 1.2, 5.5)
        func measured(_ extra: [RoomSurface]) throws -> PlacementPrincipleCheck {
            let geometry = RoomGeometry(source: .fixture, surfaces: walls + extra, capturedAt: date)
            return try check(standSpot(spot), in: try room(geometry, hvac: [vent]), .towardReturn)
        }
        let plain = try XCTUnwrap(try measured([]).measuredMeters)
        for open in [true, false] {
            let doors = try measured([door(SIMD2(3.2, 3), SIMD2(4.1, 3), open: open), door(SIMD2(3, 3.2), SIMD2(3, 4.1), open: open)])
            XCTAssertEqual(try XCTUnwrap(doors.measuredMeters, doors.sentence), plain, accuracy: 0.01, "doors open: \(open): \(doors.sentence)")
        }
    }
}
