import Foundation

/// Task 89 (Eli's build 96 scan, 2026-11-24: "there were SOOOO many vent popups that I rejected in post"; then
/// "Seems like maybe we ought to just ditch or deprecate the rectangle finder here?"): of the 7 he rejected after the
/// scan, 5 came from Apple's rectangle search alone and 1 more the vent model saw once. Apple's rectangle search stays
/// as a ruler (the corners, size and slant of what the vent model finds) but finds nothing by itself: after the scan
/// the list offers only what the vent model saw at least `HVACLikelyCandidateConstants.minimumModelSightingsForOutline`
/// times (the scan outlines' number, task 85), what was tapped during the scan, and a candidate of a file from before
/// build 88 that carries a MobileCLIP look (that look judged its rectangle). To place a vent the model missed, use
/// Add by hand in Review in 3D.
public enum HVACCandidateOffer {
    /// Review of task 91, finding 7: `broughtBack` are the candidates the person brought back (a dismissal or a Not a
    /// Vent taken back). They were listed, so they stay listed whatever the vent model saw.
    public static func offered(_ candidates: [HVACCandidate], marked: Set<UUID>, broughtBack: Set<UUID> = []) -> [HVACCandidate] {
        candidates.filter { candidate in
            if marked.contains(candidate.id) || broughtBack.contains(candidate.id) || candidate.broughtBack == true { return true }
            if let look = candidate.ventLook, look.isFinite { return true }
            return HVACLikelyCandidateRule.modelAgrees(candidate)
        }
    }
}
