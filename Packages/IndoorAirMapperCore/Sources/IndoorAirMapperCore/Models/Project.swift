import Foundation

/// Root of project.json
public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var site: String?
    public var investigator: String?
    public var date: Date
    public var notes: String?
    /// Display order of the project's rooms.
    public var roomIDs: [UUID]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        schemaVersion: Int = SchemaVersion.current,
        id: UUID = UUID(),
        name: String,
        site: String? = nil,
        investigator: String? = nil,
        date: Date,
        notes: String? = nil,
        roomIDs: [UUID] = [],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.site = site
        self.investigator = investigator
        self.date = date
        self.notes = notes
        self.roomIDs = roomIDs
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// What the user fills in before a project exists.
public struct ProjectDraft: Equatable, Sendable {
    public var name: String
    public var site: String?
    public var investigator: String?
    public var date: Date
    public var notes: String?

    public init(name: String, site: String? = nil, investigator: String? = nil, date: Date, notes: String? = nil) {
        self.name = name
        self.site = site
        self.investigator = investigator
        self.date = date
        self.notes = notes
    }
}

public struct ProjectSummary: Identifiable, Equatable, Sendable {
    public var project: Project
    public var roomCount: Int
    public var samplerCount: Int
    public var hvacCount: Int
    /// Task 123: the days the project was worked on (`ProjectWorkedDays`). Its own date alone when not given.
    public var workedDays: WorkedDays
    public var id: UUID { project.id }

    public init(project: Project, roomCount: Int, samplerCount: Int, hvacCount: Int, workedDays: WorkedDays? = nil) {
        self.project = project
        self.roomCount = roomCount
        self.samplerCount = samplerCount
        self.hvacCount = hvacCount
        self.workedDays = workedDays ?? ProjectWorkedDays.project(project, rooms: [])
    }
}
