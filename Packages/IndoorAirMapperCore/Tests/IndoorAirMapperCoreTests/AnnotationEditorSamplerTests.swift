import XCTest
@testable import IndoorAirMapperCore

class AnnotationEditorSamplerTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private func samplerValues(id: String) -> SamplerFormValues {
        var values = SamplerFormValues()
        values.samplerID = id
        return values
    }

    /// Neither intake height (derived from the room model) nor cartridge ID (it changes as
    /// cartridges are swapped) is entered when a sampler is placed.
    func testAPlacedSamplerHasNoIntakeHeightAndNoCartridge() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        var values = SamplerFormValues.newPlacement()
        values.samplerID = "AE-104"
        let sampler = try await editor.addSampler(values: values, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        XCTAssertNil(sampler.intakeHeightMeters)
        XCTAssertNil(sampler.cartridgeID)
        XCTAssertEqual(sampler.samplerType, "AerosolSense")
    }

    func testTypedSamplerTypeIsStoredCleanedWithItsInnerSpaces() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        var values = samplerValues(id: "S-1")
        values.samplerType = " SASS 3100 "
        let first = try await editor.addSampler(values: values, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        XCTAssertEqual(first.samplerType, "SASS 3100")
        values.samplerID = "S-2"
        values.samplerType = "apollo "
        let second = try await editor.addSampler(values: values, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        XCTAssertEqual(second.samplerType, "Apollo")
    }

    func testAddSamplerStoresBlankOptionalFieldsAsNil() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        var values = SamplerFormValues()
        values.samplerID = "AE-104"
        values.samplerType = "   "
        values.cartridgeID = ""
        values.notes = "  "

        let sampler = try await editor.addSampler(values: values, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        XCTAssertNil(sampler.samplerType)
        XCTAssertNil(sampler.cartridgeID)
        XCTAssertNil(sampler.notes)
    }

    func testAddSamplerPersistsSoANewEditorLoadsAnEqualTransform() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let transform = try Support.transform(x: 1, y: 2, z: 3)

        let sampler = try await editor.addSampler(
            values: samplerValues(id: "AE-104"),
            transform: transform,
            surfaceNormal: nil,
            provenance: Support.manualProvenance,
            now: Support.date
        )

        // A second, independent editor over the same store proves the save already happened:
        // there was no explicit "save" call between addSampler and this load.
        let secondEditor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let loaded = try await secondEditor.load()
        XCTAssertEqual(loaded.samplers.count, 1)
        XCTAssertEqual(loaded.samplers.first?.transform, sampler.transform)
        XCTAssertEqual(loaded.samplers.first?.transform, transform)
    }

    func testThreeSamplersAddedInARowAreAllPresentWithDistinctIDsAndTransforms() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let first = try await editor.addSampler(values: samplerValues(id: "AE-101"), transform: Support.transform(x: 1), surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        let second = try await editor.addSampler(values: samplerValues(id: "AE-102"), transform: Support.transform(x: 2), surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        let third = try await editor.addSampler(values: samplerValues(id: "AE-103"), transform: Support.transform(x: 3), surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        let current = await editor.current
        XCTAssertEqual(current.samplers.count, 3)
        XCTAssertEqual(Set(current.samplers.map(\.id)).count, 3)
        XCTAssertEqual(Set([first.transform, second.transform, third.transform]).count, 3)
    }

    func testAddSamplerWithBlockingIssuesThrowsInvalidDataAndSavesNothing() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        do {
            _ = try await editor.addSampler(values: samplerValues(id: ""), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.samplers.isEmpty)
    }

    func testSamplerIDIsStoredTrimmed() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let sampler = try await editor.addSampler(values: samplerValues(id: "  AE-104  "), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        XCTAssertEqual(sampler.samplerID, "AE-104")
    }

    func testMoveSamplerWithManualEntryUpdatesTransformProvenanceAndTimestamps() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let createdAt = Support.date
        let sampler = try await editor.addSampler(values: samplerValues(id: "AE-104"), transform: try Support.transform(x: 1), surfaceNormal: nil, provenance: Support.manualProvenance, now: createdAt)

        let movedAt = createdAt.addingTimeInterval(60)
        let newTransform = try Support.transform(x: 5, y: 6, z: 7)
        try await editor.moveSampler(id: sampler.id, to: newTransform, placementMethod: .manualEntry, trackingQuality: .limited, now: movedAt)

        let current = await editor.current
        let moved = try XCTUnwrap(current.samplers.first { $0.id == sampler.id })
        XCTAssertEqual(moved.transform, newTransform)
        XCTAssertEqual(moved.provenance.placementMethod, .manualEntry)
        XCTAssertEqual(moved.provenance.trackingQualityAtPlacement, .limited)
        XCTAssertEqual(moved.createdAt, createdAt)
        XCTAssertEqual(moved.updatedAt, movedAt)
    }

    func testDeletingUnknownSamplerIDThrowsInvalidDataAndChangesNothing() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        _ = try await editor.addSampler(values: samplerValues(id: "AE-104"), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        do {
            try await editor.deleteSampler(id: UUID())
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }

        let current = await editor.current
        XCTAssertEqual(current.samplers.count, 1)
    }

    func testWhenSaveAnnotationsThrowsCurrentIsRolledBackToLastSavedState() async throws {
        let backing = makeStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: backing)
        let failingStore = FailingProjectStore(wrapping: backing)
        let editor = AnnotationEditor(store: failingStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        _ = try await editor.addSampler(values: samplerValues(id: "AE-104"), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        let lastSaved = await editor.current

        await failingStore.setFailSaveAnnotations(true)
        do {
            _ = try await editor.addSampler(values: samplerValues(id: "AE-105"), transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
            XCTFail("expected an error")
        } catch {
            // Expected: the simulated write failure.
        }

        let current = await editor.current
        XCTAssertEqual(current, lastSaved)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorSamplerTestsOnDisk: AnnotationEditorSamplerTests {
    override var usesDiskStore: Bool { true }
}
