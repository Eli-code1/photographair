import XCTest
@testable import IndoorAirMapperCore

class AnnotationEditorPhotoTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    func testAddPhotoSavesImageThenAnnotation() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let photo = try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "heic", category: .roomOverview, note: nil, cameraTransform: nil, now: Support.date)

        XCTAssertEqual(photo.relativePath, "photos/001.heic")
        let current = await editor.current
        XCTAssertEqual(current.photos.count, 1)
    }

    func testAddPhotoWhenImageSaveFailsThrowsAndLeavesSamplersAndHVACUnchanged() async throws {
        // spec §134: photo saving fails, but the scan and annotations already on file must be intact.
        let backing = makeStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: backing)
        let failingStore = FailingProjectStore(wrapping: backing)
        let editor = AnnotationEditor(store: failingStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        _ = try await editor.addSampler(
            values: {
                var values = SamplerFormValues()
                values.samplerID = "AE-104"
                return values
            }(),
            transform: .identity,
            surfaceNormal: nil,
            provenance: Support.manualProvenance,
            now: Support.date
        )

        await failingStore.setFailSavePhoto(true)
        do {
            _ = try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "heic", category: .hvac, note: nil, cameraTransform: nil, now: Support.date)
            XCTFail("expected an error")
        } catch {
            // Expected: the simulated photo save failure.
        }

        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.samplers.count, 1)
        XCTAssertTrue(stored.hvac.isEmpty)
        XCTAssertTrue(stored.photos.isEmpty)
    }

    func testDeletePhotoRemovesAnnotationAndCallsStoreDeletePhotoWithItsRelativePath() async throws {
        let backing = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let recordingStore = FailingProjectStore(wrapping: backing)
        let editor = AnnotationEditor(store: recordingStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let photo = try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "heic", category: .doorway, note: nil, cameraTransform: nil, now: Support.date)

        try await editor.deletePhoto(id: photo.id)

        let current = await editor.current
        XCTAssertTrue(current.photos.isEmpty)
        let calls = await recordingStore.recordedDeletePhotoCalls
        XCTAssertEqual(calls, [photo.relativePath])
    }

    /// Audit STORE-9: the file went first, so a save that failed after it left a record without its file, and a
    /// listed photo without its file fails every export. The record goes first now; a file left over is harmless.
    func testDeletePhotoWhenTheSaveFailsKeepsTheFileAndTheRecordAndSurfacesTheError() async throws {
        let backing = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let failingStore = FailingProjectStore(wrapping: backing)
        let editor = AnnotationEditor(store: failingStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let photo = try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "heic", category: .doorway, note: nil, cameraTransform: nil, now: Support.date)

        await failingStore.setFailSaveAnnotations(true)
        do {
            try await editor.deletePhoto(id: photo.id)
            XCTFail("expected an error")
        } catch {
            // Expected: the failed save surfaces to the caller.
        }

        let calls = await failingStore.recordedDeletePhotoCalls
        XCTAssertEqual(calls, [], "the file stays while its record does")
        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.photos.map(\.id), [photo.id])
    }

    func testDeletePhotoWhenTheFileDeleteFailsStillRemovesTheRecord() async throws {
        let backing = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let failingStore = FailingProjectStore(wrapping: backing)
        let editor = AnnotationEditor(store: failingStore, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let photo = try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "heic", category: .doorway, note: nil, cameraTransform: nil, now: Support.date)

        await failingStore.setFailDeletePhoto(true)
        try await editor.deletePhoto(id: photo.id)

        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.photos.isEmpty, "a file left over is harmless and its number is never used again")
    }

    func testEditBeforeLoadLoadsFirstAndNeverOverwritesExistingAnnotationsWithEmpty() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)

        // Seed the store directly, bypassing AnnotationEditor, the way a prior session would have left it.
        var seeded = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        seeded.samplers.append(
            SamplerAnnotation(samplerID: "AE-001", transform: .identity, createdAt: Support.date, updatedAt: Support.date, provenance: Support.manualProvenance)
        )
        try await store.saveAnnotations(seeded, projectID: projectID)

        // A fresh editor that never calls load() before its first edit must still see the seeded sampler.
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.addPhoto(imageData: Data([9]), fileExtension: "heic", category: .other, note: nil, cameraTransform: nil, now: Support.date)

        let current = await editor.current
        XCTAssertEqual(current.samplers.count, 1)
        XCTAssertEqual(current.photos.count, 1)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorPhotoTestsOnDisk: AnnotationEditorPhotoTests {
    override var usesDiskStore: Bool { true }
}
