import Foundation

/// Crash-safe file writes (spec §95). A write goes to "<name>.tmp-<uuid>" in the destination
/// folder, is flushed and checked, and only then renamed over the destination. rename(2) replaces
/// the destination in one step on the same volume, so if the app is killed or the disk fills at any
/// point, the destination holds either the complete old file or the complete new one, never a mix.
public struct FileStore: Sendable {
    static let temporaryMarker = ".tmp-"
    static let unreadableSourceReason = "the source file could not be read"

    private let sync: FileSyncCalls

    public init() {
        sync = .system
    }

    /// For tests, which put their own calls in place of the ones of the system.
    init(sync: FileSyncCalls) {
        self.sync = sync
    }

    /// The value is encoded, written, then decoded back through `SchemaMigration`, so a file is only
    /// ever replaced by one that this app can read again (including its `schemaVersion`).
    public func writeAtomically<T: Codable & Sendable>(_ value: T, to url: URL) throws {
        let file = url.lastPathComponent
        let data: Data
        do {
            data = try JSONCoding.encoder().encode(value)
        } catch {
            // Encoding throws for NaN or infinity, which is what keeps bad numbers off disk.
            throw PersistenceError.writeFailed(file: file, reason: "the data contained a value that cannot be saved")
        }
        try replace(url) { temporaryURL in
            try writeAndFlush(data, to: temporaryURL, file: file)
            let written: Data
            do {
                written = try Data(contentsOf: temporaryURL)
            } catch {
                throw PersistenceError.writeFailed(file: file, reason: "the saved copy could not be read back")
            }
            do {
                _ = try SchemaMigration.decode(T.self, from: written, file: file)
            } catch {
                throw PersistenceError.writeFailed(file: file, reason: "the saved copy did not match what was written")
            }
        }
    }

    public func writeAtomically(data: Data, to url: URL) throws {
        let file = url.lastPathComponent
        try replace(url) { temporaryURL in
            try writeAndFlush(data, to: temporaryURL, file: file)
        }
    }

    /// Goes through `SchemaMigration`. A missing or unreadable file is reported as `.corruptFile`;
    /// callers that treat a missing file as "nothing saved yet" check for it first.
    public func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let file = url.lastPathComponent
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PersistenceError.corruptFile(file: file)
        }
        return try SchemaMigration.decode(T.self, from: data, file: file)
    }

    /// Streams a copy instead of loading it into memory, because room models can be large.
    func copyAtomically(from sourceURL: URL, to url: URL) throws {
        let file = url.lastPathComponent
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: sourceURL.path) else {
            throw PersistenceError.writeFailed(file: file, reason: Self.unreadableSourceReason)
        }
        try replace(url) { temporaryURL in
            do {
                try FileManager.default.copyItem(at: sourceURL, to: temporaryURL)
                try flush(temporaryURL, as: file)
            } catch {
                throw PersistenceError.writeFailed(file: file, reason: "the file could not be copied into the project")
            }
        }
    }

    // MARK: Helpers

    private func replace(_ url: URL, preparingTemporaryFile prepare: (URL) throws -> Void) throws {
        let file = url.lastPathComponent
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw PersistenceError.writeFailed(file: file, reason: "the folder could not be created")
        }
        let temporaryURL = folder.appendingPathComponent(file + Self.temporaryMarker + UUID().uuidString)
        do {
            try prepare(temporaryURL)
            try rename(temporaryURL, over: url, file: file)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    private func writeAndFlush(_ data: Data, to temporaryURL: URL, file: String) throws {
        do {
            try data.write(to: temporaryURL, options: .withoutOverwriting)
            try flush(temporaryURL, as: file)
        } catch {
            throw PersistenceError.writeFailed(file: file, reason: "the file could not be written to storage")
        }
    }

    /// Flushes to storage before the rename, so a power loss cannot leave a renamed but empty
    /// file. How hard goes by `file`, the name the temporary file will have after the rename.
    private func flush(_ temporaryURL: URL, as file: String) throws {
        let handle = try FileHandle(forWritingTo: temporaryURL)
        defer { try? handle.close() }
        try FileDurability.of(fileNamed: file).flush(handle.fileDescriptor, with: sync)
    }

    private func rename(_ temporaryURL: URL, over url: URL, file: String) throws {
        let status = temporaryURL.withUnsafeFileSystemRepresentation { source in
            url.withUnsafeFileSystemRepresentation { destination -> Int32 in
                guard let source, let destination else { return -1 }
                return Foundation.rename(source, destination)
            }
        }
        guard status == 0 else {
            throw PersistenceError.writeFailed(file: file, reason: "the new version could not replace the old one")
        }
    }
}
