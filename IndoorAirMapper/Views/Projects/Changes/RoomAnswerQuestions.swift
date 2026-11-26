import SwiftUI
import IndoorAirMapperCore

/// Task 30: when the room form's answer for all doors (or all windows) changes while some of them have their own
/// answer, the user is asked whether they change too, so nothing is replaced without asking.
/// Task 103 (the owner: "hide the history from the public view; that should be in the background that we can see on
/// LabKey but NOT on the frontend for users"): the room screen has no History row and no page of changes any more.
/// Every change is still written to opening-states.json, which the export and the lab get as before.
struct RoomAnswerQuestions: ViewModifier {
    let projectID: UUID
    let roomID: UUID
    /// The room form's current answers.
    let doorState: OpeningState?
    let windowState: OpeningState?
    let onRoomWideValue: (OpeningLogTarget, String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var model: RoomChangesModel?
    @State private var pendingQuestion: PendingRoomAnswer?

    func body(content: Content) -> some View {
        content
            .onChange(of: doorState) { old, new in ask(old: old, new: new, kind: .door) }
            .onChange(of: windowState) { old, new in ask(old: old, new: new, kind: .window) }
            .confirmationDialog(
                pendingQuestion?.question.title ?? "",
                isPresented: Binding(get: { pendingQuestion != nil }, set: { if !$0 { pendingQuestion = nil } }),
                titleVisibility: .visible,
                presenting: pendingQuestion
            ) { pending in
                Button(pending.question.allButton) {
                    Task { await currentModel().applyRoomAnswer(pending.answer, to: pending.items) }
                }
                .accessibilityIdentifier("room.changes.roomAnswer.all")
                Button(pending.question.othersButton, role: .cancel) {}
                    .accessibilityIdentifier("room.changes.roomAnswer.others")
            } message: { pending in
                Text(pending.question.message)
            }
            .alert(model?.errorTitle ?? AlertTitles.changeNotSaved, isPresented: Binding(get: { model?.errorMessage != nil }, set: { if !$0 { model?.errorMessage = nil } })) {
                Button(RoomChangesText.okButton, role: .cancel) {}
            } message: {
                Text(model?.errorMessage ?? "")
            }
    }

    private func currentModel() -> RoomChangesModel {
        let current = model ?? RoomChangesModel(store: environment.projectStore, projectID: projectID, roomID: roomID)
        current.onRoomWideValue = onRoomWideValue
        model = current
        return current
    }

    /// A first value is the room being loaded, not a change by the user.
    private func ask(old: OpeningState?, new: OpeningState?, kind: SurfaceKind) {
        guard let old, let new, old != new else { return }
        let model = currentModel()
        Task {
            let items = await model.ownAnswersDiffering(from: new, kind: kind)
            guard !items.isEmpty else { return }
            pendingQuestion = PendingRoomAnswer(answer: new, items: items, question: OpeningStateText.roomAnswerQuestion(kind: kind, names: items.map(\.name)))
        }
    }

    private struct PendingRoomAnswer {
        var answer: OpeningState
        var items: [RoomOpeningItem]
        var question: OpeningStateText.RoomAnswerQuestion
    }

}
