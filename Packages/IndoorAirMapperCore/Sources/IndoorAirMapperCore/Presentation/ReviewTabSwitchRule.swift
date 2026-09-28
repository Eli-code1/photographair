import Foundation

/// The tabs of the 3D review's side panel.
public enum ReviewTab: String, CaseIterable, Sendable {
    case room, samplers, hvac, airflow
}

/// A placement on the room model that has not been saved yet.
public enum ReviewPlacementActivity: Equatable, Sendable {
    case none, placingNew, moving
}

public struct ReviewPanelState: Equatable, Sendable {
    public var tab: ReviewTab
    public var selectedAnnotationID: UUID?
    public var placement: ReviewPlacementActivity

    public init(tab: ReviewTab, selectedAnnotationID: UUID?, placement: ReviewPlacementActivity) {
        self.tab = tab
        self.selectedAnnotationID = selectedAnnotationID
        self.placement = placement
    }
}

/// Switching tabs finishes what is open, as if the person had tapped Done: the selection is
/// cleared and the new tab opens with nothing selected. A ghost or a move that was not confirmed
/// is cancelled, never saved: leaving an item is not the same as committing a position nobody
/// confirmed. The camera is not part of this state and stays where it is.
public enum ReviewTabSwitchRule {
    public static func state(afterTapping tab: ReviewTab, from state: ReviewPanelState) -> ReviewPanelState {
        guard tab != state.tab else { return state }
        return ReviewPanelState(tab: tab, selectedAnnotationID: nil, placement: .none)
    }
}
