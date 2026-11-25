import Foundation
import Network
import UIKit
import IndoorAirMapperCore

/// Task 81: what the iPad knows about its link and its battery, for `SyncPolicy`. The path monitor
/// says Wi-Fi, cellular and Low Data Mode (a constrained path); UIKit says the battery. `onChange`
/// fires when the link changes, so the engine can try again as soon as Wi-Fi is back.
@MainActor final class SyncConditionsSource {
    private let monitor = NWPathMonitor()
    private var path: NWPath?
    var onChange: (() -> Void)?
    #if DEBUG
    /// Second review of task 99 (app unit tests): no link at all, as at a site with no connection.
    var forcesNoConnection = false
    #endif

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.path = path
                self?.onChange?()
            }
        }
        monitor.start(queue: DispatchQueue(label: "sync.path"))
    }

    func current(hasKey: Bool, consented: Bool, paused: Bool, cellularAllowed: Bool) -> SyncConditions {
        let device = UIDevice.current
        let satisfied = path?.status == .satisfied
        var conditions = SyncConditions(
            hasKey: hasKey,
            consented: consented,
            paused: paused,
            onWiFi: satisfied && (path?.usesInterfaceType(.wifi) == true || path?.usesInterfaceType(.wiredEthernet) == true),
            onCellular: satisfied && path?.usesInterfaceType(.cellular) == true,
            cellularAllowed: cellularAllowed,
            lowDataMode: path?.isConstrained == true,
            batteryFraction: Double(device.batteryLevel),
            onPower: device.batteryState == .charging || device.batteryState == .full
        )
        // Task 88 (code audit SYNC-7): a phone's hotspot is Wi-Fi to the iPad and expensive to iOS.
        conditions.expensive = path?.isExpensive == true
        #if DEBUG
        if forcesNoConnection {
            conditions.onWiFi = false
            conditions.onCellular = false
        }
        #endif
        return conditions
    }
}
