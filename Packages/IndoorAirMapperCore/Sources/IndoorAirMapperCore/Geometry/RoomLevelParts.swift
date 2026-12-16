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

    /// The area both lists cover: a point per surface per cell of `gridMeters`.
    public var squareMeters: Double {
        Double(floorPoints.count + ceilingPoints.count) * Double(gridMeters) * Double(gridMeters)
    }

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
/// height, cell by cell (each of the 8 neighbors of a cell holding a point within `sameHeightMeters`), and the rules
/// count it by its area. Fix round 2 (review 2, N1): the parts are labeled once, when the index is made (once per room,
/// when the parts are read), so a lookup only reads the labels of the spot's own cells and one cell around them, the
/// same few cells in any room. N3: each part also knows whether a square `narrowPartMeters` across fits in it.
struct RoomLevelPartsIndex: Sendable {
    static let smallestPartSquareMeters: Float = 1.0
    /// Two points of one level part: within half the rules' own reach of a surface.
    static let sameHeightMeters: Float = HVACDetectionConstants.roomSurfaceDistanceMeters / 2
    /// A part in which no square this wide fits is narrow (a bulkhead, a shelf).
    static let narrowPartMeters: Float = 0.6
    /// The line review of 2026-12-16: no room reaches this far from the scan's origin, and the parts are never taken on a
    /// grid finer than this (0.2 to 0.5 m). A damaged file past either would overflow the cell numbers and stop the app.
    static let farthestMeters: Float = 10_000
    static let finestGridMeters: Float = 0.05
    /// A lookup reaches at most this far around a spot (a vent is far smaller), so a damaged size can't overflow the
    /// cell numbers or sweep without end.
    static let farthestReachMeters: Float = 5

    /// One labeled part: its height (the mean of its points), its area, whether it is narrow, and the middles of its
    /// cells seen from above (x, z).
    struct Part: Sendable {
        var id: Int
        var height: Float
        var squareMeters: Float
        var isNarrow: Bool
        var cellMiddles: [SIMD2<Float>]
    }

    /// The parts of one side (the floor or the ceiling) and, for each cell, the heights in it with the part each is of.
    struct Side: Sendable {
        var parts: [Part]
        var cells: [SIMD2<Int32>: [(height: Float, part: Int)]]
    }

    let gridMeters: Float
    let floor: Side
    let ceiling: Side

    init?(_ parts: RoomLevelParts?) {
        guard let parts, !parts.isEmpty, parts.gridMeters.isFinite, parts.gridMeters >= Self.finestGridMeters else { return nil }
        gridMeters = parts.gridMeters
        floor = Self.label(parts.floorPoints, grid: parts.gridMeters)
        ceiling = Self.label(parts.ceilingPoints, grid: parts.gridMeters)
    }

    static func cell(_ point: SIMD3<Float>, grid: Float) -> SIMD2<Int32> {
        SIMD2(Int32((point.x / grid).rounded(.down)), Int32((point.z / grid).rounded(.down)))
    }

    /// A point a room can have: finite, and within `farthestMeters` of the origin on the floor plan.
    static func isInReach(_ point: SIMD3<Float>) -> Bool {
        point.y.isFinite && point.x.isFinite && point.z.isFinite && abs(point.x) < farthestMeters && abs(point.z) < farthestMeters
    }

    func middle(of cell: SIMD2<Int32>) -> SIMD2<Float> {
        SIMD2((Float(cell.x) + 0.5) * gridMeters, (Float(cell.y) + 0.5) * gridMeters)
    }

    /// Labels the connected parts once: union-find over every point, joining points of neighboring cells within
    /// `sameHeightMeters`.
    private static func label(_ points: [SIMD3<Float>], grid: Float) -> Side {
        var nodes: [(cell: SIMD2<Int32>, height: Float)] = []
        var byCell: [SIMD2<Int32>: [Int]] = [:]
        for point in points where isInReach(point) {
            let cell = Self.cell(point, grid: grid)
            byCell[cell, default: []].append(nodes.count)
            nodes.append((cell, point.y))
        }
        var parent = Array(0..<nodes.count)
        func root(_ node: Int) -> Int {
            var node = node
            while parent[node] != node {
                parent[node] = parent[parent[node]]
                node = parent[node]
            }
            return node
        }
        let forward: [SIMD2<Int32>] = [SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, -1)]
        for (index, node) in nodes.enumerated() {
            for step in forward {
                for other in byCell[node.cell &+ step] ?? [] where abs(nodes[other].height - node.height) <= sameHeightMeters {
                    let a = root(index), b = root(other)
                    if a != b { parent[a] = b }
                }
            }
        }
        var idOfRoot: [Int: Int] = [:]
        var members: [[Int]] = []
        for index in nodes.indices {
            let r = root(index)
            if let id = idOfRoot[r] {
                members[id].append(index)
            } else {
                idOfRoot[r] = members.count
                members.append([index])
            }
        }
        var cells: [SIMD2<Int32>: [(height: Float, part: Int)]] = [:]
        var made: [Part] = []
        let block = max(Int32((narrowPartMeters / grid).rounded(.up)), 1)
        for (id, list) in members.enumerated() {
            let own = Set(list.map { nodes[$0].cell })
            for index in list { cells[nodes[index].cell, default: []].append((nodes[index].height, id)) }
            // Wide when a block of cells `narrowPartMeters` across lies wholly in the part.
            let isWide = own.contains { corner in
                (0..<block).allSatisfy { i in (0..<block).allSatisfy { k in own.contains(SIMD2(corner.x + i, corner.y + k)) } }
            }
            let height = list.map { nodes[$0].height }.reduce(0, +) / Float(list.count)
            made.append(Part(id: id, height: height, squareMeters: Float(own.count) * grid * grid, isNarrow: !isWide,
                             cellMiddles: own.map { SIMD2((Float($0.x) + 0.5) * grid, (Float($0.y) + 0.5) * grid) }))
        }
        return Side(parts: made, cells: cells)
    }

    /// The spot's own cells and, with `oneAround`, one cell around them: the cell it is in and the cells whose middle is
    /// within its `radius` (plus a cell).
    func cells(around center: SIMD3<Float>, radius: Float, oneAround: Bool = true) -> [SIMD2<Int32>] {
        let distance = min(max(radius, 0), Self.farthestReachMeters) + (oneAround ? gridMeters : 0)
        guard Self.isInReach(center), distance.isFinite else { return [] }
        let flat = SIMD2(center.x, center.z)
        let middleCell = Self.cell(center, grid: gridMeters)
        let reach = Int32((distance / gridMeters).rounded(.up)) + 1
        var found: [SIMD2<Int32>] = [middleCell]
        for i in (middleCell.x - reach)...(middleCell.x + reach) {
            for k in (middleCell.y - reach)...(middleCell.y + reach) {
                let cell = SIMD2(i, k)
                if cell != middleCell, simd_distance(middle(of: cell), flat) <= distance { found.append(cell) }
            }
        }
        return found
    }

    /// The parts of `side` at the spot from `lowest` to `highest`, each once.
    func parts(of side: Side, around center: SIMD3<Float>, radius: Float, from lowest: Float, to highest: Float) -> [Part] {
        guard lowest <= highest else { return [] }
        var ids: Set<Int> = []
        for cell in cells(around: center, radius: radius) {
            for node in side.cells[cell] ?? [] where node.height >= lowest && node.height <= highest { ids.insert(node.part) }
        }
        return ids.sorted().map { side.parts[$0] }
    }

    /// Fix round 2 (review 2, N2): the mesh measured a ceiling over the spot's own cells higher than `height`: what a
    /// hanging light has (the real ceiling over it) and a diffuser in a soffit doesn't. Its own cells only, so the
    /// open ceiling beside a soffit doesn't count.
    func measuredACeiling(around center: SIMD3<Float>, radius: Float, above height: Float) -> Bool {
        cells(around: center, radius: radius, oneAround: false).contains { (ceiling.cells[$0] ?? []).contains { $0.height > height } }
    }
}
