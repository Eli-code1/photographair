import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 33b: the answers the owner gave before the answers file existed count. On the first
/// launch the rooms on the iPad are read once and an entry is written for every confirmed and
/// rejected candidate and every vent placed by hand. Done once, never twice, never changes a room.
final class HVACAnswerTakeOverTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func vent(_ type: HVACType, _ method: DetectionMethod, at position: SIMD3<Float>, normal: SIMD3<Float>, created: Date) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type, transform: try SpatialTransform.planeAligned(center: position, normal: normal), widthMeters: 0.42, heightMeters: 0.11,
            surfaceNormal: CodableVector3(normal), detectionMethod: method, detectionScore: method == .manual ? nil : 60, userConfirmed: true,
            createdAt: created, updatedAt: created,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: method == .manual ? .manual : .visionRectangle, estimated: false)
        )
    }

    /// Three rooms: one with a confirmed vent and a vent placed by hand, one with two rejections
    /// (one written before the rejection kept its candidate), and one with nothing.
    private func makeStore() async throws -> (InMemoryProjectStore, [UUID], [RoomAnnotations]) {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Lab", date: start))
        var roomIDs: [UUID] = []
        var saved: [RoomAnnotations] = []
        for name in ["Room A", "Room B", "Room C"] {
            let room = try await store.createRoom(projectID: project.id, name: name)
            roomIDs.append(room.id)
        }
        var a = RoomAnnotations(roomID: roomIDs[0])
        a.hvac = [
            try vent(.supply, .visionAutomatic, at: SIMD3(1, 0.01, 1), normal: SIMD3(0, 1, 0), created: start.addingTimeInterval(10)),
            try vent(.returnAir, .manual, at: SIMD3(-1, 2.2, -2.99), normal: SIMD3(0, 0, 1), created: start.addingTimeInterval(20)),
        ]
        var b = RoomAnnotations(roomID: roomIDs[1])
        let seen = HVACCandidate(center: CodableVector3(x: 0, y: 2.9, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.6, heightMeters: 0.6,
                                 observationCount: 5, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.01, meanGrilleScore: 0.2, firstSeen: 0, lastSeen: 1, status: .stable)
        b.rejectedHVACCandidates = [
            RejectedHVACCandidate(rejecting: seen, scanCompletedAt: nil, at: start.addingTimeInterval(30)),
            RejectedHVACCandidate(center: CodableVector3(x: 2, y: 1, z: 0), widthMeters: 0.3, heightMeters: 0.2, rejectedAt: start.addingTimeInterval(40)),
        ]
        for annotations in [a, b] {
            try await store.saveAnnotations(annotations, projectID: project.id)
        }
        saved = [a, b, RoomAnnotations(roomID: roomIDs[2])]
        return (store, roomIDs, saved)
    }

    func testEveryEarlierAnswerIsTakenOverOnce() async throws {
        let (store, roomIDs, _) = try await makeStore()
        let first = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start.addingTimeInterval(1000))
        XCTAssertEqual(first, .takenOver(4))
        var log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.count, 4)
        XCTAssertTrue(log.entries.allSatisfy { $0.takenOverFromBefore == true })
        XCTAssertEqual(log.takenOverCount, 4)
        XCTAssertNotNil(log.takenOverAt)
        XCTAssertEqual(log.entries.map(\.outcome).sorted { $0.rawValue < $1.rawValue }, [.addedByHand, .confirmed, .rejected, .rejected])
        XCTAssertEqual(Set(log.entries.map(\.roomID)), Set(roomIDs.prefix(2)))
        // The date of the answer: when the vent was saved or the candidate rejected.
        XCTAssertEqual(log.entries.first { $0.outcome == .confirmed }?.date, start.addingTimeInterval(10))
        XCTAssertEqual(log.entries.first { $0.outcome == .addedByHand }?.assignedType, .returnAir)
        let rejectedWithCandidate = log.entries.first { $0.outcome == .rejected && $0.date == start.addingTimeInterval(30) }
        XCTAssertEqual(rejectedWithCandidate?.facts.grilleScore, 0.2, "the candidate kept with the rejection gives its values")

        let second = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start.addingTimeInterval(2000))
        XCTAssertEqual(second, .alreadyDone)
        log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.count, 4, "never done twice")
    }

    func testTheRoomsAreNotChanged() async throws {
        let (store, _, saved) = try await makeStore()
        let projectID = try await store.listProjects()[0].project.id
        _ = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start.addingTimeInterval(1000))
        for annotations in saved {
            let after = try await store.loadAnnotations(projectID: projectID, roomID: annotations.roomID)
            XCTAssertEqual(after, annotations)
        }
    }

    /// Answers kept since task 33 are also in the rooms; they are not taken over a second time.
    func testAnswersAlreadyKeptAreNotTakenOverAgain() async throws {
        let (store, roomIDs, saved) = try await makeStore()
        let projectID = try await store.listProjects()[0].project.id
        let confirmed = try XCTUnwrap(saved[0].hvac.first)
        try await store.appendHVACAnswer(HVACAnswerEntry(date: confirmed.createdAt.addingTimeInterval(2), projectID: projectID, roomID: roomIDs[0], outcome: .confirmed, assignedType: .supply, facts: HVACAnswerFacts(surfaceContext: .floor)))
        let result = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start.addingTimeInterval(1000))
        XCTAssertEqual(result, .takenOver(3))
        let count = try await store.loadHVACAnswerLog().entries.count
        XCTAssertEqual(count, 4)
    }

    func testSettingsSaysHowManyAnswersWereTakenOver() async throws {
        let (store, _, _) = try await makeStore()
        _ = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start.addingTimeInterval(1000))
        let summary = HVACAnswerSummary(log: try await store.loadHVACAnswerLog())
        XCTAssertEqual(summary.takenOverCount, 4)
        XCTAssertEqual(HVACAnswerText.takenOver(4), "4 answers were taken over from before this version of the app.")
    }

    func testAStoreWithNoRoomsIsMarkedDone() async throws {
        let store = InMemoryProjectStore()
        let result = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start)
        XCTAssertEqual(result, .takenOver(0))
        let again = await HVACAnswerTakeOver.runIfNeeded(store: store, now: start)
        XCTAssertEqual(again, .alreadyDone)
    }
}
