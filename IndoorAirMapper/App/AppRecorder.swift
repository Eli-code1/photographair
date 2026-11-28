import IndoorAirMapperCore
import UIKit

/// Starts the flight recorder of this launch and writes what the app runs on.
/// The files are in "Diagnostics" in the app's Application Support directory.
enum AppRecorder {
    /// Task 127: the build a log is tied to (`CO2GuideVisitMeasures.buildNumber`): the archive's own number, or the
    /// newest release notes entry's for a dev copy.
    @MainActor static let buildNumber: Int? = CO2GuideVisitMeasures.buildNumber(
        bundleBuild: Bundle.main.infoDictionary?["CFBundleVersion"] as? String, newestNotesBuild: ReleaseNotesFile.load()?.newest?.build)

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
        // Task 127: the build the scorer ties a log to (a dev copy says 1, so the newest release notes entry's), then
        // the bundle's own number.
        AppLog.record("app", "launch version=\(version) build=\(buildNumber.map(String.init) ?? build) bundleBuild=\(build) device=\(machine) os=\(UIDevice.current.systemVersion)")
        // Launch arguments are fixed words of the app (self test modes), never user text.
        let own = arguments.dropFirst().filter { $0.hasPrefix("-") }
        if !own.isEmpty {
            AppLog.record("app", "launch arguments \(own.joined(separator: " "))")
        }
    }
}
