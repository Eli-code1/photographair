import XCTest
@testable import IndoorAirMapperCore

/// The lab's token: two posts refused at once each ask for a fresh one. Before the fix the older fetch, finishing
/// first, was kept and the newer one thrown away, so every later post went with the older token.
final class SharedFetchTests: XCTestCase {
    /// A one-time signal a test opens when it's ready.
    private actor Signal {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    func testTheNewestRenewIsKeptWhenAnOlderFetchEndsLast() async throws {
        let fetch = SharedFetch<String>()
        let olderStarted = Signal(), olderMayEnd = Signal(), newerStarted = Signal(), newerMayEnd = Signal()
        let older = Task {
            try await fetch.current(renew: true) {
                await olderStarted.open()
                await olderMayEnd.wait()
                return "older"
            }
        }
        await olderStarted.wait()
        let newer = Task {
            try await fetch.current(renew: true) {
                await newerStarted.open()
                await newerMayEnd.wait()
                return "newer"
            }
        }
        await newerStarted.wait()
        await olderMayEnd.open()
        let olderValue = try await older.value
        XCTAssertEqual(olderValue, "older")
        await newerMayEnd.open()
        let newerValue = try await newer.value
        XCTAssertEqual(newerValue, "newer")
        let kept = try await fetch.current(renew: false) { "fetched again" }
        XCTAssertEqual(kept, "newer")
    }

    func testAnOlderFetchThatFailsDoesNotDropTheNewerOne() async throws {
        struct Refused: Error {}
        let fetch = SharedFetch<String>()
        let olderStarted = Signal(), olderMayEnd = Signal(), newerStarted = Signal(), newerMayEnd = Signal()
        let older = Task {
            try await fetch.current(renew: true) {
                await olderStarted.open()
                await olderMayEnd.wait()
                throw Refused()
            }
        }
        await olderStarted.wait()
        let newer = Task {
            try await fetch.current(renew: true) {
                await newerStarted.open()
                await newerMayEnd.wait()
                return "newer"
            }
        }
        await newerStarted.wait()
        await olderMayEnd.open()
        _ = try? await older.value
        // A caller now shares the newer fetch instead of starting a third one.
        let sharer = Task { try await fetch.current(renew: false) { "a third fetch" } }
        await Task.yield()
        await newerMayEnd.open()
        _ = try await newer.value
        let shared = try await sharer.value
        XCTAssertEqual(shared, "newer")
    }
}
