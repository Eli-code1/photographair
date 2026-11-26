import XCTest
import simd
@testable import IndoorAirMapperCore

/// Made-up rooms for the come back's correction and the two corners (task 110). Walls stand on a
/// floor at height 0, 3 m tall.
enum MadeUpRooms {
    static let now = Date(timeIntervalSince1970: 1_790_000_000)
    static let up = SIMD3<Float>(0, 1, 0)

    /// A wall from `a` to `b` on the floor plan (x, z), facing to the left of the way from a to b.
    static func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>, kind: SurfaceKind = .wall) -> RoomSurface {
        let along = b - a
        let width = simd_length(along)
        // A surface's local x runs along its width and its local z is its normal.
        let normal = simd_normalize(SIMD2(-along.y, along.x))
        let x = SIMD3<Float>(along.x / width, 0, along.y / width)
        let z = SIMD3<Float>(normal.x, 0, normal.y)
        let y = simd_cross(z, x)
        let middle = (a + b) / 2
        let matrix = simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(middle.x, 1.5, middle.y, 1)))
        return RoomSurface(kind: kind, transform: try! SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: 3, z: 0))
    }

    static func floor(center: SIMD2<Float>, width: Float, length: Float) -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        matrix.columns.3 = SIMD4(center.x, 0, center.y, 1)
        return RoomSurface(kind: .floor, transform: try! SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: length, z: 0))
    }

    /// The walls of a polygon given counterclockwise on the floor plan seen from above, so that
    /// every wall faces into the room.
    static func room(_ points: [SIMD2<Float>], floorCenter: SIMD2<Float>, floorSize: SIMD2<Float>, objects: [RoomObject] = []) -> RoomGeometry {
        var surfaces = points.indices.map { wall(points[$0], points[($0 + 1) % points.count]) }
        surfaces.append(floor(center: floorCenter, width: floorSize.x, length: floorSize.y))
        return RoomGeometry(source: .roomPlan, surfaces: surfaces, objects: objects, capturedAt: now)
    }

    static func rectangle(width: Float = 5, depth: Float = 3.5, objects: [RoomObject] = []) -> RoomGeometry {
        room([SIMD2(0, 0), SIMD2(0, depth), SIMD2(width, depth), SIMD2(width, 0)].reversed(),
             floorCenter: SIMD2(width / 2, depth / 2), floorSize: SIMD2(width, depth), objects: objects)
    }

    static func cabinet(at center: SIMD2<Float>, size: SIMD3<Float> = SIMD3(1.2, 1.8, 0.5)) -> RoomObject {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(center.x, size.y / 2, center.y, 1)
        return RoomObject(category: "storage", transform: try! SpatialTransform(validating: matrix), dimensions: CodableVector3(x: size.x, y: size.y, z: size.z))
    }

    /// Depth samples on every wall and on the sides of the furniture of `geometry`, and on the floor,
    /// normals pointing into the room, in the numbers of the scan.
    static func samples(of geometry: RoomGeometry, perWall: Int = 40, floorCount: Int = 40) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        for surface in geometry.surfaces where surface.kind == .wall {
            let matrix = surface.transform.simdMatrix
            for index in 0..<perWall {
                let along = (Float(index % 10) + 0.5) / 10 - 0.5
                let upward = (Float(index / 10) + 0.5) / Float(max(perWall / 10, 1)) - 0.5
                let world = matrix * SIMD4<Float>(along * surface.dimensions.x * 0.9, upward * surface.dimensions.y * 0.6, 0, 1)
                samples.append(ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: surface.worldNormal, source: .depth))
            }
        }
        for plane in RoomModelPlanes.furnitureSides(of: geometry) {
            for index in 0..<20 {
                let along = (Float(index % 5) + 0.5) / 5 - 0.5
                let height = plane.lowest + (Float(index / 5) + 0.5) / 4 * (plane.highest - plane.lowest)
                var position = plane.center + plane.along * along * plane.halfWidth * 1.8
                position.y = height
                samples.append(ScanAlignmentSample(position: position, normal: plane.normal, source: .depth))
            }
        }
        let floor = geometry.surfaces.first { $0.kind == .floor }
        let middle = floor.map { SIMD3($0.transform.simdMatrix.columns.3.x, 0, $0.transform.simdMatrix.columns.3.z) } ?? .zero
        for index in 0..<floorCount {
            let angle = Float(index) / Float(max(floorCount, 1)) * 2 * .pi
            samples.append(ScanAlignmentSample(position: middle + SIMD3(cos(angle) * 1.2, 0, sin(angle) * 1.2), normal: up, source: .depth))
        }
        return samples
    }

    /// What the session reports when its numbers are `session = turn(scan) + shift`.
    static func inTheSession(_ samples: [ScanAlignmentSample], turnedDegrees: Float, shift: SIMD3<Float>) -> [ScanAlignmentSample] {
        let rotation = simd_quatf(angle: turnedDegrees * .pi / 180, axis: up)
        return samples.map {
            ScanAlignmentSample(position: rotation.act($0.position) + shift, normal: $0.normal.map { rotation.act($0) }, source: $0.source)
        }
    }

    static func inTheSession(_ point: SIMD3<Float>, turnedDegrees: Float, shift: SIMD3<Float>) -> SIMD3<Float> {
        simd_quatf(angle: turnedDegrees * .pi / 180, axis: up).act(point) + shift
    }

    static func apply(_ correction: FrameCorrection, to point: SIMD3<Float>) -> SIMD3<Float> {
        let moved = correction.transform * SIMD4(point, 1)
        return SIMD3(moved.x, moved.y, moved.z)
    }
}

/// Task 110: the come back slides what the depth sensor sees onto the saved room, within tight limits.
final class ComeBackCorrectionTests: XCTestCase {
    private let stamp = FrameStamp(scanGeneration: 4, verificationEpoch: 1, disturbance: 0)

    private func estimate(turned: Float, shift: SIMD3<Float>) -> (FrameCorrectionEstimate, [ScanAlignmentSample]) {
        let room = MadeUpRooms.rectangle()
        let truth = MadeUpRooms.samples(of: room)
        let live = MadeUpRooms.inTheSession(truth, turnedDegrees: turned, shift: shift)
        return (FrameCorrectionEstimator.estimate(samples: live, geometry: room), live)
    }

    func testASmallOffsetIsCorrected() throws {
        let (found, _) = estimate(turned: 1.5, shift: SIMD3(0.06, -0.03, 0.04))
        let decision = ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: true, correctionsSoFar: 0)
        let correction = try XCTUnwrap(decision.correction)
        XCTAssertEqual(correction.yawDegrees, -1.5, accuracy: 0.2)
        // A corner of the room, seen in the session, goes back to where the scan has it.
        let corner = SIMD3<Float>(5, 0, 3.5)
        let seen = MadeUpRooms.inTheSession(corner, turnedDegrees: 1.5, shift: SIMD3(0.06, -0.03, 0.04))
        XCTAssertLessThan(simd_distance(MadeUpRooms.apply(correction, to: seen), corner), 0.02)
        XCTAssertTrue(ComeBackCorrection.recordLine(decision, settleSamples: 400).hasPrefix("come back correction: applied shift="))
    }

    func testMoreThan30CentimetersIsNotCorrected() {
        let (found, _) = estimate(turned: 0, shift: SIMD3(0.36, 0, 0.1))
        guard case .correction = found else { return XCTFail("the estimate itself goes to 75 cm") }
        let decision = ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: true, correctionsSoFar: 0)
        guard case .none(.outsideTheLimits, let detail) = decision else { return XCTFail("\(decision)") }
        XCTAssertTrue(detail.contains("shift=0.37"), detail)
    }

    func testMoreThan5DegreesIsNotCorrected() {
        let (found, _) = estimate(turned: 7, shift: .zero)
        let decision = ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: true, correctionsSoFar: 0)
        guard case .none(.outsideTheLimits, _) = decision else { return XCTFail("\(decision)") }
    }

    func testTheLimits() {
        XCTAssertEqual(ComeBackCorrection.largestShiftMeters, 0.30)
        XCTAssertEqual(ComeBackCorrection.largestTurnDegrees, 5)
    }

    func testOnlyAComeBackIsCorrectedAndOnlyOnce() {
        let (found, _) = estimate(turned: 1, shift: SIMD3(0.05, 0, 0))
        XCTAssertEqual(ComeBackCorrection.decision(estimate: found, isComeBack: false, isEnabled: true, correctionsSoFar: 0), .none(.notAComeBack, detail: ""))
        XCTAssertEqual(ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: false, correctionsSoFar: 0), .none(.switchedOff, detail: ""))
        XCTAssertEqual(ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: true, correctionsSoFar: 1), .none(.alreadyCorrected, detail: ""))
    }

    func testARoomInPlaceNeedsNothing() {
        let (found, _) = estimate(turned: 0, shift: SIMD3(0.005, 0, 0))
        XCTAssertEqual(ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: true, correctionsSoFar: 0), .none(.notNeeded, detail: ""))
    }

    func testTheSwitchIsOnForComeBacksAndOnlyADebugBuildCanSwitchItOff() {
        XCTAssertTrue(FrameCorrectionFeature.isEnabledForComeBacks(arguments: ["IndoorAirMapper"], isDebugBuild: false))
        XCTAssertTrue(FrameCorrectionFeature.isEnabledForComeBacks(arguments: ["IndoorAirMapper", "-noComeBackCorrection"], isDebugBuild: false))
        XCTAssertFalse(FrameCorrectionFeature.isEnabledForComeBacks(arguments: ["IndoorAirMapper", "-noComeBackCorrection"], isDebugBuild: true))
        XCTAssertFalse(FrameCorrectionFeature.isOnByDefault, "the correction after a failed check stays off")
    }

    // MARK: - The samples of the settle

    private func batch(_ count: Int, looking degrees: Float = 0) -> DepthSampleBatch {
        DepthSampleBatch(status: .sampled, samples: Array(repeating: ScanAlignmentSample(position: .zero, normal: SIMD3(1, 0, 0), source: .depth), count: count),
                         cameraForward: SIMD3(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180)))
    }

    func testTheSettleKeepsItsSamplesWhileThePoseStaysSteady() {
        var settle = SettleSamples()
        settle.add(batch(30), stamp: stamp, steadySince: 10)
        settle.add(batch(30, looking: 40), stamp: stamp, steadySince: 10)
        XCTAssertEqual(settle.samples(for: stamp, steadySince: 10).count, 60)
        XCTAssertEqual(settle.views.count, 2)
    }

    func testANewSteadyStartOrAChangeOfTheFrameDropsTheSamples() {
        var settle = SettleSamples()
        settle.add(batch(30), stamp: stamp, steadySince: 10)
        XCTAssertEqual(settle.samples(for: stamp, steadySince: 11).count, 0, "the origin moved meanwhile")
        settle.add(batch(20), stamp: stamp, steadySince: 11)
        XCTAssertEqual(settle.samples(for: stamp, steadySince: 11).count, 20)
        let changed = FrameStamp(scanGeneration: 4, verificationEpoch: 1, disturbance: 1)
        XCTAssertEqual(settle.samples(for: changed, steadySince: 11).count, 0)
        settle.add(batch(20), stamp: stamp, steadySince: nil)
        XCTAssertEqual(settle.samples.count, 0, "tracking not normal")
    }

    // MARK: - The true floor shift

    func testACorrectedFrameIsNotShiftedOnTop() {
        let passed = ScanAlignmentResult(
            sampleCount: 300, agreeingCount: 280, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned,
            floorSampleCount: 120, floorOffsetMeters: 0.01, floorWasJudged: true, floorChangeSinceScanMeters: 0.04
        )
        XCTAssertEqual(TrueFloorShift.shift(after: passed, inForce: 0, frameWasCorrected: false), TrueFloorShift.shift(after: passed, inForce: 0))
        XCTAssertEqual(TrueFloorShift.shift(after: passed, inForce: 0.03, frameWasCorrected: true), 0)
    }

    // MARK: - What a come back measured

    func testTheMeasuresLine() throws {
        var measures = ComeBackMeasures()
        measures.foundAfterSeconds = 5.04
        measures.placingOpenedAfterSeconds = 8.46
        let (found, _) = estimate(turned: 1, shift: SIMD3(0.05, 0, 0))
        measures.decided(ComeBackCorrection.decision(estimate: found, isComeBack: true, isEnabled: true, correctionsSoFar: 0))
        measures.correctionConfirmed = true
        XCTAssertTrue(measures.roomWasFound)
        let line = measures.recordLine
        XCTAssertTrue(line.hasPrefix("come back measures: placingOpened=8.5 s found=true foundAfter=5.0 s correction=applied shift="), line)
        XCTAssertTrue(line.hasSuffix("confirmed=true corners=notOffered"), line)

        var lined = ComeBackMeasures()
        lined.corners = .linedUp
        lined.decided(.none(.cannotTell, detail: "tooFewWallSamples"))
        XCTAssertTrue(lined.roomWasFound)
        XCTAssertTrue(lined.recordLine.contains("correction=none reason=cannotTell corners=linedUp"), lined.recordLine)
    }
}
