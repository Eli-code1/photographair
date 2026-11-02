import SwiftUI
import IndoorAirMapperCore

/// Design D (review D, rank 11, J7): the Room tab as one plain list with the values showing: the
/// size, floor area and volume, the doors and windows, and the objects. The counts are the other
/// tabs; Supply to return is in the Vents tab.
struct ReviewRoomPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            Section {
                // Build 79 (the owner, 2026-11-02: "For autocalculated values OK"): the size, floor area
                // and volume are worked out from the scan, so they're white label and value rows, as in
                // the sampler and vent inspector. The line when there's no scan stays on the background.
                if let dimensions = model.geometry?.dimensions {
                    ForEach(ReviewListText.roomRows(dimensions)) { row in
                        LabeledContent(row.label, value: row.value)
                            .accessibilityIdentifier(row.label == "Size" ? "review.room.sizeLine" : "review.room.\(row.label)")
                    }
                } else {
                    Text("No room scan yet. Samplers and vents are shown at their saved positions.")
                        .foregroundStyle(.secondary)
                        .plainLine()
                }
            } header: {
                Text("Room")
            }
            if !model.openings.items.isEmpty {
                Section {
                    ReviewOpeningsRows(model: model)
                } header: {
                    Text("Doors and windows")
                } footer: {
                    Text(OpeningStateText.legend)
                        .accessibilityIdentifier("review.openingLegend")
                }
            }
            let legend = RoomObjectPresentation.legend(for: model.geometry?.objects ?? [], surfaces: model.geometry?.surfaces ?? [])
            if !legend.isEmpty {
                Section {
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
                        .plainLine()
                    }
                } header: {
                    Text("Objects")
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
            ReviewSuggestSpotMenu(model: model)
            if model.annotations.samplers.isEmpty {
                Section {
                    Text("No samplers in this room yet.")
                        .foregroundStyle(.secondary)
                        .plainLine()
                }
            }
            Section {
                ForEach(model.annotations.samplers) { sampler in
                    Button {
                        model.selection = .sampler(sampler.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sampler.samplerID).font(.headline)
                            // Design D (J10): type, what it stands on, and the intake height; no X, Y, Z.
                            Text(ReviewListText.samplerLine(
                                type: sampler.samplerType,
                                plan: SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry),
                                heightAboveFloorMeters: model.metrics(for: sampler).heightAboveFloorMeters
                            ))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("review.samplerRow.\(sampler.samplerID)")
                }
            }
        }
    }
}

struct ReviewHVACListPanel: View {
    let model: RoomReviewModel

    var body: some View {
        List {
            if model.annotations.hvac.isEmpty {
                Text(AppWords.noVentsYet)
                    .foregroundStyle(.secondary)
                    .plainLine()
            }
            ForEach(model.annotations.hvac) { hvac in
                Button {
                    model.selection = .hvac(hvac.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ReviewInspectorFormatter.ventName(hvac.id, in: model.annotations.hvac)).font(.headline)
                        // Design D (J12): where it is and how big; no X, Y, Z.
                        Text(ReviewListText.ventLine(hvac, floorY: model.geometry?.spatialContext.floorY))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("review.hvacRow")
            }
            // Design D (J7): moved here from the Room tab. Build 79: worked-out distances, so white
            // label and value rows.
            let pairs = DerivedMetrics.supplyToReturnDistances(annotations: model.annotations)
            if !pairs.isEmpty {
                Section {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                        LabeledContent("\(ReviewInspectorFormatter.ventName(pair.supplyID, in: model.annotations.hvac)) to \(ReviewInspectorFormatter.ventName(pair.returnID, in: model.annotations.hvac))", value: ReviewInspectorFormatter.distance(pair.meters))
                    }
                } header: {
                    Text("Supply to return")
                }
                .accessibilityIdentifier("review.supplyToReturn")
            }
        }
    }
}

/// The airflow controls. Design D (review D, J4, J32, J33): one switch, "Show airflow" (only here,
/// no longer in the Show menu or in Settings), and the amount as Less, Normal, More. The legend over
/// the room says in one line that it is an estimate; it never shows a number (spec §57, §67).
struct ReviewAirflowPanel: View {
    let model: RoomReviewModel
    /// The room's CO2 readings: the room screen's own, so a reading opened from here edits the same file.
    let sensors: RoomSensorModel?

    var body: some View {
        List {
            Section {
                Toggle(ReviewAirflowText.showSwitch, isOn: Binding(
                    get: { model.isAirflowEnabled },
                    set: { model.setAirflowEnabled($0) }
                ))
                .accessibilityIdentifier("review.airflowToggle")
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
                // The owner's note (2026-10-15): what the picture is and is not.
                Text(ReviewAirflowText.estimateNotice)
                    .accessibilityIdentifier("review.airflowEstimateNotice")
            }
            if let sensors, let session = CO2AirRules.newestAnswer(in: sensors.sessions) {
                ReviewAirflowCO2Answer(sensors: sensors, session: session)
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
                        .plainLine()
                    }
                }
            }
            // MARK: End of task 27 vent notes
            switch model.airflowStatus {
            case .computing:
                ProgressView("Estimating")
                    .plainLine()
            case .shown where model.hasNoAirflowVents:
                Text(ReviewAirflowText.noVentsNote)
                    .foregroundStyle(.secondary)
                    .plainLine()
            case .shown, .off, .failed:
                EmptyView()
            }
            // Task 30: the airflow model has no half open passage.
            if model.openings.hasPartlyOpen {
                Text(OpeningStateText.partlyOpenAirflowNote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review.airflowPartlyOpenNote")
                    .plainLine()
            }
        }
    }
}

/// Build 79: the room's fresh air from its newest CO2 reading with an answer, worded as on the CO2 page
/// (`CO2SessionText.airAnswerLines`), with that page's CERN line under it and a link to the reading. Only a
/// reading with an answer shows anything here. The number is in the panel, never in the 3D legend (spec 57, 67).
private struct ReviewAirflowCO2Answer: View {
    let sensors: RoomSensorModel
    let session: CO2Session

    var body: some View {
        if let air = session.air {
            // As on the CO2 page: a room scanned again since has another size under the number.
            let sizeIsStale = CO2AirRules.roomSizeChanged(since: air.estimate, volumeCubicMeters: sensors.roomVolume)
            Section {
                ForEach(Array(CO2SessionText.airAnswerLines(air: air, minutes: sensors.minutes(of: session)).enumerated()), id: \.offset) { index, line in
                    CO2StatusLine(headline: line.headline, detail: line.detail, isMuted: sizeIsStale,
                                  identifier: index == 0 ? "review.airflowCO2Answer" : "review.airflowCO2Answer.\(index)")
                        .plainLine()
                }
                if air.airCleanerRunning == true {
                    Text(CO2SessionText.airCleanerLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .plainLine()
                }
                if sizeIsStale {
                    Text(CO2SessionText.airStaleRoomSize)
                        .font(.callout)
                        .plainLine()
                }
            }
            // The only thing here that can be tapped, so the only thing in the tint, in a white row of its own:
            // in the section of plain lines above it only its lower corners were rounded.
            Section {
                NavigationLink {
                    CO2SessionDetailView(model: sensors, sessionID: session.id)
                } label: {
                    Text(CO2SessionText.viewReading)
                        .foregroundStyle(.tint)
                }
                .accessibilityIdentifier("review.airflowCO2Link")
            } footer: {
                Text(CO2SessionText.airModelFooter)
            }
        }
    }
}
