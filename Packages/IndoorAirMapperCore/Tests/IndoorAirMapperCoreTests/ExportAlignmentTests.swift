import XCTest
@testable import IndoorAirMapperCore

/// The result of the scan alignment check in an export: the file itself, the manifest fields,
/// the warnings of the validation, and the README.
final class ExportAlignmentTests: ExportServiceTestCase {
    private let checkedAt = Date(timeIntervalSince1970: 1_790_000_000)

    /// The synthetic project with its room turned into a RoomPlan scan (which needs room.usdz).
    private func makeScannedProject(_ store: ProjectStore) async throws -> (Project, RoomRecord) {
        var (project, room) = try await makeSyntheticProject(store)
        room.geometrySource = .roomPlan
        room.scanStatus = .complete
        try await store.saveRoom(room)
        try await store.saveArtifact(Data("usdz".utf8), kind: .usdz, projectID: project.id, roomID: room.id)
        project = try await store.loadProject(id: project.id)
        room = try await store.loadRoom(projectID: project.id, roomID: room.id)
        return (project, room)
    }

    private func saveAlignment(
        _ verdict: ScanAlignmentVerdict,
        userOverride: Bool = false,
        acknowledgedUnchecked: Bool = false,
        store: ProjectStore,
        project: Project,
        room: RoomRecord
    ) async throws -> ScanAlignmentDocument {
        let result = ScanAlignmentResult(sampleCount: 60, agreeingCount: verdict == .aligned ? 21 : 0, ignoredSampleCount: 25, medianDistanceMeters: 0.04, verdict: verdict)
        let document = ScanAlignmentDocument(
            roomID: room.id,
            checkedAt: checkedAt,
            result: result,
            userOverride: userOverride,
            acknowledgedUnchecked: acknowledgedUnchecked
        )
        try await store.saveArtifact(try JSONCoding.encoder().encode(document), kind: .scanAlignment, projectID: project.id, roomID: room.id)
        return document
    }

    private func manifestRoom(_ result: ExportResult) throws -> [String: Any] {
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        return try XCTUnwrap(rooms.first)
    }

    private func check(_ name: String, in result: ExportResult) -> ExportCheck? {
        result.report.checks.first { $0.name == name }
    }

    // MARK: - The file and the manifest

    func testTheAlignmentFileIsCopiedAndTheManifestNamesTheVerdict() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        let document = try await saveAlignment(.aligned, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        let exported = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: try entry(result, "rooms/room-214/scan-alignment.json"))
        XCTAssertEqual(exported, document)
        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "aligned")
        XCTAssertEqual(manifest["alignmentUserOverride"] as? Bool, false)
        XCTAssertEqual(manifest["alignmentAcknowledgedUnchecked"] as? Bool, false)
        let files = try XCTUnwrap(manifest["files"] as? [[String: Any]])
        XCTAssertTrue(files.contains { $0["path"] as? String == "scan-alignment.json" })
        XCTAssertTrue(result.report.passed)
        XCTAssertNil(check(ExportCheckNames.alignmentNotRecorded, in: result))
        XCTAssertNil(check(ExportCheckNames.alignmentOverridden, in: result))
    }

    func testTheManifestShowsTheChoicesOfTheUser() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        _ = try await saveAlignment(.insufficientData, acknowledgedUnchecked: true, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "insufficientData")
        XCTAssertEqual(manifest["alignmentUserOverride"] as? Bool, false)
        XCTAssertEqual(manifest["alignmentAcknowledgedUnchecked"] as? Bool, true)
        XCTAssertNil(check(ExportCheckNames.alignmentOverridden, in: result))
    }

    func testARoomWithoutTheFileHasANullVerdict() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertTrue(manifest.keys.contains("alignmentVerdict"))
        XCTAssertTrue(manifest["alignmentVerdict"] is NSNull)
        XCTAssertEqual(manifest["alignmentUserOverride"] as? Bool, false)
        XCTAssertEqual(manifest["alignmentAcknowledgedUnchecked"] as? Bool, false)
    }

    // MARK: - Warnings of the validation

    func testAScannedRoomWithoutTheFileGivesAWarningThatNamesTheRoom() async throws {
        let store = makeStore()
        let (project, _) = try await makeScannedProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "older scans have no alignment file, the export must still succeed")
        let warning = try XCTUnwrap(check(ExportCheckNames.alignmentNotRecorded, in: result))
        XCTAssertTrue(warning.passed)
        XCTAssertTrue(warning.detail?.contains("Room 214") == true, warning.detail ?? "no detail")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: warning), .warning)
    }

    func testDemonstrationDataWithoutTheFileGivesNoWarning() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertNil(check(ExportCheckNames.alignmentNotRecorded, in: result))
    }

    func testASuspectScanThatTheUserOverrodeGivesAWarningThatNamesTheRoom() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        _ = try await saveAlignment(.suspect, userOverride: true, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        let warning = try XCTUnwrap(check(ExportCheckNames.alignmentOverridden, in: result))
        XCTAssertTrue(warning.passed)
        XCTAssertTrue(warning.detail?.contains("Room 214") == true, warning.detail ?? "no detail")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: warning), .warning)
        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "suspect")
        XCTAssertEqual(manifest["alignmentUserOverride"] as? Bool, true)
        XCTAssertNil(check(ExportCheckNames.alignmentNotRecorded, in: result))
    }

    func testASuspectScanWithoutAnOverrideGivesNoOverrideWarning() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        _ = try await saveAlignment(.suspect, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertNil(check(ExportCheckNames.alignmentOverridden, in: result))
        XCTAssertEqual(try manifestRoom(result)["alignmentVerdict"] as? String, "suspect")
    }

    func testAnAlignmentFileThatCannotBeReadFailsTheExport() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        try await store.saveArtifact(Data("not json".utf8), kind: .scanAlignment, projectID: project.id, roomID: room.id)

        let details = await expectValidationFailure(makeService(store), projectID: project.id)

        XCTAssertTrue(details.contains { $0.contains("scan-alignment.json") }, "\(details)")
    }

    // MARK: - Row styles

    func testWarningNames() {
        XCTAssertEqual(ExportCheckNames.alignmentNotRecorded, "Scan alignment not recorded")
        XCTAssertEqual(ExportCheckNames.alignmentOverridden, "Scan alignment overridden")
    }

    func testTheAlignmentWarningsAreStyledAsWarningsOnlyWhenTheyPassed() {
        for name in [ExportCheckNames.alignmentNotRecorded, ExportCheckNames.alignmentOverridden] {
            XCTAssertEqual(ExportChecklistRowStyle.style(for: ExportCheck(name: name, passed: true, detail: "Room A")), .warning)
            XCTAssertEqual(ExportChecklistRowStyle.style(for: ExportCheck(name: name, passed: false, detail: "broken")), .failed)
        }
    }

    // MARK: - README

    func testTheReadmeExplainsAccuracyAndTheAlignmentCheck() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)

        let result = try await makeService(store).exportProject(id: project.id)
        let readme = try text(result, "README.txt")
        func flattened(_ value: String) -> String {
            value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        // The README has its own heading in capitals, the text below it is the section as it is.
        let section = ScanAccuracyNotes.exportReadmeSection()
        let body = section.drop { !$0.isNewline }
        XCTAssertTrue(section.hasPrefix("Position accuracy"))
        XCTAssertTrue(readme.contains("POSITION ACCURACY"))
        XCTAssertTrue(flattened(readme).contains(flattened(String(body))))
        for term in ["scan-alignment.json", "alignmentVerdict", "alignmentUserOverride", "alignmentAcknowledgedUnchecked", "aligned", "suspect", "insufficientData"] {
            XCTAssertTrue(readme.contains(term), "README does not mention \(term)")
        }
        XCTAssertTrue(flattened(readme).contains("positions in that room may not line up with the room model"))
        XCTAssertFalse(readme.contains("\u{2014}"))
    }
}
