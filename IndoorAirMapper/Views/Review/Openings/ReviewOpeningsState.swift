import Foundation
import Observation
import IndoorAirMapperCore

/// Task 30: the review's door and window state, kept apart from `RoomReviewModel` so the review
/// model only holds one reference to it. The actions live in RoomReviewModel+Openings.swift.
@MainActor @Observable final class ReviewOpeningsState {
    /// The room's change log as last read or written.
    var log: OpeningStateLog
    /// The door or window shown in the inspector. Samplers and vents use `RoomReviewModel.selection`.
    var selectedSurfaceID: UUID?
    /// Nil when the store keeps no change log (a test double); the states are then read only.
    @ObservationIgnored let editor: OpeningStateEditor?

    init(store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        log = OpeningStateLog(roomID: roomID)
        editor = OpeningStateLogStorage.logStore(for: store).map { OpeningStateEditor(store: $0, projectID: projectID, roomID: roomID) }
    }
}
