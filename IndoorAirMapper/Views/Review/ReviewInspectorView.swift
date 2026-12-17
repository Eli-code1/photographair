import SwiftUI
import IndoorAirMapperCore

/// Shown when a sampler or vent is tapped (spec §55): its stored values and derived distances, with
/// Edit and Delete.
struct ReviewInspectorView: View {
    let model: RoomReviewModel

    @State private var showsDetails = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false

    var body: some View {
        List {
            // Actions first, so they stay on screen when the panel is short (portrait layout).
            Section {
                // Design batch C (review D, J13): one row of icon-over-label buttons of equal width.
                // A word never wraps; in a panel too narrow for the row they stack.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actionButtons }
                    VStack(spacing: 8) { actionButtons }
                }
                .buttonStyle(.bordered)
            } header: {
                PanelHeader(title: title, closeTitle: "Done", closeIdentifier: "review.inspector.done") { model.selection = nil }
            }
            // Task 35: what is needed to act first; the rest one tap away under "Details".
            Section {
                ForEach(firstRows) { row in
                    LabeledContent(row.label, value: row.value)
                }
                if !detailRows.isEmpty {
                    DetailsToggle(title: "Details", isOpen: $showsDetails, identifier: "review.inspector.details")
                    if showsDetails {
                        ForEach(detailRows) { row in
                            LabeledContent(row.label, value: row.value)
                        }
                    }
                }
            } footer: {
                // The notes are under the rows; the values stay in rows, this is the record's details.
                if let hvac = model.selectedHVAC, let note = VentSurfaceSnap.note(for: hvac, geometry: model.geometry) {
                    Text(note)
                        .accessibilityIdentifier("review.inspector.shownFlat")
                }
                if let note = drawingNote {
                    Text(note)
                        .accessibilityIdentifier("review.inspector.drawingNote")
                }
            }
            // Task 18: a vent confirmed from an automatic candidate keeps the candidate's picture.
            if let hvac = model.selectedHVAC, hvac.referencePhotoID != nil {
                Section("Reference picture") {
                    ReviewHVACReferencePicture(model: model, hvac: hvac)
                }
            }
        }
        .accessibilityIdentifier("review.inspector")
        .sheet(isPresented: $isEditing) {
            if let sampler = model.selectedSampler {
                SamplerEditSheet(
                    sampler: sampler,
                    otherSamplerIDs: model.annotations.samplers.filter { $0.id != sampler.id }.map(\.samplerID),
                    roomGeometry: model.geometry,
                    takeError: { model.takeErrorMessage() }
                ) { values, originalValues, position in
                    await model.saveSampler(id: sampler.id, values: values, originalValues: originalValues, position: position)
                }
            } else if let hvac = model.selectedHVAC {
                HVACEditSheet(hvac: hvac, roomGeometry: model.geometry, takeError: { model.takeErrorMessage() }) { form, position in
                    await model.saveHVAC(id: hvac.id, form: form, position: position)
                }
            }
        }
        .confirmationDialog("Delete \(title)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button(model.selectedSampler != nil ? "Delete Sampler" : AppWords.deleteVent, role: .destructive) {
                Task { await model.deleteSelection() }
            }
            .accessibilityIdentifier("review.inspector.confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ReviewScreenText.deleteMessage)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button { isEditing = true } label: { ReviewInspectorActionLabel(title: "Edit", systemImage: "pencil") }
            .disabled(model.inspectorActionsAreLocked)
            .accessibilityIdentifier("review.inspector.edit")
        Button { model.beginMoveOfSelection() } label: { ReviewInspectorActionLabel(title: "Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") }
            .disabled(!model.canPlaceOnModel || model.isDeletingSelection)
            .accessibilityIdentifier("review.inspector.move")
        Button(role: .destructive) { isConfirmingDelete = true } label: { ReviewInspectorActionLabel(title: "Delete", systemImage: "trash") }
            .disabled(model.inspectorActionsAreLocked)
            .accessibilityIdentifier("review.inspector.delete")
    }

    private var title: String {
        // The owner, 2026-11-30: "Sampler: Demo", not "Sampler Demo".
        if let sampler = model.selectedSampler { return "Sampler: \(sampler.samplerID)" }
        if let hvac = model.selectedHVAC { return "\(ReviewInspectorFormatter.title(for: hvac.type)) vent" }
        return ""
    }

    /// Said once, quietly, when the model is drawn standing on a surface away from where it was marked.
    private var drawingNote: String? {
        guard let sampler = model.selectedSampler, let plan = SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry, tops: model.drawnTops) else { return nil }
        return SamplerDrawingPlanner.note(for: plan)
    }

    private var firstRows: [ReviewInspectorRow] {
        if let sampler = model.selectedSampler {
            return ReviewInspectorFormatter.samplerFirstRows(sampler, metrics: model.metrics(for: sampler), plan: SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry, tops: model.drawnTops))
        }
        if let hvac = model.selectedHVAC {
            return ReviewInspectorFormatter.hvacFirstRows(hvac)
        }
        return []
    }

    private var detailRows: [ReviewInspectorRow] {
        if let sampler = model.selectedSampler {
            return ReviewInspectorFormatter.samplerDetailRows(sampler, metrics: model.metrics(for: sampler), plan: SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry, tops: model.drawnTops))
        }
        if let hvac = model.selectedHVAC {
            return ReviewInspectorFormatter.hvacDetailRows(hvac)
        }
        return []
    }
}

/// The symbol over its word, on one line that never breaks inside the word, at least 44 points high.
private struct ReviewInspectorActionLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.body)
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
