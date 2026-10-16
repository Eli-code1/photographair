import UIKit

/// Task 81: the system wakes the app when the background session has sent everything it was given
/// while the app was closed. The engine is told, and the system's completion handler is called once
/// the session has handed over its events (`LabKeyClient.backgroundEventsDone`).
final class SyncAppDelegate: NSObject, UIApplicationDelegate {
    static let backgroundWake = Notification.Name("edu.wisc.pathology.photographair.sync.backgroundWake")
    @MainActor static var backgroundCompletion: (() -> Void)?

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            Self.backgroundCompletion = completionHandler
            NotificationCenter.default.post(name: Self.backgroundWake, object: nil)
        }
    }

    @MainActor static func finishBackgroundEvents() {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
