import XCTest
@testable import IndoorAirMapperCore

/// Task 69: the release notes, one entry per build, read from a resource file.
final class ReleaseNotesTests: XCTestCase {
    private let made = """
    [
     {"build": 2, "date": "2026-03-05", "title": "Second", "lines": ["b one", "b two"]},
     {"build": 7, "date": "2026-12-31", "title": "Seventh", "lines": ["c"]},
     {"build": 4, "date": "2026-07-01", "title": "Fourth", "lines": ["a"]}
    ]
    """

    func testEntriesAreSortedNewestFirst() throws {
        let notes = try ReleaseNotes(data: Data(made.utf8))
        XCTAssertEqual(notes.entries.map(\.build), [7, 4, 2])
        XCTAssertEqual(notes.entries[2].lines, ["b one", "b two"])
        XCTAssertEqual(notes.entry(forBuild: 4)?.title, "Fourth")
        XCTAssertNil(notes.entry(forBuild: 3))
        XCTAssertEqual(notes.newest?.build, 7)
    }

    func testTheHeaderNamesBuildAndDateInWords() throws {
        let notes = try ReleaseNotes(data: Data(made.utf8))
        XCTAssertEqual(notes.entries[0].header, "Build 7, 31 December 2026: Seventh")
        XCTAssertEqual(notes.entries[2].header, "Build 2, 5 March 2026: Second")
    }

    func testABadFileIsRefused() {
        XCTAssertThrowsError(try ReleaseNotes(data: Data("{}".utf8)))
        XCTAssertThrowsError(try ReleaseNotes(data: Data(#"[{"build": 1, "date": "soon", "title": "x", "lines": ["y"]}]"#.utf8)))
    }

    func testTheShippedFileIsWholeAndPlain() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")
        let notes = try ReleaseNotes(data: Data(contentsOf: url))
        XCTAssertFalse(notes.entries.isEmpty)
        // The newest entry is the newest build; the number itself changes at every build, so it is not pinned.
        XCTAssertGreaterThanOrEqual(notes.entries.first?.build ?? 0, 59)
        XCTAssertEqual(notes.entries.first?.build, notes.entries.map(\.build).max())
        for entry in notes.entries {
            XCTAssertGreaterThan(entry.build, 0)
            XCTAssertNotNil(entry.dateComponents, "date of build \(entry.build)")
            XCTAssertFalse(entry.title.isEmpty)
            XCTAssertFalse(entry.lines.isEmpty, "build \(entry.build)")
            for text in [entry.title, entry.header] + entry.lines {
                XCTAssertFalse(text.contains("\u{2014}"), text)
                XCTAssertFalse(text.contains("\u{2013}"), text)
                for word in ["tracking", "frame ", "coordinate", "relocaliz", "features"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                }
            }
        }
        let builds = notes.entries.map(\.build)
        XCTAssertEqual(builds, builds.sorted(by: >))
        XCTAssertEqual(Set(builds).count, builds.count, "builds strictly decreasing")
    }

    // The first-launch rule.
    func testNoLineOnAFirstInstall() {
        XCTAssertFalse(ReleaseNotesRule.showsNewInBuild(lastSeen: nil, current: 59))
    }

    func testNoLineForTheSameBuild() {
        XCTAssertFalse(ReleaseNotesRule.showsNewInBuild(lastSeen: 59, current: 59))
    }

    func testALineForANewerBuild() {
        XCTAssertTrue(ReleaseNotesRule.showsNewInBuild(lastSeen: 58, current: 59))
    }

    func testNoLineForAnOlderBuild() {
        XCTAssertFalse(ReleaseNotesRule.showsNewInBuild(lastSeen: 60, current: 59))
    }

    func testTheLineNamesBuildAndTitleAndIsPlain() throws {
        let notes = try ReleaseNotes(data: Data(made.utf8))
        XCTAssertEqual(notes.newInBuildLine(forBuild: 4), "New in build 4: Fourth. See Release Notes.")
        XCTAssertNil(notes.newInBuildLine(forBuild: 3), "no entry, no line")
        XCTAssertEqual(AppMessage.releaseNotesNewInBuild.kind, .information)
        XCTAssertEqual(AppMessage.releaseNotesNewInBuild.place, .firstScreen)
        XCTAssertEqual(AppMessage.settingsReleaseNotes.kind, .information)
        XCTAssertEqual(AppMessage.settingsReleaseNotes.place, .settings)
        XCTAssertEqual(ReleaseNotesText.title, "Release Notes")
    }

    func testTheLastSeenBuildIsKeptInTheDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "t69-\(UUID().uuidString)"))
        XCTAssertNil(ReleaseNotesRule.lastSeenBuild(in: defaults))
        ReleaseNotesRule.recordSeen(build: 59, in: defaults)
        XCTAssertEqual(ReleaseNotesRule.lastSeenBuild(in: defaults), 59)
    }
}
