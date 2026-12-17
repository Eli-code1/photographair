import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 36, section 5: a vent added by hand finds what the app saw there. The owner added three
/// vents by hand that the app had seen (one 154 times).
final class HVACSeenCandidateTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func candidate(at center: SIMD3<Float>, width: Float = 0.31, height: Float = 0.07, status: HVACCandidateStatus = .stable, widthDirection: SIMD3<Float>? = SIMD3(1, 0, 0)) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(x: 0, y: 0.62, z: 0.78), widthMeters: width, heightMeters: height,
            observationCount: 154, positionSpreadMeters: 0.05, meanPlaneFitErrorMeters: 0.01, meanGrilleScore: 0.46,
            firstSeen: 0, lastSeen: 60, status: status, widthDirection: widthDirection.map(CodableVector3.init)
        )
    }

    func testTheNearestCandidateWithinHalfAMeterIsFoundShownOrNot() {
        let tap = SIMD3<Float>(0.5, 0.0, -1.4)
        let near = candidate(at: tap + SIMD3(0.1, 0.07, 0), status: .seenNotShown)
        let further = candidate(at: tap + SIMD3(0.4, 0.07, 0))
        XCTAssertEqual(HVACSeenCandidateFinder.candidate(near: tap, among: [further, near])?.id, near.id)
        XCTAssertNil(HVACSeenCandidateFinder.candidate(near: tap, among: [candidate(at: tap + SIMD3(0.6, 0, 0))]))
        XCTAssertNil(HVACSeenCandidateFinder.candidate(near: tap, among: []))
    }

    /// A part of the register seen on its own is nearer, but its size would be wrong.
    func testACandidateOfAVentsSizeIsPreferredOverANearerTinyOne() {
        let tap = SIMD3<Float>(0.5, 0.0, -1.4)
        let part = candidate(at: tap + SIMD3(0.02, 0.07, 0), width: 0.05, height: 0.05, status: .seenNotShown)
        let register = candidate(at: tap + SIMD3(0.12, 0.07, 0))
        XCTAssertEqual(HVACSeenCandidateFinder.candidate(near: tap, among: [part, register])?.id, register.id)
        XCTAssertEqual(HVACSeenCandidateFinder.candidate(near: tap, among: [part])?.id, part.id)
    }

    /// The vent stays where the user put it, in the plane the user's tap measured, and takes the
    /// app's size, turned along the edge the app measured the width on.
    func testTheAppsSizeIsTakenAtTheUsersPlace() throws {
        let tap = SIMD3<Float>(0.5, 0.0, -1.4)
        let register = candidate(at: tap + SIMD3(0.1, 0.07, 0))
        let rectangle = try XCTUnwrap(HVACSeenCandidateFinder.rectangle(of: register, at: tap, surfaceNormal: SIMD3(0, 1, 0)))
        XCTAssertEqual(rectangle.widthMeters, 0.31, accuracy: 1e-5)
        XCTAssertEqual(rectangle.heightMeters, 0.07, accuracy: 1e-5)
        XCTAssertEqual(rectangle.center, tap)
        let matrix = rectangle.transform.simdMatrix
        XCTAssertEqual(abs(matrix.columns.0.x), 1, accuracy: 1e-4, "local X along the register")
        XCTAssertEqual(matrix.columns.2.y, 1, accuracy: 1e-4, "local Z is the floor's normal, not the slanted one")
    }

    func testTheOfferText() {
        XCTAssertEqual(HVACSeenCandidateText.question, "The app saw this here. Use its picture and size?")
    }

    func testAVentAddedByHandCanKeepTheAppsPictureAsItsReferencePicture() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Lab", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Room B")
        let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
        let vent = try await editor.addManualHVAC(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(0.5, 0, -1.4), normal: SIMD3(0, 1, 0)),
            surfaceNormal: SIMD3(0, 1, 0), widthMeters: 0.31, heightMeters: 0.07, trackingQuality: .normal, now: date,
            referencePhoto: HVACReferencePhoto(data: Data([0xFF, 0xD8, 0xFF]), fileExtension: "jpg")
        )
        let saved = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        let photo = try XCTUnwrap(saved.photos.first)
        XCTAssertEqual(vent.referencePhotoID, photo.id)
        XCTAssertEqual(photo.category, .hvac)
        XCTAssertEqual(vent.sizeSource, .measuredByApp)
    }

    /// Yes records the answer as confirmed: the app had found the vent.
    func testUsingWhatTheAppSawIsRecordedAsConfirmed() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Lab", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Room B")
        let register = candidate(at: SIMD3(0.5, 0.07, -1.4), status: .seenNotShown)
        let outcome = await HVACAnswerRecording.recordUsedSeenCandidate(register, type: .supply, store: store, projectID: project.id, roomID: room.id, date: date)
        XCTAssertEqual(outcome, .recorded)
        let log = try await store.loadHVACAnswerLog()
        let entry = try XCTUnwrap(log.entries.first)
        XCTAssertEqual(entry.outcome, .confirmed)
        XCTAssertEqual(entry.assignedType, .supply)
        XCTAssertEqual(entry.candidateID, register.id)
    }
}
