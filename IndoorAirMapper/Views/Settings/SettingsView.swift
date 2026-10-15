import SwiftUI
import IndoorAirMapperCore

/// Design batch E (review D, rank 12): short sections, About (with the version and the Release notes row, task 78), Sync (task 81), Vent types,
/// Research pictures and Demo, and the Diagnostics row at the bottom. The feature switches, System Status and the
/// learned answers are in Diagnostics.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isLoadingDemo = false
    @State private var alert: (title: String, message: String)?
    @State private var pictureCounts: [PictureCountRow] = []
    @State private var sharingPictures = false

    var body: some View {
        @Bindable var environment = environment
        @Bindable var sync = environment.syncEngine
        Form {
            Section {
                LabeledContent(SettingsText.versionLabel, value: Self.versionLine)
                    .accessibilityIdentifier("settings.version")
                // Task 78: the notes of every build, visible without scrolling.
                NavigationLink {
                    ReleaseNotesView()
                } label: {
                    LabeledContent(SettingsText.releaseNotesRow, value: SettingsText.releaseNotesValue(newestBuild: ReleaseNotesFile.load()?.newest?.build))
                }
                .accessibilityIdentifier("settings.releaseNotesRow")
                // Task 52: the duties of Apple's model license.
                NavigationLink {
                    AcknowledgementsView()
                } label: {
                    Label(AcknowledgementsText.title, systemImage: "doc.text")
                }
                .accessibilityIdentifier("settings.acknowledgementsLink")
            } header: {
                Text(SettingsText.title(of: .about))
            } footer: {
                Text(SettingsText.privacyFooter)
                    .accessibilityIdentifier("settings.privacyText")
            }

            // Task 81: what the iPad sends to the lab, under About. Without a key only the status line.
            Section {
                Text(SyncText.statusLine(sync.status))
                    .accessibilityIdentifier("settings.syncStatus")
                if sync.isSetUp {
                    Button(SyncText.syncNowRow, systemImage: "arrow.up.circle") { sync.syncNow() }
                        .accessibilityIdentifier("settings.syncNow")
                    Toggle(SyncText.cellularSwitch, isOn: $sync.useCellular)
                        .accessibilityIdentifier("settings.syncUseCellular")
                    Toggle(SyncText.pauseSwitch, isOn: $sync.paused)
                        .accessibilityIdentifier("settings.syncPause")
                    LabeledContent(SyncText.lastSentLabel, value: SyncText.lastSentValue(sync.lastSentAt))
                        .accessibilityIdentifier("settings.syncLastSent")
                }
            } header: {
                Text(SettingsText.title(of: .sync))
            } footer: {
                Text(sync.isSetUp ? SyncText.footer : SyncText.notSetUpFooter)
                    .accessibilityIdentifier("settings.syncFooter")
            }

            Section {
                Toggle(VentSuggestionText.settingsToggle, isOn: $environment.featureFlags.ventTypeSuggestion)
                    .accessibilityIdentifier("settings.ventTypeSuggestionToggle")
            } header: {
                Text(SettingsText.title(of: .ventTypes))
            } footer: {
                Text(VentSuggestionText.settingsFooter)
                    .accessibilityIdentifier("settings.ventTypeSuggestionFooter")
            }

            // L12: everything about the pictures the testers send, in one place.
            Section(SettingsText.title(of: .researchPictures)) {
                Toggle(SettingsText.saveScanPicturesSwitch, isOn: $environment.featureFlags.datasetFrameCapture)
                    .accessibilityIdentifier("settings.datasetFrameCapture")
                Toggle(SettingsText.saveVentPicturesSwitch, isOn: $environment.featureFlags.hvacTrainingDataCapture)
                    .accessibilityIdentifier("settings.hvacTrainingDataCapture")
                ForEach(pictureCounts) { row in
                    LabeledContent(row.name, value: row.counts)
                        .accessibilityIdentifier("settings.pictures.\(row.name)")
                }
                Button(PicturesForResearch.rowTitle, systemImage: "square.and.arrow.up") { sharingPictures = true }
                    .accessibilityIdentifier("settings.sharePictures")
            }

            Section(SettingsText.title(of: .demo)) {
                Button(SettingsText.loadDemoButton, systemImage: "tray.and.arrow.down") {
                    Task { await loadDemo() }
                }
                .disabled(isLoadingDemo)
                .accessibilityIdentifier("settings.loadDemoButton")
            }

            // L3: always at the bottom, in every build; no switch hides it.
            Section {
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    Label(SettingsText.diagnosticsRow, systemImage: "wrench.and.screwdriver")
                }
                .accessibilityIdentifier("settings.diagnosticsLink")
            }
        }
        .navigationTitle("Settings")
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alert?.message ?? "")
        }
        .sheet(isPresented: $sharingPictures, onDismiss: { Task { await loadPictureCounts() } }) { SharePicturesView() }
        .task { await loadPictureCounts() }
    }

    private static var versionLine: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = info?["CFBundleVersion"] as? String ?? "Unknown"
        return SettingsText.versionLine(version: version, build: build)
    }

    /// The counts read the room folders, so they are read once here and not at every redraw.
    private func loadPictureCounts() async {
        let projects = await PicturesForResearch.projects(in: environment.projectStore)
        pictureCounts = await Task.detached {
            projects.map { PictureCountRow(id: $0.id, name: $0.name, counts: PicturesForResearch.countsLine(pictures: $0.pictureCount, answered: $0.answeredPictureCount)) }
        }.value
    }

    private func loadDemo() async {
        isLoadingDemo = true
        defer { isLoadingDemo = false }
        do {
            try await DemoSeeder.seed(into: environment.projectStore)
            alert = ("Demo Project Added", "Demo Classroom is now in your project list.")
            await loadPictureCounts()
        } catch {
            alert = ("Demo Project Not Added", error.localizedDescription)
        }
    }
}

/// One project's line in Research pictures.
private struct PictureCountRow: Identifiable, Sendable {
    let id: UUID
    let name: String
    let counts: String
}
