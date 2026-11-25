import XCTest
@testable import IndoorAirMapperCore

/// `AnnotationEditor` is an actor, so it is reentrant at every `await` inside a mutating method,
/// including `await store.saveAnnotations` in `persist`. Without serialization, two overlapping
/// edits can both read the same `loaded` snapshot before either finishes saving, and the second
/// save silently overwrites the first. These tests force that suspension window open with a
/// store double that yields inside `saveAnnotations`, so a fix that only "happens to work" on a
/// fast in-memory store without real interleaving would not be proven here.
class AnnotationEditorConcurrencyTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private static func sampler(_ id: String) -> SamplerFormValues {
        var values = SamplerFormValues()
        values.samplerID = id
        return values
    }

    func testTwentyConcurrentAddSamplersAllSurviveAndAreLoadableFromTheStore() async throws {
        let backing = makeStore()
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

    /// Audit H11: the scan-finished screen and the camera screen each make an editor for the room. The later save
    /// wrote its own copy and dropped what the other had written since its first load.
    func testASecondEditorOfTheRoomKeepsWhatTheFirstWroteMeanwhile() async throws {
        let backing = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let first = AnnotationEditor(store: backing, projectID: projectID, roomID: roomID)
        let second = AnnotationEditor(store: backing, projectID: projectID, roomID: roomID)
        _ = try await first.load()
        _ = try await second.load()
        _ = try await first.addManualHVAC(type: .supply, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        _ = try await first.addManualHVAC(type: .returnAir, transform: .identity, surfaceNormal: nil, widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date)
        _ = try await second.addSampler(values: Self.sampler("AE-001"), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        let saved = try await AnnotationEditor(store: backing, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(saved.hvac.count, 2, "the vents the first editor saved are kept")
        XCTAssertEqual(saved.samplers.map(\.samplerID), ["AE-001"])
        let secondNow = await second.current
        XCTAssertEqual(secondNow.hvac.count, 2, "the second editor sees them too")
    }

    func testTwoEditorsOfTheRoomSavingAtOnceLoseNothing() async throws {
        let backing = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let slowStore = FailingProjectStore(wrapping: backing)
        await slowStore.setSaveAnnotationsYieldCount(5)
        let editors = [AnnotationEditor(store: slowStore, projectID: projectID, roomID: roomID), AnnotationEditor(store: slowStore, projectID: projectID, roomID: roomID)]
        for editor in editors { _ = try await editor.load() }
        let ids = (1...20).map { "AE-\(String(format: "%03d", $0))" }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, id) in ids.enumerated() {
                let editor = editors[index % 2]
                group.addTask {
                    _ = try await editor.addSampler(values: Self.sampler(id), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
                }
            }
            try await group.waitForAll()
        }
        let saved = try await AnnotationEditor(store: backing, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(Set(saved.samplers.map(\.samplerID)), Set(ids))
    }

    func testConcurrentMixedAdditionsOfDifferentKindsAllSurvive() async throws {
        let backing = makeStore()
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
        let backing = makeStore()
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

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorConcurrencyTestsOnDisk: AnnotationEditorConcurrencyTests {
    override var usesDiskStore: Bool { true }
}
