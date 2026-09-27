import Foundation
import IndoorAirMapperCore

/// Used by the `-seedDemoProject` launch argument and the Settings "Load Demo Project" button.
enum DemoSeeder {
    static func seed(into store: any ProjectStoring) async throws {
        // TODO(controller): replace this body with `try await DemoClassroom.install(into: store)` after the Task 3 merge.
        let project = try await store.createProject(ProjectDraft(name: "Demo Classroom", date: Date()))
        _ = try await store.createRoom(projectID: project.id, name: "Room 101")
    }
}
