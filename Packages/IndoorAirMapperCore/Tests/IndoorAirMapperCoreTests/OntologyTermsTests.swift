import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b102: the lab's term map (`IndoorAirMapper/Resources/OntologyTerms.json`, made by
/// `Tools/ontology-terms.py` from the lab's ontology). LabKey stays as it is; the map rides beside it.
/// These tests fail when someone adds a column, an export field or a saved word without a term
/// (an entry may be null on purpose, for bookkeeping, but it must be there).
final class OntologyTermsTests: XCTestCase {
    static var repository: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    static var shippedData: Data {
        get throws { try Data(contentsOf: repository.appendingPathComponent("IndoorAirMapper/Resources/" + OntologyTerms.fileName)) }
    }

    static func shipped() throws -> OntologyTerms {
        try OntologyTerms.decode(try shippedData)
    }

    func testTheShippedMapNamesTheOntologyAndItsVersion() throws {
        let terms = try Self.shipped()
        XCTAssertEqual(terms.ontology.iri, "http://example.org/lungfish")
        XCTAssertFalse(terms.ontology.version.isEmpty)
        XCTAssertTrue(terms.ontology.name.hasPrefix("Lungfish"), terms.ontology.name)
        XCTAssertNotNil(terms.ontology.commit, "the map says which commit of the ontology it came from")
    }

    // MARK: The LabKey lists

    /// Every row builder of `SyncRows` with every optional value filled in, so every column it can write shows.
    private func everyRow() throws -> [SyncList: [SyncRow]] {
        let f = SyncTestFixtures.self
        var room = f.room()
        room.scanCompletedAt = f.laterDay
        room.location = RoomLocation(latitude: 43, longitude: -89, horizontalAccuracyMeters: 10, isApproximate: false, takenAt: f.day)
        let picture = SyncFile(kind: .scanPicture, localURL: URL(fileURLWithPath: "/p.jpg"), relativePath: "p.jpg", sha256: "abc", bytes: 10, labKeyPath: "devices/D/p.jpg",
                               picture: SyncPictureFacts(pose: Array(repeating: 1, count: 16), takenAt: f.day, answer: "supply"))
        let reading = CO2Reading(time: f.day, co2PPM: 600, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: "Aranet4 1", source: .live, session: .session(UUID()))
        return [
            .pictures: [try XCTUnwrap(SyncRows.pictureRow(picture, deviceID: "D", projectID: f.projectID, roomID: f.roomID, batchID: UUID()))],
            .roomVersions: [SyncRows.roomVersionRow(room: room, samplerCount: 1, ventCount: 1, deviceID: "D", sentAt: f.day)],
            .ventVersions: SyncRows.ventRows(try f.annotations(), sentAt: f.day),
            .samplerVersions: SyncRows.samplerRows(try f.annotations(), sentAt: f.day),
            .projectVersions: [SyncRows.projectVersionRow(f.project(), sentAt: f.day)],
            .uploads: [SyncRows.uploadRow(batchID: UUID(), deviceID: "D", startedAt: f.day, finishedAt: f.day, files: 1, bytes: 1, outcome: "sent")],
            .devices: [SyncRows.deviceRow(deviceID: "D", name: "iPad", model: "iPad16,3", appBuild: "87", enrolledOn: f.day)],
            .co2Readings: SyncRows.co2ReadingRows([reading], roomID: f.roomID, sentAt: f.day),
            .appLogs: [SyncRows.appLogRow(deviceID: "D", file: "f.log", filePath: "devices/D/logs/f.log", startedAt: f.day, bytes: 1, warnings: 0, appBuild: "87", sentAt: f.day)],
        ]
    }

    func testEveryColumnTheSyncWritesHasAnEntryInTheMap() throws {
        let terms = try Self.shipped()
        let rows = try everyRow()
        XCTAssertEqual(Set(rows.keys), Set(SyncList.allCases), "a row of every list")
        var missing: [String] = []
        for list in SyncList.allCases {
            let columns = Set((rows[list] ?? []).flatMap(\.keys))
            XCTAssertFalse(columns.isEmpty, list.rawValue)
            guard let entry = terms.lists[list.rawValue] else {
                missing.append("the list \(list.rawValue)")
                continue
            }
            for column in columns.sorted() where entry.columns.index(forKey: column) == nil {
                missing.append("\(list.rawValue).\(column)")
            }
        }
        XCTAssertEqual(missing, [], "add a term (or an explicit None) in Tools/ontology-terms.py and run it again")
    }

    func testTheMapNamesNoListTheAppDoesNotWrite() throws {
        XCTAssertEqual(Set(try Self.shipped().lists.keys), Set(SyncList.allCases.map(\.rawValue)))
    }

    func testTheKeyColumnsMeanWhatTheMappingSays() throws {
        let terms = try Self.shipped()
        XCTAssertEqual(terms.lists["VentVersions"]?.termClass?.iri, "http://example.org/lungfish#HVACVent")
        XCTAssertEqual(terms.lists["VentVersions"]?.columns["type"]??.iri, "http://example.org/lungfish#hasVentType")
        XCTAssertEqual(terms.lists["CO2Readings"]?.columns["co2"]??.iri, "http://example.org/lungfish#hasCO2Concentration")
        XCTAssertEqual(terms.lists["Pictures"]?.columns["sha256"]??.iri, "http://example.org/lungfish#hasChecksum")
        XCTAssertNil(terms.lists["Uploads"]?.columns["outcome"] ?? nil, "upload bookkeeping has no term, on purpose")
    }

    // MARK: The export's files

    func testEveryColumnOfTheExportedCSVsHasAnEntry() throws {
        let terms = try Self.shipped()
        let headers = [
            "samplers.csv": CSVExporter.samplerHeader, "hvac.csv": CSVExporter.hvacHeader,
            "co2-readings.csv": CO2ReadingsFile.header, "opening-states.csv": OpeningStateExport.csvHeader,
        ]
        var missing: [String] = []
        for (file, header) in headers {
            let fields = terms.files[file]?.fields ?? [:]
            for column in header.split(separator: ",").map(String.init) where fields.index(forKey: column) == nil {
                missing.append("\(file) \(column)")
            }
        }
        XCTAssertEqual(missing.sorted(), [])
    }

    // MARK: The words the app saves

    private func assertEveryValue(_ words: [String], in group: OntologyTerms.Group, file: StaticString = #filePath, line: UInt = #line) throws {
        let values = try XCTUnwrap(try Self.shipped().values[group.rawValue], group.rawValue, file: file, line: line).values
        for word in words {
            XCTAssertNotNil(values.index(forKey: word), "\(group.rawValue): \(word) has no entry", file: file, line: line)
        }
    }

    func testEveryWordTheAppSavesForAChoiceHasAnEntry() throws {
        try assertEveryValue(HVACType.allCases.map(\.rawValue), in: .ventType)
        try assertEveryValue(HVACCandidateShape.allCases.map(\.rawValue), in: .ventShape)
        try assertEveryValue(OpeningState.allCases.map(\.rawValue), in: .openingState)
        try assertEveryValue(SurfaceOpeningState.allCases.map(\.rawValue), in: .openingState)
        try assertEveryValue([SurfaceKind.door, .window, .opening].map(\.rawValue), in: .openingKind)
        try assertEveryValue(DetectionMethod.allCases.map(\.rawValue), in: .ventDetectionMethod)
        try assertEveryValue(SyncFileKind.allCases.compactMap(\.pictureKind), in: .pictureKind)
        try assertEveryValue(CO2ReadingSource.allCases.map(\.rawValue), in: .co2ReadingSource)
        // `unknown` is only what this build reads from a later build's file; it never makes one.
        try assertEveryValue(AirExchangeResult.Method.allCases.filter { $0 != .unknown }.map(\.rawValue), in: .airChangeMethod)
        try assertEveryValue(AirExchangeResult.Quality.allCases.filter { $0 != .unknown }.map(\.rawValue), in: .airChangeQuality)
        try assertEveryValue(SamplerTypeChoice.allCases.filter { $0 != .other }.map(\.rawValue), in: .samplerModel)
        try assertEveryValue(HVACOperatingState.allCases.map(\.rawValue), in: .hvacOperatingState)
    }

    func testEveryGroupOfTheMapIsOneTheAppKnows() throws {
        XCTAssertEqual(Set(try Self.shipped().values.keys), Set(OntologyTerms.Group.allCases.map(\.rawValue)))
    }

    func testALabelIsFoundByGroupAndSavedWord() throws {
        let terms = try Self.shipped()
        XCTAssertEqual(terms.label(.ventType, "returnAir"), "Return Air")
        XCTAssertEqual(terms.label(.openingState, "partiallyOpen"), "Partly Open")
        XCTAssertNil(terms.label(.hvacOperatingState, "on"), "the ontology has no word for it")
        XCTAssertNil(terms.label(.ventType, "sideways"))
    }

    // MARK: The row in Settings, About

    func testTheVocabularyRowNamesTheOntologyWithoutTheWordOntology() throws {
        let terms = try Self.shipped()
        let value = terms.screenValue
        XCTAssertTrue(value.hasPrefix("Lungfish"), value)
        XCTAssertTrue(value.hasSuffix(terms.ontology.version), value)
        for word in OneVocabularyTests.bannedWords + ["ontology", "features", "iri", "http"] {
            XCTAssertFalse(value.lowercased().contains(word), "\(word) in \(value)")
        }
        XCTAssertEqual(OntologyTerms.screenValue(name: "Lungfish Environmental Monitoring Ontology", version: "4.18.0"), "Lungfish Environmental Monitoring 4.18.0")
    }

    func testTheVocabularyRowIsATextOfTheSettingsTable() {
        XCTAssertEqual(SettingsText.vocabularyRow, "Vocabulary")
        XCTAssertTrue(SettingsText.allTexts.contains(SettingsText.vocabularyRow))
        XCTAssertTrue(AppMessage.settingsWords.texts.contains(SettingsText.vocabularyRow))
    }

    func testAMapThatCannotBeReadIsAnError() {
        XCTAssertThrowsError(try OntologyTerms.decode(Data("not json".utf8)))
    }
}

/// Task b102: the pick lists show the ontology's own words (its rdfs:label), in the app's voice.
/// Where the label is too technical for a screen the plain word stays, and the list below says so.
/// The saved words never change, so old data reads the same.
final class OntologyScreenWordsTests: XCTestCase {
    private func label(_ group: OntologyTerms.Group, _ word: String) throws -> String {
        try XCTUnwrap(try OntologyTermsTests.shipped().label(group, word), "\(group.rawValue) \(word)")
    }

    func testTheVentTypeChoicesAreTheOntologysLabels() throws {
        for choice in HVACCandidateText.typeChoices {
            switch choice.value {
            case .supply, .returnAir, .exhaust:
                XCTAssertEqual(choice.title, try label(.ventType, choice.value.rawValue))
            case .unknown:
                // "Unknown Vent Type" is too technical: the plain word stays, in Title Case like the others (fix round).
                XCTAssertEqual(choice.title, "Not Sure")
            }
        }
        XCTAssertEqual(HVACCandidateText.typeChoices.map(\.title), ["Supply Air", "Return Air", "Exhaust Air", "Not Sure"])
    }

    func testTheRoomFormsDoorAndWindowChoicesAreTheOntologysLabels() throws {
        for state in RoomMetadataForm.openingChoices {
            switch state {
            case .open, .partiallyOpen, .closed:
                XCTAssertEqual(RoomMetadataForm.title(for: state), try label(.openingState, state.rawValue))
            case .unknown:
                XCTAssertEqual(RoomMetadataForm.title(for: state), "Not Sure", "Unknown Opening State is too technical")
            }
        }
    }

    func testOneDoorOrWindowsChoicesAreTheOntologysLabels() throws {
        for state in SurfaceOpeningState.allCases {
            switch state {
            case .open, .partiallyOpen, .closed, .doesNotOpen:
                XCTAssertEqual(OpeningStateText.title(state), try label(.openingState, state.rawValue))
            case .unknown:
                XCTAssertEqual(OpeningStateText.title(state), "Not Sure", "Unknown Opening State is too technical; Not Sure is the forms' one name for it")
            }
        }
    }

    /// Kept: the lab knows its samplers by these names; the ontology's labels name the maker
    /// ("Thermo Fisher Aerosol Sampler", "InBio Apollo Sampler") and the first loses the model's name.
    /// The heating question has no vocabulary in the ontology (a free text field).
    func testThePlainWordsThatStay() throws {
        XCTAssertEqual(SamplerTypeChoice.allCases.map(\.rawValue), ["AerosolSense", "Apollo", "OOTA", "Other"])
        XCTAssertNotNil(try OntologyTermsTests.shipped().label(.samplerModel, "Apollo"), "the saved word still has its term")
        XCTAssertEqual(RoomMetadataForm.hvacChoices.map(RoomMetadataForm.title(for:)), ["Running", "Not Running", "Not Sure"])
    }

    /// Fix round: the door and window choices are texts of the AppMessage table, so the banned-word and
    /// vocabulary scans read them.
    func testTheDoorAndWindowChoicesAreAppMessages() {
        for title in RoomMetadataForm.openingChoices.map(RoomMetadataForm.title(for:)) + RoomMetadataForm.hvacChoices.map(RoomMetadataForm.title(for:)) {
            XCTAssertTrue(AppMessage.roomWords.texts.contains(title), title)
        }
        for title in SurfaceOpeningState.allCases.map(OpeningStateText.title) {
            XCTAssertTrue(AppMessage.reviewWords.texts.contains(title), title)
        }
    }
}
