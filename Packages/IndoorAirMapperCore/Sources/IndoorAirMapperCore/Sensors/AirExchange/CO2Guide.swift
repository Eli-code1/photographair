import Foundation
import simd

/// Task 104, the guide's first version (co2-placement-ar-design.md in the task folder): every number of the guide in
/// one table, each marked with how sure it is. Facts about people, furniture and the Aranet4, not tuned to any room.
public enum CO2GuideConstants {
    /// The close phase starts this near the spot, seen from above (medium: arm's length plus a step, where the table
    /// fills the view), and ends only past `closeLeaveMeters` (medium: enough gap to stop flicker).
    public static let closeEnterMeters: Float = 1.6
    public static let closeLeaveMeters: Float = 2.0
    /// The aim must rest this long on a surface before the phase follows it (medium).
    public static let aimRestSeconds: Double = 0.5
    /// The Aranet4 (high): about 7 by 7 cm and 2.4 cm thick.
    public static let sensorWidthMeters: Float = 0.07
    public static let sensorThicknessMeters: Float = 0.024
    /// A patch must hold the footprint with this much to spare all round (medium).
    public static let footprintMarginMeters: Float = 0.015
    /// The ring (low: tune by eye): this wide at `ringFarMeters`, closing to the footprint with its margin at
    /// `ringNearMeters`.
    public static let ringFarDiameterMeters: Float = 0.30
    public static let ringFarMeters: Float = 1.6
    public static let ringNearMeters: Float = 0.6
    /// The pin over the spot (low: tune by eye).
    public static let pinHeightMeters: Float = 0.45
    /// Task 119 (audit m1): 9 mm, so across a room it is more than a pixel or two and doesn't shimmer.
    public static let pinLineMeters: Float = 0.009
    public static let pinDotMeters: Float = 0.06
    /// What the chevrons, the pin and the ring get with Reduce Transparency (the sensor's body is solid then,
    /// `SensorGhost.bodyOpacity`).
    public static let reduceTransparencyBoost: Float = 0.2
    /// The ghost follows the aim at most this often (medium).
    public static let ghostLooksPerSecond: Double = 15
    /// The path is made again once the person is this far off it, at most once in `pathRemakeSeconds` (medium).
    public static let pathRemakeOffMeters: Float = 0.5
    public static let pathRemakeSeconds: Double = 1
    /// Task 116: a way is kept while the person stays within this of it, seen from above (medium: a person walking
    /// wide of it round a table, the iPad swinging, stays on it).
    public static let routeLeaveMeters: Float = 0.8
    /// Another Spot skips spots this close to the current one (medium).
    public static let anotherSpotSkipMeters: Float = 0.5
    /// The edge arrow: a disc this wide, its middle this far in from the screen's edge.
    public static let arrowDiameterPoints: Float = 44
    public static let edgeInsetPoints: Float = 40
    /// At the bottom the arrow stays this far up, above the hint and Place Here, which sit at the bottom middle.
    public static let panelClearancePoints: Float = 220
    /// At the top the arrow stays this far down, below Done and the status line (review m8, medium).
    public static let topClearancePoints: Float = 110
    /// A spot within this angle of straight behind puts the arrow at the bottom middle, pointing down and around.
    public static let behindHalfAngleRadians: Float = .pi / 6
    /// Eli's open question 1 (co2-placement-ar-design.md, "Two questions for Eli"). Until he answers, Another Spot
    /// goes to the next best spot. His answer is this one line.
    public static let anotherSpotOrder: AnotherSpotOrder = .nextBest
    /// Eli's open question 2: a soft sound on entering the green and on Place Here. Not in the first version.
    public static let playsSounds = false
}

/// Which spot Another Spot goes to next.
public enum AnotherSpotOrder: String, Sendable, CaseIterable {
    /// The next in the order of the spots, best first, and round to the best again.
    case nextBest
    /// The one nearest to the person, then the next nearest.
    case nearestToPerson
}

/// Where on one green patch the sensor is led to: the point with the most room around it (not the patch's average,
/// which can fall outside an L), and only when the sensor's footprint with its margin fits there. The marked spot of
/// a room with no green is a target too.
public struct MonitorPlacementTarget: Equatable, Sendable {
    /// On the top (or the floor), in the room's scan.
    public var position: SIMD3<Float>
    /// The top's own x laid level, so the ghost stands square on it.
    public var alongX: SIMD3<Float>
    /// The furniture; nil for the marked spot on the floor.
    public var objectID: UUID?
    /// Its patch in `MonitorPlacementSpots.patches`; nil for the marked spot.
    public var patchIndex: Int?
    /// How far the target is from the patch's edge, measured square along the top.
    public var roomMeters: Float
    public var areaSquareMeters: Double
    public var isBest: Bool

    public init(position: SIMD3<Float>, alongX: SIMD3<Float>, objectID: UUID?, patchIndex: Int?, roomMeters: Float, areaSquareMeters: Double, isBest: Bool) {
        self.position = position
        self.alongX = alongX
        self.objectID = objectID
        self.patchIndex = patchIndex
        self.roomMeters = roomMeters
        self.areaSquareMeters = areaSquareMeters
        self.isBest = isBest
    }

    /// The one spot marked in a room with no green.
    public var isMarkedSpot: Bool { patchIndex == nil }
    /// The marked spot lies on the floor (the room has no top at all).
    public var isOnTheFloor: Bool { isMarkedSpot && objectID == nil }

    /// Half the footprint with its margin: the room a target needs.
    public static var neededRoomMeters: Float {
        CO2GuideConstants.sensorWidthMeters / 2 + CO2GuideConstants.footprintMarginMeters
    }

    /// The patch's point where the footprint with its margin fits on the green, nil when it fits nowhere. Room on the
    /// green is measured square along the top (the patch's cells are square to it), so it says exactly whether a square
    /// footprint fits. Task 132: of those, the point with the most room to the top's real edges
    /// (`MonitorPlacementRoom.deepest`), then the most room on the green. Ties go to the one nearest the middle of the
    /// tied points, then the first.
    public static func target(in patch: MonitorPlacementPatch, index: Int) -> MonitorPlacementTarget? {
        guard let first = patch.rectangles.first, !patch.points.isEmpty else { return nil }
        let matrix = first.transform.simdMatrix
        guard abs(matrix.determinant) > 1e-9 else { return nil }
        let inverse = matrix.inverse
        func local(_ point: SIMD3<Float>) -> SIMD2<Float> {
            let value = inverse * SIMD4<Float>(point, 1)
            return SIMD2(value.x, value.z)
        }
        var edges: [(SIMD2<Float>, SIMD2<Float>)] = []
        for loop in patch.outline where loop.count >= 2 {
            let corners = loop.map(local)
            for index in corners.indices { edges.append((corners[index], corners[(index + 1) % corners.count])) }
        }
        guard !edges.isEmpty else { return nil }
        // Second review: only points on the drawn green (a patch cut on the live top keeps its points of the scan).
        let candidates = Self.candidates(in: patch, matrix: matrix, inverse: inverse).filter { point in patch.rectangles.contains { $0.contains(point) } }
        let rooms = candidates.map { point in edges.map { Self.squareDistance(local(point), to: $0) }.min() ?? 0 }
        // Task 132: of the points with room for the sensor on the green, the one deepest on the top's real surface.
        guard let pick = MonitorPlacementRoom.deepest(candidates, greenRooms: rooms, in: patch, needed: neededRoomMeters) else { return nil }
        return MonitorPlacementTarget(position: candidates[pick], alongX: Self.level(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z)),
                                      objectID: patch.objectID, patchIndex: index, roomMeters: rooms[pick],
                                      areaSquareMeters: patch.areaSquareMeters, isBest: patch.isBest)
    }

    /// Review m3: where the sensor's middle may go. The cells' middles, and the points half a cell along and across
    /// from them that lie on the patch (the cells' shared edges and corners), so a patch two cells across (10 cm,
    /// the footprint with its margin) holds the sensor on the line between them.
    static func candidates(in patch: MonitorPlacementPatch, matrix: simd_float4x4, inverse: simd_float4x4) -> [SIMD3<Float>] {
        let locals = patch.points.map { inverse * SIMD4<Float>($0, 1) }
        func halfStep(_ values: [Float]) -> Float? {
            let sorted = Set(values.map { ($0 * 10_000).rounded() / 10_000 }).sorted()
            let gaps = zip(sorted, sorted.dropFirst()).map { $1 - $0 }.filter { $0 > 1e-3 }
            return gaps.min().map { $0 / 2 }
        }
        let alongX = [Float(0)] + (halfStep(locals.map(\.x)).map { [$0] } ?? [])
        let alongZ = [Float(0)] + (halfStep(locals.map(\.z)).map { [$0] } ?? [])
        var result = patch.points
        for local in locals {
            for dx in alongX {
                for dz in alongZ where dx != 0 || dz != 0 {
                    let world = matrix * SIMD4<Float>(local.x + dx, local.y, local.z + dz, 1)
                    let point = SIMD3(world.x, world.y, world.z)
                    if patch.rectangles.contains(where: { $0.contains(point) }) { result.append(point) }
                }
            }
        }
        return result
    }

    /// Review S3 of task 116: the spot moved this far, seen from above, to where the sensor fits: the way to it is
    /// looked for again (medium). Task 135: a shorter move keeps the way, and its last step on to the table is aimed
    /// at the new spot.
    public static let footingMovesRouteMeters: Float = 0.3
    /// Task 135 (the owner's Tester room, build 103: the spot moved 0.36 m only seconds after the green was cut): the
    /// spot moves to where the sensor fits once that lies this far from it, seen from above, at the same update, so the
    /// pin, the see-through sensor, the ring, Place Here and the route agree at once. A change of height alone never
    /// moves it.
    public static let footingMovesSpotMeters: Float = 0.01

    /// Second review m3: where the spot moves to, nil while it stays: the footing on the drawn green when it lies more
    /// than `footingMovesSpotMeters` from the target (task 135; it was `footingMovesRouteMeters`).
    public static func followedSpot(of target: MonitorPlacementTarget, in shown: MonitorPlacementSpots) -> SIMD3<Float>? {
        guard let footing = footing(of: target, in: shown),
              simd_distance(SIMD2(target.position.x, target.position.z), SIMD2(footing.x, footing.z)) > footingMovesSpotMeters else { return nil }
        return footing
    }

    /// Task 135, fix round 1 (I1): as `followedSpot(of:in:)`, and back to the scan's own spot (`planned`, the most
    /// room choice of task 132) as soon as the whole sensor fits there again, so a spot moved by a cut that is later
    /// undone (a plane grew, a part was read again) returns to it.
    public static func followedSpot(of target: MonitorPlacementTarget, planned: MonitorPlacementTarget?, in shown: MonitorPlacementSpots) -> SIMD3<Float>? {
        if let planned, planned.patchIndex == target.patchIndex,
           simd_distance(SIMD2(target.position.x, target.position.z), SIMD2(planned.position.x, planned.position.z)) > footingMovesSpotMeters,
           let back = footing(of: planned, in: shown),
           simd_distance(SIMD2(back.x, back.z), SIMD2(planned.position.x, planned.position.z)) <= 1e-5 {
            return back
        }
        return followedSpot(of: target, in: shown)
    }

    public static func footingMovesTheRoute(from spot: SIMD3<Float>, to footing: SIMD3<Float>) -> Bool {
        simd_distance(SIMD2(spot.x, spot.z), SIMD2(footing.x, footing.z)) > footingMovesRouteMeters
    }

    /// Task 116 (the owner: no green spot hanging off the table): where the sensor at this target stands on the green
    /// as the camera draws it (`MonitorSpotLiveTops.shown`): at the target, at the drawn height under it, while the
    /// whole sensor with its margin lies on drawn green there; else at the drawn green's point with the most room
    /// (part of it is left out over the floor past the real edge); nil when nothing of its patch is drawn or the
    /// sensor fits nowhere on it. The marked spot keeps its place.
    public static func footing(of target: MonitorPlacementTarget, in shown: MonitorPlacementSpots) -> SIMD3<Float>? {
        guard let index = target.patchIndex else {
            guard target.objectID != nil else { return target.position }
            return shown.fallback.map { SIMD3(target.position.x, $0.position.y, target.position.z) }
        }
        guard shown.patches.indices.contains(index) else { return nil }
        let patch = shown.patches[index]
        guard !patch.rectangles.isEmpty else { return nil }
        if let under = SensorGhost.drawnHeight(under: target.position, alongX: target.alongX, in: patch) {
            return SIMD3(target.position.x, under, target.position.z)
        }
        return Self.target(in: patch, index: index)?.position
    }

    /// Every target of the room: the best patch first, then the rest in the greens' order (task 132), or the one
    /// marked spot.
    public static func targets(of spots: MonitorPlacementSpots) -> [MonitorPlacementTarget] {
        let found = spots.patches.enumerated().compactMap { target(in: $0.element, index: $0.offset) }
        // Task 132: in the order `MonitorPlacementSpots.find` ranked the greens (`MonitorPlacementRoom.order`).
        if !found.isEmpty { return MonitorPlacementRoom.ordered(found, in: spots) }
        guard let fallback = spots.fallback else { return [] }
        let matrix = fallback.rectangle.transform.simdMatrix
        return [MonitorPlacementTarget(position: fallback.position, alongX: level(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z)),
                                       objectID: fallback.objectID, patchIndex: nil, roomMeters: 0, areaSquareMeters: 0, isBest: true)]
    }

    /// The target Another Spot goes to after `current`: the next in `order`, skipping spots within
    /// `anotherSpotSkipMeters` of the current one, and round to the best again. The same one when there is no other.
    public static func next(after current: Int, in targets: [MonitorPlacementTarget], person: SIMD3<Float>?,
                            order: AnotherSpotOrder = CO2GuideConstants.anotherSpotOrder) -> Int {
        guard targets.indices.contains(current), targets.count > 1 else { return targets.isEmpty ? 0 : min(max(current, 0), targets.count - 1) }
        let here = targets[current].position
        func far(_ index: Int) -> Bool {
            simd_distance(SIMD2(targets[index].position.x, targets[index].position.z), SIMD2(here.x, here.z)) > CO2GuideConstants.anotherSpotSkipMeters
        }
        let later = (1..<targets.count).map { (current + $0) % targets.count }
        switch order {
        case .nextBest:
            return later.first(where: far) ?? (current == 0 ? current : 0)
        case .nearestToPerson:
            guard let person else { return later.first(where: far) ?? 0 }
            let open = later.filter(far)
            return open.min { simd_distance(targets[$0].position, person) < simd_distance(targets[$1].position, person) } ?? 0
        }
    }

    /// The distance from a point to a segment, measured square (the larger of the two sideways distances) for a
    /// segment along x or z, and straight for any other.
    static func squareDistance(_ point: SIMD2<Float>, to segment: (SIMD2<Float>, SIMD2<Float>)) -> Float {
        let (a, b) = segment
        let low = simd_min(a, b), high = simd_max(a, b)
        if abs(a.x - b.x) < 1e-4 || abs(a.y - b.y) < 1e-4 {
            let dx = max(low.x - point.x, 0, point.x - high.x)
            let dy = max(low.y - point.y, 0, point.y - high.y)
            return max(dx, dy)
        }
        return SensorSpotGuide.distance(point, toSegment: segment)
    }

    static func level(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        return simd_length(flat) > 1e-6 ? simd_normalize(flat) : SIMD3(1, 0, 0)
    }
}

/// Task 119 (audit M2), moved here in the review of task 122 so it is tested: one fixed draw order for everything on a
/// table (the camera screen's `CO2GuideRenderer.sortOnTheTable`), so what shows never depends on distance sorting. The
/// sensor comes after the green, which writes no depth (`MonitorPlacementSpots.greenWritesDepth`), so the sensor
/// standing on the real top under the lifted green shows whole over it.
public enum MonitorTableDrawOrder: Int32, CaseIterable, Sendable { case greenFill = 0, greenEdge, ring, shadow, glow, sensorBody, sensorScreen }

/// The see-through sensor: where its footprint's corners lie, and whether the whole footprint is on the green.
public enum SensorGhost {
    /// The four corners of the footprint around `center`, square to `alongX`.
    public static func corners(at center: SIMD3<Float>, alongX: SIMD3<Float>, halfMeters: Float = CO2GuideConstants.sensorWidthMeters / 2) -> [SIMD3<Float>] {
        samples(at: center, alongX: alongX, halfMeters: halfMeters, steps: [-1, 1])
    }

    /// The whole footprint lies on the patch: its corners, the middles of its sides and its middle (no hole of a
    /// cell can hide between them).
    public static func fits(at center: SIMD3<Float>, alongX: SIMD3<Float>, in patch: MonitorPlacementPatch) -> Bool {
        samples(at: center, alongX: alongX, halfMeters: CO2GuideConstants.sensorWidthMeters / 2, steps: [-1, 0, 1])
            .allSatisfy { point in patch.rectangles.contains { $0.contains(point) } }
    }

    /// Task 116 (the owner: "under the circle, it's like transparent. I feel like that's just kind of confusing"): the
    /// sensor reads as the real one, mostly solid (low: tune by eye), fully solid with Reduce Transparency. Task 119 (the
    /// owner, build 100: "restyle the co2 monitor a bit to make it more like the white box from before"): a white body
    /// as the real Aranet4 and the earlier box, with its light e-ink screen; good spot or not shows as a soft green or
    /// grey glow at its base, not by tinting the body.
    public static func bodyOpacity(reduceTransparency: Bool) -> Float { reduceTransparency ? 1 : 0.92 }
    /// Its screen face toward the person, solid.
    public static let screenOpacity: Float = 1
    /// The screen's grey, 0 black to 1 white: a light e-ink grey, a little darker than the body so it reads.
    public static let screenBrightness: Float = 0.8
    /// The body's rim round the screen, on each side.
    public static let screenInsetMeters: Float = 0.008
    /// Task 119: the body's white (the same for every look; placed, it is fully solid).
    public static let bodyBrightness: Float = 0.96
    /// Task 119: the glow at the base breathes between these, once every `glowBreathSeconds` (gentle, as the pin's).
    public static let glowLowOpacity: Float = 0.55
    public static let glowHighOpacity: Float = 0.9
    public static let glowBreathSeconds: Double = 2.4
    /// Task 119: the glow round the base reaches this many times the sensor's width across.
    public static let glowWidthShare: Float = 2.2

    /// How far over the surface under it the sensor stands. Task 122 (the owner, build 101: "the box is too high above
    /// the countertop"): on the real top, a few millimetres up, also on the drawn green. Task 119 (audit M2) stood it on
    /// the green's fill and dashed edge, which lie 2 to 2.3 cm over the top so the table's live mesh doesn't hide
    /// them, so its base floated 2.5 cm over the counter. The green is drawn first in the table's fixed order and
    /// writes no depth, so the sensor drawn after it shows whole over it.
    public static func standLiftMeters(onDrawnGreen: Bool) -> Float {
        onDrawnGreen ? 0.004 : 0.002
    }

    /// Task 119 (audit M2): where the sensor is drawn for a place on a surface: on the drawn green it stands on it. The
    /// camera screen and the harness both use this.
    /// Second review S1 of task 119: a reading this much or less over the green (or under it) is the green; higher
    /// (a book, a laptop) keeps its own height, as Place Here does.
    /// Review of task 122: 3 cm, the same band as Place Here (`MonitorSpotLiveTops.onTheTopMeters`), so a thing 3 to
    /// 4 cm thick is never taken for the table.
    public static var snapToGreenAboveMeters: Float { MonitorSpotLiveTops.onTheTopMeters }

    /// Review M1 of task 119: on the green it stands on the green's own height (where its fill and dashed edge are
    /// drawn), not on the aim's reading, which wanders a centimetre or two round it; seen from above it stays at the aim.
    public static func standingPoint(_ position: SIMD3<Float>, spots: MonitorPlacementSpots) -> SIMD3<Float> {
        // Second review S1: a reading well over the green (a book, a laptop) keeps its own height, as Place Here does.
        guard let level = drawnGreenLevel(under: position, in: spots), position.y <= level + snapToGreenAboveMeters + 1e-5 else {
            return position + SIMD3(0, standLiftMeters(onDrawnGreen: false), 0)
        }
        return SIMD3(position.x, level + standLiftMeters(onDrawnGreen: true), position.z)
    }

    /// Task 122, for the recorder: where the sensor's base stands for a place on a surface, the live top under it
    /// (the drawn green's own height, nil off the green) and where the green's fill is drawn over it.
    public static func heights(at position: SIMD3<Float>, spots: MonitorPlacementSpots) -> (base: Float, top: Float?, green: Float?) {
        let top = drawnGreenLevel(under: position, in: spots)
        return (standingPoint(position, spots: spots).y, top, top.map { $0 + MonitorPlacementSpots.drawingLiftMeters })
    }

    /// Review M1 of task 119: the height of the drawn green (a patch's rectangle or the marked spot) under `point`, the
    /// one nearest its height; nil off the green.
    static func drawnGreenLevel(under point: SIMD3<Float>, in spots: MonitorPlacementSpots) -> Float? {
        let rectangles = spots.patches.flatMap(\.rectangles) + (spots.fallback.map { [$0.rectangle] } ?? [])
        return rectangles.filter { $0.contains(point) }.map { $0.transform.position.y }.min { abs($0 - point.y) < abs($1 - point.y) }
    }

    /// Task 122: the glow at the sensor's base is green only on drawn green, never on the floor (a room with no tops
    /// has its marked spot there, with nothing green drawn).
    public static func glowsGreen(fitsTheGreen: Bool, onTheFloor: Bool) -> Bool { fitsTheGreen && !onTheFloor }

    /// Task 119: the point lies on drawn green (a patch or the marked spot), seen from above, at its height.
    public static func isOnDrawnGreen(_ point: SIMD3<Float>, in spots: MonitorPlacementSpots) -> Bool {
        spots.patches.contains { patch in patch.rectangles.contains { $0.contains(point) } } || spots.fallback?.contains(point) == true
    }

    /// Task 119: how strongly the soft glow at its base shows (green on the green, grey off it): breathing gently
    /// between its low and high, steady at its high with Reduce Motion, solid with Reduce Transparency.
    public static func baseGlowOpacity(seconds: Double, reduceMotion: Bool, reduceTransparency: Bool) -> Float {
        if reduceTransparency { return 1 }
        guard !reduceMotion, seconds.isFinite else { return glowHighOpacity }
        let wave = Float(0.5 - 0.5 * cos(2 * Double.pi * seconds / glowBreathSeconds))
        return glowLowOpacity + (glowHighOpacity - glowLowOpacity) * wave
    }

    /// Task 116: the height of the drawn green under `center` when the whole footprint with its margin lies on the
    /// patch's drawn rectangles, seen from above (a patch on two levels has rectangles at two heights); nil otherwise.
    static func drawnHeight(under center: SIMD3<Float>, alongX: SIMD3<Float>, in patch: MonitorPlacementPatch) -> Float? {
        let half = CO2GuideConstants.sensorWidthMeters / 2 + CO2GuideConstants.footprintMarginMeters
        let onTheGreen = samples(at: center, alongX: alongX, halfMeters: half, steps: [-1, 0, 1]).allSatisfy { point in
            patch.rectangles.contains { $0.contains(point, heightToleranceMeters: .greatestFiniteMagnitude) }
        }
        guard onTheGreen else { return nil }
        return patch.rectangles.first { $0.contains(center, heightToleranceMeters: .greatestFiniteMagnitude) }?.transform.position.y
    }

    /// Where the see-through sensor stands.
    public enum Place: String, Equatable, Sendable {
        /// Far away: no ghost.
        case none
        /// Where the aim meets a level surface: exactly where Place Here would put the sensor.
        case atTheAim
        /// On the spot, while the aim meets no level surface.
        case atTheSpot
    }

    /// Review S6 of task 104: up close the ghost stands where the aim meets a level surface from the first look, not
    /// only once the aim has rested, so a sensor set in the ghost is where Place Here stores it. Only while the aim
    /// meets no level surface does it stand on the spot to show where to go.
    public static func place(stage: CO2GuidePhase.Stage, aimIsOnALevelSurface: Bool) -> Place {
        guard stage != .far else { return .none }
        return aimIsOnALevelSurface ? .atTheAim : .atTheSpot
    }

    /// The footprint lies on one of the room's patches.
    public static func fits(at center: SIMD3<Float>, alongX: SIMD3<Float>, in spots: MonitorPlacementSpots) -> Bool {
        spots.patches.contains { fits(at: center, alongX: alongX, in: $0) }
    }

    /// What Place Here stores.
    public enum PlaceHere: String, Equatable, Sendable {
        /// Where the cross meets a surface (the ghost stands there, or no ghost is shown).
        case theAim
        /// The top straight down under the spot, where the ghost stands.
        case theTopUnderTheSpot
        /// Task 127: the surface straight down under the ghost, held where the aim was while the cross has just left
        /// it (`SensorGhostHold`).
        case theSurfaceUnderTheGhost
        /// Review 1 of task 127, I2: the held ghost is off the screen, so nothing is stored ("Aim at where the sensor
        /// sits" in the panel).
        case nothing
    }

    /// Review 2, M1: whenever the ghost is shown, Place Here stores where it stands, which is where the person set the
    /// sensor. With the ghost on the spot (the cross on a wall, a monitor, or nothing), the top straight down under
    /// the spot; never the cross.
    public static func placeHereTakes(_ place: Place) -> PlaceHere {
        switch place {
        case .none, .atTheAim: return .theAim
        case .atTheSpot: return .theTopUnderTheSpot
        }
    }

    /// The top found straight down under the spot counts only where the ghost stands: level, within 2 cm of the spot
    /// seen from above, and at the top's height (`MonitorPlacementSpots.heightToleranceMeters`; review S5 of task 108:
    /// farther over a top drawn on its box, whose real surface wasn't found).
    public static func isUnderTheSpot(_ point: SIMD3<Float>, normalY: Float, spot: SIMD3<Float>,
                                      heightToleranceMeters: Float = MonitorPlacementSpots.heightToleranceMeters) -> Bool {
        guard SpatialMath.isFinite(point), normalY > 0.9 else { return false }
        return simd_distance(SIMD2(point.x, point.z), SIMD2(spot.x, spot.z)) <= 0.02
            && abs(point.y - spot.y) <= heightToleranceMeters
    }

    /// Review 2, m5: the fit on the patch under `center`, tested along that patch's own top (a second table may be
    /// turned), with that top's x for drawing the ghost square to it. Nil off every patch.
    public static func fit(at center: SIMD3<Float>, in spots: MonitorPlacementSpots) -> (fits: Bool, alongX: SIMD3<Float>)? {
        guard let patch = spots.patches.first(where: { $0.rectangles.contains { $0.contains(center) } }),
              let first = patch.rectangles.first else { return nil }
        let matrix = first.transform.simdMatrix
        let alongX = MonitorPlacementTarget.level(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z))
        return (fits(at: center, alongX: alongX, in: patch), alongX)
    }

    /// The ghost's screen turned to the person but square to its top: of the top's four level ways, the one nearest
    /// to `facing`.
    public static func squareFacing(toward facing: SIMD3<Float>, alongX: SIMD3<Float>) -> SIMD3<Float> {
        let x = MonitorPlacementTarget.level(alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        let ways = [x, -x, z, -z]
        return ways.max { simd_dot($0, facing) < simd_dot($1, facing) } ?? facing
    }

    private static func samples(at center: SIMD3<Float>, alongX: SIMD3<Float>, halfMeters: Float, steps: [Float]) -> [SIMD3<Float>] {
        let x = MonitorPlacementTarget.level(alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        return steps.flatMap { a in steps.map { b in center + x * (a * halfMeters) + z * (b * halfMeters) } }
    }
}

/// The ring lying round the spot up close: it closes as the person comes nearer.
public enum GuideRing {
    /// The footprint with its margin: the ring's smallest.
    public static var nearDiameterMeters: Float {
        CO2GuideConstants.sensorWidthMeters + 2 * CO2GuideConstants.footprintMarginMeters
    }

    /// Task 116 (the owner: "there's like a green circle in the thing. I don't understand what that is"): never a
    /// circle round the sensor. Review m1: up close the ring marks the spot while the sensor stands elsewhere (the aim
    /// on another table or the floor) or isn't shown, so the spot is always marked by one thing.
    public static let awayFromTheSpotMeters: Float = 0.15

    /// Second review m1: the ring's line keeps clear of the sensor: the sensor stands outside the ring by half its
    /// width and a few centimetres more.
    public static let clearOfTheSensorMeters: Float = 0.03

    /// Task 122 (the owner, build 101: "there was a green circle on the floor and I dont know why"): never a ring on
    /// the floor (the marked spot of a room with no tops).
    public static func isShown(stage: CO2GuidePhase.Stage, ghostDistanceFromSpotMeters: Float?, ringDiameterMeters: Float, isPlaced: Bool,
                               targetIsOnTheFloor: Bool) -> Bool {
        !targetIsOnTheFloor
            && isShown(stage: stage, ghostDistanceFromSpotMeters: ghostDistanceFromSpotMeters, ringDiameterMeters: ringDiameterMeters, isPlaced: isPlaced)
    }

    public static func isShown(stage: CO2GuidePhase.Stage, ghostDistanceFromSpotMeters: Float?, ringDiameterMeters: Float, isPlaced: Bool) -> Bool {
        guard isShown(stage: stage, ghostDistanceFromSpotMeters: ghostDistanceFromSpotMeters, isPlaced: isPlaced) else { return false }
        guard let distance = ghostDistanceFromSpotMeters else { return true }
        return distance > ringDiameterMeters / 2 + CO2GuideConstants.sensorWidthMeters / 2 + clearOfTheSensorMeters
    }

    public static func isShown(stage: CO2GuidePhase.Stage, ghostDistanceFromSpotMeters: Float?, isPlaced: Bool) -> Bool {
        guard stage != .far, !isPlaced else { return false }
        guard let distance = ghostDistanceFromSpotMeters else { return true }
        return distance > awayFromTheSpotMeters
    }

    public static func diameter(distanceMeters: Float) -> Float {
        let far = CO2GuideConstants.ringFarMeters, near = CO2GuideConstants.ringNearMeters
        guard distanceMeters.isFinite else { return CO2GuideConstants.ringFarDiameterMeters }
        let t = min(max((distanceMeters - near) / (far - near), 0), 1)
        return nearDiameterMeters + (CO2GuideConstants.ringFarDiameterMeters - nearDiameterMeters) * t
    }
}

/// What the aim in the middle of the screen is on, for the phase.
public enum CO2GuideAimState: String, Equatable, Sendable {
    /// No surface the iPad can measure.
    case none
    case green
    /// The one spot marked in a room with no green.
    case markedSpot
    case notGreen

    public init(_ aim: MonitorAim?) {
        switch aim?.look {
        case nil: self = .none
        case .good?: self = .green
        case .bestInRoom?: self = .markedSpot
        case .advice?: self = .notGreen
        }
    }
}

/// The phase of the walk to the spot: far (follow the arrows), close (within 1.6 m until past 2.0 m), on the green
/// and off it (the aim rested half a second). Far away nothing under the camera is judged at all.
public struct CO2GuidePhase: Equatable, Sendable {
    public enum Stage: String, Equatable, Sendable, CaseIterable {
        case far, close, onGreen, offGreen
    }

    public private(set) var stage: Stage = .far
    private var isClose = false
    /// The aim state the stage shows, and the newest one with when it began.
    private var shownAim: CO2GuideAimState = .none
    private var newestAim: CO2GuideAimState = .none
    private var newestSince: TimeInterval = 0

    public init() {}

    /// Up close the aim marker judges the aim and shows its line.
    public var judgesTheAim: Bool { stage != .far }

    @discardableResult
    public mutating func update(distanceMeters: Float?, aim: CO2GuideAimState, now: TimeInterval) -> Stage {
        if let distance = distanceMeters, distance.isFinite {
            if !isClose, distance <= CO2GuideConstants.closeEnterMeters { isClose = true }
            if isClose, distance > CO2GuideConstants.closeLeaveMeters { isClose = false }
        }
        guard isClose else {
            shownAim = .none
            newestAim = .none
            newestSince = now
            stage = .far
            return stage
        }
        if aim != newestAim {
            newestAim = aim
            newestSince = now
        }
        if newestAim != shownAim, now - newestSince >= CO2GuideConstants.aimRestSeconds - 1e-9 {
            shownAim = newestAim
        }
        switch shownAim {
        case .none: stage = .close
        case .green, .markedSpot: stage = .onGreen
        case .notGreen: stage = .offGreen
        }
        return stage
    }

    /// Review M2: the aim the stage showed is forgotten (the target changed), so a new rest of half a second is
    /// needed before the stage follows the aim again.
    /// Review 2, m4: `distanceMeters` is the new spot's, so the stage is measured from it at once, with no carry over
    /// of the old spot's close range.
    public mutating func forgetTheAim(at now: TimeInterval, distanceMeters: Float? = nil) {
        shownAim = .none
        newestAim = .none
        newestSince = now
        if let distanceMeters, distanceMeters.isFinite { isClose = distanceMeters <= CO2GuideConstants.closeEnterMeters }
        stage = isClose ? .close : .far
    }

    /// Review 2, m3: after a pause in the looks the newest aim's rest starts again now, what is shown stays.
    public mutating func restartTheRest(at now: TimeInterval) {
        newestSince = now
    }

    /// The one hint line of the screen.
    public static func hint(for stage: Stage, target: MonitorPlacementTarget?) -> String {
        message(for: stage, target: target).texts[0]
    }

    /// Review m2 of task 108: while the green under the target isn't drawn yet (its live top not found), the line
    /// doesn't send the person to a green they can't see.
    /// Task 119 (audit m4): `isPlaced` says "Placed" for the half second the white sensor shows.
    public static func message(for stage: Stage, target: MonitorPlacementTarget?, greenIsShown: Bool, isPlaced: Bool = false) -> AppMessage {
        if isPlaced { return .co2GuidePlaced }
        guard target != nil, !greenIsShown else { return message(for: stage, target: target) }
        return .co2GuideFindingSpot
    }

    public static func message(for stage: Stage, target: MonitorPlacementTarget?) -> AppMessage {
        // Review S4: a room with no spot to lead to is not told to go to one.
        guard let target else { return .co2GuideNoSpot }
        switch stage {
        case .far: return .co2GuideGoToSpot
        case .close, .onGreen, .offGreen: return target.isOnTheFloor ? .co2GuideNoTopHere : .co2GuideSetOnGreen
        }
    }

    /// The marker's line shows only off the green and over the marked spot; on the green the check mark says it.
    public static func showsLine(of aim: MonitorAim) -> Bool {
        if case .good = aim.look { return false }
        return true
    }
}

/// The guide's words. Every one is in an `AppMessage`.
public enum CO2GuideText {
    public static let goToSpot = "Go to the green spot"
    /// Task 119 (audit m4): the panel's line for the half second after Place Here.
    public static let placed = "Placed"
    public static let setOnGreen = "Set the sensor on the green"
    /// Task 119 (audit m5): plainer, as the other lines (was "Set it on something table high here").
    public static let noTopHere = "Set it on a table or shelf near here"
    /// Review S4: while the spots are worked out (a few seconds in a furnished room).
    public static let findingSpot = "Finding the best spot"
    /// Review S4: a room with no spot to lead to (no scan to work one out from).
    /// Task 122 (the owner: "unless there is no spot in which case say that the app cant find the best spot"): Place Here
    /// still works anywhere, so the next step stays.
    public static let noSpot = "The iPad can't find a best spot in this room. Set the sensor on a table or shelf, then tap Place Here"
    /// Review 2, M1: Place Here with the see-through sensor on the spot, and no top found under it.
    public static let aimAtTheTop = "Aim at where the sensor sits"
    /// Task 116: under the big arrow, when neither the floor arrows nor the spot are on the screen.
    public static let arrowsThisWay = "The arrows are this way"
    public static let spotThisWay = "The spot is this way"
    /// Button titles, in Title Case.
    public static let placeHere = "Place Here"
    public static let anotherSpot = "Another Spot"

    /// The edge arrow's VoiceOver label.
    public static func direction(_ side: EdgePointer.Side) -> String {
        switch side {
        case .ahead: return "Green spot ahead"
        case .left: return "Green spot to your left"
        case .right: return "Green spot to your right"
        case .behind: return "Green spot behind you"
        }
    }

    public static var directionTexts: [String] { EdgePointer.Side.allCases.map(direction) }

    /// Review S6 of task 116: the big arrow's VoiceOver label while it points at the floor arrows.
    public static func arrowsDirection(_ side: EdgePointer.Side) -> String {
        switch side {
        case .ahead: return "Arrows ahead"
        case .left: return "Arrows to your left"
        case .right: return "Arrows to your right"
        case .behind: return "Arrows behind you"
        }
    }

    public static var arrowsDirectionTexts: [String] { EdgePointer.Side.allCases.map(arrowsDirection) }
}
