import Foundation
import simd

public extension CO2GuideConstants {
    /// Task 127 (A3): the white sensor changes place (between the aim and the spot, or to another surface at the aim)
    /// only once the new place has held this long (medium: about five looks at 15 a second, short enough that a
    /// deliberate aim is followed at once to the eye, long enough that a reading that comes and goes every other look
    /// never moves it).
    static let ghostHoldSeconds: TimeInterval = 0.3
    /// Task 127: a pause in the looks longer than this starts the wait again, so two looks far apart never count as
    /// holding.
    static let ghostHoldGapSeconds: TimeInterval = 0.5
}

/// Task 127 (A3, the owner on build 102: "It looked like the green thing was way. way off the table"). His log showed
/// the white sensor flipping every look, 70 to 80 ms apart, for about 10 s, between the spot and wherever the aim met a
/// level surface (the floor, the bed): `SensorGhost.place` decides from one look's raycast, and the bed's soft surface
/// read level one look and not the next. The ghost now keeps its last place until another one has held for
/// `ghostHoldSeconds` of looks on end, as the held green height does (`MonitorSpotLiveTops.holdMeters` and
/// `holdSeconds`, task 122).
///
/// What the ghost stands on while it is held decides what Place Here stores (review 2, M1 of task 104: always where
/// the ghost stands): held on the spot, the top straight down under the spot; held at an aim the cross has just left,
/// the surface straight down under the ghost (`SensorGhost.PlaceHere.theSurfaceUnderTheGhost`); only while it
/// `followsTheAim` the cross itself.
public struct SensorGhostHold: Equatable, Sendable {
    /// Where the ghost stands now.
    public private(set) var place: SensorGhost.Place = .none
    /// The level the ghost stands on at the aim (the newest reading on it), nil at the spot or with no ghost.
    public private(set) var heldSurfaceY: Float?
    /// The ghost stands at the aim and the newest look's aim is on its surface, so it stands under the cross.
    public private(set) var followsTheAim = false
    /// For the recorder: how often the ghost changed place (aim or spot, or another surface at the aim).
    public private(set) var moves = 0
    private var waiting: SensorGhost.Place?
    private var waitingY: Float?
    private var waitingSince: TimeInterval = 0
    private var lastLookAt: TimeInterval?

    public init() {}

    /// Two readings this close in height are one surface: the LiDAR's reading of one top wanders two to four
    /// centimetres from one look to the next (task 122, `MonitorSpotLiveTops.sameLevelMeters`).
    public static var sameSurfaceMeters: Float { MonitorSpotLiveTops.sameLevelMeters }

    /// `newest` is this look's place by itself (`SensorGhost.place`), `aimY` the height of the level surface the aim
    /// meets (only for `.atTheAim`). Returns where the ghost stands.
    @discardableResult
    public mutating func update(_ newest: SensorGhost.Place, aimY: Float?, now: TimeInterval) -> SensorGhost.Place {
        defer { lastLookAt = now }
        let y = newest == .atTheAim ? aimY : nil
        // Far away there is no ghost at once, and up close it shows at once where the first look puts it.
        guard newest != .none, place != .none else {
            show(newest, y)
            return place
        }
        if Self.isSame(newest, y, as: place, heldSurfaceY) {
            waiting = nil
            if newest == .atTheAim { heldSurfaceY = y ?? heldSurfaceY }
            followsTheAim = newest == .atTheAim
            return place
        }
        followsTheAim = false
        let paused = lastLookAt.map { now - $0 > CO2GuideConstants.ghostHoldGapSeconds } ?? false
        guard let waiting, !paused, Self.isSame(newest, y, as: waiting, waitingY) else {
            waiting = newest
            waitingY = y
            waitingSince = now
            return place
        }
        if newest == .atTheAim { waitingY = y ?? waitingY }
        if now - waitingSince >= CO2GuideConstants.ghostHoldSeconds - 1e-9 {
            moves += 1
            show(newest, y)
        }
        return place
    }

    private mutating func show(_ newest: SensorGhost.Place, _ y: Float?) {
        place = newest
        heldSurfaceY = newest == .atTheAim ? y : nil
        followsTheAim = newest == .atTheAim
        waiting = nil
        waitingY = nil
    }

    private static func isSame(_ a: SensorGhost.Place, _ aY: Float?, as b: SensorGhost.Place, _ bY: Float?) -> Bool {
        guard a == b else { return false }
        guard a == .atTheAim, let aY, let bY else { return true }
        return abs(aY - bY) <= sameSurfaceMeters + 1e-6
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
    static func placeHereTakes(_ place: Place, followsTheAim: Bool) -> PlaceHere {
        switch place {
        case .none: return .theAim
        case .atTheAim: return followsTheAim ? .theAim : .theSurfaceUnderTheGhost
        case .atTheSpot: return .theTopUnderTheSpot
        }
    }

    /// Task 127: the surface found straight down under a held ghost counts only where it stands: level, within 2 cm of
    /// it seen from above, and on its surface (`SensorGhostHold.sameSurfaceMeters`), so a book on the top is not it.
    static func isUnderTheGhost(_ point: SIMD3<Float>, normalY: Float, ghost: SIMD3<Float>) -> Bool {
        isUnderTheSpot(point, normalY: normalY, spot: ghost, heightToleranceMeters: SensorGhostHold.sameSurfaceMeters)
    }
}
