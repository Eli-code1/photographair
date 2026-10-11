import Foundation

/// Version written into the root of every JSON file the app saves or exports (spec §71).
public enum SchemaVersion {
    public static let current = 1
}

/// A file whose own version went past `SchemaVersion.current`. `SchemaMigration` reads every
/// version from 1 to the file's own, and refuses a newer one.
public protocol SchemaVersionedDocument {
    static var currentSchemaVersion: Int { get }
}

/// All lengths and coordinates are meters in ARKit world space (spec §146).
public enum CoordinateUnits {
    public static let meters = "meters"
}
