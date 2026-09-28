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
                HStack(spacing: 12) {
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                        .accessibilityIdentifier("review.inspector.edit")
                    Button("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { model.beginMoveOfSelection() }
                        .disabled(!model.canPlaceOnModel)
                        .accessibilityIdentifier("review.inspector.move")
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        .accessibilityIdentifier("review.inspector.delete")
                }
                .buttonStyle(.bordered)
            } header: {
                HStack {
                    Text(title).font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                    Spacer()
                    Button("Done") { model.selection = nil }
                        .textCase(nil)
                        .accessibilityIdentifier("review.inspector.done")
                }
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
                if let hvac = model.selectedHVAC, let note = VentSurfaceSnap.note(for: hvac, geometry: model.geometry) {
                    Text(note)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("review.inspector.shownFlat")
                }
            } footer: {
                if let note = drawingNote {
                    Text(note).accessibilityIdentifier("review.inspector.drawingNote")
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
                    otherSamplerIDs: model.annotations.samplers.filter { $0.id != sampler.id }.map(\.samplerID)
                ) { values, originalValues, position in
                    await model.saveSampler(id: sampler.id, values: values, originalValues: originalValues, position: position)
                }
            } else if let hvac = model.selectedHVAC {
                HVACEditSheet(hvac: hvac, roomGeometry: model.geometry) { form, position in
                    await model.saveHVAC(id: hvac.id, form: form, position: position)
                }
            }
        }
        .confirmationDialog("Delete \(title)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button(model.selectedSampler != nil ? "Delete Sampler" : "Delete HVAC Feature", role: .destructive) {
                Task { await model.deleteSelection() }
            }
            .accessibilityIdentifier("review.inspector.confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes it from the saved room. It cannot be undone.")
        }
    }

    private var title: String {
        if let sampler = model.selectedSampler { return "Sampler \(sampler.samplerID)" }
        if let hvac = model.selectedHVAC { return "\(ReviewInspectorFormatter.title(for: hvac.type)) vent" }
        return ""
    }

    /// Said once, quietly, when the model is drawn standing on a surface away from where it was marked.
    private var drawingNote: String? {
        guard let sampler = model.selectedSampler, let plan = SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry) else { return nil }
        return SamplerDrawingPlanner.note(for: plan)
    }

    private var firstRows: [ReviewInspectorRow] {
        if let sampler = model.selectedSampler {
            return ReviewInspectorFormatter.samplerFirstRows(sampler, metrics: model.metrics(for: sampler), plan: SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry))
        }
        if let hvac = model.selectedHVAC {
            return ReviewInspectorFormatter.hvacFirstRows(hvac)
        }
        return []
    }

    private var detailRows: [ReviewInspectorRow] {
        if let sampler = model.selectedSampler {
            return ReviewInspectorFormatter.samplerDetailRows(sampler, metrics: model.metrics(for: sampler), plan: SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry))
        }
        if let hvac = model.selectedHVAC {
            return ReviewInspectorFormatter.hvacDetailRows(hvac)
        }
        return []
    }
}
