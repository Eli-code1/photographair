import XCTest
import simd
@testable import IndoorAirMapperCore

final class DerivedMetricsTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_790_000_000)

    private var fixtureProvenance: AnnotationProvenance {
        AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userConfirmed, detectionMethod: .notApplicable, estimated: false)
    }

    private func sampler(at position: SIMD3<Float>, samplerID: String = "AE-TEST") throws -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: samplerID,
            transform: try SpatialTransform(translation: position),
            createdAt: created,
            updatedAt: created,
            provenance: fixtureProvenance
        )
    }

    private func hvac(type: HVACType, at position: SIMD3<Float>) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type,
            transform: try SpatialTransform(translation: position),
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: created,
            updatedAt: created,
            provenance: fixtureProvenance
        )
    }

    private func wall(center: SIMD3<Float>, width: Float, height: Float, rotation: simd_quatf) throws -> RoomSurface {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(center, 1)
        return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    /// The demo room's 4 walls: 8 m (X) by 6 m (Z) by 3 m (Y), floor at y = 0, centered on the origin.
    private func demoRoomGeometry() throws -> RoomGeometry {
        let identity = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        let walls = [
            try wall(center: SIMD3(0, 1.5, -3), width: 8, height: 3, rotation: identity),
            try wall(center: SIMD3(0, 1.5, 3), width: 8, height: 3, rotation: simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0))),
            try wall(center: SIMD3(4, 1.5, 0), width: 6, height: 3, rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0))),
            try wall(center: SIMD3(-4, 1.5, 0), width: 6, height: 3, rotation: simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))),
        ]
        return RoomGeometry(source: .fixture, surfaces: walls, capturedAt: created)
    }

    func testNearestSupplyReturnAndVentDistances() throws {
        let target = try sampler(at: SIMD3(0, 1, 0))
        let supply = try hvac(type: .supply, at: SIMD3(3, 1, 4))
        let returnVent = try hvac(type: .returnAir, at: SIMD3(0, 1, -2))
        let annotations = RoomAnnotations(roomID: UUID(), samplers: [target], hvac: [supply, returnVent])

        let metrics = DerivedMetrics.samplerMetrics(for: target, annotations: annotations, geometry: nil)

        XCTAssertEqual(try XCTUnwrap(metrics.nearestSupplyMeters), 5, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(metrics.nearestReturnMeters), 2, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(metrics.nearestVentMeters), 2, accuracy: 1e-4)
    }

    func testNoHVACGivesNilDistances() throws {
        let target = try sampler(at: SIMD3(0, 1, 0))
        let annotations = RoomAnnotations(roomID: UUID(), samplers: [target])

        let metrics = DerivedMetrics.samplerMetrics(for: target, annotations: annotations, geometry: nil)

        XCTAssertNil(metrics.nearestSupplyMeters)
        XCTAssertNil(metrics.nearestReturnMeters)
        XCTAssertNil(metrics.nearestVentMeters)
    }

    func testNoGeometryGivesNilHeightAboveFloor() throws {
        let target = try sampler(at: SIMD3(0, 1, 0))
        let annotations = RoomAnnotations(roomID: UUID(), samplers: [target])

        let metrics = DerivedMetrics.samplerMetrics(for: target, annotations: annotations, geometry: nil)

        XCTAssertNil(metrics.heightAboveFloorMeters)
    }

    func testDemoSamplerAE104HeightAboveFloor() throws {
        let ae104 = try sampler(at: SIMD3(1.0, 0.95, 0.5), samplerID: "AE-104")
        let annotations = RoomAnnotations(roomID: UUID(), samplers: [ae104])
        let geometry = try demoRoomGeometry()

        let metrics = DerivedMetrics.samplerMetrics(for: ae104, annotations: annotations, geometry: geometry)

        XCTAssertEqual(try XCTUnwrap(metrics.heightAboveFloorMeters), 0.95, accuracy: 1e-4)
    }

    func testNearestWallDistanceInDemoRoom() throws {
        let target = try sampler(at: SIMD3(3, 1, 0))
        let annotations = RoomAnnotations(roomID: UUID(), samplers: [target])
        let geometry = try demoRoomGeometry()

        let metrics = DerivedMetrics.samplerMetrics(for: target, annotations: annotations, geometry: geometry)

        XCTAssertEqual(try XCTUnwrap(metrics.nearestWallMeters), 1.0, accuracy: 1e-4)
    }

    func testSupplyToReturnDistances() throws {
        let supplyA = try hvac(type: .supply, at: SIMD3(-2.5, 3, 0))
        let supplyB = try hvac(type: .supply, at: SIMD3(1.5, 3, 1.5))
        let returnVent = try hvac(type: .returnAir, at: SIMD3(3.99, 2.4, -2.0))
        let annotations = RoomAnnotations(roomID: UUID(), hvac: [supplyA, supplyB, returnVent])

        let distances = DerivedMetrics.supplyToReturnDistances(annotations: annotations)

        XCTAssertEqual(distances.count, 2)
        XCTAssertTrue(distances.allSatisfy { $0.returnID == returnVent.id })
        XCTAssertTrue(distances.contains { $0.supplyID == supplyA.id })
        XCTAssertTrue(distances.contains { $0.supplyID == supplyB.id })
    }

    func testSupplyToReturnDistancesEmptyWhenNoHVAC() {
        let annotations = RoomAnnotations(roomID: UUID())
        XCTAssertTrue(DerivedMetrics.supplyToReturnDistances(annotations: annotations).isEmpty)
    }
}
