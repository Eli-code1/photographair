import Foundation
import IndoorAirMapperCore

/// Used by the `-seedDemoProject` launch argument and the Settings "Load Demo Project" button.
enum DemoSeeder {
    /// Safe to call twice: the demo uses fixed ids, so installing it again would overwrite a demo
    /// project the researcher may have edited. If one is already there, it is left alone.
    static func seed(into store: any ProjectStoring) async throws {
        let existing = try await store.listProjects()
        guard !existing.contains(where: { $0.project.name == DemoClassroom.projectName }) else { return }
        try await DemoClassroom.install(into: store)
    }
}
