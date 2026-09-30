import Foundation

/// manifest.json against the archive it is in. A reader who takes counts and sizes from the
/// manifest must get what the files really hold. One check per room and kind, so an export with
/// many photos does not fill the report with a line for every file.
extension ArchiveChecks {
    mutating func checkManifest(against expectation: ExportExpectation) {
        for expected in expectation.rooms {
            let folder = "rooms/\(expected.folderName)"
            // A room that the manifest does not have is reported by the check of the rooms.
            guard let room = manifestRooms.first(where: { $0.folder == folder }) else { continue }
            checkCounts(of: room, expected: expected, folder: folder)
            checkFiles(of: room, folder: folder)
        }
    }

    private mutating func checkCounts(of room: ExportManifestRoom, expected: ExportExpectedRoom, folder: String) {
        var wrong: [String] = []
        if room.samplerCount != expected.samplerCount {
            wrong.append("manifest.json says \(room.samplerCount) samplers for \(folder), expected \(expected.samplerCount).")
        }
        if room.hvacCount != expected.hvacCount {
            wrong.append("manifest.json says \(room.hvacCount) HVAC features for \(folder), expected \(expected.hvacCount).")
        }
        if room.photoCount != expected.photoPaths.count {
            wrong.append("manifest.json says \(room.photoCount) photos for \(folder), expected \(expected.photoPaths.count).")
        }
        record("manifest.json counts of \(folder) match", wrong.isEmpty, wrong.joined(separator: "\n"))
    }

    /// Sizes come from the central directory of the archive, so no file is unpacked for this.
    private mutating func checkFiles(of room: ExportManifestRoom, folder: String) {
        let prefix = "\(root)/\(folder)/"
        var inArchive: [String: Int] = [:]
        for entry in reader.entries where entry.path.hasPrefix(prefix) {
            inArchive[String(entry.path.dropFirst(prefix.count))] = entry.uncompressedSize
        }
        var wrong: [String] = []
        for file in room.files {
            guard let size = inArchive.removeValue(forKey: file.path) else {
                wrong.append("\(folder)/\(file.path) is listed in manifest.json but missing from the archive.")
                continue
            }
            if size != file.bytes {
                wrong.append("manifest.json says \(file.bytes) bytes for \(folder)/\(file.path), the file has \(size).")
            }
        }
        for path in inArchive.keys.sorted() {
            wrong.append("\(folder)/\(path) is in the archive but not listed in manifest.json.")
        }
        record("manifest.json files of \(folder) match", wrong.isEmpty, wrong.joined(separator: "\n"))
    }

    /// Every JSON file that the export writes says which version of its shape it has. The files
    /// that are copied as they were saved (the RoomPlan files and scan-alignment.json) are not
    /// checked here. A file that is missing or does not parse is reported by its own check.
    mutating func checkSchemaVersions(of expectation: ExportExpectation) {
        var paths = ["manifest.json", "project.json", ExportHVACAnswersDocument.fileName]
        for room in expectation.rooms {
            paths += ["room.json", "annotations.json", "airflow.json", OpeningStateExport.jsonFileName, "room-geometry.json"].map {
                "rooms/\(room.folderName)/\($0)"
            }
        }
        var wrong: [String] = []
        for path in paths {
            guard let data = data(path), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let version = json["schemaVersion"] as? Int
            // Task 50: airflow.json has its own version; an older estimate is exported as it was saved.
            let allowed = path.hasSuffix("/airflow.json") ? SchemaVersion.current...AirflowDocument.currentSchemaVersion : SchemaVersion.current...SchemaVersion.current
            if version.map(allowed.contains) != true {
                let expected = allowed.count == 1 ? "\(SchemaVersion.current)" : "\(allowed.lowerBound) to \(allowed.upperBound)"
                wrong.append("\(path) has schema version \(version.map(String.init) ?? "none"), expected \(expected).")
            }
        }
        record("schema versions match", wrong.isEmpty, wrong.joined(separator: "\n"))
    }
}
