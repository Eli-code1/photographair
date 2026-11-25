import Foundation

/// Task 90 (the owner, 2026-11-24: "no need to show exact longitude and latitude", "Use Apple's lookup", "if offline
/// just show nothing for location"): what Apple Maps said about a room's saved location, in the parts the app uses.
/// iPadOS 18 to 25 give the parts of a placemark; iPadOS 26 on give MapKit's short address and the town.
public struct PlaceNameParts: Equatable, Sendable {
    /// The house number (a placemark's subThoroughfare).
    public var number: String?
    /// The street (thoroughfare).
    public var street: String?
    /// The town or city (locality, or MapKit's city name).
    public var town: String?
    /// MapKit's short address (`MKAddress.shortAddress`), a street and town in one line.
    public var shortAddress: String?

    public init(number: String? = nil, street: String? = nil, town: String? = nil, shortAddress: String? = nil) {
        self.number = number
        self.street = street
        self.town = town
        self.shortAddress = shortAddress
    }
}

/// The room's street and town: looked up once for a saved location, saved next to it, shown on the room screen. The
/// exact location stays as it was; nothing but that location goes to Apple.
public enum RoomPlaceName {
    /// "1234 Main St, Madison": the street and the town; else Apple's short address; else what there is; else none.
    public static func text(from parts: PlaceNameParts) -> String? {
        let street = clean(parts.street)
        let town = clean(parts.town)
        let streetLine = street.map { street in clean(parts.number).map { "\($0) \(street)" } ?? street }
        if let streetLine, let town { return "\(streetLine), \(town)" }
        if let short = clean(parts.shortAddress) { return short }
        return streetLine ?? town
    }

    /// Review of task 90, item 4: an approximate location can be kilometres off, so only its town is used.
    public static func parts(_ parts: PlaceNameParts, for location: RoomLocation) -> PlaceNameParts {
        location.isApproximate ? PlaceNameParts(town: parts.town) : parts
    }

    /// Review of task 90, item 7: a launch asks Apple only while the person lets the app use the location now, so
    /// turning it off in the iPad's Settings also stops saved locations going to Apple. UI tests' fixed name asks no one.
    public static func mayLookUp(mode: PlaceNameMode, permission: LocationPermission) -> Bool {
        switch mode {
        case .off: false
        case .fixed: true
        case .live: permission == .allowed
        }
    }

    /// Only a room with a saved location and no name yet is looked up; a room without a location never is.
    public static func needsLookup(_ location: RoomLocation?) -> Bool {
        guard let location else { return false }
        return clean(location.placeName) == nil
    }

    /// Puts the name on the room's location only when it is still the one looked up and has no name: a scan
    /// meanwhile keeps its own place. The room's other fields and its updatedAt stay as they are.
    @discardableResult
    public static func apply(_ name: String, lookedUpFor looked: RoomLocation, to room: inout RoomRecord) -> Bool {
        guard let name = clean(name), var location = room.location, needsLookup(location), samePlace(location, looked) else { return false }
        location.placeName = name
        room.location = location
        return true
    }

    /// One step of the store, on the freshest record, so an edit saved meanwhile is never undone. Returns the
    /// location with its name, or nil when the room's location changed or went. It's the iPad's own bookkeeping
    /// (`updateRoomBookkeeping`): room.json keeps its date and nothing is marked while sending is off.
    public static func save(_ name: String, lookedUpFor looked: RoomLocation, store: any ProjectStoring, projectID: UUID, roomID: UUID) async throws -> RoomLocation? {
        let update = try await store.updateRoomBookkeeping(projectID: projectID, roomID: roomID) { room in
            _ = apply(name, lookedUpFor: looked, to: &room)
        }
        guard update.changed else { return nil }
        return update.after.location
    }

    static func samePlace(_ a: RoomLocation, _ b: RoomLocation) -> Bool {
        a.latitude == b.latitude && a.longitude == b.longitude && a.takenAt == b.takenAt
    }

    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return line.isEmpty ? nil : line
    }
}

/// At most one lookup at a time for each room's place, and none again once Apple answered, also after a relaunch
/// (review of task 90, item 2: "once" holds). Only an iPad that was offline (nothing reached Apple) may ask again,
/// the next time the room's screen opens. A fix is known by its room and the time iPadOS took it, never the place, so
/// the kept list holds no location.
public struct PlaceNameAttempts: Sendable {
    public enum Outcome: Sendable {
        case named
        /// Apple answered with no name, or with an error that isn't being offline.
        case noName
        /// The iPad couldn't reach Apple (`PlaceNameOffline`).
        case offline
    }

    /// The newest answers kept; a room that old asks again at most once.
    public static let mostKept = 500

    private var running: Set<String> = []
    /// Oldest first.
    private var answered: [String] = []

    public init(answeredKeys: [String] = []) {
        answered = Array(answeredKeys.suffix(Self.mostKept))
    }

    /// What to keep for the next launch: room IDs and times only.
    public var answeredKeys: [String] { answered }

    /// The room and the time of its fix, e.g. "<room UUID> 1800000001.0".
    public static func key(roomID: UUID, location: RoomLocation) -> String {
        "\(roomID.uuidString) \(location.takenAt.timeIntervalSince1970)"
    }

    public mutating func mayStart(roomID: UUID, location: RoomLocation) -> Bool {
        let key = Self.key(roomID: roomID, location: location)
        guard !running.contains(key), !answered.contains(key) else { return false }
        running.insert(key)
        return true
    }

    public mutating func finished(roomID: UUID, location: RoomLocation, outcome: Outcome) {
        let key = Self.key(roomID: roomID, location: location)
        running.remove(key)
        switch outcome {
        case .named, .noName:
            guard !answered.contains(key) else { return }
            answered.append(key)
            if answered.count > Self.mostKept { answered.removeFirst(answered.count - Self.mostKept) }
        case .offline:
            break
        }
    }
}

/// Review of task 90, item 2: only an iPad that couldn't reach Apple counts as offline. An error from Apple's
/// servers (a failure, "too many requests", no result) reached Apple, so it counts as an answer.
public enum PlaceNameOffline {
    static let urlNotConnected: Set<Int> = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                                            NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff]
    /// `CLError.network`, in Core Location's error domain.
    static let locationNetworkError = (domain: "kCLErrorDomain", code: 2)

    public static func isOffline(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == locationNetworkError.domain, error.code == locationNetworkError.code { return true }
        if error.domain == NSURLErrorDomain, urlNotConnected.contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isOffline(underlying) }
        return false
    }
}

/// Whether a launch asks Apple Maps, never does, or uses a fixed name (UI tests).
public enum PlaceNameMode: Equatable, Sendable {
    case live
    case off
    case fixed(String)
}

public enum PlaceNameSwitch {
    /// Debug builds only: `-uiTestingPlaceName "Main St, Madison"` names every looked-up room that, without Apple.
    public static let fixedArgument = "-uiTestingPlaceName"

    /// Debug builds: off for every launch that takes no real location (`RoomLocationSwitch`: the UI tests' stores, the
    /// iPad drive, the device self test, `-roomLocationOff`), so those never reach Apple, or a fixed name. A release
    /// build reads no launch argument, as `RoomLocationSwitch` (review of task 100, item 6).
    public static func mode(arguments: [String], isDebugBuild: Bool) -> PlaceNameMode {
        guard isDebugBuild else { return .live }
        if let index = arguments.firstIndex(of: fixedArgument), arguments.indices.contains(index + 1),
           let name = RoomPlaceName.clean(arguments[index + 1]) {
            return .fixed(name)
        }
        let off = [RoomLocationSwitch.offArgument] + RoomLocationSwitch.unattendedArguments
        return arguments.contains(where: off.contains) ? .off : .live
    }
}
