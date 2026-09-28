import SwiftUI
import IndoorAirMapperCore

/// Task 30: shown when a door or window is tapped. Its state as one-tap choices, where the state
/// comes from, and for doors two small buttons that flip the guessed hinge edge and swing.
struct OpeningInspectorView: View {
    let model: RoomReviewModel
    let item: RoomOpeningItem

    @State private var isRenaming = false
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.kind == .window ? "Is this window open?" : "Is this door open?")
                        .font(.subheadline)
                    FlowingChoices(choices: SurfaceOpeningState.choices(for: item.kind), selected: item.resolved.state) { state in
                        Task { await model.setOpeningState(state, for: item) }
                    }
                    .disabled(!model.canChangeOpeningStates)
                    Text(OpeningStateText.basisNote(item.resolved.basis, kind: item.kind))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("opening.basis")
                }
                .padding(.vertical, 4)
            } header: {
                HStack {
                    Text(item.name).font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                        .accessibilityIdentifier("opening.title")
                    Spacer()
                    Button("Done") { model.clearOpeningSelection() }
                        .textCase(nil)
                        .accessibilityIdentifier("opening.done")
                }
            }
            Section {
                Button("Rename", systemImage: "pencil") {
                    newName = item.details.name ?? ""
                    isRenaming = true
                }
                .accessibilityIdentifier("opening.rename")
                if item.kind == .door {
                    HStack(spacing: 12) {
                        Button("Other hinge side", systemImage: "arrow.left.and.right") { Task { await model.flipSelectedOpening(hinge: true) } }
                            .accessibilityIdentifier("opening.flipHinge")
                        Button("Swing other way", systemImage: "arrow.up.and.down") { Task { await model.flipSelectedOpening(hinge: false) } }
                            .accessibilityIdentifier("opening.flipSwing")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.footnote)
                }
            } footer: {
                if item.kind == .door {
                    Text("The scan does not show which side the hinges are on or which way the door swings. The drawing guesses; these buttons change the guess.")
                }
            }
        }
        .accessibilityIdentifier("opening.inspector")
        // Tapping a sampler or vent while a door is shown switches to that marker.
        .onChange(of: model.selection) { _, newValue in
            if newValue != nil { model.clearOpeningSelection() }
        }
        .alert("Rename \(item.name)", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
                .accessibilityIdentifier("opening.nameField")
            Button("Save") { Task { await model.renameSelectedOpening(to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave it empty to use the number again.")
        }
    }
}

/// The state choices as a wrapping row of buttons, the current one filled.
private struct FlowingChoices: View {
    let choices: [SurfaceOpeningState]
    let selected: SurfaceOpeningState
    let onChoose: (SurfaceOpeningState) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }
            VStack(alignment: .leading, spacing: 8) { buttons }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(choices, id: \.self) { state in
            let title = OpeningStateText.title(state)
            if state == selected {
                Button(title) { onChoose(state) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("opening.state.\(state.rawValue)")
                    .accessibilityAddTraits(.isSelected)
            } else {
                Button(title) { onChoose(state) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("opening.state.\(state.rawValue)")
            }
        }
    }
}
