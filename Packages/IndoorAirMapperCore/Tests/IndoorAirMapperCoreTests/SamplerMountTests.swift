import XCTest
import simd
@testable import IndoorAirMapperCore

/// The stored position of a sampler is its air intake. A sampler dropped on a surface stands on it
/// (horizontal) or hangs on it by its back (wall), so the intake is offset from the tapped point.
final class SamplerMountTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)

    private func assertEqual(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: 1e-5, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: 1e-5, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: 1e-5, file: file, line: line)
    }

    func testTheInterimBodyNumbers() {
        let apollo = SamplerMount.body(forSamplerType: "Apollo")
        XCTAssertEqual(apollo.intakeAboveBaseMeters, 0.0595)
        XCTAssertEqual(apollo.intakeInFrontOfBackMeters, 0.0318)
        XCTAssertEqual(apollo.size, SIMD3<Float>(0.1105, 0.119, 0.0635))
        let aerosolSense = SamplerMount.body(forSamplerType: "AerosolSense")
        XCTAssertEqual(aerosolSense.intakeAboveBaseMeters, 0.368)
        XCTAssertEqual(aerosolSense.intakeInFrontOfBackMeters, 0.165)
        XCTAssertEqual(aerosolSense.size, SIMD3<Float>(0.356, 0.368, 0.330))
        for unknown in [nil, "", "Andersen impactor"] as [String?] {
            let body = SamplerMount.body(forSamplerType: unknown)
            XCTAssertEqual(body.intakeAboveBaseMeters, 0)
            XCTAssertEqual(body.intakeInFrontOfBackMeters, 0)
            XCTAssertNil(body.size)
        }
    }

    func testOnTheFloorTheApolloStandsOnItsBase() {
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: up), .standing)
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(1, 0, 1), surfaceNormal: up, samplerType: "Apollo"), SIMD3<Float>(1, 0.0595, 1))
    }

    func testOnATableTopTheAerosolSenseStandsWithItsIntakeOnTop() {
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(0, 0.75, 0), surfaceNormal: up, samplerType: "AerosolSense"), SIMD3<Float>(0, 1.118, 0))
    }

    func testOnAWallTheSamplerHangsByItsBackFacingIntoTheRoom() {
        let intoRoom = SIMD3<Float>(-1, 0, 0)
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: intoRoom), .onBack)
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(4, 1.5, 0), surfaceNormal: intoRoom, samplerType: "Apollo"), SIMD3<Float>(3.9682, 1.5, 0))
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(4, 1.5, 0), surfaceNormal: intoRoom, samplerType: "AerosolSense"), SIMD3<Float>(3.835, 1.5, 0))
    }

    /// Up to 45 degrees of tilt the device still stands on the surface; steeper, it hangs by its back.
    func testOnATiltedSurfaceTheOffsetFollowsTheNormal() {
        let gentle = simd_quatf(angle: .pi / 6, axis: SIMD3<Float>(0, 0, 1)).act(up)
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: gentle), .standing)
        assertEqual(SamplerMount.intakePosition(surfacePoint: .zero, surfaceNormal: gentle, samplerType: "AerosolSense"), gentle * 0.368)

        let steep = simd_quatf(angle: .pi / 3, axis: SIMD3<Float>(0, 0, 1)).act(up)
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: steep), .onBack)
        assertEqual(SamplerMount.intakePosition(surfacePoint: .zero, surfaceNormal: steep, samplerType: "AerosolSense"), steep * 0.165)
    }

    func testAnUnknownTypeIsStoredAtTheTappedPoint() {
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(1, 0.75, 0), surfaceNormal: up, samplerType: nil), SIMD3<Float>(1, 0.75, 0))
    }

    func testHeightOfTheDeviceAboveItsIntake() {
        XCTAssertEqual(SamplerMount.body(forSamplerType: "Apollo").topAboveIntakeMeters, 0.0595, accuracy: 1e-6)
        XCTAssertEqual(SamplerMount.body(forSamplerType: "AerosolSense").topAboveIntakeMeters, 0, accuracy: 1e-6)
        XCTAssertEqual(SamplerMount.body(forSamplerType: nil).topAboveIntakeMeters, 0)
    }

    /// The box drawn for the ghost, relative to the intake, in a frame with Y up and Z out of the surface.
    func testBodyCenterRelativeToTheIntake() {
        let standing = SamplerMount.body(forSamplerType: "AerosolSense").centerOffset(for: .standing)
        XCTAssertEqual(standing.y, -0.184, accuracy: 1e-5)
        XCTAssertEqual(standing.z, 0, accuracy: 1e-5)
        let hanging = SamplerMount.body(forSamplerType: "AerosolSense").centerOffset(for: .onBack)
        XCTAssertEqual(hanging.z, -(0.165 - 0.165), accuracy: 1e-5)
        XCTAssertEqual(SamplerMount.body(forSamplerType: "Apollo").centerOffset(for: .onBack).z, -(0.0318 - 0.03175), accuracy: 1e-5)
    }
}
