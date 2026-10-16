import Foundation
import IndoorAirMapperCore

/// Task 81: the store every screen writes to, with one addition: after every write it tells the sync
/// engine that a room changed. The forwarding lives in the package (`ForwardingProjectStore`), so the
/// rules that look for the change log or the vent answer log see through it.
typealias SyncWatchingStore = ForwardingProjectStore

/// Hands a change on to whoever is set later (the engine is made after the store it watches).
final class SyncChangeRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?

    func set(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { self.handler = handler }
    }

    func fire() {
        lock.withLock { handler }?()
    }
}
