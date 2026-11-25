import XCTest
@testable import IndoorAirMapperCore

/// Audit STORE-6: the export writes several internal types as they are (`AnnotationProvenance`, `RoomGeometry`,
/// `RoomLocation`, the CO2 sessions and more), so a new field on one of them changed the export with no doc change
/// (`provenance.suggestion` got in that way). One test per exported file pins every key it holds, as a path
/// (`samplers[].provenance.suggestion.guidanceName`), and every key name must be in docs/EXPORT-FORMAT.md. A new
/// field fails here until the list and the doc are updated.
///
/// The project is the demo classroom with a sampler placed from a suggestion, so the optional keys are there too.
final class ExportKeySetTests: ExportServiceTestCase {
    static let room = "rooms/classroom-101/"

    // MARK: - The files at the top

    func testManifestKeys() async throws {
        try await assertKeys(of: "manifest.json", Self.manifest)
    }

    func testProjectKeys() async throws {
        try await assertKeys(of: "project.json", Self.project)
    }

    func testHVACAnswersKeys() async throws {
        try await assertKeys(of: "hvac-answers.json", Self.hvacAnswers)
    }

    // MARK: - The files of a room

    func testRoomKeys() async throws {
        try await assertKeys(of: Self.room + "room.json", Self.roomFile)
    }

    func testAnnotationsKeys() async throws {
        try await assertKeys(of: Self.room + "annotations.json", Self.annotations)
    }

    func testAirflowKeys() async throws {
        try await assertKeys(of: Self.room + "airflow.json", Self.airflow)
    }

    func testRoomGeometryKeys() async throws {
        try await assertKeys(of: Self.room + "room-geometry.json", Self.roomGeometry)
    }

    func testOpeningStatesKeys() async throws {
        try await assertKeys(of: Self.room + "opening-states.json", Self.openingStates)
    }

    func testCO2SessionsKeys() async throws {
        try await assertKeys(of: Self.room + "co2-sessions.json", Self.co2Sessions)
        // Review of task 98: the steady clock mark stays on the iPad, though the saved session has one.
        XCTAssertFalse(Self.co2Sessions.contains { $0.hasSuffix("startClock") || $0.contains("startClock.") })
        XCTAssertTrue(Self.co2Sessions.contains("sessions[].clockMovedSeconds"))
    }

    func testVentMovesKeys() async throws {
        try await assertKeys(of: Self.room + "vent-moves.json", Self.ventMoves)
    }

    // MARK: - The CSV files' columns

    func testSamplersColumns() async throws {
        try await assertColumns(of: Self.room + "samplers.csv", Self.samplersColumns)
    }

    func testHVACColumns() async throws {
        try await assertColumns(of: Self.room + "hvac.csv", Self.hvacColumns)
    }

    func testOpeningStatesColumns() async throws {
        try await assertColumns(of: Self.room + "opening-states.csv", Self.openingStatesColumns)
    }

    func testCO2ReadingsColumns() async throws {
        try await assertColumns(of: Self.room + "co2-readings.csv", Self.co2ReadingsColumns)
    }

    // MARK: - The doc

    /// Every key name of every pinned list is named in EXPORT-FORMAT.md (in backticks), so a list can't be updated
    /// without the doc.
    func testEveryKeyIsInTheExportFormatDoc() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        url.appendPathComponent("docs/EXPORT-FORMAT.md")
        guard FileManager.default.fileExists(atPath: url.path) else { throw ReleaseSkipRules.cannotRun("docs/EXPORT-FORMAT.md is not next to the package") }
        let doc = try String(contentsOf: url, encoding: .utf8)
        let lists: [Set<String>] = [Self.manifest, Self.project, Self.hvacAnswers, Self.roomFile, Self.annotations, Self.airflow, Self.roomGeometry,
                                    Self.openingStates, Self.co2Sessions, Self.ventMoves]
        // Every word written in backticks (`{x, y, z}` and `"transform": {"matrix": [16 numbers]}` name their keys too).
        var named: Set<String> = []
        for (index, part) in doc.components(separatedBy: "`").enumerated() where index % 2 == 1 {
            for word in part.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted) where !word.isEmpty {
                named.insert(word)
            }
        }
        let missing = Set(lists.flatMap { $0 }.map(Self.leafName)).subtracting(named).sorted()
        XCTAssertEqual(missing, [], "name these keys in docs/EXPORT-FORMAT.md")
        // The CSV files' header lines are in the doc as they are.
        for columns in [Self.samplersColumns, Self.hvacColumns, Self.openingStatesColumns, Self.co2ReadingsColumns] {
            XCTAssertTrue(doc.contains(columns.joined(separator: ",")), columns.joined(separator: ","))
        }
    }

    // MARK: - Helpers

    /// "samplers[].provenance.suggestion.guidanceName" gives "guidanceName"; "transform[]" gives "transform".
    static func leafName(_ path: String) -> String {
        String(path.split(separator: ".").last ?? "").replacingOccurrences(of: "[]", with: "")
    }

    /// Every key path of a JSON value. An array's items share one path with "[]"; an array of plain values is one
    /// path ending in "[]".
    static func keyPaths(of value: Any, prefix: String = "") -> Set<String> {
        if let object = value as? [String: Any] {
            var paths: Set<String> = []
            for (key, child) in object {
                let path = prefix.isEmpty ? key : prefix + "." + key
                paths.insert(path)
                paths.formUnion(keyPaths(of: child, prefix: path))
            }
            return paths
        }
        if let array = value as? [Any] {
            var paths: Set<String> = []
            for item in array where item is [String: Any] || item is [Any] {
                paths.formUnion(keyPaths(of: item, prefix: prefix + "[]"))
            }
            return paths
        }
        return []
    }

    /// The demo classroom with every optional record filled in once, so the keys that are left out when empty are
    /// pinned too: a sampler placed from a suggestion, a vent with every optional fact, the room's location, an
    /// estimate of the air movement, a door change with a note, a vent moved into the room, the demo's CO2 reading
    /// (with a steady clock mark, which must not leave the iPad) and an answer about a vent.
    private func exportDemo() async throws -> ExportResult {
        let store = makeStore()
        let now = PersistenceFixtures.start
        let bundle = try await DemoClassroom.install(into: store, now: now)
        let projectID = bundle.project.id, roomID = DemoClassroom.roomID

        var annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        var sampler = try XCTUnwrap(annotations.samplers.first)
        sampler.provenance.suggestion = PlacementSuggestionRecord(guidanceName: "PhotographAir sampler placement", guidanceVersion: 2,
                                                                  relaxedPrinciples: [3], offsetFromSuggestedSpot: CodableVector3(x: 0.01, y: 0, z: 0.02))
        sampler.provenance.facing = .suggested
        sampler.provenance.placedAfterRelocalization = true
        sampler.notes = "By the window"
        annotations.samplers[0] = sampler
        var vent = try XCTUnwrap(annotations.hvac.first)
        vent.typeSuggestion = VentTypeSuggestionRecord(suggestedType: .supply, likelihood: .likelyVent, confidence: .high, source: .rules,
                                                       acceptedByUser: true, suggestedAt: now)
        vent.blowsBothWays = true
        vent.airAnswer = .airComesOut
        vent.plateTiltDegrees = 20
        vent.provenance.detectedBy = VentDetectionRecord(source: .detector, boxSource: .detectorPlane, candidateID: UUID())
        vent.provenance.markedDuringScan = true
        annotations.hvac[0] = vent
        try await store.saveAnnotations(annotations, projectID: projectID)

        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.location = RoomLocation(latitude: 43.07, longitude: -89.4, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: now,
                                         placeName: "Main Street, Madison")
        }

        var airflow = try await store.loadAirflow(projectID: projectID, roomID: roomID)
        airflow.settings.isEnabled = true
        let geometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        airflow.estimate = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: geometry, hvac: annotations.hvac, settings: airflow.settings,
                                                                                    includeStreamlines: true))
        try await store.saveAirflow(airflow, projectID: projectID)

        let door = try DemoClassroom.fixedUUID(DemoClassroom.FixedID.door)
        let opened = OpeningStateLogEntry.change(target: .surface(door), targetName: "Door 1", surfaceKind: .door, from: "closed", to: "open",
                                                 occurredAt: now, recordedAt: now, source: .user, note: "Propped open")
        let noted = try OpeningStateLogEntry.note(on: opened, text: "Closed at noon", recordedAt: now.addingTimeInterval(60))
        try await store.saveOpeningStateLog(try OpeningStateLog(roomID: roomID).appending(opened).appending(noted), projectID: projectID)

        let move = VentIntoRoomMove(vent: vent, from: SIMD3(0, 3.2, 0), to: SIMD3(0, 3, 0), surface: .ceiling, outside: [.aboveCeiling],
                                    surfaceDistanceMeters: 0.2, turned: false)
        try await store.appendVentMoves([VentMoveRecord(move: move, source: .reviewMove, at: now, appBuild: "98")], projectID: projectID, roomID: roomID)

        let directoryURL = await store.roomDirectoryURL(projectID: projectID, roomID: roomID)
        let directory = try XCTUnwrap(directoryURL)
        let demoReading = try XCTUnwrap(DemoClassroom.co2Reading(for: DemoClassroom.make(now: now), now: now))
        var session = demoReading.session
        session.startClock = CO2ClockMark(boot: "BOOT", seconds: 1_000)
        session.clockMovedSeconds = -3_600
        session.stoppedBySensorLimit = true
        try CO2SessionsFile.save([session], to: directory)
        _ = try CO2ReadingsFile.append(demoReading.readings, to: directory)

        try await store.appendHVACAnswer(HVACAnswerEntry(date: now, projectID: projectID, roomID: roomID, outcome: .confirmed, assignedType: .supply,
                                                         facts: HVACAnswerFacts(surfaceContext: .ceiling, widthMeters: 0.6, heightMeters: 0.6)))

        let result = try await makeService(store).exportProject(id: projectID)
        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        return result
    }

    private func assertKeys(of path: String, _ expected: Set<String>, file: StaticString = #filePath, line: UInt = #line) async throws {
        let result = try await exportDemo()
        let found = Self.keyPaths(of: try JSONSerialization.jsonObject(with: try entry(result, path)))
        let listed = found.sorted().map { "\"\($0)\"" }.joined(separator: ", ")
        XCTAssertEqual(found.subtracting(expected).sorted(), [], "\(path) has keys the list doesn't: add them here and to EXPORT-FORMAT.md. All: [\(listed)]", file: file, line: line)
        XCTAssertEqual(expected.subtracting(found).sorted(), [], "\(path) no longer has these keys", file: file, line: line)
    }

    private func assertColumns(of path: String, _ expected: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        let result = try await exportDemo()
        let header = try XCTUnwrap(try text(result, path).components(separatedBy: .newlines).first, file: file, line: line)
        let columns = header.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: ",")
        XCTAssertEqual(columns, expected, "\(path): change the list here and EXPORT-FORMAT.md together", file: file, line: line)
    }

    // MARK: - The lists

    static let manifest: Set<String> = [
        "appVersion", "coordinateUnits", "exportedAt", "projectID", "projectName", "rooms",
        "rooms[].alignmentAcknowledgedUnchecked", "rooms[].alignmentCurrentRuleVersion", "rooms[].alignmentFindingKind",
        "rooms[].alignmentRuleVersion", "rooms[].alignmentUserOverride", "rooms[].alignmentVerdict",
        "rooms[].alignmentVerdictByCurrentRule", "rooms[].files", "rooms[].files[].bytes", "rooms[].files[].path",
        "rooms[].folder", "rooms[].geometrySource", "rooms[].hasUSDZ", "rooms[].hvacCount", "rooms[].photoCount",
        "rooms[].roomID", "rooms[].roomName", "rooms[].samplerCount", "rooms[].worldMapBytes", "rooms[].worldMapStatus",
        "schemaVersion", "skippedRooms"
    ]
    static let project: Set<String> = [
        "createdAt", "date", "id", "investigator", "name", "notes", "rooms", "rooms[].folder", "rooms[].id",
        "rooms[].name", "schemaVersion", "site", "updatedAt"
    ]
    static let hvacAnswers: Set<String> = [
        "answersReadable", "countsFrom", "entries", "entries[].assignedType", "entries[].date", "entries[].facts",
        "entries[].facts.answeredDuringScan", "entries[].facts.heightMeters", "entries[].facts.surfaceContext",
        "entries[].facts.widthMeters", "entries[].id", "entries[].outcome", "entries[].projectID", "entries[].roomID",
        "projectID", "schemaVersion"
    ]
    static let roomFile: Set<String> = [
        "activity", "approximateOccupancy", "building", "createdAt", "doorState", "floor", "folder", "geometrySource",
        "hvacOperatingState", "id", "location", "location.horizontalAccuracyMeters", "location.isApproximate",
        "location.latitude", "location.longitude", "location.placeName", "location.takenAt", "name", "projectID",
        "recordedWhileSendingWasOff", "roomNumber", "scanCompletedAt", "scanStatus", "schemaVersion", "updatedAt",
        "windowState"
    ]
    static let annotations: Set<String> = [
        "coordinateSystem", "coordinateUnits", "hvac", "hvac[].airAnswer", "hvac[].areaSquareMeters",
        "hvac[].blowsBothWays", "hvac[].createdAt", "hvac[].detectionConfidence", "hvac[].detectionMethod",
        "hvac[].direction", "hvac[].direction.x", "hvac[].direction.y", "hvac[].direction.z", "hvac[].dischargePattern",
        "hvac[].heightMeters", "hvac[].id", "hvac[].plateTiltDegrees", "hvac[].position", "hvac[].position.x",
        "hvac[].position.y", "hvac[].position.z", "hvac[].provenance", "hvac[].provenance.classificationMethod",
        "hvac[].provenance.detectedBy", "hvac[].provenance.detectedBy.boxSource",
        "hvac[].provenance.detectedBy.candidateID", "hvac[].provenance.detectedBy.source",
        "hvac[].provenance.detectionMethod", "hvac[].provenance.estimated", "hvac[].provenance.markedDuringScan",
        "hvac[].provenance.placementMethod", "hvac[].provenance.trackingQualityAtPlacement",
        "hvac[].referencePhotoPath", "hvac[].surfaceNormal", "hvac[].surfaceNormal.x", "hvac[].surfaceNormal.y",
        "hvac[].surfaceNormal.z", "hvac[].transform", "hvac[].type", "hvac[].typeSuggestion",
        "hvac[].typeSuggestion.acceptedByUser", "hvac[].typeSuggestion.confidence", "hvac[].typeSuggestion.likelihood",
        "hvac[].typeSuggestion.source", "hvac[].typeSuggestion.suggestedAt", "hvac[].typeSuggestion.suggestedType",
        "hvac[].updatedAt", "hvac[].userConfirmed", "hvac[].widthMeters", "measurements", "photos", "referencePoints",
        "roomID", "roomName", "samplers", "samplers[].createdAt", "samplers[].derivedMetrics",
        "samplers[].derivedMetrics.heightAboveFloorMeters", "samplers[].derivedMetrics.nearestDoorMeters",
        "samplers[].derivedMetrics.nearestReturnMeters", "samplers[].derivedMetrics.nearestSupplyMeters",
        "samplers[].derivedMetrics.nearestVentMeters", "samplers[].derivedMetrics.nearestWallMeters",
        "samplers[].derivedMetrics.provenance", "samplers[].id", "samplers[].notes", "samplers[].position",
        "samplers[].position.x", "samplers[].position.y", "samplers[].position.z", "samplers[].provenance",
        "samplers[].provenance.classificationMethod", "samplers[].provenance.detectionMethod",
        "samplers[].provenance.estimated", "samplers[].provenance.facing",
        "samplers[].provenance.placedAfterRelocalization", "samplers[].provenance.placementMethod",
        "samplers[].provenance.suggestion", "samplers[].provenance.suggestion.guidanceName",
        "samplers[].provenance.suggestion.guidanceVersion", "samplers[].provenance.suggestion.offsetFromSuggestedSpot",
        "samplers[].provenance.suggestion.offsetFromSuggestedSpot.x",
        "samplers[].provenance.suggestion.offsetFromSuggestedSpot.y",
        "samplers[].provenance.suggestion.offsetFromSuggestedSpot.z",
        "samplers[].provenance.suggestion.relaxedPrinciples",
        "samplers[].provenance.suggestion.suggestedByAppConfirmedByUser",
        "samplers[].provenance.trackingQualityAtPlacement", "samplers[].samplerID", "samplers[].samplerType",
        "samplers[].transform", "samplers[].updatedAt", "schemaVersion"
    ]
    static let airflow: Set<String> = [
        "coordinateUnits", "estimate", "estimate.arrows", "estimate.arrows[].direction",
        "estimate.arrows[].direction.x", "estimate.arrows[].direction.y", "estimate.arrows[].direction.z",
        "estimate.arrows[].hvacID", "estimate.arrows[].kind", "estimate.arrows[].lengthMeters",
        "estimate.arrows[].origin", "estimate.arrows[].origin.x", "estimate.arrows[].origin.y",
        "estimate.arrows[].origin.z", "estimate.drawRings", "estimate.drawRings[].center",
        "estimate.drawRings[].center.x", "estimate.drawRings[].center.y", "estimate.drawRings[].center.z",
        "estimate.drawRings[].hvacID", "estimate.drawRings[].normal", "estimate.drawRings[].normal.x",
        "estimate.drawRings[].normal.y", "estimate.drawRings[].normal.z", "estimate.drawRings[].radiusMeters",
        "estimate.generatedAt", "estimate.label", "estimate.lessSurePoints", "estimate.notEstimatedMarks",
        "estimate.provenance", "estimate.provenance.estimated", "estimate.provenance.measured",
        "estimate.provenance.method", "estimate.roomAirMixedLabelPosition", "estimate.roomAirMixedLabelPosition.x",
        "estimate.roomAirMixedLabelPosition.y", "estimate.roomAirMixedLabelPosition.z", "estimate.streamlines",
        "estimate.streamlines[].kind", "estimate.streamlines[].points", "estimate.streamlines[].points[].x",
        "estimate.streamlines[].points[].y", "estimate.streamlines[].points[].z", "estimate.streamlines[].sourceHVACID",
        "estimate.streamlines[].termination", "estimate.streamlines[].throwLengthMeters", "roomID", "schemaVersion",
        "settings", "settings.detail", "settings.disclaimerAcknowledged", "settings.gridResolutionMeters",
        "settings.isEnabled", "settings.showStreamlines"
    ]
    static let roomGeometry: Set<String> = [
        "capturedAt", "coordinateUnits", "objects", "objects[].category", "objects[].confidence",
        "objects[].dimensions", "objects[].dimensions.x", "objects[].dimensions.y", "objects[].dimensions.z",
        "objects[].id", "objects[].transform", "objects[].transform.matrix", "schemaVersion", "source", "surfaces",
        "surfaces[].confidence", "surfaces[].dimensions", "surfaces[].dimensions.x", "surfaces[].dimensions.y",
        "surfaces[].dimensions.z", "surfaces[].doorIsOpen", "surfaces[].id", "surfaces[].kind", "surfaces[].parentID",
        "surfaces[].transform", "surfaces[].transform.matrix"
    ]
    static let openingStates: Set<String> = [
        "currentStates", "currentStates[].basis", "currentStates[].name", "currentStates[].state",
        "currentStates[].surfaceID", "currentStates[].surfaceKind", "entries", "entries[].id", "entries[].kind",
        "entries[].newValue", "entries[].note", "entries[].occurredAt", "entries[].oldValue", "entries[].recordedAt",
        "entries[].refersToEntryID", "entries[].source", "entries[].surfaceKind", "entries[].target",
        "entries[].target.kind", "entries[].target.surfaceID", "entries[].targetName", "roomID", "schemaVersion"
    ]
    static let co2Sessions: Set<String> = [
        "schemaVersion", "sessions", "sessions[].air", "sessions[].air.airChangedAt",
        "sessions[].air.airChangedSources", "sessions[].air.airCleanerRunning", "sessions[].air.estimate",
        "sessions[].air.estimate.airChangesPerHour", "sessions[].air.estimate.exhalationRate",
        "sessions[].air.estimate.exposedPeople", "sessions[].air.estimate.fitsTheReadings",
        "sessions[].air.estimate.infectionRiskPercent", "sessions[].air.estimate.litersPerSecond",
        "sessions[].air.estimate.modelVersion", "sessions[].air.estimate.readingsUsed",
        "sessions[].air.estimate.rootMeanSquarePPM", "sessions[].air.estimate.volumeCubicMeters",
        "sessions[].air.exchange", "sessions[].air.exchange.backgroundPPM", "sessions[].air.exchange.fit",
        "sessions[].air.exchange.fit.backgroundBounds", "sessions[].air.exchange.fit.backgroundOnBound",
        "sessions[].air.exchange.fit.backgroundPPM", "sessions[].air.exchange.fit.points",
        "sessions[].air.exchange.fit.rSquared", "sessions[].air.exchange.fit.rangeIsOpen",
        "sessions[].air.exchange.fit.ratePerHour", "sessions[].air.exchange.fit.rateRange",
        "sessions[].air.exchange.fit.residualCorrelation", "sessions[].air.exchange.fit.rootMeanSquarePPM",
        "sessions[].air.exchange.fit.startExcessPPM", "sessions[].air.exchange.incomingAir",
        "sessions[].air.exchange.infectionRiskPercent", "sessions[].air.exchange.meanNoisePPM",
        "sessions[].air.exchange.method", "sessions[].air.exchange.minuteCarry",
        "sessions[].air.exchange.minuteNoisePPM", "sessions[].air.exchange.monitorNearPeople",
        "sessions[].air.exchange.peopleDuringFall", "sessions[].air.exchange.quality",
        "sessions[].air.exchange.ratePerHour", "sessions[].air.exchange.rateRange", "sessions[].air.exchange.reasons",
        "sessions[].air.exchange.riskHours", "sessions[].air.exchange.setAsides",
        "sessions[].air.exchange.settleSkipMinutes", "sessions[].air.exchange.stretch",
        "sessions[].air.exchange.stretch.duration", "sessions[].air.exchange.stretch.start",
        "sessions[].air.exchange.timeConstantsCovered", "sessions[].air.exchange.volumeCubicMeters",
        "sessions[].air.exchange.wholeReadingFit", "sessions[].air.exchange.wholeReadingFit.backgroundOnBound",
        "sessions[].air.exchange.wholeReadingFit.backgroundPPM",
        "sessions[].air.exchange.wholeReadingFit.breathingOnBound",
        "sessions[].air.exchange.wholeReadingFit.litersPerSecond",
        "sessions[].air.exchange.wholeReadingFit.perPersonLitersPerSecond",
        "sessions[].air.exchange.wholeReadingFit.perPersonRange", "sessions[].air.exchange.wholeReadingFit.points",
        "sessions[].air.exchange.wholeReadingFit.rSquared", "sessions[].air.exchange.wholeReadingFit.rangeIsOpen",
        "sessions[].air.exchange.wholeReadingFit.ratePerHour", "sessions[].air.exchange.wholeReadingFit.rateRange",
        "sessions[].air.exchange.wholeReadingFit.rootMeanSquarePPM", "sessions[].air.exchange.wholeReadingFit.startPPM",
        "sessions[].air.exchange.wholeReadingFit.stretch", "sessions[].air.exchange.wholeReadingFit.stretch.duration",
        "sessions[].air.exchange.wholeReadingFit.stretch.start", "sessions[].air.peopleChanges",
        "sessions[].air.peopleChanges[].at", "sessions[].air.peopleChanges[].people",
        "sessions[].air.peopleChanges[].timeSource", "sessions[].air.riseAnswer",
        "sessions[].air.riseAnswer.incomingAir", "sessions[].air.riseAnswer.method",
        "sessions[].air.riseAnswer.monitorNearPeople", "sessions[].air.riseAnswer.peopleDuringFall",
        "sessions[].air.riseAnswer.quality", "sessions[].air.riseAnswer.reasons",
        "sessions[].air.riseAnswer.riskLeftOut", "sessions[].air.riseAnswer.setAsides",
        "sessions[].air.riseAnswer.settleSkipMinutes", "sessions[].air.riseAnswer.volumeCubicMeters",
        "sessions[].air.riseAnswer.wholeReadingFit", "sessions[].air.riseAnswer.wholeReadingFit.backgroundOnBound",
        "sessions[].air.riseAnswer.wholeReadingFit.backgroundPPM",
        "sessions[].air.riseAnswer.wholeReadingFit.breathingOnBound",
        "sessions[].air.riseAnswer.wholeReadingFit.litersPerSecond",
        "sessions[].air.riseAnswer.wholeReadingFit.perPersonLitersPerSecond",
        "sessions[].air.riseAnswer.wholeReadingFit.perPersonRange", "sessions[].air.riseAnswer.wholeReadingFit.points",
        "sessions[].air.riseAnswer.wholeReadingFit.rSquared", "sessions[].air.riseAnswer.wholeReadingFit.rangeIsOpen",
        "sessions[].air.riseAnswer.wholeReadingFit.ratePerHour", "sessions[].air.riseAnswer.wholeReadingFit.rateRange",
        "sessions[].air.riseAnswer.wholeReadingFit.rootMeanSquarePPM",
        "sessions[].air.riseAnswer.wholeReadingFit.startPPM", "sessions[].air.riseAnswer.wholeReadingFit.stretch",
        "sessions[].air.riseAnswer.wholeReadingFit.stretch.duration",
        "sessions[].air.riseAnswer.wholeReadingFit.stretch.start", "sessions[].air.roughAnswerUsed",
        "sessions[].clockMovedSeconds", "sessions[].id", "sessions[].logReadAt", "sessions[].notes",
        "sessions[].placement", "sessions[].placement.heightMeters", "sessions[].purpose", "sessions[].quality",
        "sessions[].quality.breath", "sessions[].quality.flagged", "sessions[].quality.gap", "sessions[].quality.kept",
        "sessions[].quality.minutesRun", "sessions[].quality.moved", "sessions[].quality.settling",
        "sessions[].quality.stuck", "sessions[].roomID", "sessions[].sensorID", "sessions[].sensorIntervalSeconds",
        "sessions[].startedAt", "sessions[].stoppedAt", "sessions[].stoppedBySensorLimit"
    ]
    static let ventMoves: Set<String> = [
        "records", "records[].appBuild", "records[].detectionMethod", "records[].distanceMeters", "records[].far",
        "records[].from", "records[].from.x", "records[].from.y", "records[].from.z", "records[].hvacID",
        "records[].id", "records[].outcome", "records[].outside", "records[].placementMethod", "records[].recordedAt",
        "records[].source", "records[].surface", "records[].surfaceDistanceMeters", "records[].surfaceNearby",
        "records[].to", "records[].to.x", "records[].to.y", "records[].to.z", "records[].turnedToFaceRoom",
        "records[].ventType", "roomID", "schemaVersion"
    ]
    static let samplersColumns: [String] = [
        "room_id", "sampler_id", "sampler_type", "x_m", "y_m", "z_m", "height_above_floor_m", "notes"
    ]
    static let hvacColumns: [String] = [
        "room_id", "hvac_id", "type", "x_m", "y_m", "z_m", "width_m", "height_m", "detection_method", "user_confirmed",
        "blows_both_ways"
    ]
    static let openingStatesColumns: [String] = [
        "room_id", "entry_id", "entry_kind", "target", "surface_id", "target_name", "surface_kind", "old_value",
        "new_value", "occurred_at", "recorded_at", "source", "refers_to_entry_id", "note"
    ]
    static let co2ReadingsColumns: [String] = [
        "time", "co2_ppm", "temperature_c", "humidity_percent", "pressure_hpa", "sensor_id", "source", "session"
    ]
}
