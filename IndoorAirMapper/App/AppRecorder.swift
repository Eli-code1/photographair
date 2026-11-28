import IndoorAirMapperCore
import UIKit

/// Starts the flight recorder of this launch and writes what the app runs on.
/// The files are in "Diagnostics" in the app's Application Support directory.
enum AppRecorder {
    /// Task 127: the build a log is tied to (`CO2GuideVisitMeasures.buildNumber`): the archive's own number, or the
    /// newest release notes entry's for a dev copy.
    @MainActor static let buildNumber: Int? = CO2GuideVisitMeasures.buildNumber(
        bundleBuild: Bundle.main.infoDictionary?["CFBundleVersion"] as? String, newestNotesBuild: ReleaseNotesFile.load()?.newest?.build)
    /// Review 1 of task 127, I4: a dev copy or the archive, for the visit line. Review 2 of task 131, m1: by the build's
    /// configuration, a Debug build is a dev copy whatever number it is stamped with.
    @MainActor static let copy: CO2GuideVisitMeasures.Copy = CO2GuideVisitMeasures.copy(isDebugBuild: isDebugBuild)

    private static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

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
        // Task 127, review 1 I3: `build=` stays the bundle's own (the lab's log rows read it, `SyncLogs.appBuild`);
        // `releaseBuild=` is the build a dev copy belongs to (the newest release notes entry), for the scorer.
        AppLog.record("app", "launch version=\(version) build=\(build) releaseBuild=\(buildNumber.map(String.init) ?? "none") device=\(machine) os=\(UIDevice.current.systemVersion)")
        // Launch arguments are fixed words of the app (self test modes), never user text.
        let own = arguments.dropFirst().filter { $0.hasPrefix("-") }
        if !own.isEmpty {
            AppLog.record("app", "launch arguments \(own.joined(separator: " "))")
        }
    }
}
