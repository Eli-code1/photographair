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

    func testAVentSavedWithAnEndlessSizeGetsTheMostPathways() throws {
        var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.9, 0), pattern: .fourWay)
        vent.widthMeters = 1e200
        vent.heightMeters = 1e200
        XCTAssertEqual(AirflowPathwaySeeds.pathwayCount(for: vent), AirflowConstants.pathwaysPerVentMaximum)
    }
}
