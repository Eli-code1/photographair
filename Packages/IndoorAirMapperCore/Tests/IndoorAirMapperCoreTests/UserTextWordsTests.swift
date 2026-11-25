import XCTest
@testable import IndoorAirMapperCore

/// No text for the user has a word the owner ruled out, or an em dash or en dash.
///
/// The test finds the texts itself. It reads every Swift file of the app and of the package's
/// Presentation folder (and the few other files of the package that hold texts) and takes every
/// string literal. A literal is left out for what it IS, never for what else stands on its
/// line: an identifier for UI tests, the name of a symbol, a text for the log or the
/// recording, the raw value of a case, a key or a file name.
final class UserTextWordsTests: XCTestCase {
    /// About how the iPad knows its place. "HVAC features" is another word and stays.
    static let forbiddenWords = ["tracking", "world frame", "coordinate frame", "relocaliz", "feature points", "features"]
    static let allowedPhrases = ["hvac features"]
    static let forbiddenCharacters: [Character] = ["\u{2014}", "\u{2013}"]

    /// Folders of which every Swift file is read, with the folders inside them.
    static let folders = [
        "IndoorAirMapper",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation",
    ]
    /// Files of the package outside the Presentation folder that hold texts for the user.
    static let files = [
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Geometry/WorldFrameMonitor.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Models/DomainErrors.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Export/ExportValidator.swift",
        "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Export/ExportCheckNames.swift",
    ]
    /// Ruled by the owner: the diagnostics screen under Settings may keep technical words.
    static let filesThatMayUseTechnicalWords = ["IndoorAirMapper/Views/Settings/DiagnosticsView.swift"]

    /// Texts in files of other tasks that have a forbidden word or dash. They are reported,
    /// not changed by this task. Each entry is the end of the path of the file and the text.
    ///
    /// Both use "features" for things of the app or of the room, not for what the camera sees.
    /// The ruling keeps "HVAC features". Whether these two stay is for their tasks to say.
    static let knownInFilesOfOtherTasks: [(file: String, text: String)] = [
    ]

    enum Kind: Equatable {
        case forTheUser
        case identifier
        case symbolName
        case logOrRecording
        case rawValue
        case keyOrFileName
    }

    struct Literal: Equatable {
        var text: String
        var kind: Kind
        var line: Int
    }

    // MARK: - The scanner

    /// Calls whose texts go to the log, the recording, or the console, never to the screen.
    static let callsThatDoNotShow = [
        "AppLog.", "emit(", "print(", "NSLog(", "os_log(", "Logger(", "assertionFailure(", "preconditionFailure(",
        "fatalError(", "XCTFail(", "SelfTestFailure(",
    ]
    /// What stands right before a literal that is an identifier for UI tests.
    static let identifierLabels = ["accessibilityIdentifier(", "accessibilityIdentifier: ", "identifier: "]
    /// What stands right before a literal that is the name of a symbol or an image.
    static let symbolLabels = ["systemImage: ", "systemName: ", "Image(", "named: "]
    /// What stands right before a literal that is a key or a name of a file or a type.
    static let keyLabels = [
        "forKey: ", "forResource: ", "withExtension: ", "ofType: ", "subsystem: ", "category: ", "format: ", "dateFormat = ",
        "launchArgument = ", "Argument = ", "Key = ", "Prefix = ", "Suffix = ", "Name = ", "fileName: ", "identifier = ",
        "rawValue: ", "pathExtension == ", "hasPrefix(", "hasSuffix(", "contains(", "appendingPathComponent(",
    ]

    static func literals(in source: String) -> [Literal] {
        var found: [Literal] = []
        var lastKind: Kind?
        var blockKind: Kind?
        var blockText = ""
        var blockLine = 0
        for (index, rawLine) in source.components(separatedBy: .newlines).enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let kind = blockKind {
                // Inside a text of several lines between triple quotes.
                if trimmed.hasPrefix("\"\"\"") {
                    found.append(Literal(text: blockText, kind: kind, line: blockLine))
                    blockKind = nil
                    blockText = ""
                } else {
                    blockText += (blockText.isEmpty ? "" : " ") + trimmed
                }
                continue
            }
            guard !trimmed.hasPrefix("//") else { continue }
            let line = withoutComment(trimmed)
            if let open = line.range(of: "\"\"\""), line[open.upperBound...].range(of: "\"\"\"") == nil {
                blockKind = kind(before: String(line[..<open.lowerBound]), text: "", continuing: nil)
                blockLine = index + 1
                continue
            }
            let continues = line.hasPrefix("+ \"") || line.hasPrefix("+ (")
            for (text, before) in pieces(of: line) {
                let kind = kind(before: before, text: text, continuing: continues ? lastKind : nil)
                found.append(Literal(text: text, kind: kind, line: index + 1))
                lastKind = kind
            }
        }
        return found
    }

    /// What a literal is, by what stands before it and by its own form.
    static func kind(before: String, text: String, continuing: Kind?) -> Kind {
        if callsThatDoNotShow.contains(where: { isInsideCall($0, before: before) }) {
            return .logOrRecording
        }
        if identifierLabels.contains(where: { before.hasSuffix($0) }) { return .identifier }
        if symbolLabels.contains(where: { before.hasSuffix($0) }) { return .symbolName }
        if keyLabels.contains(where: { before.hasSuffix($0) }) { return .keyOrFileName }
        let code = before.trimmingCharacters(in: .whitespaces)
        if code.hasPrefix("case "), code.hasSuffix("=") { return .rawValue }
        // A continued text is what the text before it was.
        if let continuing, code == "+" || code.hasSuffix("+") { return continuing }
        if looksLikeARecordingLine(text) { return .logOrRecording }
        if looksLikeAKey(text) { return .keyOrFileName }
        return .forTheUser
    }

    /// True when `before` opens the call and does not close it again.
    static func isInsideCall(_ call: String, before: String) -> Bool {
        guard let start = before.range(of: call, options: .backwards) else { return false }
        var depth = call.hasSuffix("(") ? 1 : 0
        var isInsideText = false
        var previous: Character?
        for character in before[start.upperBound...] {
            if character == "\"", previous != "\\" { isInsideText.toggle() }
            if !isInsideText {
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
            }
            previous = character
        }
        return depth > 0
    }

    /// "worldFrameState=held tracking=normal": names with values, as the recording has them.
    static func looksLikeARecordingLine(_ text: String) -> Bool {
        text.range(of: #"(^|[\s\[(])[A-Za-z][A-Za-z0-9]*=(\\\(|[A-Za-z0-9"])"#, options: .regularExpression) != nil
    }

    /// One word without a space that is no word of a sentence: "scan.trackingMessage",
    /// "trackingQualityAtPlacement", "-deviceSelfTest", "scan-alignment.json", and a value as
    /// the recording writes it: "limited(relocalizing)".
    static func looksLikeAKey(_ text: String) -> Bool {
        guard !text.contains(" "), let first = text.first else { return false }
        if text.contains(".") || text.contains("_") || text.contains("/") || text.contains("(") || first == "-" || first == "%" {
            return true
        }
        // camelCase: begins small and has a capital inside.
        return first.isLowercase && text.dropFirst().contains(where: \.isUppercase)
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

    /// Every string literal of a line with what stands before it on the line.
    static func pieces(of line: String) -> [(text: String, before: String)] {
        var found: [(String, String)] = []
        var current: String?
        var before = ""
        var soFar = ""
        var previous: Character?
        var depth = 0
        for character in line {
            if var text = current {
                if character == "(", previous == "\\" {
                    depth += 1
                } else if character == "(", depth > 0 {
                    depth += 1
                } else if character == ")", depth > 0 {
                    depth -= 1
                } else if character == "\"", previous != "\\", depth == 0 {
                    if !text.isEmpty { found.append((text, before)) }
                    current = nil
                    soFar.append(character)
                    previous = character
                    continue
                }
                text.append(character)
                current = text
            } else if character == "\"" {
                current = ""
                before = soFar
            }
            soFar.append(character)
            previous = character
        }
        return found
    }

    static func userTexts(in source: String) -> [String] {
        literals(in: source).filter { $0.kind == .forTheUser }.map(\.text)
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
            static let hint = "Move the iPad a bit more slowly."
        """
        let texts = Self.userTexts(in: source)
        XCTAssertEqual(texts, ["Tracking quality reduced.", "Move the iPad a bit more slowly."])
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

    func testTheTitleOfAButtonIsReadAndTheNameOfItsSymbolIsNot() {
        let source = """
            Button("Resume tracking", systemImage: "arrow.clockwise") { }
            Label("Tracking", systemImage: "location.viewfinder")
            Image(systemName: "features.circle")
        """
        let found = Self.literals(in: source)
        XCTAssertEqual(found.filter { $0.kind == .forTheUser }.map(\.text), ["Resume tracking", "Tracking"])
        XCTAssertEqual(found.filter { $0.kind == .symbolName }.map(\.text), ["arrow.clockwise", "location.viewfinder", "features.circle"])
    }

    func testATextNextToAnIdentifierIsRead() {
        let source = """
            Text("Tracking quality reduced").accessibilityIdentifier("scan.trackingMessage")
        """
        let found = Self.literals(in: source)
        XCTAssertEqual(found.map(\.kind), [.forTheUser, .identifier])
        XCTAssertEqual(found.first?.text, "Tracking quality reduced")
    }

    func testATextWithTheWordImportInItIsRead() {
        XCTAssertEqual(Self.userTexts(in: #"static let note = "Tracking is important here.""#), ["Tracking is important here."])
    }

    func testTextsForTheLogAndTheRecordingAreNotTextsForTheUser() {
        let source = """
            // "tracking" is a word for code.
            AppLog.record("ar", "tracking lost while the user looked at the wall")
            AppLog.scan.info("Scan alignment: tracking was limited, "
                + "features were few")
            emit("point tracking=\\(detail)")
            guard ready else { AppLog.ar.error("no tracking yet"); return }
            Text(message) // shows "tracking" never
        """
        XCTAssertEqual(Self.userTexts(in: source), [])
        // Six texts: the category and the message of the recording, two of the log, one of the
        // self test, one of the log inside a guard.
        XCTAssertEqual(Self.literals(in: source).filter { $0.kind == .logOrRecording }.count, 6)
    }

    func testATextAfterALogCallThatHasEndedIsRead() {
        let source = """
            AppLog.record("ar", "done"); banner = "Tracking quality reduced."
        """
        XCTAssertEqual(Self.userTexts(in: source), ["Tracking quality reduced."])
    }

    func testALineOfTheRecordingIsKnownByItsForm() {
        XCTAssertTrue(Self.looksLikeARecordingLine(#"[isRunning=\(isRunning) frameAge=\(age)s tracking=\(tracking)]"#))
        XCTAssertTrue(Self.looksLikeARecordingLine("worldFrameState=held placementAllowed=true"))
        XCTAssertFalse(Self.looksLikeARecordingLine("Tracking quality reduced."))
        XCTAssertFalse(Self.looksLikeARecordingLine("Keep scanning: 8 s"))
    }

    func testKeysAndNamesOfFilesAreKnownByTheirForm() {
        for key in ["scan.trackingMessage", "trackingQualityAtPlacement", "-deviceSelfTest", "scan-alignment.json", "%.2f", "limited(relocalizing)"] {
            XCTAssertTrue(Self.looksLikeAKey(key), key)
        }
        for text in ["Tracking", "Done", "Scan Again", "features"] {
            XCTAssertFalse(Self.looksLikeAKey(text), text)
        }
    }

    func testTheRawValueOfACaseIsNoText() {
        let source = """
            case .checkPosition: return "Check the tracking"
            case scanAlignment = "Tracking file"
        """
        XCTAssertEqual(Self.userTexts(in: source), ["Check the tracking"])
    }

    func testATextBetweenTripleQuotesIsRead() {
        let source = "let note = \"\"\"\n    The tracking is lost.\n    Scan again.\n    \"\"\"\nlet next = \"Done\""
        XCTAssertEqual(Self.userTexts(in: source), ["The tracking is lost. Scan again.", "Done"])
    }

    func testHVACFeaturesIsAnotherWord() {
        XCTAssertEqual(Self.problems(of: "Searching for possible HVAC features..."), [])
        XCTAssertEqual(Self.problems(of: "Too few features in view."), ["features"])
    }

    func testTextInsideAnInsertedValueIsRead() {
        let texts = Self.pieces(of: #"return "Keep scanning: \(seconds) s""#).map(\.text)
        XCTAssertEqual(texts, [#"Keep scanning: \(seconds) s"#])
    }

    // MARK: - The texts of the app

    private func repository() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        // Tests/IndoorAirMapperCoreTests/ in Packages/IndoorAirMapperCore/ in the repository.
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private var hasTheApp: Bool {
        FileManager.default.fileExists(atPath: repository().appendingPathComponent("IndoorAirMapper").path)
    }

    /// Every Swift file to read, with its path from the root of the repository.
    private func sourceFiles() -> [(path: String, url: URL)] {
        let root = repository()
        var found: [(String, URL)] = Self.files.map { ($0, root.appendingPathComponent($0)) }
        for folder in Self.folders {
            let directory = root.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(atPath: directory.path) else { continue }
            let names = walker.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }.sorted()
            found += names.map { (folder + "/" + $0, directory.appendingPathComponent($0)) }
        }
        return found
    }

    func testEveryFileOfTheAppIsRead() throws {
        guard hasTheApp else { throw ReleaseSkipRules.cannotRun("the app sources are not next to this package") }
        let paths = sourceFiles().map(\.path)
        for url in sourceFiles().map(\.url) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) is gone: name its successor in this test")
        }
        for mustBeThere in [
            "IndoorAirMapper/Views/Projects/RoomDetailView.swift", "IndoorAirMapper/Views/Projects/ProjectDetailView.swift",
            "IndoorAirMapper/Views/Scan/ScanResultViews.swift", "IndoorAirMapper/RoomScanning/ScanFlowModel.swift",
            "IndoorAirMapper/App/DeviceSelfTestWalk.swift",
            "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/RoomCardFormatter.swift",
            "Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/ScanRules.swift",
        ] {
            XCTAssertTrue(paths.contains(mustBeThere), mustBeThere)
        }
        XCTAssertGreaterThanOrEqual(paths.count, 100)
    }

    func testNoTextForTheUserHasAForbiddenWordOrDash() throws {
        guard hasTheApp else { throw ReleaseSkipRules.cannotRun("the app sources are not next to this package") }
        var checked = 0
        var findings: [String] = []
        for file in sourceFiles() where !Self.filesThatMayUseTechnicalWords.contains(file.path) {
            let source = try String(contentsOf: file.url, encoding: .utf8)
            for literal in Self.literals(in: source) where literal.kind == .forTheUser {
                checked += 1
                let problems = Self.problems(of: literal.text)
                guard !problems.isEmpty else { continue }
                let isKnown = Self.knownInFilesOfOtherTasks.contains { file.path.hasSuffix($0.file) && $0.text == literal.text }
                if !isKnown {
                    findings.append("\(file.path):\(literal.line): \(problems) in \"\(literal.text)\"")
                }
            }
        }
        XCTAssertEqual(findings, [], findings.joined(separator: "\n"))
        XCTAssertGreaterThan(checked, 400)
    }

    func testTheKnownTextsOfOtherTasksAreStillThere() throws {
        // An entry that no longer matches anything is taken out of the list.
        guard hasTheApp else { throw ReleaseSkipRules.cannotRun("the app sources are not next to this package") }
        for known in Self.knownInFilesOfOtherTasks {
            let file = sourceFiles().first { $0.path.hasSuffix(known.file) }
            let source = try String(contentsOf: try XCTUnwrap(file, known.file).url, encoding: .utf8)
            XCTAssertTrue(Self.userTexts(in: source).contains(known.text), "\(known.file): \(known.text)")
        }
    }

    func testTheTextsThatWereMissedBeforeAreFound() throws {
        guard hasTheApp else { throw ReleaseSkipRules.cannotRun("the app sources are not next to this package") }
        var all = Set<String>()
        for file in sourceFiles() {
            all.formUnion(Self.userTexts(in: try String(contentsOf: file.url, encoding: .utf8)))
        }
        for fragment in [
            "Check Position", "This scan was checked by an older version of the app, ", "Same Room", "Another Room",
            "Scan Again makes a new scan in place of this one.", "Room name", "Scan Room", "Scan alignment fails today's check",
            "The iPad hasn't found its place again. You can still finish (the scan gets checked afterwards).",
        ] {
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

/// Every list of screen texts the package keeps (`allTexts`), read as the app shows them, has no em or en dash and none
/// of the words the owner ruled out for screens: "tracking", "frame", "coordinate", "relocalize", "features" (the
/// scanner above reads only some folders of the package, so the lists under Sync, Sensors and VentsMovedIn were never
/// read). A new list must be added here: the last test counts them in the sources.
final class AllScreenTextListsTests: XCTestCase {
    static let lists: [(name: String, texts: [String])] = [
        ("SensorSpotText", SensorSpotText.allTexts),
        ("SyncText", SyncText.allTexts),
        ("DeviceIDText", DeviceIDText.allTexts),
        ("PictureReviewText", PictureReviewText.allTexts),
        ("FirstRunTutorialText", FirstRunTutorialText.allTexts),
        ("PictureCheckReminder", PictureCheckReminder.allTexts),
        ("PictureCheckReadiness", PictureCheckReadiness.allTexts),
        ("CO2StopWarning", CO2StopWarning.allTexts),
        ("CO2SessionText", CO2SessionText.allTexts),
        ("ReviewScreenText", ReviewScreenText.allTexts),
        ("PhotoFormText", PhotoFormText.allTexts),
        ("ConsentText", ConsentText.allTexts),
        ("ProjectScreenText", ProjectScreenText.allTexts),
        // Audit CO2UI-17: the History page's words.
        ("RoomChangesText", RoomChangesText.allTexts),
        ("RoomLocationText", RoomLocationText.allTexts),
        ("TurnOnLocationText", TurnOnLocationText.allTexts),
        ("SettingsAppMirror", SettingsAppMirror.allTexts),
        ("DiagnosticsText", DiagnosticsText.allTexts),
        ("SettingsText", SettingsText.allTexts),
        ("ExportChoiceText", ExportChoiceText.allTexts),
        ("VentMoveText", VentMoveText.allTexts),
        // Audit CO2UI-17: the words that were typed in the views.
        ("NewProjectText", NewProjectText.allTexts),
        ("RoomModelExportText", RoomModelExportText.allTexts),
        ("RoomScreenText", RoomScreenText.allTexts),
    ]

    /// Whole words, so "framed" or "coordinates" count too, and "HVAC features" stays allowed as the scanner allows it.
    static let screenWords = ["tracking", "frames?", "framed", "coordinates?", "relocaliz\\w*", "relocalis\\w*", "features?"]

    static func screenWordProblems(of text: String) -> [String] {
        var lowered = text.lowercased()
        for phrase in UserTextWordsTests.allowedPhrases { lowered = lowered.replacingOccurrences(of: phrase, with: "") }
        var found = screenWords.filter { lowered.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }
        if text.contains(where: { UserTextWordsTests.forbiddenCharacters.contains($0) }) { found.append("a dash") }
        return found
    }

    func testTheWordCheckCatchesWhatItShould() {
        XCTAssertEqual(Self.screenWordProblems(of: "Hold the iPad still while tracking"), ["tracking"])
        XCTAssertEqual(Self.screenWordProblems(of: "Keep the vent in the Frame"), ["frames?"])
        XCTAssertEqual(Self.screenWordProblems(of: "Save the coordinates"), ["coordinates?"])
        XCTAssertEqual(Self.screenWordProblems(of: "The iPad relocalized"), ["relocaliz\\w*"])
        XCTAssertEqual(Self.screenWordProblems(of: "Wait \u{2014} then scan"), ["a dash"])
        XCTAssertEqual(Self.screenWordProblems(of: "Mark the HVAC features you see"), [], "the ruling keeps HVAC features")
        XCTAssertEqual(Self.screenWordProblems(of: "Scan the room so the iPad sees every wall."), [])
    }

    func testNoScreenTextListHasADashOrARuledOutWord() {
        var findings: [String] = []
        for list in Self.lists {
            XCTAssertFalse(list.texts.isEmpty, "\(list.name).allTexts is empty")
            for text in list.texts {
                let problems = Self.screenWordProblems(of: text)
                if !problems.isEmpty { findings.append("\(list.name): \(problems) in \"\(text)\"") }
            }
        }
        XCTAssertEqual(findings, [], findings.joined(separator: "\n"))
    }

    func testEveryAllTextsListInThePackageIsChecked() throws {
        var sources = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { sources.deleteLastPathComponent() }
        sources.appendPathComponent("Sources/IndoorAirMapperCore", isDirectory: true)
        guard FileManager.default.fileExists(atPath: sources.path) else { throw ReleaseSkipRules.cannotRun("the package sources are not next to this test") }
        var declared: [String] = []
        let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            var owner = ""
            for line in try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines) {
                if let match = line.range(of: "^(public )?(enum|struct|final class|class|extension) [A-Za-z0-9]+", options: .regularExpression) {
                    owner = String(line[match].split(separator: " ").last ?? "")
                }
                if line.contains("static var allTexts") || line.contains("static let allTexts") { declared.append(owner) }
            }
        }
        XCTAssertEqual(declared.sorted(), Self.lists.map(\.name).sorted(), "add a new allTexts list to AllScreenTextListsTests.lists")
    }
}
