import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b119: a vent the person tapped during the scan is a vent, whatever the rules for offering
/// candidates say. The owner's basement, build 91 (2026-11-22): they tapped an outline and answered Not Sure;
/// the trained detector had it at 0.98, facing down, 0.26 m under the ceiling (a register on the
/// underside of a duct). At the end of the scan it was set aside as not on a room surface, so it was
/// never listed and never kept. Made-up room with that case's numbers: 4 by 3 m, 2.5 m high.
final class HVACMarkedCandidateTests: XCTestCase {
    private func room() throws -> RoomGeometry {
        RoomGeometry(
            source: .fixture,
            surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5),
            objects: [],
            capturedAt: AirflowTestRooms.date
        )
    }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.17, height: Float = 0.12,
                           sightings: Int = 7, status: HVACCandidateStatus = .stable) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.01,
            meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.13, firstSeen: 0, lastSeen: 3, status: status
        )
    }

    private lazy var ductRegister = candidate(at: SIMD3(-0.4, 2.24, 0.3), normal: SIMD3(0, -1, 0))

    func testTheDuctRegisterIsSetAsideWhenNobodyTappedIt() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
        let selection = HVACCandidateSelection.select([ductRegister], rules: rules)
        XCTAssertEqual(selection.kept, [])
        XCTAssertEqual(selection.setAside.map(\.reason), [.notOnARoomSurface])
    }

    func testATappedCandidateIsKeptWhereTheRoomRulesWouldSetItAside() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
        let selection = HVACCandidateSelection.select([ductRegister], rules: rules, marked: [ductRegister.id])
        XCTAssertEqual(selection.kept.map(\.id), [ductRegister.id])
        XCTAssertEqual(selection.setAside, [])
    }

    func testATappedCandidateIsKeptWhateverItsSize() {
        let small = candidate(at: SIMD3(0, 1.2, -1.5), normal: SIMD3(0, 0, 1), width: 0.03, height: 0.02)
        let selection = HVACCandidateSelection.select([small], rules: nil, marked: [small.id])
        XCTAssertEqual(selection.kept.map(\.id), [small.id])
    }

    func testATappedCandidateIsNeverJoinedIntoAnother() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
        let seenMore = candidate(at: SIMD3(1.0, 2.5, 0.3), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.3, sightings: 40)
        let tapped = candidate(at: SIMD3(1.05, 2.5, 0.32), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.3, sightings: 6)
        let selection = HVACCandidateSelection.select([seenMore, tapped], rules: rules, marked: [tapped.id])
        XCTAssertTrue(selection.kept.contains { $0.id == tapped.id })
    }

    func testTheListOffersATappedCandidateTheSaveSetAsideAndKeepsItAsAVentWithUnknownAir() throws {
        var setAside = ductRegister
        setAside.status = .seenNotShown
        setAside.setAsideReason = .notOnARoomSurface
        let mark = HVACScanMark(candidateID: setAside.id, markedAt: AirflowTestRooms.date, answer: .cannotTell)
        let list = HVACCandidateListBuilder.build(
            candidates: [setAside], context: RoomSpatialContext(), annotations: RoomAnnotations(roomID: UUID()),
            geometry: try room(), marked: [setAside.id]
        )
        let kept = HVACScanMarks.keptAsTheyWere(list, marks: [mark])
        XCTAssertEqual(kept.map(\.row.id), [setAside.id])
        XCTAssertEqual(kept.first?.type, .unknown)
        XCTAssertEqual(kept.first?.airAnswer, .cannotTell)
    }

    func testTheFileKeepsATappedCandidateWithTheShownOnes() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
        let contents = HVACCandidateFileContents.make(
            published: [ductRegister], notStable: [], carriedUnshown: [], rules: rules, marked: [ductRegister.id]
        )
        XCTAssertEqual(contents.shown.map(\.id), [ductRegister.id])
        XCTAssertEqual(contents.unshown, [])
    }
}
