import SwiftUI
import IndoorAirMapperCore

/// Shown when a sampler or vent is tapped (spec §55): its stored values and derived distances, with
/// Edit and Delete.
struct ReviewInspectorView: View {
    let model: RoomReviewModel

    @State private var isEditing = false
    @State private var isConfirmingDelete = false

    var body: some View {
        List {
            // Actions first, so they stay on screen when the panel is short (portrait layout).
            Section {
                HStack(spacing: 12) {
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                        .accessibilityIdentifier("review.inspector.edit")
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
            Section {
                ForEach(rows) { row in
                    LabeledContent(row.label, value: row.value)
                }
            } footer: {
                if let note = drawingNote {
                    Text(note).accessibilityIdentifier("review.inspector.drawingNote")
                }
            }
        }
        .accessibilityIdentifier("review.inspector")
        .sheet(isPresented: $isEditing) {
            if let sampler = model.selectedSampler {
                ReviewSamplerEditSheet(model: model, sampler: sampler)
            } else if let hvac = model.selectedHVAC {
                ReviewHVACEditSheet(model: model, hvac: hvac)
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

    private var rows: [ReviewInspectorRow] {
        if let sampler = model.selectedSampler {
            let base = ReviewInspectorFormatter.samplerRows(sampler, metrics: model.metrics(for: sampler))
            guard let plan = SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry) else { return base }
            return base + SamplerDrawingPlanner.rows(for: plan)
        }
        if let hvac = model.selectedHVAC {
            return ReviewInspectorFormatter.hvacRows(hvac)
        }
        return []
    }
}
