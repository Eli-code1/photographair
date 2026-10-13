import XCTest
import simd
@testable import IndoorAirMapperCore

/// What must agree for "aligned", and what an older result is worth today.
///
/// From the field, room "Porch (rescan)": verdict "aligned" with 9 of 34 wall samples agreeing
/// and a median distance of 0.997 m. A median of one meter between what the camera sees and
/// the room model cannot be aligned. The rule "at least 10 percent and at least 5" let it pass.
final class ScanAlignmentMajorityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func classroom(withFurniture: Bool = false) -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        if !withFurniture { geometry.objects = [] }
        // Since task 43 samples that meet a wall in a door or a window are left out. The
        // shares below are of the walls, so the room has neither.
        geometry.surfaces.removeAll { $0.kind == .door || $0.kind == .window }
        return geometry
    }

    private func walls(_ geometry: RoomGeometry) -> [RoomSurface] {
        geometry.surfaces.filter { $0.kind == .wall }
    }

    /// Points on walls with normals into the room, spread along the whole wall.
    private func onWalls(_ geometry: RoomGeometry, _ chosen: [RoomSurface]? = nil, perWall: Int = 40) -> [ScanAlignmentSample] {
        (chosen ?? walls(geometry)).flatMap { surface -> [ScanAlignmentSample] in
            (0..<perWall).map { index -> ScanAlignmentSample in
                let along = (Float(index % 20) + 0.5) / 20 - 0.5
                let upward = index < perWall / 2 ? Float(-0.15) : Float(0.15)
                let world = surface.transform.simdMatrix * SIMD4<Float>(along * surface.dimensions.x * 0.95, upward * surface.dimensions.y, 0, 1)
                let position = SIMD3<Float>(world.x, world.y, world.z)
                var normal = surface.worldNormal
                if simd_dot(normal, viewpoint - position) < 0 { normal = -normal }
                return ScanAlignmentSample(position: position, normal: normal, source: .depth, viewpoint: viewpoint)
            }
        }
    }

    private func onFloor(_ geometry: RoomGeometry, count: Int = 20) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let angle = Float(index) / Float(count) * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(cos(angle) * 1.2, geometry.floorY ?? 0, sin(angle) * 1.2), normal: up, source: .depth, viewpoint: viewpoint)
        }
    }

    private func moved(_ samples: [ScanAlignmentSample], turnedDegrees: Float = 0, about pivot: SIMD3<Float> = .zero, by shift: SIMD3<Float> = .zero) -> [ScanAlignmentSample] {
        let rotation = simd_quatf(angle: turnedDegrees * .pi / 180, axis: up)
        return samples.map {
            ScanAlignmentSample(
                position: rotation.act($0.position - pivot) + pivot + shift,
                normal: $0.normal.map { rotation.act($0) }, source: $0.source,
                viewpoint: $0.viewpoint.map { rotation.act($0 - pivot) + pivot + shift }
            )
        }
    }

    /// In the middle of the room, far from every wall, facing like the given wall.
    private func clutter(facingLike wall: RoomSurface, count: Int, _ geometry: RoomGeometry) -> [ScanAlignmentSample] {
        var normal = wall.worldNormal
        if simd_dot(normal, viewpoint - wall.transform.position) < 0 { normal = -normal }
        return (0..<count).map { _ in
            ScanAlignmentSample(position: SIMD3(0.2, 1.4, 0.1), normal: normal, source: .depth, viewpoint: viewpoint)
        }
    }

    // MARK: - The numbers from the field

    func testTheResultOfThePorchWouldNotPassToday() throws {
        // As the file of the older build has it: no floor, no directions, no sources.
        let json = Data(#"{"sampleCount":34,"agreeingCount":9,"ignoredSampleCount":0,"medianDistanceMeters":0.997,"verdict":"aligned"}"#.utf8)
        let stored = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)

        XCTAssertFalse(ScanAlignmentCheck.passesTodaysRule(stored))
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: stored), .suspect)
    }

    func testSamplesLikeThoseOfThePorchAreSuspectToday() {
        // 9 of 34 on their walls, the rest a meter off.
        let model = classroom()
        let all = walls(model)
        let onTheirWalls = onWalls(model, [all[0]], perWall: 5) + onWalls(model, [all[2]], perWall: 4)
        let off = moved(onWalls(model, [all[0]], perWall: 13) + onWalls(model, [all[2]], perWall: 12), by: SIMD3(1, 0, 1))

        let result = ScanAlignmentCheck.evaluate(samples: onTheirWalls + off + onFloor(model), geometry: model)

        XCTAssertEqual(result.sampleCount, 34)
        XCTAssertEqual(result.agreeingCount, 9)
        XCTAssertGreaterThan(result.medianDistanceMeters ?? 0, 0.9)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
    }

    // MARK: - A clear majority, for every direction of walls

    func testMoreThanHalfOfEveryDirectionMustLieOnItsWalls() {
        let model = classroom()
        let all = walls(model)
        let across = all.first { abs(simd_dot($0.worldNormal, all[0].worldNormal)) < 0.5 } ?? all[2]
        func verdict(onWall: Int, off: Int) -> ScanAlignmentVerdict {
            let samples = onWalls(model, [all[0]], perWall: onWall) + clutter(facingLike: all[0], count: off, model)
                + onWalls(model, [across], perWall: 40) + onFloor(model)
            return ScanAlignmentCheck.evaluate(samples: samples, geometry: model).verdict
        }
        XCTAssertEqual(verdict(onWall: 40, off: 0), .aligned)
        XCTAssertEqual(verdict(onWall: 30, off: 10), .aligned)
        XCTAssertEqual(verdict(onWall: 22, off: 18), .aligned)
        XCTAssertEqual(verdict(onWall: 18, off: 22), .suspect)
        // What passed the older rule: a quarter.
        XCTAssertEqual(verdict(onWall: 10, off: 30), .suspect)
    }

    func testAMedianDistanceOver15CentimetersIsNeverAligned() {
        XCTAssertEqual(ScanAlignmentConstants.largestMedianDistanceMeters, 0.15)
        XCTAssertEqual(ScanAlignmentConstants.minimumAgreeingFractionPerDirection, 0.5)
        XCTAssertFalse(ScanAlignmentCheck.wallsPass(comparedCount: 100, agreeingCount: 60, medianDistanceMeters: 0.16))
        XCTAssertTrue(ScanAlignmentCheck.wallsPass(comparedCount: 100, agreeingCount: 60, medianDistanceMeters: 0.15))
        XCTAssertFalse(ScanAlignmentCheck.wallsPass(comparedCount: 100, agreeingCount: 49, medianDistanceMeters: 0.05))
        XCTAssertFalse(ScanAlignmentCheck.wallsPass(comparedCount: 100, agreeingCount: 60, medianDistanceMeters: nil))
        XCTAssertFalse(ScanAlignmentCheck.wallsPass(comparedCount: 6, agreeingCount: 4, medianDistanceMeters: 0.01), "fewer than 5 agree")
    }

    // MARK: - Turns

    func testTurnsAboutTheCameraAreSuspect() {
        let model = classroom()
        let seen = onWalls(model) + onFloor(model)
        for degrees: Float in [5, 10, 20, -10, 45, 78] {
            let result = ScanAlignmentCheck.evaluate(samples: moved(seen, turnedDegrees: degrees, about: viewpoint), geometry: model)
            XCTAssertEqual(result.verdict, .suspect, "\(degrees) degrees")
        }
    }

    func testAFrameInPlaceIsAligned() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: onWalls(model) + onFloor(model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.wallDirectionCount, 2)
    }

    // MARK: - Normals with their sign

    func testAShiftByTheDistanceBetweenTwoOppositeWallsIsSuspect() {
        // The room is 6 m long. Shifted by 6 m, the samples of the north wall lie on the plane of
        // the south wall. But they face the way the north wall faces, into the room from the
        // north, and the south wall faces the other way.
        let model = classroom()
        let all = walls(model)
        let north = all.filter { $0.transform.position.z > 1 }
        let sides = all.filter { abs($0.transform.position.x) > 1 }
        XCTAssertEqual(north.count, 1)
        let shiftedNorth = moved(onWalls(model, north), by: SIMD3(0, 0, -6))
        // The side walls are long enough for their samples to stay on them.
        let samples = shiftedNorth + onWalls(model, sides) + onFloor(model)

        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)

        XCTAssertEqual(result.verdict, .suspect)
    }

    func testAWallWithTheRoomOnBothSidesCountsForBothSides() throws {
        // A wall that stands inside the room. The floor lies on both sides of it.
        var model = classroom()
        var matrix = simd_float4x4(simd_quatf(angle: .pi / 2, axis: up))
        matrix.columns.3 = SIMD4(1, 1.5, 0, 1)
        let inner = RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 2, y: 3, z: 0))
        model.surfaces.append(inner)
        let planes = RoomModelPlanes.walls(of: model)
        XCTAssertEqual(planes.filter { !$0.facesOneWay }.count, 1)
        XCTAssertEqual(planes.filter(\.facesOneWay).count, planes.count - 1)
    }

    func testTheInsideOfAWallIsWhereTheFloorIs() {
        let model = classroom()
        for plane in RoomModelPlanes.walls(of: model) where plane.facesOneWay {
            // Every wall of the classroom faces its middle.
            XCTAssertGreaterThan(simd_dot(plane.normal, -SIMD3(plane.center.x, 0, plane.center.z)), 0)
        }
    }

    // MARK: - Two directions that are not parallel

    func testTwoDirectionsThatAreNearlyParallelAreNotEnough() throws {
        var model = classroom()
        let all = walls(model)
        let south = all.filter { $0.transform.position.z < -1 }
        // A wall 20 degrees off the south wall.
        var matrix = simd_float4x4(simd_quatf(angle: 20 * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(-2, 1.5, -2.5, 1)
        let slanted = RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 2, y: 3, z: 0))
        model.surfaces.append(slanted)

        let result = ScanAlignmentCheck.evaluate(samples: onWalls(model, south + [slanted]) + onFloor(model), geometry: model)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewWallDirections)
        XCTAssertEqual(ScanAlignmentConstants.minimumAngleBetweenDirectionsDegrees, 45)
    }

    // MARK: - Furniture of the room model

    func testSamplesOnFurnitureOfTheRoomModelCountNeitherForNorAgainst() {
        let model = classroom(withFurniture: true)
        let storage = model.objects.first { $0.category == "storage" } ?? model.objects[0]
        let sides = RoomModelPlanes.furnitureSides(of: RoomGeometry(source: .roomPlan, objects: [storage], capturedAt: now))
        XCTAssertEqual(sides.count, 4)
        // Many samples on the sides of the cabinet, as the camera would see them.
        let onCabinet = sides.flatMap { side in
            (0..<30).map { index -> ScanAlignmentSample in
                let along = (Float(index) / 30 - 0.5) * side.halfWidth * 1.8
                return ScanAlignmentSample(position: side.center + side.along * along, normal: side.normal, source: .depth, viewpoint: viewpoint)
            }
        }
        let seen = onWalls(model) + onFloor(model)

        let without = ScanAlignmentCheck.evaluate(samples: seen, geometry: model)
        let with = ScanAlignmentCheck.evaluate(samples: seen + onCabinet, geometry: model)

        XCTAssertEqual(with.verdict, .aligned)
        XCTAssertEqual(with.sampleCount, without.sampleCount, "they are not compared with the walls")
        XCTAssertEqual(with.agreeingCount, without.agreeingCount)
        XCTAssertEqual(with.furnitureSampleCount, onCabinet.count)
    }

    // MARK: - What the check cannot see (stated, not hidden)

    func testAHalfTurnAboutTheMiddleOfARectangularRoomPasses() {
        // The room lies on itself, with every wall facing the right way. Walls cannot show it.
        let model = classroom()
        let turned = moved(onWalls(model) + onFloor(model), turnedDegrees: 180)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: turned, geometry: model).verdict, .aligned)
    }

    func testAShiftUnderTheTolerancePasses() {
        let model = classroom()
        let shifted = moved(onWalls(model) + onFloor(model), by: SIMD3(0.08, 0.04, 0.08))
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: shifted, geometry: model).verdict, .aligned)
    }

    func testASmallTurnPasses() {
        // 2 degrees about the camera move a point 4 m to the side by 14 cm, and the points
        // nearer to the middle of each wall by less. More than half stay within 10 cm.
        let model = classroom()
        let turned = moved(onWalls(model) + onFloor(model), turnedDegrees: 2, about: viewpoint)
        XCTAssertEqual(ScanAlignmentCheck.evaluate(samples: turned, geometry: model).verdict, .aligned)
    }

    // MARK: - An older result

    private func document(_ result: ScanAlignmentResult, override: Bool = false) -> ScanAlignmentDocument {
        var document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result)
        document.userOverride = override
        return document
    }

    private func porch() -> ScanAlignmentResult {
        ScanAlignmentResult(sampleCount: 34, agreeingCount: 9, ignoredSampleCount: 0, medianDistanceMeters: 0.997, verdict: .aligned)
    }

    private func checkedToday() -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 160, agreeingCount: 120, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: .aligned,
            floorSampleCount: 40, floorOffsetMeters: 0.01, reason: nil, wallDirectionCount: 2, depthSampleCount: 200,
            ruleVersion: ScanAlignmentConstants.ruleVersion
        )
    }

    func testAScanThatWasCheckedWithAnOlderRuleAsksForThePositionCheckFirst() {
        XCTAssertTrue(ScanRules.needsPositionCheckBeforePlacing(document(porch()), positionWasConfirmedInThisSession: false))
        XCTAssertEqual(
            ScanRules.olderCheckNote,
            "This scan was checked by an older version of the app, so check the position before placing anything."
        )
    }

    func testOnceThePositionWasConfirmedNothingMoreIsAsked() {
        XCTAssertFalse(ScanRules.needsPositionCheckBeforePlacing(document(porch()), positionWasConfirmedInThisSession: true))
    }

    func testAScanThatPassesTodaysRuleAsksForNothing() {
        XCTAssertTrue(ScanAlignmentCheck.passesTodaysRule(checkedToday()))
        XCTAssertFalse(ScanRules.needsPositionCheckBeforePlacing(document(checkedToday()), positionWasConfirmedInThisSession: false))
    }

    func testAVerdictIsNeverUpgradedByANewRule() {
        var suspect = checkedToday()
        suspect.verdict = .suspect
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: suspect), .suspect)
        var unknown = checkedToday()
        unknown.verdict = .insufficientData
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: unknown), .insufficientData)
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: checkedToday()), .aligned)
    }

    func testAnAlignedResultWithGoodNumbersButAnOlderRuleIsNotTrustedEither() {
        // 72 percent and 4 cm, but measured with raycasts and without the floor.
        let older = ScanAlignmentResult(sampleCount: 167, agreeingCount: 121, ignoredSampleCount: 0, medianDistanceMeters: 0.042, verdict: .aligned)
        XCTAssertFalse(ScanAlignmentCheck.passesTodaysRule(older))
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: older), .insufficientData)
        XCTAssertTrue(ScanRules.needsPositionCheckBeforePlacing(document(older), positionWasConfirmedInThisSession: false))
    }

    func testTheStoredFileIsNotChangedByTheNewRule() throws {
        // The downgrade is decided when the room is opened. What the scan found stays on record.
        let data = try JSONEncoder().encode(document(porch()))
        let read = try JSONDecoder().decode(ScanAlignmentDocument.self, from: data)
        XCTAssertEqual(read.result.verdict, .aligned)
        XCTAssertEqual(read.result.ruleVersion, 1)
    }

    func testNewResultsCarryTheVersionOfTheRule() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: onWalls(model) + onFloor(model), geometry: model)
        XCTAssertEqual(result.ruleVersion, ScanAlignmentConstants.ruleVersion)
        XCTAssertEqual(ScanAlignmentConstants.ruleVersion, 2)
    }
}

extension ScanAlignmentMajorityTests {
    func testAskingForThePositionCheckMakesAHeldFrameUnverified() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 20.1 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .held)

        _ = machine.handle(.positionCheckRequired, at: 30)

        XCTAssertEqual(machine.state, .unverified)
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: machine.state, isSessionRunning: true, isBlocked: false))
        _ = machine.handle(.physicalVerification(passed: true), at: 35)
        XCTAssertEqual(machine.state, .held)
    }

    func testAskingForThePositionCheckDoesNotBringALostFrameBack() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: false), at: 20)
        XCTAssertEqual(machine.state, .lost)
        _ = machine.handle(.positionCheckRequired, at: 30)
        XCTAssertEqual(machine.state, .lost)
    }

    func testWhatIsSeenDuringACaptureCountsDirectionsThatAreNotParallel() {
        let slanted = SIMD3<Float>(cos(20 * .pi / 180), 0, sin(20 * .pi / 180))
        let nearlyParallel = (0..<10).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0)) }
            + (0..<10).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: slanted) }
        XCTAssertEqual(ScanCoverage.of(nearlyParallel).wallDirectionCount, 1)
        let across = (0..<10).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0)) }
            + (0..<10).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(0, 0, 1)) }
        XCTAssertEqual(ScanCoverage.of(across).wallDirectionCount, 2)
    }
}
