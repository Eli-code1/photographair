import SwiftUI
import IndoorAirMapperCore

/// Room summary: dimensions and volume from the stored geometry (spec §56).
struct ReviewRoomPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            Section {
                if let room = model.room {
                    LabeledContent("Room", value: room.name)
                }
                if let dimensions = model.geometry?.dimensions {
                    ForEach(ReviewInspectorFormatter.roomSummaryRows(dimensions)) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                } else {
                    Text("No room scan yet. Samplers and vents are shown at their saved positions.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Room")
            }
            Section("Annotations") {
                LabeledContent("Samplers", value: "\(model.annotations.samplers.count)")
                LabeledContent("HVAC features", value: "\(model.annotations.hvac.count)")
            }
            let pairs = DerivedMetrics.supplyToReturnDistances(annotations: model.annotations)
            if !pairs.isEmpty {
                Section("Supply to return") {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                        LabeledContent("\(ventName(pair.supplyID)) to \(ventName(pair.returnID))", value: ReviewInspectorFormatter.distance(pair.meters))
                    }
                }
            }
        }
        .accessibilityIdentifier("review.roomPanel")
    }

    private func ventName(_ id: UUID) -> String {
        guard let hvac = model.annotations.hvac.first(where: { $0.id == id }) else { return "Vent" }
        let sameType = model.annotations.hvac.filter { $0.type == hvac.type }
        let number = (sameType.firstIndex(where: { $0.id == id }) ?? 0) + 1
        return "\(ReviewInspectorFormatter.title(for: hvac.type)) \(number)"
    }
}

struct ReviewSamplerListPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            if model.annotations.samplers.isEmpty {
                Text("No samplers in this room yet.").foregroundStyle(.secondary)
            }
            ForEach(model.annotations.samplers) { sampler in
                Button {
                    model.selection = .sampler(sampler.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sampler.samplerID).font(.headline)
                        Text(ReviewInspectorFormatter.position(sampler.transform.position))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("review.samplerRow.\(sampler.samplerID)")
            }
        }
    }
}

struct ReviewHVACListPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            if model.annotations.hvac.isEmpty {
                Text("No HVAC features in this room yet.").foregroundStyle(.secondary)
            }
            ForEach(model.annotations.hvac) { hvac in
                Button {
                    model.selection = .hvac(hvac.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ReviewInspectorFormatter.title(for: hvac.type)).font(.headline)
                        Text(ReviewInspectorFormatter.position(hvac.transform.position))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("review.hvacRow")
            }
        }
    }
}

/// The airflow controls. The estimate is always titled "Estimated Air Movement" and carries its
/// legend, and it never shows a number (spec §57, §67).
struct ReviewAirflowPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            Section {
                Toggle(ReviewAirflowText.heading, isOn: Binding(
                    get: { model.isAirflowEnabled },
                    set: { model.setAirflowEnabled($0) }
                ))
                .accessibilityIdentifier("review.airflowToggle")
                if model.streamlinesAllowed {
                    Toggle("Show streamlines", isOn: Binding(
                        get: { model.airflowDocument.settings.showStreamlines },
                        set: { model.setShowStreamlines($0) }
                    ))
                    .disabled(!model.isAirflowEnabled)
                }
            } footer: {
                Text(ReviewAirflowText.legend)
            }
            switch model.airflowStatus {
            case .computing:
                ProgressView("Estimating")
            case .failed:
                Text(ReviewAirflowText.failureNote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review.airflowFailureNote")
            case .shown where model.hasNoAirflowVents:
                Text(ReviewAirflowText.noVentsNote).foregroundStyle(.secondary)
            case .shown, .off:
                EmptyView()
            }
        }
    }
}
