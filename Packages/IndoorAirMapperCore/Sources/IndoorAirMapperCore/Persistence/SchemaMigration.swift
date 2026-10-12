import Foundation

/// Every JSON file the app reads passes through here, so a file written by a newer app version is
/// refused instead of being half understood and then overwritten (spec §71, §96).
public enum SchemaMigration {
    private struct Header: Decodable {
        var schemaVersion: Int
    }

    /// Throws `.corruptFile` when the data is not a JSON object with an integer `schemaVersion`.
    public static func schemaVersion(in data: Data, file: String) throws -> Int {
        do {
            return try JSONDecoder().decode(Header.self, from: data).schemaVersion
        } catch {
            throw PersistenceError.corruptFile(file: file)
        }
    }

    /// Version 1 is the version of every file. A file with a version of its own
    /// (`SchemaVersionedDocument`) also has the versions up to it: airflow.json version 2 (task 50,
    /// the fan picture) and 3 (task 68, only walls hide a place), hvac-answers.json version 2 (task 52, the look of a picture). Their newer
    /// versions only add optional keys and values, so every version decodes the same way, and an
    /// older file keeps what it has.
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data, file: String) throws -> T {
        let version = try schemaVersion(in: data, file: file)
        let newest = (T.self as? any SchemaVersionedDocument.Type)?.currentSchemaVersion ?? SchemaVersion.current
        guard version >= 1, version <= newest else {
            throw PersistenceError.unsupportedSchemaVersion(found: version, file: file)
        }
        do {
            return try JSONCoding.decoder().decode(T.self, from: data)
        } catch {
            throw PersistenceError.corruptFile(file: file)
        }
    }
}
