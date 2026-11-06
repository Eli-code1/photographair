import Foundation

/// Task 70: one row of the "What's New" card. Task b85: the card shows `symbol` (an SF Symbol name,
/// `sparkles` when missing) and no picture; `image` (a name in the asset catalog, folder WhatsNew) stays
/// in the file but is no longer shown.
public struct ReleaseNoteHighlight: Codable, Equatable, Sendable {
    public let image: String?
    public let symbol: String?
    public let title: String
    public let text: String

    public static let defaultSymbol = "sparkles"

    public var symbolName: String { symbol.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultSymbol }

    public init(image: String? = nil, symbol: String? = nil, title: String, text: String) {
        self.image = image; self.symbol = symbol; self.title = title; self.text = text
    }
}

/// Task 69: one entry of the release notes, one per build. Read from
/// IndoorAirMapper/Resources/ReleaseNotes.json; the controller adds an entry per build.
public struct ReleaseNoteEntry: Codable, Equatable, Sendable {
    public let build: Int
    /// ISO, year-month-day.
    public let date: String
    public let title: String
    public let lines: [String]
    /// Task 70: up to three pictures with a title and a text, shown in the "What's new" dialog.
    public let highlights: [ReleaseNoteHighlight]

    public init(build: Int, date: String, title: String, lines: [String], highlights: [ReleaseNoteHighlight] = []) {
        self.build = build; self.date = date; self.title = title; self.lines = lines; self.highlights = highlights
    }

    private enum CodingKeys: String, CodingKey { case build, date, title, lines, highlights }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        build = try c.decode(Int.self, forKey: .build)
        date = try c.decode(String.self, forKey: .date)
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

    /// Task b85: the rows of the What's New card, the highlights of every build newer than `lastSeen`
    /// up to `current`, newest build first, at most `limit` rows. A first install (nothing seen),
    /// the same build and an older build give none.
    public func highlights(after lastSeen: Int?, upTo current: Int, limit: Int = 4) -> [ReleaseNoteHighlight] {
        guard let lastSeen, current > lastSeen else { return [] }
        let rows = entries
            .filter { $0.build > lastSeen && $0.build <= current }
            .flatMap(\.highlights)
        return Array(rows.prefix(limit))
    }
}

/// The What's New card. Design E (review D, B4, L10): the Release Notes page and its link are cut.
public enum ReleaseNotesText {
    /// The title is shown on two lines, the second in the accent color.
    public static let whatsNewLead = "What's New in"
    public static let whatsNewName = "PhotographAir"
    public static let whatsNewTitle = "\(whatsNewLead) \(whatsNewName)"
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
