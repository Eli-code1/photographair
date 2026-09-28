import XCTest
@testable import IndoorAirMapperCore

/// A confirmed candidate keeps its picture as the vent's reference picture (Task 18 fix round 1).
final class HVACReferencePhotoTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private let candidate = HVACCandidate(
        center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
        widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.02,
        meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable
    )
    private let score = HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling)
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])

    func testConfirmWithAPictureStoresItAsAnHVACPhotoLinkedToTheVent() async throws {
        let store = FailingProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)

        let hvac = try await editor.confirmCandidate(
            candidate, score: score, type: .supply, dischargePattern: .fourWay,
            referencePhoto: HVACReferencePhoto(data: jpeg, fileExtension: "jpg"), now: Support.date
        )

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        let photo = try XCTUnwrap(stored.photos.first)
        XCTAssertEqual(stored.photos.count, 1)
        XCTAssertEqual(photo.category, .hvac)
        XCTAssertNil(photo.note, "no text is made up for the person")
        XCTAssertTrue(photo.relativePath.hasPrefix("photos/"))
        XCTAssertEqual(hvac.referencePhotoID, photo.id)
        XCTAssertEqual(stored.hvac.first?.referencePhotoID, photo.id)
        XCTAssertEqual(stored.referencePhoto(for: hvac), photo)
        let saves = await store.saveAnnotationsCalls
        XCTAssertEqual(saves, 1, "the vent and its picture are one save")
    }

    func testConfirmWithoutAPictureHasNoReferencePhoto() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .unknown, now: Support.date)
        XCTAssertNil(hvac.referencePhotoID)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.photos.isEmpty)
    }

    /// When the annotations cannot be saved, the picture that was already written is removed again,
    /// so a failed confirm leaves nothing behind.
    func testFailedSaveLeavesNeitherVentNorPicture() async throws {
        let backing = InMemoryProjectStore()
        let store = FailingProjectStore(wrapping: backing)
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        await store.setFailSaveAnnotations(true)
        do {
            _ = try await editor.confirmCandidate(candidate, score: score, type: .supply, referencePhoto: HVACReferencePhoto(data: jpeg, fileExtension: "jpg"), now: Support.date)
            XCTFail("the save should fail")
        } catch {}
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.hvac.isEmpty)
        XCTAssertTrue(stored.photos.isEmpty)
        let deleted = await store.recordedDeletePhotoCalls
        XCTAssertEqual(deleted.count, 1, "the written picture is removed again")
    }

    /// Files written before this field existed still decode, with no reference picture.
    func testOldHVACAnnotationWithoutTheFieldDecodes() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sample-annotations", withExtension: "json", subdirectory: "Fixtures"))
        let annotations = try JSONCoding.decoder().decode(RoomAnnotations.self, from: Data(contentsOf: url))
        XCTAssertEqual(annotations.hvac.count, 3)
        XCTAssertTrue(annotations.hvac.allSatisfy { $0.referencePhotoID == nil })
    }

    func testExportNamesTheReferencePicturePath() throws {
        let photo = PhotoAnnotation(roomID: UUID(), relativePath: "photos/003.jpg", category: .hvac, capturedAt: Date(timeIntervalSince1970: 0))
        var hvac = try PersistenceFixtures.hvac()
        hvac.referencePhotoID = photo.id
        var annotations = RoomAnnotations(roomID: photo.roomID)
        annotations.photos = [photo]
        annotations.hvac = [hvac, try PersistenceFixtures.hvac()]
        annotations.hvac[1].id = UUID()
        let room = RoomRecord(id: photo.roomID, projectID: UUID(), name: "Room 214", createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
        let document = ExportAnnotationsDocument(room: room, annotations: annotations, geometry: nil)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(document)) as? [String: Any])
        let exported = try XCTUnwrap(json["hvac"] as? [[String: Any]])
        XCTAssertEqual(exported[0]["referencePhotoPath"] as? String, "photos/003.jpg")
        XCTAssertTrue(exported[1]["referencePhotoPath"] is NSNull, "written as an explicit null when there is none")
    }
}
