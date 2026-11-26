import Foundation
import simd

/// Task 108 (build 98, the owner: "the green box was way above the table"): the green for the CO2 sensor lies on the
/// real top the LiDAR measures now, not on the scan's furniture box. RoomPlan draws every table and cabinet as a rough
/// box: in the owner's bathroom the vanity's box top was 9 cm under the real counter, and a box that holds what stands
/// on a table, or two pieces joined, puts its top above the real one. Before this the patches were drawn 2 cm over
/// the box top while the guide's ring and see-through sensor stood on the live top, so the two could be far apart.
///
/// The scan still says where a top is and which parts of it pass the rules (`MonitorPlacementSpots`). Its height comes
/// from live readings: level surfaces the session's raycasts meet over the top's own footprint, within
/// `searchMeters` of the box top. A top is found once readings at `placesToAgree` different places agree within
/// `agreeMeters`; it is then drawn at their middle height. Until then it isn't drawn at all, and a top found too low or
/// too high for a sensor (`MonitorPlacementCheck.headHeightMeters.lowerBound` to `highestTopMeters` above the floor)
/// is never drawn. The marked spot on the floor of a room with no tops stays where it is: it lies on the floor the
/// position check measured.
///
/// The readings come from the camera screen through `Raycasting` (the Place button's raycasts): a ray straight down
/// over a point of the green, a ray from the camera to a point of the green in view, and the aim itself. Nothing here
/// touches the session, and nothing it reads is stored.
public struct MonitorSpotLiveTops: Equatable, Sendable {
    /// What is known of one top.
    public enum State: Equatable, Sendable {
        /// No agreeing readings yet: not drawn.
        case looking
        /// Drawn at this height, in the scan's numbers.
        case found(y: Float)
        /// The real top is lower than a sensor should sit (under 0.5 m): never drawn.
        case tooLow(y: Float)
        /// The real top is higher than a person can see and reach (over 1.5 m): never drawn.
        case tooHigh(y: Float)

        public var drawnY: Float? {
            if case .found(let y) = self { return y }
            return nil
        }

        public var isRefused: Bool {
            switch self {
            case .tooLow, .tooHigh: return true
            case .looking, .found: return false
            }
        }

        /// For the flight recorder only.
        public var name: String {
            switch self {
            case .looking: return "looking"
            case .found: return "found"
            case .tooLow: return "tooLow"
            case .tooHigh: return "tooHigh"
            }
        }
    }

    /// One look the camera screen should take for a top.
    public struct Probe: Equatable, Sendable {
        public var objectID: UUID
        /// A point of the green on the scan's top, in the scan's numbers. A ray from the camera may aim at it.
        public var point: SIMD3<Float>
        /// The start of a ray straight down through `point`, above the highest real top that still counts.
        public var downOrigin: SIMD3<Float>
    }

    /// A live surface counts for a top when it lies this far above or below the box top at most. The review of
    /// 2026-11-25 (relocation-rethink.md, option F) asked for about 20 cm; the owner's counter was 9 cm off. A guess
    /// about RoomPlan's boxes, not tuned to a room.
    public static let searchMeters: Float = 0.2
    /// A level surface: its normal is this close to straight up.
    public static let levelNormalY: Float = 0.9
    /// Readings at different places agree within this. A level table reads within a few millimetres; a book on it
    /// doesn't agree with the table round it.
    public static let agreeMeters: Float = 0.02
    /// Places are 5 cm squares of the room, as the spots' own grid; one reading per square is kept, the newest.
    public static let placeMeters: Float = 0.05
    /// A top is found once this many places agree, so one thing standing on it can't set its height.
    public static let placesToAgree = 2
    /// The newest readings of a top kept, one per place.
    public static let keptPlaces = 12
    /// Probe points per top, spread over its green.
    public static let probePointsPerTop = 6
    /// The camera screen takes a probe at most this often.
    public static let secondsBetweenProbes: TimeInterval = 0.1
    /// A top found already is read again at most this often, so the green follows a better reading.
    public static let secondsBetweenRereads: TimeInterval = 1
    /// The drawn height moves only when the readings move this much, so the green doesn't shimmer.
    public static let redrawMeters: Float = 0.01

    private struct Top: Equatable, Sendable {
        var objectID: UUID
        /// The box top, in the scan's numbers.
        var scanTopY: Float
        var matrix: simd_float4x4
        var halfSize: SIMD2<Float>
        var probePoints: [SIMD3<Float>]
        var nextPoint = 0
        var readings: [Place: Float] = [:]
        var order: [Place] = []
        var state: State = .looking
        var lastProbeAt: TimeInterval = -.infinity

        static func == (lhs: Top, rhs: Top) -> Bool {
            lhs.objectID == rhs.objectID && lhs.state == rhs.state && lhs.readings == rhs.readings
        }

        /// Seen from above, the point lies over this top's box (any height).
        func isOver(_ point: SIMD3<Float>) -> Bool {
            let local = matrix.inverse * SIMD4<Float>(point, 1)
            let edge: Float = 1e-4
            return abs(local.x) <= halfSize.x + edge && abs(local.z) <= halfSize.y + edge
        }
    }

    private struct Place: Hashable, Sendable {
        var x: Int
        var z: Int
    }

    private var tops: [Top]
    private let floorY: Float?
    private var lastProbeAt: TimeInterval = -.infinity
    private var nextTop = 0

    /// `geometry` is the room the spots were found in: its floor judges whether a live top is too low or too high,
    /// and its objects give each top's footprint.
    public init(spots: MonitorPlacementSpots, geometry: RoomGeometry?) {
        floorY = geometry?.floorY
        var points: [UUID: [SIMD3<Float>]] = [:]
        var order: [UUID] = []
        func add(_ id: UUID, _ more: [SIMD3<Float>]) {
            if points[id] == nil { order.append(id) }
            points[id, default: []] += more
        }
        for patch in spots.patches { add(patch.objectID, patch.points) }
        if let fallback = spots.fallback, let id = fallback.objectID { add(id, [fallback.position]) }
        let objects = Dictionary((geometry?.objects ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        tops = order.compactMap { id in
            guard let object = objects[id], let grid = TopGrid(object), let first = points[id]?.first else { return nil }
            return Top(objectID: id, scanTopY: first.y, matrix: grid.matrix, halfSize: SIMD2(grid.size.x, grid.size.z) / 2,
                       probePoints: Self.spread(points[id] ?? [], count: Self.probePointsPerTop))
        }
    }

    /// What is known of the top of `objectID`; `.looking` for one this doesn't follow.
    public func state(of objectID: UUID) -> State {
        tops.first { $0.objectID == objectID }?.state ?? .looking
    }

    /// Every top this follows, in the spots' order.
    public var objectIDs: [UUID] { tops.map(\.objectID) }

    /// Every top has a drawn height or was refused: nothing more to look for than rereads.
    public var isSettled: Bool { tops.allSatisfy { $0.state != .looking } }

    /// The next look to take now, or nil while it isn't time. Tops still looked for come first, in turn; a found top is
    /// read again at most once a second; a refused one is read again in turn too, so a better reading can bring it.
    public mutating func nextProbe(at now: TimeInterval) -> Probe? {
        guard !tops.isEmpty, now - lastProbeAt >= Self.secondsBetweenProbes - 1e-9 else { return nil }
        let count = tops.count
        let looking = (0..<count).map { (nextTop + $0) % count }.first { tops[$0].state == .looking }
        let reread = (0..<count).map { (nextTop + $0) % count }
            .first { tops[$0].state != .looking && now - tops[$0].lastProbeAt >= Self.secondsBetweenRereads - 1e-9 }
        guard let index = looking ?? reread, !tops[index].probePoints.isEmpty else { return nil }
        lastProbeAt = now
        nextTop = (index + 1) % count
        var top = tops[index]
        let point = top.probePoints[top.nextPoint % top.probePoints.count]
        top.nextPoint += 1
        top.lastProbeAt = now
        tops[index] = top
        return Probe(objectID: top.objectID, point: point,
                     downOrigin: SIMD3(point.x, top.scanTopY + Self.searchMeters + 0.05, point.z))
    }

    /// A live reading: where a raycast met a surface and the surface's normal. It counts for the top whose box it lies
    /// over, seen from above, and whose box top is nearest within `searchMeters`; a surface that isn't level, or that
    /// lies over no top, is left out. Returns true when what is drawn changes (a top found, refused, or moved by
    /// `redrawMeters` or more).
    @discardableResult
    public mutating func read(_ position: SIMD3<Float>, normal: SIMD3<Float>?) -> Bool {
        guard SpatialMath.isFinite(position), let normal, SpatialMath.isFinite(normal), simd_length(normal) > 0,
              simd_normalize(normal).y >= Self.levelNormalY else { return false }
        let candidates = tops.indices.filter { tops[$0].isOver(position) && abs(position.y - tops[$0].scanTopY) <= Self.searchMeters + 1e-5 }
        guard let index = candidates.min(by: { abs(position.y - tops[$0].scanTopY) < abs(position.y - tops[$1].scanTopY) }) else { return false }
        var top = tops[index]
        let place = Place(x: Int((position.x / Self.placeMeters).rounded()), z: Int((position.z / Self.placeMeters).rounded()))
        if top.readings[place] == nil {
            top.order.append(place)
        } else {
            top.order.removeAll { $0 == place }
            top.order.append(place)
        }
        top.readings[place] = position.y
        while top.order.count > Self.keptPlaces {
            top.readings[top.order.removeFirst()] = nil
        }
        let before = top.state
        top.state = judged(top)
        tops[index] = top
        return before != top.state
    }

    /// The spots as the camera draws them: a patch whose top is found is lifted onto its live top (its rectangles, its
    /// points, its outline); one still looked for or refused keeps its place in the list (the guide's targets count on
    /// it) with nothing to draw or aim at. The marked spot on a top is lifted or hidden the same way; the one on the
    /// floor stays as it is.
    public func shown(_ spots: MonitorPlacementSpots) -> MonitorPlacementSpots {
        var hidden = 0
        let patches = spots.patches.map { patch -> MonitorPlacementPatch in
            guard let y = state(of: patch.objectID).drawnY else {
                hidden += 1
                var empty = patch
                empty.rectangles = []
                empty.outline = []
                return empty
            }
            return patch.lifted(by: y - patch.topY)
        }
        var fallback = spots.fallback
        if let marked = spots.fallback, let id = marked.objectID {
            if let y = state(of: id).drawnY {
                fallback = marked.lifted(by: y - marked.position.y)
            } else {
                hidden += 1
                fallback = nil
            }
        }
        return MonitorPlacementSpots(patches: patches, fallback: fallback, hiddenUntilTheirTopIsSeen: hidden)
    }

    /// The height the agreeing readings give, and whether it suits a sensor.
    private func judged(_ top: Top) -> State {
        let heights = top.readings.values.sorted()
        // The largest group of places within `agreeMeters` of each other, its middle height.
        var best: [Float] = []
        var start = 0
        for end in heights.indices {
            while heights[end] - heights[start] > Self.agreeMeters + 1e-6 { start += 1 }
            if end - start + 1 > best.count { best = Array(heights[start...end]) }
        }
        // Too few places agree yet: what was known stays.
        guard best.count >= Self.placesToAgree else { return top.state }
        let half = best.count / 2
        let middle = best.count % 2 == 1 ? best[half] : (best[half - 1] + best[half]) / 2
        if let floorY {
            // To the millimetre, as `MonitorPlacementSpots.reachableTops` judges the box.
            let height = ((middle - floorY) * 1000).rounded() / 1000
            if height < Float(MonitorPlacementCheck.headHeightMeters.lowerBound) { return .tooLow(y: middle) }
            if height > MonitorPlacementSpots.highestTopMeters { return .tooHigh(y: middle) }
        }
        if let drawn = top.state.drawnY, abs(drawn - middle) < Self.redrawMeters { return top.state }
        return .found(y: middle)
    }

    /// Up to `count` points spread over `points`: the one nearest their middle first, then each time the one farthest
    /// from those chosen.
    static func spread(_ points: [SIMD3<Float>], count: Int) -> [SIMD3<Float>] {
        guard !points.isEmpty, count > 0 else { return [] }
        let middle = points.reduce(SIMD3<Float>(repeating: 0), +) / Float(points.count)
        var chosen = [points.min { simd_distance($0, middle) < simd_distance($1, middle) }!]
        while chosen.count < min(count, points.count) {
            let next = points.max { a, b in
                chosen.map { simd_distance($0, a) }.min()! < chosen.map { simd_distance($0, b) }.min()!
            }!
            guard chosen.map({ simd_distance($0, next) }).min()! > 1e-4 else { break }
            chosen.append(next)
        }
        return chosen
    }
}

extension MonitorPlacementPatch {
    /// The same patch `dy` higher.
    func lifted(by dy: Float) -> MonitorPlacementPatch {
        guard dy != 0 else { return self }
        var patch = self
        let up = SIMD3<Float>(0, dy, 0)
        patch.topY += dy
        patch.rectangles = rectangles.map { $0.lifted(by: dy) }
        patch.points = points.map { $0 + up }
        patch.outline = outline.map { $0.map { $0 + up } }
        return patch
    }
}

extension MonitorPlacementPatch.Rectangle {
    func lifted(by dy: Float) -> MonitorPlacementPatch.Rectangle {
        var matrix = transform.simdMatrix
        matrix.columns.3.y += dy
        guard let lifted = try? SpatialTransform(validating: matrix) else { return self }
        var rectangle = self
        rectangle.transform = lifted
        return rectangle
    }
}

extension MonitorPlacementSpots.Fallback {
    func lifted(by dy: Float) -> MonitorPlacementSpots.Fallback {
        guard dy != 0 else { return self }
        var fallback = self
        fallback.position.y += dy
        fallback.rectangle = rectangle.lifted(by: dy)
        return fallback
    }
}
