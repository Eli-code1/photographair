import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// The vent bug hunt of build 96 (bughunt-vents.md), one section per bug. A made-up room 4 by 3 by 2.5 m (walls at
/// x = -2 and 2, z = -1.5 and 1.5, the floor at y = 0); the owner's rooms never enter the repository.
final class VentBugHuntTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let intoRoom = SIMD3<Float>(1, 0, 0)
    private let up = SIMD3<Float>(0, 1, 0)
    private let wallX: Float = -2
    private var geometry: RoomGeometry?

    private func room() throws -> RoomGeometry {
        if let geometry { return geometry }
        let made = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date)
        geometry = made
        return made
    }

    private func westWall() throws -> RoomSurface {
        try XCTUnwrap(try room().surfaces.first { $0.kind == .wall && abs($0.transform.position.x - wallX) < 0.01 })
    }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.30, height: Float = 0.12) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 8, positionSpreadMeters: 0.03,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 0, y: 0, z: 1)
        )
    }

    /// Seen only as vent model boxes, each laid on its center hit: its facing is not trusted.
    private func onCenterHits(_ made: HVACCandidate) -> HVACCandidate {
        var made = made
        made.source = .detector
        made.seenByDetector = made.observationCount
        made.boxSource = .detectorPlane
        made.centerHitSightings = made.observationCount
        return made
    }

    /// Its facing measured by the depth inside its boxes (task 87), every view alike.
    private func measuredByDepth(_ made: HVACCandidate) -> HVACCandidate {
        var made = onCenterHits(made)
        made.cornerNormal = made.normal
        made.cornerSightings = made.observationCount
        made.cornerAgreement = 1
        made.depthPlaneSightings = made.observationCount
        return made
    }

    private func verdict(_ candidate: HVACCandidate) throws -> HVACCandidateRoomVerdict {
        try XCTUnwrap(HVACCandidateRoomRules(geometry: try room())).verdict(for: candidate)
    }

    // MARK: 1. A low wall vent near the floor: a measured facing decides, a center hit keeps task 65's rule

    /// A return low in the wall, 8 cm up and 14 cm out from the wall (the face of a baseboard register stands out),
    /// its level facing measured by depth: on the foot of that wall, facing the room. Before, a wall more than 10 cm
    /// away was not found, so it was laid flat on the floor.
    func testALevelFacingMeasuredNearTheFloorPutsTheVentOnTheWallFoot() throws {
        for (meters, height) in [(Float(0.14), Float(0.08)), (0.19, 0.08), (0.12, 0.20)] {
            let low = measuredByDepth(candidate(at: SIMD3(wallX + meters, height, 0.4), normal: intoRoom))
            guard case .kept(let place) = try verdict(low) else { return XCTFail("kept, \(meters) m out") }
            XCTAssertEqual(place.surface, .wall(try westWall().id), "\(meters) m out, \(height) m up")
            XCTAssertEqual(simd_distance(place.normal.simd, intoRoom), 0, accuracy: 1e-4)
        }
        // Past task 65's 20 cm reach it is not at that wall.
        let far = measuredByDepth(candidate(at: SIMD3(wallX + 0.24, 0.08, 0.4), normal: intoRoom))
        if case .kept(let place) = try verdict(far) { XCTAssertEqual(place.surface, .floor, "beyond the reach, as before") }
    }

    /// The controller's ruling: a real floor register must not move to the wall, and a center hit cannot tell one
    /// from a low wall vent (review C's register read 9.4 cm up from its center hit), so center hits keep task 65's
    /// rule: on the floor, as before.
    func testACenterHitNearTheFloorKeepsTaskSixtyFivesRule() throws {
        let level = onCenterHits(candidate(at: SIMD3(wallX + 0.14, 0.08, 0.4), normal: intoRoom))
        guard case .kept(let place) = try verdict(level) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .floor, "a center hit 14 cm out, as before")
        let up = onCenterHits(candidate(at: SIMD3(wallX + 0.05, 0.094, 0.4), normal: SIMD3(0.737, 0.674, 0.05)))
        guard case .kept(let register) = try verdict(up) else { return XCTFail("kept") }
        XCTAssertEqual(register.surface, .floor, "review C's floor register stays on the floor")
    }
}
