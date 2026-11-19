import SwiftUI
import IndoorAirMapperCore

/// The development diagnostics panel of spec §91, the last row of Settings in every build (design
/// batch E, review D, L3). Every field just displays `AppEnvironment.diagnostics`; no domain logic
/// lives in this view. Since design batch E it also holds System Status, the learned answers and the
/// feature switches (L2, L4, L7).
struct DiagnosticsView: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(TypedPositionRepair.storageKey) private var typesPositions = TypedPositionRepair.isOnByDefault
    /// Task b85: read from every room's vent-moves.json when the screen opens.
    @State private var ventMoves = VentMoveCounts.none

    var body: some View {
        let diagnostics = environment.diagnostics
        @Bindable var environment = environment
        List {
            // Build 79 (the owner, 2026-11-02: "For autocalculated values OK. For plaintext I don't
            // like."): a status in words sits on the screen's background, the statuses of a group in
            // one block; a count or a time is a white label and value row, as in Settings' About.
            Section("Scanning") {
                DiagnosticsLines {
                    LabeledContent("AR position state", value: diagnostics.arTrackingState)
                    LabeledContent("World mapping status", value: diagnostics.worldMappingStatus)
                    LabeledContent("RoomPlan state", value: diagnostics.roomPlanState)
                    LabeledContent("Vent answers", value: diagnostics.lastAnswerStatus)
                }
            }
            // Task b80 (item 26): every group has a header, so none floats between two that have one.
            Section("Scanning counts") {
                LabeledContent("Mesh anchor count", value: "\(diagnostics.meshAnchorCount)")
                LabeledContent("HVAC candidate count", value: "\(diagnostics.hvacCandidateCount)")
                LabeledContent("Vent answers not kept", value: "\(diagnostics.failedAnswerCount)")
            }
            Section("Vents found") {
                // Task 66: the reasons left the user's screens; the researchers read them here.
                NavigationLink(HVACCandidateReasonsText.title) { CandidateReasonsView() }
                    .accessibilityIdentifier("diagnostics.candidateReasons")
            }
            // Task b85: vents saved outside the room model and moved in, counted by where they were saved.
            Section {
                LabeledContent(VentMoveText.totalLabel, value: "\(ventMoves.total)")
                    .accessibilityIdentifier("diagnostics.ventsMovedIn")
                if ventMoves.far > 0 {
                    LabeledContent(VentMoveText.farLabel, value: "\(ventMoves.far)")
                }
                if ventMoves.notMoved > 0 {
                    LabeledContent(VentMoveText.notMovedLabel, value: "\(ventMoves.notMoved)")
                }
                ForEach(ventMoves.bySource, id: \.source) { row in
                    LabeledContent(VentMoveText.sourceName(row.source), value: "\(row.count)")
                }
            } header: {
                Text(VentMoveText.sectionTitle)
            } footer: {
                Text(VentMoveText.footer)
            }
            Section("Current context") {
                DiagnosticsLines {
                    LabeledContent("Project ID", value: diagnostics.currentProjectID?.uuidString ?? "None")
                    LabeledContent("Room ID", value: diagnostics.currentRoomID?.uuidString ?? "None")
                }
            }
            // Design batch E: moved here from Settings (review D, L2 and L7).
            Section("Status") {
                NavigationLink {
                    SystemStatusView()
                } label: {
                    Label("System Status", systemImage: "checklist")
                }
                .accessibilityIdentifier("settings.systemStatusLink")
                // Task 33.
                NavigationLink {
                    HVACAnswersView()
                } label: {
                    Label(HVACAnswerText.settingsTitle, systemImage: "person.fill.checkmark")
                }
                .accessibilityIdentifier("settings.hvacAnswersLink")
            }
            // Task b85j: the facts behind the last fresh air worked out on this iPad, the CAiMIRA fit beside them.
            // The screens only say the answer; the reasons are for the researchers.
            let airRows = RoomSensorModel.lastAirExchangeRows
            if !airRows.isEmpty {
                Section("Air exchange, last worked out") {
                    ForEach(Array(airRows.enumerated()), id: \.offset) { _, row in
                        LabeledContent(row.label, value: row.value)
                    }
                }
            }
            Section("Save and export") {
                DiagnosticsLines {
                    LabeledContent("Last save status", value: diagnostics.lastSaveStatus)
                    LabeledContent("Last export status", value: diagnostics.lastExportStatus)
                }
            }
            if diagnostics.lastSaveAt != nil || diagnostics.lastExportAt != nil {
                Section("Save and export times") {
                    if let lastSaveAt = diagnostics.lastSaveAt {
                        LabeledContent("Last save at") { Text(lastSaveAt, format: .dateTime) }
                    }
                    if let lastExportAt = diagnostics.lastExportAt {
                        LabeledContent("Last export at") { Text(lastExportAt, format: .dateTime) }
                    }
                }
            }
            #if DEBUG
            Section("Development") {
                NavigationLink("Sampler model preview") { SamplerModelPreviewView() }
                    .accessibilityIdentifier("diagnostics.samplerPreviewLink")
                NavigationLink("Furniture preview") { FurniturePreviewView() }
                    .accessibilityIdentifier("diagnostics.furniturePreviewLink")
            }
            Section("Self-checks") {
                DiagnosticsLines {
                    LabeledContent("Object symbols", value: RenderingSelfChecks.symbolCheck)
                        .accessibilityIdentifier("diagnostics.symbolCheck")
                    LabeledContent("Sampler markers", value: RenderingSelfChecks.samplerMarkerCheck)
                        .accessibilityIdentifier("diagnostics.samplerMarkerCheck")
                }
            }
            #endif
            // MARK: - Task 22 additions
            #if DEBUG
            Section("Placement") {
                NavigationLink(PlacementSuggestionTestView.title) { PlacementSuggestionTestView() }
                    .accessibilityIdentifier("diagnostics.placementTestLink")
            }
            #endif
            // MARK: - End Task 22 additions
            #if DEBUG
            // The owner, 2026-11-18: the lab's vocabulary the app's words follow is internal, so it sits here, not in About.
            if let terms = OntologyTermsResource.terms {
                Section("Lab") {
                    LabeledContent(SettingsText.vocabularyRow, value: terms.screenValue)
                        .accessibilityIdentifier("settings.vocabulary")
                }
            }
            Section("Tests") {
                NavigationLink(VentSuggestionText.diagnosticsTitle) { VentSuggestionTestView() }
                    .accessibilityIdentifier("diagnostics.ventSuggestionTestLink")
            }
            #endif
            // Task 37 (ruling 2): off by default, the scan screen stays as RoomPlan draws it. Last,
            // so the rows above keep their places.
            Section(SettingsText.tryingOutSection) {
                // Design batch E: the feature switches that left Settings (review D, L4).
                Toggle(AppWords.findVentsSwitch, isOn: $environment.featureFlags.automaticHVACDetection)
                    .accessibilityIdentifier("diagnostics.automaticHVACDetection")
                Toggle("Estimated Air Movement", isOn: $environment.featureFlags.qualitativeAirflow)
                    .accessibilityIdentifier("diagnostics.qualitativeAirflow")
                Toggle(VentOutlineTexts.scanOverlayToggle, isOn: $environment.featureFlags.scanVentHighlights)
                    .accessibilityIdentifier("diagnostics.scanVentHighlights")
                // Task 59: a second source of candidates, judged as every candidate is. Task 60: on by
                // default (the owner's decision); this switch turns it off.
                Toggle(HVACDetectorSettings.switchTitle, isOn: $environment.featureFlags.ventDetector)
                    .accessibilityIdentifier("diagnostics.ventDetector")
            }
            // Design batch C (review D, J15): the typed X, Y, Z left the edit sheets; for repairs only.
            Section {
                Toggle(TypedPositionRepair.switchTitle, isOn: $typesPositions)
                    .accessibilityIdentifier("diagnostics.typedPositions")
            } header: {
                Text("Repairs")
            } footer: {
                Text(TypedPositionRepair.switchFooter)
            }
        }
        .accessibilityIdentifier("diagnostics.list")
        .navigationTitle("Diagnostics")
        .task { ventMoves = await VentMoveRecording.counts(store: environment.projectStore) }
    }
}

/// Build 79: the statuses of one Diagnostics group as one block on the screen's background, so
/// neighbouring lines don't each take a white row's height.
private struct DiagnosticsLines<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .plainLine()
    }
}
