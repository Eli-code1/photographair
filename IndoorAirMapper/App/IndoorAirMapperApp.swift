import SwiftUI
import IndoorAirMapperCore

@main
struct IndoorAirMapperApp: App {
    @State private var environment = AppEnvironment.forLaunchArguments(ProcessInfo.processInfo.arguments)
    @State private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase
    /// Task 81: the system's wake when the background session finished sending.
    @UIApplicationDelegateAdaptor(SyncAppDelegate.self) private var syncDelegate

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(environment)
                .environment(router)
                .onAppear {
                    keepScreenAwake()
                    environment.syncEngine.start()
                }
                .preferredColorScheme(Self.uiTestColorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                keepScreenAwake()
                environment.syncEngine.appBecameActive()
            }
        }
    }

    /// The iPad stays awake for as long as the app is in front. Nobody touches the screen while
    /// walking around a room, and a screen lock interrupts the AR session, after which the
    /// position in the room has to be confirmed again. It applies to this app only: the iPad
    /// follows its own Auto-Lock setting again as soon as the app is left.
    private func keepScreenAwake() {
        UIApplication.shared.isIdleTimerDisabled = true
        AppLog.record("app", "screen stays awake while the app is in front")
    }

    @ViewBuilder
    private var rootView: some View {
        let root = RootView(seedsDemoProject: ProcessInfo.processInfo.arguments.contains(LaunchArgument.seedDemoProject))
        #if DEBUG
        // Shows the device self test instead of the app when it was asked for (see DeviceSelfTest.swift),
        // or the annotation form harness for UI tests (see AnnotateFormHarness.swift).
        // Task 58: or the outlines of the scan with their badges (see ScanOverlayHarness.swift).
        ScanCompleteHarnessGate { ScanOverlayHarnessGate { AnnotateFormHarnessGate { DeviceSelfTestGate { root } } } }
        #else
        root
        #endif
    }

    /// UI tests only: `-uiTestingDarkMode` opens the app in dark mode, for the contrast test.
    private static var uiTestColorScheme: ColorScheme? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestingDarkMode") { return .dark }
        #endif
        return nil
    }
}
