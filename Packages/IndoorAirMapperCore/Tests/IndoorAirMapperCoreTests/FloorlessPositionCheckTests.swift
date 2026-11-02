import XCTest
import simd
@testable import IndoorAirMapperCore

/// Build 79: the arwalk drive of 2026-11-02 logged a position check that passed on walls alone,
/// after a come back that found the room:
/// `outcome=passed verdict=insufficientData reason=tooFewFloorSamples walls=205/245 directions=2 floorSamples=19`.
///
/// Walls stand upright, so a shift of the room in height leaves every wall sample on its wall.
/// Only the floor shows it (the field drop of 0.46 m), and the marker that brings the room back
/// moves with ARKit's map. So a position check that saw too little of the floor says nothing
/// about height, and it doesn't pass. It saw too little: the attempt doesn't count, the iPad asks
/// for the floor, and the next check comes by itself.
final class FloorlessPositionCheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)

    private var room: RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        geometry.surfaces.removeAll { $0.kind == .door || $0.kind == .window }
        return geometry
    }

    private var floorY: Float { room.floorY ?? 0 }
    private var walls: [RoomSurface] { room.surfaces.filter { $0.kind == .wall } }
    private var viewpoint: SIMD3<Float> { SIMD3(0, floorY + 1.3, 0) }

    /// Two walls at a right angle: two directions, as in the field.
    private func twoWalls() throws -> (RoomSurface, RoomSurface) {
        let first = try XCTUnwrap(walls.first)
        let second = try XCTUnwrap(walls.first { abs(simd_dot($0.worldNormal, first.worldNormal)) < 0.1 })
        return (first, second)
    }

    /// `count` samples spread over the wall, the last `off` of them 30 cm in front of it.
    private func samples(on wall: RoomSurface, count: Int, off: Int, moved: SIMD3<Float> = .zero) -> [ScanAlignmentSample] {
        let matrix = wall.transform.simdMatrix
        return (0..<count).map { index in
            let along = (Float(index) + 0.5) / Float(count) * 1.8 - 0.9
            let upward: Float = index.isMultiple(of: 2) ? -0.2 : 0.2
            let world = matrix * SIMD4<Float>(along * wall.dimensions.x / 2, upward * wall.dimensions.y, 0, 1)
            let inFront = index >= count - off ? wall.worldNormal * 0.3 : .zero
            return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z) + inFront + moved, normal: wall.worldNormal, viewpoint: viewpoint + moved)
        }
    }

    private func floor(_ count: Int, moved: SIMD3<Float> = .zero) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let angle = Float(index) / Float(count) * 2 * .pi
            return ScanAlignmentSample(position: SIMD3(cos(angle) * 0.8, floorY, sin(angle) * 0.8) + moved, normal: up, viewpoint: viewpoint + moved)
        }
    }

    /// The check of a scan that saw the room as it is, floor included.
    private var scan: ScanAlignmentResult {
        let all = walls.flatMap { samples(on: $0, count: 40, off: 0) } + floor(30)
        return ScanAlignmentCheck.evaluate(samples: all, geometry: room)
    }

    /// 205 of 245 wall samples on their walls, in two directions, and `floorSamples` on the floor.
    private func fieldCheck(floorSamples: Int, moved: SIMD3<Float> = .zero) throws -> ScanAlignmentResult {
        let (first, second) = try twoWalls()
        let all = samples(on: first, count: 123, off: 20, moved: moved) + samples(on: second, count: 122, off: 20, moved: moved)
            + floor(floorSamples, moved: moved)
        return ScanAlignmentCheck.evaluate(samples: all, geometry: room, rule: .forThePositionCheck(after: scan))
    }

    func testTheFieldNumbersAreReproduced() throws {
        XCTAssertTrue(scan.passes)
        XCTAssertNotNil(ScanAlignmentRule.forThePositionCheck(after: scan).floorOfTheScanMeters)
        let result = try fieldCheck(floorSamples: 19)
        XCTAssertEqual(result.agreeingCount, 205)
        XCTAssertEqual(result.sampleCount, 245)
        XCTAssertEqual(result.wallDirectionCount, 2)
        XCTAssertEqual(result.floorSampleCount, 19)
        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.reason, .tooFewFloorSamples)
    }

    func testWallsAloneDoNotPassAPositionCheck() throws {
        let result = try fieldCheck(floorSamples: 19)
        XCTAssertFalse(result.passes)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 2), .keepSampling)
        XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: FrameVerificationRules.timeLimitSeconds), .failed)
    }

    /// What a person sees stays what the rules give for too little floor.
    func testItSawTooLittleAndAsksForTheFloor() throws {
        let result = try fieldCheck(floorSamples: 19)
        let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 0)
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(DepthSampleBatch(status: .sampled, samples: []), at: 100, stamp: stamp)
        XCTAssertEqual(attempt.request(for: result), .forTheFloor)
        XCTAssertNil(attempt.outcome(of: result, at: 100 + FrameVerificationRules.minimumSeconds + 0.5), "it keeps looking")
        let ended = attempt.outcome(of: result, at: 100 + FrameVerificationRules.timeLimitSeconds)
        XCTAssertEqual(ended, .sawTooLittle)
        XCTAssertEqual(ended?.countsAsAttempt, false)
        XCTAssertTrue(ScanRules.alignmentMessage(for: result)?.contains("floor") == true)
    }

    /// The hole itself: the room 0.46 m too low (the field drop) and the floor out of view. Every
    /// wall sample still lies on its wall.
    func testADropInHeightWithTheFloorOutOfViewDoesNotPass() throws {
        let result = try fieldCheck(floorSamples: 0, moved: SIMD3(0, -0.46, 0))
        XCTAssertEqual(result.agreeingCount, 205, "walls can't show a shift in height")
        XCTAssertFalse(result.passes)
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result), .sawTooLittle)
    }

    /// Nothing else is tightened: with the floor seen, the same walls pass, and the check of a scan
    /// still goes by its walls when the floor wasn't seen.
    func testWithTheFloorSeenTheSameWallsPass() throws {
        let result = try fieldCheck(floorSamples: ScanAlignmentConstants.minimumFloorSampleCount)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 2), .passed)
    }

    func testTheCheckOfAScanStillGoesByItsWalls() throws {
        let (first, second) = try twoWalls()
        let all = samples(on: first, count: 123, off: 20) + samples(on: second, count: 122, off: 20) + floor(19)
        let result = ScanAlignmentCheck.evaluate(samples: all, geometry: room)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(ScanFindings.today(of: result), [.floorNotJudged])
    }
}
