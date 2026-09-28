import XCTest
@testable import IndoorAirMapperCore

/// A thumbnail counts as saved only after its write succeeded (review finding, Task 18).
final class HVACThumbnailPersistenceTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private func info(_ id: UUID) -> HVACCandidateThumbnailInfo {
        HVACCandidateThumbnailInfo(
            candidateID: id,
            corners: [HVACThumbnailPoint(x: 0.2, y: 0.2), HVACThumbnailPoint(x: 0.8, y: 0.2), HVACThumbnailPoint(x: 0.8, y: 0.8), HVACThumbnailPoint(x: 0.2, y: 0.8)],
            orientation: .up, pixelWidth: 320, pixelHeight: 240, visionConfidence: 0.9
        )
    }

    func testFailedWriteLeavesNoPictureReferenceAndALaterWriteSucceeds() async throws {
        let store = FailingProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let candidateID = UUID()
        var ledger = HVACThumbnailLedger()
        XCTAssertTrue(ledger.needsWrite(candidateID, quality: 0.9))

        await store.setFailSaveCandidateThumbnail(true)
        let failed = await HVACThumbnailWriter.write([(candidateID, Data([1, 2, 3]))], store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(failed, [])
        for id in failed { ledger.recordWritten(id, quality: 0.9) }
        XCTAssertFalse(ledger.isWritten(candidateID))
        XCTAssertTrue(ledger.needsWrite(candidateID, quality: 0.9), "tried again with the next save")
        XCTAssertEqual(ledger.writtenInfos(from: [info(candidateID)]), [], "the list does not describe a file that was never saved")

        await store.setFailSaveCandidateThumbnail(false)
        let written = await HVACThumbnailWriter.write([(candidateID, Data([1, 2, 3]))], store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(written, [candidateID])
        for id in written { ledger.recordWritten(id, quality: 0.9) }
        XCTAssertFalse(ledger.needsWrite(candidateID, quality: 0.9))
        XCTAssertTrue(ledger.needsWrite(candidateID, quality: 0.95), "a better thumbnail is written again")
        XCTAssertEqual(ledger.writtenInfos(from: [info(candidateID)]).map(\.candidateID), [candidateID])
    }

    func testForgetAndResetMakeACandidateNeedAWriteAgain() {
        var ledger = HVACThumbnailLedger()
        let id = UUID()
        ledger.recordWritten(id, quality: 0.8)
        ledger.forget(id)
        XCTAssertTrue(ledger.needsWrite(id, quality: 0.8))
        ledger.recordWritten(id, quality: 0.8)
        ledger.removeAll()
        XCTAssertFalse(ledger.isWritten(id))
    }

    /// A saved list may name thumbnails whose files are gone (an older bug, a deleted folder).
    /// Loading keeps only the ones whose files exist.
    func testLoadingDropsReferencesToMissingFiles() {
        let present = UUID()
        let missing = UUID()
        let document = HVACCandidatesDocument(roomID: UUID(), candidates: [], thumbnails: [info(present), info(missing)])
        XCTAssertEqual(document.keepingThumbnails(withFiles: [present]).thumbnails.map(\.candidateID), [present])
    }

    func testExistingThumbnailFilesAreFoundThroughTheStore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ThumbnailPersistence-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(rootDirectory: root)
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let present = UUID()
        try await store.saveCandidateThumbnail(Data([9]), candidateID: present, projectID: projectID, roomID: roomID)
        let found = await HVACThumbnailWriter.existingThumbnails(among: [present, UUID()], store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(found, [present])
    }
}
