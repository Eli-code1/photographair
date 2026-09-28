import SwiftUI
import IndoorAirMapperCore

/// Room summary: dimensions and volume from the stored geometry (spec §56).
struct ReviewRoomPanel: View {
    let model: RoomReviewModel

    // Task 35: the first view is the room's name and size; the rest is in groups, closed at first.
    // Kept for the launch (`ReviewRoomPanelMemory`), so a group opened before looking at a door is
    // still open when the door's inspector is closed.
    @State private var showsSize = ReviewRoomPanelMemory.open.contains("size")
    @State private var showsOpenings = ReviewRoomPanelMemory.open.contains("openings")
    @State private var showsCounts = ReviewRoomPanelMemory.open.contains("counts")
    @State private var showsObjects = ReviewRoomPanelMemory.open.contains("objects")
    @State private var showsSupplyToReturn = ReviewRoomPanelMemory.open.contains("supplyToReturn")

    var body: some View {
        List {
            Section {
                if let room = model.room {
                    LabeledContent("Room", value: room.name)
                }
                if let dimensions = model.geometry?.dimensions {
                    LabeledContent("Size", value: ReviewInspectorFormatter.roomSizeLine(dimensions))
                        .accessibilityIdentifier("review.room.sizeLine")
                } else {
                    Text("No room scan yet. Samplers and vents are shown at their saved positions.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Room")
            }
            if let dimensions = model.geometry?.dimensions {
                Section {
                    DetailsToggle(title: "Size and volume", isOpen: $showsSize, identifier: "review.room.sizeGroup")
                    if showsSize {
                        ForEach(ReviewInspectorFormatter.roomSummaryRows(dimensions)) { row in
                            LabeledContent(row.label, value: row.value)
                        }
                    }
                }
            }
            if !model.openings.items.isEmpty {
                Section {
                    DetailsToggle(title: "Doors and windows", isOpen: $showsOpenings, identifier: "review.room.openingsGroup")
                    if showsOpenings {
                        ReviewOpeningsRows(model: model)
                    }
                } footer: {
                    if showsOpenings {
                        Text(OpeningStateText.legend)
                            .accessibilityIdentifier("review.openingLegend")
                    }
                }
            }
            Section {
                DetailsToggle(title: "Annotations", isOpen: $showsCounts, identifier: "review.room.countsGroup")
                if showsCounts {
                    LabeledContent("Samplers", value: "\(model.annotations.samplers.count)")
                        .accessibilityIdentifier("review.samplerCount")
                    LabeledContent("HVAC features", value: "\(model.annotations.hvac.count)")
                }
            }
            let legend = RoomObjectPresentation.legend(for: model.geometry?.objects ?? [], surfaces: model.geometry?.surfaces ?? [])
            if !legend.isEmpty {
                Section {
                    DetailsToggle(title: "Detected objects", isOpen: $showsObjects, identifier: "review.room.objectsGroup")
                    if showsObjects {
                        ForEach(legend, id: \.presentation.displayName) { entry in
                            LabeledContent {
                                Text("\(entry.count)")
                            } label: {
                                Label {
                                    Text(entry.presentation.displayName)
                                } icon: {
                                    Image(systemName: entry.presentation.symbolName)
                                        .foregroundStyle(Color(uiColor: SamplerModelFactory.color(entry.presentation.colorHex)))
                                }
                            }
                            .accessibilityIdentifier("review.objectLegend.\(entry.presentation.displayName)")
                        }
                        Text("Detected by the room scan. Sizes and positions are approximate.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            let pairs = DerivedMetrics.supplyToReturnDistances(annotations: model.annotations)
            if !pairs.isEmpty {
                Section {
                    DetailsToggle(title: "Supply to return", isOpen: $showsSupplyToReturn, identifier: "review.room.supplyToReturnGroup")
                    if showsSupplyToReturn {
                        ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                            LabeledContent("\(ReviewInspectorFormatter.ventName(pair.supplyID, in: model.annotations.hvac)) to \(ReviewInspectorFormatter.ventName(pair.returnID, in: model.annotations.hvac))", value: ReviewInspectorFormatter.distance(pair.meters))
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("review.roomPanel")
        .onChange(of: [showsSize, showsOpenings, showsCounts, showsObjects, showsSupplyToReturn]) { _, open in
            ReviewRoomPanelMemory.open = Set(zip(["size", "openings", "counts", "objects", "supplyToReturn"], open).filter(\.1).map(\.0))
        }
    }
}

/// Which groups of the room tab are open, for the rest of the launch. All closed at first.
@MainActor
enum ReviewRoomPanelMemory {
    static var open: Set<String> = []
}

struct ReviewSamplerListPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            ReviewSuggestSpotMenu(model: model)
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
            // Task 30: the airflow model has no half open passage.
            if model.openings.hasPartlyOpen {
                Text(OpeningStateText.partlyOpenAirflowNote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review.airflowPartlyOpenNote")
            }
        }
    }
}
