import SwiftUI
import IndoorAirMapperCore

/// The development diagnostics panel of spec §91, the last row of Settings in every build (design
/// batch E, review D, L3). Every field just displays `AppEnvironment.diagnostics`; no domain logic
/// lives in this view. Since design batch E it also holds System Status, the learned answers and the
/// feature switches (L2, L4, L7).
struct DiagnosticsView: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(TypedPositionRepair.storageKey) private var typesPositions = TypedPositionRepair.isOnByDefault

    var body: some View {
        let diagnostics = environment.diagnostics
        @Bindable var environment = environment
        List {
            // Facts, not options: on the screen's background. Only the links and switches are rows.
            Section("Scanning") {
                Group {
                    LabeledContent("AR position state", value: diagnostics.arTrackingState)
                    LabeledContent("World mapping status", value: diagnostics.worldMappingStatus)
                    LabeledContent("Mesh anchor count", value: "\(diagnostics.meshAnchorCount)")
                    LabeledContent("RoomPlan state", value: diagnostics.roomPlanState)
                    LabeledContent("HVAC candidate count", value: "\(diagnostics.hvacCandidateCount)")
                    LabeledContent("Vent answers", value: diagnostics.lastAnswerStatus)
                    LabeledContent("Vent answers not kept", value: "\(diagnostics.failedAnswerCount)")
                }
                .plainLine()
            }
            Section {
                // Task 66: the reasons left the user's screens; the researchers read them here.
                NavigationLink(HVACCandidateReasonsText.title) { CandidateReasonsView() }
                    .accessibilityIdentifier("diagnostics.candidateReasons")
            }
            Section("Current context") {
                Group {
                    LabeledContent("Project ID", value: diagnostics.currentProjectID?.uuidString ?? "None")
                    LabeledContent("Room ID", value: diagnostics.currentRoomID?.uuidString ?? "None")
                }
                .plainLine()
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
            Section("Save and export") {
                Group {
                    LabeledContent("Last save status", value: diagnostics.lastSaveStatus)
                    if let lastSaveAt = diagnostics.lastSaveAt {
                        LabeledContent("Last save at") { Text(lastSaveAt, format: .dateTime) }
                    }
                    LabeledContent("Last export status", value: diagnostics.lastExportStatus)
                    if let lastExportAt = diagnostics.lastExportAt {
                        LabeledContent("Last export at") { Text(lastExportAt, format: .dateTime) }
                    }
                }
                .plainLine()
            }
            #if DEBUG
            Section("Development") {
                NavigationLink("Sampler model preview") { SamplerModelPreviewView() }
                    .accessibilityIdentifier("diagnostics.samplerPreviewLink")
                NavigationLink("Furniture preview") { FurniturePreviewView() }
                    .accessibilityIdentifier("diagnostics.furniturePreviewLink")
            }
            Section {
                Group {
                    LabeledContent("Object symbols", value: RenderingSelfChecks.symbolCheck)
                        .accessibilityIdentifier("diagnostics.symbolCheck")
                    LabeledContent("Sampler markers", value: RenderingSelfChecks.samplerMarkerCheck)
                        .accessibilityIdentifier("diagnostics.samplerMarkerCheck")
                }
                .plainLine()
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
    }
}
