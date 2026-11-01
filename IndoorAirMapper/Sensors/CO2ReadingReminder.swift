import Foundation
import IndoorAirMapperCore
import UserNotifications

/// Build 75: the reminder before the sensor's log runs out. Scheduled at Start, removed at Stop.
@MainActor
protocol CO2ReadingReminding: AnyObject {
    /// Asks for permission if it hasn't been asked, then schedules. A refusal is logged and the
    /// reading carries on.
    func schedule(for session: CO2Session) async
    func remove(for session: CO2Session)
}

enum CO2ReadingReminders {
    static func make(arguments: [String] = ProcessInfo.processInfo.arguments) -> any CO2ReadingReminding {
        #if DEBUG
        // The system's permission question would sit over every UI test that starts a reading.
        if arguments.contains(AranetStubScanner.launchArgument) { return CO2NoReminders() }
        #endif
        return CO2LocalReminders()
    }

    /// Build 75: a room or project was deleted, so its readings have nothing left to remind about.
    @MainActor
    static func remove(for sessions: [CO2Session]) {
        guard !sessions.isEmpty else { return }
        let reminders = make()
        for session in sessions { reminders.remove(for: session) }
    }
}

@MainActor
final class CO2LocalReminders: CO2ReadingReminding {
    private var center: UNUserNotificationCenter { .current() }

    func schedule(for session: CO2Session) async {
        let id = session.id.uuidString
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            AppLog.record("sensor", "co2 reminder permission granted=\(granted) id=\(id)")
        } catch {
            AppLog.record("sensor", "co2 reminder permission not asked id=\(id): \(String(describing: error))")
        }
        // Stopped while the question was up: nothing to remind about.
        guard !Task.isCancelled else {
            AppLog.record("sensor", "co2 reminder not scheduled, the reading stopped id=\(id)")
            return
        }
        let date = CO2LogLimit.reminderDate(for: session)
        let seconds = date.timeIntervalSinceNow
        guard seconds > 0 else {
            AppLog.record("sensor", "co2 reminder not scheduled, its time has passed id=\(id)")
            return
        }
        let content = UNMutableNotificationContent()
        content.body = CO2SessionText.logReminder(afterSeconds: CO2LogLimit.reminderDelaySeconds(intervalSeconds: session.sensorIntervalSeconds))
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        let request = UNNotificationRequest(identifier: CO2LogLimit.reminderIdentifier(for: session), content: content, trigger: trigger)
        do {
            try await center.add(request)
            AppLog.record("sensor", "co2 reminder scheduled id=\(id) at=\(date) interval=\(session.sensorIntervalSeconds.map(String.init) ?? "unknown")")
        } catch {
            AppLog.record("sensor", "co2 reminder not scheduled id=\(id): \(String(describing: error))")
        }
    }

    func remove(for session: CO2Session) {
        center.removePendingNotificationRequests(withIdentifiers: [CO2LogLimit.reminderIdentifier(for: session)])
        center.removeDeliveredNotifications(withIdentifiers: [CO2LogLimit.reminderIdentifier(for: session)])
        AppLog.record("sensor", "co2 reminder removed id=\(session.id.uuidString)")
    }
}

#if DEBUG
/// UI tests: only the flight recorder hears about it.
@MainActor
final class CO2NoReminders: CO2ReadingReminding {
    func schedule(for session: CO2Session) async {
        AppLog.record("sensor", "co2 reminder stands aside in a UI test id=\(session.id.uuidString)")
    }

    func remove(for session: CO2Session) {}
}
#endif
