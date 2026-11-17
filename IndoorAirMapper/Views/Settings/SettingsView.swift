import SwiftUI
import UIKit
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
                // Task 78: the notes of every build, visible without scrolling. Task b80 (item 18): an icon, as
                // its two neighbours have.
                NavigationLink {
                    ReleaseNotesView()
                } label: {
                    LabeledContent {
                        Text(SettingsText.releaseNotesValue(newestBuild: ReleaseNotesFile.load()?.newest?.build))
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
                // Task b102: the lab's vocabulary the app's words follow, as a fact: a white label and value
                // row, no button.
                if let terms = OntologyTermsResource.terms {
                    LabeledContent {
                        Text(terms.screenValue)
                    } label: {
                        Label(SettingsText.vocabularyRow, systemImage: "character.book.closed")
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings.vocabulary")
                }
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
                SyncStatusLine(status: sync.status, lastSentAt: sync.isSetUp ? sync.lastSentAt : nil, showsLastSent: sync.isSetUp)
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
            // Task b98 (privacy review N7): the ID everything from this iPad is filed under at the lab, the same value
            // sync sends. A white label and value row (a fact, so no button of its own) and a Copy button, so a person
            // can send it with a request to delete what this iPad sent. Shown whenever the Sync section is.
            Section {
                LabeledContent(DeviceIDText.rowLabel) {
                    Text(sync.deviceID)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("settings.deviceID")
                Button(DeviceIDText.copyButton, systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = sync.deviceID
                }
                .accessibilityIdentifier("settings.deviceIDCopy")
            } footer: {
                Text(DeviceIDText.footer)
                    .accessibilityIdentifier("settings.deviceIDFooter")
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
            alert = (SettingsText.demoAddedTitle, SettingsText.demoAddedMessage)
            await loadPictureCounts()
        } catch {
            alert = (AlertTitles.demoNotAdded, error.localizedDescription)
        }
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
