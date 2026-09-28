import Foundation

/// The tabs of the 3D review's side panel.
public enum ReviewTab: String, CaseIterable, Sendable {
    case room, samplers, hvac, airflow
}

/// A placement on the room model that has not been saved yet, or whose save is running.
public enum ReviewPlacementActivity: Equatable, Sendable {
    case none, placingNew, moving
    /// Save was tapped and the write has not ended. It cannot be taken back safely, so nothing
    /// may cancel it.
    case saving
}

public struct ReviewPanelState: Equatable, Sendable {
    public var tab: ReviewTab
    public var selectedAnnotationID: UUID?
    public var placement: ReviewPlacementActivity
    /// The "Suggest a Spot" panel is open.
    public var suggestionsOpen: Bool

    public init(tab: ReviewTab, selectedAnnotationID: UUID?, placement: ReviewPlacementActivity, suggestionsOpen: Bool = false) {
        self.tab = tab
        self.selectedAnnotationID = selectedAnnotationID
        self.placement = placement
        self.suggestionsOpen = suggestionsOpen
    }
}

/// Switching tabs finishes what is open, as if the person had tapped Done: the selection is
/// cleared and the new tab opens with nothing selected. A ghost or a move that was not confirmed
/// is cancelled, never saved: leaving an item is not the same as committing a position nobody
/// confirmed. The suggestion panel closes too. The camera is not part of this state and stays
/// where it is. While a save runs the tabs are off, so the saved position is what is on screen
/// when it ends.
public enum ReviewTabSwitchRule {
    public static func state(afterTapping tab: ReviewTab, from state: ReviewPanelState) -> ReviewPanelState {
        guard tab != state.tab, allowsTabSwitch(state) else { return state }
        return ReviewPanelState(tab: tab, selectedAnnotationID: nil, placement: .none, suggestionsOpen: false)
    }

    public static func allowsTabSwitch(_ state: ReviewPanelState) -> Bool {
        state.placement != .saving
    }

    public static func allowsCancel(_ activity: ReviewPlacementActivity) -> Bool {
        activity != .saving
    }
}
