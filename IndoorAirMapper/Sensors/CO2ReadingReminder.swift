import Foundation
import IndoorAirMapperCore
import UserNotifications

/// Build 75: the reminder before the sensor's log runs out. Scheduled at Start, removed at Stop.
/// Build 78: starting a reading never asks for permission (`CO2ReminderPermission`).
@MainActor
protocol CO2ReadingReminding: AnyObject {
    /// Schedules if permission was already given. Otherwise logs that, and the reading carries on.
    func schedule(for session: CO2Session) async
    /// A finished reading whose log hasn't come off the sensor: says to open the room, by the same rule.
    func scheduleWaitingLog(for session: CO2Session) async
    func remove(for session: CO2Session)
    /// After a Stop: the system's question, if it's not been asked yet and no new reading has begun.
    func askPermissionAfterStop(aReadingIsRunning: Bool) async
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
        let status = await permission()
        guard CO2ReminderPermission.schedulesAtStart(status) else {
            AppLog.record("sensor", "co2 reminder not scheduled, no permission (\(status)) id=\(id)")
            return
        }
        // Stopped already: nothing to remind about.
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

    func scheduleWaitingLog(for session: CO2Session) async {
        let id = session.id.uuidString
        let status = await permission()
        guard CO2ReminderPermission.schedulesAtStart(status) else {
            AppLog.record("sensor", "co2 waiting log reminder not scheduled, no permission (\(status)) id=\(id)")
            return
        }
        // What the running reading's reminder said, which no longer applies.
        center.removeDeliveredNotifications(withIdentifiers: [CO2LogLimit.reminderIdentifier(for: session)])
        guard let date = CO2LogLimit.waitingReminderDate(for: session, now: Date()) else {
            center.removePendingNotificationRequests(withIdentifiers: [CO2LogLimit.reminderIdentifier(for: session)])
            AppLog.record("sensor", "co2 waiting log reminder not scheduled, the log has started to go id=\(id)")
            return
        }
        let content = UNMutableNotificationContent()
        content.body = CO2SessionText.logWaitingReminder
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(date.timeIntervalSinceNow, 1), repeats: false)
        // The same identifier, so it takes the place of the running reading's.
        let request = UNNotificationRequest(identifier: CO2LogLimit.reminderIdentifier(for: session), content: content, trigger: trigger)
        do {
            try await center.add(request)
            AppLog.record("sensor", "co2 waiting log reminder scheduled id=\(id) at=\(date)")
        } catch {
            AppLog.record("sensor", "co2 waiting log reminder not scheduled id=\(id): \(String(describing: error))")
        }
    }

    func askPermissionAfterStop(aReadingIsRunning: Bool) async {
        guard CO2ReminderPermission.asksAfterStop(await permission(), aReadingIsRunning: aReadingIsRunning) else { return }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            AppLog.record("sensor", "co2 reminder permission granted=\(granted)")
        } catch {
            AppLog.record("sensor", "co2 reminder permission not asked: \(String(describing: error))")
        }
    }

    private func permission() async -> CO2ReminderPermission.Status {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notAsked
        case .authorized, .provisional, .ephemeral: return .given
        case .denied: return .refused
        // A kind iOS may add later: never a question, never a reminder it hasn't said yes to.
        @unknown default: return .refused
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

    func scheduleWaitingLog(for session: CO2Session) async {
        AppLog.record("sensor", "co2 waiting log reminder stands aside in a UI test id=\(session.id.uuidString)")
    }

    func remove(for session: CO2Session) {}

    func askPermissionAfterStop(aReadingIsRunning: Bool) async {
        AppLog.record("sensor", "co2 reminder permission stands aside in a UI test running=\(aReadingIsRunning)")
    }
}
#endif
