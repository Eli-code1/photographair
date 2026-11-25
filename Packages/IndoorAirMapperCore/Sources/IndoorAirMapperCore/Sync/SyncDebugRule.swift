import Foundation

/// Task 88 (code audit SYNC-5, APP-2): in a Debug build that carries the real key, every launch with a store of its own
/// (`-uiTestingInMemoryStore`, `-uiTestingTemporaryDiskStore`, `-importProjectFolder`, the iPad drive) counted as agreed
/// and sent to the real lab: a Devices row, a consent record nobody gave, the logs and the store's rooms. Only the live
/// store, the UI tests' stub (which answers everything itself) and the check against the lab use the key now.
public enum SyncDebugRule {
    public static func usesTheKey(liveStore: Bool, uiTestStub: Bool, labCheck: Bool) -> Bool {
        liveStore || uiTestStub || labCheck
    }
}
