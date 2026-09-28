import Foundation
import XCTest
import simd
@testable import IndoorAirMapperCore

/// Small synthetic rooms for airflow tests. Rooms are axis aligned, centered on the origin in X and Z,
/// with the floor at y = 0, so expected directions can be reasoned about by hand.
enum AirflowTestRooms {
    static let date = Date(timeIntervalSince1970: 1_800_000_000)

    /// A vertical rectangle whose normal is the world direction reached by turning +Z about +Y by `yaw`.
    /// yaw 0 faces +Z, pi/2 faces +X, -pi/2 faces -X, pi faces -Z.
    static func verticalSurface(_ kind: SurfaceKind, center: SIMD3<Float>, width: Float, height: Float, yaw: Float, doorIsOpen: Bool? = nil) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)))
        matrix.columns.3 = SIMD4<Float>(center, 1)
        return RoomSurface(kind: kind, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: height, z: 0), doorIsOpen: doorIsOpen)
    }

    /// Four inward facing walls plus a floor. X spans -width/2...width/2, Z spans -length/2...length/2, Y spans 0...height.
    static func boxSurfaces(width: Float, length: Float, height: Float) throws -> [RoomSurface] {
        let halfWidth = width / 2
        let halfLength = length / 2
        let midHeight = height / 2
        var floorMatrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        floorMatrix.columns.3 = SIMD4<Float>(0, 0, 0, 1)
        let floor = RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floorMatrix), dimensions: CodableVector3(x: width, y: length, z: 0))
        return [
            try verticalSurface(.wall, center: SIMD3(0, midHeight, -halfLength), width: width, height: height, yaw: 0),
            try verticalSurface(.wall, center: SIMD3(0, midHeight, halfLength), width: width, height: height, yaw: .pi),
            try verticalSurface(.wall, center: SIMD3(-halfWidth, midHeight, 0), width: length, height: height, yaw: .pi / 2),
            try verticalSurface(.wall, center: SIMD3(halfWidth, midHeight, 0), width: length, height: height, yaw: -.pi / 2),
            floor,
        ]
    }

    /// The 8 x 6 x 3 m room from the spec §105 sanity tests.
    static func standardRoom(extraSurfaces: [RoomSurface] = [], objects: [RoomObject] = []) throws -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: try boxSurfaces(width: 8, length: 6, height: 3) + extraSurfaces, objects: objects, capturedAt: date)
    }

    /// A full height partition across the standard room at x = 0, facing +X.
    static func partitionAtXZero() throws -> RoomSurface {
        try verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 6, height: 3, yaw: .pi / 2)
    }

    static func object(_ category: String, center: SIMD3<Float>, size: SIMD3<Float>) throws -> RoomObject {
        RoomObject(category: category, transform: try SpatialTransform(translation: center), dimensions: CodableVector3(size))
    }

    static func vent(
        _ type: HVACType,
        at position: SIMD3<Float>,
        pattern: DischargePattern = .unknown,
        direction: SIMD3<Float>? = nil,
        surfaceNormal: SIMD3<Float>? = SIMD3(0, -1, 0)
    ) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type,
            transform: try SpatialTransform(translation: position),
            widthMeters: 0.6,
            heightMeters: 0.6,
            surfaceNormal: surfaceNormal.map(CodableVector3.init),
            direction: direction.map(CodableVector3.init),
            dischargePattern: pattern,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: date,
            updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    /// Supply on the left throwing toward +X, return on the right, both 2.5 m up (spec §105).
    static func leftSupplyRightReturn() throws -> [HVACAnnotation] {
        [
            try vent(.supply, at: SIMD3(-3, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0)),
            try vent(.returnAir, at: SIMD3(3, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
    }

    /// A stand-in for the Task 3 demo classroom so this module's tests do not depend on it:
    /// a 9 x 7 x 3 m room with an open door, desks, a tall cabinet, two ceiling supplies, a return, and an exhaust.
    static func classroomInput() throws -> AirflowInput {
        let door = try verticalSurface(.door, center: SIMD3(4.5, 1.0, 2.5), width: 0.9, height: 2.0, yaw: -.pi / 2, doorIsOpen: true)
        let window = try verticalSurface(.window, center: SIMD3(0, 1.6, -3.5), width: 2.0, height: 1.2, yaw: 0)
        let objects = [
            try object("table", center: SIMD3(-2, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8)),
            try object("table", center: SIMD3(1, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8)),
            try object("storage", center: SIMD3(-4.1, 1.0, -2.5), size: SIMD3(0.6, 2.0, 1.2)),
            try object("chair", center: SIMD3(0, 0.45, 1.5), size: SIMD3(0.5, 0.9, 0.5)),
        ]
        let geometry = RoomGeometry(
            source: .fixture,
            surfaces: try boxSurfaces(width: 9, length: 7, height: 3) + [door, window],
            objects: objects,
            capturedAt: date
        )
        let hvac = [
            try vent(.supply, at: SIMD3(-2.5, 3, -1.5), pattern: .fourWay),
            try vent(.supply, at: SIMD3(1.5, 3, 1.5), pattern: .downward),
            try vent(.returnAir, at: SIMD3(3.5, 3, -2), surfaceNormal: SIMD3(0, -1, 0)),
            try vent(.exhaust, at: SIMD3(-4.5, 2.4, 3), surfaceNormal: SIMD3(1, 0, 0)),
        ]
        return AirflowInput(geometry: geometry, hvac: hvac, includeStreamlines: true)
    }

    /// The work an estimate does, counted instead of timed so a busy machine cannot fail a test: trace steps
    /// (one per point of every traced pathway, drawn or not) and grid samples (one per grid position). The limit
    /// for each is what the design allows, every try traced to the full length: each seed once plus once more per
    /// outlet (a missing outlet's retry), each seed's drift again through a way point, and per supply twice its
    /// most fan lines as branch tries; every grid position sampled once.
    static func work(of input: AirflowInput) throws -> (steps: Int, stepLimit: Int, samples: Int, sampleLimit: Int) {
        let estimator = QualitativeAirflowEstimator()
        let traced = StreamlineGenerator.pathways(input: input, estimator: estimator).traced
        let seeds = input.hvac.map { AirflowPathwaySeeds.supplySeeds(for: $0).count }.reduce(0, +)
        let maximumPoints = Int((AirflowConstants.streamlineMaximumLengthMeters / AirflowConstants.streamlineStepMeters).rounded()) + 1
        let space = try XCTUnwrap(input.geometry.flatMap(AirflowSpace.init))
        let positions = AirflowDirectionGrid.positions(from: space.bounds.minimum.x, to: space.bounds.maximum.x).count
            * AirflowDirectionGrid.positions(from: space.bounds.minimum.z, to: space.bounds.maximum.z).count
        let estimate = try estimator.estimate(input)
        let samples = (estimate.gridArrows?.count ?? 0) + (estimate.notEstimatedMarks?.count ?? 0)
        let outlets = input.hvac.filter(AirflowVents.isSink).count
        let supplies = input.hvac.filter { $0.type == .supply }.count
        let tries = seeds * (2 + outlets) + supplies * 2 * AirflowConstants.driftLinesPerSupplyMore
        return (traced.map(\.points.count).reduce(0, +), tries * maximumPoints, samples, positions)
    }
}
