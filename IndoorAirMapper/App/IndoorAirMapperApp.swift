import SwiftUI
import IndoorAirMapperCore

@main
struct IndoorAirMapperApp: App {
    @State private var environment = AppEnvironment.forLaunchArguments(ProcessInfo.processInfo.arguments)
    @State private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            RootView(seedsDemoProject: ProcessInfo.processInfo.arguments.contains(LaunchArgument.seedDemoProject))
                .environment(environment)
                .environment(router)
        }
    }
}
