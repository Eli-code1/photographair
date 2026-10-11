import Foundation
import Observation

enum AppRoute: Hashable {
    case project(UUID)
    case room(projectID: UUID, roomID: UUID)
    case review(projectID: UUID, roomID: UUID)
    case hvacCandidates(projectID: UUID, roomID: UUID)
    case export(projectID: UUID)
    case settings
    case releaseNotes
}

/// Owns the navigation path so a screen can open another one after async work, for example
/// opening a room right after it is created.
@MainActor @Observable final class AppRouter {
    var path: [AppRoute] = []
}
