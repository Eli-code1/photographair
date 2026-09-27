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

    /// Version 1 is the only version so far. When version 2 exists, add a case that decodes the
    /// version 1 shape and converts it, so studies saved by older builds stay readable.
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data, file: String) throws -> T {
        let version = try schemaVersion(in: data, file: file)
        switch version {
        case 1:
            do {
                return try JSONCoding.decoder().decode(T.self, from: data)
            } catch {
                throw PersistenceError.corruptFile(file: file)
            }
        default:
            throw PersistenceError.unsupportedSchemaVersion(found: version, file: file)
        }
    }
}
