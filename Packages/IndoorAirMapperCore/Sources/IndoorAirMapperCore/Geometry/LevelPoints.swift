import Foundation
import simd

/// Task 129 (F1 of the AR testing plan): one mesh of ARKit's scene reconstruction (an `ARMeshAnchor`), copied out of
/// ARKit into plain numbers. The vertices and normals are in the anchor's own numbers; `transform` takes them into the
/// session's world, which is the scan's frame while the place is held.
public struct LevelPointsMesh: Equatable, Sendable {
    public var transform: simd_float4x4
    public var vertices: [SIMD3<Float>]
    /// One per vertex, pointing out of the surface. Empty when the mesh has none: then the winding says which side a
    /// face looks at (counter-clockwise seen from that side).
    public var normals: [SIMD3<Float>]
    /// Three vertex indices per face.
    public var faces: [UInt32]

    public init(transform: simd_float4x4, vertices: [SIMD3<Float>], normals: [SIMD3<Float>], faces: [UInt32]) {
        self.transform = transform
        self.vertices = vertices
        self.normals = normals
        self.faces = faces
    }
}

/// The points of level surfaces taken from the meshes, with what the record line says about them.
public struct LevelPointsTake: Equatable, Sendable {
    public var points: [SIMD3<Float>]
    /// The spacing of the points on the floor plan.
    public var gridMeters: Float
    /// Whole faces read from all meshes.
    public var faceCount: Int
    /// Faces that point up within `LevelPoints.steepestTiltDegrees` and gave at least one point in the band.
    public var levelFaceCount: Int
}

/// Which mesh faces are level surfaces 0.3 to 1.6 m above the floor (tables, desks, counters, sills, seats, shelves),
/// and the points on them, about one every 2 cm on the floor plan. Offline checks compare these with RoomPlan's furniture
/// boxes where the green CO2 spot is drawn (check C5 of the AR testing plan). Nothing in the app reads them.
///
/// Each level face is filled with the middles of the 2 cm cells of the floor plan that lie inside it (a face too small to
/// hold one gives its own middle), at the face's height there. A cell keeps one point per surface: a point closer than a
/// cell in height to one already kept in its cell is the same surface seen again (two anchors overlap), while a shelf
/// over a desk keeps both. A room with more than `mostPoints` at 2 cm is filled again at 3 cm, then 4 cm, and so on,
/// so the file stays a few hundred kB.
public enum LevelPoints {
    public static let lowestAboveFloorMeters: Float = 0.3
    public static let highestAboveFloorMeters: Float = 1.6
    public static let steepestTiltDegrees: Float = 10
    public static let gridMeters: Float = 0.02
    /// About 500 kB of file.
    public static let mostPoints = 25_000
    /// The coarser grids for a room with more tops than `mostPoints` holds at 2 cm.
    static let coarserGrids: [Float] = [0.03, 0.04, 0.05, 0.06, 0.08, 0.10]
    /// A millimeter of give at the ends of the band, so a top at exactly 0.3 m is kept whatever the float rounding.
    static let bandToleranceMeters: Float = 0.001
    /// A face that would hold more cells than this is not a piece of furniture (a broken face); it is skipped.
    static let mostCellsPerFace = 250_000

    private static let leastUpComponent = cos(steepestTiltDegrees * .pi / 180)

    /// True when `normal` points up within `steepestTiltDegrees`. Its length does not matter.
    public static func isLevel(normal: SIMD3<Float>) -> Bool {
        let length = simd_length(normal)
        guard length.isFinite, length > 0 else { return false }
        return normal.y / length >= leastUpComponent
    }

    /// The level points of `meshes` in the world, `floorY` being the floor's height in the same numbers.
    public static func take(from meshes: [LevelPointsMesh], floorY: Float) -> LevelPointsTake {
        let faces = levelFaces(of: meshes)
        var take = fill(faces.level, floorY: floorY, gridMeters: gridMeters)
        for grid in coarserGrids where take.points.count > mostPoints {
            take = fill(faces.level, floorY: floorY, gridMeters: grid)
        }
        take.faceCount = faces.count
        return take
    }

    /// A face in world numbers with its upward normal.
    struct LevelFace {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var c: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    static func levelFaces(of meshes: [LevelPointsMesh]) -> (level: [LevelFace], count: Int) {
        var level: [LevelFace] = []
        var count = 0
        for mesh in meshes {
            let world = mesh.vertices.map { vertex -> SIMD3<Float> in
                let moved = mesh.transform * SIMD4(vertex, 1)
                return SIMD3(moved.x, moved.y, moved.z)
            }
            let hasNormals = mesh.normals.count == mesh.vertices.count
            let turn = simd_float3x3(
                SIMD3(mesh.transform.columns.0.x, mesh.transform.columns.0.y, mesh.transform.columns.0.z),
                SIMD3(mesh.transform.columns.1.x, mesh.transform.columns.1.y, mesh.transform.columns.1.z),
                SIMD3(mesh.transform.columns.2.x, mesh.transform.columns.2.y, mesh.transform.columns.2.z)
            )
            let faceTotal = mesh.faces.count / 3
            count += faceTotal
            for face in 0..<faceTotal {
                let i = Int(mesh.faces[face * 3]), j = Int(mesh.faces[face * 3 + 1]), k = Int(mesh.faces[face * 3 + 2])
                guard i < world.count, j < world.count, k < world.count, i != j, j != k, i != k else { continue }
                let a = world[i], b = world[j], c = world[k]
                guard isFinite(a), isFinite(b), isFinite(c) else { continue }
                var normal = simd_cross(b - a, c - a)
                if hasNormals {
                    let given = turn * (mesh.normals[i] + mesh.normals[j] + mesh.normals[k])
                    if simd_dot(normal, given) < 0 { normal = -normal }
                }
                guard isLevel(normal: normal) else { continue }
                level.append(LevelFace(a: a, b: b, c: c, normal: simd_normalize(normal)))
            }
        }
        return (level, count)
    }

    static func fill(_ faces: [LevelFace], floorY: Float, gridMeters grid: Float) -> LevelPointsTake {
        let lowest = floorY + lowestAboveFloorMeters - bandToleranceMeters
        let highest = floorY + highestAboveFloorMeters + bandToleranceMeters
        var kept = KeptPoints(gridMeters: grid)
        var levelFaceCount = 0
        for face in faces {
            guard max(face.a.y, face.b.y, face.c.y) >= lowest, min(face.a.y, face.b.y, face.c.y) <= highest else { continue }
            var gave = false
            func offer(_ point: SIMD3<Float>) {
                guard point.y >= lowest, point.y <= highest else { return }
                gave = true
                kept.offer(point)
            }
            let cells = cellMiddles(inside: face, gridMeters: grid)
            if cells.isEmpty {
                offer((face.a + face.b + face.c) / 3)
            } else {
                cells.forEach(offer)
            }
            if gave { levelFaceCount += 1 }
        }
        return LevelPointsTake(points: kept.points, gridMeters: grid, faceCount: 0, levelFaceCount: levelFaceCount)
    }

    /// The middles of the grid's cells that lie inside the face seen from above, at the face's height there.
    static func cellMiddles(inside face: LevelFace, gridMeters grid: Float) -> [SIMD3<Float>] {
        let xs = [face.a.x, face.b.x, face.c.x], zs = [face.a.z, face.b.z, face.c.z]
        let firstI = Int((xs.min()! / grid - 0.5).rounded(.up)), lastI = Int((xs.max()! / grid - 0.5).rounded(.down))
        let firstK = Int((zs.min()! / grid - 0.5).rounded(.up)), lastK = Int((zs.max()! / grid - 0.5).rounded(.down))
        guard firstI <= lastI, firstK <= lastK, (lastI - firstI + 1) * (lastK - firstK + 1) <= mostCellsPerFace else { return [] }
        // Edge tests on the floor plan; a point on an edge counts, the cell's middle is never twice in one surface.
        func side(_ p: SIMD2<Float>, _ q: SIMD2<Float>, _ r: SIMD2<Float>) -> Float {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        let a = SIMD2(face.a.x, face.a.z), b = SIMD2(face.b.x, face.b.z), c = SIMD2(face.c.x, face.c.z)
        let area = side(a, b, c)
        guard area != 0 else { return [] }
        let give = -abs(area) * 1e-5
        var middles: [SIMD3<Float>] = []
        for i in firstI...lastI {
            let x = (Float(i) + 0.5) * grid
            for k in firstK...lastK {
                let z = (Float(k) + 0.5) * grid
                let p = SIMD2(x, z)
                let u = side(b, c, p) * area.sign.signum, v = side(c, a, p) * area.sign.signum, w = side(a, b, p) * area.sign.signum
                guard u >= give, v >= give, w >= give else { continue }
                // The face's plane: normal . (point - a) = 0.
                let y = face.a.y - (face.normal.x * (x - face.a.x) + face.normal.z * (z - face.a.z)) / face.normal.y
                middles.append(SIMD3(x, y, z))
            }
        }
        return middles
    }

    /// A point ARKit could have measured: finite and within 10 km of the origin.
    private static func isFinite(_ point: SIMD3<Float>) -> Bool {
        [point.x, point.y, point.z].allSatisfy { $0.isFinite && abs($0) < 10_000 }
    }

    /// One point per surface in each cell of the floor plan, in the order they were offered.
    struct KeptPoints {
        let gridMeters: Float
        private(set) var points: [SIMD3<Float>] = []
        private var heights: [SIMD2<Int32>: [Float]] = [:]

        init(gridMeters: Float) {
            self.gridMeters = gridMeters
        }

        mutating func offer(_ point: SIMD3<Float>) {
            let cell = SIMD2(Int32((point.x / gridMeters).rounded(.down)), Int32((point.z / gridMeters).rounded(.down)))
            let seen = heights[cell, default: []]
            guard !seen.contains(where: { abs($0 - point.y) < gridMeters }) else { return }
            heights[cell] = seen + [point.y]
            points.append(point)
        }
    }
}

private extension FloatingPointSign {
    /// 1 for plus, -1 for minus.
    var signum: Float { self == .minus ? -1 : 1 }
}
