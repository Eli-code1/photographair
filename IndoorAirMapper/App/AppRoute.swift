import Foundation
import Observation

enum AppRoute: Hashable {
    case project(UUID)
    case room(projectID: UUID, roomID: UUID)
    case review(projectID: UUID, roomID: UUID)
    /// Task 103 (the owner: "the add a vent button in the possible vents screen should redirect to the review in 3D
    /// page"): Review in 3D, already placing a new vent on the room model.
    case reviewAddingVent(projectID: UUID, roomID: UUID)
    case hvacCandidates(projectID: UUID, roomID: UUID)
    case export(projectID: UUID)
    case settings
}

/// Owns the navigation path so a screen can open another one after async work, for example
/// opening a room right after it is created.
@MainActor @Observable final class AppRouter {
    var path: [AppRoute] = []
}
