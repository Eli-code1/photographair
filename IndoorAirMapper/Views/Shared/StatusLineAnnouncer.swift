import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Task 141: speaks a screen's warning or status line to VoiceOver when it shows, paced by `StatusLineAnnouncing`
/// (never at every redraw, the same line not again for a while, one line at a time). A line held back by the gap is
/// spoken when the gap is over, if it still shows.
@MainActor
final class StatusLineAnnouncer {
    private var pacing = StatusLineAnnouncing()
    private var current: String?
    private var waiting: Task<Void, Never>?

    func show(_ line: String?) {
        current = line
        waiting?.cancel()
        waiting = nil
        guard UIAccessibility.isVoiceOverRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch pacing.next(for: line, at: now) {
        case .stayQuiet:
            return
        case .speakNow:
            speak(line)
        case .wait(let seconds):
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, !Task.isCancelled, self.current == line else { return }
                self.show(line)
            }
        }
    }

    private func speak(_ line: String?) {
        guard let line else { return }
        pacing.spoke(line, at: ProcessInfo.processInfo.systemUptime)
        UIAccessibility.post(notification: .announcement, argument: line)
    }
}

private struct AnnouncesStatusLine: ViewModifier {
    let line: String?
    @State private var announcer = StatusLineAnnouncer()

    func body(content: Content) -> some View {
        content.onChange(of: line, initial: true) { _, line in announcer.show(line) }
    }
}

extension View {
    /// Task 141: VoiceOver hears `line` when it shows (paced, `StatusLineAnnouncer`).
    func announcesStatusLine(_ line: String?) -> some View {
        modifier(AnnouncesStatusLine(line: line))
    }
}
