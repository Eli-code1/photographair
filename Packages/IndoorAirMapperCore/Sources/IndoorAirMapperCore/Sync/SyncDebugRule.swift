import Foundation

/// Task 88 (code audit SYNC-5, APP-2): in a Debug build that carries the real key, every launch with a store of its own
/// (`-uiTestingInMemoryStore`, `-uiTestingTemporaryDiskStore`, `-importProjectFolder`, the iPad drive) counted as agreed
/// and sent to the real lab: a Devices row, a consent record nobody gave, the logs and the store's rooms. Only the live
/// store, the UI tests' stub (which answers everything itself) and the check against the lab use the key now.
public enum SyncDebugRule {
    public static func usesTheKey(liveStore: Bool, uiTestStub: Bool, labCheck: Bool) -> Bool {
        liveStore || uiTestStub || labCheck
    }

    /// Task 88 (code audit APP-3): the made up demo project goes only to the check against the lab and to the UI tests'
    /// stub, which answers everything itself (their consent and off time tests send the demo room). Never to the lab otherwise.
    public static func sendsTheDemo(labCheck: Bool, uiTestStub: Bool) -> Bool {
        labCheck || uiTestStub
    }
}
