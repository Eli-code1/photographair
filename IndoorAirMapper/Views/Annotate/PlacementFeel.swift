import CoreHaptics
import IndoorAirMapperCore
import UIKit

/// Task 104, the guide's first version: a light tap on entering the green and a success tap on Place Here, only on
/// hardware with a Taptic Engine. iPads have none (`CHHapticEngine` says so), so on today's iPads nothing happens; the
/// answer goes into the flight recorder once so it is known for sure. No sound in this version
/// (`CO2GuideConstants.playsSounds`).
@MainActor
final class PlacementFeel {
    static let shared = PlacementFeel()

    let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var hasRecorded = false

    func recordOnce() {
        guard !hasRecorded else { return }
        hasRecorded = true
        AppLog.record("sensor", "co2 guide haptics supportsHaptics=\(supportsHaptics) sounds=\(CO2GuideConstants.playsSounds)")
    }

    func light() {
        guard supportsHaptics else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func success() {
        guard supportsHaptics else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
