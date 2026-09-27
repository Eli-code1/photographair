import IndoorAirMapperCore
import UIKit

/// Starts the flight recorder of this launch and writes what the app runs on.
/// The files are in "Diagnostics" in the app's Application Support directory.
enum AppRecorder {
    @MainActor
    static func startForThisLaunch(arguments: [String]) {
        guard let directory = try? FlightRecorder.defaultDirectory() else { return }
        FlightRecorder.shared.start(in: directory)
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        AppLog.record("app", "launch version=\(version) build=\(build) device=\(machine) os=\(UIDevice.current.systemVersion)")
        // Launch arguments are fixed words of the app (self test modes), never user text.
        let own = arguments.dropFirst().filter { $0.hasPrefix("-") }
        if !own.isEmpty {
            AppLog.record("app", "launch arguments \(own.joined(separator: " "))")
        }
    }
}
