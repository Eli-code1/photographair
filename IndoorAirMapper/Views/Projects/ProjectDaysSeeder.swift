#if DEBUG
import Foundation
import IndoorAirMapperCore

/// Task 123, `-seedProjectDateDaysEarlier` (debug builds): the demo project's typed date moves 3 days back, while its
/// room keeps today's dates, so the UI test sees the projects list and the project screen show a range of days.
@MainActor
enum ProjectDaysSeeder {
    static let launchArgument = "-seedProjectDateDaysEarlier"
    static let daysEarlier = 3

    static func seedIfRequested(arguments: [String], store: any ProjectStoring) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            guard var project = try? await store.loadProject(id: DemoClassroom.projectID) else {
                AppLog.record("app", "project date not moved: no demo project")
                return
            }
            // Only into a test store (or one without files), never the app's own.
            let directory = await store.projectDirectoryURL(projectID: project.id)
            guard HVACCandidateDebugStore.seedsMayWrite(arguments: arguments, directory: directory) else {
                AppLog.record("app", "project date not moved: not a test store")
                return
            }
            guard let earlier = Calendar.current.date(byAdding: .day, value: -daysEarlier, to: project.date) else { return }
            project.date = earlier
            try await store.saveProject(project)
        } catch {
            AppLog.record("app", "project date not moved: \(error.localizedDescription)")
        }
    }
}
#endif
