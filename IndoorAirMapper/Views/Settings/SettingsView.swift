import SwiftUI
import IndoorAirMapperCore

struct SettingsView: View {
    /// Spec §153, with the spec's line break joined into one sentence.
    static let privacyText = "Room scans remain on this iPad unless you choose to export or share them."

    @Environment(AppEnvironment.self) private var environment
    @State private var isLoadingDemo = false
    @State private var alert: (title: String, message: String)?

    var body: some View {
        @Bindable var environment = environment
        Form {
            Section("Privacy") {
                Label(Self.privacyText, systemImage: "lock.shield")
                    .accessibilityIdentifier("settings.privacyText")
            }

            Section("Status") {
                NavigationLink {
                    SystemStatusView()
                } label: {
                    Label("System Status", systemImage: "checklist")
                }
                .accessibilityIdentifier("settings.systemStatusLink")
            }

            Section {
                Toggle("Developer diagnostics", isOn: $environment.developerDiagnostics)
                    .accessibilityIdentifier("settings.developerDiagnosticsToggle")
                if isDiagnosticsReachable {
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("Diagnostics", systemImage: "wrench.and.screwdriver")
                    }
                    .accessibilityIdentifier("settings.diagnosticsLink")
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Turn this on to reach the diagnostics panel while testing in the field. It shows live AR, save, and export status, never photos or note text.")
            }

            Section {
                Toggle("Automatic HVAC detection", isOn: $environment.featureFlags.automaticHVACDetection)
                Toggle("Estimated Air Movement", isOn: $environment.featureFlags.qualitativeAirflow)
                Toggle("Air movement streamlines", isOn: $environment.featureFlags.airflowStreamlines)
                    .disabled(!environment.featureFlags.qualitativeAirflow)
                Toggle("Save HVAC training images", isOn: $environment.featureFlags.hvacTrainingDataCapture)
            } header: {
                Text("Features")
            } footer: {
                Text("Turn off a feature if it causes problems. The rest of the app keeps working. Training images are kept on this iPad.")
            }

            Section {
                Toggle(VentSuggestionText.settingsToggle, isOn: $environment.featureFlags.ventTypeSuggestion)
                    .accessibilityIdentifier("settings.ventTypeSuggestionToggle")
                // Task 33.
                NavigationLink {
                    HVACAnswersView()
                } label: {
                    Label(HVACAnswerText.settingsTitle, systemImage: "person.fill.checkmark")
                }
                .accessibilityIdentifier("settings.hvacAnswersLink")
            } header: {
                Text("Vent types")
            } footer: {
                Text(VentSuggestionText.settingsFooter)
                    .accessibilityIdentifier("settings.ventTypeSuggestionFooter")
            }

            Section {
                Button("Load Demo Project", systemImage: "tray.and.arrow.down") {
                    Task { await loadDemo() }
                }
                .disabled(isLoadingDemo)
                .accessibilityIdentifier("settings.loadDemoButton")
            } header: {
                Text("Demo")
            } footer: {
                Text("Adds a sample classroom project so you can try the app without scanning.")
            }

            Section("About") {
                LabeledContent("Version", value: Self.appVersion)
                // Task 52: the duties of Apple's model license.
                NavigationLink {
                    AcknowledgementsView()
                } label: {
                    Label(AcknowledgementsText.title, systemImage: "doc.text")
                }
                .accessibilityIdentifier("settings.acknowledgementsLink")
                // Task 69: what changed in each build.
                NavigationLink(value: AppRoute.releaseNotes) {
                    Label(ReleaseNotesText.title, systemImage: "list.bullet.rectangle")
                }
                .accessibilityIdentifier("settings.releaseNotesLink")
            }
        }
        .navigationTitle("Settings")
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alert?.message ?? "")
        }
    }

    /// DEBUG builds always reach Diagnostics; a Release build reaches it only once the researcher
    /// has switched "Developer diagnostics" on, for field debugging without a developer build (spec §91).
    private var isDiagnosticsReachable: Bool {
        #if DEBUG
        true
        #else
        environment.developerDiagnostics
        #endif
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = info?["CFBundleVersion"] as? String ?? "Unknown"
        return "\(version) (\(build))"
    }

    private func loadDemo() async {
        isLoadingDemo = true
        defer { isLoadingDemo = false }
        do {
            try await DemoSeeder.seed(into: environment.projectStore)
            alert = ("Demo Project Added", "Demo Classroom is now in your project list.")
        } catch {
            alert = ("Demo Project Not Added", error.localizedDescription)
        }
    }
}
