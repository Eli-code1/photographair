import XCTest
import simd
@testable import IndoorAirMapperCore

/// Samples for the position check come from the depth of the current camera frame and from
/// nothing else. Anchors (planes, the mesh, the marker) are numbers in ARKit's own map: after
/// the map moved they keep their numbers, so a ray that hits a plane anchor "finds" the wall
/// where the room model has it, whatever the real room looks like.
final class DepthSamplingTests: XCTestCase {
    /// A depth map of 256 x 192 pixels with a field of view of about 65 degrees.
    private let intrinsics = simd_float3x3(columns: (SIMD3(200, 0, 0), SIMD3(0, 200, 0), SIMD3(128, 96, 1)))
    private let spacing = Float(DepthSampling.stencilPixels)

    private func camera(at position: SIMD3<Float> = .zero, yawDegrees: Float = 0) -> DepthCamera {
        var pose = simd_float4x4(simd_quatf(angle: yawDegrees * .pi / 180, axis: SIMD3(0, 1, 0)))
        pose.columns.3 = SIMD4(position, 1)
        return DepthCamera(intrinsics: intrinsics, cameraToWorld: pose)
    }

    /// The depth that the camera at the origin, looking along -z, measures at a pixel for a
    /// plane through `point` with `normal` (both in camera space).
    private func depth(x: Float, y: Float, planeThrough point: SIMD3<Float>, normal: SIMD3<Float>) -> Float {
        let ray = SIMD3<Float>((x - 128) / 200, -(y - 96) / 200, -1)
        return simd_dot(normal, point) / simd_dot(normal, ray)
    }

    private func stencil(x: Float, y: Float, planeThrough point: SIMD3<Float>, normal: SIMD3<Float>, confidence: Int = 2) -> DepthStencil {
        func pixel(_ x: Float, _ y: Float) -> DepthPixel {
            DepthPixel(x: x, y: y, depthMeters: depth(x: x, y: y, planeThrough: point, normal: normal), confidence: confidence)
        }
        return DepthStencil(center: pixel(x, y), right: pixel(x + spacing, y), below: pixel(x, y + spacing))
    }

    // MARK: - Unprojection

    func testThePixelInTheMiddleLiesStraightAhead() throws {
        let point = try XCTUnwrap(DepthSampling.cameraPoint(x: 128, y: 96, depthMeters: 2, intrinsics: intrinsics))
        XCTAssertEqual(point.x, 0, accuracy: 0.0001)
        XCTAssertEqual(point.y, 0, accuracy: 0.0001)
        XCTAssertEqual(point.z, -2, accuracy: 0.0001)
    }

    func testPixelsToTheRightAndAboveAreToTheRightAndAbove() throws {
        // The image has y pointing down, the camera has y pointing up.
        let right = try XCTUnwrap(DepthSampling.cameraPoint(x: 228, y: 96, depthMeters: 2, intrinsics: intrinsics))
        XCTAssertEqual(right.x, 1, accuracy: 0.0001)
        XCTAssertEqual(right.z, -2, accuracy: 0.0001)
        let above = try XCTUnwrap(DepthSampling.cameraPoint(x: 128, y: 46, depthMeters: 2, intrinsics: intrinsics))
        XCTAssertEqual(above.y, 0.5, accuracy: 0.0001)
        XCTAssertEqual(above.z, -2, accuracy: 0.0001)
    }

    func testDepthThatIsNoDistanceGivesNoPoint() {
        for depth in [Float.nan, .infinity, 0, -1] {
            XCTAssertNil(DepthSampling.cameraPoint(x: 128, y: 96, depthMeters: depth, intrinsics: intrinsics))
        }
        let broken = simd_float3x3(columns: (SIMD3(0, 0, 0), SIMD3(0, 200, 0), SIMD3(128, 96, 1)))
        XCTAssertNil(DepthSampling.cameraPoint(x: 128, y: 96, depthMeters: 2, intrinsics: broken))
    }

    func testTheIntrinsicsAreScaledToTheDepthMap() {
        // The camera image has 1920 x 1440 pixels, the depth map 256 x 192.
        let image = simd_float3x3(columns: (SIMD3(1500, 0, 0), SIMD3(0, 1500, 0), SIMD3(960, 720, 1)))
        let scaled = DepthSampling.scaledIntrinsics(image, imageSize: SIMD2(1920, 1440), depthSize: SIMD2(256, 192))
        XCTAssertEqual(scaled.columns.0.x, 200, accuracy: 0.001)
        XCTAssertEqual(scaled.columns.1.y, 200, accuracy: 0.001)
        XCTAssertEqual(scaled.columns.2.x, 128, accuracy: 0.001)
        XCTAssertEqual(scaled.columns.2.y, 96, accuracy: 0.001)
        XCTAssertEqual(scaled.columns.2.z, 1)
    }

    // MARK: - A wall at a known distance and angle

    func testAWallStraightAheadAtTwoMeters() throws {
        let facing = SIMD3<Float>(0, 0, 1)
        let found = try XCTUnwrap(DepthSampling.sample(
            stencil(x: 100, y: 80, planeThrough: SIMD3(0, 0, -2), normal: facing), camera: camera()
        ))
        XCTAssertEqual(found.position.z, -2, accuracy: 0.001)
        XCTAssertEqual(found.position.x, (100 - 128) * 2 / 200, accuracy: 0.001)
        let normal = try XCTUnwrap(found.normal)
        XCTAssertEqual(simd_dot(normal, facing), 1, accuracy: 0.001)
        XCTAssertEqual(found.isOnVerticalSurface, true)
        XCTAssertEqual(found.source, .depth)
        XCTAssertEqual(found.viewpoint, SIMD3<Float>(0, 0, 0))
    }

    func testAWallTurnedBy30Degrees() throws {
        let turned = SIMD3<Float>(sin(30 * .pi / 180), 0, cos(30 * .pi / 180))
        let through = SIMD3<Float>(0, 0, -2)
        for x: Float in [40, 128, 200] {
            let found = try XCTUnwrap(DepthSampling.sample(stencil(x: x, y: 96, planeThrough: through, normal: turned), camera: camera()))
            XCTAssertEqual(simd_dot(found.position - through, turned), 0, accuracy: 0.001, "the point lies on the wall")
            XCTAssertEqual(simd_dot(try XCTUnwrap(found.normal), turned), 1, accuracy: 0.001)
        }
    }

    func testTheNormalPointsToTheCameraWhicheverWayThePlaneWasDescribed() throws {
        let away = SIMD3<Float>(0, 0, -1)
        let found = try XCTUnwrap(DepthSampling.sample(stencil(x: 128, y: 96, planeThrough: SIMD3(0, 0, -2), normal: away), camera: camera()))
        XCTAssertEqual(try XCTUnwrap(found.normal).z, 1, accuracy: 0.001)
    }

    func testTheFloorFacesUp() throws {
        // The camera is 1.3 m above the floor and looks ahead. The floor shows in the lower rows.
        let up = SIMD3<Float>(0, 1, 0)
        let found = try XCTUnwrap(DepthSampling.sample(stencil(x: 128, y: 170, planeThrough: SIMD3(0, -1.3, 0), normal: up), camera: camera()))
        XCTAssertEqual(found.position.y, -1.3, accuracy: 0.001)
        XCTAssertEqual(found.isOnUpFacingSurface, true)
    }

    func testTheCameraPosePutsThePointIntoTheRoom() throws {
        // The camera stands at (3, 1.3, 1) and is turned 90 degrees to the left: it looks along -x.
        let pose = camera(at: SIMD3(3, 1.3, 1), yawDegrees: 90)
        let found = try XCTUnwrap(DepthSampling.sample(
            stencil(x: 128, y: 96, planeThrough: SIMD3(0, 0, -2), normal: SIMD3(0, 0, 1)), camera: pose
        ))
        XCTAssertEqual(found.position.x, 1, accuracy: 0.001)
        XCTAssertEqual(found.position.y, 1.3, accuracy: 0.001)
        XCTAssertEqual(found.position.z, 1, accuracy: 0.001)
        // The wall faces the camera, which is at larger x.
        XCTAssertEqual(try XCTUnwrap(found.normal).x, 1, accuracy: 0.001)
        XCTAssertEqual(found.viewpoint, SIMD3<Float>(3, 1.3, 1))
    }

    // MARK: - What is not used

    func testOnlyDepthOfHighConfidenceIsUsed() {
        let plane = (SIMD3<Float>(0, 0, -2), SIMD3<Float>(0, 0, 1))
        for confidence in [0, 1] {
            XCTAssertNil(DepthSampling.sample(stencil(x: 128, y: 96, planeThrough: plane.0, normal: plane.1, confidence: confidence), camera: camera()))
        }
        var mixed = stencil(x: 128, y: 96, planeThrough: plane.0, normal: plane.1)
        mixed.below.confidence = 1
        XCTAssertNil(DepthSampling.sample(mixed, camera: camera()))
    }

    func testAnEdgeBetweenNearAndFarGivesNoSample() {
        // The pixel to the right is on a wall 2 m behind the edge of a cabinet.
        var edge = stencil(x: 128, y: 96, planeThrough: SIMD3(0, 0, -1.5), normal: SIMD3(0, 0, 1))
        edge.right.depthMeters = 3.5
        XCTAssertNil(DepthSampling.sample(edge, camera: camera()))
    }

    func testDepthOutOfTheRangeOfTheSensorGivesNoSample() {
        for distance: Float in [0.1, 6] {
            let plane = stencil(x: 128, y: 96, planeThrough: SIMD3(0, 0, -distance), normal: SIMD3(0, 0, 1))
            XCTAssertNil(DepthSampling.sample(plane, camera: camera()), "\(distance)")
        }
    }

    func testAPoseThatIsNotANumberGivesNoSample() {
        var pose = camera()
        pose.cameraToWorld.columns.3.x = .nan
        XCTAssertNil(DepthSampling.sample(stencil(x: 128, y: 96, planeThrough: SIMD3(0, 0, -2), normal: SIMD3(0, 0, 1)), camera: pose))
    }

    // MARK: - The grid

    func testTheGridCoversTheMapAndLeavesRoomForTheStencil() {
        let pixels = DepthSampling.gridPixels(width: 256, height: 192)
        XCTAssertEqual(pixels.count, DepthSampling.gridColumns * DepthSampling.gridRows)
        for pixel in pixels {
            XCTAssertGreaterThanOrEqual(pixel.x, 0)
            XCTAssertGreaterThanOrEqual(pixel.y, 0)
            XCTAssertLessThan(pixel.x + DepthSampling.stencilPixels, 256)
            XCTAssertLessThan(pixel.y + DepthSampling.stencilPixels, 192)
        }
        XCTAssertLessThan(pixels.map(\.x).min() ?? 99, 40)
        XCTAssertGreaterThan(pixels.map(\.x).max() ?? 0, 200)
        XCTAssertGreaterThan(pixels.map(\.y).max() ?? 0, 150)
    }

    func testAMapThatIsTooSmallHasNoGrid() {
        XCTAssertEqual(DepthSampling.gridPixels(width: 8, height: 8).count, 0)
        XCTAssertEqual(DepthSampling.gridPixels(width: 0, height: 0).count, 0)
    }

    // MARK: - The check takes live samples only

    func testSamplesFromAnchorsAreNotUsedByTheCheck() {
        let model = DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000)).geometry
        let onWalls = model.surfaces.filter { $0.kind == .wall }.flatMap { wall -> [ScanAlignmentSample] in
            (0..<8).map { index -> ScanAlignmentSample in
                let along = (Float(index) + 0.5) / 8 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.8, 0, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: wall.worldNormal, source: .anchor)
            }
        }
        let floorY = model.floorY ?? 0
        let onFloor = (0..<12).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.1, floorY, 0), normal: SIMD3(0, 1, 0), source: .anchor) }

        let result = ScanAlignmentCheck.evaluate(samples: onWalls + onFloor, geometry: model)

        XCTAssertEqual(result.verdict, .insufficientData)
        XCTAssertEqual(result.sampleCount, 0)
        XCTAssertEqual(result.floorSampleCount, 0)
        XCTAssertEqual(result.depthSampleCount, 0)
        XCTAssertEqual(result.anchorSampleCount, onWalls.count + onFloor.count)
    }

    func testTheResultSaysWhereItsSamplesCameFrom() {
        // Task 125: without the furniture, whose table stands where these samples lie: a sample
        // that misses its wall in the box of furniture counts as furniture.
        var model = DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000)).geometry
        model.objects = []
        let live = (0..<10).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.1, 1, 0), normal: SIMD3(1, 0, 0), source: .depth) }
        let stale = (0..<3).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.1, 1, 0), normal: SIMD3(1, 0, 0), source: .anchor) }
        let result = ScanAlignmentCheck.evaluate(samples: live + stale, geometry: model)
        XCTAssertEqual(result.depthSampleCount, 10)
        XCTAssertEqual(result.anchorSampleCount, 3)
        XCTAssertEqual(result.sampleCount, 10)
        XCTAssertEqual(result.sourceDescription, "10 depth samples, 3 anchor samples")
    }

    func testOlderResultsDecodeWithoutTheSources() throws {
        let json = Data(#"{"sampleCount":60,"agreeingCount":30,"verdict":"aligned"}"#.utf8)
        let result = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)
        XCTAssertEqual(result.depthSampleCount, 0)
        XCTAssertEqual(result.anchorSampleCount, 0)
    }

    // MARK: - No depth

    func testWithoutDepthTheCheckCannotRunAndSaysSo() {
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 0), .couldNotRun)
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 12), .failed)
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .passed, framesWithDepth: 12), .passed)
        // An attempt that could not run is not the user's failure.
        XCTAssertFalse(FrameVerificationOutcome.couldNotRun.countsAsAttempt)
        XCTAssertTrue(FrameVerificationOutcome.failed.countsAsAttempt)
        XCTAssertTrue(FrameVerificationOutcome.passed.countsAsAttempt)
    }

    func testABatchSaysWhetherTheFrameHadDepth() {
        XCTAssertTrue(DepthSampleBatch(status: .sampled, samples: []).hadDepth)
        XCTAssertFalse(DepthSampleBatch(status: .noDepth, samples: []).hadDepth)
        XCTAssertFalse(DepthSampleBatch(status: .notAllowed, samples: []).hadDepth)
    }
}
