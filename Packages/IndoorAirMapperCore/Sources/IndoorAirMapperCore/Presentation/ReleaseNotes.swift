import Foundation

/// Task 70: one picture of the "What's new" dialog. `image` is the name in the asset catalog (folder WhatsNew).
public struct ReleaseNoteHighlight: Codable, Equatable, Sendable {
    public let image: String
    public let title: String
    public let text: String
}

/// Task 69: one entry of the release notes, one per build. Read from
/// IndoorAirMapper/Resources/ReleaseNotes.json; the controller adds an entry per build.
public struct ReleaseNoteEntry: Codable, Equatable, Sendable {
    public let build: Int
    /// ISO, year-month-day.
    public let date: String
    /// Task 139: the version people see in the App Store ("1.0"), from the store version on. Nil for the test builds,
    /// whose notes said "Build N".
    public let version: String?
    public let title: String
    public let lines: [String]
    /// Task 70: up to three pictures with a title and a text, shown in the "What's new" dialog.
    public let highlights: [ReleaseNoteHighlight]

    public init(build: Int, date: String, version: String? = nil, title: String, lines: [String], highlights: [ReleaseNoteHighlight] = []) {
        self.build = build; self.date = date; self.version = version; self.title = title; self.lines = lines; self.highlights = highlights
    }

    private enum CodingKeys: String, CodingKey { case build, date, version, title, lines, highlights }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        build = try c.decode(Int.self, forKey: .build)
        date = try c.decode(String.self, forKey: .date)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        title = try c.decode(String.self, forKey: .title)
        lines = try c.decode([String].self, forKey: .lines)
        highlights = try c.decodeIfPresent([ReleaseNoteHighlight].self, forKey: .highlights) ?? []
    }

    private static let months = ["January", "February", "March", "April", "May", "June", "July",
                                 "August", "September", "October", "November", "December"]

    /// Year, month and day of `date`, or nil when it is not a real ISO date.
    public var dateComponents: (year: Int, month: Int, day: Int)? {
        let parts = date.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let y = parts[0], let m = parts[1], let d = parts[2],
              (1...12).contains(m), (1...31).contains(d), y > 1999 else { return nil }
        // Audit PRES-14: a day the month has (31 February is none).
        let calendar = Calendar(identifier: .gregorian)
        guard let first = calendar.date(from: DateComponents(year: y, month: m, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first), days.contains(d) else { return nil }
        return (y, m, d)
    }

    /// "13 October 2026", or the plain `date` when it is not a real ISO date.
    public var longDate: String {
        guard let c = dateComponents else { return date }
        return "\(c.day) \(Self.months[c.month - 1]) \(c.year)"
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
        guard all.allSatisfy({ $0.dateComponents != nil && $0.highlights.count <= 3 }) else { throw Invalid() }
        entries = all.sorted { $0.build > $1.build }
    }

    public var newest: ReleaseNoteEntry? { entries.first }

    public func entry(forBuild build: Int) -> ReleaseNoteEntry? {
        entries.first { $0.build == build }
    }

    /// The highlights of a build; empty when the build has no entry or no highlights.
    public func highlights(forBuild build: Int) -> [ReleaseNoteHighlight] {
        entry(forBuild: build)?.highlights ?? []
    }

    /// Task b85: the highlights of every build newer than `lastSeen` up to `current`, newest build
    /// first, at most `limit`. A first install (nothing seen), the same build and an older build give none.
    public func highlights(after lastSeen: Int?, upTo current: Int, limit: Int = 3) -> [ReleaseNoteHighlight] {
        guard let lastSeen, current > lastSeen else { return [] }
        let rows = entries
            .filter { $0.build > lastSeen && $0.build <= current }
            .flatMap(\.highlights)
        return Array(rows.prefix(limit))
    }
}

/// The What's new card. Design E (review D, B4, L10) cut the Release Notes page and its link; task 78 brought the page
/// back as a row in Settings, About.
public enum ReleaseNotesText {
    public static let whatsNewTitle = "What's New in PhotographAir"
    public static let continueButton = "Continue"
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
        // A number written as text (a launch argument is text) reads too.
        let value = defaults.object(forKey: defaultsKey)
        return (value as? Int) ?? (value as? String).flatMap { Int($0) }
    }

    public static func recordSeen(build: Int, in defaults: UserDefaults) {
        defaults.set(build, forKey: defaultsKey)
    }
}
