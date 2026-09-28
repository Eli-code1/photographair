import Foundation

public extension RoomGeometry {
    /// The door state that the scan observed, only when every door with a known state agrees.
    /// Mixed doors (one open, one closed) cannot be summed up in one value, so there is none.
    /// A door whose state the scan did not see is left out. Windows do not count.
    var agreedDoorState: OpeningState? {
        let states = surfaces.compactMap { $0.kind == .door ? $0.doorIsOpen : nil }
        guard let first = states.first, states.allSatisfy({ $0 == first }) else { return nil }
        return first ? .open : .closed
    }
}
