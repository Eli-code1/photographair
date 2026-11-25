import SwiftUI
import IndoorAirMapperCore

/// Design D (review D, rank 11, J7): the Room tab as one plain list with the values showing: the
/// size, floor area and volume, and the doors and windows. The counts are the other tabs; Supply
/// to return is in the Vents tab. Task b85 (the owner): no key of object types; the drawing names them.
/// Task b108 (the owner): no key to the doors and windows drawing either; each row says its state.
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
                    Text(model.scanCouldNotBeRead ? ReviewScreenText.scanNotReadDetail : "No room scan yet. Samplers and vents are shown at their saved positions.")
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
                    Text(model.annotationsCouldNotBeRead ? ReviewScreenText.annotationsNotRead : "No samplers in this room yet.")
                        .foregroundStyle(.secondary)
                        .plainLine()
                }
            }
            Section {
                ForEach(model.annotations.samplers) { sampler in
                    Button {
                        model.selection = .sampler(sampler.id)
                    } label: {
                        // Design D (J10): type, what it stands on, and the intake height; no X, Y, Z.
                        OpensRowLabel(title: sampler.samplerID, detail: ReviewListText.samplerLine(
                            type: sampler.samplerType,
                            plan: SamplerDrawingPlanner.plan(for: sampler, geometry: model.geometry, tops: model.drawnTops),
                            heightAboveFloorMeters: model.metrics(for: sampler).heightAboveFloorMeters
                        ))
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
                Text(model.annotationsCouldNotBeRead ? ReviewScreenText.annotationsNotRead : AppWords.noVentsYet)
                    .foregroundStyle(.secondary)
                    .plainLine()
            }
            ForEach(model.annotations.hvac) { hvac in
                Button {
                    model.selection = .hvac(hvac.id)
                } label: {
                    // Design D (J12): where it is and how big; no X, Y, Z.
                    OpensRowLabel(title: ReviewInspectorFormatter.ventName(hvac.id, in: model.annotations.hvac),
                                  detail: ReviewListText.ventLine(hvac, floorY: model.geometry?.spatialContext.floorY))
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
                // Task b80 (item 20): the amount with its name beside it, so it doesn't read as part of the switch.
                LabeledContent(ReviewAirflowText.detailLabel) {
                    Picker(ReviewAirflowText.detailLabel, selection: Binding(
                        get: { model.airflowDocument.settings.detail },
                        set: { model.setAirflowDetail($0) }
                    )) {
                        ForEach(AirflowDetail.allCases, id: \.self) { detail in
                            Text(ReviewAirflowText.detailTitle(detail)).tag(detail)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("review.airflowDetail")
                }
                .disabled(!model.isAirflowEnabled)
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
                            Text(ReviewInspectorFormatter.ventName(note.hvacID, in: model.annotations.hvac))
                            Text(ReviewAirflowText.noteText(note.kind))
                                .detailLine()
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
        // Task b80 (item 2): mostly plain lines, so the small gap between Sections.
        .listSectionSpacing(.compact)
    }
}

/// Build 79: the room's fresh air from its newest CO2 reading with an answer, worded as on the CO2 page, with a
/// link to the reading. Task b85j: the new method's answer and its lines (`AirExchangeText`), and nothing else: a
/// reading worked out before then is never chosen. The CERN line goes only with the CO2 page's beta section. The
/// number is in the panel, never in the 3D legend (spec 57, 67).
private struct ReviewAirflowCO2Answer: View {
    let sensors: RoomSensorModel
    let session: CO2Session

    var body: some View {
        if let air = session.air {
            // As on the CO2 page: a room scanned again since has another size under the number.
            let sizeIsStale = CO2AirExchange.roomSizeChanged(air: air, volumeCubicMeters: sensors.roomVolume)
            Section {
                // Fix round 2 (the re-review's N7): only a new answer with a rate; nothing for anything else.
                if let exchange = AirExchangeText.panelAnswer(for: air), let headline = AirExchangeText.headline(exchange) {
                    StatusLine(headline: headline, detail: AirExchangeText.detail(exchange), isMuted: sizeIsStale, identifier: "review.airflowCO2Answer")
                        .plainLine()
                    ForEach(Array(AirExchangeText.answerLines(exchange, readings: CO2AirExchange.readings(sensors.minutes(of: session))).enumerated()),
                            id: \.offset) { index, line in
                        // Task b97 fix round 1 (M4): the rough answer's line is kind shouldKnow, in the primary color
                        // as on the CO2 page; the other lines stay detail lines.
                        if line == AirExchangeText.methodLine(exchange) {
                            Text(line)
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("review.airflowCO2Answer.line.\(index)")
                                .plainLine()
                        } else {
                            Text(line)
                                .detailLine()
                                .accessibilityIdentifier("review.airflowCO2Answer.line.\(index)")
                                .plainLine()
                        }
                    }
                    if exchange.incomingAir == .houseAir {
                        Text(AirExchangeText.oneSensorNote)
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("review.airflowCO2OneSensor")
                            .plainLine()
                    }
                }
                if air.airCleanerRunning == true {
                    Text(CO2SessionText.airCleanerLine)
                        .detailLine()
                        .plainLine()
                }
                if sizeIsStale {
                    Text(CO2SessionText.airStaleRoomSize)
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
            }
        }
    }
}
