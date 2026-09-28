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
        let before = ReviewPanelState(tab: old.tab, selectedAnnotationID: selectedAnnotationID, placement: placementActivity)
        let after = ReviewTabSwitchRule.state(afterTapping: new.tab, from: before)
        if after.selectedAnnotationID == nil { selection = nil }
        if after.placement == .none, placementSession != nil { cancelPlacement() }
    }

    private var selectedAnnotationID: UUID? {
        switch selection {
        case .sampler(let id), .hvac(let id): return id
        case nil: return nil
        }
    }

    private var placementActivity: ReviewPlacementActivity {
        guard let session = placementSession else { return .none }
        return session.goal.isMove ? .moving : .placingNew
    }
}
