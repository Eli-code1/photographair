import Foundation
import simd

public extension CO2GuideConstants {
    /// Task 127 (A3): the white sensor changes place (between the aim and the spot, or to another surface at the aim)
    /// only once the new place has held this long (medium: about five looks at 15 a second, short enough that a
    /// deliberate aim is followed at once to the eye, long enough that a reading that comes and goes every other look
    /// never moves it). Review 1, I2: and goes back to the spot once its own place hasn't been seen this long.
    static let ghostHoldSeconds: TimeInterval = 0.3
    /// Task 127: a pause in the looks longer than this starts the wait again, so two looks far apart never count as
    /// holding.
    static let ghostHoldGapSeconds: TimeInterval = 0.5
    /// Review 1 of task 127, I1: a reading at the aim is on the surface the ghost stands on only this near the last
    /// one it followed, seen from above (or on the same drawn patch). A cross sweeping over one table moves a few
    /// centimetres a look at 15 looks a second; a desk and the bed beside it at one height lie a metre apart.
    static let ghostSameSurfaceStepMeters: Float = 0.25
    /// Review 2 of task 127, Minor 1: a held place at the aim that hasn't been seen this long gives way to the spot.
    /// Longer than the hold, so a new place holding steadily (after one look on the floor or an edge on the way) wins
    /// first and the ghost goes straight there, never by way of the spot.
    static let ghostDropBackSeconds: TimeInterval = 0.5
}

/// Task 127 (A3, the owner on build 102: "It looked like the green thing was way. way off the table"). His log showed
/// the white sensor flipping every look, 70 to 80 ms apart, for about 10 s, between the spot and wherever the aim met a
/// level surface (the floor, the bed): `SensorGhost.place` decides from one look's raycast, and the bed's soft surface
/// read level one look and not the next. The ghost now keeps its last place until another one has held for
/// `ghostHoldSeconds` of looks on end, as the held green height does (`MonitorSpotLiveTops.holdMeters` and
/// `holdSeconds`, task 122).
///
/// Review 1 of task 127: a surface is the same only at its height and near (I1); the hold never gets stuck (I2): a held
/// place at the aim that hasn't been seen for `ghostHoldSeconds` of looks gives way to the spot, and a reading on the
/// target's own drawn green waits together with the spot.
///
/// What the ghost stands on while it is held decides what Place Here stores (review 2, M1 of task 104: always where
/// the ghost stands): held on the spot, the top straight down under the spot; held at an aim the cross has just left,
/// the surface straight down under the ghost while the ghost is on the screen
/// (`SensorGhost.PlaceHere.theSurfaceUnderTheGhost`, else nothing); only while it `followsTheAim` the cross itself.
public struct SensorGhostHold: Equatable, Sendable {
    /// One look's place by itself, with what the aim met.
    public struct Look: Equatable, Sendable {
        public var place: SensorGhost.Place
        /// The level surface the aim met (only for `.atTheAim`).
        public var aim: SIMD3<Float>?
        /// The drawn green patch the aim lies on, nil off every patch.
        public var patch: Int?
        /// The aim lies on the target's own drawn green: for the wait, it agrees with the spot.
        public var onTheTargetsGreen: Bool

        public init(_ place: SensorGhost.Place, aim: SIMD3<Float>? = nil, patch: Int? = nil, onTheTargetsGreen: Bool = false) {
            self.place = place
            self.aim = place == .atTheAim ? aim : nil
            self.patch = place == .atTheAim ? patch : nil
            self.onTheTargetsGreen = place == .atTheAim && onTheTargetsGreen
        }

        var isLikeTheSpot: Bool { place == .atTheSpot || onTheTargetsGreen }
    }

    /// Where the ghost stands now.
    public private(set) var place: SensorGhost.Place = .none
    /// The reading the ghost stands on at the aim (the newest one on its surface), nil at the spot or with no ghost.
    public private(set) var heldAim: SIMD3<Float>?
    public var heldSurfaceY: Float? { heldAim?.y }
    /// The ghost stands at the aim and the newest look's aim is on its surface, so it stands under the cross.
    public private(set) var followsTheAim = false
    /// For the recorder: how often the ghost changed place (aim or spot, or another surface at the aim).
    public private(set) var moves = 0
    /// For the recorder (review 1, the open point): the newest look's aim on a level surface the ghost doesn't stand
    /// on (it never held), nil when the newest look agrees with where the ghost stands.
    public private(set) var newestUnheldAim: SIMD3<Float>?
    /// The drawn patch the held reading lies on (nil off every patch).
    public private(set) var heldPatch: Int?
    private var waiting: Look?
    private var waitingSince: TimeInterval = 0
    /// Review 1, I2: since when the held place hasn't been seen (the first look that didn't agree with it).
    private var unseenSince: TimeInterval?
    private var lastLookAt: TimeInterval?

    public init() {}

    /// Two readings this close in height can be one surface: the LiDAR's reading of one top wanders two to four
    /// centimetres from one look to the next (task 122, `MonitorSpotLiveTops.sameLevelMeters`).
    public static var sameSurfaceMeters: Float { MonitorSpotLiveTops.sameLevelMeters }

    /// Task 127, review 1, Minor 2: the ghost was dropped, the target changed or the numbers moved (a position check
    /// passed again, the true floor shift changed): what was held is forgotten, and the next look shows at once.
    public mutating func forget() {
        self = SensorGhostHold()
    }

    /// Task 127's first form, kept for its tests: a place and the height of the aim's surface.
    @discardableResult
    public mutating func update(_ newest: SensorGhost.Place, aimY: Float?, now: TimeInterval) -> SensorGhost.Place {
        update(Look(newest, aim: aimY.map { SIMD3(0, $0, 0) }), now: now)
    }

    /// One look. Returns where the ghost stands.
    @discardableResult
    public mutating func update(_ look: Look, now: TimeInterval) -> SensorGhost.Place {
        let step = lastLookAt.map { now - $0 } ?? 0
        let paused = step > CO2GuideConstants.ghostHoldGapSeconds
        lastLookAt = now
        // Far away there is no ghost at once, and up close it shows at once where the first look puts it.
        guard look.place != .none, place != .none else {
            show(look)
            return place
        }
        if isHeld(look) {
            waiting = nil
            unseenSince = nil
            newestUnheldAim = nil
            if look.place == .atTheAim {
                heldAim = look.aim ?? heldAim
                // Review 2, Minor 2: the newest reading's patch, nil off every patch, so a patch never outlives it.
                heldPatch = look.patch
            }
            followsTheAim = place == .atTheAim
            return place
        }
        followsTheAim = false
        if paused || unseenSince == nil { unseenSince = now }
        if let waiting, !paused, Self.waitTogether(look, waiting) {
            self.waiting = look
            if now - waitingSince >= CO2GuideConstants.ghostHoldSeconds - 1e-9 {
                moves += 1
                show(look)
                return place
            }
        } else {
            waiting = look
            waitingSince = now
        }
        // Review 1, I2: a held place at the aim that hasn't been seen for the hold's time gives way to the spot, even
        // when no single new place held (two of them taking turns).
        if place == .atTheAim, let unseenSince, now - unseenSince >= CO2GuideConstants.ghostDropBackSeconds - 1e-9 {
            moves += 1
            show(Look(.atTheSpot))
        }
        newestUnheldAim = look.place == .atTheAim ? look.aim : nil
        return place
    }

    private mutating func show(_ look: Look) {
        place = look.place
        heldAim = look.aim
        heldPatch = look.patch
        followsTheAim = look.place == .atTheAim
        waiting = nil
        unseenSince = nil
        newestUnheldAim = nil
    }

    /// The look agrees with where the ghost stands.
    private func isHeld(_ look: Look) -> Bool {
        guard look.place == place else { return false }
        guard place == .atTheAim else { return true }
        return Self.sameSurface(look, heldAim, heldPatch)
    }

    /// Two looks wait together for the hold: the spot and the target's own green, or one surface.
    private static func waitTogether(_ a: Look, _ b: Look) -> Bool {
        if a.isLikeTheSpot && b.isLikeTheSpot { return true }
        guard a.place == .atTheAim, b.place == .atTheAim else { return false }
        return sameSurface(a, b.aim, b.patch)
    }

    /// Review 2 of task 127, I1: a reading is on the surface the ghost stands on (Place Here's fresh hit, judged by the
    /// hold's own rule).
    public static func isOnTheSameSurface(_ look: Look, as held: SIMD3<Float>, patch heldPatch: Int?) -> Bool {
        look.place == .atTheAim && sameSurface(look, held, heldPatch)
    }

    /// Review 1, I1: at one height and near (or on the same drawn patch).
    private static func sameSurface(_ look: Look, _ other: SIMD3<Float>?, _ otherPatch: Int?) -> Bool {
        guard let aim = look.aim, let other else { return true }
        guard abs(aim.y - other.y) <= sameSurfaceMeters + 1e-6 else { return false }
        if let patch = look.patch, patch == otherPatch { return true }
        return simd_distance(SIMD2(aim.x, aim.z), SIMD2(other.x, other.z)) <= CO2GuideConstants.ghostSameSurfaceStepMeters + 1e-6
    }
}

public extension SensorGhost {
    /// Task 127 (A3): the heights over the floor where the ghost may stand at the aim while the spot is on a top: the
    /// band every top the green is drawn on lies in (the check's breathing zone from
    /// `MonitorPlacementCheck.headHeightMeters`' 0.5 m up to `MonitorPlacementSpots.highestTopMeters`), with the
    /// `MonitorSpotLiveTops.onTheTopMeters` a reading of such a top may lie off it. A fact about people and furniture,
    /// not tuned to any room.
    static var aimHeightAboveFloorMeters: ClosedRange<Float> {
        let slack = MonitorSpotLiveTops.onTheTopMeters
        return (Float(MonitorPlacementCheck.headHeightMeters.lowerBound) - slack)...(MonitorPlacementSpots.highestTopMeters + slack)
    }

    /// Task 127 (A3): the aim's level surface can take the ghost. Not the floor (nor a low step or stool) while the spot
    /// is on a top: up close the aim falls on the floor whenever the iPad is lowered or swept, the guide never puts a
    /// sensor there while a top exists (task 122: no green on the floor), and a ghost a metre under the spot is the
    /// "way off" picture. The ghost stays on the spot then, and Place Here takes the top under the spot, as with the
    /// cross on a wall. Any other level surface in the band takes it (a bed, another table): that is a place the person
    /// may choose, the aim marker's line judges it and the glow is grey off the green. Drawn green always takes it; in
    /// a room with no tops (its marked spot on the floor) and with no floor known, any level surface does, as before.
    static func aimCanTakeTheSensor(aimY: Float, floorY: Float?, targetIsOnTheFloor: Bool, onDrawnGreen: Bool = false) -> Bool {
        guard !onDrawnGreen, !targetIsOnTheFloor, let floorY, floorY.isFinite, aimY.isFinite else { return true }
        return aimHeightAboveFloorMeters.contains(aimY - floorY)
    }

    /// Task 127: what Place Here stores for where the ghost stands now (review 2, M1 of task 104: always there).
    /// Review 1, I2: a ghost held where the cross was counts only while it is on the screen; off it, nothing is stored.
    static func placeHereTakes(_ place: Place, followsTheAim: Bool, heldGhostOnScreen: Bool = true) -> PlaceHere {
        switch place {
        case .none: return .theAim
        case .atTheAim: return followsTheAim ? .theAim : (heldGhostOnScreen ? .theSurfaceUnderTheGhost : .nothing)
        case .atTheSpot: return .theTopUnderTheSpot
        }
    }

    /// Task 127: the surface found straight down under a held ghost counts only where it stands: level, within 2 cm of
    /// it seen from above, and on its surface (`SensorGhostHold.sameSurfaceMeters`), so a book on the top is not it.
    static func isUnderTheGhost(_ point: SIMD3<Float>, normalY: Float, ghost: SIMD3<Float>) -> Bool {
        isUnderTheSpot(point, normalY: normalY, spot: ghost, heightToleranceMeters: SensorGhostHold.sameSurfaceMeters)
    }
}
