import Foundation

/// Task 69: one entry of the release notes, one per build. Read from
/// IndoorAirMapper/Resources/ReleaseNotes.json; the controller adds an entry per build.
public struct ReleaseNoteEntry: Codable, Equatable, Sendable {
    public let build: Int
    /// ISO, year-month-day.
    public let date: String
    public let title: String
    public let lines: [String]

    private static let months = ["January", "February", "March", "April", "May", "June", "July",
                                 "August", "September", "October", "November", "December"]

    /// Year, month and day of `date`, or nil when it is not a real ISO date.
    public var dateComponents: (year: Int, month: Int, day: Int)? {
        let parts = date.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let y = parts[0], let m = parts[1], let d = parts[2],
              (1...12).contains(m), (1...31).contains(d), y > 1999 else { return nil }
        return (y, m, d)
    }

    /// "Build 59, 11 October 2026: Title", the same wherever the language of the device is.
    public var header: String {
        guard let c = dateComponents else { return "Build \(build): \(title)" }
        return "Build \(build), \(c.day) \(Self.months[c.month - 1]) \(c.year): \(title)"
    }
}

/// All entries, newest build first.
public struct ReleaseNotes: Sendable {
    public let entries: [ReleaseNoteEntry]

    public struct Invalid: Error, Sendable {}

    public init(data: Data) throws {
        let all = try JSONDecoder().decode([ReleaseNoteEntry].self, from: data)
        guard all.allSatisfy({ $0.dateComponents != nil }) else { throw Invalid() }
        entries = all.sorted { $0.build > $1.build }
    }

    public var newest: ReleaseNoteEntry? { entries.first }

    public func entry(forBuild build: Int) -> ReleaseNoteEntry? {
        entries.first { $0.build == build }
    }

    /// "New in build N: <title>. See Release Notes." Nil when the build has no entry.
    public func newInBuildLine(forBuild build: Int) -> String? {
        guard let entry = entry(forBuild: build) else { return nil }
        return ReleaseNotesText.newInBuild(build: build, title: entry.title)
    }
}

public enum ReleaseNotesText {
    public static let title = "Release Notes"
    public static func newInBuild(build: Int, title: String) -> String {
        "New in build \(build): \(title). See Release Notes."
    }
}

/// When the projects screen shows its one line about the build. The last seen build is kept in
/// the user defaults.
public enum ReleaseNotesRule {
    public static let defaultsKey = "releaseNotes.lastSeenBuild"

    /// A first install (nothing seen yet) and the same or an older build show no line.
    public static func showsNewInBuild(lastSeen: Int?, current: Int) -> Bool {
        guard let lastSeen else { return false }
        return current > lastSeen
    }

    public static func lastSeenBuild(in defaults: UserDefaults) -> Int? {
        defaults.object(forKey: defaultsKey) as? Int
    }

    public static func recordSeen(build: Int, in defaults: UserDefaults) {
        defaults.set(build, forKey: defaultsKey)
    }
}
