import Foundation

/// Audit PIPE-4: a picture whose search throws, or doesn't come back within `detectionTimeoutSeconds`, is lost, as a
/// picture whose vent model fails already was; the search goes on with the next one. Only `maximumInARow` lost pictures
/// in a row stop it for the rest of the scan (build 93's lost scan was such a stop after one picture).
public struct HVACDetectionFailures: Equatable, Sendable {
    /// A plain number: one or two lost pictures are noise, three in a row say the search can't run.
    public static let maximumInARow = 3
    public private(set) var inARow = 0

    public init() {}

    public mutating func succeeded() {
        inARow = 0
    }

    /// Counts one lost picture. True when the search should stop.
    public mutating func failed() -> Bool {
        inARow += 1
        return inARow >= Self.maximumInARow
    }
}
