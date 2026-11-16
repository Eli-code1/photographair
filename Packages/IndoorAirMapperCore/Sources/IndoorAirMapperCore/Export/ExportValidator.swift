import Foundation

/// What the packager put into one room folder, for checking the finished archive against.
public struct ExportExpectedRoom: Equatable, Sendable {
    /// For example "room-214".
    public var folderName: String
    public var samplerCount: Int
    public var hvacCount: Int
    /// Relative to the room folder, as listed in annotations.json.
    public var photoPaths: [String]
    public var requiresUSDZ: Bool

    public init(folderName: String, samplerCount: Int, hvacCount: Int, photoPaths: [String], requiresUSDZ: Bool) {
        self.folderName = folderName
        self.samplerCount = samplerCount
        self.hvacCount = hvacCount
        self.photoPaths = photoPaths
        self.requiresUSDZ = requiresUSDZ
    }
}

public struct ExportExpectation: Equatable, Sendable {
    /// The single top-level folder of the archive, for example "IndoorAirMapper-Engineering214".
    public var rootFolderName: String
    public var rooms: [ExportExpectedRoom]

    public init(rootFolderName: String, rooms: [ExportExpectedRoom]) {
        self.rootFolderName = rootFolderName
        self.rooms = rooms
    }
}

/// Re-opens a finished archive and checks it against what was meant to go in (spec §81), so an
/// incomplete archive is never offered for sharing. Reads only the ZIP, never the project.
public enum ExportValidator {
    public static func validate(archiveURL: URL, expectation: ExportExpectation) -> ExportValidationReport {
        let reader: ZipArchiveReader
        do {
            reader = try ZipArchiveReader(url: archiveURL)
        } catch {
            return ExportValidationReport(checks: [ExportCheck(name: "archive opens", passed: false, detail: "The ZIP archive could not be read.")])
        }
        var checks = ArchiveChecks(reader: reader, root: expectation.rootFolderName)
        checks.checkTopLevel(expectation)
        for room in expectation.rooms {
            checks.checkRoom(room)
        }
        checks.checkManifest(against: expectation)
        checks.checkSchemaVersions(of: expectation)
        checks.addAlignmentWarnings()
        return ExportValidationReport(checks: checks.results)
    }
}

extension ExportValidationReport {
    /// One line per failed check, for `ExportError.validationFailed(details:)`.
    var failureDetails: [String] {
        checks.filter { !$0.passed }.map { $0.detail ?? "\($0.name) failed." }
    }
}

/// The checks of one archive. The checks of manifest.json against the archive are in
/// ExportValidator+Manifest.swift.
struct ArchiveChecks {
    let reader: ZipArchiveReader
    let root: String
    private(set) var results: [ExportCheck] = []
    /// Rooms from the manifest, for naming a room in a check and for its geometry source.
    private(set) var manifestRooms: [ExportManifestRoom] = []
    private var roomsWithoutAlignment: [String] = []
    private var roomsWithOverride: [String] = []
    private var roomsThatFailTodaysCheck: [String] = []
    /// Rooms whose check found small things only, with what it found.
    private var roomsWithScanNotes: [(room: String, findings: [ScanFinding])] = []
    private var roomsCheckedByOlderRule: [String] = []

    init(reader: ZipArchiveReader, root: String) {
        self.reader = reader
        self.root = root
    }

    mutating func checkTopLevel(_ expectation: ExportExpectation) {
        let manifestData = data("manifest.json")
        record("manifest.json exists", manifestData != nil, "manifest.json is missing.")
        let manifest = manifestData.flatMap { try? JSONCoding.decoder().decode(ExportManifest.self, from: $0) }
        record("manifest.json parses", manifest != nil, "manifest.json failed validation.")
        manifestRooms = manifest?.rooms ?? []
        let project = data("project.json").flatMap { try? JSONCoding.decoder().decode(ExportProjectDocument.self, from: $0) }
        record("project.json parses", project != nil, "project.json failed validation.")
        record("README.txt exists", data("README.txt") != nil, "README.txt is missing.")
        let answers = data(ExportHVACAnswersDocument.fileName).flatMap { try? JSONCoding.decoder().decode(ExportHVACAnswersDocument.self, from: $0) }
        record("hvac-answers.json parses", answers != nil, "hvac-answers.json failed validation.")
        // Task b102: a manifest that names the term map promises a map that reads, of that version.
        if let name = manifest?.ontologyTerms {
            let terms = data(name).flatMap { try? OntologyTerms.decode($0) }
            record("OntologyTerms.json parses", terms != nil && terms?.ontology.version == manifest?.ontologyVersion, "OntologyTerms.json failed validation.")
        }

        let expected = expectation.rooms.map(\.folderName).sorted()
        let manifestFolders = manifest?.rooms.map { $0.folder.split(separator: "/").last.map(String.init) ?? "" }.sorted()
        let projectFolders = project?.rooms.map { $0.folder.split(separator: "/").last.map(String.init) ?? "" }.sorted()
        let roomsMatch = manifestFolders == expected && projectFolders == expected && archiveRoomFolders() == expected
        record("expected room count matches", roomsMatch, "Expected \(expected.count) rooms, but the archive does not contain exactly those rooms.")

        // Informational and passing: the export is still valid, but the person exporting must see
        // that some listed rooms could not be included.
        if let skipped = manifest?.skippedRooms, !skipped.isEmpty {
            let lines = skipped.map { "Room \($0.roomID.uuidString): \($0.reason)" }
            results.append(ExportCheck(name: ExportCheckNames.roomsSkipped, passed: true, detail: lines.joined(separator: "\n")))
        }
    }

    mutating func checkRoom(_ room: ExportExpectedRoom) {
        let folder = "rooms/\(room.folderName)"

        let roomDocument = data("\(folder)/room.json").flatMap { try? JSONCoding.decoder().decode(ExportRoomDocument.self, from: $0) }
        record("\(folder)/room.json parses", roomDocument != nil, "\(folder)/room.json failed validation.")

        let annotations = data("\(folder)/annotations.json").flatMap { try? JSONCoding.decoder().decode(ExportAnnotationsDocument.self, from: $0) }
        record("\(folder)/annotations.json parses", annotations != nil, "\(folder)/annotations.json failed validation.")
        if let annotations {
            record("\(folder) expected sampler count matches", annotations.samplers.count == room.samplerCount,
                   "\(folder)/annotations.json has \(annotations.samplers.count) samplers, expected \(room.samplerCount).")
            record("\(folder) expected HVAC count matches", annotations.hvac.count == room.hvacCount,
                   "\(folder)/annotations.json has \(annotations.hvac.count) HVAC features, expected \(room.hvacCount).")
        }

        checkCSV("\(folder)/samplers.csv", header: CSVExporter.samplerHeader, expectedRows: room.samplerCount)
        checkCSV("\(folder)/hvac.csv", header: CSVExporter.hvacHeader, expectedRows: room.hvacCount)

        let airflow = data("\(folder)/airflow.json").flatMap { try? JSONCoding.decoder().decode(ExportAirflowDocument.self, from: $0) }
        record("\(folder)/airflow.json parses", airflow != nil, "\(folder)/airflow.json failed validation.")

        for photo in room.photoPaths {
            // A path outside photos/ could name another exported file and pass by accident.
            guard ProjectPackager.isSafePhotoPath(photo) else {
                record("\(folder) photo path is valid", false, "\(folder): the photo path \"\(photo)\" is not inside photos/.")
                continue
            }
            record("\(folder)/\(photo) exists", data("\(folder)/\(photo)") != nil, "\(folder)/\(photo) is missing.")
        }

        checkAlignment(folder: folder)

        if room.requiresUSDZ {
            // Checked from the central directory, so a large model is not decompressed just to see it is there.
            let path = "\(root)/\(folder)/room.usdz"
            let size = reader.entries.first { $0.path == path }?.uncompressedSize ?? 0
            record("\(folder)/room.usdz exists", size > 0, "\(folder)/room.usdz is missing or empty.")
        }
    }

    /// scan-alignment.json says whether the positions of a scanned room can be trusted to line
    /// up with its room model. A missing file is not a failure, because scans made before the
    /// check existed do not have one. But the person exporting must see it.
    private mutating func checkAlignment(folder: String) {
        let manifestRoom = manifestRooms.first { $0.folder == folder }
        let roomName = manifestRoom?.roomName ?? folder
        let path = "\(folder)/\(RoomArtifact.scanAlignment.fileName)"
        guard let data = data(path) else {
            if manifestRoom?.geometrySource == .roomPlan {
                roomsWithoutAlignment.append(roomName)
            }
            return
        }
        let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data)
        record("\(path) parses", document != nil, "\(path) failed validation.")
        // By the check of today. A room that was called suspect for one wall or for its
        // floor, with walls that pass, can be used as it is: nothing failed there that the user
        // went on in spite of, whatever the file of that day says.
        let findings = document.map { ScanFindings.today(of: $0.result, notChecked: $0.notChecked) } ?? []
        let isSmall = ScanFindings.kind(of: findings) == .small
        if isSmall {
            roomsWithScanNotes.append((roomName, findings))
        }
        if let document, document.result.verdict == .suspect, document.userOverride, !isSmall {
            roomsWithOverride.append(roomName)
        }
        if let document, document.result.verdict == .aligned {
            switch ScanAlignmentCheck.verdictToday(of: document.result) {
            case .suspect:
                roomsThatFailTodaysCheck.append(roomName)
            case .insufficientData:
                roomsCheckedByOlderRule.append(roomName)
            case .aligned:
                break
            }
        }
    }

    /// Informational and passing, one check for all rooms of a kind, each room on its own line.
    mutating func addAlignmentWarnings() {
        if !roomsWithoutAlignment.isEmpty {
            let lines = roomsWithoutAlignment.map(ExportCheckNames.alignmentNotRecordedLine(room:))
            results.append(ExportCheck(name: ExportCheckNames.alignmentNotRecorded, passed: true, detail: lines.joined(separator: "\n")))
        }
        if !roomsWithScanNotes.isEmpty {
            let lines = roomsWithScanNotes.map { ExportCheckNames.scanNotesLine(room: $0.room, findings: $0.findings) }
            results.append(ExportCheck(name: ExportCheckNames.scanNotes, passed: true, detail: lines.joined(separator: "\n")))
        }
        if !roomsWithOverride.isEmpty {
            let lines = roomsWithOverride.map(ExportCheckNames.alignmentOverriddenLine(room:))
            results.append(ExportCheck(name: ExportCheckNames.alignmentOverridden, passed: true, detail: lines.joined(separator: "\n")))
        }
        if !roomsThatFailTodaysCheck.isEmpty {
            let lines = roomsThatFailTodaysCheck.map(ExportCheckNames.alignmentFailsTodaysCheckLine(room:))
            results.append(ExportCheck(name: ExportCheckNames.alignmentFailsTodaysCheck, passed: true, detail: lines.joined(separator: "\n")))
        }
        if !roomsCheckedByOlderRule.isEmpty {
            let lines = roomsCheckedByOlderRule.map(ExportCheckNames.alignmentCheckedByOlderRuleLine(room:))
            results.append(ExportCheck(name: ExportCheckNames.alignmentCheckedByOlderRule, passed: true, detail: lines.joined(separator: "\n")))
        }
    }

    private mutating func checkCSV(_ path: String, header: String, expectedRows: Int) {
        guard let data = data(path) else {
            record("\(path) row count matches", false, "\(path) is missing.")
            return
        }
        let text = String(decoding: data, as: UTF8.self)
        let rows = CSVRecordCounter.count(text) - 1
        let valid = text.hasPrefix(header + "\r\n") && rows == expectedRows
        record("\(path) row count matches", valid, "\(path) has \(max(rows, 0)) data rows, expected \(expectedRows).")
    }

    func data(_ path: String) -> Data? {
        try? reader.data(forEntryPath: root + "/" + path)
    }

    private func archiveRoomFolders() -> [String] {
        let prefix = root + "/rooms/"
        let folders = reader.entries.compactMap { entry -> String? in
            guard entry.path.hasPrefix(prefix) else { return nil }
            return entry.path.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
        }
        return Set(folders).sorted()
    }

    mutating func record(_ name: String, _ passed: Bool, _ failureDetail: String) {
        results.append(ExportCheck(name: name, passed: passed, detail: passed ? nil : failureDetail))
    }
}

/// Counts RFC 4180 records. Notes may contain line breaks inside quoted fields, so counting lines
/// would overcount exactly the rows that hostile text produces.
enum CSVRecordCounter {
    static func count(_ text: String) -> Int {
        var records = 0
        var inQuotes = false
        var recordHasContent = false
        // Swift treats "\r\n" as one Character, so a CRLF ending is a single step here.
        for character in text {
            if character == "\"" {
                inQuotes.toggle()
                recordHasContent = true
            } else if !inQuotes && (character == "\r\n" || character == "\n") {
                records += 1
                recordHasContent = false
            } else {
                recordHasContent = true
            }
        }
        return recordHasContent ? records + 1 : records
    }
}
