import Foundation
import IndoorAirMapperCore

/// Task 111: the Room Scanned screen's offer to place the CO2 sensor right then, in the scan's own session. The rules are
/// `CO2ScanEndOffer` and `CO2SensorSpotFromTheScan` in the package; this reads the room and writes the spot.
enum CO2ScanEndPlacing {
    #if DEBUG
    /// UI tests only: the simulator has no camera to confirm the iPad's place, so the offer's other two conditions are
    /// taken as met; whether the room has green is still worked out from its saved scan.
    static let uiTestArgument = "-uiTestingScanEndPlacesCO2"
    static var isForcedByUITest: Bool { ProcessInfo.processInfo.arguments.contains(uiTestArgument) }
    /// UI tests only: the room gets a spot as if it had been placed on the Room Scanned screen of its scan.
    static let uiTestSpotArgument = "-uiTestingCO2SpotFromTheScan"
    /// UI tests only (task 117): with `-uiTestingCO2SpotFromTheScan`, the spot was placed 25 hours ago, past its 24 hours.
    static let uiTestOldSpotArgument = "-uiTestingCO2SpotFromTheScanIsOld"
    /// UI tests only: the simulator can't place with the camera, so Place the CO2 Sensor Now saves this spot at once, as
    /// Place Here would, and the Room Scanned screen goes on as after Place Here.
    static let uiTestPlacesAtOnceArgument = "-uiTestingScanEndSavesCO2Spot"
    static var placesAtOnceForUITest: Bool { ProcessInfo.processInfo.arguments.contains(uiTestPlacesAtOnceArgument) }
    static let uiTestSpot = CodableVector3(x: 1, y: 0.75, z: -1)
    /// UI tests only: `-uiTestingCO2GreenDelay <seconds>` holds the green's answer back, so a test sees the Room Scanned
    /// screen before the offer is decided, as on a slow iPad.
    static let uiTestGreenDelayArgument = "-uiTestingCO2GreenDelay"
    static var uiTestGreenDelay: Double? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: uiTestGreenDelayArgument), index + 1 < arguments.count else { return nil }
        return Double(arguments[index + 1])
    }
    #endif

    /// Whether the room's saved scan and vents give a green spot the sensor fits, worked out away from the main thread
    /// as the placing screen does (`MonitorPlacementZones`, `MonitorPlacementTarget`).
    static func hasGreenSpot(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> Bool {
        // Task 133: as the placing screen reads it, in the scan's frame where the vents are.
        let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        let vents = (try? await store.loadAnnotationsInTheScanFrame(projectID: projectID, roomID: roomID))?.hvac ?? []
        let started = ProcessInfo.processInfo.systemUptime
        // Review 2 of task 132, N1: green only, so no floor search, and the caller's cancel reaches the search.
        let search = Task.detached(priority: .userInitiated) {
            CO2ScanEndOffer.hasGreenSpot(geometry: geometry, vents: vents)
        }
        let found = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
        // Review 3 of task 132, m4: a cancelled search never worked the answer out, so the line says so.
        guard !Task.isCancelled else {
            AppLog.record("sensor", "co2 sensor offer after the scan room=\(roomID.uuidString) cancelled after \(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - started)) s")
            return false
        }
        #if DEBUG
        if let delay = uiTestGreenDelay { try? await Task.sleep(for: .seconds(delay)) }
        #endif
        AppLog.record("sensor", "co2 sensor offer after the scan room=\(roomID.uuidString) green=\(found) seconds=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - started))")
        return found
    }

    /// Review of task 111 (item 2): whether the room's spot file holds a spot of the room's scan as it is now, the scan
    /// on the Room Scanned screen (its geometry is saved before the screen shows).
    static func spotIsSaved(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> Bool {
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) else { return false }
        let capturedAt = (try? await store.loadGeometry(projectID: projectID, roomID: roomID))?.capturedAt
        return CO2ScanEndOffer.spotIsSaved(CO2SensorSpotFromTheScan.load(from: directory), forScanCapturedAt: capturedAt, now: Date())
    }

    /// Place Here on the screen opened from the Room Scanned screen: the spot waits in `co2-sensor-spot.json` for the
    /// room's next reading. Returns false when it couldn't be saved (the flight recorder says why). Review of task 111:
    /// the file is written beside the store, so `roomChanged` tells sync after a save.
    @discardableResult @MainActor
    static func saveSpot(_ position: CodableVector3, store: any ProjectStoring, projectID: UUID, roomID: UUID, now: Date = Date(),
                         roomChanged: () -> Void) async -> Bool {
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) else {
            AppLog.record("sensor", "co2 sensor spot from the scan not saved room=\(roomID.uuidString): the store keeps no files")
            return false
        }
        guard let capturedAt = (try? await store.loadGeometry(projectID: projectID, roomID: roomID))?.capturedAt else {
            AppLog.record("sensor", "co2 sensor spot from the scan not saved room=\(roomID.uuidString): the room has no scan")
            return false
        }
        let spot = CO2SensorSpotFromTheScan(position: position, placedAt: now, scanCapturedAt: capturedAt)
        do {
            try spot.save(to: directory)
            AppLog.record("sensor", "co2 sensor spot from the scan saved room=\(roomID.uuidString) x=\(position.x) y=\(position.y) z=\(position.z)")
            roomChanged()
            return true
        } catch {
            AppLog.record("sensor", "co2-sensor-spot.json not saved room=\(roomID.uuidString): \(error.localizedDescription)")
            return false
        }
    }
}
