import XCTest
import simd
@testable import IndoorAirMapperCore

/// The grey pole drawn under a sampler that stands above the surface under it (a tripod or stand,
/// which RoomPlan never captures). Drawn only, never stored or exported.
final class SamplerStandTests: XCTestCase {
    private var geometry: RoomGeometry { DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry }
    private let up = SIMD3<Float>(0, 1, 0)

    func testASamplerStandingOnTheTableHasNoPole() {
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(0, 0.8095, 0), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
    }

    func testARaisedSamplerGetsAPoleFromTheFloorToItsBase() throws {
        let pole = try XCTUnwrap(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertEqual(pole.top.y, 1.1405, accuracy: 1e-4)
        XCTAssertEqual(pole.bottom.y, 0, accuracy: 1e-4)
        XCTAssertEqual(pole.bottom.x, 2, accuracy: 1e-5)
        XCTAssertEqual(pole.bottom.z, 1, accuracy: 1e-5)
        XCTAssertEqual(pole.lengthMeters, 1.1405, accuracy: 1e-4)
    }

    func testAboveTheTableThePoleStandsOnTheTable() throws {
        let pole = try XCTUnwrap(SamplerStand.pole(intake: SIMD3<Float>(0, 1.3, 0), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertEqual(pole.bottom.y, 0.75, accuracy: 1e-4)
    }

    func testOnlyAGapOfMoreThanFiveCentimetersGetsAPole() {
        XCTAssertEqual(SamplerStand.minimumGapMeters, 0.05)
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(2, 0.0595 + 0.04, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertNotNil(SamplerStand.pole(intake: SIMD3<Float>(2, 0.0595 + 0.06, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
    }

    func testASamplerHangingOnAWallHasNoPole() {
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(3.9, 1.5, 0), samplerType: "Apollo", surfaceNormal: SIMD3<Float>(-1, 0, 0), geometry: geometry))
    }

    func testWithoutAStoredNormalTheSamplerIsTreatedAsStanding() {
        // Live AR placements may have no usable normal; the intake is still what was aimed at.
        XCTAssertNotNil(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "AerosolSense", surfaceNormal: nil, geometry: geometry))
    }

    func testNothingUnderneathMeansNoPole() {
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(20, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: geometry))
        XCTAssertNil(SamplerStand.pole(intake: SIMD3<Float>(2, 1.2, 1), samplerType: "Apollo", surfaceNormal: up, geometry: nil))
    }
}
