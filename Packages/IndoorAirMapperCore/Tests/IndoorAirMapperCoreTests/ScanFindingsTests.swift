import XCTest
import simd
@testable import IndoorAirMapperCore

/// A small problem after a scan does not frighten, and going on is the default.
///
/// The owner: "if there are yellow errors that aren't that big of a deal like the wall off
/// can we please have save be the default and not freak out users if it's not that big of a
/// problem". The owner's scan of the room "Example" was called suspect for the height of the floor
/// (97 samples, 0.357 m under the floor of the room model) while all four wall directions had
/// 0.75 to 0.84 of their samples on their walls.
final class ScanFindingsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    // MARK: - The owner's three scans, as their files have them

    private func stored(_ json: String) throws -> ScanAlignmentResult {
        try JSONDecoder().decode(ScanAlignmentResult.self, from: Data(json.utf8))
    }

    private func bath() throws -> ScanAlignmentResult {
        try stored(#"""
        {"agreeingCount":706,"anchorSampleCount":0,"depthSampleCount":1809,"directions":[
        {"agreeingCount":166,"facingDegrees":66.44110228340591,"sampleCount":184},
        {"agreeingCount":224,"facingDegrees":156.44111161807325,"sampleCount":282},
        {"agreeingCount":80,"facingDegrees":246.44111093482792,"sampleCount":277},
        {"agreeingCount":236,"facingDegrees":336.4411134393061,"sampleCount":241}],
        "facingNoWallCount":45,"floorOffsetMeters":0.007873773574829102,"floorSampleCount":218,
        "furnitureSampleCount":108,"ignoredSampleCount":607,"medianDistanceMeters":0.019818216562271118,
        "reason":"wallsDoNotMatch","ruleVersion":2,"sampleCount":984,"verdict":"suspect","wallDirectionCount":2}
        """#)
    }

    private func guest() throws -> ScanAlignmentResult {
        try stored(#"""
        {"agreeingCount":2094,"anchorSampleCount":0,"depthSampleCount":3968,"directions":[
        {"agreeingCount":214,"facingDegrees":28.9,"sampleCount":247},{"agreeingCount":581,"facingDegrees":118.9,"sampleCount":646},
        {"agreeingCount":625,"facingDegrees":208.9,"sampleCount":739},{"agreeingCount":674,"facingDegrees":298.9,"sampleCount":695}],
        "facingNoWallCount":93,"floorOffsetMeters":0.20211106538772583,"floorSampleCount":7,"furnitureSampleCount":396,
        "ignoredSampleCount":1634,"medianDistanceMeters":0.019550010561943054,"reason":"floorHeightDoesNotMatch",
        "ruleVersion":2,"sampleCount":2327,"verdict":"suspect","wallDirectionCount":2}
        """#)
    }

    private func example() throws -> ScanAlignmentResult {
        try stored(#"""
        {"agreeingCount":892,"anchorSampleCount":0,"depthSampleCount":2477,"directions":[
        {"agreeingCount":226,"facingDegrees":32.53196562052812,"isCluttered":false,"sampleCount":278},
        {"agreeingCount":222,"facingDegrees":302.53196994623914,"isCluttered":false,"sampleCount":295},
        {"agreeingCount":225,"facingDegrees":212.53196744176097,"isCluttered":false,"sampleCount":299},
        {"agreeingCount":219,"facingDegrees":122.53196812500629,"isCluttered":false,"sampleCount":262}],
        "facingNoWallCount":87,"floorFoundMeters":-0.35728025436401367,"floorOffsetMeters":0.35728025436401367,
        "floorSampleCount":97,"floorWasJudged":true,"furnitureSampleCount":126,"ignoredSampleCount":1246,
        "medianDistanceMeters":0.01950642466545105,"reason":"floorHeightDoesNotMatch","ruleVersion":2,
        "sampleCount":1134,"underFloorSampleCount":0,"verdict":"suspect","wallDirectionCount":2}
        """#)
    }

    private func document(_ result: ScanAlignmentResult, notChecked: ScanAlignmentNotCheckedReason? = nil) -> ScanAlignmentDocument {
        ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: result, notChecked: notChecked)
    }

    private func screen(_ result: ScanAlignmentResult) -> ScanCompletionScreen {
        ScanCompletionScreen.of(
            choiceError: nil, verdict: result.verdict, notChecked: nil, result: result,
            positionIsConfirmed: true, canCheckPosition: true, warnings: []
        )
    }

    func testTheBathHasOneClutteredWallAndNothingOnTheFirstView() throws {
        let result = try bath()
        XCTAssertEqual(ScanFindings.today(of: result), [.clutteredWall])
        XCTAssertEqual(ScanFindings.kindToday(of: result), .small)
        XCTAssertTrue(document(result).allowsPlacement, "nothing is asked")
        let shown = screen(result)
        XCTAssertNil(shown.notices.headline)
        XCTAssertEqual(shown.notices.more.map(\.text), [ScanRules.clutteredWallNote])
        XCTAssertEqual(shown.actions, [.continueToAnnotation, .done])
        XCTAssertEqual(shown.actionsUnderMore, [.scanAgain])
    }

    func testRoomBHasAFloorThatWasHardlySeenAndNothingOnTheFirstView() throws {
        let result = try guest()
        XCTAssertEqual(ScanFindings.today(of: result), [.floorNotJudged])
        XCTAssertEqual(ScanFindings.kindToday(of: result), .small)
        XCTAssertTrue(document(result).allowsPlacement)
        let shown = screen(result)
        XCTAssertNil(shown.notices.headline)
        XCTAssertEqual(shown.notices.more.map(\.text), [ScanRules.floorNotJudgedNote])
        XCTAssertEqual(shown.actions, [.continueToAnnotation, .done])
    }

    func testTheExampleRoomHasAFloorThatWasReadElsewhereAndNothingOnTheFirstView() throws {
        let result = try example()
        XCTAssertEqual(ScanFindings.today(of: result), [.floorHeightDoesNotMatch])
        XCTAssertEqual(ScanFindings.kindToday(of: result), .small)
        XCTAssertTrue(document(result).allowsPlacement)
        XCTAssertNil(ScanRules.placementBlockMessage(for: document(result)))
        let shown = screen(result)
        XCTAssertNil(shown.notices.headline)
        XCTAssertEqual(shown.notices.more, [ScanCompletionNotice(text: ScanRules.floorHeightNote, kind: .note)])
        XCTAssertEqual(
            ScanRules.floorHeightNote,
            "The floor height couldn't be read well, so heights above the floor come from the room model."
        )
        XCTAssertEqual(shown.actions, [.continueToAnnotation, .done])
        XCTAssertEqual(shown.actionsUnderMore, [.scanAgain])
    }

    func testTheVerdictOfTheFileStaysWhatTheCheckFound() throws {
        let result = try example()
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
        XCTAssertEqual(ScanAlignmentCheck.verdictToday(of: result), .suspect)
        XCTAssertNil(result.findingKind, "the file was written before the kind existed")
    }

    // MARK: - Live

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    private func walls(_ model: RoomGeometry, perWall: Int = 60, skipping: (RoomSurface) -> Bool = { _ in false }) -> [ScanAlignmentSample] {
        model.surfaces.filter { $0.kind == .wall && !skipping($0) }.flatMap { wall -> [ScanAlignmentSample] in
            var inward = wall.worldNormal
            if simd_dot(inward, viewpoint - wall.transform.position) < 0 { inward = -inward }
            return (0..<perWall).map { index -> ScanAlignmentSample in
                let along = (Float(index % 20) + 0.5) / 20 - 0.5
                let world = wall.transform.simdMatrix * SIMD4<Float>(along * wall.dimensions.x * 0.9, Float(index / 20) * 0.2 - 0.3, 0, 1)
                return ScanAlignmentSample(position: SIMD3(world.x, world.y, world.z), normal: inward, source: .depth, viewpoint: viewpoint)
            }
        }
    }

    private func level(_ count: Int, at height: Float, _ model: RoomGeometry) -> [ScanAlignmentSample] {
        (0..<count).map { index in
            let angle = Float(index) / Float(max(count, 1)) * 2 * .pi
            return ScanAlignmentSample(
                position: SIMD3(cos(angle) * 1.2, (model.floorY ?? 0) + height + Float(index % 5) * 0.004, sin(angle) * 1.2),
                normal: up, source: .depth, viewpoint: viewpoint
            )
        }
    }

    private func moved(_ samples: [ScanAlignmentSample], by shift: SIMD3<Float> = .zero, turnedDegrees: Float = 0) -> [ScanAlignmentSample] {
        let turn = simd_quatf(angle: turnedDegrees * .pi / 180, axis: up)
        return samples.map {
            ScanAlignmentSample(
                position: turn.act($0.position) + shift, normal: $0.normal.map { turn.act($0) }, source: .depth,
                viewpoint: $0.viewpoint.map { turn.act($0) + shift }
            )
        }
    }

    func testAScanThatIsFineHasNoFinding() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(60, at: 0, model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertNil(result.findingKind)
        XCTAssertEqual(ScanFindings.today(of: result), [])
        XCTAssertTrue(result.passes)
        XCTAssertEqual(screen(result).actions, [.continueToAnnotation, .done])
        XCTAssertEqual(screen(result).actionsUnderMore, [])
        XCTAssertTrue(screen(result).notices.isEmpty)
    }

    func testAFloorThatIsReadUnderTheFloorOfTheModelIsSmallWhenTheWallsAreFine() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: walls(model) + level(97, at: -0.357, model), geometry: model)
        XCTAssertEqual(result.verdict, .suspect, "the record says what was found")
        XCTAssertEqual(result.reason, .floorHeightDoesNotMatch)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(ScanFindings.today(of: result), [.floorHeightDoesNotMatch])
    }

    func testAShiftOf35CentimetersStaysSerious() {
        let model = classroom()
        let samples = moved(walls(model) + level(60, at: 0, model), by: SIMD3(0.35, 0, 0))
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
        XCTAssertEqual(ScanFindings.today(of: result), [.wallsDoNotMatch])
        XCTAssertFalse(document(result).allowsPlacement)
        let shown = screen(result)
        XCTAssertEqual(shown.notices.headline, ScanCompletionNotice(text: ScanRules.alignmentSuspectMessage, kind: .alignment))
        XCTAssertEqual(shown.actions, [.scanAgain, .continueAnyway, .done])
        XCTAssertEqual(shown.actionsUnderMore, [])
    }

    func testATurnOfTenDegreesStaysSerious() {
        let model = classroom()
        for degrees: Float in [10, -10] {
            let result = ScanAlignmentCheck.evaluate(samples: moved(walls(model) + level(60, at: 0, model), turnedDegrees: degrees), geometry: model)
            XCTAssertEqual(result.findingKind, .serious, "\(degrees)")
            XCTAssertFalse(result.passes)
        }
    }

    func testAShiftWithAFloorThatDoesNotMatchIsSerious() {
        // A small finding next to a serious one does not make the serious one small.
        let model = classroom()
        let samples = moved(walls(model) + level(97, at: -0.357, model), by: SIMD3(0.35, 0, 0))
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
    }

    func testAFloorAloneWithoutWallsIsNotSmall() {
        // A finding is small only when the walls pass.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: level(97, at: -0.357, model), geometry: model)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
        XCTAssertEqual(ScanFindings.today(of: result), [.wallsNotChecked])
    }

    func testAWallThatWasHardlySeenIsSmall() {
        let model = classroom()
        let wallsOfModel = model.surfaces.filter { $0.kind == .wall }
        let one = wallsOfModel[0]
        // Three samples of one wall: too few to judge it.
        let few = Array(walls(model, perWall: 60) { $0.id != one.id }.prefix(0)) + walls(model, perWall: 3) { $0.id != one.id }
        let others = walls(model, perWall: 60) { $0.id == one.id }
        let result = ScanAlignmentCheck.evaluate(samples: others + few + level(60, at: 0, model), geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.wallDirectionsHardlySeenCount, 1)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertEqual(ScanFindings.today(of: result), [.wallHardlySeen])
        XCTAssertEqual(screen(result).notices.more.map(\.text), [ScanRules.wallHardlySeenNote])
        XCTAssertNil(screen(result).notices.headline)
    }

    // MARK: - The table of reasons and kinds

    func testEveryFindingHasItsKind() {
        let table: [ScanFinding: ScanFindingKind] = [
            .wallsDoNotMatch: .serious, .wallsNotChecked: .serious, .wallsOnOneSideOnly: .serious,
            .noDepthData: .serious, .placeLostAtTheEnd: .serious, .simulatedCapture: .serious,
            .floorHeightChanged: .serious,
            .clutteredWall: .small, .wallHardlySeen: .small, .floorHeightDoesNotMatch: .small,
            .floorNotJudged: .small, .noFloorInModel: .small,
        ]
        XCTAssertEqual(Set(table.keys), Set(ScanFinding.allCases), "a new finding needs a line in this table")
        for finding in ScanFinding.allCases {
            XCTAssertEqual(finding.kind, table[finding], finding.rawValue)
        }
    }

    func testEveryReasonOfTheCheckHasItsFinding() {
        let whenTheWallsPass: [ScanAlignmentReason: ScanFinding] = [
            .wallsDoNotMatch: .clutteredWall, .floorHeightDoesNotMatch: .floorHeightDoesNotMatch,
            // Of a position check: serious also while the walls pass. Walls do not show a
            // shift in height.
            .floorHeightChanged: .floorHeightChanged,
            .tooFewFloorSamples: .floorNotJudged, .noFloorInModel: .noFloorInModel,
            .tooFewWallSamples: .wallsNotChecked, .tooFewWallDirections: .wallsOnOneSideOnly, .noDepthData: .noDepthData,
        ]
        let whenTheyDoNot: [ScanAlignmentReason: ScanFinding] = [
            .wallsDoNotMatch: .wallsDoNotMatch, .floorHeightDoesNotMatch: .wallsNotChecked,
            .floorHeightChanged: .floorHeightChanged,
            .tooFewFloorSamples: .wallsNotChecked, .noFloorInModel: .wallsNotChecked,
            .tooFewWallSamples: .wallsNotChecked, .tooFewWallDirections: .wallsOnOneSideOnly, .noDepthData: .noDepthData,
        ]
        XCTAssertEqual(Set(whenTheWallsPass.keys), Set(ScanAlignmentReason.allCases), "a new reason needs a line in this table")
        XCTAssertEqual(Set(whenTheyDoNot.keys), Set(ScanAlignmentReason.allCases))
        for reason in ScanAlignmentReason.allCases {
            XCTAssertEqual(ScanFindings.finding(for: reason, wallsPass: true), whenTheWallsPass[reason], reason.rawValue)
            XCTAssertEqual(ScanFindings.finding(for: reason, wallsPass: false), whenTheyDoNot[reason], reason.rawValue)
            // Nothing is small while the walls do not pass.
            XCTAssertEqual(ScanFindings.finding(for: reason, wallsPass: false).kind, .serious, reason.rawValue)
        }
        XCTAssertEqual(ScanAlignmentNotCheckedReason.allCases.map(ScanFindings.finding(for:)), [.placeLostAtTheEnd, .simulatedCapture])
    }

    func testAScanThatWasNotCheckedIsSerious() {
        let unchecked = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)
        XCTAssertEqual(ScanFindings.today(of: unchecked.result, notChecked: .frameNotHeld), [.placeLostAtTheEnd])
        XCTAssertFalse(unchecked.allowsPlacement)
    }

    func testOneSeriousFindingMakesTheKindSerious() {
        XCTAssertNil(ScanFindings.kind(of: []))
        XCTAssertEqual(ScanFindings.kind(of: [.clutteredWall, .floorNotJudged]), .small)
        XCTAssertEqual(ScanFindings.kind(of: [.clutteredWall, .wallsDoNotMatch]), .serious)
    }

    // MARK: - The position check

    func testAPositionCheckWithOnlySmallFindingsPasses() {
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: walls(model) + level(97, at: -0.357, model), geometry: model)
        let rule = ScanAlignmentRule.forThePositionCheck(after: scan)
        let offFloor = ScanAlignmentCheck.evaluate(samples: walls(model) + level(40, at: -0.3, model), geometry: model, rule: rule)
        XCTAssertEqual(offFloor.findingKind, .small)
        XCTAssertEqual(FrameVerificationRules.step(result: offFloor, elapsedSeconds: 2), .passed)
        XCTAssertEqual(FrameVerificationRules.step(result: offFloor, elapsedSeconds: 1), .keepSampling, "not before the least time")
        // Changed with build 79: a floor not seen is small in the check of a scan only. Walls can't
        // show a shift in height, so the position check keeps looking (`FloorlessPositionCheckTests`).
        let noFloor = ScanAlignmentCheck.evaluate(samples: walls(model), geometry: model, rule: rule)
        XCTAssertEqual(ScanFindings.today(of: noFloor, wallsPass: true), [.floorNotJudged])
        XCTAssertEqual(noFloor.findingKind, .serious)
        XCTAssertEqual(FrameVerificationRules.step(result: noFloor, elapsedSeconds: 2), .keepSampling)
    }

    func testAPositionCheckWithAFrameThatIsOffSidewaysFails() {
        let model = classroom()
        let rule = ScanAlignmentRule.forThePositionCheck(after: nil)
        // The shift of the first field finding: 1.16 m to the side and 0.46 m down.
        let samples = moved(walls(model) + level(60, at: 0, model), by: SIMD3(1.16, -0.46, 0))
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model, rule: rule)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 2), .keepSampling)
        XCTAssertEqual(FrameVerificationRules.step(result: result, elapsedSeconds: 10), .failed)
    }

    // MARK: - The file and the export

    func testTheKindIsWrittenToTheFileAndAbsentWithoutAFinding() throws {
        let model = classroom()
        let small = ScanAlignmentCheck.evaluate(samples: walls(model) + level(97, at: -0.357, model), geometry: model)
        let text = String(decoding: try JSONEncoder().encode(small), as: UTF8.self)
        XCTAssertTrue(text.contains("\"findingKind\":\"small\""), text)
        XCTAssertEqual(try JSONDecoder().decode(ScanAlignmentResult.self, from: Data(text.utf8)), small)

        let fine = ScanAlignmentCheck.evaluate(samples: walls(model) + level(60, at: 0, model), geometry: model)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(fine), as: UTF8.self).contains("findingKind"))
    }

    func testTheManifestOfTheExportHasTheKind() throws {
        var room = ExportManifestRoom(
            roomID: UUID(), roomName: "Example", folder: "example", files: [], hasUSDZ: true, geometrySource: .roomPlan,
            samplerCount: 0, hvacCount: 0, photoCount: 0, alignmentVerdict: .suspect
        )
        room.alignmentFindingKind = ScanFindings.kindToday(of: try example())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(room)) as? [String: Any])
        XCTAssertEqual(json["alignmentFindingKind"] as? String, "small")
        room.alignmentFindingKind = nil
        let without = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(room)) as? [String: Any])
        XCTAssertTrue(without["alignmentFindingKind"] is NSNull)
    }

    func testTheReadmeExplainsTheKind() {
        let readme = ExportReadme.text(projectName: "Engineering 214", appVersion: "1.0-test", exportedAt: now)
        XCTAssertTrue(readme.contains("findingKind"))
        XCTAssertTrue(readme.contains("alignmentFindingKind"))
    }

    // MARK: - Where the floor samples lie

    func testTheResultSaysWhereTheFloorSamplesLie() {
        let model = classroom()
        let samples = walls(model) + level(97, at: -0.357, model) + level(300, at: 0, model) + level(80, at: 0.74, model)
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: model)
        // Changed with task 91. Before, the 97 samples at -0.357 m were the lowest level with
        // 20 samples and so the floor (found -0.349, lowest -0.357, highest -0.341), although
        // 300 lay at the floor of the room model. Steps going down and the reflections of a
        // glossy floor lie lower and are real, so now the level at the floor of the room model
        // is the floor whenever it has 20 samples, and the lower level is counted under it.
        XCTAssertEqual(result.floorFoundMeters ?? 1, 0.008, accuracy: 0.01)
        XCTAssertEqual(result.floorLowestMeters ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(result.floorHighestMeters ?? 1, 0.016, accuracy: 0.001)
        XCTAssertEqual(result.underFloorSampleCount, 97)
        XCTAssertEqual(result.samplesAtModelFloorCount, 300)
        XCTAssertEqual(
            ScanAlignmentCheck.upFacingHeights(of: samples, geometry: model),
            [ScanHeightBand(fromMeters: -0.4, count: 97), ScanHeightBand(fromMeters: 0, count: 300), ScanHeightBand(fromMeters: 0.7, count: 80)]
        )
    }

    // MARK: - The words of the first view

    func testNoWordOfAlarmOnTheFirstViewOfAScanWithSmallFindings() throws {
        for result in [try bath(), try guest(), try example()] {
            let shown = screen(result)
            let firstView = [shown.notices.headline?.text].compactMap { $0 } + shown.actions.map(\.title)
            for text in firstView {
                for word in ["warning", "problem", "error", "suspect", "scan again", "rescan", "anyway"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                }
            }
        }
    }

    func testTheLinesUnderMoreArePlain() {
        let lines = [
            ScanRules.clutteredWallNote, ScanRules.wallHardlySeenNote, ScanRules.floorHeightNote,
            ScanRules.floorNotJudgedNote, ScanRules.noFloorInModelNote,
        ]
        XCTAssertEqual(Set(lines).count, lines.count)
        for finding in ScanFinding.allCases where finding.kind == .small {
            XCTAssertTrue(lines.contains(ScanRules.note(for: finding) ?? ""), finding.rawValue)
        }
        for finding in ScanFinding.allCases where finding.kind == .serious {
            XCTAssertNil(ScanRules.note(for: finding), finding.rawValue)
        }
        for line in lines {
            for word in ["warning", "problem", "error", "suspect", "scan again", "rescan", "tracking", "frame", "coordinate", "\u{2014}", "\u{2013}", "!"] {
                XCTAssertFalse(line.lowercased().contains(word), "\"\(word)\" in: \(line)")
            }
        }
    }
}
