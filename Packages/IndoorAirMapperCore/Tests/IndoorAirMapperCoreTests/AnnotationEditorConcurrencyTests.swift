import XCTest
@testable import IndoorAirMapperCore

/// `AnnotationEditor` is an actor, so it is reentrant at every `await` inside a mutating method,
/// including `await store.saveAnnotations` in `persist`. Without serialization, two overlapping
/// edits can both read the same `loaded` snapshot before either finishes saving, and the second
/// save silently overwrites the first. These tests force that suspension window open with a
/// store double that yields inside `saveAnnotations`, so a fix that only "happens to work" on a
/// fast in-memory store without real interleaving would not be proven here.
final class AnnotationEditorConcurrencyTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private static func sampler(_ id: String) -> SamplerFormValues {
        var values = SamplerFormValues()
        values.samplerID = id
        return values
    }

    func testTwentyConcurrentAddSamplersAllSurviveAndAreLoadableFromTheStore() async throws {
        let backing = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let slowStore = FailingProjectStore(wrapping: backing)
        await slowStore.setSaveAnnotationsYieldCount(5)
        let editor = AnnotationEditor(store: slowStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let ids = (1...20).map { "AE-\(String(format: "%03d", $0))" }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask {
                    _ = try await editor.addSampler(values: Self.sampler(id), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
                }
            }
            try await group.waitForAll()
        }

        let current = await editor.current
        XCTAssertEqual(current.samplers.count, 20)
        XCTAssertEqual(Set(current.samplers.map(\.samplerID)), Set(ids))

        let freshEditor = AnnotationEditor(store: backing, projectID: projectID, roomID: roomID)
        let loaded = try await freshEditor.load()
        XCTAssertEqual(loaded.samplers.count, 20)
        XCTAssertEqual(Set(loaded.samplers.map(\.samplerID)), Set(ids))
    }

    func testConcurrentMixedAdditionsOfDifferentKindsAllSurvive() async throws {
        let backing = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let slowStore = FailingProjectStore(wrapping: backing)
        await slowStore.setSaveAnnotationsYieldCount(5)
        let editor = AnnotationEditor(store: slowStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<5 {
                group.addTask {
                    _ = try await editor.addSampler(values: Self.sampler("AE-\(index)"), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
                }
            }
            for _ in 0..<5 {
                group.addTask {
                    _ = try await editor.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
                }
            }
            for index in 0..<5 {
                group.addTask {
                    _ = try await editor.addMeasurement(
                        pointA: SIMD3<Float>(Float(index), 0, 0),
                        pointB: SIMD3<Float>(Float(index), 1, 0),
                        label: nil,
                        trackingQuality: .normal,
                        now: Support.date
                    )
                }
            }
            try await group.waitForAll()
        }

        let current = await editor.current
        XCTAssertEqual(current.samplers.count, 5)
        XCTAssertEqual(current.hvac.count, 5)
        XCTAssertEqual(current.measurements.count, 5)

        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored, current)
    }

    func testOneFailingSaveInAConcurrentBatchRollsBackOnlyThatEditAndCurrentMatchesTheStore() async throws {
        let backing = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let flakyStore = FailingProjectStore(wrapping: backing)
        await flakyStore.setSaveAnnotationsYieldCount(3)
        // The 3rd sequential save (across all concurrent callers, whichever it turns out to be)
        // fails. Serialization means there is always a well defined "3rd call".
        await flakyStore.setFailOnSaveAnnotationsCallNumber(3)
        let editor = AnnotationEditor(store: flakyStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let ids = (1...5).map { "AE-\($0)" }
        var succeeded: [String] = []
        var failedCount = 0
        await withTaskGroup(of: (String, Bool).self) { group in
            for id in ids {
                group.addTask {
                    do {
                        _ = try await editor.addSampler(values: Self.sampler(id), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
                        return (id, true)
                    } catch {
                        return (id, false)
                    }
                }
            }
            for await (id, ok) in group {
                if ok {
                    succeeded.append(id)
                } else {
                    failedCount += 1
                }
            }
        }

        XCTAssertEqual(failedCount, 1)
        XCTAssertEqual(succeeded.count, 4)

        let current = await editor.current
        XCTAssertEqual(Set(current.samplers.map(\.samplerID)), Set(succeeded))

        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored, current)
    }
}
