import Foundation

/// A minimal ZIP writer (iOS has no public one and the project allows no third party code).
/// Entries are written in sorted path order so the same input and date give the same bytes.
public enum ZipArchiveWriter {
    /// Zips the CONTENTS of `directory` so that every entry path starts with `rootFolderName/`.
    /// Directories are implied by entry paths and not written as entries. Symbolic links are
    /// skipped so an export can never pull in files from outside the project folder.
    /// On any error the partial archive is removed.
    public static func createArchive(at archiveURL: URL, fromDirectory directory: URL, rootFolderName: String, modificationDate: Date = Date()) throws {
        guard ZipFormat.isSafeEntryPath(rootFolderName), !rootFolderName.contains("/") else {
            throw ZipArchiveError.invalidPath(rootFolderName)
        }
        let sources = try collectFiles(in: directory, rootFolderName: rootFolderName)
        guard sources.count <= ZipFormat.maximumPlainEntryCount else {
            throw ZipArchiveError.cannotWrite("Too many files for a ZIP archive without ZIP64 (\(sources.count)).")
        }

        guard FileManager.default.createFile(atPath: archiveURL.path, contents: nil) else {
            throw ZipArchiveError.cannotWrite("Could not create \(archiveURL.lastPathComponent).")
        }
        do {
            let handle = try openForWriting(archiveURL)
            defer { try? handle.close() }
            var writer = ArchiveStream(handle: handle, timestamp: DOSTimestamp(modificationDate))
            for source in sources {
                try writer.addEntry(path: source.entryPath, contents: try readSource(source.url))
            }
            try writer.finish()
        } catch {
            try? FileManager.default.removeItem(at: archiveURL)
            throw error
        }
    }

    private struct SourceFile {
        var entryPath: String
        var url: URL
    }

    private static func collectFiles(in directory: URL, rootFolderName: String) throws -> [SourceFile] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ZipArchiveError.cannotReadSource(directory.path)
        }
        var files: [SourceFile] = []
        try walk(directory, entryPrefix: rootFolderName, into: &files)
        for file in files where !ZipFormat.isSafeEntryPath(file.entryPath) {
            throw ZipArchiveError.invalidPath(file.entryPath)
        }
        return files.sorted { $0.entryPath < $1.entryPath }
    }

    /// Builds entry paths from directory listing names rather than by trimming absolute paths,
    /// because the temporary and container folders reach the same place through /var and
    /// /private/var and string prefixes would not line up.
    private static func walk(_ folder: URL, entryPrefix: String, into files: inout [SourceFile]) throws {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])
        } catch {
            throw ZipArchiveError.cannotReadSource(folder.path)
        }
        for child in children {
            let values: URLResourceValues
            do {
                values = try child.resourceValues(forKeys: Set(keys))
            } catch {
                throw ZipArchiveError.cannotReadSource(child.path)
            }
            let entryPath = entryPrefix + "/" + child.lastPathComponent
            if values.isSymbolicLink == true {
                continue
            } else if values.isDirectory == true {
                try walk(child, entryPrefix: entryPath, into: &files)
            } else if values.isRegularFile == true {
                files.append(SourceFile(entryPath: entryPath, url: child))
            }
        }
    }

    /// The file is mapped into memory, not read. That is only safe for a file that nothing
    /// changes while the archive is written: a mapped file that is cut short under the reader
    /// stops the app. So this writer may only be given files of the private staging folder of
    /// the export, which the packager wrote itself and nothing else writes to. It must never be
    /// pointed at the files of a project.
    private static func readSource(_ url: URL) throws -> Data {
        // Checked before reading so a huge file is refused without loading it into memory.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = (attributes?[.size] as? NSNumber)?.uint64Value, size > ZipFormat.maximumPlainSize {
            throw ZipArchiveError.cannotWrite("\(url.lastPathComponent) is larger than 4 GB, which needs ZIP64.")
        }
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ZipArchiveError.cannotReadSource(url.path)
        }
    }

    private static func openForWriting(_ url: URL) throws -> FileHandle {
        do {
            return try FileHandle(forWritingTo: url)
        } catch {
            throw ZipArchiveError.cannotWrite("Could not open \(url.lastPathComponent) for writing.")
        }
    }
}

/// Appends local entries to the file and remembers what the central directory needs.
private struct ArchiveStream {
    let handle: FileHandle
    let timestamp: DOSTimestamp
    private var offset: UInt64 = 0
    private var centralDirectory = Data()
    private var entryCount = 0

    init(handle: FileHandle, timestamp: DOSTimestamp) {
        self.handle = handle
        self.timestamp = timestamp
    }

    mutating func addEntry(path: String, contents: Data) throws {
        let name = Data(path.utf8)
        guard name.count <= Int(UInt16.max) else {
            throw ZipArchiveError.invalidPath(path)
        }
        guard UInt64(contents.count) <= ZipFormat.maximumPlainSize, offset <= ZipFormat.maximumPlainSize else {
            throw ZipArchiveError.cannotWrite("The archive would be larger than 4 GB, which needs ZIP64.")
        }
        let crc = ZipCodec.crc32(contents)
        let deflated = ZipCodec.deflate(contents)
        let method = deflated == nil ? ZipFormat.methodStored : ZipFormat.methodDeflate
        let versionNeeded = deflated == nil ? ZipFormat.versionNeededStored : ZipFormat.versionNeededDeflate
        let payload = deflated ?? contents
        let localHeaderOffset = UInt32(offset)

        var local = Data(capacity: ZipFormat.localFileHeaderSize + name.count)
        local.appendLittleEndian(ZipFormat.localFileHeaderSignature)
        local.appendLittleEndian(versionNeeded)
        local.appendLittleEndian(ZipFormat.utf8NameFlag)
        local.appendLittleEndian(method)
        local.appendLittleEndian(timestamp.time)
        local.appendLittleEndian(timestamp.date)
        local.appendLittleEndian(crc)
        local.appendLittleEndian(UInt32(payload.count))
        local.appendLittleEndian(UInt32(contents.count))
        local.appendLittleEndian(UInt16(name.count))
        local.appendLittleEndian(UInt16(0))
        local.append(name)
        try write(local)
        try write(payload)

        var central = Data(capacity: ZipFormat.centralDirectoryHeaderSize + name.count)
        central.appendLittleEndian(ZipFormat.centralDirectorySignature)
        central.appendLittleEndian(ZipFormat.versionMadeBy)
        central.appendLittleEndian(versionNeeded)
        central.appendLittleEndian(ZipFormat.utf8NameFlag)
        central.appendLittleEndian(method)
        central.appendLittleEndian(timestamp.time)
        central.appendLittleEndian(timestamp.date)
        central.appendLittleEndian(crc)
        central.appendLittleEndian(UInt32(payload.count))
        central.appendLittleEndian(UInt32(contents.count))
        central.appendLittleEndian(UInt16(name.count))
        central.appendLittleEndian(UInt16(0))            // extra field length
        central.appendLittleEndian(UInt16(0))            // comment length
        central.appendLittleEndian(UInt16(0))            // disk number start
        central.appendLittleEndian(UInt16(0))            // internal attributes
        central.appendLittleEndian(ZipFormat.regularFileExternalAttributes)
        central.appendLittleEndian(localHeaderOffset)
        central.append(name)
        centralDirectory.append(central)
        entryCount += 1
    }

    mutating func finish() throws {
        let directoryOffset = offset
        let directorySize = UInt64(centralDirectory.count)
        guard directoryOffset <= ZipFormat.maximumPlainSize, directorySize <= ZipFormat.maximumPlainSize else {
            throw ZipArchiveError.cannotWrite("The archive would be larger than 4 GB, which needs ZIP64.")
        }
        var end = Data(capacity: ZipFormat.endOfCentralDirectorySize)
        end.appendLittleEndian(ZipFormat.endOfCentralDirectorySignature)
        end.appendLittleEndian(UInt16(0))                // number of this disk
        end.appendLittleEndian(UInt16(0))                // disk where the central directory starts
        end.appendLittleEndian(UInt16(entryCount))
        end.appendLittleEndian(UInt16(entryCount))
        end.appendLittleEndian(UInt32(directorySize))
        end.appendLittleEndian(UInt32(directoryOffset))
        end.appendLittleEndian(UInt16(0))                // comment length
        try write(centralDirectory)
        try write(end)
    }

    private mutating func write(_ data: Data) throws {
        do {
            try handle.write(contentsOf: data)
        } catch {
            throw ZipArchiveError.cannotWrite("Writing the archive failed: \(error.localizedDescription)")
        }
        offset += UInt64(data.count)
    }
}
