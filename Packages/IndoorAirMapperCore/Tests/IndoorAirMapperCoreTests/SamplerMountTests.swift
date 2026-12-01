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
        // On a surface the Apollo stands on two 3 mm rubber strips (an estimate), on a tripod on its 5 mm
        // mount; the grille is 64 mm up the shell and 4.75 mm behind the front of the 63.5 mm shell.
        XCTAssertEqual(apollo.intakeAboveBaseMeters, 0.067)
        XCTAssertEqual(apollo.intakeAboveTripodBaseMeters, 0.069)
        XCTAssertEqual(apollo.intakeInFrontOfBackMeters, 0.05875)
        XCTAssertEqual(apollo.size, SIMD3<Float>(0.1105, 0.122, 0.0635))
        let aerosolSense = SamplerMount.body(forSamplerType: "AerosolSense")
        XCTAssertEqual(aerosolSense.intakeAboveBaseMeters, 0.368)
        XCTAssertEqual(aerosolSense.intakeInFrontOfBackMeters, 0.200)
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
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(1, 0, 1), surfaceNormal: up, samplerType: "Apollo"), SIMD3<Float>(1, 0.067, 1))
    }

    func testOnATableTopTheAerosolSenseStandsWithItsIntakeOnTop() {
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(0, 0.75, 0), surfaceNormal: up, samplerType: "AerosolSense"), SIMD3<Float>(0, 1.118, 0))
    }

    func testOnAWallTheSamplerHangsByItsBackFacingIntoTheRoom() {
        let intoRoom = SIMD3<Float>(-1, 0, 0)
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: intoRoom), .onBack)
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(4, 1.5, 0), surfaceNormal: intoRoom, samplerType: "Apollo"), SIMD3<Float>(3.94125, 1.5, 0))
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(4, 1.5, 0), surfaceNormal: intoRoom, samplerType: "AerosolSense"), SIMD3<Float>(3.8, 1.5, 0))
    }

    /// Up to 45 degrees of tilt the device still stands on the surface; steeper, it hangs by its back.
    func testOnATiltedSurfaceTheOffsetFollowsTheNormal() {
        let gentle = simd_quatf(angle: .pi / 6, axis: SIMD3<Float>(0, 0, 1)).act(up)
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: gentle), .standing)
        assertEqual(SamplerMount.intakePosition(surfacePoint: .zero, surfaceNormal: gentle, samplerType: "AerosolSense"), gentle * 0.368)

        let steep = simd_quatf(angle: .pi / 3, axis: SIMD3<Float>(0, 0, 1)).act(up)
        XCTAssertEqual(SamplerMount.mounting(forSurfaceNormal: steep), .onBack)
        assertEqual(SamplerMount.intakePosition(surfacePoint: .zero, surfaceNormal: steep, samplerType: "AerosolSense"), steep * 0.200)
    }

    func testAnUnknownTypeIsStoredAtTheTappedPoint() {
        assertEqual(SamplerMount.intakePosition(surfacePoint: SIMD3<Float>(1, 0.75, 0), surfaceNormal: up, samplerType: nil), SIMD3<Float>(1, 0.75, 0))
    }

    func testHeightOfTheDeviceAboveItsIntake() {
        XCTAssertEqual(SamplerMount.body(forSamplerType: "Apollo").topAboveIntakeMeters, 0.055, accuracy: 1e-6)
        XCTAssertEqual(SamplerMount.body(forSamplerType: "AerosolSense").topAboveIntakeMeters, 0, accuracy: 1e-6)
        XCTAssertEqual(SamplerMount.body(forSamplerType: nil).topAboveIntakeMeters, 0)
    }

    /// The box drawn for the ghost, relative to the intake, in a frame with Y up and Z out of the surface.
    func testBodyCenterRelativeToTheIntake() {
        let standing = SamplerMount.body(forSamplerType: "AerosolSense").centerOffset(for: .standing)
        XCTAssertEqual(standing.y, -0.184, accuracy: 1e-5)
        XCTAssertEqual(standing.z, -(0.200 - 0.165), accuracy: 1e-5, "task 148: the cap stands a little forward of the middle")
        let hanging = SamplerMount.body(forSamplerType: "AerosolSense").centerOffset(for: .onBack)
        XCTAssertEqual(hanging.z, -(0.200 - 0.165), accuracy: 1e-5)
        XCTAssertEqual(SamplerMount.body(forSamplerType: "Apollo").centerOffset(for: .onBack).z, -(0.05875 - 0.03175), accuracy: 1e-5)
        // Standing, the box sits behind the intake too, as the device does: its front is local +Z.
        let apolloStanding = SamplerMount.body(forSamplerType: "Apollo").centerOffset(for: .standing)
        XCTAssertEqual(apolloStanding.y, 0.122 / 2 - 0.067, accuracy: 1e-5)
        XCTAssertEqual(apolloStanding.z, -(0.05875 - 0.03175), accuracy: 1e-5)
    }

    /// The box the review draws and the models it draws agree on where the intake is.
    func testTheApolloMountMatchesTheDrawnModels() throws {
        let onFeet = try XCTUnwrap(SamplerCatalog.description(for: .apollo))
        let onTripod = try XCTUnwrap(SamplerCatalog.description(for: .apollo, onTripod: true))
        let body = SamplerMount.body(forSamplerType: "Apollo")
        let size = try XCTUnwrap(body.size)
        XCTAssertEqual(body.intakeAboveBaseMeters, onFeet.intakePoint.y, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(body.intakeAboveTripodBaseMeters), onTripod.intakePoint.y, accuracy: 1e-6)
        XCTAssertEqual(body.intakeInFrontOfBackMeters, onFeet.intakePoint.z + size.z / 2, accuracy: 1e-6)
        XCTAssertEqual(body.intakeInFrontOfBackMeters, onTripod.intakePoint.z + size.z / 2, accuracy: 1e-6)
        XCTAssertEqual(size.y, SamplerCatalog.apolloFootHeight + SamplerCatalog.apolloBodySize.y, accuracy: 1e-6)
        let entry = SamplerDimensions.apollo
        XCTAssertEqual(Double(body.intakeAboveBaseMeters), try XCTUnwrap(entry.intakeHeightAboveBaseMeters), accuracy: 1e-6)
        XCTAssertEqual(Double(size.y), try XCTUnwrap(entry.heightMeters), accuracy: 1e-6)
        let tripod = try XCTUnwrap(entry.onTripod)
        XCTAssertEqual(tripod.intakeHeightAboveBaseMeters, Double(onTripod.intakePoint.y), accuracy: 1e-6)
        XCTAssertEqual(tripod.heightMeters, Double(SamplerCatalog.apolloTripodMountThickness + SamplerCatalog.apolloBodySize.y), accuracy: 1e-6)
        XCTAssertNil(SamplerMount.body(forSamplerType: "AerosolSense").intakeAboveTripodBaseMeters, "no tripod")
        XCTAssertNil(SamplerDimensions.aerosolSense.onTripod)
    }
}
