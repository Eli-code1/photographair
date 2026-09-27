import Foundation
import IndoorAirMapperCore
import RoomPlan
import UIKit

/// What a finished capture delivers.
enum RoomCaptureResult: Sendable {
    /// A real scan. `rawData` is RoomPlan's unprocessed result, when RoomPlan handed it over.
    case roomPlan(room: CapturedRoom, rawData: CapturedRoomData?)
    /// Geometry from `MockRoomCaptureService`. There is no `CapturedRoom`, because that type cannot be built by hand.
    case fixture(RoomGeometry)
}

/// One room capture from start to result. A new instance is used for every scan.
/// The protocol exists so the scan flow can run without LiDAR in the simulator and in previews (spec §108).
@MainActor
protocol RoomCapturing: AnyObject {
    /// The live capture view. The same instance for the life of the service.
    var captureView: UIView { get }

    /// True once the capture has really begun, which is a moment after `startCapture()` returns.
    var hasStarted: Bool { get }

    func startCapture()

    /// Asks the capture to end and produce its result. The ARSession keeps running.
    func finishCapture()

    /// Ends the capture and discards whatever it produced.
    func cancelCapture()

    /// Suspends until the capture has ended for any reason. Throws `ScanError` when the capture
    /// failed and `CancellationError` when it was cancelled. Supports one waiting caller.
    func result() async throws -> RoomCaptureResult
}

/// Holds the outcome of a capture until someone asks for it, in either order of arrival.
@MainActor
final class RoomCaptureOutcomeBox {
    private var outcome: Result<RoomCaptureResult, any Error>?
    private var waiter: CheckedContinuation<RoomCaptureResult, any Error>?

    var isResolved: Bool {
        outcome != nil
    }

    /// The first outcome wins. RoomPlan can report the same failure through more than one callback.
    func resolve(_ newOutcome: Result<RoomCaptureResult, any Error>) {
        guard outcome == nil else { return }
        outcome = newOutcome
        waiter?.resume(with: newOutcome)
        waiter = nil
    }

    func value() async throws -> RoomCaptureResult {
        if let outcome {
            return try outcome.get()
        }
        return try await withCheckedThrowingContinuation { continuation in
            if let previous = waiter {
                // Only one caller is supported. The earlier one is released instead of left hanging forever.
                previous.resume(throwing: CancellationError())
            }
            waiter = continuation
        }
    }
}
