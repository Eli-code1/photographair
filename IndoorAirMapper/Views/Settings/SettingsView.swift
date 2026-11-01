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
            // A fact, not an option: on the screen's background, above the white rows.
            Section {
                LabeledContent(SettingsText.versionLabel, value: Self.versionLine)
                    .accessibilityIdentifier("settings.version")
                    .plainLine()
            } header: {
                Text(SettingsText.title(of: .about))
            }
            Section {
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
                NavigationLink {
                    PrivacyPolicyView()
                } label: {
                    Label(ConsentText.policyRow, systemImage: "hand.raised")
                }
                .accessibilityIdentifier("settings.privacyPolicyLink")
            } footer: {
                Text(sync.consentAllowsSending && sync.isSetUp ? SettingsText.privacyFooter : SettingsText.privacyFooterNotSending)
                    .accessibilityIdentifier("settings.privacyText")
            }

            // Task 81: what the iPad sends to the lab, under About. The owner, 2026-10-27: the status
            // isn't an option, so it sits on the screen's background with its mark, outside the white
            // rows; only the two switches are rows. It sends by itself, so there's no Sync now.
            Section {
                SyncStatusLine(status: sync.status, lastSentAt: sync.isSetUp ? sync.lastSentAt : nil, showsLastSent: sync.isSetUp)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
            } header: {
                Text(SettingsText.title(of: .sync))
            } footer: {
                if !sync.isSetUp {
                    Text(SyncText.notSetUpFooter)
                        .accessibilityIdentifier("settings.syncFooter")
                }
            }
            if sync.isSetUp {
                Section {
                    Toggle(ConsentText.settingsSwitch, isOn: Binding(
                        get: { sync.consentAllowsSending },
                        set: { sync.answerConsent($0 ? .agreed : .declined) }
                    ))
                    .accessibilityIdentifier("settings.syncConsent")
                    if sync.consentAllowsSending {
                        Toggle(SyncText.cellularSwitch, isOn: $sync.useCellular)
                            .accessibilityIdentifier("settings.syncUseCellular")
                        Toggle(SyncText.pauseSwitch, isOn: $sync.paused)
                            .accessibilityIdentifier("settings.syncPause")
                    }
                } footer: {
                    Text(sync.consentAllowsSending ? SyncText.footer : ConsentText.settingsOffFooter)
                        .accessibilityIdentifier("settings.syncFooter")
                }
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
            Section {
                Toggle(SettingsText.saveScanPicturesSwitch, isOn: $environment.featureFlags.datasetFrameCapture)
                    .accessibilityIdentifier("settings.datasetFrameCapture")
                Toggle(SettingsText.saveVentPicturesSwitch, isOn: $environment.featureFlags.hvacTrainingDataCapture)
                    .accessibilityIdentifier("settings.hvacTrainingDataCapture")
                Button(PicturesForResearch.rowTitle, systemImage: "square.and.arrow.up") { sharingPictures = true }
                    .accessibilityIdentifier("settings.sharePictures")
            } header: {
                Text(SettingsText.title(of: .researchPictures))
            } footer: {
                // Facts, not options: under the white rows.
                if !pictureCounts.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(pictureCounts) { row in
                            Text("\(row.name): \(row.counts)")
                                .accessibilityIdentifier("settings.pictures.\(row.name)")
                        }
                    }
                }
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

/// The Sync status as a line with its mark, not a row: a green check when everything is sent.
private struct SyncStatusLine: View {
    let status: SyncStatus
    let lastSentAt: Date?
    let showsLastSent: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            mark
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(SyncText.statusLine(status))
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("settings.syncStatus")
                if showsLastSent {
                    Text(SyncText.lastSentLine(lastSentAt))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.syncLastSent")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var mark: some View {
        switch SyncText.look(of: status) {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .sending: Image(systemName: "arrow.up.circle.fill").foregroundStyle(.blue)
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .paused: Image(systemName: "pause.circle").foregroundStyle(.secondary)
        case .refused: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
        case .off: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }
}
