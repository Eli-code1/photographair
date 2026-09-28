import XCTest
@testable import IndoorAirMapperCore

/// No text on a screen of the scan flow, the room session, or the position check uses a word
/// the owner ruled out, or an em dash or en dash.
///
/// The test finds the texts itself: it reads the source files that hold them and takes every
/// string literal. So a text that is added later is checked without anyone listing it. What
/// is not shown to the user is left out by the line it stands on (recordings, logs,
/// identifiers for UI tests, names of symbols).
final class UserTextWordsTests: XCTestCase {
    /// About how the iPad knows its place. "HVAC features" is another word and stays.
    static let forbiddenWords = ["tracking", "world frame", "coordinate frame", "relocaliz", "feature points", "features"]
    static let allowedPhrases = ["hvac features"]
    static let forbiddenCharacters: [Character] = ["\u{2014}", "\u{2013}"]

    /// Source files whose string literals are texts for the user.
    static let files = [
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/PositionSensingAdvice.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/ScanCaptureAdvice.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/ScanRules.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/SessionLifetimeRules.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/RoomResemblance.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/WorldFrameMonitor.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Models/DomainErrors.swift",
        "IndoorAirMapper/RoomScanning/ScanFlowModel.swift",
    ]
    /// Folders of which every Swift file is read.
    static let folders = ["IndoorAirMapper/Views/Scan"]

    /// A line with one of these holds no text for the user.
    static let marksOfOtherLines = [
        "AppLog.", "accessibilityIdentifier", "systemImage", "Image(systemName", "emit(", "CodingKey",
        "#Preview", "import ", "fatalError", "XCT",
    ]

    struct Finding: Equatable {
        var text: String
        var problem: String
    }

    // MARK: - The scanner

    /// The string literals of a source text that are texts for the user.
    static func userTexts(in source: String) -> [String] {
        var texts: [String] = []
        var belongsToOtherLine = false
        for line in source.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//") else { continue }
            // A text that goes on over several lines with "+" belongs to the line it began on.
            let continues = trimmed.hasPrefix("+ \"")
            if !continues {
                // The raw value of a case is a word for files, not for the screen.
                let isRawValue = trimmed.hasPrefix("case ") && trimmed.contains(" = \"")
                belongsToOtherLine = isRawValue || marksOfOtherLines.contains { trimmed.contains($0) }
            }
            guard !belongsToOtherLine else { continue }
            texts += literals(in: withoutComment(trimmed))
        }
        return texts
    }

    /// The part of a line before a comment that stands after the code.
    static func withoutComment(_ line: String) -> String {
        var isInsideText = false
        var previous: Character?
        var result = ""
        for character in line {
            if character == "\"", previous != "\\" {
                isInsideText.toggle()
            }
            if character == "/", previous == "/", !isInsideText {
                result.removeLast()
                return result
            }
            result.append(character)
            previous = character
        }
        return result
    }

    static func literals(in line: String) -> [String] {
        var found: [String] = []
        var current: String?
        var previous: Character?
        var depth = 0
        for character in line {
            if var text = current {
                if character == "(", previous == "\\" {
                    depth += 1
                } else if character == ")", depth > 0 {
                    depth -= 1
                } else if character == "\"", previous != "\\", depth == 0 {
                    found.append(text)
                    current = nil
                    previous = character
                    continue
                }
                text.append(character)
                current = text
            } else if character == "\"" {
                current = ""
            }
            previous = character
        }
        return found.filter { !$0.isEmpty }
    }

    static func problems(of text: String) -> [String] {
        var lowered = text.lowercased()
        for phrase in allowedPhrases {
            lowered = lowered.replacingOccurrences(of: phrase, with: "")
        }
        var found = forbiddenWords.filter { lowered.contains($0) }
        if text.contains(where: { forbiddenCharacters.contains($0) }) {
            found.append("a dash that is not allowed")
        }
        return found
    }

    // MARK: - The scanner finds what it should

    func testTheScannerFindsAForbiddenWord() {
        let source = """
            static let banner = "Tracking quality reduced."
            static let hint = "Move the iPad more slowly."
        """
        let texts = Self.userTexts(in: source)
        XCTAssertEqual(texts, ["Tracking quality reduced.", "Move the iPad more slowly."])
        XCTAssertEqual(Self.problems(of: texts[0]), ["tracking"])
        XCTAssertEqual(Self.problems(of: texts[1]), [])
    }

    func testTheScannerFindsADash() {
        XCTAssertEqual(Self.problems(of: "Scan again \u{2014} slowly."), ["a dash that is not allowed"])
        XCTAssertEqual(Self.problems(of: "Pages 3\u{2013}5"), ["a dash that is not allowed"])
        XCTAssertEqual(Self.problems(of: "A well-lit room"), [])
    }

    func testTheScannerFollowsATextOverSeveralLines() {
        let source = """
            static let message = "The iPad lost its place. "
                + "The coordinate frame is gone."
        """
        let texts = Self.userTexts(in: source)
        XCTAssertEqual(texts.count, 2)
        XCTAssertEqual(Self.problems(of: texts[1]), ["coordinate frame"])
    }

    func testRecordingsIdentifiersAndCommentsAreNotTextsForTheUser() {
        let source = """
            // "tracking" is a word for code.
            AppLog.record("ar", "tracking lost [condition=relocalizing]")
            AppLog.scan.info("Scan alignment: tracking was limited, "
                + "features were few")
            .accessibilityIdentifier("scan.trackingMessage")
            Text(message) // shows "tracking" never
        """
        XCTAssertEqual(Self.userTexts(in: source), [])
    }

    func testATextBehindACaseIsRead() {
        let source = """
            case .checkPosition: return "Check the tracking"
            case scanAlignment = "scan-alignment.json"
        """
        XCTAssertEqual(Self.userTexts(in: source), ["Check the tracking"])
    }

    func testHVACFeaturesIsAnotherWord() {
        XCTAssertEqual(Self.problems(of: "Searching for possible HVAC features..."), [])
        XCTAssertEqual(Self.problems(of: "Too few features in view."), ["features"])
    }

    func testTextInsideAnInsertedValueIsRead() {
        let texts = Self.literals(in: #"return "Keep scanning: \(seconds) s""#)
        XCTAssertEqual(texts, [#"Keep scanning: \(seconds) s"#])
    }

    // MARK: - The texts of the app

    private func repository() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        // Tests/IndoorAirMapperCoreTests/ in Packages/IndoorAirMapperCore/ in the repository.
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func sourceFiles() throws -> [URL] {
        let root = repository()
        var urls = Self.files.map { root.appendingPathComponent($0) }
        for folder in Self.folders {
            let directory = root.appendingPathComponent(folder)
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            urls += names.filter { $0.hasSuffix(".swift") }.sorted().map { directory.appendingPathComponent($0) }
        }
        return urls
    }

    func testEveryFileWithTextsIsThere() throws {
        guard FileManager.default.fileExists(atPath: repository().appendingPathComponent("IndoorAirMapper").path) else {
            throw XCTSkip("the app sources are not next to this package")
        }
        for url in try sourceFiles() {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) is gone: name its successor in this test")
        }
        XCTAssertGreaterThanOrEqual(try sourceFiles().count, Self.files.count + 5)
    }

    func testNoTextForTheUserHasAForbiddenWordOrDash() throws {
        guard FileManager.default.fileExists(atPath: repository().appendingPathComponent("IndoorAirMapper").path) else {
            throw XCTSkip("the app sources are not next to this package")
        }
        var checked = 0
        for url in try sourceFiles() {
            let source = try String(contentsOf: url, encoding: .utf8)
            for text in Self.userTexts(in: source) {
                checked += 1
                let problems = Self.problems(of: text)
                XCTAssertTrue(problems.isEmpty, "\(url.lastPathComponent): \(problems) in \"\(text)\"")
            }
        }
        // The texts named by review 4 as not covered are among them.
        XCTAssertGreaterThan(checked, 80)
    }

    func testTheTextsThatWereMissedBeforeAreFound() throws {
        guard FileManager.default.fileExists(atPath: repository().appendingPathComponent("IndoorAirMapper").path) else {
            throw XCTSkip("the app sources are not next to this package")
        }
        var all = Set<String>()
        for url in try sourceFiles() {
            all.formUnion(Self.userTexts(in: try String(contentsOf: url, encoding: .utf8)))
        }
        for fragment in ["Check Position", "This scan was checked with an older version. ", "Same room", "Another room: give it a name", "Scan Again replaces this scan.", "Room name", "The iPad has not found its place again. You can finish: the app checks the scan afterwards."] {
            XCTAssertTrue(all.contains(fragment), "not found: \(fragment)")
        }
    }

    func testTheTextsThatAreBuiltWhileTheAppRunsAreCheckedToo() {
        // Texts with numbers in them, as they come out.
        var texts: [String?] = []
        for seconds in [1, 12] {
            texts.append(ScanCaptureAdvice.finishHint(for: [.tooShort(secondsLeft: seconds), .floorMissing, .secondWallDirectionMissing]))
        }
        for request in [WorldFrameTexts.Request.forTheFloor, .toLookAround] {
            texts.append(WorldFrameTexts.verifyingMessage(asking: request))
        }
        texts.append(RoomResemblance.question(originalName: "Porch"))
        texts.append(ScanRules.scanAgainNote(canCheckPosition: false))
        texts.append(ScanRules.failsTodaysCheckNote)
        let floor = ScanAlignmentResult(
            sampleCount: 20, agreeingCount: 3, ignoredSampleCount: 0, medianDistanceMeters: 0.2,
            verdict: .suspect, floorSampleCount: 6, floorOffsetMeters: 0.46, reason: .floorHeightDoesNotMatch
        )
        texts.append(ScanRules.alignmentMessage(for: floor))
        for text in texts.compactMap({ $0 }) {
            XCTAssertEqual(Self.problems(of: text), [], text)
        }
    }
}
