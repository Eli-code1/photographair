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

    func testTheDialogTextsAreFixedAndPlain() {
        XCTAssertEqual(AppMessage.releaseNotesWhatsNew.kind, .information)
        XCTAssertEqual(AppMessage.releaseNotesWhatsNew.place, .firstScreen)
        XCTAssertEqual(ReleaseNotesText.whatsNewTitle, "What's New in PhotographAir")
        XCTAssertEqual(ReleaseNotesText.whatsNewLead, "What's New in")
        XCTAssertEqual(ReleaseNotesText.whatsNewName, "PhotographAir")
        XCTAssertEqual(ReleaseNotesText.continueButton, "Continue")
    }

    // Task 70: highlights, a picture with a title and a text.
    func testHighlightsDecodeAndOldEntriesStillRead() throws {
        let json = """
        [
         {"build": 2, "date": "2026-03-05", "title": "Second", "lines": ["b"]},
         {"build": 3, "date": "2026-03-06", "title": "Third", "lines": ["c"],
          "highlights": [{"image": "whatsnew-a", "title": "A title", "text": "A text."},
                         {"image": "whatsnew-b", "title": "B title", "text": "B text."}]}
        ]
        """
        let notes = try ReleaseNotes(data: Data(json.utf8))
        XCTAssertEqual(notes.entry(forBuild: 2)?.highlights, [])
        let h = try XCTUnwrap(notes.entry(forBuild: 3)?.highlights)
        XCTAssertEqual(h.map(\.image), ["whatsnew-a", "whatsnew-b"])
        XCTAssertEqual(h[0].title, "A title")
        XCTAssertEqual(h[1].text, "B text.")
        XCTAssertEqual(notes.highlights(forBuild: 3).count, 2)
        XCTAssertTrue(notes.highlights(forBuild: 2).isEmpty)
        XCTAssertTrue(notes.highlights(forBuild: 9).isEmpty)
    }

    func testMoreThanThreeHighlightsAreRefused() {
        let one = #"{"image": "i", "title": "t", "text": "x."}"#
        let json = #"[{"build": 1, "date": "2026-03-05", "title": "T", "lines": ["l"], "highlights": [\#(one),\#(one),\#(one),\#(one)]}]"#
        XCTAssertThrowsError(try ReleaseNotes(data: Data(json.utf8)))
    }

    func testTheShippedHighlightsAreShortPlainAndHavePictures() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let notes = try ReleaseNotes(data: Data(contentsOf: root.appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")))
        let newest = try XCTUnwrap(notes.newest)
        XCTAssertFalse(newest.highlights.isEmpty, "the newest build carries highlights")
        for entry in notes.entries {
            XCTAssertLessThanOrEqual(entry.highlights.count, 3)
            for h in entry.highlights {
                if let symbol = h.symbol { XCTAssertFalse(symbol.isEmpty, "symbol of \(h.title)") }
                XCTAssertFalse(h.symbolName.isEmpty)
                let folder = root.appendingPathComponent("IndoorAirMapper/Resources/Assets.xcassets/WhatsNew/\(h.image ?? "").imageset")
                XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Contents.json").path), "picture \(h.image ?? "none")")
                XCTAssertLessThanOrEqual(h.title.split(separator: " ").count, 6, h.title)
                XCTAssertLessThanOrEqual(h.text.count, 160, h.text)
                for text in [h.title, h.text] {
                    XCTAssertFalse(text.contains("\u{2014}"), text)
                    XCTAssertFalse(text.contains("\u{2013}"), text)
                    for word in ["tracking", "frame ", "coordinate", "relocaliz", "features", "score", "detector"] {
                        XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                    }
                }
            }
        }
    }

    func testTheLastSeenBuildIsKeptInTheDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "t69-\(UUID().uuidString)"))
        XCTAssertNil(ReleaseNotesRule.lastSeenBuild(in: defaults))
        ReleaseNotesRule.recordSeen(build: 59, in: defaults)
        XCTAssertEqual(ReleaseNotesRule.lastSeenBuild(in: defaults), 59)
    }

    func testALastSeenBuildWrittenAsTextReads() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "t70-\(UUID().uuidString)"))
        defaults.set("60", forKey: ReleaseNotesRule.defaultsKey)
        XCTAssertEqual(ReleaseNotesRule.lastSeenBuild(in: defaults), 60)
        XCTAssertTrue(ReleaseNotesRule.showsNewInBuild(lastSeen: ReleaseNotesRule.lastSeenBuild(in: defaults), current: 61))
    }

    // Task b85: the rows of the card cover every build since the last one seen.
    private func twoBuilds() throws -> ReleaseNotes {
        func h(_ n: String) -> String { #"{"title": "\#(n)", "text": "x."}"# }
        let json = """
        [
         {"build": 79, "date": "2026-03-05", "title": "A", "lines": ["l"], "highlights": [\(h("a79"))]},
         {"build": 80, "date": "2026-03-06", "title": "B", "lines": ["l"], "highlights": [\(h("a80")), \(h("b80"))]},
         {"build": 81, "date": "2026-03-07", "title": "C", "lines": ["l"], "highlights": [\(h("a81")), \(h("b81"))]},
         {"build": 82, "date": "2026-03-08", "title": "D", "lines": ["l"]}
        ]
        """
        return try ReleaseNotes(data: Data(json.utf8))
    }

    func testTheRowsCoverEveryBuildSinceTheLastSeenNewestFirst() throws {
        let notes = try twoBuilds()
        XCTAssertEqual(notes.highlights(after: 79, upTo: 81).map(\.title), ["a81", "b81", "a80", "b80"])
        XCTAssertEqual(notes.highlights(after: 80, upTo: 81).map(\.title), ["a81", "b81"])
    }

    func testTheRowsAreTheNewestFourAndSkipBuildsWithoutHighlights() throws {
        let notes = try twoBuilds()
        XCTAssertEqual(notes.highlights(after: 78, upTo: 82).map(\.title), ["a81", "b81", "a80", "b80"])
        XCTAssertEqual(notes.highlights(after: 78, upTo: 82, limit: 2).map(\.title), ["a81", "b81"])
    }

    func testNoRowsOnAFirstInstallOrTheSameOrAnOlderBuild() throws {
        let notes = try twoBuilds()
        XCTAssertTrue(notes.highlights(after: nil, upTo: 81).isEmpty)
        XCTAssertTrue(notes.highlights(after: 81, upTo: 81).isEmpty)
        XCTAssertTrue(notes.highlights(after: 82, upTo: 81).isEmpty)
    }

    func testABuildNewerThanTheNotesShowsWhatIsSinceTheLastSeen() throws {
        let notes = try twoBuilds()
        XCTAssertEqual(notes.highlights(after: 80, upTo: 90).map(\.title), ["a81", "b81"])
    }

    func testASymbolIsOptionalAndSparklesWhenMissing() throws {
        let json = #"[{"build": 1, "date": "2026-03-05", "title": "T", "lines": ["l"], "highlights": [{"title": "t", "text": "x."}, {"symbol": "iphone", "image": "i", "title": "u", "text": "y."}]}]"#
        let h = try XCTUnwrap(ReleaseNotes(data: Data(json.utf8)).entry(forBuild: 1)?.highlights)
        XCTAssertNil(h[0].image)
        XCTAssertEqual(h[0].symbolName, "sparkles")
        XCTAssertEqual(h[1].symbolName, "iphone")
    }
}
