import SwiftUI

/// Placeholder until Task 10 replaces it. The initializer is fixed so navigation does not change.
/// Presented full screen, so it brings its own stack for the toolbar.
struct ScanFlowView: View {
    let projectID: UUID
    let roomID: UUID
    @Environment(\.dismiss) private var dismiss

    init(projectID: UUID, roomID: UUID) {
        self.projectID = projectID
        self.roomID = roomID
    }

    var body: some View {
        NavigationStack {
            ContentUnavailableView("ScanFlowView", systemImage: "camera.viewfinder", description: Text("This screen is not built yet."))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
    }
}
