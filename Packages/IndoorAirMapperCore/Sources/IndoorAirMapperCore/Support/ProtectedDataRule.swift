import Foundation

/// Task 88 (code audit H15, APP-1): after a restart and before the first unlock, iOS may start the app's process ahead of
/// time. The saved settings can't be read then (they read as defaults) and the iPad's own ID is nil. Building the app's
/// state at that moment asked for consent again, wrote defaults over Pause Sync and an owed walk, and would have sent
/// everything into a folder named "unknown-device" that every such iPad shares. So the app's state is built only once the
/// iPad's data can be read, and nothing is sent without the iPad's own ID.
public enum ProtectedDataRule {
    /// `protectedDataAvailable` is nil where the app can't ask yet (before `UIApplication` exists); the iPad's ID is nil
    /// before the first unlock, so it tells then.
    public static func buildsTheApp(vendorIDKnown: Bool, protectedDataAvailable: Bool?) -> Bool {
        vendorIDKnown && protectedDataAvailable != false
    }

    /// The iPad's own ID, or nil: never a name other iPads could share.
    public static func deviceID(vendorID: String?) -> String? {
        guard let vendorID, !vendorID.isEmpty else { return nil }
        return vendorID
    }

    /// Nothing goes to the lab without the iPad's own ID.
    public static func sends(deviceID: String?) -> Bool {
        deviceID != nil
    }
}
