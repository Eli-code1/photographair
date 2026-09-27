import Foundation

/// Version written into the root of every JSON file the app saves or exports (spec §71).
public enum SchemaVersion {
    public static let current = 1
}

/// All lengths and coordinates are meters in ARKit world space (spec §146).
public enum CoordinateUnits {
    public static let meters = "meters"
}
