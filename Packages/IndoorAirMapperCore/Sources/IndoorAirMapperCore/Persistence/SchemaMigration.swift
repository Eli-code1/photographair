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

    /// Version 1 is the version of every file, and airflow.json also has version 2 (task 50, the fan picture).
    /// Version 2 of airflow.json only adds optional keys and values, so both decode the same way, and a version 1
    /// file keeps its own estimate. A newer version of any other file would need its own case.
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data, file: String) throws -> T {
        let version = try schemaVersion(in: data, file: file)
        let isAirflowTwo = version == AirflowDocument.currentSchemaVersion && T.self == AirflowDocument.self
        switch version {
        case 1, _ where isAirflowTwo:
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
