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

    /// Task b100 (N8, N12): Apple's and SAF Tehnika's marks are never plural or a noun for the thing, and the
    /// CAiMIRA line doesn't read as CERN's own model unchanged.
    func testTheShippedFileUsesTheMarksAsTheOwnersAsk() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        for bad in ["iPads and iPhones", "iPhones", "iPhone Pro scans", "other iPhones", "an Aranet ", "choose an Aranet", "The airborne risk model from CERN (CAiMIRA)"] {
            XCTAssertFalse(text.lowercased().contains(bad.lowercased()), bad)
        }
    }

    /// App Review (2026-11-16): the app carries only notes for builds people can install, so the Release Notes page
    /// says nothing about test builds. The history of builds 46 to 103 is kept in docs/release-history.json
    /// (task 139: the store version, 1.0, starts the public notes at build 104).
    func testTheShippedNotesHaveNoTestBuildTalk() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")
        let notes = try ReleaseNotes(data: Data(contentsOf: url))
        XCTAssertTrue(notes.entries.allSatisfy { $0.build >= 104 }, "only builds from the store version on")
        let text = try String(contentsOf: url, encoding: .utf8).lowercased()
        for bad in ["testflight", "tester", "development build", "never installed", "a draft", "later build", "debug", "simulator"] {
            XCTAssertFalse(text.contains(bad), bad)
        }
    }

    /// Task 139: an entry may carry the version people see in the App Store ("1.0"); older entries have none.
    func testAnEntryMayCarryItsVersion() throws {
        let json = """
        [
         {"build": 104, "date": "2026-11-28", "version": "1.0", "title": "A", "lines": ["a"]},
         {"build": 103, "date": "2026-11-27", "title": "B", "lines": ["b"]}
        ]
        """
        let notes = try ReleaseNotes(data: Data(json.utf8))
        XCTAssertEqual(notes.entry(forBuild: 104)?.version, "1.0")
        XCTAssertNil(notes.entry(forBuild: 103)?.version)
        let again = try JSONDecoder().decode(ReleaseNoteEntry.self, from: JSONEncoder().encode(notes.entries[0]))
        XCTAssertEqual(again, notes.entries[0])
    }

    /// Task 139: the store version's entry, 1.0, is written for people who never used a test build. It says what the
    /// app does, with no build numbers and no talk of what changed. It carries the build it ships as, so a test copy (which
    /// says build 1) reports the newest entry's build in its logs (build 106 since 2026-12-01), and an update from build 103 shows its card.
    func testTheStoreVersionEntryIsForPublicUsers() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let notes = try ReleaseNotes(data: Data(contentsOf: root.appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")))
        let entry = try XCTUnwrap(notes.entry(forBuild: 106), "the store version is build 106")
        XCTAssertEqual(entry.version, "1.0")
        XCTAssertEqual(notes.entries.last?.build, 106, "nothing older ships")
        XCTAssertGreaterThanOrEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "1", newestNotesBuild: notes.newest?.build) ?? 0, 106)
        XCTAssertFalse(entry.highlights.isEmpty, "an update from build 103 shows a card")
        XCTAssertFalse(notes.highlights(after: 103, upTo: 106).isEmpty)
        XCTAssertTrue(notes.highlights(after: nil, upTo: 106).isEmpty, "a first install shows no card")
        let texts = [entry.title] + entry.lines + entry.highlights.flatMap { [$0.title, $0.text] }
        for text in texts {
            XCTAssertNil(text.range(of: #"\bbuild"#, options: [.regularExpression, .caseInsensitive]), text)
            XCTAssertNil(text.range(of: #"\b(house|home)\b"#, options: [.regularExpression, .caseInsensitive]), text)
            for bad in ["no longer", "any more", "anymore", "fewer", "earlier app", "old app", "this version", "update", "fix"] {
                XCTAssertFalse(text.lowercased().contains(bad), "\"\(bad)\" in: \(text)")
            }
            XCTAssertFalse(text.contains("!"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
            // Review 1 of task 139, M3: the owner writes US English.
            XCTAssertFalse(text.lowercased().contains("walk round"), text)
        }
        // M3: the page and the card don't say the same sentence twice.
        let highlightTexts = Set(entry.highlights.map(\.text))
        for line in entry.lines { XCTAssertFalse(highlightTexts.contains(line), line) }
    }

    /// 2026-12-14: a build number only goes up and a version never goes down (Scripts/release-numbers.sh checks the tags;
    /// this checks the notes and the history). A version is two or three whole numbers.
    func testVersionsNeverFallAsBuildsRise() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let shipped = try ReleaseNotes(data: Data(contentsOf: root.appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")))
        let history = try JSONDecoder().decode([ReleaseNoteEntry].self,
                                               from: Data(contentsOf: root.appendingPathComponent("docs/release-history.json")))
        let all = (shipped.entries + history).map { ($0.build, $0.version) }
        XCTAssertEqual(Self.versionProblems(all), [])
        XCTAssertEqual(Self.versionProblems([(103, "0.2.0"), (104, "1.0"), (105, "1.0"), (107, "1.0.1")]), [])
        XCTAssertEqual(Self.versionProblems([(104, "1.0"), (105, "0.9")]), ["build 105 is version 0.9, lower than 1.0"])
        XCTAssertEqual(Self.versionProblems([(104, "1.0"), (105, "1.0x")]), ["build 105 has the version 1.0x"])
        XCTAssertEqual(Self.versionProblems([(104, "1.0"), (104, "1.0")]), ["build 104 is listed twice"])
    }

    /// Task 139: the history keeps every build the app no longer carries, newest first, each once.
    func testTheHistoryKeepsTheTestBuilds() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("docs/release-history.json"))
        let all = try JSONDecoder().decode([ReleaseNoteEntry].self, from: data)
        let builds = all.map(\.build)
        XCTAssertEqual(builds, builds.sorted(by: >))
        XCTAssertEqual(Set(builds).count, builds.count)
        XCTAssertEqual(builds.first, 103)
        for build in 87...103 { XCTAssertTrue(builds.contains(build), "build \(build)") }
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
                for word in ["tracking", "coordinate", "relocaliz", "features"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                }
                // Audit APP-9: "frame" as a word, plural and before a stop too ("frame " let "frames" through).
                XCTAssertNil(text.range(of: #"\bframe"#, options: [.regularExpression, .caseInsensitive]), text)
            }
        }
        let builds = notes.entries.map(\.build)
        XCTAssertEqual(builds, builds.sorted(by: >))
        // Audit PRES-14: real dates, never later for an older build.
        let dates = notes.entries.map(\.date)
        XCTAssertEqual(dates, dates.sorted(by: >), "a newer build is never dated before an older one")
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
                let folder = root.appendingPathComponent("IndoorAirMapper/Resources/Assets.xcassets/WhatsNew/\(h.image).imageset")
                XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Contents.json").path), "picture \(h.image)")
                XCTAssertLessThanOrEqual(h.title.split(separator: " ").count, 6, h.title)
                XCTAssertLessThanOrEqual(h.text.count, 160, h.text)
                for text in [h.title, h.text] {
                    XCTAssertFalse(text.contains("\u{2014}"), text)
                    XCTAssertFalse(text.contains("\u{2013}"), text)
                    for word in ["tracking", "coordinate", "relocaliz", "features", "score", "detector"] {
                        XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                    }
                    XCTAssertNil(text.range(of: #"\bframe"#, options: [.regularExpression, .caseInsensitive]), text)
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
    private func fourBuilds() throws -> ReleaseNotes {
        func h(_ n: String) -> String { #"{"image": "i", "title": "\#(n)", "text": "x."}"# }
        let json = """
        [
         {"build": 79, "date": "2026-03-05", "title": "A", "lines": ["l"], "highlights": [\(h("a79"))]},
         {"build": 80, "date": "2026-03-06", "title": "B", "lines": ["l"], "highlights": [\(h("a80"))]},
         {"build": 81, "date": "2026-03-07", "title": "C", "lines": ["l"], "highlights": [\(h("a81")), \(h("b81"))]},
         {"build": 82, "date": "2026-03-08", "title": "D", "lines": ["l"]}
        ]
        """
        return try ReleaseNotes(data: Data(json.utf8))
    }

    func testTheHighlightsCoverEveryBuildSinceTheLastSeenNewestFirst() throws {
        let notes = try fourBuilds()
        XCTAssertEqual(notes.highlights(after: 79, upTo: 81).map(\.title), ["a81", "b81", "a80"])
        XCTAssertEqual(notes.highlights(after: 80, upTo: 81).map(\.title), ["a81", "b81"])
    }

    func testTheHighlightsAreTheNewestThreeAndSkipBuildsWithoutHighlights() throws {
        let notes = try fourBuilds()
        XCTAssertEqual(notes.highlights(after: 78, upTo: 82).map(\.title), ["a81", "b81", "a80"])
        XCTAssertEqual(notes.highlights(after: 78, upTo: 82, limit: 2).map(\.title), ["a81", "b81"])
    }

    func testNoHighlightsOnAFirstInstallOrTheSameOrAnOlderBuild() throws {
        let notes = try fourBuilds()
        XCTAssertTrue(notes.highlights(after: nil, upTo: 81).isEmpty)
        XCTAssertTrue(notes.highlights(after: 81, upTo: 81).isEmpty)
        XCTAssertTrue(notes.highlights(after: 82, upTo: 81).isEmpty)
    }

    /// Audit PRES-14: the date check took any day 1 to 31 in any month.
    func testADateThatIsNoRealDayIsRefused() throws {
        func entry(_ date: String) throws -> ReleaseNoteEntry {
            try JSONDecoder().decode(ReleaseNoteEntry.self, from: Data(#"{"build": 1, "date": "\#(date)", "title": "t", "lines": ["l"]}"#.utf8))
        }
        XCTAssertNil(try entry("2026-02-31").dateComponents)
        XCTAssertNil(try entry("2026-04-31").dateComponents)
        XCTAssertNotNil(try entry("2028-02-29").dateComponents)
        XCTAssertNotNil(try entry("2026-11-24").dateComponents)
    }
}

extension ReleaseNotesTests {
    /// What is wrong with a list of builds and their versions, by build: a build listed twice, a version that is not two
    /// or three whole numbers, or a version lower than an earlier build's. Entries without a version are skipped.
    static func versionProblems(_ builds: [(build: Int, version: String?)]) -> [String] {
        var problems: [String] = []
        var seen = Set<Int>()
        var highest: (parts: [Int], text: String)?
        for (build, version) in builds.sorted(by: { $0.build < $1.build }) {
            if !seen.insert(build).inserted { problems.append("build \(build) is listed twice"); continue }
            guard let version else { continue }
            let pieces = version.split(separator: ".", omittingEmptySubsequences: false)
            let parts = pieces.compactMap { Int($0) }
            guard (2...3).contains(pieces.count), parts.count == pieces.count,
                  pieces.allSatisfy({ $0.allSatisfy(\.isNumber) }) else {
                problems.append("build \(build) has the version \(version)"); continue
            }
            let padded = parts + Array(repeating: 0, count: 3 - parts.count)
            if let highest, padded.lexicographicallyPrecedes(highest.parts) {
                problems.append("build \(build) is version \(version), lower than \(highest.text)")
            } else {
                highest = (padded, version)
            }
        }
        return problems
    }
}
