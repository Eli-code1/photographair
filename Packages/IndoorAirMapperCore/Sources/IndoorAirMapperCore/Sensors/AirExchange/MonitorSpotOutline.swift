import Foundation
import simd

/// Task b96: the slowly moving dashed line around each good patch for the CO2 sensor. The owner (2026-11-08): "if you
/// could have an animated dashed line or something like around some good places via AR overlay that might be
/// helpful." The line follows the patch's real edge (the union of its grid cells, not its box), each hole inside a
/// patch is a loop of its own, and the marked spot of a room with no good patch gets a small ring. The camera draws
/// each outline as one flat ribbon mesh; only a texture offset moves, so nothing is rebuilt while it runs.
public enum MonitorSpotOutline {
    /// One grid cell of a top: `column` along the top's local x, `row` along its local z.
    public struct Cell: Hashable, Sendable {
        public var column: Int
        public var row: Int

        public init(column: Int, row: Int) {
            self.column = column
            self.row = row
        }
    }

    /// The ribbon is 2 cm wide, centred on the edge.
    public static let widthMeters: Float = 0.02
    /// Each dash is 8 cm long with a 6 cm gap after it, so the edge reads from across a room.
    public static let dashMeters: Float = 0.08
    public static let gapMeters: Float = 0.06
    /// The dashes move along the edge about one dash length a second, like marching ants: slow and calm.
    public static let speedMetersPerSecond: Float = 0.08
    /// The marked spot (no good patch in the room) gets a ring this wide across.
    public static let ringDiameterMeters: Float = 0.15
    /// The corners of the marked spot's ring: enough that it reads as round.
    static let ringCorners = 48
    /// 3 mm above the green fill (which lies `MonitorPlacementSpots.drawingLiftMeters` up), so the two flat meshes
    /// never flicker into each other. The same occlusion hides both.
    public static let liftMeters: Float = MonitorPlacementSpots.drawingLiftMeters + 0.003

    /// The length of one dash and its gap.
    public static var periodMeters: Float { dashMeters + gapMeters }

    /// The edge of `cells` as closed loops of grid corners (corner (c, r) is the near corner of cell (c, r)). Each
    /// loop walks with the cells on its left (taking column as rightward and row as upward), so a patch's outer edge
    /// turns one way and each hole the other. Only the corners where the edge turns are kept. Cells touching only at
    /// a corner are not joined, as the patches aren't. Loops come in the order of their lowest row, then their
    /// leftmost corner on it, so a patch's outer edge comes before its holes.
    public static func loops(of cells: Set<Cell>) -> [[SIMD2<Int>]] {
        // Every side of a cell that no other cell shares, as a step with the cell on its left.
        var steps: [SIMD2<Int>: [SIMD2<Int>]] = [:]
        func add(_ from: SIMD2<Int>, _ direction: SIMD2<Int>) { steps[from, default: []].append(direction) }
        for cell in cells {
            let c = cell.column
            let r = cell.row
            if !cells.contains(Cell(column: c, row: r - 1)) { add(SIMD2(c, r), SIMD2(1, 0)) }
            if !cells.contains(Cell(column: c + 1, row: r)) { add(SIMD2(c + 1, r), SIMD2(0, 1)) }
            if !cells.contains(Cell(column: c, row: r + 1)) { add(SIMD2(c + 1, r + 1), SIMD2(-1, 0)) }
            if !cells.contains(Cell(column: c - 1, row: r)) { add(SIMD2(c, r + 1), SIMD2(0, -1)) }
        }
        let starts = steps.keys.sorted { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }
        var loops: [[SIMD2<Int>]] = []
        for start in starts {
            while let first = steps[start]?.first {
                take(first, from: start, in: &steps)
                // Walk until back at the start, keeping where the way turns.
                var corners: [SIMD2<Int>] = []
                var here = start &+ first
                var heading = first
                while here != start {
                    guard let next = nextStep(from: here, heading: heading, in: steps) else { break }
                    take(next, from: here, in: &steps)
                    if next != heading { corners.append(here) }
                    heading = next
                    here = here &+ next
                }
                // Back at the start: a corner there too when the last step turns into the first.
                if heading != first { corners.append(start) }
                // Begin at the start corner, so a loop reads from its lowest, leftmost corner.
                if let index = corners.firstIndex(of: start) {
                    corners = Array(corners[index...] + corners[..<index])
                }
                if !corners.isEmpty { loops.append(corners) }
            }
        }
        return loops
    }

    /// At a corner where the edge touches itself (two cells meeting only there), the left turn keeps each patch's
    /// own side; then straight on; then right.
    private static func nextStep(from point: SIMD2<Int>, heading: SIMD2<Int>, in steps: [SIMD2<Int>: [SIMD2<Int>]]) -> SIMD2<Int>? {
        guard let choices = steps[point], !choices.isEmpty else { return nil }
        let left = SIMD2(-heading.y, heading.x)
        let right = SIMD2(heading.y, -heading.x)
        return [left, heading, right].first(where: choices.contains)
    }

    private static func take(_ direction: SIMD2<Int>, from point: SIMD2<Int>, in steps: inout [SIMD2<Int>: [SIMD2<Int>]]) {
        guard let index = steps[point]?.firstIndex(of: direction) else { return }
        steps[point]?.remove(at: index)
        if steps[point]?.isEmpty == true { steps[point] = nil }
    }

    /// The texture's offset along the edge, in dash periods, `seconds` after the outline was first drawn: the dashes
    /// move forward along each loop at `speedMetersPerSecond`. Between 0 and 1, so it stays exact in a long session.
    public static func textureOffset(atSeconds seconds: Double) -> Float {
        guard seconds.isFinite else { return 0 }
        let periods = -seconds * Double(speedMetersPerSecond) / Double(periodMeters)
        let wrapped = periods - periods.rounded(.down)
        return wrapped < 1 ? Float(wrapped) : 0
    }
}

/// Task b96: what the camera draws for one patch's outline (or the marked spot's ring), as one mesh: a flat ribbon
/// `MonitorSpotOutline.widthMeters` wide along every loop, centred on the edge and facing up, lifted
/// `MonitorSpotOutline.liftMeters` above the top. Its texture's u counts dash periods along the loop (a whole number
/// around each loop, so the dashes meet at the seam), and v runs 0 to 1 across the ribbon.
public struct MonitorSpotOutlineDrawing: Equatable, Sendable {
    /// The top; nil for the marked spot on the floor.
    public var objectID: UUID?
    /// The best patch, or the marked spot: drawn a little stronger.
    public var isBest: Bool
    /// In the room's scan, where the check measures.
    public var positions: [SIMD3<Float>]
    public var textureCoordinates: [SIMD2<Float>]
    /// Three indices into `positions` per triangle, facing up.
    public var triangles: [UInt32]
    /// The length of the edge it follows, every loop together.
    public var lengthMeters: Float

    init(objectID: UUID?, isBest: Bool) {
        self.objectID = objectID
        self.isBest = isBest
        positions = []
        textureCoordinates = []
        triangles = []
        lengthMeters = 0
    }

    /// One closed loop on a level top, as a ribbon with mitred corners.
    mutating func addLoop(_ loop: [SIMD3<Float>]) {
        let count = loop.count
        guard count >= 3, loop.allSatisfy(SpatialMath.isFinite) else { return }
        var lengths: [Float] = []
        for index in 0..<count {
            lengths.append(simd_distance(loop[index], loop[(index + 1) % count]))
        }
        let length = lengths.reduce(0, +)
        guard length > 1e-5 else { return }
        let period = MonitorSpotOutline.periodMeters
        let dashes = max(1, (length / period).rounded())
        let perMeter = dashes / length
        let halfWidth = MonitorSpotOutline.widthMeters / 2
        let lift = SIMD3<Float>(0, MonitorSpotOutline.liftMeters, 0)
        /// The level way across the edge at a point, to its left seen from above, scaled for the mitre.
        func across(_ index: Int) -> SIMD3<Float> {
            let previous = loop[(index + count - 1) % count]
            let here = loop[index]
            let next = loop[(index + 1) % count]
            let inward = level(here - previous)
            let outward = level(next - here)
            let leftIn = SIMD3(inward.z, 0, -inward.x)
            let leftOut = SIMD3(outward.z, 0, -outward.x)
            let sum = leftIn + leftOut
            guard simd_length(sum) > 1e-6 else { return leftOut }
            let mitre = simd_normalize(sum)
            // No more than twice as far out as the ribbon is wide, at a sharp turn.
            let reach = 1 / max(simd_dot(mitre, leftOut), 0.5)
            return mitre * reach
        }
        let first = UInt32(positions.count)
        var walked: Float = 0
        // One pair per corner, and the first corner again at the end, so the seam has u at the whole number.
        for step in 0...count {
            let index = step % count
            let side = across(index) * halfWidth
            let u = walked * perMeter
            positions.append(loop[index] + lift + side)
            positions.append(loop[index] + lift - side)
            textureCoordinates.append(SIMD2(u, 0))
            textureCoordinates.append(SIMD2(u, 1))
            if step < count { walked += lengths[index] }
        }
        for step in 0..<UInt32(count) {
            let a = first + 2 * step
            let quad = [a, a + 1, a + 3, a + 2]
            addFacingUp(quad[0], quad[1], quad[2])
            addFacingUp(quad[0], quad[2], quad[3])
        }
        lengthMeters += length
    }

    private mutating func addFacingUp(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let normal = simd_cross(positions[Int(b)] - positions[Int(a)], positions[Int(c)] - positions[Int(a)])
        triangles += normal.y >= 0 ? [a, b, c] : [a, c, b]
    }

    private func level(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        return simd_length(flat) > 1e-9 ? simd_normalize(flat) : SIMD3(1, 0, 0)
    }
}

extension MonitorPlacementSpots {
    /// One outline per patch, in the order of `patches`, then the marked spot's ring.
    public var outlineDrawings: [MonitorSpotOutlineDrawing] {
        var drawings: [MonitorSpotOutlineDrawing] = []
        for patch in patches {
            var drawing = MonitorSpotOutlineDrawing(objectID: patch.objectID, isBest: patch.isBest)
            patch.outline.forEach { drawing.addLoop($0) }
            if !drawing.triangles.isEmpty { drawings.append(drawing) }
        }
        // Task 122: no dashed ring on the floor.
        if let fallback, !fallback.isOnTheFloor {
            var drawing = MonitorSpotOutlineDrawing(objectID: fallback.objectID, isBest: true)
            let middle = fallback.rectangle.transform.position
            let radius = MonitorSpotOutline.ringDiameterMeters / 2
            let corners = MonitorSpotOutline.ringCorners
            // A circle's corners lie on it; the ribbon's middle runs a hair inside, about the same length.
            drawing.addLoop((0..<corners).map { index in
                let angle = 2 * Float.pi * Float(index) / Float(corners)
                return middle + SIMD3(radius * cos(angle), 0, radius * sin(angle))
            })
            if !drawing.triangles.isEmpty { drawings.append(drawing) }
        }
        return drawings
    }
}
