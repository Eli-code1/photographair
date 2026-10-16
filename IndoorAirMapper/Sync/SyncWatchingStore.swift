import Foundation
import IndoorAirMapperCore

/// Task 81: the store every screen writes to, with one addition: after every write it tells the sync
/// engine that a room changed. The forwarding lives in the package (`ForwardingProjectStore`), so the
/// rules that look for the change log or the vent answer log see through it.
typealias SyncWatchingStore = ForwardingProjectStore
