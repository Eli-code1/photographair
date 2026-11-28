import XCTest
@testable import IndoorAirMapperCore

/// Audit STORE-6: the export writes several internal types as they are (`AnnotationProvenance`, `RoomGeometry`,
/// `RoomLocation`, the CO2 sessions and more), so a new field on one of them changed the export with no doc change
/// (`provenance.suggestion` got in that way). One test per exported file pins every key it holds, as a path
/// (`samplers[].provenance.suggestion.guidanceName`), and every key name must be in docs/EXPORT-FORMAT.md (somewhere in
/// backticks, so a short common name like `id` always passes that part).
///
/// The project is the demo classroom with every optional record filled in once, so the optional keys are there too.
/// Review of task 101 (should fix 1): an optional field the demo leaves empty is never written, so on its own the key
/// check can't see it. `testEveryStoredFieldIsWrittenOrNamed` therefore reads each exported file back into the type the
/// export writes it with and lists every stored field of it (with `Mirror`, which lists a nil optional too, and the
/// fields of internal types inside, such as the provenance): each must be a key of the file or be named in
/// `notWritten` with its reason. A new field fails there even when it is empty.
/// Review 2 of task 101 (should fix 2): each field is named by the type that holds it (`AnnotationProvenance.confidence`)
/// and counts as written only at the key paths where the file holds that type (`samplers[].provenance.confidence`), so a
/// new field fails whatever it is called, even when another type in the file has a key of that name. A nil optional of
/// a type with fields, an empty array of one, or an enum without its payload would hide that type's fields, so the demo
/// fills every one (`leftEmpty` names those it can't, with the reason).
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
        let result = try await exportDemo()
        try assertKeys(of: Self.room + "co2-sessions.json", Self.co2Sessions, in: result)
        // Review of task 98: the steady clock mark stays on the iPad, though the saved session has one. Read in the file.
        let written = try text(result, Self.room + "co2-sessions.json")
        XCTAssertFalse(written.contains("startClock"), written)
        XCTAssertTrue(written.contains("clockMovedSeconds"), written)
    }

    /// Task 111: the CO2 sensor's spot placed on the Room Scanned screen, written as the iPad keeps it.
    func testCO2SensorSpotKeys() async throws {
        try await assertKeys(of: Self.room + CO2SensorSpotFromTheScan.fileName, Self.co2SensorSpot)
    }

    /// Copied as they are from internal types (`ProjectPackager.copiedArtifacts`), so pinned like the others.
    func testScanAlignmentKeys() async throws {
        try await assertKeys(of: Self.room + "scan-alignment.json", Self.scanAlignment)
    }

    func testWorldMapRecordKeys() async throws {
        try await assertKeys(of: Self.room + "world-map.json", Self.worldMapRecord)
    }

    /// Task 129: written by `LevelPointsFile.encoded()`, not by a Codable type, so only its keys are pinned here.
    func testLevelPointsKeys() async throws {
        try await assertKeys(of: Self.room + "level-points.json", Self.levelPoints)
    }

    // MARK: - Every stored field, empty ones too

    func testEveryStoredFieldIsWrittenOrNamed() async throws {
        let result = try await exportDemo()
        func read<T: Decodable>(_ type: T.Type, _ path: String) throws -> Any {
            try JSONCoding.decoder().decode(type, from: try entry(result, path))
        }
        // Each file read back into the type the export writes it with.
        let written: [String: (keys: Set<String>, value: Any)] = [
            "manifest.json": (Self.manifest, try read(ExportManifest.self, "manifest.json")),
            "project.json": (Self.project, try read(ExportProjectDocument.self, "project.json")),
            "hvac-answers.json": (Self.hvacAnswers, try read(ExportHVACAnswersDocument.self, "hvac-answers.json")),
            "room.json": (Self.roomFile, try read(ExportRoomDocument.self, Self.room + "room.json")),
            "annotations.json": (Self.annotations, try read(ExportAnnotationsDocument.self, Self.room + "annotations.json")),
            "airflow.json": (Self.airflow, try read(ExportAirflowDocument.self, Self.room + "airflow.json")),
            "room-geometry.json": (Self.roomGeometry, try read(RoomGeometry.self, Self.room + "room-geometry.json")),
            "opening-states.json": (Self.openingStates, try read(ExportOpeningStatesDocument.self, Self.room + "opening-states.json")),
            "co2-sessions.json": (Self.co2Sessions, try read(CO2SessionsDocument.self, Self.room + "co2-sessions.json")),
            "co2-sensor-spot.json": (Self.co2SensorSpot, try read(CO2SensorSpotFromTheScan.self, Self.room + CO2SensorSpotFromTheScan.fileName)),
            "vent-moves.json": (Self.ventMoves, try read(VentMoveLog.self, Self.room + "vent-moves.json")),
            "scan-alignment.json": (Self.scanAlignment, try read(ScanAlignmentDocument.self, Self.room + "scan-alignment.json")),
            "world-map.json": (Self.worldMapRecord, try read(WorldMapRecord.self, Self.room + "world-map.json")),
        ]
        XCTAssertEqual(Set(Self.notWritten.keys).subtracting(written.keys), [])
        XCTAssertEqual(Set(Self.leftEmpty.keys).subtracting(written.keys), [])
        for (file, pinned) in written.sorted(by: { $0.key < $1.key }) {
            var walk = FieldWalk()
            walk.visit(pinned.value, at: "")
            let named = Self.notWritten[file] ?? []
            let neither = walk.fields.filter { $0.value.isDisjoint(with: pinned.keys) && !named.contains($0.key) }
                .map { "\($0.key) at \($0.value.sorted().joined(separator: ", "))" }.sorted()
            XCTAssertEqual(neither, [], "\(file): a stored field that is not in the file where its type is, nor in `notWritten`; fill it in the demo and pin its key, or name it there")
            XCTAssertEqual(named.subtracting(walk.fields.keys).sorted(), [], "\(file): `notWritten` names fields that are gone")
            XCTAssertEqual(named.filter { !(walk.fields[$0] ?? []).isDisjoint(with: pinned.keys) }.sorted(), [], "\(file): `notWritten` names fields that are written")
            let empty = Self.leftEmpty[file] ?? []
            XCTAssertEqual(walk.unopened.subtracting(empty).sorted(), [], "\(file): nil or empty in the demo, so the fields of its type aren't checked; fill it in the demo")
            XCTAssertEqual(empty.subtracting(walk.unopened).sorted(), [], "\(file): `leftEmpty` names places the demo fills now")
        }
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
                                    Self.openingStates, Self.co2Sessions, Self.co2SensorSpot, Self.ventMoves, Self.scanAlignment, Self.worldMapRecord]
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

    /// Every stored field of a value and of the values in it, read with `Mirror`, each named by the type that holds it
    /// (`AnnotationProvenance.confidence`) with the key paths where it sits (`samplers[].provenance.confidence`, an
    /// array's items under "[]", an enum's payload under its case). A nil optional is listed at its path. Plain values
    /// (numbers, text, dates, ids, enums without a payload, SIMD values) are not opened. A type with fields that is only
    /// ever nil or in empty arrays is never opened, so its fields would go unseen: it is listed in `unopened`.
    struct FieldWalk {
        var fields: [String: Set<String>] = [:]
        private var opened: Set<String> = []
        private var empty: [String: Set<String>] = [:]

        /// "AnnotationProvenance at samplers[].provenance" for each type with fields that the walk never opened.
        var unopened: Set<String> {
            Set(empty.filter { !opened.contains($0.key) }.map { "\($0.key) at \($0.value.sorted().joined(separator: ", "))" })
        }

        /// The type's name without its module: "AnnotationProvenance", "CO2Session.Quality", "DateInterval".
        static func name(of type: Any.Type) -> String {
            let full = String(reflecting: type)
            guard let dot = full.firstIndex(of: "."), !full[..<dot].contains("<") else { return full }
            return String(full[full.index(after: dot)...])
        }

        static func isPlain(_ type: Any.Type) -> Bool {
            if type is any RawRepresentable.Type || type is Bool.Type || type is any BinaryInteger.Type || type is any BinaryFloatingPoint.Type
                || type is Date.Type || type is UUID.Type || type is URL.Type || type is Data.Type || type is String.Type || type is Decimal.Type {
                return true
            }
            if let optional = type as? any OptionalProbe.Type { return isPlain(optional.wrappedType) }
            if let items = type as? any SequenceProbe.Type { return isPlain(items.elementType) }
            let name = String(describing: type)
            return name.hasPrefix("SIMD") || name.hasPrefix("simd_") || name.hasPrefix("ClosedRange") || name.hasPrefix("Range<")
        }

        /// The type a nil optional or an empty array would hold, through optionals and arrays.
        private static func innermost(_ type: Any.Type) -> Any.Type {
            if let optional = type as? any OptionalProbe.Type { return innermost(optional.wrappedType) }
            if let items = type as? any SequenceProbe.Type { return innermost(items.elementType) }
            return type
        }

        private mutating func noteEmpty(_ type: Any.Type, at path: String) {
            let inner = Self.innermost(type)
            guard !Self.isPlain(inner) else { return }
            empty[Self.name(of: inner), default: []].insert(path)
        }

        mutating func visit(_ value: Any, at path: String) {
            let type = Swift.type(of: value)
            if Self.isPlain(type) { return }
            let mirror = Mirror(reflecting: value)
            switch mirror.displayStyle {
            case .optional:
                if let wrapped = mirror.children.first {
                    visit(wrapped.value, at: path)
                } else {
                    noteEmpty(type, at: path)
                }
            case .collection, .set:
                if mirror.children.isEmpty { noteEmpty(type, at: path + "[]") }
                for child in mirror.children { visit(child.value, at: path + "[]") }
            case .dictionary:
                if mirror.children.isEmpty { noteEmpty(type, at: path + ".*") }
                for pair in mirror.children {
                    let parts = Array(Mirror(reflecting: pair.value).children)
                    guard parts.count == 2 else { continue }
                    visit(parts[1].value, at: Self.join(path, String(describing: parts[0].value)))
                }
            case .enum:
                opened.insert(Self.name(of: type))
                guard let payload = mirror.children.first, let label = payload.label else { return }
                visit(payload.value, at: Self.join(path, label))
            case .tuple:
                for (index, child) in mirror.children.enumerated() {
                    let label = child.label.map { $0.hasPrefix(".") ? "_\(index)" : $0 } ?? "_\(index)"
                    visit(child.value, at: Self.join(path, label))
                }
            case .struct, .class:
                let owner = Self.name(of: type)
                opened.insert(owner)
                for child in mirror.children {
                    guard var label = child.label, !label.hasPrefix("$") else { continue }
                    if label.hasPrefix("_") { label.removeFirst() }
                    let childPath = Self.join(path, label)
                    fields[owner + "." + label, default: []].insert(childPath)
                    visit(child.value, at: childPath)
                }
            default:
                return
            }
        }

        private static func join(_ path: String, _ key: String) -> String {
            path.isEmpty ? key : path + "." + key
        }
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
        // Task 133: written only in a room with a scan frame offset; filled here so its key is pinned.
        sampler.provenance.inTheScansFrame = true
        // Task 118 (the flow audit's M2): how the frame was lined up when it was placed, every field filled.
        sampler.provenance.frameAlignment = FrameAlignmentRecord(
            correction: .appliedAndKept, shiftMeters: 0.077, turnDegrees: -0.07, residualMeters: 0.008, evidence: .strong, reason: "keptOnItsOwnEvidence"
        )
        sampler.notes = "By the window"
        sampler.surfaceNormal = CodableVector3(x: 0, y: 1, z: 0)
        annotations.samplers[0] = sampler
        annotations.referencePoints = [ReferencePointAnnotation(label: "Door corner", transform: try SpatialTransform(translation: SIMD3(4.5, 0, 2.05)),
                                                                notes: "Left of the door", createdAt: now, provenance: sampler.provenance)]
        annotations.measurements = [MeasurementAnnotation(label: "Sampler to supply", pointA: CodableVector3(x: -2, y: 0.95, z: 0),
                                                          pointB: CodableVector3(x: -2.5, y: 3, z: -1.5), createdAt: now, provenance: sampler.provenance)]
        let door = try DemoClassroom.fixedUUID(DemoClassroom.FixedID.door)
        annotations.openings = [OpeningAnnotation(surfaceID: door, name: "Front door", hingeFlipped: true, swingFlipped: true)]
        var vent = try XCTUnwrap(annotations.hvac.first)
        vent.typeSuggestion = VentTypeSuggestionRecord(suggestedType: .supply, likelihood: .likelyVent, confidence: .high, source: .rules,
                                                       acceptedByUser: true, suggestedAt: now)
        vent.blowsBothWays = true
        vent.airAnswer = .airComesOut
        vent.plateTiltDegrees = 20
        vent.provenance.detectedBy = VentDetectionRecord(source: .detector, boxSource: .detectorPlane, candidateID: UUID(), broughtUpByTaps: true)
        vent.provenance.markedDuringScan = true
        vent.notes = "Above the door"
        annotations.hvac[0] = vent
        // A photo of the room, so annotations.json has one.
        let photoPath = try await store.savePhoto(Data([0xFF, 0xD8, 0xFF, 0xD9]), fileExtension: "jpg", projectID: projectID, roomID: roomID)
        annotations.photos = [PhotoAnnotation(roomID: roomID, relativePath: photoPath, category: .roomOverview, note: "From the door", capturedAt: now,
                                              cameraTransform: try SpatialTransform(translation: SIMD3(1, 1.5, 2)))]
        try await store.saveAnnotations(annotations, projectID: projectID)

        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.location = RoomLocation(latitude: 43.07, longitude: -89.4, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: now,
                                         placeName: "Main Street, Madison")
            room.notes = "Corner room"
        }

        let loadedGeometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        var savedGeometry = try XCTUnwrap(loadedGeometry)
        savedGeometry.objects[0].attributes = ["Demo attribute"]
        try await store.saveGeometry(savedGeometry, projectID: projectID, roomID: roomID)

        var airflow = try await store.loadAirflow(projectID: projectID, roomID: roomID)
        airflow.settings.isEnabled = true
        let geometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        airflow.estimate = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: geometry, hvac: annotations.hvac, settings: airflow.settings,
                                                                                    includeStreamlines: true))
        airflow.estimate?.gridArrows = [AirflowGridArrow(origin: CodableVector3(x: 0, y: 1, z: 0), direction: CodableVector3(x: 1, y: 0, z: 0))]
        airflow.estimate?.ventNotes = [AirflowVentNote(hvacID: vent.id, kind: .noPathwayBlocked)]
        airflow.estimate?.roomNotEstimated = false
        airflow.estimate?.streamlines[0].driftStartIndex = 1
        try await store.saveAirflow(airflow, projectID: projectID)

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
        session.logAgedOffBefore = now
        session.placement.position = CodableVector3(x: 1, y: 1.1, z: -1)
        // Task 118 (the flow audit's M2): how the frame was lined up when the sensor was placed with the camera.
        session.placement.frameAlignment = FrameAlignmentRecord(
            correction: .appliedAndTakenBack, shiftMeters: 0.111, turnDegrees: -0.94, residualMeters: 0.013, evidence: .strong, reason: "samplesDisagreed"
        )
        session.air?.fallQuestion = .init(suggestedAt: now, fromPPM: 1_200, toPPM: 600, answer: .everyoneLeft, answeredAt: now, rowAt: now)
        session.air?.refusal = "Demo reason"
        session.air?.estimate?.levelsOffAtPPM = 650
        session.air?.exchange?.incomingAirSpanPPM = 420...480
        session.air?.exchange?.placement = MonitorPlacementCheck(heightAboveFloorMeters: 1, nearestSeatOrBedMeters: 0.8, nearestWindowOrDoorMeters: 2,
                                                                 nearestSupplyVentMeters: 2.5, verdict: .advice([.fartherFromSeatOrBed]),
                                                                 monitorNearPeople: true)
        session.air?.exchange?.setAsides = [AirExchangeSetAside(start: now, end: now.addingTimeInterval(120), reason: .breathNearMonitor)]
        let exchange = session.air?.exchange
        session.air?.fallAnswer = exchange
        try CO2SessionsFile.save([session], to: directory)
        // Task 111: the spot placed on the Room Scanned screen, taken by the demo's reading, so every key is there.
        // Task 117: the marks of a spot found too old are set too (a real file has these or a reading, never both).
        var spotFromTheScan = CO2SensorSpotFromTheScan(position: CodableVector3(x: 1, y: 1.1, z: -1), placedAt: now, scanCapturedAt: now)
            .takenBy(readingID: session.id, placement: session.placement)
        spotFromTheScan.notUsedBecause = .tooOld
        spotFromTheScan.notUsedAt = now
        try spotFromTheScan.save(to: directory)
        try SyncOffChoice.keep(roomDirectory: directory, at: now)
        _ = try CO2ReadingsFile.append(demoReading.readings, to: directory)

        // An answer with every fact, the feature print among them (which the export leaves out).
        var facts = HVACAnswerFacts(surfaceContext: .ceiling, widthMeters: 0.6, heightMeters: 0.6)
        facts.heightAboveFloorMeters = 2.9
        facts.grilleScore = 0.8
        facts.observationCount = 5
        facts.positionSpreadMeters = 0.02
        facts.planeFitErrorMeters = 0.01
        facts.colorfulness = 0.1
        facts.hasFrame = true
        facts.visionLabels = [HVACVisionLabel(identifier: "grille", confidence: 0.9)]
        facts.featurePrint = HVACFeaturePrint(revision: 1, values: [0.25, 0.5])
        facts.ventLook = 0.7
        facts.shape = .square
        facts.source = .detector
        facts.seenByDetector = 3
        facts.detectorConfidence = 0.8
        facts.boxSource = .detectorPlane
        facts.answeredDuringScan = true
        facts.setAsideReason = .tooSmall
        var answer = HVACAnswerEntry(date: now, projectID: projectID, roomID: roomID, outcome: .confirmed, assignedType: .supply, facts: facts)
        answer.candidateID = UUID()
        answer.hiddenReason = .tooFewSightings
        answer.takenOverFromBefore = true
        try await store.appendHVACAnswer(answer)

        // The check after the scan, with every optional fact and one direction of walls, and the world map's record.
        var check = ScanAlignmentResult(sampleCount: 60, agreeingCount: 21, ignoredSampleCount: 25, medianDistanceMeters: 0.04, verdict: .aligned)
        check.floorOffsetMeters = 0.01
        check.floorFoundMeters = -1.2
        check.floorLowestMeters = -1.25
        check.floorHighestMeters = -1.18
        check.floorHasALevelUnderIt = false
        check.floorLevelBelowCameraMeters = 1.2
        check.uprightFacingsSeen = 3
        check.findingKind = .small
        check.reason = .wallsDoNotMatch
        check.directions = [ScanAlignmentDirection(facingDegrees: 10, sampleCount: 100, agreeingCount: 90, inFrontCount: 10, behindCount: 0)]
        check.directions[0].inFrontMedianMeters = 0.2
        check.directions[0].behindMedianMeters = 0.1
        check.directions[0].inOpeningCount = 2
        // Task 125: what the check of the scan read and decided about the lean and the pair of facing walls.
        check.directions[0].turnDegrees = 0.4
        check.directions[0].excusedWithTheWallOpposite = false
        var alignment = ScanAlignmentDocument(roomID: roomID, checkedAt: now, result: check, notChecked: .frameNotHeld)
        // Task 118 (the alignment audit's M4): the scan's frame against its room model, measured at the end of the scan.
        alignment.scanFrameOffset = ScanFrameOffset(turnDegrees: 0.5, shiftXMeters: 0.08, shiftZMeters: -0.02, turnErrorDegrees: 0.04,
                                                    residualMeters: 0.009, wallSamples: 320)
        alignment.scanFrameMeasured = .strong
        try await store.saveArtifact(try JSONCoding.encoder().encode(alignment), kind: .scanAlignment, projectID: projectID, roomID: roomID)
        let worldMap = WorldMapRecord(roomID: roomID, savedAt: now, mappingStatus: .mapped, bytes: 1, anchorCount: 1, includesTheMarker: true,
                                      secondsToGetTheMap: 0.1, savedOn: .endOfScan, session: .scan)
        try await store.saveArtifact(Data([9]), kind: .worldMap, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(try JSONCoding.encoder().encode(worldMap), kind: .worldMapRecord, projectID: projectID, roomID: roomID)
        try await LevelPointsFiles.save(LevelPointsFile(savedAt: now, gridMeters: 0.02, points: [SIMD3(1, 0.75, -2), SIMD3(1.02, 0.75, -2)]),
                                        store: store, projectID: projectID, roomID: roomID)

        // Review 2 of task 101 (should fix 2): a room the project lists whose room.json can't be read, so manifest.json
        // has a skipped room, and the lab's term map, so it names the map.
        let skipped = try await store.createRoom(projectID: projectID, name: "Room 215")
        let skippedDirectory = await store.roomDirectoryURL(projectID: projectID, roomID: skipped.id)
        try Data("{".utf8).write(to: try XCTUnwrap(skippedDirectory).appendingPathComponent("room.json"))
        var service = ExportService(store: store, outputDirectory: outputDirectory, appVersion: "1.0-test", ontologyTerms: try OntologyTermsTests.shippedData)
        service.stagingRoot = stagingRoot
        let result = try await service.exportProject(id: projectID)
        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        return result
    }

    private func assertKeys(of path: String, _ expected: Set<String>, file: StaticString = #filePath, line: UInt = #line) async throws {
        try assertKeys(of: path, expected, in: try await exportDemo(), file: file, line: line)
    }

    private func assertKeys(of path: String, _ expected: Set<String>, in result: ExportResult, file: StaticString = #filePath, line: UInt = #line) throws {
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
        "appVersion", "coordinateUnits", "exportedAt", "ontologyTerms", "ontologyVersion", "projectID", "projectName", "rooms",
        "rooms[].alignmentAcknowledgedUnchecked", "rooms[].alignmentCurrentRuleVersion", "rooms[].alignmentFindingKind",
        "rooms[].alignmentRuleVersion", "rooms[].alignmentUserOverride", "rooms[].alignmentVerdict",
        "rooms[].alignmentVerdictByCurrentRule", "rooms[].files", "rooms[].files[].bytes", "rooms[].files[].path",
        "rooms[].folder", "rooms[].geometrySource", "rooms[].hasUSDZ", "rooms[].hvacCount", "rooms[].photoCount",
        "rooms[].roomID", "rooms[].roomName", "rooms[].samplerCount", "rooms[].worldMapBytes", "rooms[].worldMapStatus",
        "schemaVersion", "skippedRooms", "skippedRooms[].reason", "skippedRooms[].roomID"
    ]
    static let project: Set<String> = [
        "createdAt", "date", "id", "investigator", "name", "notes", "rooms", "rooms[].folder", "rooms[].id",
        "rooms[].name", "schemaVersion", "site", "updatedAt"
    ]
    static let hvacAnswers: Set<String> = [
        "answersReadable", "countsFrom", "entries", "entries[].assignedType", "entries[].candidateID", "entries[].date",
        "entries[].facts", "entries[].facts.answeredDuringScan", "entries[].facts.boxSource",
        "entries[].facts.colorfulness", "entries[].facts.detectorConfidence", "entries[].facts.grilleScore",
        "entries[].facts.hasFrame", "entries[].facts.heightAboveFloorMeters", "entries[].facts.heightMeters",
        "entries[].facts.observationCount", "entries[].facts.planeFitErrorMeters",
        "entries[].facts.positionSpreadMeters", "entries[].facts.seenByDetector", "entries[].facts.setAsideReason",
        "entries[].facts.shape", "entries[].facts.source", "entries[].facts.surfaceContext", "entries[].facts.ventLook",
        "entries[].facts.visionLabels", "entries[].facts.visionLabels[].confidence",
        "entries[].facts.visionLabels[].identifier", "entries[].facts.widthMeters", "entries[].hiddenReason",
        "entries[].id", "entries[].outcome", "entries[].projectID", "entries[].roomID", "entries[].takenOverFromBefore",
        "projectID", "schemaVersion"
    ]
    static let roomFile: Set<String> = [
        "activity", "approximateOccupancy", "building", "createdAt", "doorState", "floor", "folder", "geometrySource",
        "hvacOperatingState", "id", "labChoice", "location", "location.horizontalAccuracyMeters",
        "location.isApproximate", "location.latitude", "location.longitude", "location.placeName", "location.takenAt",
        "name", "notes", "projectID", "recordedWhileSendingWasOff", "roomNumber", "scanCompletedAt", "scanStatus",
        "schemaVersion", "updatedAt", "windowState"
    ]
    static let annotations: Set<String> = [
        "coordinateSystem", "coordinateUnits", "hvac", "hvac[].airAnswer", "hvac[].areaSquareMeters",
        "hvac[].blowsBothWays", "hvac[].createdAt", "hvac[].detectionConfidence", "hvac[].detectionMethod",
        "hvac[].direction", "hvac[].direction.x", "hvac[].direction.y", "hvac[].direction.z", "hvac[].dischargePattern",
        "hvac[].heightMeters", "hvac[].id", "hvac[].notes", "hvac[].plateTiltDegrees", "hvac[].position",
        "hvac[].position.x", "hvac[].position.y", "hvac[].position.z", "hvac[].provenance",
        "hvac[].provenance.classificationMethod", "hvac[].provenance.detectedBy",
        "hvac[].provenance.detectedBy.boxSource", "hvac[].provenance.detectedBy.broughtUpByTaps", "hvac[].provenance.detectedBy.candidateID",
        "hvac[].provenance.detectedBy.source", "hvac[].provenance.detectionMethod", "hvac[].provenance.estimated",
        "hvac[].provenance.markedDuringScan", "hvac[].provenance.placementMethod",
        "hvac[].provenance.trackingQualityAtPlacement", "hvac[].referencePhotoPath", "hvac[].surfaceNormal",
        "hvac[].surfaceNormal.x", "hvac[].surfaceNormal.y", "hvac[].surfaceNormal.z", "hvac[].transform", "hvac[].type",
        "hvac[].typeSuggestion", "hvac[].typeSuggestion.acceptedByUser", "hvac[].typeSuggestion.confidence",
        "hvac[].typeSuggestion.likelihood", "hvac[].typeSuggestion.source", "hvac[].typeSuggestion.suggestedAt",
        "hvac[].typeSuggestion.suggestedType", "hvac[].updatedAt", "hvac[].userConfirmed", "hvac[].widthMeters",
        "measurements", "measurements[].createdAt", "measurements[].distanceMeters", "measurements[].id",
        "measurements[].label", "measurements[].pointA", "measurements[].pointA.x", "measurements[].pointA.y",
        "measurements[].pointA.z", "measurements[].pointB", "measurements[].pointB.x", "measurements[].pointB.y",
        "measurements[].pointB.z", "measurements[].provenance", "measurements[].provenance.classificationMethod",
        "measurements[].provenance.detectionMethod", "measurements[].provenance.estimated",
        "measurements[].provenance.facing", "measurements[].provenance.frameAlignment", "measurements[].provenance.inTheScansFrame", "measurements[].provenance.frameAlignment.correction", "measurements[].provenance.frameAlignment.evidence", "measurements[].provenance.frameAlignment.reason", "measurements[].provenance.frameAlignment.residualMeters", "measurements[].provenance.frameAlignment.shiftMeters", "measurements[].provenance.frameAlignment.turnDegrees", "measurements[].provenance.placedAfterRelocalization",
        "measurements[].provenance.placementMethod", "measurements[].provenance.suggestion",
        "measurements[].provenance.suggestion.guidanceName", "measurements[].provenance.suggestion.guidanceVersion",
        "measurements[].provenance.suggestion.offsetFromSuggestedSpot",
        "measurements[].provenance.suggestion.offsetFromSuggestedSpot.x",
        "measurements[].provenance.suggestion.offsetFromSuggestedSpot.y",
        "measurements[].provenance.suggestion.offsetFromSuggestedSpot.z",
        "measurements[].provenance.suggestion.relaxedPrinciples",
        "measurements[].provenance.suggestion.suggestedByAppConfirmedByUser",
        "measurements[].provenance.trackingQualityAtPlacement", "openings", "openings[].hingeFlipped",
        "openings[].name", "openings[].surfaceID", "openings[].swingFlipped", "photos", "photos[].cameraTransform",
        "photos[].capturedAt", "photos[].category", "photos[].id", "photos[].note", "photos[].path", "referencePoints",
        "referencePoints[].createdAt", "referencePoints[].id", "referencePoints[].label", "referencePoints[].notes",
        "referencePoints[].position", "referencePoints[].position.x", "referencePoints[].position.y",
        "referencePoints[].position.z", "referencePoints[].provenance",
        "referencePoints[].provenance.classificationMethod", "referencePoints[].provenance.detectionMethod",
        "referencePoints[].provenance.estimated", "referencePoints[].provenance.facing", "referencePoints[].provenance.frameAlignment", "referencePoints[].provenance.inTheScansFrame", "referencePoints[].provenance.frameAlignment.correction", "referencePoints[].provenance.frameAlignment.evidence", "referencePoints[].provenance.frameAlignment.reason", "referencePoints[].provenance.frameAlignment.residualMeters", "referencePoints[].provenance.frameAlignment.shiftMeters", "referencePoints[].provenance.frameAlignment.turnDegrees",
        "referencePoints[].provenance.placedAfterRelocalization", "referencePoints[].provenance.placementMethod",
        "referencePoints[].provenance.suggestion", "referencePoints[].provenance.suggestion.guidanceName",
        "referencePoints[].provenance.suggestion.guidanceVersion",
        "referencePoints[].provenance.suggestion.offsetFromSuggestedSpot",
        "referencePoints[].provenance.suggestion.offsetFromSuggestedSpot.x",
        "referencePoints[].provenance.suggestion.offsetFromSuggestedSpot.y",
        "referencePoints[].provenance.suggestion.offsetFromSuggestedSpot.z",
        "referencePoints[].provenance.suggestion.relaxedPrinciples",
        "referencePoints[].provenance.suggestion.suggestedByAppConfirmedByUser",
        "referencePoints[].provenance.trackingQualityAtPlacement", "referencePoints[].transform", "roomID", "roomName",
        "samplers", "samplers[].createdAt", "samplers[].derivedMetrics",
        "samplers[].derivedMetrics.heightAboveFloorMeters", "samplers[].derivedMetrics.nearestDoorMeters",
        "samplers[].derivedMetrics.nearestReturnMeters", "samplers[].derivedMetrics.nearestSupplyMeters",
        "samplers[].derivedMetrics.nearestVentMeters", "samplers[].derivedMetrics.nearestWallMeters",
        "samplers[].derivedMetrics.provenance", "samplers[].id", "samplers[].notes", "samplers[].position",
        "samplers[].position.x", "samplers[].position.y", "samplers[].position.z", "samplers[].provenance",
        "samplers[].provenance.classificationMethod", "samplers[].provenance.detectionMethod",
        "samplers[].provenance.estimated", "samplers[].provenance.facing", "samplers[].provenance.frameAlignment", "samplers[].provenance.inTheScansFrame", "samplers[].provenance.frameAlignment.correction", "samplers[].provenance.frameAlignment.evidence", "samplers[].provenance.frameAlignment.reason", "samplers[].provenance.frameAlignment.residualMeters", "samplers[].provenance.frameAlignment.shiftMeters", "samplers[].provenance.frameAlignment.turnDegrees",
        "samplers[].provenance.placedAfterRelocalization", "samplers[].provenance.placementMethod",
        "samplers[].provenance.suggestion", "samplers[].provenance.suggestion.guidanceName",
        "samplers[].provenance.suggestion.guidanceVersion", "samplers[].provenance.suggestion.offsetFromSuggestedSpot",
        "samplers[].provenance.suggestion.offsetFromSuggestedSpot.x",
        "samplers[].provenance.suggestion.offsetFromSuggestedSpot.y",
        "samplers[].provenance.suggestion.offsetFromSuggestedSpot.z",
        "samplers[].provenance.suggestion.relaxedPrinciples",
        "samplers[].provenance.suggestion.suggestedByAppConfirmedByUser",
        "samplers[].provenance.trackingQualityAtPlacement", "samplers[].samplerID", "samplers[].samplerType",
        "samplers[].surfaceNormal", "samplers[].surfaceNormal.x", "samplers[].surfaceNormal.y",
        "samplers[].surfaceNormal.z", "samplers[].transform", "samplers[].updatedAt", "schemaVersion"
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
        "estimate.generatedAt", "estimate.gridArrows", "estimate.gridArrows[].direction",
        "estimate.gridArrows[].direction.x", "estimate.gridArrows[].direction.y", "estimate.gridArrows[].direction.z",
        "estimate.gridArrows[].origin", "estimate.gridArrows[].origin.x", "estimate.gridArrows[].origin.y",
        "estimate.gridArrows[].origin.z", "estimate.label", "estimate.lessSurePoints", "estimate.notEstimatedMarks",
        "estimate.provenance", "estimate.provenance.estimated", "estimate.provenance.measured",
        "estimate.provenance.method", "estimate.roomAirMixedLabelPosition", "estimate.roomAirMixedLabelPosition.x",
        "estimate.roomAirMixedLabelPosition.y", "estimate.roomAirMixedLabelPosition.z", "estimate.roomNotEstimated",
        "estimate.streamlines", "estimate.streamlines[].driftStartIndex", "estimate.streamlines[].kind",
        "estimate.streamlines[].points", "estimate.streamlines[].points[].x", "estimate.streamlines[].points[].y",
        "estimate.streamlines[].points[].z", "estimate.streamlines[].sourceHVACID",
        "estimate.streamlines[].termination", "estimate.streamlines[].throwLengthMeters", "estimate.ventNotes",
        "estimate.ventNotes[].hvacID", "estimate.ventNotes[].kind", "roomID", "schemaVersion", "settings",
        "settings.detail", "settings.disclaimerAcknowledged", "settings.gridResolutionMeters", "settings.isEnabled",
        "settings.showStreamlines"
    ]
    static let roomGeometry: Set<String> = [
        "capturedAt", "coordinateUnits", "objects", "objects[].attributes", "objects[].category",
        "objects[].confidence", "objects[].dimensions", "objects[].dimensions.x", "objects[].dimensions.y",
        "objects[].dimensions.z", "objects[].id", "objects[].transform", "objects[].transform.matrix", "schemaVersion",
        "source", "surfaces", "surfaces[].confidence", "surfaces[].dimensions", "surfaces[].dimensions.x",
        "surfaces[].dimensions.y", "surfaces[].dimensions.z", "surfaces[].doorIsOpen", "surfaces[].id",
        "surfaces[].kind", "surfaces[].parentID", "surfaces[].transform", "surfaces[].transform.matrix"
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
        "sessions[].air.estimate.infectionRiskPercent", "sessions[].air.estimate.levelsOffAtPPM",
        "sessions[].air.estimate.litersPerSecond", "sessions[].air.estimate.modelVersion",
        "sessions[].air.estimate.readingsUsed", "sessions[].air.estimate.rootMeanSquarePPM",
        "sessions[].air.estimate.volumeCubicMeters", "sessions[].air.exchange", "sessions[].air.exchange.backgroundPPM",
        "sessions[].air.exchange.fit", "sessions[].air.exchange.fit.backgroundBounds",
        "sessions[].air.exchange.fit.backgroundOnBound", "sessions[].air.exchange.fit.backgroundPPM",
        "sessions[].air.exchange.fit.points", "sessions[].air.exchange.fit.rSquared",
        "sessions[].air.exchange.fit.rangeIsOpen", "sessions[].air.exchange.fit.ratePerHour",
        "sessions[].air.exchange.fit.rateRange", "sessions[].air.exchange.fit.residualCorrelation",
        "sessions[].air.exchange.fit.rootMeanSquarePPM", "sessions[].air.exchange.fit.startExcessPPM",
        "sessions[].air.exchange.incomingAir", "sessions[].air.exchange.incomingAirSpanPPM",
        "sessions[].air.exchange.infectionRiskPercent", "sessions[].air.exchange.meanNoisePPM",
        "sessions[].air.exchange.method", "sessions[].air.exchange.minuteCarry",
        "sessions[].air.exchange.minuteNoisePPM", "sessions[].air.exchange.monitorNearPeople",
        "sessions[].air.exchange.peopleDuringFall", "sessions[].air.exchange.placement",
        "sessions[].air.exchange.placement.heightAboveFloorMeters",
        "sessions[].air.exchange.placement.monitorNearPeople",
        "sessions[].air.exchange.placement.nearestSeatOrBedMeters",
        "sessions[].air.exchange.placement.nearestSupplyVentMeters",
        "sessions[].air.exchange.placement.nearestWindowOrDoorMeters", "sessions[].air.exchange.placement.verdict",
        "sessions[].air.exchange.placement.verdict.advice", "sessions[].air.exchange.placement.verdict.advice._0",
        "sessions[].air.exchange.quality", "sessions[].air.exchange.ratePerHour", "sessions[].air.exchange.rateRange",
        "sessions[].air.exchange.reasons", "sessions[].air.exchange.riskHours", "sessions[].air.exchange.setAsides",
        "sessions[].air.exchange.setAsides[].end", "sessions[].air.exchange.setAsides[].reason",
        "sessions[].air.exchange.setAsides[].start", "sessions[].air.exchange.settleSkipMinutes",
        "sessions[].air.exchange.stretch", "sessions[].air.exchange.stretch.duration",
        "sessions[].air.exchange.stretch.start", "sessions[].air.exchange.timeConstantsCovered",
        "sessions[].air.exchange.volumeCubicMeters", "sessions[].air.exchange.wholeReadingFit",
        "sessions[].air.exchange.wholeReadingFit.backgroundOnBound",
        "sessions[].air.exchange.wholeReadingFit.backgroundPPM",
        "sessions[].air.exchange.wholeReadingFit.breathingOnBound",
        "sessions[].air.exchange.wholeReadingFit.litersPerSecond",
        "sessions[].air.exchange.wholeReadingFit.perPersonLitersPerSecond",
        "sessions[].air.exchange.wholeReadingFit.perPersonRange", "sessions[].air.exchange.wholeReadingFit.points",
        "sessions[].air.exchange.wholeReadingFit.rSquared", "sessions[].air.exchange.wholeReadingFit.rangeIsOpen",
        "sessions[].air.exchange.wholeReadingFit.ratePerHour", "sessions[].air.exchange.wholeReadingFit.rateRange",
        "sessions[].air.exchange.wholeReadingFit.rootMeanSquarePPM", "sessions[].air.exchange.wholeReadingFit.startPPM",
        "sessions[].air.exchange.wholeReadingFit.stretch", "sessions[].air.exchange.wholeReadingFit.stretch.duration",
        "sessions[].air.exchange.wholeReadingFit.stretch.start", "sessions[].air.fallAnswer",
        "sessions[].air.fallAnswer.backgroundPPM", "sessions[].air.fallAnswer.fit",
        "sessions[].air.fallAnswer.fit.backgroundBounds", "sessions[].air.fallAnswer.fit.backgroundOnBound",
        "sessions[].air.fallAnswer.fit.backgroundPPM", "sessions[].air.fallAnswer.fit.points",
        "sessions[].air.fallAnswer.fit.rSquared", "sessions[].air.fallAnswer.fit.rangeIsOpen",
        "sessions[].air.fallAnswer.fit.ratePerHour", "sessions[].air.fallAnswer.fit.rateRange",
        "sessions[].air.fallAnswer.fit.residualCorrelation", "sessions[].air.fallAnswer.fit.rootMeanSquarePPM",
        "sessions[].air.fallAnswer.fit.startExcessPPM", "sessions[].air.fallAnswer.incomingAir",
        "sessions[].air.fallAnswer.incomingAirSpanPPM", "sessions[].air.fallAnswer.infectionRiskPercent",
        "sessions[].air.fallAnswer.meanNoisePPM", "sessions[].air.fallAnswer.method",
        "sessions[].air.fallAnswer.minuteCarry", "sessions[].air.fallAnswer.minuteNoisePPM",
        "sessions[].air.fallAnswer.monitorNearPeople", "sessions[].air.fallAnswer.peopleDuringFall",
        "sessions[].air.fallAnswer.placement", "sessions[].air.fallAnswer.placement.heightAboveFloorMeters",
        "sessions[].air.fallAnswer.placement.monitorNearPeople",
        "sessions[].air.fallAnswer.placement.nearestSeatOrBedMeters",
        "sessions[].air.fallAnswer.placement.nearestSupplyVentMeters",
        "sessions[].air.fallAnswer.placement.nearestWindowOrDoorMeters", "sessions[].air.fallAnswer.placement.verdict",
        "sessions[].air.fallAnswer.placement.verdict.advice", "sessions[].air.fallAnswer.placement.verdict.advice._0",
        "sessions[].air.fallAnswer.quality", "sessions[].air.fallAnswer.ratePerHour",
        "sessions[].air.fallAnswer.rateRange", "sessions[].air.fallAnswer.reasons",
        "sessions[].air.fallAnswer.riskHours", "sessions[].air.fallAnswer.setAsides",
        "sessions[].air.fallAnswer.setAsides[].end", "sessions[].air.fallAnswer.setAsides[].reason",
        "sessions[].air.fallAnswer.setAsides[].start", "sessions[].air.fallAnswer.settleSkipMinutes",
        "sessions[].air.fallAnswer.stretch", "sessions[].air.fallAnswer.stretch.duration",
        "sessions[].air.fallAnswer.stretch.start", "sessions[].air.fallAnswer.timeConstantsCovered",
        "sessions[].air.fallAnswer.volumeCubicMeters", "sessions[].air.fallAnswer.wholeReadingFit",
        "sessions[].air.fallAnswer.wholeReadingFit.backgroundOnBound",
        "sessions[].air.fallAnswer.wholeReadingFit.backgroundPPM",
        "sessions[].air.fallAnswer.wholeReadingFit.breathingOnBound",
        "sessions[].air.fallAnswer.wholeReadingFit.litersPerSecond",
        "sessions[].air.fallAnswer.wholeReadingFit.perPersonLitersPerSecond",
        "sessions[].air.fallAnswer.wholeReadingFit.perPersonRange", "sessions[].air.fallAnswer.wholeReadingFit.points",
        "sessions[].air.fallAnswer.wholeReadingFit.rSquared", "sessions[].air.fallAnswer.wholeReadingFit.rangeIsOpen",
        "sessions[].air.fallAnswer.wholeReadingFit.ratePerHour", "sessions[].air.fallAnswer.wholeReadingFit.rateRange",
        "sessions[].air.fallAnswer.wholeReadingFit.rootMeanSquarePPM",
        "sessions[].air.fallAnswer.wholeReadingFit.startPPM", "sessions[].air.fallAnswer.wholeReadingFit.stretch",
        "sessions[].air.fallAnswer.wholeReadingFit.stretch.duration",
        "sessions[].air.fallAnswer.wholeReadingFit.stretch.start", "sessions[].air.fallQuestion",
        "sessions[].air.fallQuestion.answer", "sessions[].air.fallQuestion.answeredAt",
        "sessions[].air.fallQuestion.fromPPM", "sessions[].air.fallQuestion.rowAt",
        "sessions[].air.fallQuestion.suggestedAt", "sessions[].air.fallQuestion.toPPM", "sessions[].air.peopleChanges",
        "sessions[].air.peopleChanges[].at", "sessions[].air.peopleChanges[].people",
        "sessions[].air.peopleChanges[].timeSource", "sessions[].air.refusal", "sessions[].air.riseAnswer",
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
        "sessions[].clockMovedSeconds", "sessions[].id", "sessions[].logAgedOffBefore", "sessions[].logReadAt",
        "sessions[].notes", "sessions[].placement", "sessions[].placement.frameAlignment", "sessions[].placement.frameAlignment.correction", "sessions[].placement.frameAlignment.evidence", "sessions[].placement.frameAlignment.reason", "sessions[].placement.frameAlignment.residualMeters", "sessions[].placement.frameAlignment.shiftMeters", "sessions[].placement.frameAlignment.turnDegrees", "sessions[].placement.heightMeters",
        "sessions[].placement.position", "sessions[].placement.position.x", "sessions[].placement.position.y",
        "sessions[].placement.position.z", "sessions[].purpose", "sessions[].quality", "sessions[].quality.breath",
        "sessions[].quality.flagged", "sessions[].quality.gap", "sessions[].quality.kept",
        "sessions[].quality.minutesRun", "sessions[].quality.moved", "sessions[].quality.settling",
        "sessions[].quality.stuck", "sessions[].roomID", "sessions[].sensorID", "sessions[].sensorIntervalSeconds",
        "sessions[].startedAt", "sessions[].stoppedAt", "sessions[].stoppedBySensorLimit"
    ]
    static let co2SensorSpot: Set<String> = [
        "schemaVersion", "position", "position.x", "position.y", "position.z", "placedAt", "scanCapturedAt", "readingID",
        "readingKeptIt", "notUsedBecause", "notUsedAt"
    ]
    static let ventMoves: Set<String> = [
        "records", "records[].appBuild", "records[].detectionMethod", "records[].distanceMeters", "records[].far",
        "records[].from", "records[].from.x", "records[].from.y", "records[].from.z", "records[].hvacID",
        "records[].id", "records[].outcome", "records[].outside", "records[].placementMethod", "records[].recordedAt",
        "records[].source", "records[].surface", "records[].surfaceDistanceMeters", "records[].surfaceNearby",
        "records[].to", "records[].to.x", "records[].to.y", "records[].to.z", "records[].turnedToFaceRoom",
        "records[].ventType", "roomID", "schemaVersion"
    ]
    static let scanAlignment: Set<String> = [
        "acknowledgedUnchecked", "checkedAt", "notChecked", "result", "result.agreeingCount",
        "result.anchorSampleCount", "result.depthSampleCount", "result.directions", "result.directions[].agreeingCount",
        "result.directions[].behindCount", "result.directions[].behindMedianMeters",
        "result.directions[].facingDegrees", "result.directions[].inFrontCount",
        "result.directions[].inFrontMedianMeters", "result.directions[].inOpeningCount",
        "result.directions[].excusedWithTheWallOpposite", "result.directions[].isCluttered", "result.directions[].sampleCount",
        "result.directions[].turnDegrees", "result.facingNoWallCount",
        "result.findingKind", "result.floorFoundMeters",
        "result.floorHasALevelUnderIt", "result.floorHighestMeters", "result.floorLevelBelowCameraMeters",
        "result.floorLowestMeters", "result.floorOffsetMeters",
        "result.floorSampleCount", "result.floorWasJudged", "result.furnitureSampleCount", "result.ignoredSampleCount",
        "result.medianDistanceMeters", "result.reason", "result.ruleVersion", "result.sampleCount",
        "result.samplesAtModelFloorCount", "result.underFloorSampleCount", "result.uprightFacingsSeen",
        "result.verdict", "result.wallDirectionCount", "result.wallDirectionsHardlySeenCount", "roomID",
        "scanFrameMeasured", "scanFrameOffset", "scanFrameOffset.residualMeters", "scanFrameOffset.shiftXMeters", "scanFrameOffset.shiftZMeters",
        "scanFrameOffset.turnDegrees", "scanFrameOffset.turnErrorDegrees", "scanFrameOffset.wallSamples",
        "schemaVersion", "userOverride"
    ]
    static let levelPoints: Set<String> = ["gridMeters", "points", "savedAt", "version"]
    static let worldMapRecord: Set<String> = [
        "anchorCount", "bytes", "includesTheMarker", "mappingStatus", "roomID", "savedAt", "savedOn", "schemaVersion",
        "secondsToGetTheMap", "session"
    ]

    /// Stored fields that are not keys of their file where their type is, named by their type, with the reason.
    static let notWritten: [String: Set<String>] = [
        // Review of task 98: the steady clock mark stays on the iPad. A stretch (`DateInterval`) is written as its start
        // and its duration.
        // Task 132, review 4: the distance to the nearest seat with toilets included is for the spot choice only and isn't
        // saved, so the fresh air estimate and the export read the same seat fields as before.
        "co2-sessions.json": ["CO2Session.startClock", "DateInterval.end", "MonitorPlacementCheck.nearestSeatMeters"],
        // Task 88: Vision's numbers of candidate pictures stay on the iPad (`ExportHVACAnswers`).
        "hvac-answers.json": ["HVACAnswerFacts.featurePrint"],
        // Position checks after the scan are not stored, so the check of the scan never has these (EXPORT-FORMAT.md).
        "scan-alignment.json": ["ScanAlignmentResult.floorChangeSinceScanMeters", "ScanAlignmentResult.floorMovedSinceTheScan"],
    ]

    /// Types with fields the demo's file never holds, as the walk lists them, with the reason.
    static let leftEmpty: [String: Set<String>] = [
        // The steady clock mark stays on the iPad, so the file read back never has one (`notWritten`).
        "co2-sessions.json": ["CO2ClockMark at sessions[].startClock"],
        // Vision's numbers of candidate pictures stay on the iPad, so the file read back never has one (`notWritten`).
        "hvac-answers.json": ["HVACFeaturePrint at entries[].facts.featurePrint"],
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

/// The type inside an optional, so a nil one can be told apart from a plain value.
protocol OptionalProbe {
    static var wrappedType: Any.Type { get }
}

extension Optional: OptionalProbe {
    static var wrappedType: Any.Type { Wrapped.self }
}

/// The type of an array's items, so an empty one can be told apart from a list of plain values.
protocol SequenceProbe {
    static var elementType: Any.Type { get }
}

extension Array: SequenceProbe {
    static var elementType: Any.Type { Element.self }
}

extension Set: SequenceProbe {
    static var elementType: Any.Type { Element.self }
}

extension Dictionary: SequenceProbe {
    static var elementType: Any.Type { Value.self }
}
