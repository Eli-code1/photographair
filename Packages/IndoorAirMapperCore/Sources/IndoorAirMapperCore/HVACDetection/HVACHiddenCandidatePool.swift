import Foundation
import simd

/// Task 115, review S5: the candidates the scan keeps hidden that repeated taps may bring up
/// (`ScanTapBringUpRule`). Every candidate the search knows for the room, the tracker's (stable or not, also those
/// only the rectangle search saw) and those carried from the file, but:
/// - not one dismissed with the X during the scan, nor an outlined one. Review 2, finding 1: the selection runs with
///   the outlined candidates in it, the outlined ones winning every join, so a tile around an outlined vent, a part of it
///   or a second sighting of it folds into it and never comes up beside it; the outlined ones are left out after that;
/// - not one of a saved vent (`HVACConfirmedVentJoin`, task 65); rejected ones the tracker let go already;
/// - review S4: not one on a window, a door or an opening. On a scan again the room model's rules tell
///   (`HVACCandidateRoomRules`); on a first scan RoomPlan's live windows, doors and openings do, for a candidate that
///   faces sideways (a floor or ceiling register is never on one). Review 2, minor 7: until RoomPlan has named at least
///   one window, door or opening (it names them seconds after it sees them), and with no room model, only a candidate
///   the vent model saw at least once comes up;
/// - through the selection the outlines use (sizes, room rules, parts joined). Task 136: what it sets aside as the same
///   thing as another hidden candidate stays in, so the one under the finger can come up (`explained`).
/// `only` narrows the pool first (the brought-up ones, refreshed 15 times a second), so the selection works on those
/// and the outlined ones.
public enum HVACHiddenCandidatePool {
    /// A facing this far from level (cosine of its angle with up or down) counts as sideways, the way doors and windows
    /// face: 45 degrees.
    static let sidewaysMaximumUpness: Float = cos(45 * .pi / 180)

    public static func candidates(
        carried: [HVACCandidate],
        tracked: [HVACCandidate],
        dismissed: Set<UUID>,
        outlined: [HVACCandidate],
        ventSpots: [HVACResolvedSpot],
        rules: HVACCandidateRoomRules?,
        liveOpenings: [RoomSurface]?,
        broughtUp: Set<UUID>,
        only: Set<UUID>? = nil
    ) -> [HVACCandidate] {
        explained(
            carried: carried, tracked: tracked, dismissed: dismissed, outlined: outlined, ventSpots: ventSpots, rules: rules,
            liveOpenings: liveOpenings, broughtUp: broughtUp, only: only
        ).kept
    }

    /// Task 136: a candidate the pool leaves out, and why, for the recorder's line when taps found nothing.
    public struct LeftOut: Equatable, Sendable {
        public var candidate: HVACCandidate
        /// `dismissed`, `outlined`, `savedVent`, `onWindowOrDoor` (a live one), `ventModelNeeded` (nothing yet tells a
        /// window by), or the selection's reason (`HVACCandidateSetAsideReason`, for example `tooSmall` or `sameAsAnother`).
        public var reason: String

        public init(candidate: HVACCandidate, reason: String) {
            self.candidate = candidate
            self.reason = reason
        }
    }

    public struct Explained: Equatable, Sendable {
        public var kept: [HVACCandidate]
        /// Not those `only` narrowed away.
        public var leftOut: [LeftOut]

        public init(kept: [HVACCandidate], leftOut: [LeftOut]) {
            self.kept = kept
            self.leftOut = leftOut
        }
    }

    /// The pool, with a reason for every candidate it leaves out (task 136).
    ///
    /// Task 136: the selection counts candidates within `sameThingDistanceMeters` of each other on one surface as one
    /// thing and keeps the one seen more often. For the list after the scan that is right; for a finger on a vent it
    /// isn't: the vent the picture search just saw once sits within 25 cm of a rectangle around or beside it seen many
    /// times, and only that one could come up. So a candidate set aside as the same as another comes up too, unless it
    /// lies in an outlined one (review 2, finding 1: what folds into an outlined vent never comes up beside it). The tap
    /// rule then picks the one under the finger.
    public static func explained(
        carried: [HVACCandidate],
        tracked: [HVACCandidate],
        dismissed: Set<UUID>,
        outlined: [HVACCandidate],
        ventSpots: [HVACResolvedSpot],
        rules: HVACCandidateRoomRules?,
        liveOpenings: [RoomSurface]?,
        broughtUp: Set<UUID>,
        only: Set<UUID>? = nil
    ) -> Explained {
        let outlinedIDs = Set(outlined.map(\.id))
        var leftOut: [LeftOut] = []
        var pool: [HVACCandidate] = []
        for candidate in HVACBroughtUpByTaps.stamp(carried + tracked, with: broughtUp) where only?.contains(candidate.id) ?? true {
            if dismissed.contains(candidate.id) {
                leftOut.append(LeftOut(candidate: candidate, reason: "dismissed"))
            } else if outlinedIDs.contains(candidate.id) {
                leftOut.append(LeftOut(candidate: candidate, reason: "outlined"))
            } else {
                pool.append(candidate)
            }
        }
        let split = HVACConfirmedVentJoin.split(pool, spots: ventSpots)
        leftOut += split.joined.map { LeftOut(candidate: $0, reason: "savedVent") }
        var told: [HVACCandidate] = []
        for candidate in split.kept {
            if let reason = openingReason(candidate, rules: rules, liveOpenings: liveOpenings) {
                leftOut.append(LeftOut(candidate: candidate, reason: reason))
            } else {
                told.append(candidate)
            }
        }
        // Marked for the selection: an outlined one wins every join and is never set aside for what lies around it.
        let selection = HVACCandidateSelection.select(outlined + told, rules: rules, marked: outlinedIDs)
        var kept = selection.kept.filter { !outlinedIDs.contains($0.id) }
        var keptIDs = Set(kept.map(\.id))
        for item in selection.setAside where !outlinedIDs.contains(item.candidate.id) && !keptIDs.contains(item.candidate.id) {
            let inAnOutlined = outlined.contains { HVACCandidateSelection.lies(item.candidate.center.simd, in: $0) }
            if item.reason == .sameAsAnother, !inAnOutlined, let own = told.first(where: { $0.id == item.candidate.id }) {
                kept.append(own)
                keptIDs.insert(own.id)
            } else {
                leftOut.append(LeftOut(candidate: item.candidate, reason: item.reason.rawValue))
            }
        }
        return Explained(kept: kept, leftOut: leftOut)
    }

    /// False for a candidate on a live window, door or opening, and, with nothing to tell one by, for a candidate the
    /// vent model never saw.
    static func canBeToldFromAnOpening(_ candidate: HVACCandidate, rules: HVACCandidateRoomRules?, liveOpenings: [RoomSurface]?) -> Bool {
        openingReason(candidate, rules: rules, liveOpenings: liveOpenings) == nil
    }

    /// Task 136: why `canBeToldFromAnOpening` is false, nil when it is true.
    static func openingReason(_ candidate: HVACCandidate, rules: HVACCandidateRoomRules?, liveOpenings: [RoomSurface]?) -> String? {
        if let liveOpenings, facesSideways(candidate), HVACCandidateRoomRules.liesOnAnOpening(candidate.center.simd, of: liveOpenings) {
            return HVACCandidateSetAsideReason.onWindowOrDoor.rawValue
        }
        if rules != nil || !(liveOpenings ?? []).isEmpty { return nil }
        return candidate.seenByDetector > 0 ? nil : "ventModelNeeded"
    }

    static func facesSideways(_ candidate: HVACCandidate) -> Bool {
        let normal = candidate.normal.simd
        guard simd_length(normal) > .ulpOfOne else { return true }
        return abs(simd_normalize(normal).y) < sidewaysMaximumUpness
    }
}
