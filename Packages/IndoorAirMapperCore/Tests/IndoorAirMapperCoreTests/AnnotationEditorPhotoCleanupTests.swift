import XCTest
@testable import IndoorAirMapperCore

/// A photo is two writes: the image file, then the annotation that points at it. When the second
/// write fails the image must not stay behind, because nothing in the room would ever refer to it
/// again and it would still take up space and travel with the project folder.
class AnnotationEditorPhotoCleanupTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private func makeEditor() async throws -> (editor: AnnotationEditor, store: FailingProjectStore, backing: any ProjectStoring, projectID: UUID, roomID: UUID) {
        let backing = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: backing)
        let store = FailingProjectStore(wrapping: backing)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        return (editor, store, backing, projectID, roomID)
    }

    private func addPhoto(to editor: AnnotationEditor) async throws -> PhotoAnnotation {
        try await editor.addPhoto(imageData: Data([1, 2, 3]), fileExtension: "heic", category: .hvac, note: nil, cameraTransform: nil, now: Support.date)
    }

    func testImageIsRemovedWhenTheAnnotationSaveFails() async throws {
        let (editor, store, backing, projectID, roomID) = try await makeEditor()
        await store.setFailSaveAnnotations(true)

        do {
            _ = try await addPhoto(to: editor)
            XCTFail("expected the annotation save to fail")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .writeFailed(file: "test-file", reason: "simulated failure"))
        }

        let deleted = await store.recordedDeletePhotoCalls
        XCTAssertEqual(deleted, ["photos/001.heic"])
        let current = await editor.current
        XCTAssertTrue(current.photos.isEmpty)
        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.photos.isEmpty)
    }

    func testTheSaveErrorIsReportedEvenWhenTheImageCannotBeRemoved() async throws {
        // The user has to hear why the photo was not added. A failed tidy-up is a second, lesser problem.
        let (editor, store, _, _, _) = try await makeEditor()
        await store.setFailSaveAnnotations(true)
        await store.setFailDeletePhoto(true)

        do {
            _ = try await addPhoto(to: editor)
            XCTFail("expected the annotation save to fail")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .writeFailed(file: "test-file", reason: "simulated failure"))
        }
        let deleted = await store.recordedDeletePhotoCalls
        XCTAssertEqual(deleted, ["photos/001.heic"])
    }

    func testAPhotoCanBeAddedAfterAFailedOne() async throws {
        let (editor, store, backing, projectID, roomID) = try await makeEditor()
        await store.setFailSaveAnnotations(true)
        _ = try? await addPhoto(to: editor)

        await store.setFailSaveAnnotations(false)
        let photo = try await addPhoto(to: editor)

        // Photo numbers only go up, so the removed image's path is not handed to the next photo.
        XCTAssertEqual(photo.relativePath, "photos/002.heic")
        let stored = try await backing.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.photos.map(\.relativePath), ["photos/002.heic"])
        let deleted = await store.recordedDeletePhotoCalls
        XCTAssertEqual(deleted, ["photos/001.heic"], "only the image of the failed photo may be removed")
    }

    func testNoImageIsRemovedWhenThePhotoIsSaved() async throws {
        let (editor, store, _, _, _) = try await makeEditor()
        _ = try await addPhoto(to: editor)
        let deleted = await store.recordedDeletePhotoCalls
        XCTAssertTrue(deleted.isEmpty)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorPhotoCleanupTestsOnDisk: AnnotationEditorPhotoCleanupTests {
    override var usesDiskStore: Bool { true }
}
