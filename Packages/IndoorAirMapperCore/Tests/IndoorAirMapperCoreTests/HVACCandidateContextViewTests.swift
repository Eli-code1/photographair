import XCTest
import simd
@testable import IndoorAirMapperCore

/// "Show in Room" starts with the candidate in the middle and about 3 m of the room across the
/// smaller side of the view, so the person sees where it is, not a close up of a white wall.
final class HVACCandidateContextViewTests: XCTestCase {
    private let fov: Float = 50 * .pi / 180
    private let room = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry

    private func candidate(center: SIMD3<Float>, normal: SIMD3<Float>) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    /// Meters of the plane through the candidate, facing the camera, seen across the smaller side.
    private func metersAcross(_ camera: OrbitCamera, aspect: Float) -> Float {
        let tanHalf = tan(fov / 2) * min(1, aspect)
        return 2 * camera.distance * tanHalf
    }

    func testAWallCandidateShowsAboutThreeMetersOfTheRoom() throws {
        let wall = candidate(center: SIMD3(0, 1.5, -3), normal: SIMD3(0, 0, 1))
        for aspect: Float in [0.75, 1.4] {
            let camera = HVACCandidateCameraPose.camera(for: wall, room: room, viewportAspect: aspect, verticalFOVRadians: fov)
            XCTAssertEqual(metersAcross(camera, aspect: aspect), HVACCandidateCameraPose.contextWidthMeters, accuracy: 0.35, "aspect \(aspect)")
            let middle = try XCTUnwrap(ReviewCameraFraming.project(wall.center.simd, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov))
            XCTAssertLessThan(simd_length(middle), 0.05, "The candidate is in the middle")
        }
    }

    func testACeilingCandidateShowsAboutThreeMetersOfTheRoom() {
        let ceiling = candidate(center: SIMD3(1, 3, 0), normal: SIMD3(0, -1, 0))
        let camera = HVACCandidateCameraPose.camera(for: ceiling, room: room, viewportAspect: 0.75, verticalFOVRadians: fov)
        XCTAssertGreaterThanOrEqual(metersAcross(camera, aspect: 0.75), HVACCandidateCameraPose.contextWidthMeters - 0.35)
    }
}
