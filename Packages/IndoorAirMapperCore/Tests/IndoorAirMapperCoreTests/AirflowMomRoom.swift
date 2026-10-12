import Foundation
import simd
@testable import IndoorAirMapperCore

/// Task 68: the room "Mom" of review C (Q6), rebuilt from the numbers of its scan, rounded to a tenth of a
/// millimeter. An L of about 7.1 by 4.0 m with the corner x > 1.15, z > -1.0 cut out, the floor at y = -1.207 and
/// walls 2.43 m high. A massage chair that RoomPlan calls a sofa stands at (0.61, -0.58). The supply is a floor
/// register 0.27 by 0.16 m at (2.09, -1.05), 0.09 m above the floor and 4 cm from the wall z = -1.01; the return
/// is a wall grille 0.36 by 0.28 m on the wall x = 1.15, 2.24 m above the floor, facing -x. Doors, the window
/// and the openings are left out: they lie in the walls and change nothing here.
enum AirflowMomRoom {
    static let floorY: Float = -1.2068

    private static func surface(_ kind: SurfaceKind, _ matrix: [Float], _ width: Float, _ height: Float) throws -> RoomSurface {
        RoomSurface(kind: kind, transform: try SpatialTransform(matrix: matrix), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    private static func object(_ category: String, _ matrix: [Float], _ size: SIMD3<Float>) throws -> RoomObject {
        RoomObject(category: category, transform: try SpatialTransform(matrix: matrix), dimensions: CodableVector3(size))
    }

    static func geometry() throws -> RoomGeometry {
        let surfaces = [
            try surface(.wall, [0.9999, 0, 0.0111, 0, 0, 1, 0, 0, -0.0111, 0, 0.9999, 0, -0.4369, 0.0082, -3.0012, 1], 7.0626, 2.43),
            try surface(.wall, [0.0111, 0, -0.9999, 0, 0, 1, 0, 0, 0.9999, 0, 0.0111, 0, -3.99, 0.0082, -1.0621, 1], 3.957, 2.43),
            try surface(.wall, [-0.0111, 0, 0.9999, 0, 0, 1, 0, 0, -0.9999, 0, -0.0111, 0, 1.1473, 0.0082, -0.0223, 1], 1.9918, 2.43),
            try surface(.wall, [-0.0111, 0, 0.9999, 0, 0, 1, 0, 0, -0.9999, 0, -0.0111, 0, 3.0833, 0.0082, -1.9794, 1], 1.9652, 2.43),
            try surface(.wall, [-0.9999, 0, -0.0111, 0, 0, 1, 0, 0, 0.0111, 0, -0.9999, 0, 1.0691, 0.0082, 0.9728, 1], 0.1343, 2.43),
            try surface(.wall, [-0.9999, 0, -0.0111, 0, 0, 1, 0, 0, 0.0111, 0, -0.9999, 0, 2.1153, 0.0082, -1.0075, 1], 1.9141, 2.43),
            try surface(.wall, [-0.9999, 0, -0.0111, 0, 0, 1, 0, 0, 0.0111, 0, -0.9999, 0, -1.4379, 0.0082, 0.9449, 1], 5.1485, 2.43),
            try surface(.floor, [-0.9999, 0, -0.0111, 0, -0.0111, 0, 0.9999, 0, 0, 1, 0, 0, -0.4502, -1.2068, -1.0227, 1], 7.1478, 3.957),
        ]
        let objects = [
            try object("sofa", [-0.9999, 0, -0.0111, 0, 0, 1, 0, 0, 0.0111, 0, -0.9999, 0, 0.607, -0.6715, -0.5761, 1], SIMD3(0.9414, 1.0706, 1.1548)),
            try object("storage", [0.9999, 0, 0.0111, 0, 0, 1, 0, 0, -0.0111, 0, 0.9999, 0, -0.3344, -0.4958, -2.7494, 1], SIMD3(0.8951, 1.4219, 0.5013)),
            try object("bed", [0.0111, 0, -0.9999, 0, 0, 1, 0, 0, 0.9999, 0, 0.0111, 0, -2.8925, -0.8595, -1.1506, 1], SIMD3(1.9878, 0.6946, 2.1929)),
            try object("chair", [0.9421, 0, 0.3353, 0, 0, 1, 0, 0, -0.3353, 0, 0.9421, 0, 1.7733, -0.7118, -2.4555, 1], SIMD3(0.5774, 0.99, 0.6978)),
            try object("storage", [0.0111, 0, -0.9999, 0, 0, 1, 0, 0, 0.9999, 0, 0.0111, 0, -3.7546, -0.8867, 0.2223, 1], SIMD3(0.6465, 0.6402, 0.4992)),
            try object("storage", [0.0111, 0, -0.9999, 0, 0, 1, 0, 0, 0.9999, 0, 0.0111, 0, -3.7456, -0.8627, -2.3929, 1], SIMD3(0.5518, 0.6881, 0.4591)),
            try object("table", [-0.0111, 0, 0.9999, 0, 0, 1, 0, 0, -0.9999, 0, -0.0111, 0, 2.7787, -0.8189, -2.2341, 1], SIMD3(1.221, 0.7758, 0.6147)),
        ]
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: AirflowTestRooms.date)
    }

    static let supplyID = UUID(uuidString: "68000000-0000-4000-8000-000000000001")!
    static let returnID = UUID(uuidString: "68000000-0000-4000-8000-000000000002")!

    private static func vent(_ id: UUID, _ type: HVACType, _ matrix: [Float], width: Double, height: Double, normal: SIMD3<Float>) throws -> HVACAnnotation {
        let date = AirflowTestRooms.date
        return HVACAnnotation(
            id: id,
            type: type,
            transform: try SpatialTransform(matrix: matrix),
            widthMeters: width,
            heightMeters: height,
            surfaceNormal: CodableVector3(normal),
            direction: nil,
            dischargePattern: .unknown,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: date,
            updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    /// The floor register at the foot of the wall z = -1.01.
    static func supply() throws -> HVACAnnotation {
        try vent(supplyID, .supply, [0.9999, 0, -0.0113, 0, -0.0113, 0, -0.9999, 0, 0, 1, 0, 0, 2.0858, -1.1171, -1.0533, 1], width: 0.2684, height: 0.1551, normal: SIMD3(0, 1, 0))
    }

    /// The high wall grille, 2.15 m above the supply and 1.38 m from it seen from above.
    static func returnGrille() throws -> HVACAnnotation {
        try vent(returnID, .returnAir, [-0.0398, 0.0672, 0.9969, 0, 0.0109, 0.9977, -0.0668, 0, -0.9991, 0.0082, -0.0405, 0, 1.1302, 1.0343, -0.0534, 1], width: 0.3621, height: 0.2812, normal: SIMD3(-0.9991, 0.0082, -0.0405))
    }

    /// The estimate as the owner had it: detail More, pathways on.
    static func input() throws -> AirflowInput {
        AirflowInput(geometry: try geometry(), hvac: [try supply(), try returnGrille()], settings: AirflowSettings(detail: .more), includeStreamlines: true)
    }
}
