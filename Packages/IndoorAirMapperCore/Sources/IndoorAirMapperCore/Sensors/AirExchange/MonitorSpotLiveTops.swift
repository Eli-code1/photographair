import Foundation
import simd

/// Task 108 (build 98, the owner: "the green box was way above the table"): the green for the CO2 sensor lies on the
/// real top the LiDAR measures now, not on the scan's furniture box. RoomPlan draws every table and cabinet as a rough
/// box: in the owner's bathroom the vanity's box top was 9 cm under the real counter, and a box that holds what stands
/// on a table, or two pieces joined, puts its top above the real one. Before this the patches were drawn 2 cm over
/// the box top while the guide's ring and see-through sensor stood on the live top, so the two could be far apart.
///
/// The scan still says where a top is and which parts of it pass the rules (`MonitorPlacementSpots`). Its height comes
/// from live readings: level surfaces the session's raycasts meet over the top's own green (its patches' rectangles
/// seen from above, so never over a sink or a stove cut out of it), within `searchMeters` of the box top.
///
/// The review of task 108 (M1): things stand on tops, nothing real lies under a top inside its own green. So a height
/// counts only when readings agree within `agreeMeters` at `placesToAgree` places at least `apartMeters` apart by
/// distance, at least one of them a look of this type's own (the aim alone can rest on anything), and the LOWEST such
/// group is the top. A monitor riser, a stack of books or the sensor itself stands higher than the table round it, so
/// it never wins once the table is read. A group that lies by a sink or a stove (`cutOutMarginMeters`) and under the
/// box top is the basin and is left out. Until a top is found it isn't drawn; a top found too low or too high for a
/// sensor (`MonitorPlacementCheck.headHeightMeters.lowerBound` to `highestTopMeters` above the floor) is never drawn
/// and is no green waiting to show (review S2). A top whose real surface can't be found (a glass top, a box far off)
/// is drawn on its box after `giveUpSeconds` with its green in view (review S5). The marked spot on the floor of a
/// room with no tops stays where it is: it lies on the floor the position check measured.
///
/// The readings come from the camera screen through `Raycasting` (the Place button's raycasts): a ray from the camera
/// to a point of the green in view, else one straight down over it, and the aim itself. A top is looked at until
/// it is found (or refused) and each of its points was looked at `probeRounds` times, then no more (review S5). Nothing
/// here touches the session, and nothing it reads is stored.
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
        /// Review S5: no real surface was found with the green in view for `giveUpSeconds`: drawn on the scan's box
        /// top, as before task 108.
        case onTheBox(y: Float)

        /// The height the green is drawn at, nil while it isn't drawn.
        public var drawnY: Float? {
            switch self {
            case .found(let y), .onTheBox(let y): return y
            case .looking, .tooLow, .tooHigh: return nil
            }
        }

        public var isRefused: Bool {
            switch self {
            case .tooLow, .tooHigh: return true
            case .looking, .found, .onTheBox: return false
            }
        }

        /// For the flight recorder only.
        public var name: String {
            switch self {
            case .looking: return "looking"
            case .found: return "found"
            case .tooLow: return "tooLow"
            case .tooHigh: return "tooHigh"
            case .onTheBox: return "onTheBox"
            }
        }
    }

    /// Where a reading came from.
    public enum Source: Equatable, Sendable {
        /// A look this type asked for (`nextProbe`), or the guide's own ray straight down under its spot.
        case probe
        /// The aim in the middle of the screen: it can rest on anything the person looks at.
        case aim
    }

    /// One look the camera screen should take for a top.
    public struct Probe: Equatable, Sendable {
        public var objectID: UUID
        /// A point of the green on the scan's top, in the scan's numbers. A ray from the camera may aim at it.
        public var point: SIMD3<Float>
        /// The start of a ray straight down through `point`, above the highest real top that still counts.
        public var downOrigin: SIMD3<Float>
    }

    /// Review S3: what the readings were taken in. When any of it changes during the visit, or the room's position
    /// is checked and passes again, the readings start again (`startAgain`): readings of the old position would hold
    /// the green off by the change.
    public struct Frame: Equatable, Sendable {
        public var stamp: FrameStamp
        public var trueFloorShiftMeters: Double
        /// How often the origin was moved by more than the quiet limits (the marker putting it back, a correction).
        public var originMoves: Int

        public init(stamp: FrameStamp, trueFloorShiftMeters: Double, originMoves: Int) {
            self.stamp = stamp
            self.trueFloorShiftMeters = trueFloorShiftMeters
            self.originMoves = originMoves
        }

        public static func startsAgain(from old: Frame?, to new: Frame, verifiedAgain: Bool) -> Bool {
            if verifiedAgain { return true }
            guard let old else { return false }
            return old != new
        }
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
    /// Review M1: agreeing places must lie this far apart by distance, seen from above, so a book, a riser's corner or
    /// the sensor (about 10 cm across) can't make a top. On a green too small for it, a little less than its points
    /// allow (`apartMeters(for:)`).
    public static let apartMeters: Float = 0.15
    /// Review M1: a top is found once this many places that far apart agree.
    public static let placesToAgree = 3
    /// A new reading this close to a kept one of the same kind, seen from above, takes its place: the aim resting on
    /// one spot is one place.
    public static let sameSpotMeters: Float = 0.03
    /// The newest readings of a top kept: its own looks, and the aim's (fewer, so the aim can't push its looks out).
    public static let keptProbeReadings = 18
    public static let keptAimReadings = 6
    /// Probe points per top, spread over its green.
    public static let probePointsPerTop = 8
    /// Review S5: a top is looked at until it is found and each of its points was looked at this many times.
    public static let probeRounds = 2
    /// The camera screen takes a probe at most this often.
    public static let secondsBetweenProbes: TimeInterval = 0.1
    /// Review S5: a top not found after this long with its green in view is drawn on its box.
    public static let giveUpSeconds: TimeInterval = 8
    /// The drawn height moves only when the readings move this much, so the green doesn't shimmer.
    public static let redrawMeters: Float = 0.01
    /// Review M1: readings this close to a sink or a stove set into the top, seen from above, and under the box top
    /// are its basin or its burners. The scan's sink box is as rough as any box.
    public static let cutOutMarginMeters: Float = 0.1

    private struct Reading: Equatable, Sendable {
        var place: SIMD2<Float>
        var y: Float
        var source: Source
    }

    private struct CutOut: Equatable, Sendable {
        var inverse: simd_float4x4
        var halfSize: SIMD2<Float>

        /// Seen from above, the point lies within `margin` of this box.
        func isNear(_ place: SIMD2<Float>, margin: Float) -> Bool {
            let local = inverse * SIMD4<Float>(place.x, 0, place.y, 1)
            return abs(local.x) <= halfSize.x + margin && abs(local.z) <= halfSize.y + margin
        }
    }

    private struct Top: Equatable, Sendable {
        var objectID: UUID
        /// The box top, in the scan's numbers.
        var scanTopY: Float
        /// The green of this top, on its box top.
        var rectangles: [MonitorPlacementPatch.Rectangle]
        var cutOuts: [CutOut]
        var probePoints: [SIMD3<Float>]
        var apartMeters: Float
        var nextPoint = 0
        var looks = 0
        var readings: [Reading] = []
        var state: State = .looking
        var inViewSeconds: TimeInterval = 0
        var lastInViewAt: TimeInterval?

        static func == (lhs: Top, rhs: Top) -> Bool {
            lhs.objectID == rhs.objectID && lhs.state == rhs.state && lhs.readings == rhs.readings
        }

        /// Seen from above, the point lies over this top's green, and no farther than `searchMeters` above or below
        /// the box top.
        func isOver(_ point: SIMD3<Float>) -> Bool {
            rectangles.contains { $0.contains(point, heightToleranceMeters: MonitorSpotLiveTops.searchMeters + 1e-5) }
        }

        /// Nothing more to look at: found or refused and every point read `probeRounds` times, or drawn on its box.
        var isDone: Bool {
            switch state {
            case .looking: return false
            case .onTheBox: return true
            case .found, .tooLow, .tooHigh: return looks >= MonitorSpotLiveTops.probeRounds * probePoints.count
            }
        }
    }

    private var tops: [Top]
    private let floorY: Float?
    private var lastProbeAt: TimeInterval = -.infinity
    private var nextTop = 0

    /// `geometry` is the room the spots were found in: its floor judges whether a live top is too low or too high,
    /// and its sinks and stoves are the cut-outs whose basins never count.
    public init(spots: MonitorPlacementSpots, geometry: RoomGeometry?) {
        floorY = geometry?.floorY
        var order: [UUID] = []
        var rectangles: [UUID: [MonitorPlacementPatch.Rectangle]] = [:]
        var points: [UUID: [SIMD3<Float>]] = [:]
        var topY: [UUID: Float] = [:]
        for patch in spots.patches {
            if rectangles[patch.objectID] == nil { order.append(patch.objectID) }
            rectangles[patch.objectID, default: []] += patch.rectangles
            points[patch.objectID, default: []] += patch.points
            if topY[patch.objectID] == nil { topY[patch.objectID] = patch.topY }
        }
        if let fallback = spots.fallback, let id = fallback.objectID, rectangles[id] == nil {
            order.append(id)
            rectangles[id] = [fallback.rectangle]
            // Review S5: the marked square's corners, the middles of its sides and its middle, so the looks alone can
            // find it (one point gave one place only).
            points[id] = Self.grid(on: fallback.rectangle) + [fallback.position]
            topY[id] = fallback.position.y
        }
        let objects = geometry?.objects ?? []
        tops = order.compactMap { id in
            guard let y = topY[id], let green = rectangles[id], !green.isEmpty else { return nil }
            let cutOuts: [CutOut] = objects.compactMap { other in
                guard other.id != id, MonitorPlacementSpots.notASurfaceCategories.contains(MonitorPlacementCheck.seatCategory(of: other)) else { return nil }
                let matrix = other.transform.simdMatrix
                let size = simd_abs(other.dimensions.simd)
                guard abs(matrix.determinant) > 1e-9, SpatialMath.isFinite(size),
                      abs(matrix.columns.3.y + size.y / 2 - y) <= Self.searchMeters else { return nil }
                return CutOut(inverse: matrix.inverse, halfSize: SIMD2(size.x, size.z) / 2)
            }
            let probes = Self.spread(points[id] ?? [], count: Self.probePointsPerTop)
            return Top(objectID: id, scanTopY: y, rectangles: green, cutOuts: cutOuts, probePoints: probes,
                       apartMeters: Self.apartMeters(for: probes))
        }
    }

    /// What is known of the top of `objectID`; `.looking` for one this doesn't follow.
    public func state(of objectID: UUID) -> State {
        tops.first { $0.objectID == objectID }?.state ?? .looking
    }

    /// Every top this follows, in the spots' order.
    public var objectIDs: [UUID] { tops.map(\.objectID) }

    /// Nothing more to look for (review S5): every top found or refused and read through, or drawn on its box. The
    /// camera screen then takes no looks for the tops, and the aim's raycast only when the guide judges the aim.
    public var isSettled: Bool { tops.allSatisfy(\.isDone) }

    /// The next look to take now, or nil while it isn't time or nothing is left to look at. Tops still looked for come
    /// first, in turn; a found or refused top is looked at until each of its points was read `probeRounds` times, so a
    /// table read after the riser on it still brings the green down; then no more.
    public mutating func nextProbe(at now: TimeInterval) -> Probe? {
        guard !tops.isEmpty, now - lastProbeAt >= Self.secondsBetweenProbes - 1e-9 else { return nil }
        let count = tops.count
        let order = (0..<count).map { (nextTop + $0) % count }
        guard let index = order.first(where: { tops[$0].state == .looking }) ?? order.first(where: { !tops[$0].isDone }),
              !tops[index].probePoints.isEmpty else { return nil }
        lastProbeAt = now
        nextTop = (index + 1) % count
        var top = tops[index]
        let point = top.probePoints[top.nextPoint % top.probePoints.count]
        top.nextPoint += 1
        top.looks += 1
        tops[index] = top
        return Probe(objectID: top.objectID, point: point,
                     downOrigin: SIMD3(point.x, top.scanTopY + Self.searchMeters + 0.05, point.z))
    }

    /// Review S5: whether the probe's point was on the screen when it was taken. A top not found after
    /// `giveUpSeconds` with its green in view is drawn on its box. Returns true when that happened now.
    @discardableResult
    public mutating func probeLooked(_ probe: Probe, inView: Bool, at now: TimeInterval) -> Bool {
        guard let index = tops.firstIndex(where: { $0.objectID == probe.objectID }) else { return false }
        var top = tops[index]
        defer { tops[index] = top }
        guard top.state == .looking else { return false }
        guard inView else {
            top.lastInViewAt = nil
            return false
        }
        if let last = top.lastInViewAt { top.inViewSeconds += min(max(now - last, 0), 0.5) }
        top.lastInViewAt = now
        guard top.inViewSeconds >= Self.giveUpSeconds - 1e-9 else { return false }
        top.state = .onTheBox(y: top.scanTopY)
        return true
    }

    /// A live reading: where a raycast met a surface and the surface's normal. It counts for the top over whose green
    /// it lies, seen from above, within `searchMeters` of its box top (the nearest such top); a surface that isn't
    /// level, or that lies over no green, is left out. Returns true when what is drawn changes (a top found, refused,
    /// or moved by `redrawMeters` or more).
    @discardableResult
    public mutating func read(_ position: SIMD3<Float>, normal: SIMD3<Float>?, from source: Source = .probe) -> Bool {
        guard SpatialMath.isFinite(position), let normal, SpatialMath.isFinite(normal), simd_length(normal) > 0,
              simd_normalize(normal).y >= Self.levelNormalY else { return false }
        let candidates = tops.indices.filter { tops[$0].isOver(position) }
        guard let index = candidates.min(by: { abs(position.y - tops[$0].scanTopY) < abs(position.y - tops[$1].scanTopY) }) else { return false }
        var top = tops[index]
        let place = SIMD2(position.x, position.z)
        top.readings.removeAll { $0.source == source && simd_distance($0.place, place) < Self.sameSpotMeters }
        top.readings.append(Reading(place: place, y: position.y, source: source))
        let kept = source == .probe ? Self.keptProbeReadings : Self.keptAimReadings
        while top.readings.filter({ $0.source == source }).count > kept,
              let oldest = top.readings.firstIndex(where: { $0.source == source }) {
            top.readings.remove(at: oldest)
        }
        let before = top.state
        top.state = judged(top)
        tops[index] = top
        return before != top.state
    }

    /// Review S3: the room's position changed or was checked again. Every reading goes and every top is looked at
    /// anew, so nothing of the old position holds the green: the first group of new readings sets it. What is drawn
    /// stays until then (about a second with the green in view), so a small correction of the origin doesn't make
    /// the green blink out.
    public mutating func startAgain() {
        for index in tops.indices {
            tops[index].readings = []
            tops[index].looks = 0
            tops[index].nextPoint = 0
            tops[index].inViewSeconds = 0
            tops[index].lastInViewAt = nil
        }
        lastProbeAt = -.infinity
    }

    /// Review S1: where the ring, the pin, the see-through sensor and Place Here put the spot: on the green's own
    /// height once its top is drawn, else on the scan's box. Never on a single reading.
    public func spot(for target: MonitorPlacementTarget) -> SIMD3<Float> {
        var position = target.position
        if let id = target.objectID, let y = state(of: id).drawnY { position.y = y }
        return position
    }

    /// Review m5: the green under the target is drawn (or the target is the marked spot on the floor, drawn at once).
    public func showsGreen(under target: MonitorPlacementTarget) -> Bool {
        guard let id = target.objectID, tops.contains(where: { $0.objectID == id }) else { return true }
        return state(of: id).drawnY != nil
    }

    /// Review S5: a point over the green of a top drawn on its box (no real surface found), put on the box top, so the
    /// aim on the real surface there is judged on the green it sees under it. Nil anywhere else.
    public func onItsBox(_ point: SIMD3<Float>) -> SIMD3<Float>? {
        guard SpatialMath.isFinite(point),
              let top = tops.first(where: { if case .onTheBox = $0.state { return $0.isOver(point) } else { return false } }) else { return nil }
        return SIMD3(point.x, top.scanTopY, point.z)
    }

    /// The spots as the camera draws them: a patch whose top is found is lifted onto its live top (its rectangles, its
    /// points, its outline); one still looked for or refused keeps its place in the list (the guide's targets count on
    /// it) with nothing to draw or aim at. The marked spot on a top is lifted or hidden the same way; the one on the
    /// floor stays as it is. Review S2: only tops still looked for count as green waiting to show.
    public func shown(_ spots: MonitorPlacementSpots) -> MonitorPlacementSpots {
        var waiting = 0
        let patches = spots.patches.map { patch -> MonitorPlacementPatch in
            let state = state(of: patch.objectID)
            guard let y = state.drawnY else {
                if state == .looking { waiting += 1 }
                var empty = patch
                empty.rectangles = []
                empty.outline = []
                return empty
            }
            return patch.lifted(by: y - patch.topY)
        }
        var fallback = spots.fallback
        if let marked = spots.fallback, let id = marked.objectID {
            let state = state(of: id)
            if let y = state.drawnY {
                fallback = marked.lifted(by: y - marked.position.y)
            } else {
                if state == .looking { waiting += 1 }
                fallback = nil
            }
        }
        return MonitorPlacementSpots(patches: patches, fallback: fallback, waitingForTheirTop: waiting)
    }

    /// Review M1: the lowest group of readings that agree at enough places far enough apart, its middle height, and
    /// whether it suits a sensor. What was known stays while no group qualifies.
    private func judged(_ top: Top) -> State {
        let sorted = top.readings.sorted { $0.y < $1.y }
        var group: [Reading]?
        for start in sorted.indices {
            var end = start
            while end + 1 < sorted.count, sorted[end + 1].y - sorted[start].y <= Self.agreeMeters + 1e-6 { end += 1 }
            let window = Array(sorted[start...end])
            if qualifies(window, of: top) {
                group = window
                break
            }
        }
        guard let group else { return top.state }
        let heights = group.map(\.y)
        let half = heights.count / 2
        let middle = heights.count % 2 == 1 ? heights[half] : (heights[half - 1] + heights[half]) / 2
        if let floorY {
            // To the millimetre, as `MonitorPlacementSpots.reachableTops` judges the box.
            let height = ((middle - floorY) * 1000).rounded() / 1000
            if height < Float(MonitorPlacementCheck.headHeightMeters.lowerBound) { return .tooLow(y: middle) }
            if height > MonitorPlacementSpots.highestTopMeters { return .tooHigh(y: middle) }
        }
        if case .found(let drawn) = top.state, abs(drawn - middle) < Self.redrawMeters { return top.state }
        return .found(y: middle)
    }

    private func qualifies(_ group: [Reading], of top: Top) -> Bool {
        guard group.count >= Self.placesToAgree else { return false }
        // The aim alone can't find a top; once found, the aim on the table round a riser may bring it down.
        var isFound = false
        if case .found = top.state { isFound = true }
        guard isFound || group.contains(where: { $0.source == .probe }) else { return false }
        // The basin of a sink set into the top, or a stove's burners.
        let middle = group[group.count / 2].y
        if !top.cutOuts.isEmpty, middle < top.scanTopY - Self.agreeMeters,
           group.allSatisfy({ reading in top.cutOuts.contains { $0.isNear(reading.place, margin: Self.cutOutMarginMeters) } }) {
            return false
        }
        return Self.hasPlacesApart(group.map(\.place), apart: top.apartMeters, count: Self.placesToAgree)
    }

    /// `count` of the places lie at least `apart` from each other.
    static func hasPlacesApart(_ places: [SIMD2<Float>], apart: Float, count: Int) -> Bool {
        var chosen: [SIMD2<Float>] = []
        func search(from start: Int) -> Bool {
            if chosen.count == count { return true }
            guard start < places.count else { return false }
            for index in start..<places.count where chosen.allSatisfy({ simd_distance($0, places[index]) >= apart - 1e-5 }) {
                chosen.append(places[index])
                if search(from: index + 1) { return true }
                chosen.removeLast()
            }
            return false
        }
        return search(from: 0)
    }

    /// How far apart the agreeing places of a top must lie: `apartMeters`, or on a green too small for that, a little
    /// less than its own probe points are.
    static func apartMeters(for points: [SIMD3<Float>]) -> Float {
        let places = points.map { SIMD2($0.x, $0.z) }
        var best: Float = 0
        for a in places.indices {
            for b in places.indices where b > a {
                for c in places.indices where c > b {
                    best = max(best, min(simd_distance(places[a], places[b]), simd_distance(places[a], places[c]),
                                         simd_distance(places[b], places[c])))
                }
            }
        }
        return max(min(apartMeters, best * 0.9), sameSpotMeters)
    }

    /// Nine points over a rectangle: its corners and the middles of its sides 2 cm in from its edge, and its middle.
    static func grid(on rectangle: MonitorPlacementPatch.Rectangle) -> [SIMD3<Float>] {
        let matrix = rectangle.transform.simdMatrix
        let halfX = max(rectangle.width / 2 - 0.02, 0)
        let halfZ = max(rectangle.depth / 2 - 0.02, 0)
        return [-1, 0, 1].flatMap { a in [-1, 0, 1].map { b -> SIMD3<Float> in
            let world = matrix * SIMD4<Float>(Float(a) * halfX, 0, Float(b) * halfZ, 1)
            return SIMD3(world.x, world.y, world.z)
        } }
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
