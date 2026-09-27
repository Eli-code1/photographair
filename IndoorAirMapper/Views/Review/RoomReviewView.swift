import SwiftUI

/// Placeholder until Task 11 replaces it. The initializer is fixed so navigation does not change.
/// Pushed onto the main navigation stack, so it has no stack of its own.
struct RoomReviewView: View {
    let projectID: UUID
    let roomID: UUID
    @Environment(\.dismiss) private var dismiss

    init(projectID: UUID, roomID: UUID) {
        self.projectID = projectID
        self.roomID = roomID
    }

    var body: some View {
        ContentUnavailableView("RoomReviewView", systemImage: "cube", description: Text("This screen is not built yet."))
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
    }
}
