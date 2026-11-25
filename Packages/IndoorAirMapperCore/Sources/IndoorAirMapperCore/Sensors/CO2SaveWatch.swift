import Foundation

/// Audit CO2UI-7: whether the room's CO2 files are saved. A failed save keeps the page's line up until a save works,
/// and readings that couldn't be written are written with the next ones.
public struct CO2SaveWatch: Equatable, Sendable {
    public private(set) var sessionsUnsaved = false
    public private(set) var unsavedReadings: [CO2Reading] = []

    public init() {}

    public mutating func sessionsSaved(_ succeeded: Bool) {
        sessionsUnsaved = !succeeded
    }

    public mutating func readingsFailed(_ readings: [CO2Reading]) {
        unsavedReadings = readings
    }

    public mutating func readingsSaved() {
        unsavedReadings = []
    }

    /// What the next append writes: the readings held back, then the new ones.
    public func toSave(with new: [CO2Reading]) -> [CO2Reading] {
        unsavedReadings + new
    }

    /// The page's line while something isn't saved.
    public var line: String? {
        sessionsUnsaved || !unsavedReadings.isEmpty ? CO2SessionText.notSaved : nil
    }
}
