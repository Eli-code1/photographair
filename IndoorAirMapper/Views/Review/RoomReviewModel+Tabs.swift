import Foundation
import IndoorAirMapperCore

extension ReviewSegment {
    var tab: ReviewTab {
        switch self {
        case .room: return .room
        case .samplers: return .samplers
        case .hvac: return .hvac
        case .airflow: return .airflow
        }
    }
}

extension RoomReviewModel {
    /// Switching tabs is like tapping Done on what is open (`ReviewTabSwitchRule`). Nothing is
    /// saved: an unconfirmed ghost or move is cancelled. The camera stays where it is.
    func switchTab(from old: ReviewSegment, to new: ReviewSegment) {
        let before = panelState(tab: old.tab)
        let after = ReviewTabSwitchRule.state(afterTapping: new.tab, from: before)
        if after.selectedAnnotationID == nil { selection = nil }
        // Audit REV-9: a door's or window's panel closes with the tab, as Done closes it.
        if old.tab != new.tab { clearOpeningSelection() }
        if after.placement == .none, placementSession != nil { cancelPlacement() }
        if !after.suggestionsOpen { suggestionState = nil }
    }

    /// Off while a save runs (`ReviewTabSwitchRule`), so the tabs are disabled then.
    var allowsTabSwitch: Bool {
        ReviewTabSwitchRule.allowsTabSwitch(panelState(tab: .room))
    }

    var isSavingPlacement: Bool { placementActivity == .saving }

    private func panelState(tab: ReviewTab) -> ReviewPanelState {
        ReviewPanelState(tab: tab, selectedAnnotationID: selectedAnnotationID, placement: placementActivity, suggestionsOpen: suggestionState != nil)
    }

    private var selectedAnnotationID: UUID? {
        switch selection {
        case .sampler(let id), .hvac(let id): return id
        case nil: return nil
        }
    }

    private var placementActivity: ReviewPlacementActivity {
        guard let session = placementSession else { return .none }
        if session.isSaving { return .saving }
        return session.goal.isMove ? .moving : .placingNew
    }
}
