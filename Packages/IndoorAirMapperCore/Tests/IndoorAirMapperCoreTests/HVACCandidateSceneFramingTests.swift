import XCTest
import simd
@testable import IndoorAirMapperCore

/// "Show in Room" frames the chosen candidate so it is in view, seen from the side it faces.
final class HVACCandidateSceneFramingTests: XCTestCase {
    private let fov: Float = 50 * .pi / 180

    private func candidate(center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.6, height: Float = 0.6) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal), widthMeters: width, heightMeters: height,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    private func assertFramed(_ candidate: HVACCandidate, aspect: Float, file: StaticString = #filePath, line: UInt = #line) throws {
        let camera = HVACCandidateSceneFraming.camera(for: candidate, viewportAspect: aspect, verticalFOVRadians: fov)
        XCTAssertEqual(camera.target, candidate.center.simd, file: file, line: line)
        XCTAssertGreaterThan(simd_dot(camera.position - candidate.center.simd, candidate.normal.simd), 0, "camera on the side the candidate faces", file: file, line: line)
        let transform = try SpatialTransform.planeAligned(center: candidate.center.simd, normal: candidate.normal.simd)
        let halfWidth = candidate.widthMeters / 2
        let halfHeight = candidate.heightMeters / 2
        for local in [SIMD3<Float>(-halfWidth, -halfHeight, 0), SIMD3(halfWidth, -halfHeight, 0), SIMD3(halfWidth, halfHeight, 0), SIMD3(-halfWidth, halfHeight, 0)] {
            let world = transform.simdMatrix * SIMD4<Float>(local, 1)
            let projected = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(world.x, world.y, world.z), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov), file: file, line: line)
            XCTAssertLessThanOrEqual(abs(projected.x), 1, file: file, line: line)
            XCTAssertLessThanOrEqual(abs(projected.y), 1, file: file, line: line)
        }
    }

    func testWallCandidateIsFramedFromTheRoomSide() throws {
        try assertFramed(candidate(center: SIMD3(3.9, 1.5, -1), normal: SIMD3(-1, 0, 0)), aspect: 1.4)
    }

    func testCeilingCandidateIsFramedFromBelow() throws {
        try assertFramed(candidate(center: SIMD3(0, 2.9, 0), normal: SIMD3(0, -1, 0)), aspect: 0.75)
    }

    func testTabletopCandidateIsFramedFromAbove() throws {
        try assertFramed(candidate(center: SIMD3(1, 0.75, 1), normal: SIMD3(0, 1, 0)), aspect: 1.4)
    }

    func testLargeCandidateStillFits() throws {
        try assertFramed(candidate(center: SIMD3(0, 1.5, -3), normal: SIMD3(0, 0, 1), width: 1.5, height: 1.4), aspect: 0.6)
    }

    func testDegenerateNormalStillGivesAFiniteCamera() {
        let camera = HVACCandidateSceneFraming.camera(for: candidate(center: SIMD3(0, 1, 0), normal: .zero), viewportAspect: 1, verticalFOVRadians: fov)
        let position = camera.position
        XCTAssertTrue(position.x.isFinite && position.y.isFinite && position.z.isFinite)
    }
}
