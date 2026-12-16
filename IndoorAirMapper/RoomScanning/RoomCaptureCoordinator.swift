import Foundation
import IndoorAirMapperCore
import os
import RoomPlan

/// What RoomPlan reported, in the order it reported it.
enum RoomCaptureEvent: Sendable {
    case started
    /// The capture session ended. RoomPlan has not processed the room yet.
    case ended(error: (any Error)?)
    /// RoomPlan handed over the raw scan and is about to process it.
    case rawDataReady(CapturedRoomData)
    case processed(CapturedRoom)
    case failed(any Error)
}

/// Receives RoomPlan's delegate callbacks and forwards them as an ordered stream of events.
///
/// RoomPlan does not document which thread it calls its delegates on, so this class is not tied
/// to the main actor. It holds only a stream continuation and a locked flag, both safe from any thread.
final class RoomCaptureCoordinator: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate, NSCoding, Sendable {
    private let continuation: AsyncStream<RoomCaptureEvent>.Continuation
    private let firstStart = OSAllocatedUnfairLock(initialState: Optional<ContinuousClock.Instant>.none)
    var firstStartTime: ContinuousClock.Instant? { firstStart.withLock { $0 } }
    // Room updates are independent of the start signal.
    private let receivedRoom = OSAllocatedUnfairLock(initialState: false)
    var receivedRoomUpdate: Bool { receivedRoom.withLock { $0 } }
    private let isCancelled = OSAllocatedUnfairLock(initialState: false)

    init(continuation: AsyncStream<RoomCaptureEvent>.Continuation) {
        self.continuation = continuation
        super.init()
    }

    /// After this, the raw scan that RoomPlan delivers is declined and no events are sent.
    func cancel() {
        isCancelled.withLock { $0 = true }
        continuation.finish()
    }

    // MARK: - NSCoding

    // RoomCaptureViewDelegate inherits NSCoding, so these two members must exist.
    // The coordinator is never archived. It has no state worth restoring.
    required init?(coder: NSCoder) {
        return nil
    }

    func encode(with coder: NSCoder) {}

    // MARK: - RoomCaptureSessionDelegate

    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        guard !isCancelled.withLock({ $0 }) else { return }
        // Record receipt here. The main actor may resume after the startup deadline.
        firstStart.withLock { if $0 == nil { $0 = .now } }
        LiveRoomOpenings.reset()
        continuation.yield(.started)
    }

    /// Review of task 115, S4: RoomPlan's room as it stands. Only its doors, windows and openings are kept, for the
    /// taps that bring up a vent during a first scan; nothing else reads it, and nothing is sent back to RoomPlan.
    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        guard !isCancelled.withLock({ $0 }) else { return }
        receivedRoom.withLock { $0 = true }
        LiveRoomOpenings.update(RoomGeometryConverter.openings(of: room))
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
        continuation.yield(.ended(error: error))
    }

    #if DEBUG
    /// Task 56, the `scanOverlay` self test: which coaching states RoomPlan gave. Debug builds only,
    /// so a release build answers no more of RoomPlan's calls than before.
    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        RoomPlanInstructionLog.record(String(describing: instruction))
    }
    #endif

    // MARK: - RoomCaptureViewDelegate

    /// Returning true tells RoomCaptureView to process the raw scan and then call `captureView(didPresent:error:)`.
    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: (any Error)?) -> Bool {
        if isCancelled.withLock({ $0 }) {
            return false
        }
        if let error {
            continuation.yield(.failed(error))
            return false
        }
        continuation.yield(.rawDataReady(roomDataForProcessing))
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: (any Error)?) {
        if let error {
            continuation.yield(.failed(error))
        } else {
            continuation.yield(.processed(processedResult))
        }
    }
}

/// Review of task 115, S4: the doors, windows and openings RoomPlan sees during the capture now. Nil before RoomPlan
/// reported its room in this capture (the stand-in scan of the simulator never does). RoomPlan calls from its own
/// thread, so it is kept behind a lock.
enum LiveRoomOpenings {
    private static let latest = OSAllocatedUnfairLock<[RoomSurface]?>(initialState: nil)

    static var current: [RoomSurface]? { latest.withLock { $0 } }

    static func update(_ openings: [RoomSurface]) {
        latest.withLock { $0 = openings }
    }

    static func reset() {
        latest.withLock { $0 = nil }
    }
}

#if DEBUG
/// How often RoomPlan gave each coaching state since the last reset (task 56, self test only).
enum RoomPlanInstructionLog {
    private static let counts = OSAllocatedUnfairLock(initialState: [String: Int]())

    static func record(_ instruction: String) {
        counts.withLock { $0[instruction, default: 0] += 1 }
    }

    /// The counts so far, and a fresh start.
    static func take() -> [String: Int] {
        counts.withLock { current in
            defer { current = [:] }
            return current
        }
    }
}
#endif
