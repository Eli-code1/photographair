// PROVISIONAL: delete this file at merge. Task 8 provides the AnnotateView stub at
// IndoorAirMapper/Views/Annotate/AnnotateView.swift, and Task 12 provides the real view.
// It exists here only so ScanFlowView's "Continue to Annotation" compiles in the Task 10 worktree.

import SwiftUI

struct AnnotateView: View {
    @Environment(\.dismiss) private var dismiss

    init(projectID: UUID, roomID: UUID) {}

    var body: some View {
        VStack(spacing: 16) {
            Text("AnnotateView")
                .font(.title)
            Button("Close") { dismiss() }
        }
    }
}
