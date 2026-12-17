import SwiftUI
import UIKit
import IndoorAirMapperCore

/// Design batch E (review D, rank 12): short sections, About (with the version and the Release notes row, task 78), Sync (task 81), Vent types,
/// and Research pictures, and the Diagnostics row at the bottom. The feature switches, System Status and the learned answers are in
/// Diagnostics; since task b110 the iPad ID too, and Load Demo Project is in its Developer section.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var pictureCounts: [PictureCountRow] = []
    @State private var sharingPictures = false
    @State private var showingTutorial = false

    var body: some View {
        @Bindable var environment = environment
        @Bindable var sync = environment.syncEngine
        Form {
            Section {
                // Task 78: the notes of every build, visible without scrolling. Task b80 (item 18): an icon, as
                // its two neighbours have.
                NavigationLink {
                    ReleaseNotesView()
                } label: {
                    LabeledContent {
                        let newest = ReleaseNotesFile.load()?.newest
                        Text(SettingsText.releaseNotesValue(newestBuild: newest?.build, version: newest?.version))
                    } label: {
                        Label(SettingsText.releaseNotesRow, systemImage: "sparkles")
                    }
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
                // The owner, 2026-11-18: the lab's vocabulary is internal, so its row moved to Diagnostics.
            } header: {
                Text(SettingsText.title(of: .about))
            } footer: {
                // Task b80 (the owner, 2026-11-02): the version is a fact, so one grey line in the footer,
                // not a label and value that looked like a row without its box.
                VStack(alignment: .leading, spacing: 8) {
                    Text(sync.consentAllowsSending && sync.isSetUp ? SettingsText.privacyFooter : SettingsText.privacyFooterNotSending)
                        .accessibilityIdentifier("settings.privacyText")
                    Text(Self.versionLine)
                        .accessibilityIdentifier("settings.version")
                }
            }

            // Task 81: what the iPad sends to the lab, under About. The owner, 2026-10-27: the status
            // isn't an option, so it sits on the screen's background with its mark, outside the white
            // rows; only the two switches are rows. It sends by itself, so there's no Sync now.
            Section {
                // Task b80 (item 5): the one status line, on the same left edge as every other line.
                // Task b114: never "Everything sent" while pictures wait for a check; the line says how many wait. The
                // check itself is on the project and room screens, where the person works.
                SyncStatusLine(status: sync.status.showing(picturesWaiting: environment.picturesWaiting.total(sendsToLab: sync.sendsToLab)), lastSentAt: sync.isSetUp ? sync.lastSentAt : nil, showsLastSent: sync.isSetUp)
                    .plainLine()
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
                    #if DEBUG
                    // Task b85a: UI tests read what the lab's stub was sent.
                    if ProcessInfo.processInfo.arguments.contains(SyncUITestStub.showsSendsArgument) {
                        Text(SyncUITestStub.summary)
                            .font(.caption2)
                            .accessibilityIdentifier("settings.syncStubSends")
                        // Task 99 (audit TEST-6): every request by method, and the rows by list.
                        Text(SyncUITestStub.requestsSummary)
                            .font(.caption2)
                            .accessibilityIdentifier("settings.syncStubRequests")
                        Text(SyncUITestStub.listsSummary)
                            .font(.caption2)
                            .accessibilityIdentifier("settings.syncStubLists")
                    }
                    #endif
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
            // Task b110 (the owner, 2026-11-18): the iPad ID row and its Copy button moved to Diagnostics.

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
                // Facts, not options: under the white rows. Task b110 (the owner, 2026-11-18): one line says the share is a
                // file you send yourself, apart from the upload to the lab, and "Projects" over the counts says a project's name is a project.
                VStack(alignment: .leading, spacing: 8) {
                    Text(PicturesForResearch.rowLine)
                        .accessibilityIdentifier("settings.sharePicturesLine")
                    if !pictureCounts.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PicturesForResearch.projectsHeader)
                                .fontWeight(.semibold)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("settings.picturesProjectsHeader")
                            ForEach(pictureCounts) { row in
                                Text("\(row.name): \(row.counts)")
                                    .accessibilityIdentifier("settings.pictures.\(row.name)")
                            }
                        }
                    }
                }
            }

            Section {
                Button {
                    showingTutorial = true
                } label: {
                    Label(FirstRunTutorialView.title, systemImage: "book")
                }
                .accessibilityIdentifier("settings.practiceTutorial")
            }

            // Task b110: Load Demo Project is in Diagnostics, Developer.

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
        .sheet(isPresented: $sharingPictures, onDismiss: { Task { await loadPictureCounts() } }) { SharePicturesView() }
        .sheet(isPresented: $showingTutorial) {
            FirstRunTutorialView { showingTutorial = false }
        }
        .task {
            await loadPictureCounts()
            await environment.picturesWaiting.refreshAll()
        }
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
}

/// One project's line in Research pictures.
private struct PictureCountRow: Identifiable, Sendable {
    let id: UUID
    let name: String
    let counts: String
}

/// The Sync status as a line with its mark, not a row: a green check when everything is sent. Task b80
/// (item 5): the app's one `StatusLine`, so it has the CO2 lines' look.
private struct SyncStatusLine: View {
    let status: SyncStatus
    let lastSentAt: Date?
    let showsLastSent: Bool

    var body: some View {
        StatusLine(mark: mark, headline: SyncText.statusLine(status),
                   detail: showsLastSent ? SyncText.detailLine(for: status, lastSentAt: lastSentAt) : nil,
                   identifier: "settings.syncStatus", detailIdentifier: "settings.syncLastSent")
    }

    private var mark: StatusLine.Mark {
        switch SyncText.look(of: status) {
        case .done: return .symbol("checkmark.circle.fill", .green)
        // Task b80 (item 19): grey like waiting and paused; blue meant a link, in a teal app.
        case .sending: return .symbol("arrow.up.circle.fill", .secondary)
        case .waiting: return .symbol("clock", .secondary)
        case .paused: return .symbol("pause.circle", .secondary)
        case .refused: return .symbol("exclamationmark.circle", .orange)
        case .off: return .symbol("minus.circle", .secondary)
        }
    }
}
