import Foundation

/// Works out `count` independent cases on all the Mac's cores and gives the answers back in case order (2026-11-17).
/// For the long studies: each case reads only its own inputs, and the tally after goes through the answers in order,
/// so the verdicts and the printed tables are the same as one case at a time. Asserts belong in the tally, not here.
func sideBySide<Answer>(_ count: Int, _ work: (Int) -> Answer) -> [Answer] {
    let slots = SideBySideSlots<Answer>(count: count)
    DispatchQueue.concurrentPerform(iterations: count) { index in
        slots.put(work(index), at: index)
    }
    return slots.items.map { $0! }
}

private final class SideBySideSlots<Answer>: @unchecked Sendable {
    private(set) var items: [Answer?]
    private let lock = NSLock()

    init(count: Int) { items = Array(repeating: nil, count: count) }

    func put(_ answer: Answer, at index: Int) {
        lock.lock()
        items[index] = answer
        lock.unlock()
    }
}
