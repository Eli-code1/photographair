import SwiftUI
import IndoorAirMapperCore

@main
struct IndoorAirMapperApp: App {
    @State private var environment = AppEnvironment.forLaunchArguments(ProcessInfo.processInfo.arguments)
    @State private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(environment)
                .environment(router)
        }
    }

    @ViewBuilder
    private var rootView: some View {
        let root = RootView(seedsDemoProject: ProcessInfo.processInfo.arguments.contains(LaunchArgument.seedDemoProject))
        #if DEBUG
        // Shows the device self test instead of the app when it was asked for (see DeviceSelfTest.swift),
        // or the annotation form harness for UI tests (see AnnotateFormHarness.swift).
        AnnotateFormHarnessGate { DeviceSelfTestGate { root } }
        #else
        root
        #endif
    }
}
