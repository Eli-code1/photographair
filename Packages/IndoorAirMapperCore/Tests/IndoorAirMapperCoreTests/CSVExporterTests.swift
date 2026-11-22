import XCTest
@testable import IndoorAirMapperCore

final class CSVExporterTests: XCTestCase {
    private let roomID = "7C1E2F6A-0000-4000-8000-000000000001"
    private let fixedDate = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(
        placementMethod: .lidarRaycast,
        classificationMethod: .userEntered,
        detectionMethod: .manual,
        estimated: false
    )

    // MARK: Helpers

    private func sampler(
        id: String = "S1",
        type: String? = "AerosolSense",
        at position: SIMD3<Float> = SIMD3(3.42, 1.27, -1.87),
        intakeHeight: Double? = 1.2,
        notes: String? = nil
    ) throws -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: id,
            samplerType: type,
            transform: try SpatialTransform(translation: position),
            intakeHeightMeters: intakeHeight,
            notes: notes,
            createdAt: fixedDate,
            updatedAt: fixedDate,
            provenance: provenance
        )
    }

    private func hvac(
        type: HVACType = .returnAir,
        detection: DetectionMethod = .visionAutomatic,
        confirmed: Bool = true,
        width: Double? = 0.6,
        height: Double? = 0.6
    ) throws -> HVACAnnotation {
        HVACAnnotation(
            id: UUID(uuidString: "5B0D8E3C-1111-4222-8333-444455556666") ?? UUID(),
            type: type,
            transform: try SpatialTransform(translation: SIMD3(1.5, 2.7, -0.25)),
            widthMeters: width,
            heightMeters: height,
            detectionMethod: detection,
            detectionScore: detection == .manual ? nil : 82,
            userConfirmed: confirmed,
            createdAt: fixedDate,
            updatedAt: fixedDate,
            provenance: provenance
        )
    }

    /// Splits records on CRLF. Only valid for output whose fields contain no line breaks.
    private func records(_ csv: String) -> [String] {
        var lines = csv.components(separatedBy: "\r\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    // MARK: Headers

    func testHeadersAreTheSpecColumnListsJoinedWithCommas() {
        let samplerColumns = ["room_id", "sampler_id", "sampler_type", "x_m", "y_m", "z_m", "height_above_floor_m", "notes"]
        let hvacColumns = ["room_id", "hvac_id", "type", "x_m", "y_m", "z_m", "width_m", "height_m", "detection_method", "user_confirmed", "blows_both_ways"]
        XCTAssertEqual(CSVExporter.samplerHeader, samplerColumns.joined(separator: ","))
        XCTAssertEqual(CSVExporter.hvacHeader, hvacColumns.joined(separator: ","))
    }

    func testEmptyArraysGiveTheHeaderLineOnly() {
        XCTAssertEqual(CSVExporter.samplersCSV(roomID: roomID, samplers: []), CSVExporter.samplerHeader + "\r\n")
        XCTAssertEqual(CSVExporter.hvacCSV(roomID: roomID, hvac: []), CSVExporter.hvacHeader + "\r\n")
    }

    // MARK: Samplers

    func testTwoSamplersGiveThreeLinesWithCRLFEndings() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(id: "S1"), try sampler(id: "S2")])
        XCTAssertEqual(records(csv).count, 3)
        XCTAssertTrue(csv.hasSuffix("\r\n"))
        XCTAssertFalse(csv.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    func testSamplerPositionIsWrittenWithFourDecimals() throws {
        // height_above_floor_m is derived from the room model (1.27 - 0.07).
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler()], floorY: 0.07)
        XCTAssertEqual(records(csv)[1], "\(roomID),S1,AerosolSense,3.4200,1.2700,-1.8700,1.2000,")
    }

    func testNegativeZeroIsWrittenAsZero() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(at: SIMD3(-0.0, -0.00001, 0))])
        XCTAssertTrue(records(csv)[1].contains(",0.0000,0.0000,0.0000,"), records(csv)[1])
    }

    func testQuotesInNotesAreDoubledAndTheFieldIsQuoted() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(notes: #"He said "hi", twice"#)])
        XCTAssertTrue(csv.hasSuffix(#","He said ""hi"", twice""# + "\r\n"), csv)
    }

    func testCRLFInANoteIsQuotedAndKept() {
        XCTAssertEqual(CSVExporter.escape("first\r\nsecond"), "\"first\r\nsecond\"")
        XCTAssertEqual(CSVExporter.escape("\r\n=1+1"), "\"'\r\n=1+1\"")
    }

    func testNewlineInNotesIsQuotedAndKept() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(notes: "line one\nline two")])
        XCTAssertTrue(csv.hasSuffix(",\"line one\nline two\"\r\n"), csv)
    }

    func testEmojiAndAccentsInNotesAreKept() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(notes: "near window 🌬️, café")])
        XCTAssertTrue(csv.hasSuffix(",\"near window 🌬️, café\"\r\n"), csv)
    }

    func testNilOptionalsGiveEmptyFieldsAndEightColumns() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(type: nil, intakeHeight: nil, notes: nil)])
        let fields = records(csv)[1].components(separatedBy: ",")
        XCTAssertEqual(fields.count, 8)
        XCTAssertEqual(fields[2], "")
        XCTAssertEqual(fields[6], "")
        XCTAssertEqual(fields[7], "")
    }

    func testNonFiniteFloorHeightIsWrittenAsEmptyNotAsAnInventedNumber() throws {
        let csv = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler()], floorY: .nan)
        XCTAssertEqual(records(csv)[1].components(separatedBy: ",")[6], "")
    }

    func testNoColumnIsCalledIntakeHeightOrCartridge() {
        // The app knows where the user marked the sampler, not where on the device the intake
        // is. And a cartridge is swapped, so it is not a property of the place.
        XCTAssertFalse(CSVExporter.samplerHeader.contains("intake"))
        XCTAssertFalse(CSVExporter.samplerHeader.contains("cartridge"))
    }

    /// The height is never typed. A value stored by an older version is not exported as if it
    /// were derived, and without a floor in the room model the field stays empty.
    func testHeightAboveFloorIsOnlyTheDerivedOne() throws {
        let noFloor = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(intakeHeight: 1.5)])
        XCTAssertEqual(records(noFloor)[1].components(separatedBy: ",")[6], "")
        let withFloor = CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(intakeHeight: 1.5)], floorY: 0.27)
        XCTAssertEqual(records(withFloor)[1].components(separatedBy: ",")[6], "1.0000")
    }

    // MARK: Formula injection

    func testTextFieldsStartingWithFormulaCharactersArePrefixed() {
        XCTAssertEqual(CSVExporter.escape("=1+1"), "'=1+1")
        XCTAssertEqual(CSVExporter.escape("+cmd"), "'+cmd")
        XCTAssertEqual(CSVExporter.escape("-2"), "'-2")
        XCTAssertEqual(CSVExporter.escape("@SUM(A1)"), "'@SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("=SUM(A1,B1)"), "\"'=SUM(A1,B1)\"")
        XCTAssertEqual(CSVExporter.escape("plain"), "plain")
        XCTAssertEqual(CSVExporter.escape("a=b"), "a=b")
        XCTAssertEqual(CSVExporter.escape(""), "")
    }

    func testFormulaPrefixAppliesToEveryTextColumnButNotToNumbers() throws {
        let hostile = try sampler(id: "=HYPERLINK(1)", type: "@type", at: SIMD3(-1, -2, -3), notes: "+note")
        let row = records(CSVExporter.samplersCSV(roomID: "-room", samplers: [hostile], floorY: -1.5))[1]
        XCTAssertEqual(row, "'-room,'=HYPERLINK(1),'@type,-1.0000,-2.0000,-3.0000,-0.5000,'+note")
    }

    // MARK: HVAC

    func testConfirmedAutomaticReturnRow() throws {
        let csv = CSVExporter.hvacCSV(roomID: roomID, hvac: [try hvac()])
        let fields = records(csv)[1].components(separatedBy: ",")
        XCTAssertEqual(fields.count, 11)
        XCTAssertEqual(fields, [
            roomID, "5B0D8E3C-1111-4222-8333-444455556666", "returnAir",
            "1.5000", "2.7000", "-0.2500", "0.6000", "0.6000", "visionAutomatic", "true", "false"
        ])
    }

    func testUnconfirmedManualHVACWithoutSizeKeepsElevenColumns() throws {
        let csv = CSVExporter.hvacCSV(roomID: roomID, hvac: [try hvac(type: .supply, detection: .manual, confirmed: false, width: nil, height: nil)])
        let fields = records(csv)[1].components(separatedBy: ",")
        XCTAssertEqual(fields.count, 11)
        XCTAssertEqual(fields[2], "supply")
        XCTAssertEqual(fields[6], "")
        XCTAssertEqual(fields[7], "")
        XCTAssertEqual(fields[8], "manual")
        XCTAssertEqual(fields[9], "false")
    }

    // MARK: Locale

    /// The fixture values really are locale sensitive, so the tests below would catch a formatter
    /// that followed the device locale.
    func testFixtureNumbersWouldDifferUnderGermanFormatting() {
        XCTAssertEqual(String(format: "%.4f", locale: Locale(identifier: "de_DE"), 3.42), "3,4200")
    }

    func testOutputMatchesPOSIXExpectationWhateverTheCurrentLocale() throws {
        let csv = try localeProbeCSV()
        XCTAssertTrue(csv.contains(",3.4200,1.2700,-1.8700,1.2000,"), csv)
        XCTAssertTrue(csv.contains(",1.5000,2.7000,-0.2500,0.6000,0.6000,"), csv)
    }

    #if os(macOS)
    /// Locale.current cannot be changed inside a running process, so this relaunches this test
    /// class in a child xctest process whose locale is forced to de_DE through the
    /// `-AppleLocale` argument, and compares its output with ours byte for byte.
    func testOutputIsIdenticalWhenTheProcessLocaleIsGerman() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CSVExporterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outputURL = folder.appendingPathComponent("child.csv")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [
            // xctest requires the bundle path last, so the locale argument goes first.
            "xctest", "-AppleLocale", "de_DE",
            "-XCTest", "IndoorAirMapperCoreTests.CSVExporterTests/testChildProcessWritesLocaleProbe",
            Bundle(for: Self.self).bundlePath
        ]
        var environment = ProcessInfo.processInfo.environment
        environment[Self.childOutputKey] = outputURL.path
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let child = try String(contentsOf: outputURL, encoding: .utf8)
        let marker = "locale=de_DE\n"
        XCTAssertTrue(child.hasPrefix(marker), "child did not run under de_DE: \(child.prefix(40))")
        XCTAssertEqual(String(child.dropFirst(marker.count)), try localeProbeCSV())
    }
    #endif

    private static let childOutputKey = "IAM_CSV_LOCALE_CHILD_OUTPUT"

    /// Does nothing in a normal run. It only writes output when launched as the child of
    /// testOutputIsIdenticalWhenTheProcessLocaleIsGerman.
    func testChildProcessWritesLocaleProbe() throws {
        guard let path = ProcessInfo.processInfo.environment[Self.childOutputKey] else { return }
        let body = "locale=\(Locale.current.identifier)\n" + (try localeProbeCSV())
        try body.write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func localeProbeCSV() throws -> String {
        CSVExporter.samplersCSV(roomID: roomID, samplers: [try sampler(notes: "1,5 m from door")], floorY: 0.07)
            + CSVExporter.hvacCSV(roomID: roomID, hvac: [try hvac()])
    }
}
