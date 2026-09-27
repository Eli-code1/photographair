import SwiftUI

/// Placeholder until Task 14 replaces it. The initializer is fixed so navigation does not change.
/// Pushed onto the main navigation stack, so it has no stack of its own.
struct ExportView: View {
    let projectID: UUID
    @Environment(\.dismiss) private var dismiss

    init(projectID: UUID) {
        self.projectID = projectID
    }

    var body: some View {
        ContentUnavailableView("ExportView", systemImage: "square.and.arrow.up", description: Text("This screen is not built yet."))
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
    }
}
