import Foundation

/// What `ProjectPackager` staged, and what the finished archive must therefore contain.
struct PackagedProject: Sendable {
    var archiveBaseName: String
    var expectation: ExportExpectation
    var roomCount: Int
    var samplerCount: Int
    var hvacCount: Int
}

/// Lays out one project in a staging folder (spec §78, plus room-geometry.json,
/// captured-room-data.json, and training/). The store is only read, never written (spec §134).
///
/// The app may still be saving while this runs. Files are copied with a plain read rather than a
/// memory map, because a mapped file that is replaced mid-copy can crash the process; a plain read
/// either gets a complete old or new file, or fails and is reported.
struct ProjectPackager: Sendable {
    let store: any ProjectStoring
    let appVersion: String
    let exportedAt: Date
    /// Task b102: the lab's term map, written unchanged at the top of the ZIP. Nil leaves it out.
    var ontologyTerms: Data? = nil

    /// Copied as they are when present. The HVAC candidate cache is a device-only working file,
    /// not part of the scientific record. scan-alignment.json is part of it: it says whether the
    /// positions of a room can be trusted to line up with its room model. The world map and its
    /// record are part of it since task 53: positions placed on a later visit were put into the
    /// frame of the scan with that map. The measured points of level surfaces since task 129: with them a reader can
    /// tell whether a furniture box of room-geometry.json sits where the iPad measured the real top.
    private static let copiedArtifacts: [RoomArtifact] = [
        .usdz, .capturedRoom, .capturedRoomData, .scanAlignment, .worldMap, .worldMapRecord, .levelPoints,
    ]
    private static let skippedRoomReason = "The project lists this room, but its room.json is missing or could not be read, so it was left out of this export."

    func stage(projectID: UUID, into directory: URL) async throws -> PackagedProject {
        let project: Project
        let summaries: [RoomSummary]
        do {
            project = try await store.loadProject(id: projectID)
            summaries = try await store.roomSummaries(projectID: projectID)
        } catch {
            AppLog.export.error("Export could not read project: \(String(describing: error), privacy: .public)")
            throw ExportError.failedToCreateArchive(reason: "the project could not be read")
        }
        let rooms = summaries.map(\.room)
        let exportedIDs = Set(rooms.map(\.id))
        var skipped: [ExportSkippedRoom] = []
        for roomID in project.roomIDs where !exportedIDs.contains(roomID) && !skipped.contains(where: { $0.roomID == roomID }) {
            AppLog.export.error("Room \(roomID.uuidString, privacy: .public) skipped: room data missing")
            skipped.append(ExportSkippedRoom(roomID: roomID, reason: Self.skippedRoomReason))
        }

        let folderNames = ExportNaming.roomFolderNames(for: rooms)
        var manifestRooms: [ExportManifestRoom] = []
        var expectedRooms: [ExportExpectedRoom] = []
        var references: [ExportRoomReference] = []
        for room in rooms {
            let folderName = folderNames[room.id] ?? ExportNaming.fallbackRoomFolder
            let staged = try await stageRoom(room, projectID: projectID, folderName: folderName, root: directory)
            manifestRooms.append(staged.manifest)
            expectedRooms.append(staged.expectation)
            references.append(ExportRoomReference(id: room.id, name: room.name, folder: staged.manifest.folder))
        }

        try write(try encode(ExportProjectDocument(project, rooms: references), file: "project.json"), to: directory.appendingPathComponent("project.json"))
        let answers = await ExportHVACAnswersDocument.make(store: store, projectID: project.id)
        try write(try encode(answers, file: ExportHVACAnswersDocument.fileName), to: directory.appendingPathComponent(ExportHVACAnswersDocument.fileName))
        let ontologyVersion = try stageOntologyTerms(into: directory)
        try write(Data(ExportReadme.text(projectName: project.name, appVersion: appVersion, exportedAt: exportedAt, ontologyVersion: ontologyVersion).utf8), to: directory.appendingPathComponent("README.txt"))
        let manifest = ExportManifest(
            schemaVersion: SchemaVersion.current,
            appVersion: appVersion,
            exportedAt: exportedAt,
            projectID: project.id,
            projectName: project.name,
            coordinateUnits: CoordinateUnits.meters,
            rooms: manifestRooms,
            skippedRooms: skipped,
            ontologyTerms: ontologyVersion == nil ? nil : OntologyTerms.fileName,
            ontologyVersion: ontologyVersion
        )
        try write(try encode(manifest, file: "manifest.json"), to: directory.appendingPathComponent("manifest.json"))

        let baseName = ExportNaming.archiveBaseName(projectName: project.name)
        return PackagedProject(
            archiveBaseName: baseName,
            expectation: ExportExpectation(rootFolderName: baseName, rooms: expectedRooms),
            roomCount: manifestRooms.count,
            samplerCount: manifestRooms.reduce(0) { $0 + $1.samplerCount },
            hvacCount: manifestRooms.reduce(0) { $0 + $1.hvacCount }
        )
    }

    /// Task b102: writes the term map as it ships and returns the ontology's version, nil without a
    /// map. A map that can't be read stops the export rather than going out broken.
    private func stageOntologyTerms(into directory: URL) throws -> String? {
        guard let ontologyTerms else { return nil }
        let version: String
        do {
            version = try OntologyTerms.decode(ontologyTerms).ontology.version
        } catch {
            AppLog.export.error("The term map could not be read: \(String(describing: error), privacy: .public)")
            throw ExportError.failedToCreateArchive(reason: "the lab's term map could not be read")
        }
        try write(ontologyTerms, to: directory.appendingPathComponent(OntologyTerms.fileName))
        return version
    }

    // MARK: Rooms

    private func stageRoom(_ room: RoomRecord, projectID: UUID, folderName: String, root: URL) async throws -> (manifest: ExportManifestRoom, expectation: ExportExpectedRoom) {
        var annotations: RoomAnnotations
        let geometry: RoomGeometry?
        let airflow: AirflowDocument
        // Audit STORE-5: each file on its own, so the error names the one that couldn't be read.
        func read<T>(_ file: String, _ load: () async throws -> T) async throws -> T {
            do {
                return try await load()
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): \(file, privacy: .public) could not be read: \(String(describing: error), privacy: .public)")
                throw ExportError.roomFileUnreadable(roomName: room.name, file: file)
            }
        }
        annotations = try await read("annotations.json") { try await store.loadAnnotations(projectID: projectID, roomID: room.id) }
        geometry = try await read("room-geometry.json") { try await store.loadGeometry(projectID: projectID, roomID: room.id) }
        airflow = try await read("airflow.json") { try await store.loadAirflow(projectID: projectID, roomID: room.id) }
        // Task 133: every exported position is in the scan's frame (a file from before with hand-placed positions on the
        // model's numbers is read as the app saves it from now on), and the values worked out from positions and the
        // model (the samplers' distances) use the model moved there. room-geometry.json is exported as RoomPlan made it.
        let scanAlignment = await store.loadScanAlignment(projectID: projectID, roomID: room.id)
        annotations = HandPlacedFrame.inTheScansFrame(annotations, offset: scanAlignment?.scanFrameOffset)
        let geometryInTheScanFrame = CameraRoomModel.inTheScanFrame(geometry, alignment: scanAlignment)

        // Everything below reads this list, so a picture marked to stay is in no file of the export.
        annotations.photos = try await photosToExport(annotations.photos, room: room, projectID: projectID)

        let folder = "rooms/\(folderName)"
        let directory = root.appendingPathComponent("rooms", isDirectory: true).appendingPathComponent(folderName, isDirectory: true)
        // Task b86a: whether the room was recorded while Send to the lab was off, and what the person chose.
        let offState = await store.roomDirectoryURL(projectID: projectID, roomID: room.id).map { SyncOffChoice.state(roomDirectory: $0) } ?? .notRecordedWhileOff
        try write(try encode(ExportRoomDocument(room, folder: folder, offState: offState), file: "room.json"), to: directory.appendingPathComponent("room.json"))
        try write(try encode(ExportAnnotationsDocument(room: room, annotations: annotations, geometry: geometryInTheScanFrame), file: "annotations.json"), to: directory.appendingPathComponent("annotations.json"))
        try write(Data(CSVExporter.samplersCSV(roomID: folderName, samplers: annotations.samplers, floorY: geometry?.floorY).utf8), to: directory.appendingPathComponent("samplers.csv"))
        try write(Data(CSVExporter.hvacCSV(roomID: folderName, hvac: annotations.hvac).utf8), to: directory.appendingPathComponent("hvac.csv"))
        try write(try encode(ExportAirflowDocument(airflow), file: "airflow.json"), to: directory.appendingPathComponent("airflow.json"))
        for file in try await OpeningStateExport.files(store: store, room: room, projectID: projectID, folderName: folderName, geometry: geometry, annotations: annotations) {
            try write(file.data, to: directory.appendingPathComponent(file.name))
        }
        // Task b85: every vent moved into the room, an empty list for a room without one.
        let ventMoves = try await VentMoveExport.file(store: store, room: room, projectID: projectID)
        try write(ventMoves.data, to: directory.appendingPathComponent(ventMoves.name))
        // Task 82: the CO2 readings of the room, the header alone for a room without a sensor.
        let readings = try await CO2ReadingsExport.file(store: store, room: room, projectID: projectID)
        try write(readings.data, to: directory.appendingPathComponent(readings.name))
        // Task 89: the room's guided CO2 sessions, an empty list for a room without one.
        let sessions = try await CO2ReadingsExport.sessionsFile(store: store, room: room, projectID: projectID)
        try write(sessions.data, to: directory.appendingPathComponent(sessions.name))
        // Task 111: the sensor's spot placed on the Room Scanned screen, when there is one.
        if let spot = try await CO2ReadingsExport.spotFromTheScanFile(store: store, room: room, projectID: projectID) {
            try write(spot.data, to: directory.appendingPathComponent(spot.name))
        }
        // The logs saved before a sensor's setup, when there are any.
        for log in try await CO2ReadingsExport.sensorLogFiles(store: store, room: room, projectID: projectID) {
            try write(log.data, to: directory.appendingPathComponent(log.name))
        }
        if let geometry {
            try write(try encode(geometry, file: "room-geometry.json"), to: directory.appendingPathComponent("room-geometry.json"))
        }

        var alignment: ScanAlignmentDocument?
        var worldMap: WorldMapRecord?
        var storeHasModel = false
        for kind in Self.copiedArtifacts {
            guard let source = await store.artifactURL(kind, projectID: projectID, roomID: room.id) else { continue }
            guard let data = readPlainly(source) else {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): \(kind.fileName, privacy: .public) could not be read")
                throw ExportError.roomFileUnreadable(roomName: room.name, file: kind.fileName)
            }
            if kind == .usdz {
                // Review of task 92, L5: an empty model is left out like a missing one.
                guard !data.isEmpty else { continue }
                storeHasModel = true
            }
            try write(data, to: directory.appendingPathComponent(kind.fileName))
            if kind == .scanAlignment {
                // A file that cannot be read stays in the archive, and validation reports it.
                alignment = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data)
            }
            if kind == .worldMapRecord {
                worldMap = (try? JSONCoding.decoder().decode(WorldMapRecord.self, from: data)).flatMap { $0.roomID == room.id ? $0 : nil }
            }
        }
        await copyPhotos(annotations.photos, room: room, projectID: projectID, into: directory)
        try await copyTraining(room: room, projectID: projectID, into: directory)

        let files = listFiles(in: directory)
        let manifest = ExportManifestRoom(
            roomID: room.id,
            roomName: room.name,
            folder: folder,
            files: files,
            hasUSDZ: files.contains { $0.path == RoomArtifact.usdz.fileName },
            geometrySource: room.geometrySource,
            samplerCount: annotations.samplers.count,
            hvacCount: annotations.hvac.count,
            photoCount: annotations.photos.count,
            alignmentVerdict: alignment?.result.verdict,
            alignmentUserOverride: alignment?.userOverride ?? false,
            alignmentAcknowledgedUnchecked: alignment?.acknowledgedUnchecked ?? false,
            // What leaves the app says both: what the scan was called, and what its numbers
            // are worth by the rule of today.
            alignmentVerdictByCurrentRule: alignment.map { ScanAlignmentCheck.verdictToday(of: $0.result) },
            alignmentRuleVersion: alignment?.result.ruleVersion,
            alignmentFindingKind: alignment.flatMap { ScanFindings.kindToday(of: $0.result, notChecked: $0.notChecked) },
            // The size is the one of the copied file, the status the one the record says.
            worldMapStatus: files.contains { $0.path == RoomArtifact.worldMap.fileName } ? worldMap?.mappingStatus : nil,
            worldMapBytes: files.first { $0.path == RoomArtifact.worldMap.fileName }?.bytes
        )
        let expectation = ExportExpectedRoom(
            folderName: folderName,
            samplerCount: annotations.samplers.count,
            hvacCount: annotations.hvac.count,
            photoPaths: annotations.photos.map(\.relativePath),
            // Audit STORE-2: a model the room has must arrive whole; a scan whose model couldn't be made is exported
            // without it (`hasUSDZ` false), instead of blocking every export of the project.
            requiresUSDZ: storeHasModel
        )
        return (manifest, expectation)
    }

    /// Leaves out the photos a person marked "Stays on this iPad" on Check pictures, by the mark the
    /// sync reads. A photo nobody has decided about stays in the list, and so does one that can't be
    /// read, for validation to name.
    private func photosToExport(_ photos: [PhotoAnnotation], room: RoomRecord, projectID: UUID) async throws -> [PhotoAnnotation] {
        guard !photos.isEmpty else { return [] }
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.id) else { return photos }
        guard let book = SyncPeopleBook.loadIfReadable(fromDirectory: directory) else {
            throw ExportError.failedToCreateArchive(reason: "the picture review for \(room.name) couldn't be read")
        }
        var kept: [PhotoAnnotation] = []
        for photo in photos {
            if Self.isSafePhotoPath(photo.relativePath),
               let source = await store.fileURL(relativePath: photo.relativePath, projectID: projectID, roomID: room.id),
               let hash = try? SyncManifest.sha256(ofFileAt: source),
               book.keepsOnThisIPad(sha256: hash) {
                continue
            }
            kept.append(photo)
        }
        if kept.count != photos.count {
            AppLog.export.info("Room \(room.id.uuidString, privacy: .public): \(photos.count - kept.count, privacy: .public) photos marked to stay were left out")
        }
        return kept
    }

    /// A photo that cannot be found or read is left out here, and validation then fails naming
    /// it, so the user learns which photo is missing instead of getting a silently incomplete
    /// archive (spec §81). Only paths inside photos/ are copied, so a hand-edited path such as
    /// "room.json" or "../x" can never overwrite or escape the staged room.
    private func copyPhotos(_ photos: [PhotoAnnotation], room: RoomRecord, projectID: UUID, into directory: URL) async {
        for photo in photos {
            guard Self.isSafePhotoPath(photo.relativePath),
                  let source = await store.fileURL(relativePath: photo.relativePath, projectID: projectID, roomID: room.id),
                  let data = readPlainly(source) else {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): a listed photo is missing or unreadable")
                continue
            }
            do {
                try write(data, to: directory.appendingPathComponent(photo.relativePath))
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): a photo could not be staged")
            }
        }
    }

    static func isSafePhotoPath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2, components.first == Substring(StoreFileNaming.photosFolder) else { return false }
        return components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }
    }

    /// training/ holds flat pairs of image and metadata files. Symbolic links and subfolders are
    /// ignored so nothing outside the room can be pulled in.
    private func copyTraining(room: RoomRecord, projectID: UUID, into directory: URL) async throws {
        guard let roomDirectory = await store.roomDirectoryURL(projectID: projectID, roomID: room.id) else { return }
        let source = roomDirectory.appendingPathComponent(StoreFileNaming.trainingFolder, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        } catch {
            // The folder exists, so its data would be lost without a trace if this were skipped.
            AppLog.export.error("Room \(room.id.uuidString, privacy: .public): training folder could not be listed: \(String(describing: error), privacy: .public)")
            throw ExportError.roomFileUnreadable(roomName: room.name, file: "training/")
        }
        let destination = directory.appendingPathComponent(StoreFileNaming.trainingFolder, isDirectory: true)
        let plainFiles = children.filter { child in
            let values = try? child.resourceValues(forKeys: keys)
            return values?.isRegularFile == true && values?.isSymbolicLink != true
        }
        for child in Self.completeTrainingPairs(in: plainFiles) {
            guard let data = readPlainly(child) else {
                throw ExportError.roomFileUnreadable(roomName: room.name, file: "training/\(child.lastPathComponent)")
            }
            try write(data, to: destination.appendingPathComponent(child.lastPathComponent))
        }
    }

    /// The files of `files` that belong to a complete training sample: an image and the .json
    /// of the same name. A lone file is what a stopped save left behind. It is of no use to a
    /// reader, so it is not exported. It stays where it is on the iPad.
    static func completeTrainingPairs(in files: [URL]) -> [URL] {
        let metadataExtension = "json"
        let byName = Dictionary(grouping: files) { $0.deletingPathExtension().lastPathComponent }
        return files.filter { file in
            let sample = byName[file.deletingPathExtension().lastPathComponent] ?? []
            let hasMetadata = sample.contains { $0.pathExtension.lowercased() == metadataExtension }
            let hasImage = sample.contains { $0.pathExtension.lowercased() != metadataExtension }
            return hasMetadata && hasImage
        }
    }

    // MARK: Files

    private func readPlainly(_ url: URL) -> Data? {
        try? Data(contentsOf: url, options: [])
    }

    private func encode<T: Encodable>(_ value: T, file: String) throws -> Data {
        do {
            return try JSONCoding.encoder().encode(value)
        } catch {
            throw ExportError.failedToEncodeMetadata(file: file)
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        } catch {
            throw ExportError.failedToCreateArchive(reason: "\(url.lastPathComponent) could not be written to the export folder")
        }
    }

    /// Every file in the staged room with its size, relative to the room folder, sorted.
    private func listFiles(in directory: URL) -> [ExportManifestFile] {
        let base = directory.resolvingSymlinksInPath().pathComponents.count
        var files: [ExportManifestFile] = []
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        while let item = enumerator?.nextObject() as? URL {
            guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { continue }
            let path = item.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
            files.append(ExportManifestFile(path: path, bytes: values.fileSize ?? 0))
        }
        return files.sorted { $0.path < $1.path }
    }
}
