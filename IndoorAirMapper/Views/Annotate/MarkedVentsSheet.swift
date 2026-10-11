import IndoorAirMapperCore
import SwiftUI

/// After the scan: the candidates the person marked while scanning, each with its picture and
/// size; a tap opens the confirm sheet, where the type is asked (with task 19's suggestion). The
/// candidate review model makes the checks: nothing is stored before the scan's check passed or
/// the person chose to continue (`confirmIsBlocked`, the gate of task 10).
struct MarkedVentsSheet: View {
    let projectID: UUID
    let roomID: UUID
    let markedIDs: [UUID]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var review: HVACCandidateReviewModel?
    @State private var confirming: HVACCandidateRow?
    @State private var confirmedIDs: Set<UUID> = []

    private var rows: [HVACCandidateRow] {
        guard let review else { return [] }
        return VentHighlightPlanner.markedRows(in: review.list, markedIDs: markedIDs, confirmedIDs: confirmedIDs)
    }

    var body: some View {
        NavigationStack {
            List {
                if let review, review.confirmIsBlocked {
                    // What the user should know before confirming: a calm line, as in the
                    // candidate review (task 39, `AppMessage.ventsRoomModelMayNotLineUp`).
                    Text(HVACCandidateText.alignmentWarning)
                        .font(.callout)
                }
                ForEach(rows) { row in
                    Button {
                        confirming = row
                        Task { await review?.loadSuggestion(for: row) }
                    } label: {
                        HStack {
                            if let picture = review?.pictures[row.id], let image = UIImage(data: picture.jpegData) {
                                Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            VStack(alignment: .leading) {
                                Text(row.placeAndSizeText)
                                Text(row.confidenceText).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("markedVents.row.\(row.id.uuidString)")
                }
            }
            .navigationTitle("Marked Vents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                guard review == nil else { return }
                let model = HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment)
                review = model
                await model.load()
            }
            .sheet(item: $confirming) { row in
                if let review {
                    HVACCandidateConfirmSheet(
                        row: row,
                        isSaving: review.savingCandidateID != nil,
                        errorMessage: review.errorMessage,
                        suggestionState: review.suggestionState(for: row.id),
                        picture: review.pictures[row.id],
                        onSave: { type, answer, direction, shown in
                            review.errorMessage = nil
                            Task {
                                if await review.confirm(row, type: type, airAnswer: answer, direction: direction, shownSuggestion: shown) {
                                    confirmedIDs.insert(row.id)
                                    confirming = nil
                                }
                            }
                        },
                        onReject: { confirming = nil }
                    )
                }
            }
        }
    }
}
