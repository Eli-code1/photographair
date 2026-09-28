import XCTest
import simd
@testable import IndoorAirMapperCore

final class SamplerModelPlacementTests: XCTestCase {
    private func facing(_ yaw: Float) -> SIMD3<Float> { SIMD3(sin(yaw), 0, cos(yaw)) }

    func testUsesTheHorizontalPartOfTheSurfaceNormal() {
        let yaw = SamplerModelPlacement.facingYaw(surfaceNormal: SIMD3(-1, 0.3, 0), transform: matrix_identity_float4x4)
        XCTAssertEqual(facing(yaw).x, -1, accuracy: 1e-5)
        XCTAssertEqual(facing(yaw).z, 0, accuracy: 1e-5)
    }

    /// A sampler on a table has an upward normal, which says nothing about where its front faces.
    func testFallsBackToTheTransformForwardWhenTheNormalIsVertical() {
        let turned = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)))
        let yaw = SamplerModelPlacement.facingYaw(surfaceNormal: SIMD3(0, 1, 0), transform: turned)
        XCTAssertEqual(facing(yaw).x, 1, accuracy: 1e-5)
        XCTAssertEqual(facing(yaw).z, 0, accuracy: 1e-5)
    }

    func testFallsBackToTheTransformForwardWithoutANormal() {
        let turned = simd_float4x4(simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0)))
        let yaw = SamplerModelPlacement.facingYaw(surfaceNormal: nil, transform: turned)
        XCTAssertEqual(facing(yaw).z, -1, accuracy: 1e-5)
    }

    func testFacesWorldForwardWhenNothingIsHorizontal() {
        let flat = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0)))
        XCTAssertEqual(SamplerModelPlacement.facingYaw(surfaceNormal: SIMD3(0, -1, 0), transform: flat), 0)
        XCTAssertEqual(SamplerModelPlacement.facingYaw(surfaceNormal: SIMD3(.nan, 0, 1), transform: flat), 0)
    }
}
