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
                    .accessibilityIdentifier("review.samplerCount")
                LabeledContent("HVAC features", value: "\(model.annotations.hvac.count)")
            }
            let pairs = DerivedMetrics.supplyToReturnDistances(annotations: model.annotations)
            if !pairs.isEmpty {
                Section("Supply to return") {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                        LabeledContent("\(ReviewInspectorFormatter.ventName(pair.supplyID, in: model.annotations.hvac)) to \(ReviewInspectorFormatter.ventName(pair.returnID, in: model.annotations.hvac))", value: ReviewInspectorFormatter.distance(pair.meters))
                    }
                }
            }
        }
        .accessibilityIdentifier("review.roomPanel")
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
                        Text(ReviewInspectorFormatter.ventName(hvac.id, in: model.annotations.hvac)).font(.headline)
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
                // MARK: Task 27 detail control
                Picker(ReviewAirflowText.detailLabel, selection: Binding(
                    get: { model.airflowDocument.settings.detail },
                    set: { model.setAirflowDetail($0) }
                )) {
                    ForEach(AirflowDetail.allCases, id: \.self) { detail in
                        Text(ReviewAirflowText.detailTitle(detail)).tag(detail)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!model.isAirflowEnabled)
                .accessibilityIdentifier("review.airflowDetail")
                // MARK: End of task 27 detail control
            } footer: {
                Text(ReviewAirflowText.legend)
            }
            // MARK: Task 27 vent notes
            // A vent the picture treats specially always says why, under the vent's name.
            if let notes = model.airflowEstimate?.ventNotes, !notes.isEmpty {
                Section("Notes") {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ReviewInspectorFormatter.ventName(note.hvacID, in: model.annotations.hvac)).font(.headline)
                            Text(ReviewAirflowText.noteText(note.kind))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("review.airflowNote")
                    }
                }
            }
            // MARK: End of task 27 vent notes
            switch model.airflowStatus {
            case .computing:
                ProgressView("Estimating")
            case .shown where model.hasNoAirflowVents:
                Text(ReviewAirflowText.noVentsNote).foregroundStyle(.secondary)
            case .shown, .off, .failed:
                EmptyView()
            }
        }
    }
}
