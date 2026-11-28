import SwiftUI
import UIKit
import IndoorAirMapperCore

/// The development diagnostics panel of spec §91, the last row of Settings in every build (design
/// batch E, review D, L3). Every field just displays `AppEnvironment.diagnostics`; no domain logic
/// lives in this view.
///
/// Task b110 (the owner, 2026-11-18): trimmed to what a tester or support can use. On top, This iPad: the iPad ID with
/// its Copy button (moved from Settings, Sync) and the version line; then the scan, save and export facts and System
/// Status. Everything only a developer uses is in the Developer sections at the bottom, which show after 8 taps on the
/// version line (`DeveloperSectionUnlock`) and hide again on the next launch. The audit is in the task b110 report.
struct DiagnosticsView: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(TypedPositionRepair.storageKey) private var typesPositions = TypedPositionRepair.isOnByDefault
    /// Task b85: read from every room's vent-moves.json when the screen opens.
    @State private var ventMoves = VentMoveCounts.none
    /// Task 131: the last visit score, vent score and test walk lines of the recorder, read when the section shows.
    @State private var lastScores = RecorderLastLines.rows([:], testWalk: DiagnosticsView.hasTestWalk)
    /// Review 1, M5: the test walk's row only where the walk can be, a dev copy.
    private static var hasTestWalk: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
    #if DEBUG
    /// Task 131: the test walk of the CO2 sensor's camera screen, on dev copies only.
    @AppStorage(TestWalkText.storageKey) private var testWalkIsOn = TestWalkText.isOnByDefault
    #endif
    @State private var isLoadingDemo = false
    @State private var alert: (title: String, message: String)?

    var body: some View {
        let diagnostics = environment.diagnostics
        @Bindable var environment = environment
        List {
            thisIPadSection
            // Task b110, fix round 1 (the controller, from the owner's rule): a value always sits in a white label and
            // value row, like Scanning counts, never as plain text on the background.
            Section("Scanning") {
                LabeledContent("AR position state", value: diagnostics.arTrackingState)
                LabeledContent("World mapping status", value: diagnostics.worldMappingStatus)
                LabeledContent("RoomPlan state", value: diagnostics.roomPlanState)
                LabeledContent("Vent answers", value: diagnostics.lastAnswerStatus)
            }
            // Task b80 (item 26): every group has a header, so none floats between two that have one.
            Section("Scanning counts") {
                LabeledContent("Mesh anchor count", value: "\(diagnostics.meshAnchorCount)")
                LabeledContent("HVAC candidate count", value: "\(diagnostics.hvacCandidateCount)")
                LabeledContent("Vent answers not kept", value: "\(diagnostics.failedAnswerCount)")
            }
            Section("Current context") {
                LabeledContent("Project ID", value: diagnostics.currentProjectID?.uuidString ?? "None")
                LabeledContent("Room ID", value: diagnostics.currentRoomID?.uuidString ?? "None")
            }
            Section("Save and export") {
                LabeledContent("Last save status", value: diagnostics.lastSaveStatus)
                LabeledContent("Last export status", value: diagnostics.lastExportStatus)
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
            // Design batch E: moved here from Settings (review D, L2). The field readiness checklist: a tester or
            // support can see whether the iPad is ready (the camera, the storage).
            Section("Status") {
                NavigationLink {
                    SystemStatusView()
                } label: {
                    Label("System Status", systemImage: "checklist")
                }
                .accessibilityIdentifier("settings.systemStatusLink")
            }
            if environment.developerSection.isShown {
                developerSections(environment: environment)
            }
        }
        .accessibilityIdentifier("diagnostics.list")
        .navigationTitle(DiagnosticsText.title)
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alert?.message ?? "")
        }
        // Fix round 1 (review M9): the vent moves are read only once the Developer section shows; a visit that leaves
        // before the eighth tap starts the count again.
        .task(id: environment.developerSection.isShown) {
            guard environment.developerSection.isShown else { return }
            ventMoves = await VentMoveRecording.counts(store: environment.projectStore)
            lastScores = await Self.readLastScores()
        }
        .onDisappear { environment.developerSection.screenClosed() }
    }

    /// Task b98 (privacy review N7), task b110: the ID everything from this iPad is filed under at the lab, the same value
    /// sync sends, as a white label and value row (a fact) with a Copy button, so a person can send it with a request to
    /// delete what this iPad sent. Under it, the version line; 8 taps on it show the Developer sections.
    private var thisIPadSection: some View {
        Section {
            LabeledContent(DeviceIDText.rowLabel) {
                Text(environment.syncEngine.deviceID)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .accessibilityIdentifier("settings.deviceID")
            Button(DeviceIDText.copyButton, systemImage: "doc.on.doc") {
                UIPasteboard.general.string = environment.syncEngine.deviceID
            }
            .accessibilityIdentifier("settings.deviceIDCopy")
        } header: {
            Text(DiagnosticsText.thisIPadSection)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(DeviceIDText.footer)
                    .accessibilityIdentifier("settings.deviceIDFooter")
                // A fact, so a grey line like the one under About; nothing on it says it can be tapped.
                Text(Self.versionLine)
                    .contentShape(Rectangle())
                    .onTapGesture { environment.developerSection.tapVersionLine() }
                    .accessibilityAction { environment.developerSection.tapVersionLine() }
                    .accessibilityIdentifier("diagnostics.version")
            }
        }
    }

    private static var versionLine: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = info?["CFBundleVersion"] as? String ?? "Unknown"
        return SettingsText.versionLine(version: version, build: build)
    }

    /// Everything only a developer uses, after the 8 taps.
    @ViewBuilder
    private func developerSections(environment: AppEnvironment) -> some View {
        @Bindable var environment = environment
        Section {
            // Moved from Settings (task b110). Look at the Demo Room stays on the needs-LiDAR screen.
            Button(SettingsText.loadDemoButton, systemImage: "tray.and.arrow.down") {
                Task { await loadDemo() }
            }
            .disabled(isLoadingDemo)
            .accessibilityIdentifier("settings.loadDemoButton")
            // Task 66: the reasons left the user's screens; the researchers read them here.
            NavigationLink(HVACCandidateReasonsText.title) { CandidateReasonsView() }
                .accessibilityIdentifier("diagnostics.candidateReasons")
            // Task 33.
            NavigationLink {
                HVACAnswersView()
            } label: {
                Label(HVACAnswerText.settingsTitle, systemImage: "person.fill.checkmark")
            }
            .accessibilityIdentifier("settings.hvacAnswersLink")
        } header: {
            Text(DiagnosticsText.developerSection)
                .accessibilityIdentifier("diagnostics.developerSection")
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
        // Task 131: the last lines the scorer reads, as facts.
        Section(TestWalkText.lastScoresSection) {
            ForEach(lastScores, id: \.label) { row in
                LabeledContent(row.label) {
                    Text(row.value)
                        .font(.footnote.monospaced())
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("diagnostics.lastScore.\(row.label)")
            }
        }
        #if DEBUG
        // Task 131 (B1 of the AR testing plan): the fixed walk of the CO2 sensor's camera screen.
        Section {
            Toggle(TestWalkText.switchTitle, isOn: $testWalkIsOn)
                .accessibilityIdentifier("diagnostics.testWalk")
        } header: {
            Text(TestWalkText.switchSection)
        } footer: {
            Text(TestWalkText.switchFooter)
        }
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
        // Task 22.
        Section("Placement") {
            NavigationLink(PlacementSuggestionTestView.title) { PlacementSuggestionTestView() }
                .accessibilityIdentifier("diagnostics.placementTestLink")
        }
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
        // Task 37 (ruling 2): off by default, the scan screen stays as RoomPlan draws it.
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

    /// Read away from the main thread: the recorder's files can hold a few MB each.
    private static func readLastScores() async -> [RecorderLastLines.Row] {
        await Task.detached(priority: .utility) {
            let walk = hasTestWalk
            guard let directory = try? FlightRecorder.defaultDirectory() else { return RecorderLastLines.rows([:], testWalk: walk) }
            let found = RecorderLastLines.lastMessages(inRecorderDirectory: directory, prefixes: RecorderLastLines.prefixes(testWalk: walk))
            return RecorderLastLines.rows(found, testWalk: walk)
        }.value
    }

    private func loadDemo() async {
        isLoadingDemo = true
        defer { isLoadingDemo = false }
        do {
            try await DemoSeeder.seed(into: environment.projectStore)
            alert = (SettingsText.demoAddedTitle, SettingsText.demoAddedMessage)
        } catch {
            alert = (AlertTitles.demoNotAdded, error.localizedDescription)
        }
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
