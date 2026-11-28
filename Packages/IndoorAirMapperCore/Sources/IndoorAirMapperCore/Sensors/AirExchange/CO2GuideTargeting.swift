import Foundation
import simd

/// Review M2 and S1 of task 104: which spot the guide leads to, and when the person's choice moves it. Kept apart from
/// the camera screen so it is tested.
///
/// - The best spot first; "Another Spot" goes to the next (`MonitorPlacementTarget.next`).
/// - The guide follows the person's choice: the aim resting half a second on the green of another spot makes that
///   spot the target. The aim is judged up close to the target and up close to any other spot (within 1.6 m, until
///   past 2.0 m), so a person who walked to a spot they like more can take it by aiming at it (S1). Being near a
///   spot alone never moves the target: the person may only be passing it on the way. Review 2, S2: the rest counts
///   only while the person stands within 1.6 m of that spot and still (moved under 0.3 m), so walking down an aisle
///   past desks with green, or a sweep over a dresser across the room, keeps the target.
/// - After a change of target the aim must rest again, from that moment, on the new patch (M2). After Another Spot
///   the patch the aim was on is not taken back until the aim has stayed off it for half a second (review 2, S1: one
///   stray look is no choice), so Another Spot is never undone at once.
/// - Review 2, m3: after a pause in the looks (placing wasn't allowed) the rests start again.
public struct CO2GuideTargeting: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        case anotherSpot, aimRested
        /// Task 108: the live top under the spot is too low or too high for a sensor.
        case liveTopRefused
        /// Review S2 of task 108: every spot's live top is refused, so the guide leads nowhere.
        case everyLiveTopRefused
        /// Review S2: a spot's live top is allowed again after every one was refused.
        case liveTopAllowed
    }

    public private(set) var targets: [MonitorPlacementTarget]
    public private(set) var index = 0
    /// Review S2 of task 108: every spot's live top was refused; the guide has no target and says to set the sensor
    /// on a table or shelf, as in a room with no spot to lead to.
    public private(set) var everySpotIsRefused = false
    /// Task 135 (the owner's room 96ECB1A8, build 103: the guide switched spots three times in 7 seconds): the spots
    /// whose top was refused at the last redraw (`leaveARefusedSpot`). The aim resting on such a spot's green never
    /// takes the guide there, and Another Spot skips it, until a redraw allows it again (a new reading changed it).
    public private(set) var refused: Set<Int> = []
    /// Task 135, fix round 1: the targets as made (`plannedTarget`), and the spots given up for no room with the green
    /// they had then (`giveUp`).
    private let planned: [MonitorPlacementTarget]
    private var givenUp: [Int: [MonitorPlacementPatch.Rectangle]] = [:]
    /// Fix round 2 (F3): since when the whole sensor has fitted at the scan's spot while the spot stood elsewhere.
    private var plannedFitsSince: TimeInterval?
    public private(set) var phase = CO2GuidePhase()
    /// Within `closeEnterMeters` of a spot other than the target, until past `closeLeaveMeters`.
    public private(set) var isNearAnother = false
    /// The patch the aim is on, and since when.
    private var aimPatch: Int?
    private var aimPatchSince: TimeInterval = 0
    private var changedAt: TimeInterval = -.infinity
    /// After Another Spot: the patch the aim was on, not taken again until the aim has stayed off it half a second.
    private var heldOffPatch: Int?
    private var offTheHeldPatchSince: TimeInterval?
    /// Where the person stood when the rest began; a step of `stillMeters` starts it again.
    private var restFrom: SIMD3<Float>?
    private var lastLookAt: TimeInterval?
    private var lastPerson: SIMD3<Float>?

    /// Review 2, S2: the person counts as standing still while they stay within this of where the rest began (medium).
    public static let stillMeters: Float = 0.3
    /// Review 2, m3: looks come 15 times a second; a gap longer than this is a pause (medium).
    public static let pauseSeconds: TimeInterval = 0.3

    public init(targets: [MonitorPlacementTarget]) {
        self.targets = targets
        planned = targets
    }

    public var target: MonitorPlacementTarget? {
        guard !everySpotIsRefused, targets.indices.contains(index) else { return nil }
        return targets[index]
    }
    public var stage: CO2GuidePhase.Stage { phase.stage }

    /// The aim marker judges the aim up close to any spot, and always in a room with no spot to lead to.
    public var judgesTheAim: Bool { target == nil || phase.judgesTheAim || isNearAnother }

    /// Another Spot shows only when it would really go somewhere else (review m4).
    public var canGoToAnotherSpot: Bool {
        target != nil && targets.count > 1 && nextAllowed(after: index, person: nil) != nil
    }

    /// The spot Another Spot goes to after `start` (`MonitorPlacementTarget.next`), skipping refused ones (task 135).
    /// Nil when there is none.
    private func nextAllowed(after start: Int, person: SIMD3<Float>?) -> Int? {
        var next = start
        for _ in targets.indices {
            next = MonitorPlacementTarget.next(after: next, in: targets, person: person)
            guard next != start, targets.indices.contains(next) else { break }
            if !refused.contains(next) { return next }
        }
        // Fix round 1 (m1): `next` skips spots near the one it starts from, so a spot near a refused one is looked
        // for here, as `leaveARefusedSpot` does: any allowed spot far enough from this one to be another.
        return targets.indices.first { other in
            other != start && !refused.contains(other)
                && Self.flatDistance(targets[other].position, targets[start].position) > CO2GuideConstants.anotherSpotSkipMeters
        }
    }

    /// Seen from above, from `person` to the target.
    public func distance(from person: SIMD3<Float>) -> Float? {
        target.map { Self.flatDistance(person, $0.position) }
    }

    /// One look. `aimedPatch` is the patch of `MonitorPlacementSpots.patches` the aimed point lies on, nil for none.
    /// Returns why the target changed, nil when it didn't.
    @discardableResult
    public mutating func update(person: SIMD3<Float>, aim: CO2GuideAimState, aimedPatch: Int?, now: TimeInterval) -> Reason? {
        guard let target else { return nil }
        lastPerson = person
        if let lastLookAt, now - lastLookAt > Self.pauseSeconds {
            aimPatchSince = now
            restFrom = person
            phase.restartTheRest(at: now)
        }
        lastLookAt = now
        let others = targets.indices.filter { $0 != index }.map { Self.flatDistance(person, targets[$0].position) }.min()
        if let nearest = others {
            if !isNearAnother, nearest <= CO2GuideConstants.closeEnterMeters { isNearAnother = true }
            if isNearAnother, nearest > CO2GuideConstants.closeLeaveMeters { isNearAnother = false }
        } else {
            isNearAnother = false
        }
        phase.update(distanceMeters: Self.flatDistance(person, target.position), aim: aim, now: now)

        if aimedPatch != aimPatch {
            aimPatch = aimedPatch
            aimPatchSince = now
            restFrom = person
        }
        if let from = restFrom, Self.flatDistance(person, from) > Self.stillMeters {
            aimPatchSince = now
            restFrom = person
        }
        if let held = heldOffPatch {
            if aimedPatch == held {
                offTheHeldPatchSince = nil
            } else {
                let since = offTheHeldPatchSince ?? now
                offTheHeldPatchSince = since
                if now - since >= CO2GuideConstants.aimRestSeconds - 1e-9 {
                    heldOffPatch = nil
                    offTheHeldPatchSince = nil
                }
            }
        }
        guard judgesTheAim, aim == .green, let patch = aimPatch, patch != target.patchIndex, patch != heldOffPatch,
              now - max(aimPatchSince, changedAt) >= CO2GuideConstants.aimRestSeconds - 1e-9,
              let next = targets.firstIndex(where: { $0.patchIndex == patch }), !refused.contains(next),
              Self.flatDistance(person, targets[next].position) <= CO2GuideConstants.closeEnterMeters else { return nil }
        change(to: next, now: now, person: person)
        phase.update(distanceMeters: Self.flatDistance(person, targets[next].position), aim: aim, now: now)
        return .aimRested
    }

    /// Review S3 of task 116: the spot moved on its top to where the whole sensor lies on drawn green
    /// (`MonitorPlacementTarget.footing`), so the phases, the route and Place Here measure from there.
    /// Task 135, fix round 1 (I1): the target as the scan made it, before any move to where the sensor fits.
    public var plannedTarget: MonitorPlacementTarget? {
        guard target != nil, planned.indices.contains(index) else { return nil }
        return planned[index]
    }

    /// Task 135, fix round 1 (m3): the spot at `index` was given up for having no room for the sensor on its drawn
    /// green (`green`, as drawn then). It stays refused until that green changes (`leaveARefusedSpot`'s `greenOf`).
    public mutating func giveUp(_ index: Int, green: [MonitorPlacementPatch.Rectangle]) {
        guard targets.indices.contains(index) else { return }
        givenUp[index] = green
    }

    /// Task 135, fix round 2 (F3): the spot goes back to the scan's own spot (`plannedTarget`) only once the whole
    /// sensor has fitted there this long, so green coming and going under it never moves the spot each time.
    public static let returnHoldSeconds: TimeInterval = 1

    /// Task 135: where the spot goes on the green as drawn (`shown`) now, or nil while it stays, and the spot moved
    /// there (`moveSpot`). Off a cut at once, to where the whole sensor fits (`MonitorPlacementTarget.followedSpot`);
    /// back to the scan's spot once the sensor has fitted there for `returnHoldSeconds` (fix rounds 1 and 2: I1, F3),
    /// meanwhile staying where it is while the sensor fits there. Called at every redraw and every look, so the hold
    /// ends without a redraw.
    public mutating func followTheFooting(in shown: MonitorPlacementSpots, now: TimeInterval) -> SIMD3<Float>? {
        guard let target else { plannedFitsSince = nil; return nil }
        if let planned = plannedTarget,
           Self.flatDistance(target.position, planned.position) > MonitorPlacementTarget.footingMovesSpotMeters,
           let back = MonitorPlacementTarget.footing(of: planned, in: shown), Self.flatDistance(back, planned.position) <= 1e-5 {
            let since = plannedFitsSince ?? now
            plannedFitsSince = since
            // Fix round 3 (R4): when the spot must move anyway (the sensor no longer fits where it stands), straight
            // there, one move; the hold is only for leaving a spot that still fits.
            let mustMove = MonitorPlacementTarget.followedSpot(of: target, in: shown) != nil
            if mustMove || now - since >= Self.returnHoldSeconds - 1e-9 {
                plannedFitsSince = nil
                moveSpot(to: back)
                return back
            }
        } else {
            plannedFitsSince = nil
        }
        guard let next = MonitorPlacementTarget.followedSpot(of: target, in: shown) else { return nil }
        moveSpot(to: next)
        return next
    }

    public mutating func moveSpot(to position: SIMD3<Float>) {
        guard targets.indices.contains(index), SpatialMath.isFinite(position) else { return }
        targets[index].position = position
    }

    /// "Another Spot". False when there is no other spot to go to.
    @discardableResult
    public mutating func anotherSpot(person: SIMD3<Float>?, now: TimeInterval) -> Bool {
        guard let next = nextAllowed(after: index, person: person) else { return false }
        heldOffPatch = aimPatch
        offTheHeldPatchSince = nil
        change(to: next, now: now, person: person ?? lastPerson)
        return true
    }

    /// Task 108: when the live top under the target was found too low or too high for a sensor
    /// (`MonitorSpotLiveTops`), the guide goes on to the next spot in Another Spot's order whose top isn't refused.
    /// Review S2: when every spot is refused the guide has no target (`everySpotIsRefused`), never one it has just
    /// judged wrong; once one is allowed again (the readings started again), it leads there. Nil when nothing changed.
    /// Task 135, fix round 1 (m3): `greenOf` gives a spot's drawn green now (by index); a spot given up for no room
    /// stays refused while it is the green it was given up on.
    @discardableResult
    public mutating func leaveARefusedSpot(_ isRefused: (MonitorPlacementTarget) -> Bool, person: SIMD3<Float>?,
                                           now: TimeInterval, greenOf: ((Int) -> [MonitorPlacementPatch.Rectangle])? = nil) -> Reason? {
        guard targets.indices.contains(index) else { return nil }
        if let greenOf { givenUp = givenUp.filter { greenOf($0.key) == $0.value } }
        // Task 135: every spot is judged at each redraw, so one refused stays refused until a redraw allows it.
        refused = Set(targets.indices.filter { givenUp[$0] != nil || isRefused(targets[$0]) })
        if everySpotIsRefused {
            guard let allowed = ([index] + targets.indices.filter { $0 != index }).first(where: { !refused.contains($0) }) else { return nil }
            everySpotIsRefused = false
            change(to: allowed, now: now, person: person ?? lastPerson)
            return .liveTopAllowed
        }
        guard refused.contains(index) else { return nil }
        if let next = nextAllowed(after: index, person: person) {
            change(to: next, now: now, person: person ?? lastPerson)
            return .liveTopRefused
        }
        // `next` skips spots close to the current one: look at every spot before saying none is left.
        if let other = targets.indices.first(where: { $0 != index && !refused.contains($0) }) {
            change(to: other, now: now, person: person ?? lastPerson)
            return .liveTopRefused
        }
        everySpotIsRefused = true
        phase.forgetTheAim(at: now)
        return .everyLiveTopRefused
    }

    private mutating func change(to next: Int, now: TimeInterval, person: SIMD3<Float>?) {
        index = next
        changedAt = now
        plannedFitsSince = nil
        // Review 2, m4: the stage from the new spot's distance at once.
        phase.forgetTheAim(at: now, distanceMeters: person.map { Self.flatDistance($0, targets[next].position) })
    }

    static func flatDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        simd_distance(SIMD2(a.x, a.z), SIMD2(b.x, b.z))
    }
}
