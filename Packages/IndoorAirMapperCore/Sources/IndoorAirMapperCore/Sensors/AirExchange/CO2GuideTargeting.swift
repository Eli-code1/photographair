import Foundation
import simd

/// Review M2 and S1 of task 104: which spot the guide leads to, and when the person's choice moves it. Kept apart from
/// the camera screen so it is tested.
///
/// - The best spot first; "Another Spot" goes to the next (`MonitorPlacementTarget.next`).
/// - The guide follows the person's choice: the aim resting half a second on the green of another spot makes that
///   spot the target. The aim is judged up close to the target and up close to any other spot (within 1.6 m, until
///   past 2.0 m), so a person who walked to a spot they like more can take it by aiming at it (S1). Being near a
///   spot alone never moves the target: the person may only be passing it on the way.
/// - After a change of target the aim must rest again, from that moment, on the new patch (M2). After Another Spot
///   the patch the aim was on is not taken back until the aim has left it, so Another Spot is never undone at once.
public struct CO2GuideTargeting: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        case anotherSpot, aimRested
    }

    public let targets: [MonitorPlacementTarget]
    public private(set) var index = 0
    public private(set) var phase = CO2GuidePhase()
    /// Within `closeEnterMeters` of a spot other than the target, until past `closeLeaveMeters`.
    public private(set) var isNearAnother = false
    /// The patch the aim is on, and since when.
    private var aimPatch: Int?
    private var aimPatchSince: TimeInterval = 0
    private var changedAt: TimeInterval = -.infinity
    /// After Another Spot: the patch the aim was on, not taken again until the aim leaves it.
    private var heldOffPatch: Int?

    public init(targets: [MonitorPlacementTarget]) {
        self.targets = targets
    }

    public var target: MonitorPlacementTarget? { targets.indices.contains(index) ? targets[index] : nil }
    public var stage: CO2GuidePhase.Stage { phase.stage }

    /// The aim marker judges the aim up close to any spot, and always in a room with no spot to lead to.
    public var judgesTheAim: Bool { targets.isEmpty || phase.judgesTheAim || isNearAnother }

    /// Another Spot shows only when it would really go somewhere else (review m4).
    public var canGoToAnotherSpot: Bool {
        targets.count > 1 && MonitorPlacementTarget.next(after: index, in: targets, person: nil) != index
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
        }
        if let held = heldOffPatch, aimedPatch != held { heldOffPatch = nil }
        guard judgesTheAim, aim == .green, let patch = aimPatch, patch != target.patchIndex, patch != heldOffPatch,
              now - max(aimPatchSince, changedAt) >= CO2GuideConstants.aimRestSeconds - 1e-9,
              let next = targets.firstIndex(where: { $0.patchIndex == patch }) else { return nil }
        change(to: next, now: now)
        phase.update(distanceMeters: Self.flatDistance(person, targets[next].position), aim: aim, now: now)
        return .aimRested
    }

    /// "Another Spot". False when there is no other spot to go to.
    @discardableResult
    public mutating func anotherSpot(person: SIMD3<Float>?, now: TimeInterval) -> Bool {
        let next = MonitorPlacementTarget.next(after: index, in: targets, person: person)
        guard next != index, targets.indices.contains(next) else { return false }
        heldOffPatch = aimPatch
        change(to: next, now: now)
        return true
    }

    private mutating func change(to next: Int, now: TimeInterval) {
        index = next
        changedAt = now
        phase.forgetTheAim(at: now)
    }

    static func flatDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        simd_distance(SIMD2(a.x, a.z), SIMD2(b.x, b.z))
    }
}
