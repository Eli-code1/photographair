import Foundation

/// Task 64: a scan that fails before any room data leaves the room as it was. Found in the field
/// (pull d, 2026-10-11): two scans after "Scan as New Room" failed at once and left the empty
/// rooms "Test (rescan)" and "Test (rescan 2)".
extension ScanRules {
    /// What becomes of the room when a scan ends without saving anything.
    public enum UnsavedScanRoom: String, Equatable, Sendable {
        /// Nothing of the room was touched: its previous scan, or none, stays.
        case keepAsItWas
        /// The room was made by "Scan as New Room" for this scan, and nothing was captured.
        case removeTheNewRoom
        /// The capture had room data, so the previous scan is gone; the room says "not scanned".
        case keepNotScanned
    }

    /// A capture has room data once tracking was normal during it. A simulated capture has no
    /// camera and has it from its start.
    public static func captureHasRoomData(trackingHasBeenNormal: Bool, captureIsSimulated: Bool) -> Bool {
        trackingHasBeenNormal || captureIsSimulated
    }

    /// The files of the previous scan go only with room data, or when a result came (a result is room data).
    public static func removesPreviousScan(captureHasRoomData: Bool, captureDeliveredAResult: Bool) -> Bool {
        captureHasRoomData || captureDeliveredAResult
    }

    public static func roomAfterUnsavedScan(roomWasCreatedForThisScan: Bool, captureHadRoomData: Bool) -> UnsavedScanRoom {
        if captureHadRoomData {
            return .keepNotScanned
        }
        return roomWasCreatedForThisScan ? .removeTheNewRoom : .keepAsItWas
    }
}
