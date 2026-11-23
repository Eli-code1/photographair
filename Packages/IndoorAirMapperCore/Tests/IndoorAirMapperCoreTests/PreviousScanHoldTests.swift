import XCTest
@testable import IndoorAirMapperCore

/// Task b119: a new capture of a room keeps the scan before it until the new scan is saved. Eli's
/// basement, build 91 (2026-11-22): a 113 second scan was saved, Scan Again removed it two seconds
/// into the next capture, that capture failed five seconds later, and the room was left with nothing.
final class PreviousScanHoldTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let candidateID = UUID(uuidString: "180D4388-826B-4CC9-90A3-AC7CFDEB1C2E")!

    private func scannedRoom() async throws -> (InMemoryProjectStore, UUID, UUID, RoomGeometry) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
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
        let candidates = try JSONCoding.encoder().encode(HVACCandidatesDocument(
            roomID: roomID, candidates: [], unshownCandidates: [candidate]
        ))
        try await store.saveArtifact(candidates, kind: .hvacCandidates, projectID: projectID, roomID: roomID)
        try await store.saveCandidateThumbnail(Data([9]), candidateID: candidateID, projectID: projectID, roomID: roomID)
        return (store, projectID, roomID, geometry)
    }

    func testARescanThatSavesNothingGivesTheRoomItsScanBack() async throws {
        let (store, projectID, roomID, geometry) = try await scannedRoom()
        let maybeHeld = await PreviousScanHold.hold(store: store, projectID: projectID, roomID: roomID)
        let held = try XCTUnwrap(maybeHeld)
        _ = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: now.addingTimeInterval(60))
        let removed = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        XCTAssertNil(removed)

        try await PreviousScanHold.restore(held, store: store, projectID: projectID, roomID: roomID, at: now.addingTimeInterval(90))

        let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
        XCTAssertEqual(room.scanStatus, .complete)
        XCTAssertEqual(room.geometrySource, .fixture)
        XCTAssertEqual(room.scanCompletedAt, now)
        let restored = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        XCTAssertEqual(restored, geometry)
        let captured = await store.loadArtifact(.capturedRoom, projectID: projectID, roomID: roomID)
        let map = await store.loadArtifact(.worldMap, projectID: projectID, roomID: roomID)
        let alignment = await store.loadArtifact(.scanAlignment, projectID: projectID, roomID: roomID)
        let marks = await store.loadArtifact(.scanMarks, projectID: projectID, roomID: roomID)
        let thumbnail = await store.loadCandidateThumbnail(candidateID: candidateID, projectID: projectID, roomID: roomID)
        XCTAssertEqual(captured, Data([1]))
        XCTAssertEqual(map, Data([2]))
        XCTAssertEqual(alignment, Data([3]))
        XCTAssertEqual(marks, Data([4]))
        XCTAssertEqual(thumbnail, Data([9]))
    }

    func testNothingOfTheFailedCaptureStaysNextToTheScanThatComesBack() async throws {
        let (store, projectID, roomID, _) = try await scannedRoom()
        let maybeHeld = await PreviousScanHold.hold(store: store, projectID: projectID, roomID: roomID)
        let held = try XCTUnwrap(maybeHeld)
        _ = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: now.addingTimeInterval(60))
        // What the new capture wrote before it failed: its own candidates, a picture, a raw scan.
        try await store.saveArtifact(Data([7]), kind: .hvacCandidates, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([8]), kind: .capturedRoomData, projectID: projectID, roomID: roomID)
        let newCandidate = UUID()
        try await store.saveCandidateThumbnail(Data([6]), candidateID: newCandidate, projectID: projectID, roomID: roomID)

        try await PreviousScanHold.restore(held, store: store, projectID: projectID, roomID: roomID, at: now.addingTimeInterval(90))

        let candidates = await store.loadArtifact(.hvacCandidates, projectID: projectID, roomID: roomID)
        let rawData = await store.loadArtifact(.capturedRoomData, projectID: projectID, roomID: roomID)
        let newThumbnail = await store.loadCandidateThumbnail(candidateID: newCandidate, projectID: projectID, roomID: roomID)
        XCTAssertEqual(candidates, held.artifacts[.hvacCandidates])
        XCTAssertNotNil(candidates)
        XCTAssertNil(rawData, "the scan before had no raw data, so none of the failed capture's may stay")
        XCTAssertNil(newThumbnail)
    }

    func testARoomNeverScannedHasNothingToHold() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let held = await PreviousScanHold.hold(store: store, projectID: projectID, roomID: roomID)
        XCTAssertNil(held)
    }

    func testWhatTheUserEnteredInTheMeantimeStays() async throws {
        let (store, projectID, roomID, _) = try await scannedRoom()
        let maybeHeld = await PreviousScanHold.hold(store: store, projectID: projectID, roomID: roomID)
        let held = try XCTUnwrap(maybeHeld)
        _ = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: now.addingTimeInterval(60))
        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { $0.name = "Basement east" }

        try await PreviousScanHold.restore(held, store: store, projectID: projectID, roomID: roomID, at: now.addingTimeInterval(90))

        let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
        XCTAssertEqual(room.name, "Basement east")
        XCTAssertEqual(room.scanStatus, .complete)
    }
}
