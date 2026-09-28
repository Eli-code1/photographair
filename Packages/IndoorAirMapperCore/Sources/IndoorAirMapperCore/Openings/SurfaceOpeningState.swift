import Foundation

/// The state of one door or window. The room-wide `OpeningState` has no "does not open", which
/// only makes sense for a single window, so a separate type keeps the room answer's contract as it is.
/// The raw values of the four shared cases equal `OpeningState`'s, so log entries of either read alike.
public enum SurfaceOpeningState: String, Codable, Sendable, CaseIterable {
    case open, partiallyOpen, closed, doesNotOpen, unknown

    public init(_ roomWide: OpeningState) {
        switch roomWide {
        case .open: self = .open
        case .partiallyOpen: self = .partiallyOpen
        case .closed: self = .closed
        case .unknown: self = .unknown
        }
    }

    /// Open and partly open let air through. Closed, does not open, and not known do not, so the
    /// airflow picture never invents a path out of the room.
    public var letsAirThrough: Bool { self == .open || self == .partiallyOpen }

    /// The one-tap choices of the inspector, in this order.
    public static func choices(for kind: SurfaceKind) -> [SurfaceOpeningState] {
        kind == .window ? [.open, .partiallyOpen, .closed, .doesNotOpen, .unknown] : [.open, .partiallyOpen, .closed, .unknown]
    }

    static func isAllowed(_ state: SurfaceOpeningState, for kind: SurfaceKind?) -> Bool {
        switch kind {
        case .door: return state != .doesNotOpen
        case .window: return true
        default: return false
        }
    }
}

/// A door's or window's own details, kept in annotations.json keyed by the surface id. Its state
/// is not here: every state is an entry of the room's change log, and the current state is the last one.
public struct OpeningAnnotation: Codable, Hashable, Sendable {
    public var surfaceID: UUID
    /// A name the user gave, nil for the automatic "Door 1".
    public var name: String?
    /// The scan does not say which edge is the hinge or which way the door swings. The drawing
    /// guesses both; these flip the guess.
    public var hingeFlipped: Bool
    public var swingFlipped: Bool

    public init(surfaceID: UUID, name: String? = nil, hingeFlipped: Bool = false, swingFlipped: Bool = false) {
        self.surfaceID = surfaceID
        self.name = name
        self.hingeFlipped = hingeFlipped
        self.swingFlipped = swingFlipped
    }

    var isDefault: Bool { name == nil && !hingeFlipped && !swingFlipped }
}

public extension RoomAnnotations {
    func openingDetails(for surfaceID: UUID) -> OpeningAnnotation? {
        openings?.first { $0.surfaceID == surfaceID }
    }

    /// One entry per surface. Details that are all defaults are removed, so a room nobody named
    /// or flipped anything in keeps writing annotations.json without the key.
    mutating func setOpeningDetails(_ details: OpeningAnnotation) {
        var list = openings ?? []
        list.removeAll { $0.surfaceID == details.surfaceID }
        if !details.isDefault { list.append(details) }
        openings = list.isEmpty ? nil : list
    }
}
