import Foundation

public enum OpeningState: String, Codable, Sendable, CaseIterable {
    case open, closed, partiallyOpen, unknown
}

public enum HVACOperatingState: String, Codable, Sendable, CaseIterable {
    case on, off, unknown
}

public enum ScanStatus: String, Codable, Sendable {
    case notScanned, complete
}

/// Root of room.json
public struct RoomRecord: Codable, Identifiable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: UUID
    public var projectID: UUID
    public var name: String
    public var roomNumber: String?
    public var building: String?
    public var floor: String?
    public var approximateOccupancy: Int?
    public var activity: String?
    public var notes: String?
    public var doorState: OpeningState
    public var windowState: OpeningState
    public var hvacOperatingState: HVACOperatingState
    public var scanStatus: ScanStatus
    /// Nil until geometry exists.
    public var geometrySource: GeometrySource?
    public var scanCompletedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    /// Task b109: where the iPad was when the room's last scan started. Nil for older rooms, a person who said no,
    /// and the demo project.
    public var location: RoomLocation?

    public init(
        schemaVersion: Int = SchemaVersion.current,
        id: UUID = UUID(),
        projectID: UUID,
        name: String,
        roomNumber: String? = nil,
        building: String? = nil,
        floor: String? = nil,
        approximateOccupancy: Int? = nil,
        activity: String? = nil,
        notes: String? = nil,
        doorState: OpeningState = .unknown,
        windowState: OpeningState = .unknown,
        hvacOperatingState: HVACOperatingState = .unknown,
        scanStatus: ScanStatus = .notScanned,
        geometrySource: GeometrySource? = nil,
        scanCompletedAt: Date? = nil,
        createdAt: Date,
        updatedAt: Date,
        location: RoomLocation? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.projectID = projectID
        self.name = name
        self.roomNumber = roomNumber
        self.building = building
        self.floor = floor
        self.approximateOccupancy = approximateOccupancy
        self.activity = activity
        self.notes = notes
        self.doorState = doorState
        self.windowState = windowState
        self.hvacOperatingState = hvacOperatingState
        self.scanStatus = scanStatus
        self.geometrySource = geometrySource
        self.scanCompletedAt = scanCompletedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.location = location
    }
}

public struct RoomSummary: Identifiable, Equatable, Sendable {
    public var room: RoomRecord
    public var samplerCount: Int
    public var hvacCount: Int
    public var photoCount: Int
    /// Task 123: the days the room was worked on (`ProjectWorkedDays.room`). From room.json alone when not given.
    public var workedDays: WorkedDays
    public var id: UUID { room.id }

    public init(room: RoomRecord, samplerCount: Int, hvacCount: Int, photoCount: Int, workedDays: WorkedDays? = nil) {
        self.room = room
        self.samplerCount = samplerCount
        self.hvacCount = hvacCount
        self.photoCount = photoCount
        self.workedDays = workedDays ?? ProjectWorkedDays.room(room)
    }
}
