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
            Section {
                ForEach(rows) { row in
                    LabeledContent(row.label, value: row.value)
                }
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
                Button("Edit", systemImage: "pencil") { isEditing = true }
                    .accessibilityIdentifier("review.inspector.edit")
                Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    .accessibilityIdentifier("review.inspector.delete")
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
            Button("Delete", role: .destructive) { Task { await model.deleteSelection() } }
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

    private var rows: [ReviewInspectorRow] {
        if let sampler = model.selectedSampler {
            return ReviewInspectorFormatter.samplerRows(sampler, metrics: model.metrics(for: sampler))
        }
        if let hvac = model.selectedHVAC {
            return ReviewInspectorFormatter.hvacRows(hvac)
        }
        return []
    }
}
