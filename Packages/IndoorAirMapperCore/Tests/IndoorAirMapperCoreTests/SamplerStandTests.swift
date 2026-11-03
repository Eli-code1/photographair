import XCTest
import simd
@testable import IndoorAirMapperCore

/// The grey pole drawn under a sampler that stands above the surface under it (a tripod or stand,
/// which RoomPlan never captures). Drawn only, never stored or exported.
final class SamplerStandTests: XCTestCase {
    private var geometry: RoomGeometry { DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry }
    private let up = SIMD3<Float>(0, 1, 0)

    func testASamplerStandingOnTheTableHasNoPole() {
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(0, 0.817, 0), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
    }

    func testARaisedSamplerGetsAPoleFromTheFloorToItsBase() throws {
        let pole = try XCTUnwrap(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        // On a stand the Apollo has its tripod mount: the intake is 69 mm above the bottom of the mount.
        XCTAssertEqual(pole.top.y, 1.131, accuracy: 1e-4)
        XCTAssertEqual(pole.bottom.y, 0, accuracy: 1e-4)
        XCTAssertEqual(pole.bottom.x, 2, accuracy: 1e-5)
        XCTAssertEqual(pole.bottom.z, 1, accuracy: 1e-5)
        XCTAssertEqual(pole.lengthMeters, 1.131, accuracy: 1e-4)
    }

    /// The Apollo's tripod thread is under the middle of its base, 27 mm behind the intake: with the
    /// way the model faces, the pole meets the thread rather than the floor under the intake.
    func testWithItsFacingThePoleMeetsTheTripodThread() throws {
        let behind: Float = 0.05875 - 0.0635 / 2
        for yaw in [Float(0), .pi / 2, -.pi / 3, .pi] {
            let pole = try XCTUnwrap(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry, facingYawRadians: yaw))
            let front = SIMD3<Float>(sin(yaw), 0, cos(yaw))
            let thread = SIMD3<Float>(2, 1.2 - 0.069, 1) - front * behind
            XCTAssertEqual(simd_distance(pole.top, thread), 0, accuracy: 1e-5, "yaw \(yaw)")
            XCTAssertEqual(pole.bottom.x, thread.x, accuracy: 1e-5)
            XCTAssertEqual(pole.bottom.z, thread.z, accuracy: 1e-5)
            XCTAssertEqual(pole.bottom.y, 0, accuracy: 1e-4)
        }
    }

    func testAboveTheTableThePoleStandsOnTheTable() throws {
        let pole = try XCTUnwrap(SamplerStand.pole(intake: SIMD3<Float>(0, 1.3, 0), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertEqual(pole.bottom.y, 0.75, accuracy: 1e-4)
    }

    func testOnlyAGapOfMoreThanFiveCentimetersGetsAPole() {
        XCTAssertEqual(SamplerStand.minimumGapMeters, 0.05)
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(2, 0.069 + 0.04, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertNotNil(SamplerStand.pole(intake: SIMD3<Float>(2, 0.069 + 0.06, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
    }

    func testASamplerHangingOnAWallHasNoPole() {
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(3.9, 1.5, 0), samplerType: "Apollo", surfaceNormal: SIMD3<Float>(-1, 0, 0), geometry: geometry))
    }

    func testWithoutAStoredNormalTheSamplerIsTreatedAsStanding() {
        // Live AR placements may have no usable normal; the intake is still what was aimed at.
        XCTAssertNotNil(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "Apollo", surfaceNormal: nil, geometry: geometry))
    }

    func testNothingUnderneathMeansNoPole() {
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(20, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: nil))
    }
}
