import Foundation

/// Audit H11: one gate per room, shared by every `AnnotationEditor` of that room. The scan-finished screen and the
/// camera screen each make an editor; with a gate each, the later save could write its own copy over what the other
/// had just written. Edits of one room now take turns across editors, first come first served.
final class RoomEditGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var gates: [String: RoomEditGate] = [:]

    /// The gate of the room; the same object for every editor of it.
    static func shared(projectID: UUID, roomID: UUID) -> RoomEditGate {
        registryLock.lock()
        defer { registryLock.unlock() }
        let key = "\(projectID.uuidString)/\(roomID.uuidString)"
        if let gate = gates[key] { return gate }
        let gate = RoomEditGate()
        gates[key] = gate
        return gate
    }

    func acquire() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isBusy {
                waiters.append(continuation)
                lock.unlock()
            } else {
                isBusy = true
                lock.unlock()
                continuation.resume()
            }
        }
    }

    /// The turn passes straight to the next waiter, so an edit arriving in between can't slip ahead of it.
    func release() {
        lock.lock()
        if waiters.isEmpty {
            isBusy = false
            lock.unlock()
        } else {
            let next = waiters.removeFirst()
            lock.unlock()
            next.resume()
        }
    }
}
