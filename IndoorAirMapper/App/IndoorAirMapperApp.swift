import SwiftUI
import IndoorAirMapperCore

@main
struct IndoorAirMapperApp: App {
    var body: some Scene {
        WindowGroup {
            PlaceholderProjectsView()
        }
    }
}

/// Phase 0 placeholder (spec §112). Replaced by the real Projects screen in Task 8.
struct PlaceholderProjectsView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "No Projects Yet",
                systemImage: "square.stack.3d.up",
                description: Text("Schema version \(SchemaVersion.current)")
            )
            .navigationTitle("Projects")
        }
    }
}
