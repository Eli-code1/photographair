import XCTest
@testable import IndoorAirMapperCore

/// Task b119: a new capture of a room keeps the scan before it until the new scan is saved. The owner's
/// basement, build 91 (2026-11-22): a 113 second scan was saved, Scan Again removed it two seconds
/// into the next capture, that capture failed five seconds later, and the room was left with nothing.
///
/// Task 91 (audit H1): the copy was held in memory, so the app ending during the capture lost it, a put back on a full
/// iPad could fail half way after the copy was already dropped, and a room that could not be read was treated as one
/// without a scan. Now the scan's files are set aside on disk by renaming them into a hidden folder of the room (no
/// memory, no extra space), dropped only once the new scan is saved, and put back on cancel, on failure, and at the
/// next launch. Task 91 (audit C2): the vents tapped during the scan being replaced are set aside with it.
///
/// Every test runs on the in-memory store and on the disk store.
class PreviousScanHoldTests: ProjectStoreTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let candidateID = UUID(uuidString: "180D4388-826B-4CC9-90A3-AC7CFDEB1C2E")!

    private func stores() -> [any ProjectStoring] {
        [InMemoryProjectStore(), ProjectStore(rootDirectory: root.appendingPathComponent(UUID().uuidString, isDirectory: true))]
    }

    private struct Scanned {
        var store: any ProjectStoring
        var projectID: UUID
        var roomID: UUID
        var geometry: RoomGeometry
        var tappedVent: HVACAnnotation
        var photo: PhotoAnnotation
    }

    private func tappedVent(photo: UUID?, at date: Date) -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: .identity, detectionMethod: .visionAutomatic, userConfirmed: true, createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(
                placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle,
                estimated: true, markedDuringScan: true
            ),
            referencePhotoID: photo
        )
    }

    private func scannedRoom(in store: any ProjectStoring) async throws -> Scanned {
        let project = try await store.createProject(ProjectDraft(name: "Basement", date: now))
        let room = try await store.createRoom(projectID: project.id, name: "Basement east")
        let (projectID, roomID) = (project.id, room.id)
        let completedAt = now
        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.scanStatus = .complete
            room.geometrySource = .fixture
            room.scanCompletedAt = completedAt
        }
        let geometry = try PersistenceFixtures.geometry()
        try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([1]), kind: .capturedRoom, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([2]), kind: .worldMap, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([3]), kind: .scanAlignment, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([4]), kind: .scanMarks, projectID: projectID, roomID: roomID)
        let candidate = HVACCandidate(
            id: candidateID, center: CodableVector3(SIMD3(0, 2.2, 0)), normal: CodableVector3(SIMD3(0, -1, 0)), widthMeters: 0.3,
            heightMeters: 0.2, observationCount: 7, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005,
            meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable
        )
        let candidates = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: roomID, candidates: [], unshownCandidates: [candidate]))
        try await store.saveArtifact(candidates, kind: .hvacCandidates, projectID: projectID, roomID: roomID)
        try await store.saveCandidateThumbnail(Data([9]), candidateID: candidateID, projectID: projectID, roomID: roomID)
        // The vent tapped during the scan, saved when the scan-finished screen loaded, with its picture.
        let path = try await store.savePhoto(Data([5, 5]), fileExtension: "jpg", projectID: projectID, roomID: roomID)
        let photo = PhotoAnnotation(roomID: roomID, relativePath: path, category: .hvac, capturedAt: now.addingTimeInterval(4))
        let vent = tappedVent(photo: photo.id, at: now.addingTimeInterval(4))
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent]
        annotations.photos = [photo]
        try await store.saveAnnotations(annotations, projectID: projectID)
        return Scanned(store: store, projectID: projectID, roomID: roomID, geometry: geometry, tappedVent: vent, photo: photo)
    }

    /// What the scan flow does when the new capture has room data.
    private func beginNewScan(_ room: Scanned) async throws -> SetAsideScan? {
        let setAside = try await PreviousScanHold.setAside(store: room.store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(60))
        _ = try await ScanRules.removePreviousScan(store: room.store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(60))
        return setAside
    }

    // MARK: - Setting aside

    func testANewCaptureSetsTheScanAsideWithTheVentsTappedInIt() async throws {
        for store in stores() {
            let room = try await scannedRoom(in: store)
            let setAside = try await beginNewScan(room)

            XCTAssertEqual(setAside?.vents.map(\.id), [room.tappedVent.id], "\(store)")
            XCTAssertEqual(setAside?.photos.map(\.id), [room.photo.id])
            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(geometry)
            let map = await store.loadArtifact(.worldMap, projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(map)
            let thumbnail = await store.loadCandidateThumbnail(candidateID: candidateID, projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(thumbnail)
            let annotations = try await store.loadAnnotations(projectID: room.projectID, roomID: room.roomID)
            XCTAssertTrue(annotations.hvac.isEmpty, "the tapped vent goes with its scan")
            XCTAssertTrue(annotations.photos.isEmpty)
            let record = await PreviousScanHold.record(store: store, projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(record, setAside)
        }
    }

    func testARoomNeverScannedHasNothingToSetAside() async throws {
        for store in stores() {
            let project = try await store.createProject(ProjectDraft(name: "New", date: now))
            let room = try await store.createRoom(projectID: project.id, name: "Room")
            let setAside = try await PreviousScanHold.setAside(store: store, projectID: project.id, roomID: room.id, at: now)
            XCTAssertNil(setAside)
        }
    }

    func testARoomThatCannotBeReadIsNotTouched() async throws {
        // Before, a room that could not be read looked like one without a scan, and its scan was removed with no copy.
        for store in stores() {
            let room = try await scannedRoom(in: store)
            do {
                _ = try await PreviousScanHold.setAside(store: store, projectID: room.projectID, roomID: UUID(), at: now)
                XCTFail("expected an error")
            } catch is PersistenceError {}
            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertNotNil(geometry)
        }
    }

    // MARK: - Putting back

    func testACaptureThatSavesNothingPutsTheScanAndItsVentsBack() async throws {
        for store in stores() {
            let room = try await scannedRoom(in: store)
            _ = try await beginNewScan(room)
            // What the new capture wrote before it failed: its own candidates, a raw scan, a picture.
            try await store.saveArtifact(Data([7]), kind: .hvacCandidates, projectID: room.projectID, roomID: room.roomID)
            try await store.saveArtifact(Data([8]), kind: .capturedRoomData, projectID: room.projectID, roomID: room.roomID)
            let newCandidate = UUID()
            try await store.saveCandidateThumbnail(Data([6]), candidateID: newCandidate, projectID: room.projectID, roomID: room.roomID)

            let back = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))

            XCTAssertNotNil(back, "\(store)")
            let record = try await store.loadRoom(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(record.scanStatus, .complete)
            XCTAssertEqual(record.geometrySource, .fixture)
            XCTAssertEqual(record.scanCompletedAt, now)
            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(geometry, room.geometry)
            let captured = await store.loadArtifact(.capturedRoom, projectID: room.projectID, roomID: room.roomID)
            let map = await store.loadArtifact(.worldMap, projectID: room.projectID, roomID: room.roomID)
            let marks = await store.loadArtifact(.scanMarks, projectID: room.projectID, roomID: room.roomID)
            let rawData = await store.loadArtifact(.capturedRoomData, projectID: room.projectID, roomID: room.roomID)
            let thumbnail = await store.loadCandidateThumbnail(candidateID: candidateID, projectID: room.projectID, roomID: room.roomID)
            let newThumbnail = await store.loadCandidateThumbnail(candidateID: newCandidate, projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(captured, Data([1]))
            XCTAssertEqual(map, Data([2]))
            XCTAssertEqual(marks, Data([4]))
            XCTAssertNil(rawData, "the scan before had no raw data, so none of the failed capture's may stay")
            XCTAssertEqual(thumbnail, Data([9]))
            XCTAssertNil(newThumbnail)
            let annotations = try await store.loadAnnotations(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(annotations.hvac.map(\.id), [room.tappedVent.id], "the tapped vent comes back")
            XCTAssertEqual(annotations.photos.map(\.id), [room.photo.id])
            let leftOver = await PreviousScanHold.record(store: store, projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(leftOver)
        }
    }

    func testPuttingBackTwiceChangesNothing() async throws {
        for store in stores() {
            let room = try await scannedRoom(in: store)
            _ = try await beginNewScan(room)
            _ = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))
            let again = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(95))
            XCTAssertNil(again)
            let annotations = try await store.loadAnnotations(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(annotations.hvac.count, 1)
            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(geometry, room.geometry)
        }
    }

    func testWhatTheUserEnteredInTheMeantimeStays() async throws {
        for store in stores() {
            let room = try await scannedRoom(in: store)
            _ = try await beginNewScan(room)
            _ = try await store.updateRoom(projectID: room.projectID, roomID: room.roomID) { $0.name = "Basement west" }
            _ = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))
            let record = try await store.loadRoom(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(record.name, "Basement west")
            XCTAssertEqual(record.scanStatus, .complete)
        }
    }

    // MARK: - The new scan is saved

    func testANewScanThatIsSavedDropsTheScanBeforeAndItsVents() async throws {
        for store in stores() {
            let room = try await scannedRoom(in: store)
            _ = try await beginNewScan(room)
            _ = try await ScanRules.completeScan(
                store: store, projectID: room.projectID, roomID: room.roomID, geometry: room.geometry, location: nil, at: now.addingTimeInterval(120)
            )
            try await PreviousScanHold.drop(store: store, projectID: room.projectID, roomID: room.roomID)
            let record = await PreviousScanHold.record(store: store, projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(record)
            let annotations = try await store.loadAnnotations(projectID: room.projectID, roomID: room.roomID)
            XCTAssertTrue(annotations.hvac.isEmpty, "the vents were renewed with the scan")
            let photoURL = await store.fileURL(relativePath: room.photo.relativePath, projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(photoURL)
        }
    }

    // MARK: - At the next launch

    func testAtLaunchAScanSetAsideIsPutBackUnlessTheNewOneWasSaved() async throws {
        let record = SetAsideScan(setAsideAt: now.addingTimeInterval(60), scanStatus: .complete, geometrySource: .roomPlan, scanCompletedAt: now, vents: [], photos: [])
        var room = RoomRecord(id: UUID(), projectID: UUID(), name: "Basement", createdAt: now, updatedAt: now)
        XCTAssertEqual(PreviousScanHold.atLaunch(room: room, record: record), .putBack, "the app ended during the capture")
        room.scanStatus = .complete
        room.scanCompletedAt = now.addingTimeInterval(120)
        XCTAssertEqual(PreviousScanHold.atLaunch(room: room, record: record), .drop, "the new scan was saved before the app ended")
        room.scanCompletedAt = now
        XCTAssertEqual(PreviousScanHold.atLaunch(room: room, record: record), .putBack, "a put back that didn't finish")
    }

    func testTheScanSetAsideOnDiskSurvivesTheAppEnding() async throws {
        let folder = root.appendingPathComponent("relaunch", isDirectory: true)
        let room = try await scannedRoom(in: ProjectStore(rootDirectory: folder))
        _ = try await beginNewScan(room)

        // The app ends during the capture. The next launch opens the store again.
        let reopened = ProjectStore(rootDirectory: folder)
        let settled = await PreviousScanHold.settleAtLaunch(store: reopened, at: now.addingTimeInterval(600))

        XCTAssertEqual(settled, [room.roomID])
        let record = try await reopened.loadRoom(projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(record.scanStatus, .complete)
        let geometry = try await reopened.loadGeometry(projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(geometry, room.geometry)
        let annotations = try await reopened.loadAnnotations(projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(annotations.hvac.map(\.id), [room.tappedVent.id])
        let photoURL = await reopened.fileURL(relativePath: room.photo.relativePath, projectID: room.projectID, roomID: room.roomID)
        XCTAssertNotNil(photoURL, "the vent's picture is back too")
    }

    func testTheFolderIsHiddenSoExportsAndSendingNeverSeeIt() {
        XCTAssertTrue(SetAsideScanFiles.folder.hasPrefix("."))
    }
    // MARK: - Review of task 91

    func testARetriedPutBackKeepsTheScanItRestored() async throws {
        // Review finding 1: the files were moved back, then writing annotations.json or room.json failed on a full
        // iPad, and the record stayed. The retry deleted the restored scan before finding nothing to move.
        for store in stores() {
            let room = try await scannedRoom(in: store)
            _ = try await beginNewScan(room)
            try await store.putBackSetAsideScan(projectID: room.projectID, roomID: room.roomID)

            let back = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))

            XCTAssertNotNil(back, "\(store)")
            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(geometry, room.geometry, "\(store)")
            let map = await store.loadArtifact(.worldMap, projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(map, Data([2]))
            let thumbnail = await store.loadCandidateThumbnail(candidateID: candidateID, projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(thumbnail, Data([9]))
            let record = try await store.loadRoom(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(record.scanStatus, .complete)
        }
    }

    func testAnEmptyFolderLeftByAFailedSettingAsideDoesNotBlockTheRoom() async throws {
        // Review finding 2: the folder was made, the record could not be written, and every later scan of the room
        // failed with "a scan is already set aside".
        let folder = root.appendingPathComponent("empty", isDirectory: true)
        let store = ProjectStore(rootDirectory: folder)
        let room = try await scannedRoom(in: store)
        let maybeFolder = await store.roomDirectoryURL(projectID: room.projectID, roomID: room.roomID)
        let roomFolder = try XCTUnwrap(maybeFolder)
        try FileManager.default.createDirectory(at: roomFolder.appendingPathComponent(SetAsideScanFiles.folder), withIntermediateDirectories: false)

        let setAside = try await PreviousScanHold.setAside(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(60))

        XCTAssertNotNil(setAside)
        let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
        XCTAssertNil(geometry, "the scan is set aside")
    }

    func testASecondScanAgainKeepsTheNewerScanWhenItsDropFailed() async throws {
        // Review finding 3: the new scan was saved, dropping the earlier one failed, and the next Scan Again put the
        // earlier scan back over the newer one.
        for store in stores() {
            let room = try await scannedRoom(in: store)
            _ = try await beginNewScan(room)
            var newer = room.geometry
            newer.capturedAt = now.addingTimeInterval(100)
            try await store.saveGeometry(newer, projectID: room.projectID, roomID: room.roomID)
            _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.roomID, geometry: newer, location: nil, at: now.addingTimeInterval(120))
            // The drop failed: the earlier scan is still set aside.

            let again = try await PreviousScanHold.setAside(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(200))

            XCTAssertEqual(again?.scanCompletedAt, now.addingTimeInterval(120), "the newer scan is the one set aside")
            _ = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(300))
            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(geometry, newer, "\(store)")
        }
    }

    func testTheAirflowOfRenewedVentsIsSetAsideAndComesBack() async throws {
        // Review finding 5: airflow.json kept the renewed vents' arrows in the old scan's frame, and an export wrote them.
        for store in stores() {
            let room = try await scannedRoom(in: store)
            var airflow = AirflowDocument(roomID: room.roomID)
            airflow.estimate = AirflowEstimate(arrows: [], streamlines: [], generatedAt: now)
            try await store.saveAirflow(airflow, projectID: room.projectID)

            _ = try await beginNewScan(room)
            let during = try await store.loadAirflow(projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(during.estimate, "\(store)")
            XCTAssertEqual(during.settings, airflow.settings, "the settings stay")

            _ = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))
            let back = try await store.loadAirflow(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(back.estimate, airflow.estimate, "\(store)")
        }
    }

    func testASettingAsideThatStopsHalfWayLeavesTheScanInPlace() async throws {
        // Review finding 8: a rename that failed in the middle left some files in the folder, and the put back then
        // deleted the ones that were never moved.
        let folder = root.appendingPathComponent("halfway", isDirectory: true)
        let store = ProjectStore(rootDirectory: folder)
        let room = try await scannedRoom(in: store)
        let maybeFolder = await store.roomDirectoryURL(projectID: room.projectID, roomID: room.roomID)
        let roomFolder = try XCTUnwrap(maybeFolder)
        let aside = roomFolder.appendingPathComponent(SetAsideScanFiles.folder, isDirectory: true)
        // The candidate pictures folder moves last; a folder that can't be written to can't be moved to another
        // folder, so that move fails after the room model and the scan's files were moved.
        let thumbnails = roomFolder.appendingPathComponent("candidate-thumbnails", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: thumbnails.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: thumbnails.path) }

        do {
            _ = try await PreviousScanHold.setAside(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(60))
            XCTFail("expected the setting aside to fail")
        } catch {}
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: thumbnails.path)

        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.path), "nothing is left half set aside")
        let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(geometry, room.geometry)
        let map = await store.loadArtifact(.worldMap, projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(map, Data([2]))
    }

    func testAPutBackThatStopsHalfWayKeepsWhatItRestoredWhenDoneAgain() async throws {
        // The line review of 2026-12-16: a put back moved the room model and the scan's files back, then stopped before
        // the vent's picture (the app ended, or a rename failed). The record stays, so the next launch puts back again,
        // and that one found the picture still aside, took the room's scan files for the failed capture's and deleted
        // the scan it had restored.
        let folder = root.appendingPathComponent("putback-halfway", isDirectory: true)
        let store = ProjectStore(rootDirectory: folder)
        let room = try await scannedRoom(in: store)
        _ = try await beginNewScan(room)
        let maybeFolder = await store.roomDirectoryURL(projectID: room.projectID, roomID: room.roomID)
        let photos = try XCTUnwrap(maybeFolder).appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        // A folder that can't be written to takes no picture, so the put back stops after the scan's files.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: photos.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: photos.path) }
        do {
            _ = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))
            XCTFail("expected the put back to stop at the picture")
        } catch {}
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: photos.path)

        let back = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(120))

        XCTAssertNotNil(back)
        let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(geometry, room.geometry, "the room model the first put back restored")
        let map = await store.loadArtifact(.worldMap, projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(map, Data([2]))
        let thumbnail = await store.loadCandidateThumbnail(candidateID: candidateID, projectID: room.projectID, roomID: room.roomID)
        XCTAssertEqual(thumbnail, Data([9]))
        let photoURL = await store.fileURL(relativePath: room.photo.relativePath, projectID: room.projectID, roomID: room.roomID)
        XCTAssertNotNil(photoURL, "the vent's picture is back too")
        let left = await store.setAsideScanRecord(projectID: room.projectID, roomID: room.roomID)
        XCTAssertNil(left)
    }

    func testARecordThatCannotBeReadStillGivesTheFilesBack() async throws {
        // Review finding 13: a record that did not decode hid the scan for good.
        for store in stores() {
            let room = try await scannedRoom(in: store)
            try await store.setAsideScan(photos: [], record: Data("not a record".utf8), projectID: room.projectID, roomID: room.roomID)
            _ = try await ScanRules.removePreviousScan(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(60))

            _ = try await PreviousScanHold.putBack(store: store, projectID: room.projectID, roomID: room.roomID, at: now.addingTimeInterval(90))

            let geometry = try await store.loadGeometry(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(geometry, room.geometry, "\(store)")
            let record = try await store.loadRoom(projectID: room.projectID, roomID: room.roomID)
            XCTAssertEqual(record.scanStatus, .complete, "a room model is a scan")
            let left = await store.setAsideScanRecord(projectID: room.projectID, roomID: room.roomID)
            XCTAssertNil(left)
        }
    }
}
