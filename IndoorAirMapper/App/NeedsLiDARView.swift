import SwiftUI
import IndoorAirMapperCore

/// What a device without the LiDAR scanner opens to (build 84): the app is for LiDAR devices only
/// (`LiDARGate`, `AppMessage.deviceNeedsLiDAR`). Task b100: one button, Look at the Demo Room, adds the demo
/// project the way Settings' Load Demo does (`DemoSeeder`) and opens it, so a person (or an App Store reviewer)
/// on any device can see the app's screens. From there the app is the ordinary one (its back button leads to
/// the project list); scanning still needs LiDAR.
struct NeedsLiDARView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(AppRouter.self) private var router
    /// Round 2 of the blind review: remembered, so the next launch opens to the projects (`LiDARGate.showsNeedsLiDAR`).
    @State private var showsDemo = NeedsLiDARView.demoWasOpened

    /// A UI test's temporary store keeps nothing between launches, so neither does this choice.
    private static var remembers: Bool {
        #if DEBUG
        return !ProcessInfo.processInfo.arguments.contains(HVACCandidateDebugStore.temporaryStoreArgument)
        #else
        return true
        #endif
    }

    private static var demoWasOpened: Bool {
        remembers && UserDefaults.standard.bool(forKey: LiDARGate.demoOpenedKey)
    }
    @State private var isOpening = false
    /// The demo couldn't be opened; a calm line under the button says so (`AppMessage.deviceNeedsLiDARDemoNotOpened`).
    @State private var demoFailed = false

    var body: some View {
        if showsDemo {
            RootView(seedsDemoProject: false)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 16) {
            Image(systemName: LiDARGate.symbol(isPhone: UIDevice.current.userInterfaceIdiom == .phone))
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(LiDARGate.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("needsLiDAR.title")
            Text(LiDARGate.line)
                .font(.body)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .accessibilityIdentifier("needsLiDAR.line")
            Button(LiDARGate.demoButton) {
                Task { await openDemo() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isOpening)
            .padding(.top, 8)
            .accessibilityIdentifier("needsLiDAR.demoButton")
            if demoFailed {
                Text(LiDARGate.demoNotOpened)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                    .accessibilityIdentifier("needsLiDAR.demoNotOpened")
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("needsLiDAR.screen")
    }

    private func openDemo() async {
        isOpening = true
        demoFailed = false
        defer { isOpening = false }
        do {
            let store = environment.projectStore
            try await DemoSeeder.seed(into: store)
            // Audit GEOM-4: the demo by its fixed id, whatever its name.
            let demo = try await store.loadProject(id: DemoClassroom.projectID)
            router.path = [.project(demo.id)]
            if Self.remembers { UserDefaults.standard.set(true, forKey: LiDARGate.demoOpenedKey) }
            showsDemo = !LiDARGate.showsNeedsLiDAR(.needsLiDAR, demoWasOpened: true)
        } catch {
            AppLog.app.error("Demo project could not be opened: \(error.localizedDescription, privacy: .public)")
            demoFailed = true
        }
    }
}
