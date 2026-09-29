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

    // MARK: - A scan with small findings only (task 39)

    /// The file of the owner's scan of the room "Example": called suspect for the height of
    /// the floor, with walls that agree, and he went on.
    private func saveTheScanOfTheExampleRoom(userOverride: Bool, store: ProjectStore, project: Project, room: RoomRecord) async throws {
        let result = ScanAlignmentResult(
            sampleCount: 1134, agreeingCount: 892, ignoredSampleCount: 1246, medianDistanceMeters: 0.0195, verdict: .suspect,
            floorSampleCount: 97, floorOffsetMeters: 0.357, floorWasJudged: true, floorFoundMeters: -0.357,
            reason: .floorHeightDoesNotMatch, wallDirectionCount: 2, depthSampleCount: 2477, facingNoWallCount: 87,
            ruleVersion: ScanAlignmentConstants.ruleVersion,
            directions: [
                ScanAlignmentDirection(facingDegrees: 32.5, sampleCount: 278, agreeingCount: 226),
                ScanAlignmentDirection(facingDegrees: 302.5, sampleCount: 295, agreeingCount: 222),
                ScanAlignmentDirection(facingDegrees: 212.5, sampleCount: 299, agreeingCount: 225),
                ScanAlignmentDirection(facingDegrees: 122.5, sampleCount: 262, agreeingCount: 219),
            ]
        )
        let document = ScanAlignmentDocument(roomID: room.id, checkedAt: checkedAt, result: result, userOverride: userOverride)
        try await store.saveArtifact(try JSONCoding.encoder().encode(document), kind: .scanAlignment, projectID: project.id, roomID: room.id)
    }

    func testTheExampleRoomIsNotListedAsARoomWhereTheUserWentOnAlthoughTheCheckFailed() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        try await saveTheScanOfTheExampleRoom(userOverride: true, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertNil(check(ExportCheckNames.alignmentOverridden, in: result), "by the check of today nothing failed in this room")
        let note = try XCTUnwrap(check(ExportCheckNames.scanNotes, in: result))
        XCTAssertTrue(note.passed)
        XCTAssertEqual(
            note.detail,
            "Room Room 214: The app could not read the height of the floor well. Heights above the floor come from the room model."
        )
        XCTAssertEqual(ExportChecklistRowStyle.style(for: note), .note)
        // The files say what they said: the record is not changed.
        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "suspect")
        XCTAssertEqual(manifest["alignmentUserOverride"] as? Bool, true)
        XCTAssertEqual(manifest["alignmentFindingKind"] as? String, "small")
    }

    func testARoomWithSmallFindingsHasItsNoteAlsoWhenNothingWasAsked() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        try await saveTheScanOfTheExampleRoom(userOverride: false, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        XCTAssertNotNil(check(ExportCheckNames.scanNotes, in: result))
        XCTAssertNil(check(ExportCheckNames.alignmentOverridden, in: result))
    }

    func testTheLinesOfTheCheckListNameNoWarning() {
        let lines = [
            ExportCheckNames.scanNotes, ExportCheckNames.scanNotesLine(room: "Example", findings: [.clutteredWall, .floorNotJudged]),
        ]
        for line in lines {
            for word in ["warning", "error", "problem", "suspect", "scan again", "rescan", "failed", "anyway"] {
                XCTAssertFalse(line.lowercased().contains(word), "\"\(word)\" in: \(line)")
            }
        }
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
        XCTAssertEqual(ExportChecklistRowStyle.style(for: warning), .note)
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
        XCTAssertEqual(ExportChecklistRowStyle.style(for: warning), .note)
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

    // MARK: - The verdict by the rule of today

    private func save(_ result: ScanAlignmentResult, store: ProjectStore, project: Project, room: RoomRecord) async throws {
        let document = ScanAlignmentDocument(roomID: room.id, checkedAt: checkedAt, result: result)
        try await store.saveArtifact(try JSONCoding.encoder().encode(document), kind: .scanAlignment, projectID: project.id, roomID: room.id)
    }

    func testTheExportWritesTheVerdictWhenScannedAndTheVerdictOfToday() async throws {
        // The numbers of "Porch (rescan)": called aligned by the rule of its time.
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        let porch = ScanAlignmentResult(sampleCount: 34, agreeingCount: 9, ignoredSampleCount: 0, medianDistanceMeters: 0.997, verdict: .aligned)
        try await save(porch, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "aligned", "what the scan said stays on record")
        XCTAssertEqual(manifest["alignmentVerdictByCurrentRule"] as? String, "suspect")
        XCTAssertEqual(manifest["alignmentRuleVersion"] as? Int, 1)
        XCTAssertEqual(manifest["alignmentCurrentRuleVersion"] as? Int, ScanAlignmentConstants.ruleVersion)
        // The file of the scan is exported as it is.
        let exported = try JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: try entry(result, "rooms/room-214/scan-alignment.json"))
        XCTAssertEqual(exported.result.verdict, .aligned)
    }

    func testAScanThatIsSuspectTodayGivesAWarningThatNamesTheRoom() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        let porch = ScanAlignmentResult(sampleCount: 34, agreeingCount: 9, ignoredSampleCount: 0, medianDistanceMeters: 0.997, verdict: .aligned)
        try await save(porch, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed)
        let warning = try XCTUnwrap(check(ExportCheckNames.alignmentFailsTodaysCheck, in: result))
        XCTAssertTrue(warning.passed)
        XCTAssertTrue(warning.detail?.contains("Room 214") == true, warning.detail ?? "no detail")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: warning), .note)
        XCTAssertEqual(ExportCheckNames.alignmentFailsTodaysCheck, "Scan alignment fails today's check")
    }

    func testAScanOfAnOlderRuleWithGoodNumbersIsCouldNotBeCheckedToday() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        let older = ScanAlignmentResult(sampleCount: 167, agreeingCount: 121, ignoredSampleCount: 0, medianDistanceMeters: 0.042, verdict: .aligned)
        try await save(older, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "aligned")
        XCTAssertEqual(manifest["alignmentVerdictByCurrentRule"] as? String, "insufficientData")
        XCTAssertNil(check(ExportCheckNames.alignmentFailsTodaysCheck, in: result))
        let note = try XCTUnwrap(check(ExportCheckNames.alignmentCheckedByOlderRule, in: result))
        XCTAssertTrue(note.passed)
        XCTAssertTrue(note.detail?.contains("Room 214") == true)
    }

    func testAScanThatPassesTodayHasTheSameVerdictTwice() async throws {
        let store = makeStore()
        let (project, room) = try await makeScannedProject(store)
        let today = ScanAlignmentResult(
            sampleCount: 160, agreeingCount: 120, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: .aligned,
            floorSampleCount: 40, floorOffsetMeters: 0.01, reason: nil, wallDirectionCount: 2, depthSampleCount: 200,
            ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        try await save(today, store: store, project: project, room: room)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertEqual(manifest["alignmentVerdict"] as? String, "aligned")
        XCTAssertEqual(manifest["alignmentVerdictByCurrentRule"] as? String, "aligned")
        XCTAssertEqual(manifest["alignmentRuleVersion"] as? Int, ScanAlignmentConstants.ruleVersion)
        XCTAssertNil(check(ExportCheckNames.alignmentFailsTodaysCheck, in: result))
        XCTAssertNil(check(ExportCheckNames.alignmentCheckedByOlderRule, in: result))
    }

    func testARoomWithoutTheFileHasNoVerdictOfTodayEither() async throws {
        let store = makeStore()
        let (project, _) = try await makeScannedProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        let manifest = try manifestRoom(result)
        XCTAssertTrue(manifest["alignmentVerdictByCurrentRule"] is NSNull)
        XCTAssertTrue(manifest["alignmentRuleVersion"] is NSNull)
        XCTAssertEqual(manifest["alignmentCurrentRuleVersion"] as? Int, ScanAlignmentConstants.ruleVersion)
    }

    func testTheReadmeExplainsTheTwoVerdicts() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let readme = try text(try await makeService(store).exportProject(id: project.id), "README.txt")
        for term in ["alignmentVerdictByCurrentRule", "alignmentRuleVersion", "alignmentCurrentRuleVersion"] {
            XCTAssertTrue(readme.contains(term), "README does not mention \(term)")
        }
    }

    // MARK: - The room screen

    func testTheRoomScreenSaysPlainlyWhatAnOlderScanIsWorth() {
        let roomID = UUID()
        func document(_ result: ScanAlignmentResult) -> ScanAlignmentDocument {
            ScanAlignmentDocument(roomID: roomID, checkedAt: checkedAt, result: result)
        }
        let porch = ScanAlignmentResult(sampleCount: 34, agreeingCount: 9, ignoredSampleCount: 0, medianDistanceMeters: 0.997, verdict: .aligned)
        XCTAssertEqual(
            ScanRules.olderScanNote(for: document(porch), positionWasConfirmedInThisSession: false),
            "The room model of this scan may not line up with the positions. Look at them in Review in 3D."
        )
        let older = ScanAlignmentResult(sampleCount: 167, agreeingCount: 121, ignoredSampleCount: 0, medianDistanceMeters: 0.042, verdict: .aligned)
        XCTAssertEqual(ScanRules.olderScanNote(for: document(older), positionWasConfirmedInThisSession: false), ScanRules.olderCheckNote)
        let today = ScanAlignmentResult(
            sampleCount: 160, agreeingCount: 120, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: .aligned,
            floorSampleCount: 40, floorOffsetMeters: 0.01, reason: nil, wallDirectionCount: 2, depthSampleCount: 200,
            ruleVersion: ScanAlignmentConstants.ruleVersion
        )
        XCTAssertNil(ScanRules.olderScanNote(for: document(today), positionWasConfirmedInThisSession: false))
        XCTAssertNil(ScanRules.olderScanNote(for: nil, positionWasConfirmedInThisSession: false))
        XCTAssertNil(ScanRules.olderScanNote(for: document(porch), positionWasConfirmedInThisSession: true))
        // A scan that was suspect already said so on its own screen.
        var suspect = porch
        suspect.verdict = .suspect
        XCTAssertNil(ScanRules.olderScanNote(for: document(suspect), positionWasConfirmedInThisSession: false))
    }

    // MARK: - Row styles

    func testWarningNames() {
        XCTAssertEqual(ExportCheckNames.alignmentNotRecorded, "Scan alignment not recorded")
        XCTAssertEqual(ExportCheckNames.alignmentOverridden, "Scan alignment overridden")
    }

    func testTheAlignmentWarningsAreStyledAsWarningsOnlyWhenTheyPassed() {
        for name in [ExportCheckNames.alignmentNotRecorded, ExportCheckNames.alignmentOverridden] {
            XCTAssertEqual(ExportChecklistRowStyle.style(for: ExportCheck(name: name, passed: true, detail: "Room A")), .note)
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
