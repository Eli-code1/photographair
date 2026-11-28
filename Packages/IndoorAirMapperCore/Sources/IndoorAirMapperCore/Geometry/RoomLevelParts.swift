import Foundation
import simd

/// Task 142 (audit VENT-4, VENT-5, VENT-6): the level parts of the floor and the ceiling that ARKit's mesh measured, for
/// the vent search's room rules (`VentRoomHeights`). RoomPlan reports one floor rectangle and no ceiling, so a lowered part
/// of a ceiling (a soffit, a dropped section), a vault, or a raised part of a floor (a platform, a step) shows only in the
/// mesh. Points face up for the floor and down for the ceiling, one per surface in each cell of a coarse grid on the floor
/// plan, in the same numbers as the level points (the scan's frame). Saved with them in level-points.json
/// (`LevelPointsFile.parts`), taken from the same meshes at the same moments.
public struct RoomLevelParts: Equatable, Sendable {
    /// One point per surface per cell of this size, a fifth of the least area a part needs (`smallestPartSquareMeters`).
    public static let gridMeters: Float = 0.2
    /// The coarser grids for a room with more than `mostPointsEach` points on either side at 0.2 m.
    static let coarserGrids: [Float] = [0.3, 0.4, 0.5]
    /// Up to 4,000 points per side (160 square meters at 0.2 m), so the parts add under 200 kB to the file.
    public static let mostPointsEach = 4_000
    /// A floor part (a platform, a step, a stage) lies at most this high above the floor: the top of the furniture band
    /// the vent scorer uses. Up-facing surfaces higher than that are tops of things, never a floor.
    public static let highestFloorPartMeters: Float = HVACDetectionConstants.furnitureHeightRangeMeters.upperBound
    /// A ceiling part lies at least this high above the floor under it: 6 ft 4 in, the least headroom building codes
    /// allow under a beam, a duct or a soffit (International Residential Code R305.1). The underside of a range hood, a
    /// shelf or a counter is lower.
    public static let lowestCeilingPartMeters: Float = 1.93

    public var gridMeters: Float
    /// Up-facing level points from just under the floor to `highestFloorPartMeters` above it.
    public var floorPoints: [SIMD3<Float>]
    /// Down-facing level points at least `lowestCeilingPartMeters` above the floor.
    public var ceilingPoints: [SIMD3<Float>]

    public init(gridMeters: Float = RoomLevelParts.gridMeters, floorPoints: [SIMD3<Float>], ceilingPoints: [SIMD3<Float>]) {
        self.gridMeters = gridMeters
        self.floorPoints = floorPoints
        self.ceilingPoints = ceilingPoints
    }

    public var isEmpty: Bool { floorPoints.isEmpty && ceilingPoints.isEmpty }

    /// The level parts of `meshes` (the scan's numbers) that lie in `room`, its floor being the floor they are measured
    /// from. Nil when the mesh has none.
    public static func take(from meshes: [LevelPointsMesh], room: LevelPointsRoom) -> RoomLevelParts? {
        let faces = levelFaces(of: meshes)
        var grid = gridMeters
        var parts = fill(faces, room: room, gridMeters: grid)
        for coarser in coarserGrids where max(parts.floorPoints.count, parts.ceilingPoints.count) > mostPointsEach {
            grid = coarser
            parts = fill(faces, room: room, gridMeters: grid)
        }
        func thinned(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
            guard points.count > mostPointsEach else { return points }
            let every = (points.count + mostPointsEach - 1) / mostPointsEach
            return stride(from: 0, to: points.count, by: every).map { points[$0] }
        }
        parts.floorPoints = thinned(parts.floorPoints)
        parts.ceilingPoints = thinned(parts.ceilingPoints)
        return parts.isEmpty ? nil : parts
    }

    /// The level faces of the meshes in world numbers, facing up (`up`) or down, within `LevelPoints.steepestTiltDegrees`.
    static func levelFaces(of meshes: [LevelPointsMesh]) -> (up: [LevelPoints.LevelFace], down: [LevelPoints.LevelFace]) {
        var up: [LevelPoints.LevelFace] = []
        var down: [LevelPoints.LevelFace] = []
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
            for face in 0..<(mesh.faces.count / 3) {
                let i = Int(mesh.faces[face * 3]), j = Int(mesh.faces[face * 3 + 1]), k = Int(mesh.faces[face * 3 + 2])
                guard i < world.count, j < world.count, k < world.count, i != j, j != k, i != k else { continue }
                let a = world[i], b = world[j], c = world[k]
                guard [a, b, c].allSatisfy(isFinite) else { continue }
                var normal = simd_cross(b - a, c - a)
                if hasNormals {
                    let given = turn * (mesh.normals[i] + mesh.normals[j] + mesh.normals[k])
                    if simd_dot(normal, given) < 0 { normal = -normal }
                }
                if LevelPoints.isLevel(normal: normal) {
                    up.append(LevelPoints.LevelFace(a: a, b: b, c: c, normal: simd_normalize(normal)))
                } else if LevelPoints.isLevel(normal: -normal) {
                    // The face's plane is the same either way; `cellMiddles` needs the normal's upward side.
                    down.append(LevelPoints.LevelFace(a: a, b: b, c: c, normal: simd_normalize(-normal)))
                }
            }
        }
        return (up, down)
    }

    static func fill(_ faces: (up: [LevelPoints.LevelFace], down: [LevelPoints.LevelFace]), room: LevelPointsRoom, gridMeters grid: Float) -> RoomLevelParts {
        let tolerance = LevelPoints.bandToleranceMeters
        let floorBand = (room.floorY - HVACDetectionConstants.roomSurfaceDistanceMeters)...(room.floorY + highestFloorPartMeters + tolerance)
        let ceilingFrom = room.floorY + lowestCeilingPartMeters - tolerance
        func points(of faces: [LevelPoints.LevelFace], keep: (Float) -> Bool) -> [SIMD3<Float>] {
            var kept = LevelPoints.KeptPoints(gridMeters: grid)
            for face in faces {
                guard let cells = LevelPoints.cellMiddles(inside: face, gridMeters: grid) else { continue }
                for point in cells.isEmpty ? [(face.a + face.b + face.c) / 3] : cells {
                    guard keep(point.y), kept.isNew(point) else { continue }
                    guard room.holds(point) else {
                        kept.setAside(point)
                        continue
                    }
                    kept.keep(point)
                }
            }
            return kept.points
        }
        return RoomLevelParts(
            gridMeters: grid,
            floorPoints: points(of: faces.up) { floorBand.contains($0) },
            ceilingPoints: points(of: faces.down) { $0 >= ceilingFrom }
        )
    }

    private static func isFinite(_ point: SIMD3<Float>) -> Bool {
        [point.x, point.y, point.z].allSatisfy { $0.isFinite && abs($0) < 10_000 }
    }
}

/// Task 142: the parts looked up around a spot. Fix round 1 (review 1, I1): a part is the connected surface at one
/// height reached from the spot, cell by cell (each of the 8 neighbors of a cell holding a point within
/// `sameHeightMeters` of that height), and it counts when it covers at least `smallestPartSquareMeters`: more than a
/// hood (about 0.4 to 0.7 square meters) or a shelf, as much as a narrow bulkhead (0.4 by 2.5 m). So a slot diffuser in
/// a narrow bulkhead counts, where rays from the spot needed room on every side.
struct RoomLevelPartsIndex: Sendable {
    static let smallestPartSquareMeters: Float = 1.0
    /// Two points of one level part: within half the rules' own reach of a surface.
    static let sameHeightMeters: Float = HVACDetectionConstants.roomSurfaceDistanceMeters / 2
    /// The mesh measured a ceiling around a spot when it has a point this far from the spot's edge or nearer: the
    /// room a person needs to stand (`MonitorPlacementRoom.standingRoomMeters`).
    static var measuredReachMeters: Float { MonitorPlacementRoom.standingRoomMeters }

    let gridMeters: Float
    private let floorCells: [SIMD2<Int32>: [Float]]
    private let ceilingCells: [SIMD2<Int32>: [Float]]

    init?(_ parts: RoomLevelParts?) {
        guard let parts, !parts.isEmpty, parts.gridMeters.isFinite, parts.gridMeters > 0 else { return nil }
        gridMeters = parts.gridMeters
        func cells(_ points: [SIMD3<Float>]) -> [SIMD2<Int32>: [Float]] {
            var cells: [SIMD2<Int32>: [Float]] = [:]
            for point in points where point.x.isFinite && point.y.isFinite && point.z.isFinite {
                cells[Self.cell(point, grid: parts.gridMeters), default: []].append(point.y)
            }
            return cells
        }
        floorCells = cells(parts.floorPoints)
        ceilingCells = cells(parts.ceilingPoints)
    }

    /// A part found around a spot: its height and the middles of its cells seen from above (x, z).
    struct Part {
        var height: Float
        var cellMiddles: [SIMD2<Float>]
    }

    private static func cell(_ point: SIMD3<Float>, grid: Float) -> SIMD2<Int32> {
        SIMD2(Int32((point.x / grid).rounded(.down)), Int32((point.z / grid).rounded(.down)))
    }

    private func middle(of cell: SIMD2<Int32>) -> SIMD2<Float> {
        SIMD2((Float(cell.x) + 0.5) * gridMeters, (Float(cell.y) + 0.5) * gridMeters)
    }

    /// The floor parts at the spot (`radius` from its middle to its edge), from `lowest` to `highest`.
    func floorParts(around center: SIMD3<Float>, radius: Float, from lowest: Float, to highest: Float) -> [Part] {
        parts(in: floorCells, around: center, radius: radius, from: lowest, to: highest)
    }

    /// The ceiling parts at the spot, from `lowest` to `highest`.
    func ceilingParts(around center: SIMD3<Float>, radius: Float, from lowest: Float, to highest: Float) -> [Part] {
        parts(in: ceilingCells, around: center, radius: radius, from: lowest, to: highest)
    }

    /// Fix round 1 (review 1, C1): whether the mesh measured any ceiling around the spot, at any height. Then the mesh
    /// says where the ceiling is there, and no wall top does.
    func measuredACeiling(around center: SIMD3<Float>, radius: Float) -> Bool {
        !cells(near: center, within: max(radius, 0) + Self.measuredReachMeters).allSatisfy { (ceilingCells[$0] ?? []).isEmpty }
    }

    /// The cells whose middle is within `distance` of the spot seen from above.
    private func cells(near center: SIMD3<Float>, within distance: Float) -> [SIMD2<Int32>] {
        guard center.x.isFinite, center.z.isFinite, distance.isFinite else { return [] }
        let flat = SIMD2(center.x, center.z)
        let middleCell = Self.cell(center, grid: gridMeters)
        let reach = Int32((distance / gridMeters).rounded(.up)) + 1
        var found: [SIMD2<Int32>] = []
        for i in (middleCell.x - reach)...(middleCell.x + reach) {
            for k in (middleCell.y - reach)...(middleCell.y + reach) {
                let cell = SIMD2(i, k)
                if simd_distance(middle(of: cell), flat) <= distance { found.append(cell) }
            }
        }
        return found
    }

    /// Every part from `lowest` to `highest` that the spot's own cells (out one cell past its edge) reach, at least
    /// `smallestPartSquareMeters` large.
    private func parts(in cells: [SIMD2<Int32>: [Float]], around center: SIMD3<Float>, radius: Float, from lowest: Float, to highest: Float) -> [Part] {
        guard !cells.isEmpty, lowest <= highest, radius.isFinite else { return [] }
        let seeds = self.cells(near: center, within: max(radius, 0) + gridMeters)
        let tried = seeds.flatMap { cells[$0] ?? [] }.filter { $0 >= lowest && $0 <= highest }.sorted()
        let needed = Int((Self.smallestPartSquareMeters / (gridMeters * gridMeters)).rounded(.up))
        var found: [Part] = []
        var filled: [Float] = []
        for height in tried where !filled.contains(where: { abs($0 - height) <= Self.sameHeightMeters }) {
            filled.append(height)
            func holds(_ cell: SIMD2<Int32>) -> Bool { (cells[cell] ?? []).contains { abs($0 - height) <= Self.sameHeightMeters } }
            var reached = Set(seeds.filter(holds))
            var waiting = Array(reached)
            while let cell = waiting.popLast() {
                for di in Int32(-1)...1 {
                    for dk in Int32(-1)...1 where di != 0 || dk != 0 {
                        let next = SIMD2(cell.x + di, cell.y + dk)
                        if !reached.contains(next), holds(next) {
                            reached.insert(next)
                            waiting.append(next)
                        }
                    }
                }
            }
            if reached.count >= needed {
                found.append(Part(height: height, cellMiddles: reached.map(middle(of:))))
            }
        }
        return found
    }
}
