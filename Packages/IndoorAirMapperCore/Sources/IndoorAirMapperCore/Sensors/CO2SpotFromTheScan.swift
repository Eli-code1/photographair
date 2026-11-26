import Foundation

/// Task 111: the CO2 sensor's spot placed on the Room Scanned screen, in the scan's own session, before any reading of
/// the room. `co2-sensor-spot.json` in the room folder. The next Start a Reading sheet opens with it chosen, as if the
/// sheet's own camera had placed it, and the reading keeps it in its placement as before. The file stays afterwards
/// with the reading that started from it, so nothing of where the spot was is lost. It is exported and sent like the
/// other files of the room (the owner: everything captured goes to the lab).
public struct CO2SensorSpotFromTheScan: Codable, Equatable, Sendable {
    public static let fileName = "co2-sensor-spot.json"

    public var schemaVersion: Int
    /// Where Place Here put the sensor, in the numbers of the scan (as `CO2SensorPlacement.position`).
    public var position: CodableVector3
    public var placedAt: Date
    /// `RoomGeometry.capturedAt` of the scan it was placed in. A spot of another scan is never offered.
    public var scanCapturedAt: Date
    /// The reading whose Start a Reading sheet opened with this spot, nil until one did.
    public var readingID: UUID?
    /// Whether that reading kept the spot (the person may have placed again or chosen Not placed).
    public var readingKeptIt: Bool?

    public init(position: CodableVector3, placedAt: Date, scanCapturedAt: Date) {
        schemaVersion = SchemaVersion.current
        self.position = position
        self.placedAt = Date(timeIntervalSince1970: placedAt.timeIntervalSince1970.rounded(.down))
        self.scanCapturedAt = scanCapturedAt
    }

    /// The scan's time is written to the second, so a spot belongs to a scan whose time is within a second of its own.
    public static let sameScanSeconds: TimeInterval = 1

    public func belongs(toScanCapturedAt capturedAt: Date?) -> Bool {
        guard let capturedAt else { return false }
        return abs(capturedAt.timeIntervalSince(scanCapturedAt)) < Self.sameScanSeconds
    }

    /// The spot a new Start a Reading sheet opens with: one of the room's scan as it is now, that no reading has
    /// started from yet, with a position that is a number. Nil otherwise.
    public static func waiting(_ spot: CO2SensorSpotFromTheScan?, scanCapturedAt: Date?) -> CO2SensorSpotFromTheScan? {
        guard let spot, spot.readingID == nil, spot.belongs(toScanCapturedAt: scanCapturedAt),
              CO2SensorPlacement(position: spot.position, heightMeters: nil).isPlaced else { return nil }
        return spot
    }

    /// The sheet's place when it opens: the waiting spot, unless the person already chose.
    public static func startingPlace(_ current: CO2PlaceChoice, waiting spot: CO2SensorSpotFromTheScan?) -> CO2PlaceChoice {
        guard current == .undecided, let spot else { return current }
        return .placed(spot.position)
    }

    /// A reading started after its sheet opened with this spot.
    public func takenBy(readingID: UUID, placement: CO2SensorPlacement) -> CO2SensorSpotFromTheScan {
        var taken = self
        taken.readingID = readingID
        taken.readingKeptIt = placement.position == position
        return taken
    }

    // MARK: The file

    /// Nil when the room has none, or the file can't be read (then nothing is offered).
    public static func load(from directory: URL) -> CO2SensorSpotFromTheScan? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        return try? JSONCoding.decoder().decode(CO2SensorSpotFromTheScan.self, from: data)
    }

    public func save(to directory: URL) throws {
        try FileStore().writeAtomically(data: try JSONCoding.encoder().encode(self), to: directory.appendingPathComponent(Self.fileName))
    }
}

/// Task 111: when the Room Scanned screen offers to place the CO2 sensor right then, in the scan's own session, so
/// nothing has to be found again.
public enum CO2ScanEndOffer {
    /// The button, beside Place Samplers and Vents and Later.
    public static let buttonTitle = "Place the CO2 Sensor Now"
    /// In the button's place once Place Here saved the spot: one plain line, nothing to act on.
    public static let placedLine = "The CO2 sensor's spot is saved for this room's next reading."

    /// Only where placing is open as it is (Place Samplers and Vents is the main button: the scan is fine or has small
    /// findings, and the iPad's place is confirmed), the camera can place in this room now (a LiDAR iPad whose session
    /// holds the room), and the room has a green spot.
    public static func shows(actions: [ScanCompletionAction], canPlaceWithCamera: Bool, hasGreenSpot: Bool) -> Bool {
        actions.first == .continueToAnnotation && canPlaceWithCamera && hasGreenSpot
    }

    /// A green spot is a top where every rule passes and the sensor fits (`MonitorPlacementTarget`), not the marked
    /// square of a room where no top passes.
    public static func hasGreenSpot(_ targets: [MonitorPlacementTarget]) -> Bool {
        targets.contains { !$0.isMarkedSpot }
    }
}
