import SwiftUI
import IndoorAirMapperCore

struct SettingsView: View {
    /// Spec §153, with the spec's line break joined into one sentence.
    static let privacyText = "Room scans remain on this iPad unless you choose to export or share them."

    @Environment(AppEnvironment.self) private var environment
    @State private var isLoadingDemo = false
    @State private var alert: (title: String, message: String)?
    @State private var samplerInfo: SamplerInfoRequest?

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

            Section {
                ForEach([SamplerKind.aerosolSense, .apollo], id: \.self) { kind in
                    if let request = SamplerInfoRequest(kind: kind) {
                        Button(request.description.displayName, systemImage: "cube") { samplerInfo = request }
                            .accessibilityIdentifier("settings.sampler.\(kind.rawValue)")
                    }
                }
            } header: {
                Text("Samplers")
            } footer: {
                Text("See what each sampler looks like and where its air intake is.")
            }

            Section("About") {
                LabeledContent("Version", value: Self.appVersion)
            }
        }
        .navigationTitle("Settings")
        .sheet(item: $samplerInfo) { request in
            SamplerInfoView(description: request.description)
        }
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
