import Foundation

/// Task 111: the CO2 sensor's spot placed on the Room Scanned screen, in the scan's own session, before any reading of
/// the room. `co2-sensor-spot.json` in the room folder. The next Start a Reading sheet opens with it chosen, as if the
/// sheet's own camera had placed it, and the reading keeps it in its placement as before. The file stays afterwards
/// with the reading that started from it, so nothing of where the spot was is lost. It is exported and sent like the
/// other files of the room (the owner: everything captured goes to the lab).
///
/// Task 117: a spot counts for 24 hours after Place Here (`usableSeconds`). An older one, or one whose age can't be told,
/// is not offered: the sheet opens as if nothing was placed, and the file stays as a record that says why it wasn't used
/// (`notUsedBecause`, `notUsedAt`). The file is data, so it is never deleted.
public struct CO2SensorSpotFromTheScan: Codable, Equatable, Sendable {
    public static let fileName = "co2-sensor-spot.json"

    public var schemaVersion: Int
    /// Where Place Here put the sensor, in the numbers of the scan (as `CO2SensorPlacement.position`).
    public var position: CodableVector3
    /// Optional only so a file without it still reads (and stays a record); every spot the app saves has it.
    public var placedAt: Date?
    /// `RoomGeometry.capturedAt` of the scan it was placed in. A spot of another scan is never offered.
    public var scanCapturedAt: Date
    /// The reading whose Start a Reading sheet opened with this spot, nil until one did.
    public var readingID: UUID?
    /// Whether that reading kept the spot (the person may have placed again or chosen Not placed).
    public var readingKeptIt: Bool?
    /// Task 117: why the spot was never used, set the first time the room's CO2 page found it too old; nil otherwise.
    public var notUsedBecause: CO2SpotNotUsedReason?
    /// When that was found, whole seconds.
    public var notUsedAt: Date?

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

    // MARK: Task 117: how long a spot counts

    /// The controller's decision: a spot from the scan counts for 24 hours after it was placed. A sensor left for a
    /// couple of days may well have been moved, so the person places it again.
    public static let usableSeconds: TimeInterval = 24 * 60 * 60
    /// A clock put right by up to a minute after Place Here (the iPad setting its time) keeps the spot. A bigger move
    /// back means its age can't be told.
    public static let clockSlackSeconds: TimeInterval = 60

    /// Why the spot can't be used at `now` because of its age, nil while it counts (up to and including 24 hours).
    public func notUsedReason(now: Date) -> CO2SpotNotUsedReason? {
        guard let placedAt else { return .placedTimeUnknown }
        let age = now.timeIntervalSince(placedAt)
        if age < -Self.clockSlackSeconds { return .placedTimeUnknown }
        if age > Self.usableSeconds { return .tooOld }
        return nil
    }

    /// The spot a new Start a Reading sheet opens with: one of the room's scan as it is now, that no reading has
    /// started from yet, with a position that is a number, placed no more than 24 hours before `now` and never set
    /// aside. Nil otherwise.
    public static func waiting(_ spot: CO2SensorSpotFromTheScan?, scanCapturedAt: Date?, now: Date) -> CO2SensorSpotFromTheScan? {
        guard let spot, spot.readingID == nil, spot.notUsedBecause == nil, spot.belongs(toScanCapturedAt: scanCapturedAt),
              spot.notUsedReason(now: now) == nil,
              CO2SensorPlacement(position: spot.position, heightMeters: nil).isPlaced else { return nil }
        return spot
    }

    /// The file to write when a spot the sheet would otherwise have offered (this scan's, no reading started from it)
    /// is too old or its age can't be told: the same spot with why and when, so the export says it wasn't used. Nil when
    /// there is nothing to write (a spot that still counts, one of another scan, one already taken or set aside).
    public static func setAside(_ spot: CO2SensorSpotFromTheScan?, scanCapturedAt: Date?, now: Date) -> CO2SensorSpotFromTheScan? {
        guard let spot, spot.readingID == nil, spot.notUsedBecause == nil, spot.belongs(toScanCapturedAt: scanCapturedAt),
              let reason = spot.notUsedReason(now: now) else { return nil }
        var marked = spot
        marked.notUsedBecause = reason
        marked.notUsedAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        return marked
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

/// Task 117: why a spot from the scan was never used, in `co2-sensor-spot.json`.
public enum CO2SpotNotUsedReason: String, Codable, Sendable {
    /// Placed more than 24 hours before the room's CO2 page looked at it.
    case tooOld
    /// Its age can't be told: the file has no `placedAt`, or the iPad's clock was set back to before it.
    case placedTimeUnknown
}

/// Task 111: when the Room Scanned screen offers to place the CO2 sensor right then, in the scan's own session, so
/// nothing has to be found again.
public enum CO2ScanEndOffer {
    /// The button, beside Place Samplers and Vents and Later.
    public static let buttonTitle = "Place the CO2 Sensor Now"
    /// In the button's place once Place Here saved the spot: one plain line, nothing to act on. Task 120 (audit S5):
    /// it says the spot counts for 24 hours (`CO2SensorSpotFromTheScan.usableSeconds`), so a spot gone two days later
    /// was promised no longer.
    public static let placedLine = "The CO2 sensor's spot is saved for 24 hours, for a reading you start in that time."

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

    /// Review 2 of task 132, N1: the same, worked out from the room without its floor search, which only a room with no
    /// tops needs and which never gives green.
    public static func hasGreenSpot(geometry: RoomGeometry?, vents: [HVACAnnotation]) -> Bool {
        hasGreenSpot(MonitorPlacementTarget.targets(of: MonitorPlacementSpots.find(geometry: geometry, vents: vents, searchesTheFloor: false)))
    }

    /// Review of task 111 (the late button): the green takes a moment to work out after the Room Scanned screen shows,
    /// so the button's place is held from the start whenever everything but the green allows it. Nothing below it moves
    /// when it appears (a tap aimed at Later stays on Later), and the place stays, empty, when the room has no green.
    public static func holdsItsPlace(actions: [ScanCompletionAction], canPlaceWithCamera: Bool) -> Bool {
        shows(actions: actions, canPlaceWithCamera: canPlaceWithCamera, hasGreenSpot: true)
    }

    /// Review of task 111 (item 2): the saved line shows only for the scan on screen. After Scan Again the new scan has
    /// its own time, so its screen shows the button again; a new room (Scan as New Room) has no file.
    public static func spotIsSaved(_ spot: CO2SensorSpotFromTheScan?, forScanCapturedAt capturedAt: Date?, now: Date) -> Bool {
        CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: capturedAt, now: now) != nil
    }
}

/// Review of task 111 (item 3, the controller's decision): the Start a Reading sheet's rows of where the sensor sits.
/// A spot placed at the end of the scan needs no camera to be used, so the sheet opens placed with it even where the CO2
/// page can't place with the camera; only Place Again needs the camera.
public enum CO2StartSheetPlace {
    /// Placed with the camera and Not placed show where the camera can place, or when a spot from the scan waits.
    public static func showsPlaceRows(canPlaceWithCamera: Bool, hasSpotFromTheScan: Bool) -> Bool {
        canPlaceWithCamera || hasSpotFromTheScan
    }

    /// Place with the Camera (or Place Again) opens the camera, so it is on only where the camera can place.
    public static func placeButtonIsOn(canPlaceWithCamera: Bool) -> Bool {
        canPlaceWithCamera
    }

    /// The line that says to scan first shows only when there is nothing to choose.
    public static func showsNeedsScanLine(canPlaceWithCamera: Bool, hasSpotFromTheScan: Bool) -> Bool {
        !showsPlaceRows(canPlaceWithCamera: canPlaceWithCamera, hasSpotFromTheScan: hasSpotFromTheScan)
    }

    /// The sheet takes a waiting spot while nothing is chosen, or over the Not placed it chose by itself because the
    /// camera can't place (the spot may arrive a moment after the sheet opens); never over the person's own choice.
    public static func takesTheSpot(current: CO2PlaceChoice, choiceIsTheSheets: Bool) -> Bool {
        switch current {
        case .undecided: return true
        case .notPlaced: return choiceIsTheSheets
        case .placed: return false
        }
    }
}
