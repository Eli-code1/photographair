import Foundation

/// Task 66, point 1. The owner: "I also don't know if the scan room button is too hidden right now?
/// Like is it too nestled amongst other buttons despite its importance." The room screen shows one
/// big filled button at the top, the step the room needs next, and the other actions as plain rows.
public enum RoomFirstButton: String, Sendable, CaseIterable {
    case scanRoom, annotateInAR, reviewIn3D
}

/// What the room screen's actions section shows. The view only draws it.
public struct RoomActionsLayout: Equatable, Sendable {
    /// The big filled button at the top.
    public var first: RoomFirstButton
    /// "Scan Again" as a plain row under the big button, for a room scanned before.
    public var showsScanAgainRow: Bool
    /// "Annotate in AR" is offered at all (it is then the big button).
    public var showsAnnotateInAR: Bool
    /// "HVAC Candidates" as a row: only after a scan, since the candidates come from it.
    public var showsCandidates: Bool
    /// "Review in 3D" as a row, unless it is already the big button.
    public var showsReviewRow: Bool
    /// Task b85: "Place Samplers and Vents" as a plain row right above Scan Again, once the room
    /// has a sampler (Review in 3D is then the big button).
    public var showsPlaceRow: Bool = false
}

public enum RoomFirstButtonRule {
    public static let scanAgainTitle = "Scan Again"
    public static let candidatesTitle = "Vents Found"

    public static func title(of button: RoomFirstButton) -> String {
        switch button {
        case .scanRoom: return "Scan Room"
        case .annotateInAR: return "Place Samplers and Vents"
        case .reviewIn3D: return "Review in 3D"
        }
    }

    /// A room with a room model counts as scanned, also one whose record says otherwise (a room
    /// model saved from elsewhere, for example in tests): its candidates and its review are real.
    public static func isScanned(scanStatus: ScanStatus, hasRoomModel: Bool) -> Bool {
        scanStatus == .complete || hasRoomModel
    }

    /// `offersAnnotateInAR`: `RoomActionsPolicy.showsAnnotateInAR` (the session holds the room, or
    /// the room can be found again with the map of its scan). `listsCandidates`: the automatic
    /// detection is on.
    ///
    /// Task b85, the owner (2026-11-06): "If samplers and vents are already placed please add the
    /// option to place them again above the Scan Again button ... not as a separate button because
    /// they have been placed." `hasSamplers`: the room has at least one sampler. Then Review in 3D
    /// is the big button and placing is a plain row above Scan Again; before, Place stays the big
    /// button.
    public static func layout(isScanned: Bool, offersAnnotateInAR: Bool, listsCandidates: Bool, hasSamplers: Bool = false) -> RoomActionsLayout {
        guard isScanned else {
            // Nothing to review before a scan (the owner, 2026-10-11: "If there is no room scan, why can you review in 3D?").
            return RoomActionsLayout(first: .scanRoom, showsScanAgainRow: false, showsAnnotateInAR: false, showsCandidates: false, showsReviewRow: false)
        }
        let placesAsBigButton = offersAnnotateInAR && !hasSamplers
        let first: RoomFirstButton = placesAsBigButton ? .annotateInAR : .reviewIn3D
        return RoomActionsLayout(
            first: first,
            showsScanAgainRow: true,
            showsAnnotateInAR: offersAnnotateInAR,
            showsCandidates: listsCandidates,
            showsReviewRow: first != .reviewIn3D,
            showsPlaceRow: offersAnnotateInAR && hasSamplers
        )
    }

    /// Task b85: placing moves into the rows once the room has at least one sampler. Vents alone
    /// do not move it: the samplers are what the room is placed for.
    public static func hasSamplers(_ annotations: RoomAnnotations?) -> Bool {
        !(annotations?.samplers.isEmpty ?? true)
    }

    /// The project screen's row of a room: a room not yet scanned offers "Scan Room" directly.
    /// Design E (review D, D4): only a room not scanned yet has an action on its row; "View Room"
    /// is cut, the row is the link.
    public static func projectRowAction(scanStatus: ScanStatus) -> String? {
        scanStatus == .complete ? nil : title(of: .scanRoom)
    }
}
