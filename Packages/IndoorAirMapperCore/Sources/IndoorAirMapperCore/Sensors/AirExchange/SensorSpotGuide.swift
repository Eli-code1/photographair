import Foundation
import simd

/// Task 104 (the owner, build 97: "I struggled to find where the green box was. Maybe add animated chevrons that point
/// you through the directions to get to where the green box is if it's around a corner"). While the CO2 sensor is
/// placed and the green spot is off the screen, behind a wall, or far, the camera shows a small arrow at the screen's
/// edge toward it and chevrons on the floor along a walkable way there. This is the plan of that way: the room's floor
/// cut into cells, walls (with their doors and openings left open) and furniture blocked, and the shortest way through
/// the free cells, straightened where nothing is in between. Numbers are about people and rooms, not tuned to any
/// room. The guide's first version (the guide's design note) draws it as a chevron strip
/// (`GuideRibbon`): furniture gets half a person's width, the way starts at the nearest door for a person outside the
/// room and at the nearest free floor for one standing inside a furniture box, and it ends half a metre before the
/// spot's table.
public enum SensorSpotGuideConstants {
    /// The floor plan's cells.
    public static let cellMeters: Float = 0.1
    /// Fix round 2 of task 135: the floor plan's cells per axis at most (200 m at 10 cm) and in all (a floor of 100 by
    /// 100 m), far past any room RoomPlan scans.
    public static let maximumCellsPerAxis = 2_000
    public static let maximumCells = 1_000_000
    /// About half a person's width: the way keeps this far from a wall, and still fits through a 0.7 m door.
    public static let wallClearanceMeters: Float = 0.2
    /// The way keeps this far from furniture: half a person's width (the guide's design, medium).
    public static let furnitureClearanceMeters: Float = 0.25
    /// When that leaves no way through (a tight bathroom, a scan's box too big), the way tries again this close.
    public static let tightFurnitureClearanceMeters: Float = 0.1
    /// Task 116 (the owner, build 99: the arrows should "understand contextually how to get around in a space"): where
    /// the room has space, the way keeps this far from furniture, about a person's width plus a little, so it doesn't
    /// scrape a table's corner (medium). Closer costs more, never forbidden down to the clearance above.
    public static let preferredFurnitureClearanceMeters: Float = 0.45
    /// Task 116: and this far from walls, so it rounds a corner and passes the middle of a door (medium).
    public static let preferredWallClearanceMeters: Float = 0.4
    /// Task 116: how much more a metre right at the clearance costs than a metre with room to spare (low: a choice).
    public static let closenessCost: Float = 4
    /// The way ends this far before the nearest edge of the spot's table, where an arm reaches a spot on it (task
    /// 116, medium: build 99 stopped half a metre short, and the strip with it).
    public static let endBeforeTopMeters: Float = 0.35
    /// Task 119: the drawn strip goes on from the route's end straight to this far before the table's edge (seen
    /// from above), so the arrows reach the table, and to this far from a spot on the floor.
    public static let stripEndBeforeTopMeters: Float = 0.1
    public static let stripEndBeforeFloorSpotMeters: Float = 0.3
    /// Task 119: that last step keeps this far from other furniture and never crosses a wall.
    public static let stripStepFurnitureMeters: Float = 0.05
    /// The edge arrow points this far along the way around a corner (the guide's design, medium).
    public static let lookAheadMeters: Float = 1.5
    /// From outside the room the way starts this far inside its nearest door.
    public static let doorStepInMeters: Float = 0.3
    /// The way ends where the person can reach the spot: this far from it, seen from above.
    public static let reachMeters: Float = 0.7
    /// Furniture whose box starts this high above the floor (a wall cabinet) is walked under, not around.
    public static let overheadMeters: Float = 1.0
    /// Furniture lower than this (a step, a mat) is walked over.
    public static let walkedOverMeters: Float = 0.1
    /// Chevrons lie this far apart along the way, the first this far ahead of the person's feet (`GuideRibbon`).
    public static let chevronSpacingMeters: Float = GuideRibbon.periodMeters
    public static let firstChevronMeters: Float = GuideRibbon.startAheadMeters
    /// At most this many chevrons, the nearest first, so a long way stays calm.
    public static let maximumChevrons = 24
    /// Chevrons lie this far above the scanned floor, so the floor's live mesh doesn't hide them.
    public static let liftMeters: Float = GuideRibbon.liftMeters
    /// The guide goes once the spot is on the screen with nothing in between and this close, seen from above.
    public static let nearMeters: Float = 2.0
    /// The edge arrow stays this far inside the screen's edge, in points.
    public static let edgeInsetPoints: Float = CO2GuideConstants.edgeInsetPoints
    /// A door or opening opens the wall it lies in when its middle is this close to the wall's line.
    static let doorOnWallMeters: Float = 0.2
    /// A person can start up to this far from a free cell (standing close to a wall or a table).
    static let startSearchMeters: Float = 1.0
    /// Task 122 (second review): a wall end within this of another wall end, or of a door's or an opening's side, is
    /// joined to it when a wall between two points is judged, so a gap the scan leaves where two walls meet (under the
    /// 0.4 m the floor plan's cells need to pass) never lets the way's start through. Only toward another end: a
    /// corner that juts into the room (a chimney breast) is never lengthened, and no doorway is narrowed.
    static let wallGapMeters: Float = 0.3
    /// Second review of task 122: a wall this close to the spot (the green's edge inset and 5 cm) is the one its top
    /// stands against, whose box may reach into it: whether it lies between is judged toward the top's middle.
    static var wallAtTheSpotMeters: Float { MonitorPlacementSpots.edgeMarginMeters + 0.05 }
    /// Task 122: a chevron is never drawn within this of a wall or a piece of furniture, seen from above.
    public static let chevronClearMeters: Float = 0.02
}

/// One chevron on the floor: where it lies, which way it points (seen from above, an angle from +x toward +z), and
/// how far along the way it is.
public struct SensorSpotChevron: Equatable, Sendable {
    public var position: SIMD3<Float>
    /// `atan2(z, x)` of the way's direction there.
    public var heading: Float
    public var distanceAlongMeters: Float
}

/// The way from the person to the spot, on the floor.
public struct SensorSpotWay: Equatable, Sendable {
    /// From the person's feet to where the spot can be reached, at the floor's height, corners only.
    public var points: [SIMD3<Float>]
    public var chevrons: [SensorSpotChevron]
    /// The person stood outside the room: the way starts at its nearest door.
    public var startsAtADoor = false
    /// Task 122: no way through the free floor was found, so the way is the straight line toward the spot (it crosses
    /// no wall).
    public var isStraightLine = false

    /// Review S2 of task 116: the camera screen keeps the way with its corners rounded, as the strip is drawn.
    public init(points: [SIMD3<Float>], chevrons: [SensorSpotChevron], startsAtADoor: Bool = false, isStraightLine: Bool = false) {
        self.points = points
        self.chevrons = chevrons
        self.startsAtADoor = startsAtADoor
        self.isStraightLine = isStraightLine
    }

    public var lengthMeters: Float {
        zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }

    /// Seen from above: how far along the way the point nearest `person` lies, and how far the person is off the way.
    public func progress(of person: SIMD3<Float>) -> (meters: Float, offMeters: Float) {
        let feet = SIMD2(person.x, person.z)
        guard points.count >= 2 else {
            return (0, points.first.map { simd_distance(SIMD2($0.x, $0.z), feet) } ?? .infinity)
        }
        var best: (meters: Float, offMeters: Float) = (0, .infinity)
        var walked: Float = 0
        for (a3, b3) in zip(points, points.dropFirst()) {
            let a = SIMD2(a3.x, a3.z), b = SIMD2(b3.x, b3.z)
            let length = simd_distance(a, b)
            let t = length > 1e-6 ? min(max(simd_dot(feet - a, b - a) / (length * length), 0), 1) : 0
            let off = simd_distance(feet, a + (b - a) * t)
            if off < best.offMeters - 1e-6 { best = (walked + length * t, off) }
            walked += length
        }
        return best
    }

    /// Task 119 (audit m10): the person's place on the way, looked for near `previous` (within `nearMeters` of it)
    /// first, so a way that loops near itself (round a table) doesn't make the strip's start jump to its later part;
    /// anywhere on the way once the person is off that part by more than `routeLeaveMeters`.
    public static let nearMeters: Float = 1.0
    public func progress(of person: SIMD3<Float>, near previous: Float?) -> (meters: Float, offMeters: Float) {
        let anywhere = progress(of: person)
        guard let previous, previous.isFinite, points.count >= 2 else { return anywhere }
        let feet = SIMD2(person.x, person.z)
        let low = previous - Self.nearMeters, high = previous + Self.nearMeters
        var best: (meters: Float, offMeters: Float)?
        var walked: Float = 0
        for (a3, b3) in zip(points, points.dropFirst()) {
            let a = SIMD2(a3.x, a3.z), b = SIMD2(b3.x, b3.z)
            let length = simd_distance(a, b)
            defer { walked += length }
            // The part of this piece inside the window round `previous`.
            let from = max(0, low - walked), to = min(length, high - walked)
            guard length > 1e-6, to >= from else { continue }
            let t = min(max(simd_dot(feet - a, b - a) / length, from), to)
            let off = simd_distance(feet, a + (b - a) * (t / length))
            if off < (best?.offMeters ?? .infinity) - 1e-6 { best = (walked + t, off) }
        }
        guard let best, best.offMeters <= CO2GuideConstants.routeLeaveMeters else { return anywhere }
        return best
    }

    /// The point `meters` further along the way than the person, held at the way's end.
    public func lookAhead(from person: SIMD3<Float>, meters: Float) -> SIMD3<Float> {
        guard let last = points.last else { return person }
        var remaining = progress(of: person).meters + meters
        for (a, b) in zip(points, points.dropFirst()) {
            let length = simd_distance(SIMD2(a.x, a.z), SIMD2(b.x, b.z))
            if remaining <= length, length > 1e-6 { return a + (b - a) * (remaining / length) }
            remaining -= length
        }
        return last
    }
}

/// A small arrow at the screen's edge, pointing toward the spot.
public struct SensorSpotEdgeArrow: Equatable, Sendable {
    /// In the viewport's points, from its top left.
    public var position: SIMD2<Float>
    /// The arrow's direction on the screen, radians: 0 points right, a quarter turn points down.
    public var angle: Float
}

/// The floor plan of one room with its green spot, made once per placing visit, away from the main thread.
public struct SensorSpotGuide: Sendable {
    /// The spot the guide leads to: the middle of the best patch, or the one marked spot.
    public let target: SIMD3<Float>
    public let floorY: Float
    private let origin: SIMD2<Float>
    private let columns: Int
    private let rows: Int
    /// Inside the floor and clear of the walls.
    private let open: [Bool]
    /// How far each cell's middle is from the nearest furniture, seen from above.
    private let furnitureRoom: [Float]
    /// Task 116: and from the nearest wall.
    private let wallRoom: [Float]
    /// The walls' feet with their doors and openings cut out, seen from above.
    private let wallPieces: [(SIMD2<Float>, SIMD2<Float>)]
    /// Task 122 (second review): the same, with each real gap at a wall end closed (`closedWallPieces(_:geometry:)`),
    /// for whether a wall lies between two points.
    private let closedWallPieces: [(SIMD2<Float>, SIMD2<Float>)]
    /// The scanned floors, to tell a person outside the room.
    private let floors: [FloorRectangle]
    /// The doors and openings: their middles and the level way across them.
    private let doors: [(middle: SIMD2<Float>, across: SIMD2<Float>)]
    /// Review S7: the doors and openings as lines across their gaps, seen from above.
    private let doorways: [(SIMD2<Float>, SIMD2<Float>)]
    /// The spot's table seen from above; nil for a spot on the floor or with no table known.
    private let targetTop: Footprint?
    /// Task 119: the furniture a person walks round, except the spot's table.
    private let otherFootprints: [Footprint]
    /// Task 122: how far in from its table's nearest edge the spot lies, seen from above (0 without a table).
    private let spotDepthMeters: Float

    /// Nil without a scan, a floor height, or walls. `targetObjectID` is the spot's table: the way ends
    /// `endBeforeTopMeters` before its nearest edge.
    public init?(geometry: RoomGeometry?, target: SIMD3<Float>, targetObjectID: UUID? = nil) {
        guard let geometry, let floorY = geometry.floorY, SpatialMath.isFinite(target) else { return nil }
        let pieces = Self.wallPieces(in: geometry)
        guard !pieces.isEmpty else { return nil }
        self.target = target
        self.floorY = floorY
        wallPieces = pieces
        closedWallPieces = Self.closedWallPieces(pieces, geometry: geometry)

        let floors = geometry.surfaces.filter { $0.kind == .floor }
        var low = SIMD2<Float>(target.x, target.z)
        var high = low
        for (a, b) in pieces {
            low = simd_min(low, simd_min(a, b))
            high = simd_max(high, simd_max(a, b))
        }
        for floor in floors {
            for corner in floor.worldCorners where SpatialMath.isFinite(corner) {
                low = simd_min(low, SIMD2(corner.x, corner.z))
                high = simd_max(high, SIMD2(corner.x, corner.z))
            }
        }
        let cell = SensorSpotGuideConstants.cellMeters
        // Fix round 2 of task 135 (from task 143's store audit, pass 12): a room saved with a size no room has (a
        // corrupt file) gets no floor plan, so the arrow and the pin lead in a straight line, rather than an endless
        // grid or a crash.
        let spans = ((high - low) / cell).rounded(.up)
        guard low.x.isFinite, low.y.isFinite, high.x.isFinite, high.y.isFinite, spans.x.isFinite, spans.y.isFinite,
              spans.max() <= Float(SensorSpotGuideConstants.maximumCellsPerAxis),
              (spans.x + 2) * (spans.y + 2) <= Float(SensorSpotGuideConstants.maximumCells) else { return nil }
        origin = low - SIMD2(repeating: cell)
        columns = max(1, Int(spans.x) + 2)
        rows = max(1, Int(spans.y) + 2)

        let obstacles = Self.footprints(in: geometry, floorY: floorY)
        otherFootprints = Self.footprints(in: geometry, floorY: floorY, except: targetObjectID)
        let floorRectangles = floors.map(FloorRectangle.init)
        var open = [Bool](repeating: false, count: columns * rows)
        var room = [Float](repeating: .infinity, count: columns * rows)
        var walls = [Float](repeating: .infinity, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let point = origin + SIMD2(Float(column) + 0.5, Float(row) + 0.5) * cell
                if !floorRectangles.isEmpty, !floorRectangles.contains(where: { $0.contains(point) }) { continue }
                let wall = pieces.map { Self.distance(point, toSegment: $0) }.min() ?? .infinity
                if wall < SensorSpotGuideConstants.wallClearanceMeters { continue }
                open[row * columns + column] = true
                walls[row * columns + column] = wall
                room[row * columns + column] = obstacles.map { $0.distance(to: point) }.min() ?? .infinity
            }
        }
        self.open = open
        furnitureRoom = room
        wallRoom = walls
        self.floors = floorRectangles
        doors = geometry.surfaces.compactMap { surface in
            guard surface.kind == .door || surface.kind == .opening else { return nil }
            let matrix = surface.transform.simdMatrix
            let along = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
            guard simd_length(along) > 1e-4 else { return nil }
            let unit = simd_normalize(along)
            let position = surface.transform.position
            return (SIMD2(position.x, position.z), SIMD2(-unit.y, unit.x))
        }
        doorways = geometry.surfaces.compactMap { surface in
            guard surface.kind == .door || surface.kind == .opening else { return nil }
            let matrix = surface.transform.simdMatrix
            let along = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
            guard simd_length(along) > 1e-4, surface.dimensions.x.isFinite else { return nil }
            let half = simd_normalize(along) * abs(surface.dimensions.x) / 2
            let middle = SIMD2(surface.transform.position.x, surface.transform.position.z)
            return (middle - half, middle + half)
        }
        let top = targetObjectID.flatMap { id in
            geometry.objects.first { $0.id == id }.flatMap { Self.footprint(of: $0) }
        }
        targetTop = top
        spotDepthMeters = top.map { $0.depth(of: SIMD2(target.x, target.z)) } ?? 0
    }

    /// The best patch's middle cell, or the marked spot. Nil when nothing is drawn.
    public static func target(of spots: MonitorPlacementSpots) -> SIMD3<Float>? {
        if let best = spots.best, !best.points.isEmpty {
            let middle = best.points.reduce(SIMD3<Float>(repeating: 0), +) / Float(best.points.count)
            return best.points.min { simd_distance($0, middle) < simd_distance($1, middle) }
        }
        return spots.fallback?.position
    }

    // MARK: - The way

    /// The way from `person` (the iPad, seen from above) to where the spot can be reached. Nil when the person
    /// already is there, or no way through the free floor was found.
    public func way(from person: SIMD3<Float>) -> SensorSpotWay? {
        guard SpatialMath.isFinite(person) else { return nil }
        let feet = SIMD2(person.x, person.z)
        guard !isReached(feet) else { return nil }
        // Task 122 (the owner's living room, build 101 replayed): within arm's reach first, the narrow way too, and only
        // then twice as far. Trying twice as far at the wide way first ended the route over a metre short of a cabinet
        // in a corner that only the narrow way reaches.
        let reach = SensorSpotGuideConstants.reachMeters
        for range in [reach, 2 * reach] {
            for clearance in [SensorSpotGuideConstants.furnitureClearanceMeters, SensorSpotGuideConstants.tightFurnitureClearanceMeters] {
                if let way = way(from: feet, clearance: clearance, reach: range) { return way }
            }
        }
        return straightLine(from: feet)
    }

    /// Task 122 (the owner's living room, build 101: "see why co2 arrows failed to show"): with no way through the
    /// free floor (the person boxed in by the scan's furniture), the straight line toward the spot, up to where it can
    /// be reached, as long as it crosses no wall; otherwise nothing past the wall, and the big arrow points the way.
    /// The chevrons are never drawn on a piece of furniture it passes (`chevronBlockedMeters`).
    private func straightLine(from feet: SIMD2<Float>) -> SensorSpotWay? {
        let spot = SIMD2(target.x, target.z)
        let distance = simd_distance(feet, spot)
        guard distance > 1e-3 else { return nil }
        let direction = (spot - feet) / distance
        let step = SensorSpotGuideConstants.cellMeters / 2
        var along: Float = 0
        while along + step < distance, !isReached(feet + direction * along) { along += step }
        guard along > step else { return nil }
        let end = feet + direction * along
        guard !isAWallBetween(feet, end) else { return nil }
        let points = [SIMD3(feet.x, floorY, feet.y), SIMD3(end.x, floorY, end.y)]
        return SensorSpotWay(points: points, chevrons: chevrons(along: points), isStraightLine: true)
    }

    private func way(from feet: SIMD2<Float>, clearance: Float, reach: Float) -> SensorSpotWay? {
        // Outside the room: from just inside its nearest door. Inside a furniture box or by a wall: on from the
        // nearest free floor.
        var first = feet
        var fromADoor = false
        if isOutside(feet), let door = nearestDoorInside(from: feet) {
            first = door
            fromADoor = true
        }
        guard let start = nearestFreeCell(to: first, clearance: clearance) else { return nil }
        guard let cells = search(from: start, clearance: clearance, reach: reach) else { return nil }
        // Task 116: the way starts at the person's feet, also beside a wall or a table (build 99 started at the nearest
        // free floor up to a metre away, so the person stood off the way and it was made again every second).
        var path = (fromADoor ? [] : [feet]) + cells.map(center)
        if path.count >= 2, simd_distance(path[0], path[1]) < 1e-4 { path.removeFirst() }
        path = straightened(path, clearance: clearance)
        let points = path.map { SIMD3($0.x, floorY, $0.y) }
        return SensorSpotWay(points: points, chevrons: chevrons(along: points), startsAtADoor: fromADoor)
    }

    /// Task 119: the points the strip is drawn along: the way, then a straight step on from its end to just before the
    /// spot's table (`stripEndBeforeTopMeters`), or toward a spot on the floor, so the arrows reach the table instead
    /// of stopping 0.35 m short. The way itself (kept, measured for leaving it) is unchanged.
    public func stripPoints(for way: SensorSpotWay) -> [SIMD3<Float>] {
        guard let last = way.points.last, SpatialMath.isFinite(last) else { return way.points }
        let end = SIMD2(last.x, last.z)
        // Toward the nearest point of the spot's table, to `stripEndBeforeTopMeters` before its edge; with no table,
        // toward the spot, to `stripEndBeforeFloorSpotMeters` from it.
        let aim: SIMD2<Float>
        let keep: Float
        if let targetTop {
            aim = targetTop.closestPoint(to: end)
            keep = SensorSpotGuideConstants.stripEndBeforeTopMeters
        } else {
            aim = SIMD2(target.x, target.z)
            keep = SensorSpotGuideConstants.stripEndBeforeFloorSpotMeters
        }
        let gap = simd_distance(end, aim)
        guard gap > keep + 0.02 else { return way.points }
        let direction = (aim - end) / gap
        let wanted = gap - keep
        // As far as the floor is clear: other furniture `stripStepFurnitureMeters` away, no wall crossed.
        let step: Float = 0.01
        var reached: Float = 0
        while reached < wanted - 1e-5 {
            let next = min(reached + step, wanted)
            let point = end + direction * next
            if otherFootprints.contains(where: { $0.distance(to: point) < SensorSpotGuideConstants.stripStepFurnitureMeters })
                || isAWallBetween(end, point) { break }
            reached = next
        }
        guard reached > 0.02 else { return way.points }
        let point = end + direction * reached
        return way.points + [SIMD3(point.x, last.y, point.y)]
    }

    /// Task 122 (the owner, build 101: "the arrows arent going around furniture sometimes", "the arrows shouldnt go
    /// through walls"): the parts of the drawn strip (`points`, rounded as `GuideChevronTrail` rounds them) where a
    /// chevron's whole piece would lie on a wall or on a piece of furniture, or within `chevronClearMeters` of one, as
    /// distances along it of the chevron's middle. The way keeps clear of both, but it starts at the person's feet,
    /// which can stand in a box the scan drew too big or right by a wall, its rounded corners cut a little inside, and
    /// a chevron is wider than the way's line. No chevron is drawn on these parts (`GuideChevronTrail.blocked`).
    public func chevronBlockedMeters(along points: [SIMD3<Float>]) -> [ClosedRange<Float>] {
        let trail = GuideChevronTrail(points: points)
        let total = trail.totalMeters
        let half = SIMD2(GuideChevronTrail.lengthMeters, GuideChevronTrail.widthMeters) / 2
        let clear = SensorSpotGuideConstants.chevronClearMeters
        let furniture = otherFootprints + (targetTop.map { [$0] } ?? [])
        let step: Float = 0.02
        var ranges: [ClosedRange<Float>] = []
        var along = half.x
        while along <= total - half.x + 1e-5 {
            defer { along += step }
            guard let place = trail.place(at: along) else { continue }
            let forward = SIMD2(place.heading.x, place.heading.z)
            let across = SIMD2(-forward.y, forward.x)
            let middle = SIMD2(place.point.x, place.point.z)
            let steps: [Float] = [-1, -0.5, 0, 0.5, 1]
            let body = steps.flatMap { a in steps.map { b in middle + forward * (a * half.x) + across * (b * half.y) } }
            // Between two of these points a wall or a corner can lie at most this far from the nearest of them.
            let slack: Float = 0.025
            let blocked = body.contains { point in
                furniture.contains { $0.distance(to: point) < clear + slack }
                    || wallPieces.contains { Self.distance(point, toSegment: $0) < clear + slack }
            }
            guard blocked else { continue }
            if let last = ranges.last, last.upperBound >= along - step - 1e-4 {
                ranges[ranges.count - 1] = last.lowerBound...along
            } else {
                ranges.append(along...along)
            }
        }
        // A middle between two looks that were 2 cm apart counts with the blocked one.
        return ranges.map { ($0.lowerBound - step)...($0.upperBound + step) }
    }

    /// Task 116: the way still leads through free floor on this plan (at the tight clearance, its first point may lie
    /// by a wall or a table) and crosses no wall, so it is kept.
    public func isOpen(_ way: SensorSpotWay) -> Bool {
        let points = way.points.map { SIMD2($0.x, $0.z) }
        guard points.count >= 2 else { return false }
        return zip(points, points.dropFirst()).allSatisfy {
            isClear(from: $0.0, to: $0.1, clearance: SensorSpotGuideConstants.tightFurnitureClearanceMeters)
        }
    }

    /// The edge arrow's aim: the spot while nothing on the plan stands between; from outside, the door the way
    /// starts at; around a corner, `lookAheadMeters` along the way; with no way, the spot in a straight line.
    public func arrowTarget(from person: SIMD3<Float>, way: SensorSpotWay?) -> SIMD3<Float> {
        guard let way, let first = way.points.first else { return target }
        if way.startsAtADoor, isOutside(SIMD2(person.x, person.z)) { return first }
        if hasClearView(from: person) { return target }
        return way.lookAhead(from: person, meters: SensorSpotGuideConstants.lookAheadMeters)
    }

    /// Where the person can reach the spot: within `reachMeters` of it, or `endBeforeTopMeters` of its table at the
    /// edge nearest the spot. Task 122 (the owner's living room, build 101: the arrows ended by a long storage
    /// cabinet's far end and went, with the spot still 1 to 2 m away): any edge of the table counted, so on a long or
    /// deep top the way ended where the spot was out of reach, and the person stood there with no arrows. Now the
    /// spot must be about as near as the table's edge in front of it allows (its depth in from that edge, plus the
    /// gap, plus a cell).
    /// The review of task 122: and only with no wall between the point and the spot, so a spot on a counter against a
    /// wall the person's room shares is reached from its own room, through the door, never from behind the wall.
    private func isReached(_ point: SIMD2<Float>, reach: Float = SensorSpotGuideConstants.reachMeters) -> Bool {
        let spot = SIMD2(target.x, target.z)
        let toSpot = simd_distance(point, spot)
        let near = toSpot <= reach
            || targetTop.map { $0.distance(to: point) <= SensorSpotGuideConstants.endBeforeTopMeters
                && toSpot <= spotDepthMeters + SensorSpotGuideConstants.endBeforeTopMeters + 1.5 * SensorSpotGuideConstants.cellMeters } ?? false
        return near && !isAWallBetween(point, theSpot: spot)
    }

    /// Second review of task 122: a wall lies between `point` and the spot. A wall right by the spot (within
    /// `wallAtTheSpotMeters`), the one its top stands against, is judged on the line to the top's middle instead, so a
    /// box the scan drew reaching into its wall is still reached from its own room and never from behind that wall.
    private func isAWallBetween(_ point: SIMD2<Float>, theSpot spot: SIMD2<Float>) -> Bool {
        let middle = targetTop?.center ?? spot
        let atTheSpot = SensorSpotGuideConstants.wallAtTheSpotMeters
        return closedWallPieces.contains { piece in
            Self.distance(spot, toSegment: piece) <= atTheSpot
                ? Self.segmentsCross(point, middle, piece.0, piece.1)
                : Self.segmentsCross(point, spot, piece.0, piece.1)
        }
    }

    /// Task 122: the person is where the spot can be reached, so no way is needed (the ring and the sensor show it).
    public func isWithinReach(_ person: SIMD3<Float>) -> Bool {
        SpatialMath.isFinite(person) && isReached(SIMD2(person.x, person.z))
    }

    /// Off every scanned floor (with a room that has floors), seen from above.
    private func isOutside(_ point: SIMD2<Float>) -> Bool {
        !floors.isEmpty && !floors.contains { $0.contains(point) }
    }

    /// The middle of the door nearest `point`, stepped `doorStepInMeters` into the room.
    private func nearestDoorInside(from point: SIMD2<Float>) -> SIMD2<Float>? {
        guard let door = doors.min(by: { simd_distance($0.middle, point) < simd_distance($1.middle, point) }) else { return nil }
        let step = SensorSpotGuideConstants.doorStepInMeters
        let one = door.middle + door.across * step, other = door.middle - door.across * step
        if !isOutside(one) { return one }
        if !isOutside(other) { return other }
        return simd_distance(one, point) > simd_distance(other, point) ? one : other
    }

    /// Review S7 of task 116: how far along the drawn (rounded) way, from the person's place on it, it stays in the
    /// person's own space: up to where the line from the person to the way first crosses a wall or a doorway. The faint
    /// copy of the strip that real things don't hide is drawn only that far, so it never shows through a wall.
    /// Review m2 of task 119: `progressMeters`, the person's place on the drawn way as the camera screen keeps it (near
    /// where they were), so on a way that loops near itself the look starts at their real place.
    public func ownSpaceMeters(along points: [SIMD3<Float>], from person: SIMD3<Float>, progressMeters: Float? = nil) -> Float {
        let rounded = SensorSpotWay(points: GuideRibbon.rounded(points), chevrons: [])
        let total = rounded.lengthMeters
        let feet = SIMD2(person.x, person.z)
        var along = progressMeters.map { min(max($0, 0), total) } ?? rounded.progress(of: person).meters
        let step: Float = 0.1
        let blocks = wallPieces + doorways
        while along < total {
            let next = min(along + step, total)
            let point = rounded.lookAhead(from: rounded.points[0], meters: next)
            if blocks.contains(where: { Self.segmentsCross(feet, SIMD2(point.x, point.z), $0.0, $0.1) }) { return along }
            along = next
        }
        return total
    }

    /// Second review S1 of task 116: no wall of the scan lies between the person and `point` on the plan (a door or an
    /// opening lets the view through), so a part of the strip there can be seen.
    public func isInSight(_ point: SIMD3<Float>, from person: SIMD3<Float>) -> Bool {
        let a = SIMD2(person.x, person.z)
        let b = SIMD2(point.x, point.z)
        return !wallPieces.contains { Self.segmentsCross(a, b, $0.0, $0.1) }
    }

    /// Nothing blocks the straight line from `person` to the spot on the plan: no wall between them (a door or
    /// opening lets the view through).
    public func hasClearView(from person: SIMD3<Float>) -> Bool {
        let a = SIMD2(person.x, person.z)
        let b = SIMD2(target.x, target.z)
        return !wallPieces.contains { Self.segmentsCross(a, b, $0.0, $0.1) }
    }

    /// The chevrons and the line go once the spot is on the screen, nothing is between, and it is near.
    public func showsWay(from person: SIMD3<Float>, spotOnScreen: Bool) -> Bool {
        let near = simd_distance(SIMD2(person.x, person.z), SIMD2(target.x, target.z)) <= SensorSpotGuideConstants.nearMeters
        return !(spotOnScreen && near && hasClearView(from: person))
    }

    /// The spot projects inside the screen, in front of the camera.
    public func isOnScreen(camera: ViewCamera) -> Bool {
        guard let point = camera.project(target) else { return false }
        return point.x >= 0 && point.y >= 0 && point.x <= camera.viewportSize.x && point.y <= camera.viewportSize.y
    }

    /// The edge arrow toward the spot, nil while the spot is on the screen.
    public func edgeArrow(camera: ViewCamera) -> SensorSpotEdgeArrow? {
        Self.edgeArrow(toward: target, camera: camera)
    }

    public static func edgeArrow(toward target: SIMD3<Float>, camera: ViewCamera, inset: Float = SensorSpotGuideConstants.edgeInsetPoints) -> SensorSpotEdgeArrow? {
        // The guide's first version: `EdgePointer` decides, a spot straight behind at the bottom middle.
        EdgePointer.pointer(camera: camera, target: target, inset: inset).map { SensorSpotEdgeArrow(position: $0.position, angle: $0.angle) }
    }

    // MARK: - The plan

    private func index(_ cell: SIMD2<Int>) -> Int? {
        guard cell.x >= 0, cell.y >= 0, cell.x < columns, cell.y < rows else { return nil }
        return cell.y * columns + cell.x
    }

    private func isFree(_ cell: SIMD2<Int>, clearance: Float) -> Bool {
        index(cell).map { open[$0] && furnitureRoom[$0] >= clearance } ?? false
    }

    private func cell(of point: SIMD2<Float>) -> SIMD2<Int> {
        let local = (point - origin) / SensorSpotGuideConstants.cellMeters
        return SIMD2(Int(local.x.rounded(.down)), Int(local.y.rounded(.down)))
    }

    private func center(_ cell: SIMD2<Int>) -> SIMD2<Float> {
        origin + (SIMD2(Float(cell.x), Float(cell.y)) + 0.5) * SensorSpotGuideConstants.cellMeters
    }

    /// The person's own cell, or the nearest free one within `startSearchMeters`. Task 122 (the owner, build 101: "the
    /// arrows shouldnt go through walls"): only one on the person's side of every wall. Standing in a bathtub's box by
    /// a wall, the free floor across the wall was nearer than the floor in front of the tub, so the way began through
    /// the wall and went round through the next room. With no free floor on the person's side, there is no way.
    private func nearestFreeCell(to point: SIMD2<Float>, clearance: Float) -> SIMD2<Int>? {
        let own = cell(of: point)
        if isFree(own, clearance: clearance), !isAWallBetween(point, center(own)) { return own }
        let steps = Int((SensorSpotGuideConstants.startSearchMeters / SensorSpotGuideConstants.cellMeters).rounded(.up))
        var best: SIMD2<Int>?
        for dy in -steps...steps {
            for dx in -steps...steps {
                let candidate = own &+ SIMD2(dx, dy)
                guard isFree(candidate, clearance: clearance), !isAWallBetween(point, center(candidate)) else { continue }
                if best.map({ simd_distance(center(candidate), point) < simd_distance(center($0), point) }) ?? true { best = candidate }
            }
        }
        return best
    }

    /// A* over the free cells, eight ways, to the first cell where the spot is reached (`isReached`).
    private func search(from start: SIMD2<Int>, clearance: Float, reach: Float) -> [SIMD2<Int>]? {
        guard let startIndex = index(start) else { return nil }
        let goal = SIMD2(target.x, target.z)
        var cost = [Float](repeating: .infinity, count: open.count)
        var cameFrom = [Int](repeating: -1, count: open.count)
        var closed = [Bool](repeating: false, count: open.count)
        cost[startIndex] = 0
        var queue = MinimumQueue()
        func estimate(_ cell: SIMD2<Int>) -> Float {
            let toSpot = simd_distance(center(cell), goal) - reach
            let toTop = targetTop.map { $0.distance(to: center(cell)) - SensorSpotGuideConstants.endBeforeTopMeters } ?? .infinity
            return max(0, min(toSpot, toTop))
        }
        queue.push(startIndex, priority: estimate(start))
        let steps: [(SIMD2<Int>, Float)] = [
            (SIMD2(1, 0), 1), (SIMD2(-1, 0), 1), (SIMD2(0, 1), 1), (SIMD2(0, -1), 1),
            (SIMD2(1, 1), 1.4142135), (SIMD2(1, -1), 1.4142135), (SIMD2(-1, 1), 1.4142135), (SIMD2(-1, -1), 1.4142135),
        ]
        while let current = queue.pop() {
            guard !closed[current] else { continue }
            closed[current] = true
            let here = SIMD2(current % columns, current / columns)
            if isReached(center(here), reach: reach) {
                var cells = [here]
                var walk = current
                while cameFrom[walk] >= 0 {
                    walk = cameFrom[walk]
                    cells.append(SIMD2(walk % columns, walk / columns))
                }
                return cells.reversed()
            }
            for (step, length) in steps {
                let next = here &+ step
                guard let nextIndex = index(next), isFree(next, clearance: clearance), !closed[nextIndex] else { continue }
                // A diagonal step never cuts the corner of a blocked cell.
                if step.x != 0, step.y != 0,
                   !(isFree(here &+ SIMD2(step.x, 0), clearance: clearance) && isFree(here &+ SIMD2(0, step.y), clearance: clearance)) { continue }
                let newCost = cost[current] + length * SensorSpotGuideConstants.cellMeters * (1 + SensorSpotGuideConstants.closenessCost * closeness(nextIndex))
                guard newCost < cost[nextIndex] else { continue }
                cost[nextIndex] = newCost
                cameFrom[nextIndex] = current
                queue.push(nextIndex, priority: newCost + estimate(next))
            }
        }
        return nil
    }

    /// Task 116: how close a cell is to furniture or a wall, 0 with room to spare (`preferred...ClearanceMeters`) to 1
    /// right against it. A step onto it costs that much more.
    private func closeness(_ index: Int) -> Float {
        guard open[index] else { return 1 }
        let furniture = SensorSpotGuideConstants.preferredFurnitureClearanceMeters
        let wall = SensorSpotGuideConstants.preferredWallClearanceMeters
        let near = max((furniture - furnitureRoom[index]) / furniture, (wall - wallRoom[index]) / wall)
        return min(max(near, 0), 1)
    }

    /// What walking the straight line costs, as the search counts it, looked at every half cell.
    private func cost(from a: SIMD2<Float>, to b: SIMD2<Float>) -> Float {
        let length = simd_distance(a, b)
        let count = max(1, Int((length / (SensorSpotGuideConstants.cellMeters / 2)).rounded(.up)))
        var total: Float = 0
        for step in 1...count {
            let point = a + (b - a) * ((Float(step) - 0.5) / Float(count))
            total += 1 + SensorSpotGuideConstants.closenessCost * (index(cell(of: point)).map(closeness) ?? 1)
        }
        return total * length / Float(count)
    }

    /// Corners only: from each point, on to the farthest later point that the straight line reaches over free cells,
    /// as long as the line costs no more than the searched way it replaces (task 116: a short cut never trades the
    /// room the search kept from a table or a wall for a few centimetres).
    private func straightened(_ path: [SIMD2<Float>], clearance: Float) -> [SIMD2<Float>] {
        guard path.count > 2 else { return path }
        var walked: [Float] = [0]
        for (a, b) in zip(path, path.dropFirst()) { walked.append(walked[walked.count - 1] + cost(from: a, to: b)) }
        var result = [path[0]]
        var anchor = 0
        while anchor < path.count - 1 {
            var next = anchor + 1
            for later in stride(from: path.count - 1, to: anchor + 1, by: -1)
            where isClear(from: path[anchor], to: path[later], clearance: clearance)
                && cost(from: path[anchor], to: path[later]) <= walked[later] - walked[anchor] + 1e-4 {
                next = later
                break
            }
            result.append(path[next])
            anchor = next
        }
        return result
    }

    /// Task 122: a wall of the scan (a door or an opening cut out of it), a little longer at each end, crosses the line
    /// from `a` to `b`, seen from above.
    func isAWallBetween(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        closedWallPieces.contains { Self.segmentsCross(a, b, $0.0, $0.1) }
    }

    /// Task 122 (second review): the wall pieces, and a short piece joining each wall end to the nearest other wall
    /// end, or door or opening side, within `wallGapMeters` (more than 1 cm away, so walls that meet aren't doubled),
    /// unless that piece would lie in a doorway. A jutting corner has no other end near it, so it is never lengthened.
    static func closedWallPieces(_ pieces: [(SIMD2<Float>, SIMD2<Float>)], geometry: RoomGeometry) -> [(SIMD2<Float>, SIMD2<Float>)] {
        let doorways: [(SIMD2<Float>, SIMD2<Float>)] = geometry.surfaces.compactMap { surface in
            guard surface.kind == .door || surface.kind == .opening else { return nil }
            let matrix = surface.transform.simdMatrix
            let along = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
            guard simd_length(along) > 1e-4, surface.dimensions.x.isFinite else { return nil }
            let half = simd_normalize(along) * abs(surface.dimensions.x) / 2
            let middle = SIMD2(surface.transform.position.x, surface.transform.position.z)
            return (middle - half, middle + half)
        }
        let ends = pieces.enumerated().flatMap { index, piece in [(index, piece.0), (index, piece.1)] }
        let sides = doorways.flatMap { [$0.0, $0.1] }
        func inADoorway(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
            // Its middle lies on a doorway's line between the doorway's sides.
            let middle = (a + b) / 2
            return doorways.contains { distance(middle, toSegment: $0) < 0.02 }
        }
        var joins: [(SIMD2<Float>, SIMD2<Float>)] = []
        for (index, end) in ends {
            let others = ends.filter { $0.0 != index }.map(\.1) + sides
            guard let nearest = others.filter({ simd_distance($0, end) > 0.01 }).min(by: { simd_distance($0, end) < simd_distance($1, end) }),
                  simd_distance(nearest, end) <= SensorSpotGuideConstants.wallGapMeters,
                  // Walls that meet: another end lies at this one, so there is no gap.
                  !others.contains(where: { simd_distance($0, end) <= 0.01 }),
                  !inADoorway(end, nearest) else { continue }
            joins.append((end, nearest))
        }
        return pieces + joins
    }

    /// Every cell the straight line passes over is free (looked at every half cell). The first point may lie in a
    /// blocked cell (the person close to a wall); the line from it is judged from where it leaves that cell.
    private func isClear(from a: SIMD2<Float>, to b: SIMD2<Float>, clearance: Float) -> Bool {
        let length = simd_distance(a, b)
        let count = max(1, Int((length / (SensorSpotGuideConstants.cellMeters / 2)).rounded(.up)))
        var leftTheStart = isFree(cell(of: a), clearance: clearance)
        for step in 0...count {
            let point = a + (b - a) * (Float(step) / Float(count))
            let here = cell(of: point)
            if isFree(here, clearance: clearance) {
                leftTheStart = true
            } else if leftTheStart || here != cell(of: a) {
                return false
            }
        }
        return !wallPieces.contains { Self.segmentsCross(a, b, $0.0, $0.1) }
    }

    private func chevrons(along points: [SIMD3<Float>]) -> [SensorSpotChevron] {
        let spacing = SensorSpotGuideConstants.chevronSpacingMeters
        var result: [SensorSpotChevron] = []
        var walked: Float = 0
        var nextAt = SensorSpotGuideConstants.firstChevronMeters
        for (a, b) in zip(points, points.dropFirst()) {
            let length = simd_distance(a, b)
            guard length > 1e-4 else { continue }
            let heading = atan2(b.z - a.z, b.x - a.x)
            while nextAt <= walked + length, result.count < SensorSpotGuideConstants.maximumChevrons {
                let point = a + (b - a) * ((nextAt - walked) / length)
                result.append(SensorSpotChevron(position: point + SIMD3(0, SensorSpotGuideConstants.liftMeters, 0), heading: heading, distanceAlongMeters: nextAt))
                nextAt += spacing
            }
            walked += length
        }
        return result
    }

    // MARK: - Walls and furniture

    /// Each wall's foot, with every door and opening in it cut out (a closed door still opens). Windows stay wall.
    static func wallPieces(in geometry: RoomGeometry) -> [(SIMD2<Float>, SIMD2<Float>)] {
        let gaps: [(center: SIMD2<Float>, along: SIMD2<Float>, half: Float)] = geometry.surfaces.compactMap { surface in
            guard surface.kind == .door || surface.kind == .opening else { return nil }
            let matrix = surface.transform.simdMatrix
            let x = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
            guard simd_length(x) > 1e-4, surface.dimensions.x.isFinite, surface.dimensions.x > 0 else { return nil }
            let position = surface.transform.position
            return (SIMD2(position.x, position.z), simd_normalize(x), abs(surface.dimensions.x) / 2)
        }
        var pieces: [(SIMD2<Float>, SIMD2<Float>)] = []
        for wall in geometry.surfaces where wall.kind == .wall {
            let corners = wall.worldCorners.filter(SpatialMath.isFinite)
            guard corners.count == 4 else { continue }
            let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            let length = simd_distance(foot[0], foot[1])
            guard length > 1e-3 else { continue }
            let along = (foot[1] - foot[0]) / length
            var cuts: [ClosedRange<Float>] = []
            for gap in gaps {
                let offset = gap.center - foot[0]
                let t = simd_dot(offset, along)
                let away = abs(offset.x * along.y - offset.y * along.x)
                guard away <= SensorSpotGuideConstants.doorOnWallMeters, abs(simd_dot(gap.along, along)) > 0.7,
                      t >= -gap.half, t <= length + gap.half else { continue }
                cuts.append(max(0, t - gap.half)...min(length, t + gap.half))
            }
            var start: Float = 0
            for cut in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if cut.lowerBound > start { pieces.append((foot[0] + along * start, foot[0] + along * cut.lowerBound)) }
                start = max(start, cut.upperBound)
            }
            if start < length { pieces.append((foot[0] + along * start, foot[1])) }
        }
        return pieces.filter { simd_distance($0.0, $0.1) > 1e-3 }
    }

    /// A piece of furniture seen from above: its box's footprint, turned as it is.
    struct Footprint: Sendable {
        var center: SIMD2<Float>
        var axisX: SIMD2<Float>
        var axisZ: SIMD2<Float>
        var half: SIMD2<Float>

        /// Task 122: how far in from the nearest edge `point` lies (0 outside).
        func depth(of point: SIMD2<Float>) -> Float {
            let offset = point - center
            let local = SIMD2(abs(simd_dot(offset, axisX)), abs(simd_dot(offset, axisZ)))
            return max(0, min(half.x - local.x, half.y - local.y))
        }

        func distance(to point: SIMD2<Float>) -> Float {
            let offset = point - center
            let local = SIMD2(abs(simd_dot(offset, axisX)), abs(simd_dot(offset, axisZ)))
            return simd_length(simd_max(local - half, SIMD2(repeating: 0)))
        }

        /// Task 119: the footprint's point nearest `point` (itself when inside).
        func closestPoint(to point: SIMD2<Float>) -> SIMD2<Float> {
            let offset = point - center
            let x = min(max(simd_dot(offset, axisX), -half.x), half.x)
            let z = min(max(simd_dot(offset, axisZ), -half.y), half.y)
            return center + axisX * x + axisZ * z
        }
    }

    /// What a person walks around: furniture standing on the floor, not a step or mat walked over, nor a cabinet
    /// high on a wall walked under.
    static func footprints(in geometry: RoomGeometry, floorY: Float, except excluded: UUID? = nil) -> [Footprint] {
        geometry.objects.compactMap { object in
            guard object.id != excluded else { return nil }
            let size = simd_abs(object.dimensions.simd)
            let bottom = object.transform.position.y - size.y / 2
            guard SpatialMath.isFinite(size), size.x > 0, size.z > 0,
                  MonitorPlacementCheck.seatCategory(of: object) != "stairs", size.y >= SensorSpotGuideConstants.walkedOverMeters,
                  bottom - floorY < SensorSpotGuideConstants.overheadMeters else { return nil }
            return footprint(of: object)
        }
    }

    /// A box's footprint seen from above, turned as it is.
    static func footprint(of object: RoomObject) -> Footprint? {
        let size = simd_abs(object.dimensions.simd)
        guard SpatialMath.isFinite(size), size.x > 0, size.z > 0 else { return nil }
        let matrix = object.transform.simdMatrix
        let x = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
        let z = SIMD2(matrix.columns.2.x, matrix.columns.2.z)
        guard simd_length(x) > 1e-4, simd_length(z) > 1e-4 else { return nil }
        let position = object.transform.position
        return Footprint(center: SIMD2(position.x, position.z), axisX: simd_normalize(x), axisZ: simd_normalize(z), half: SIMD2(size.x, size.z) / 2)
    }

    /// A scanned floor's rectangle seen from above, a cell wider all round.
    struct FloorRectangle: Sendable {
        let inverse: simd_float4x4
        let half: SIMD2<Float>
        let y: Float

        init(_ floor: RoomSurface) {
            inverse = floor.transform.simdMatrix.inverse
            half = SIMD2(abs(floor.dimensions.x), abs(floor.dimensions.y)) / 2 + SIMD2(repeating: SensorSpotGuideConstants.cellMeters)
            y = floor.transform.position.y
        }

        func contains(_ point: SIMD2<Float>) -> Bool {
            let local = inverse * SIMD4<Float>(point.x, y, point.y, 1)
            return abs(local.x) <= half.x && abs(local.y) <= half.y
        }
    }

    static func distance(_ point: SIMD2<Float>, toSegment segment: (SIMD2<Float>, SIMD2<Float>)) -> Float {
        let (a, b) = segment
        let ab = b - a
        let lengthSquared = simd_length_squared(ab)
        guard lengthSquared > 1e-9 else { return simd_distance(point, a) }
        let t = min(max(simd_dot(point - a, ab) / lengthSquared, 0), 1)
        return simd_distance(point, a + ab * t)
    }

    /// The two segments cross. Touching at an end, or lying on one line, does not count.
    static func segmentsCross(_ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ q1: SIMD2<Float>, _ q2: SIMD2<Float>) -> Bool {
        func side(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let d1 = side(q1, q2, p1), d2 = side(q1, q2, p2), d3 = side(p1, p2, q1), d4 = side(p1, p2, q2)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}

/// A small binary heap of cell indices by priority, lowest first.
private struct MinimumQueue {
    private var items: [(index: Int, priority: Float)] = []

    mutating func push(_ index: Int, priority: Float) {
        items.append((index, priority))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].priority < items[parent].priority else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> Int? {
        guard !items.isEmpty else { return nil }
        let top = items[0].index
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1, right = left + 1
                var smallest = parent
                if left < items.count, items[left].priority < items[smallest].priority { smallest = left }
                if right < items.count, items[right].priority < items[smallest].priority { smallest = right }
                guard smallest != parent else { break }
                items.swapAt(parent, smallest)
                parent = smallest
            }
        }
        return top
    }
}

/// Review S2 of task 104: when the guide looks for the way again. A search runs away from the main thread, one at a
/// time, at most once in `pathRemakeSeconds`. With a way, again once the person is `pathRemakeOffMeters` off it. In
/// every case not again from the same place: only once the person has moved `pathRemakeOffMeters` from where it was
/// last tried (review 2, S4: a way from outside starts inside the door, always more than 0.5 m from a person standing
/// in the hall; with no way found, a spot boxed in or gaps in the scan). A new spot or room starts from the start.
public struct SensorSpotWaySearch: Equatable, Sendable {
    public private(set) var isSearching = false
    private var triedFrom: SIMD3<Float>?
    private var triedAt: TimeInterval = -.infinity

    public init() {}

    /// Task 116: a search that found no way (the person stands where the spot can be reached, or is boxed in) keeps
    /// the way there was, which still leads there, so the strip doesn't vanish and come back each second.
    /// Review m2: only while the person is still within `routeLeaveMeters` of it; one who came round the other side
    /// of the table gets no old way behind them.
    public static func kept(_ made: SensorSpotWay?, old: SensorSpotWay?, person: SIMD3<Float>? = nil) -> SensorSpotWay? {
        if let made { return made }
        guard let old else { return nil }
        if let person, old.progress(of: person).offMeters > CO2GuideConstants.routeLeaveMeters { return nil }
        return old
    }

    /// Task 116: with a way, a new one only once the person has left it, more than `routeLeaveMeters` off it (build 99
    /// made it again from 0.5 m, every second while the person walked), or when it no longer leads through free floor.
    public func shouldSearch(person: SIMD3<Float>, way: SensorSpotWay?, wayIsOpen: Bool = true, now: TimeInterval) -> Bool {
        guard !isSearching, SpatialMath.isFinite(person), now - triedAt >= CO2GuideConstants.pathRemakeSeconds - 1e-9 else { return false }
        if let way, wayIsOpen, way.progress(of: person).offMeters <= CO2GuideConstants.routeLeaveMeters { return false }
        // Review 2, S4: with no way, or a way that starts away from the person (inside the door while they stand in
        // the hall), not again until the person has moved from where it was last tried.
        guard let triedFrom else { return true }
        return simd_distance(SIMD2(person.x, person.z), SIMD2(triedFrom.x, triedFrom.z)) > CO2GuideConstants.pathRemakeOffMeters
    }

    public mutating func started(from person: SIMD3<Float>, at now: TimeInterval) {
        isSearching = true
        triedFrom = person
        triedAt = now
    }

    public mutating func ended() {
        isSearching = false
    }
}

public extension SensorSpotGuide {
    /// Task 127 (4d, for the recorder): the drawn chevrons of `trail` against the room model: the least distance from a
    /// chevron's middle to a wall piece and to a piece of furniture (not the spot's own table, which the route ends at,
    /// review 1 Minor 6), seen from above, and how
    /// many lie past a wall (the trail crossed a wall piece before them) or on one (within `chevronClearMeters`).
    func arrowClearance(of chevrons: [GuideChevronTrail.Chevron], on trail: GuideChevronTrail) -> GuideArrowClearance {
        guard !chevrons.isEmpty else { return GuideArrowClearance(wallMeters: nil, furnitureMeters: nil, pastWalls: 0) }
        // Where along the trail it first crosses a wall piece (doors and openings are cut out of them).
        var crossedAt = Float.infinity
        for index in trail.points.indices.dropFirst() {
            let a = trail.points[index - 1], b = trail.points[index]
            let p = SIMD2(a.x, a.z), q = SIMD2(b.x, b.z)
            if wallPieces.contains(where: { Self.segmentsCross(p, q, $0.0, $0.1) }) {
                crossedAt = trail.distances[index - 1]
                break
            }
        }
        let furniture = otherFootprints
        var wall = Float.infinity, near = Float.infinity, past = 0
        for chevron in chevrons {
            let middle = SIMD2(chevron.center.x, chevron.center.z)
            let toWall = wallPieces.map { Self.distance(middle, toSegment: $0) }.min() ?? .infinity
            wall = min(wall, toWall)
            near = min(near, furniture.map { $0.distance(to: middle) }.min() ?? .infinity)
            if chevron.alongMeters > crossedAt || toWall < SensorSpotGuideConstants.chevronClearMeters { past += 1 }
        }
        return GuideArrowClearance(wallMeters: wall.isFinite ? wall : nil, furnitureMeters: near.isFinite ? near : nil, pastWalls: past)
    }
}

// MARK: - Task 132: the free floor a route can reach

/// Task 132 (reviews 2 and 3): the guide's own free floor, the cells its search walks at the tight clearance (on the
/// floor, `wallClearanceMeters` from the walls and `tightFurnitureClearanceMeters` from furniture, eight ways with no
/// corner cut), split into the regions a person can walk between. The floor spot of a room with no tops is chosen
/// from these (`MonitorPlacementRoom.Floor`), so there is one copy of the free floor rules.
struct GuideFreeFloor: Sendable {
    /// Each cell's region, -1 where the floor isn't free.
    let label: [Int]
    /// How many cells each region holds.
    let sizes: [Int]
}

/// Task 132: one region of `GuideFreeFloor`, with a table of sums over its cells so a point far from all of it is
/// turned down at once.
struct GuideReachedFloor: Sendable {
    let region: Int
    let cells: [Bool]
    let sums: [Int]
}

extension SensorSpotGuide {
    /// The free floor's regions (`GuideFreeFloor`).
    func freeFloor() -> GuideFreeFloor {
        let clearance = SensorSpotGuideConstants.tightFurnitureClearanceMeters
        var label = [Int](repeating: -1, count: columns * rows)
        var sizes: [Int] = []
        for start in label.indices where label[start] < 0 && isFree(SIMD2(start % columns, start / columns), clearance: clearance) {
            let region = sizes.count
            var size = 0
            var stack = [start]
            label[start] = region
            while let index = stack.popLast() {
                size += 1
                let here = SIMD2(index % columns, index / columns)
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let next = here &+ SIMD2(dx, dy)
                        guard let nextIndex = self.index(next), label[nextIndex] < 0, isFree(next, clearance: clearance) else { continue }
                        // A diagonal step never cuts the corner of a blocked cell, as in the search.
                        if dx != 0, dy != 0, !(isFree(here &+ SIMD2(dx, 0), clearance: clearance) && isFree(here &+ SIMD2(0, dy), clearance: clearance)) { continue }
                        label[nextIndex] = region
                        stack.append(nextIndex)
                    }
                }
            }
            sizes.append(size)
        }
        return GuideFreeFloor(label: label, sizes: sizes)
    }

    /// The region a route from `point` starts in: its own cell, or the nearest free one within `startSearchMeters` on
    /// its side of every wall, as `way(from:)` starts. Nil when there is none.
    func region(ofStart point: SIMD2<Float>, in floor: GuideFreeFloor) -> Int? {
        nearestFreeCell(to: point, clearance: SensorSpotGuideConstants.tightFurnitureClearanceMeters)
            .flatMap(index).map { floor.label[$0] }.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// The middles of a region's cells.
    func cellMiddles(ofRegion region: Int, in floor: GuideFreeFloor) -> [SIMD2<Float>] {
        floor.label.indices.filter { floor.label[$0] == region }.map { center(SIMD2($0 % columns, $0 / columns)) }
    }

    /// Task 132 (review 3 of it, I1): the region has room for a person to stand: a cell whose middle has `radius` of
    /// room from the walls and the furniture, less half a cell so the answer doesn't hang on where the grid falls,
    /// and whose middle lies on a scanned floor itself, half a cell inside its edge (when the room has floors). The
    /// floor's edge is no wall: a scan draws it a few cm short or past the walls.
    func hasRoomToStand(inRegion region: Int, of floor: GuideFreeFloor, radius: Float) -> Bool {
        let halfCell = SensorSpotGuideConstants.cellMeters / 2
        return floor.label.indices.contains { index in
            guard floor.label[index] == region, wallRoom[index] >= radius - halfCell - 1e-3, furnitureRoom[index] >= radius - halfCell - 1e-3 else { return false }
            let middle = center(SIMD2(index % columns, index / columns))
            return floors.isEmpty || floors.contains { $0.holds(middle, inset: halfCell) }
        }
    }

    /// The region as `GuideReachedFloor`.
    func reachedFloor(region: Int, of floor: GuideFreeFloor) -> GuideReachedFloor {
        let cells = floor.label.map { $0 == region }
        var sums = [Int](repeating: 0, count: (columns + 1) * (rows + 1))
        for r in 0..<rows {
            for c in 0..<columns {
                sums[(r + 1) * (columns + 1) + c + 1] = (cells[r * columns + c] ? 1 : 0)
                    + sums[r * (columns + 1) + c + 1] + sums[(r + 1) * (columns + 1) + c] - sums[r * (columns + 1) + c]
            }
        }
        return GuideReachedFloor(region: region, cells: cells, sums: sums)
    }

    /// A cell of `reached` lies within `reachMeters` of `point` with no wall between, the test `isReached` makes of
    /// where a person reaches a spot on the floor.
    func isWithinReach(of point: SIMD2<Float>, from reached: GuideReachedFloor) -> Bool {
        let reach = SensorSpotGuideConstants.reachMeters
        let own = cell(of: point)
        let steps = Int((reach / SensorSpotGuideConstants.cellMeters).rounded(.up))
        let c0 = min(max(own.x - steps, 0), columns), c1 = min(max(own.x + steps + 1, 0), columns)
        let r0 = min(max(own.y - steps, 0), rows), r1 = min(max(own.y + steps + 1, 0), rows)
        let width = columns + 1
        guard reached.sums[r1 * width + c1] - reached.sums[r0 * width + c1] - reached.sums[r1 * width + c0] + reached.sums[r0 * width + c0] > 0 else { return false }
        // Nearest rings first, so a point on open floor answers at once.
        for ring in 0...steps {
            for dy in -ring...ring {
                for dx in -ring...ring where max(abs(dx), abs(dy)) == ring {
                    let next = own &+ SIMD2(dx, dy)
                    guard let nextIndex = index(next), reached.cells[nextIndex] else { continue }
                    let middle = center(next)
                    guard simd_distance(middle, point) <= reach, !isAWallBetween(middle, point) else { continue }
                    return true
                }
            }
        }
        return false
    }
}

extension SensorSpotGuide.FloorRectangle {
    /// Task 132: `point` lies on the scanned floor itself (not the cell wider all round), at least `inset` inside its
    /// edge.
    func holds(_ point: SIMD2<Float>, inset: Float) -> Bool {
        let local = inverse * SIMD4<Float>(point.x, y, point.y, 1)
        let inner = half - SIMD2(repeating: SensorSpotGuideConstants.cellMeters)
        return abs(local.x) <= inner.x - inset + 1e-3 && abs(local.y) <= inner.y - inset + 1e-3
    }
}
