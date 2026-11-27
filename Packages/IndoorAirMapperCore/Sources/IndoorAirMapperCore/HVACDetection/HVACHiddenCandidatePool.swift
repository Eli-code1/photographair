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
/// - through the selection the outlines use (sizes, room rules, parts joined).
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
        let outlinedIDs = Set(outlined.map(\.id))
        let pool = HVACBroughtUpByTaps.stamp(carried + tracked, with: broughtUp).filter { candidate in
            !dismissed.contains(candidate.id) && !outlinedIDs.contains(candidate.id) && (only?.contains(candidate.id) ?? true)
        }
        let kept = HVACConfirmedVentJoin.split(pool, spots: ventSpots).kept
            .filter { canBeToldFromAnOpening($0, rules: rules, liveOpenings: liveOpenings) }
        // Marked for the selection: an outlined one wins every join and is never set aside for what lies around it.
        return HVACCandidateSelection.select(outlined + kept, rules: rules, marked: outlinedIDs).kept
            .filter { !outlinedIDs.contains($0.id) }
    }

    /// False for a candidate on a live window, door or opening, and, with nothing to tell one by, for a candidate the
    /// vent model never saw.
    static func canBeToldFromAnOpening(_ candidate: HVACCandidate, rules: HVACCandidateRoomRules?, liveOpenings: [RoomSurface]?) -> Bool {
        if let liveOpenings, facesSideways(candidate), HVACCandidateRoomRules.liesOnAnOpening(candidate.center.simd, of: liveOpenings) {
            return false
        }
        if rules != nil || !(liveOpenings ?? []).isEmpty { return true }
        return candidate.seenByDetector > 0
    }

    static func facesSideways(_ candidate: HVACCandidate) -> Bool {
        let normal = candidate.normal.simd
        guard simd_length(normal) > .ulpOfOne else { return true }
        return abs(simd_normalize(normal).y) < sidewaysMaximumUpness
    }
}
