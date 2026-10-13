import SwiftUI
import IndoorAirMapperCore

/// The development diagnostics panel of spec §91, reachable from Settings in DEBUG builds or once
/// "Developer diagnostics" is switched on there. Every field just displays `AppEnvironment.diagnostics`;
/// no domain logic lives in this view.
struct DiagnosticsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sharingPictures = false
    @AppStorage(TypedPositionRepair.storageKey) private var typesPositions = TypedPositionRepair.isOnByDefault

    var body: some View {
        let diagnostics = environment.diagnostics
        @Bindable var environment = environment
        List {
            Section("Scanning") {
                LabeledContent("AR tracking state", value: diagnostics.arTrackingState)
                LabeledContent("World mapping status", value: diagnostics.worldMappingStatus)
                LabeledContent("Mesh anchor count", value: "\(diagnostics.meshAnchorCount)")
                LabeledContent("RoomPlan state", value: diagnostics.roomPlanState)
                LabeledContent("HVAC candidate count", value: "\(diagnostics.hvacCandidateCount)")
                LabeledContent("Vent answers", value: diagnostics.lastAnswerStatus)
                LabeledContent("Vent answers not kept", value: "\(diagnostics.failedAnswerCount)")
                // Task 66: the reasons left the user's screens; the researchers read them here.
                NavigationLink(HVACCandidateReasonsText.title) { CandidateReasonsView() }
                    .accessibilityIdentifier("diagnostics.candidateReasons")
            }
            Section("Current context") {
                LabeledContent("Project ID", value: diagnostics.currentProjectID?.uuidString ?? "None")
                LabeledContent("Room ID", value: diagnostics.currentRoomID?.uuidString ?? "None")
            }
            // Task 71: the saved pictures go to the owner without a cable.
            Section {
                Button(PicturesForResearch.rowTitle) { sharingPictures = true }
                    .accessibilityIdentifier("diagnostics.sharePictures")
            }
            Section("Save and export") {
                LabeledContent("Last save status", value: diagnostics.lastSaveStatus)
                if let lastSaveAt = diagnostics.lastSaveAt {
                    LabeledContent("Last save at") { Text(lastSaveAt, format: .dateTime) }
                }
                LabeledContent("Last export status", value: diagnostics.lastExportStatus)
                if let lastExportAt = diagnostics.lastExportAt {
                    LabeledContent("Last export at") { Text(lastExportAt, format: .dateTime) }
                }
            }
            #if DEBUG
            Section("Development") {
                NavigationLink("Sampler model preview") { SamplerModelPreviewView() }
                    .accessibilityIdentifier("diagnostics.samplerPreviewLink")
                NavigationLink("Furniture preview") { FurniturePreviewView() }
                    .accessibilityIdentifier("diagnostics.furniturePreviewLink")
                LabeledContent("Object symbols", value: RenderingSelfChecks.symbolCheck)
                    .accessibilityIdentifier("diagnostics.symbolCheck")
                LabeledContent("Sampler markers", value: RenderingSelfChecks.samplerMarkerCheck)
                    .accessibilityIdentifier("diagnostics.samplerMarkerCheck")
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
            Section("Trying out") {
                Toggle(VentOutlineTexts.scanOverlayToggle, isOn: $environment.featureFlags.scanVentHighlights)
                    .accessibilityIdentifier("diagnostics.scanVentHighlights")
                // Task 59: a second source of candidates, judged as every candidate is. Task 60: on by
                // default (the owner's decision); this switch turns it off.
                Toggle(HVACDetectorSettings.switchTitle, isOn: $environment.featureFlags.ventDetector)
                    .accessibilityIdentifier("diagnostics.ventDetector")
                // Task 59: off by default. Keeps camera pictures of the scans in the room folder,
                // never exported.
                Toggle(DatasetFrames.switchTitle, isOn: $environment.featureFlags.datasetFrameCapture)
                    .accessibilityIdentifier("diagnostics.datasetFrameCapture")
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
        .sheet(isPresented: $sharingPictures) { SharePicturesView() }
    }
}
