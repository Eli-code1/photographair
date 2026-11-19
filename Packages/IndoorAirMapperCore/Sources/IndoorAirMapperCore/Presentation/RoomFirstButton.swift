import Foundation

/// Task 66, point 1. The owner: "I also don't know if the scan room button is too hidden right now?
/// Like is it too nestled amongst other buttons despite its importance." The room screen shows one
/// big filled button at the top, the step the room needs next, and the other actions as plain rows.
public enum RoomFirstButton: String, Sendable, CaseIterable {
    case scanRoom, annotateInAR, reviewIn3D
}

/// What the room screen's actions section shows. The view only draws it.
public struct RoomActionsLayout: Equatable, Sendable {
    /// The big filled button at the top, or nil for a scanned room, whose actions are all rows (the owner,
    /// 2026-11-07: "I just wanted to have no big button").
    public var first: RoomFirstButton?
    /// "Scan Again" as a plain row under the big button, for a room scanned before.
    public var showsScanAgainRow: Bool
    /// "Annotate in AR" is offered at all (it is then the big button).
    public var showsAnnotateInAR: Bool
    /// "HVAC Candidates" as a row: only after a scan, since the candidates come from it.
    public var showsCandidates: Bool
    /// "Review in 3D" as a row: every scanned room.
    public var showsReviewRow: Bool
    /// "Place Samplers and Vents" as a plain row right above Scan Again, whenever placing is offered.
    public var showsPlaceRow: Bool = false
}

public enum RoomFirstButtonRule {
    public static let scanAgainTitle = "Scan Again"
    /// Task b107: the list's one name (`HVACCandidateText.title`).
    public static let candidatesTitle = HVACCandidateText.title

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
    /// The owner, 2026-11-06 (build 82): "I want the button to always be in the white thing even when a sampler
    /// hasn't been placed yet", since someone who already placed vents was told by a big button to place
    /// vents. And 2026-11-07: "I just wanted to have no big button." So a scanned room has no big button:
    /// Review in 3D, Possible Vents, Place Samplers and Vents and Scan Again are rows, placed in or not.
    public static func layout(isScanned: Bool, offersAnnotateInAR: Bool, listsCandidates: Bool) -> RoomActionsLayout {
        guard isScanned else {
            // Nothing to review before a scan (the owner, 2026-10-11: "If there is no room scan, why can you review in 3D?").
            return RoomActionsLayout(first: .scanRoom, showsScanAgainRow: false, showsAnnotateInAR: false, showsCandidates: false, showsReviewRow: false)
        }
        return RoomActionsLayout(
            first: nil,
            showsScanAgainRow: true,
            showsAnnotateInAR: offersAnnotateInAR,
            showsCandidates: listsCandidates,
            showsReviewRow: true,
            showsPlaceRow: offersAnnotateInAR
        )
    }

    /// The project screen's row of a room: a room not yet scanned offers "Scan Room" directly.
    /// Design E (review D, D4): only a room not scanned yet has an action on its row; "View Room"
    /// is cut, the row is the link.
    public static func projectRowAction(scanStatus: ScanStatus) -> String? {
        scanStatus == .complete ? nil : title(of: .scanRoom)
    }
}
