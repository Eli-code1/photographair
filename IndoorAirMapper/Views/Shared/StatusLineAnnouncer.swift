import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Review 1 of task 141, I3: one pacing for every line a screen speaks (its status line, the aim line, the side lines,
/// a save), so two lines are at least `StatusLineAnnouncing.gapSeconds` apart whoever speaks them. An announcement cuts
/// the one being spoken, so lines are paced, never queued.
@MainActor
final class SpokenLineClock {
    var pacing = StatusLineAnnouncing()

    /// Seconds to wait before another line may be spoken.
    func gapWait() -> Double {
        pacing.gapWait(at: ProcessInfo.processInfo.systemUptime)
    }

    /// Speaks `line` now and counts it for the gap. Only with VoiceOver on.
    func speakNow(_ line: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        pacing.heard(at: ProcessInfo.processInfo.systemUptime)
        UIAccessibility.post(notification: .announcement, argument: line)
    }
}

/// Task 141: speaks a screen's warning or status line to VoiceOver when it shows, paced by `StatusLineAnnouncing`
/// (never at every redraw, the same line not again for a while, one line at a time). A line held back by the gap is
/// spoken when the gap is over, if it still shows. A line that `repeatsWhenBack` (one that asks the person to act, or
/// answers what they just did) is new again once it went away.
@MainActor
final class StatusLineAnnouncer {
    let clock: SpokenLineClock
    private var current: String?
    private var currentRepeatsWhenBack = false
    private var waiting: Task<Void, Never>?

    init(clock: SpokenLineClock = SpokenLineClock()) {
        self.clock = clock
    }

    func show(_ line: String?, repeatsWhenBack: Bool = false) {
        if let current, current != line, currentRepeatsWhenBack { clock.pacing.went(current) }
        current = line
        currentRepeatsWhenBack = repeatsWhenBack
        waiting?.cancel()
        waiting = nil
        guard UIAccessibility.isVoiceOverRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch clock.pacing.next(for: line, at: now) {
        case .stayQuiet:
            return
        case .speakNow:
            guard let line else { return }
            clock.pacing.spoke(line, at: now)
            UIAccessibility.post(notification: .announcement, argument: line)
        case .wait(let seconds):
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, !Task.isCancelled, self.current == line else { return }
                self.show(line, repeatsWhenBack: repeatsWhenBack)
            }
        }
    }
}

private struct AnnouncesStatusLine: ViewModifier {
    let line: String?
    let repeatsWhenBack: Bool
    let clock: SpokenLineClock?
    @State private var announcer: StatusLineAnnouncer?

    func body(content: Content) -> some View {
        content.onChange(of: line, initial: true) { _, line in
            let current = announcer ?? StatusLineAnnouncer(clock: clock ?? SpokenLineClock())
            announcer = current
            current.show(line, repeatsWhenBack: repeatsWhenBack)
        }
    }
}

extension View {
    /// Task 141: VoiceOver hears `line` when it shows (paced, `StatusLineAnnouncer`). Pass the screen's `clock` when other
    /// lines of the screen are spoken too, so the gap holds across them.
    func announcesStatusLine(_ line: String?, repeatsWhenBack: Bool = false, clock: SpokenLineClock? = nil) -> some View {
        modifier(AnnouncesStatusLine(line: line, repeatsWhenBack: repeatsWhenBack, clock: clock))
    }
}
