import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 142: where RoomPlan's walls and floors don't show a lowered part of the ceiling, a vault or a raised part of the
/// floor, the level parts the mesh measured (`RoomLevelParts`) do. Made-up rooms and meshes only.
final class RoomLevelPartsTests: XCTestCase {
    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.6, height: Float = 0.6) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.7, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    /// The standard room: 8 by 6 by 3 m, x -4...4, z -3...3, every wall 3 m tall.
    private func room() throws -> RoomGeometry { try AirflowTestRooms.standardRoom() }

    /// Points every 0.2 m over the rectangle at height `y`.
    private func grid(x: ClosedRange<Float>, z: ClosedRange<Float>, y: Float) -> [SIMD3<Float>] {
        var points: [SIMD3<Float>] = []
        var px = x.lowerBound + 0.1
        while px < x.upperBound {
            var pz = z.lowerBound + 0.1
            while pz < z.upperBound {
                points.append(SIMD3(px, y, pz))
                pz += 0.2
            }
            px += 0.2
        }
        return points
    }

    func testADiffuserInADroppedSectionAwayFromTheWallsIsKeptWithTheMesh() throws {
        // A section dropped to 2.6 m over the middle of the room (x -1...1, z -1...1), the rest of the ceiling at 3 m.
        let dropped = grid(x: -1...1, z: -1...1, y: 2.6)
        let rest = grid(x: -4...4, z: -3...3, y: 3).filter { abs($0.x) > 1 || abs($0.z) > 1 }
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: dropped + rest)
        let diffuser = candidate(at: SIMD3(0.2, 2.59, 0.1), normal: SIMD3(0, -1, 0))
        XCTAssertEqual(try XCTUnwrap(HVACCandidateRoomRules(geometry: try room())).verdict(for: diffuser), .setAside(.notOnARoomSurface), "without the mesh, as before")
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        guard case .kept(let place) = rules.verdict(for: diffuser) else { return XCTFail("kept with the mesh") }
        XCTAssertEqual(place.surface, .ceiling)
        XCTAssertEqual(try XCTUnwrap(rules.spatialContext(for: diffuser).ceilingY), 2.6, accuracy: 0.001)
    }

    func testADiffuserInAVaultOverTheWallTopsIsKeptWithTheMesh() throws {
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: -2...2, z: -3...3, y: 3.6))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        guard case .kept(let place) = rules.verdict(for: candidate(at: SIMD3(0, 3.59, 0), normal: SIMD3(0, -1, 0))) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .ceiling)
    }

    func testTheUndersideOfAHoodIsNoCeiling() throws {
        // A range hood's underside: 0.8 by 0.5 m, 1.7 m up, facing down.
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: 1...1.8, z: -3...(-2.5), y: 1.7))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(1.4, 1.69, -2.75), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.2)), .setAside(.notOnARoomSurface))
    }

    func testASmallDownFacingPatchAroundAVentIsNoCeiling() throws {
        // Something 2.4 m up whose own face is all the mesh shows at that height (a shelf's underside around a grille).
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: -0.4...0.4, z: -0.4...0.4, y: 2.4))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(0, 2.39, 0), normal: SIMD3(0, -1, 0))), .setAside(.notOnARoomSurface))
    }

    func testARegisterOnAPlatformTheMeshMeasuredIsKeptOnTheFloor() throws {
        // A platform 0.35 m high over x 2...4 that RoomPlan didn't report.
        let levels = RoomLevelParts(floorPoints: grid(x: 2...4, z: -3...3, y: 0.35), ceilingPoints: [])
        let register = candidate(at: SIMD3(3, 0.36, 0.5), normal: SIMD3(0, 0.6, 0.3), width: 0.3, height: 0.12)
        XCTAssertEqual(try XCTUnwrap(HVACCandidateRoomRules(geometry: try room())).verdict(for: register), .setAside(.notOnARoomSurface), "without the mesh, as before")
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        guard case .kept(let place) = rules.verdict(for: register) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .floor)
        XCTAssertEqual(try XCTUnwrap(rules.spatialContext(for: register).floorY), 0.35, accuracy: 0.001)
    }

    func testTheTopOfABoxIsNoFloor() throws {
        // A 0.3 m box 0.4 m tall: the mesh's level points at its top cover the box alone.
        let levels = RoomLevelParts(floorPoints: grid(x: -0.2...0.2, z: -0.2...0.2, y: 0.4), ceilingPoints: [])
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(0, 0.41, 0), normal: SIMD3(0, 1, 0), width: 0.3, height: 0.12)), .setAside(.notOnARoomSurface))
    }

    func testAPlatformDoesNotLiftAWallVent() throws {
        // A wall vent low on the east wall, behind the platform's edge: the floor the mesh shows only counts facing up.
        let levels = RoomLevelParts(floorPoints: grid(x: 2...4, z: -3...3, y: 0.35), ceilingPoints: [])
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(), levels: levels))
        guard case .kept(let place) = rules.verdict(for: candidate(at: SIMD3(3.98, 0.6, 0), normal: SIMD3(-1, 0, 0), width: 0.3, height: 0.15)) else { return XCTFail("kept") }
        guard case .wall = place.surface else { return XCTFail("on its wall") }
    }

    // MARK: Taking the parts from the mesh, and the file

    /// One mesh of two triangles making a square of `side` at `y` around (x, z), facing up or down.
    private func square(x: Float, z: Float, y: Float, side: Float, facingUp: Bool) -> LevelPointsMesh {
        let h = side / 2
        let vertices: [SIMD3<Float>] = [SIMD3(x - h, y, z - h), SIMD3(x + h, y, z - h), SIMD3(x + h, y, z + h), SIMD3(x - h, y, z + h)]
        // Counter-clockwise seen from above faces up.
        let faces: [UInt32] = facingUp ? [0, 3, 2, 0, 2, 1] : [0, 1, 2, 0, 2, 3]
        return LevelPointsMesh(transform: matrix_identity_float4x4, vertices: vertices, normals: [], faces: faces)
    }

    func testThePartsAreTakenFromTheMeshFacingUpLowAndFacingDownHigh() throws {
        let meshes = [
            square(x: 0, z: 0, y: 2.6, side: 2, facingUp: false),
            square(x: 2, z: 0, y: 0.35, side: 2, facingUp: true),
            // A table top 0.75 m up is taken like any level face; the rules count it as a floor only if it reaches a wall
            // and is no furniture top (`HVACUnevenRoomReviewTests`).
            square(x: -2, z: 0, y: 0.75, side: 1, facingUp: true),
            // Too high to be a floor, too low to be a ceiling.
            square(x: -2, z: 2, y: 1.5, side: 1, facingUp: true),
            square(x: 2, z: 2, y: 1.5, side: 1, facingUp: false),
        ]
        let parts = try XCTUnwrap(RoomLevelParts.take(from: meshes, room: LevelPointsRoom(floorY: 0)))
        XCTAssertEqual(parts.gridMeters, 0.2)
        XCTAssertEqual(Set(parts.ceilingPoints.map { ($0.y * 100).rounded() }), [260])
        XCTAssertEqual(Set(parts.floorPoints.map { ($0.y * 100).rounded() }), [35, 75])
        XCTAssertEqual(parts.ceilingPoints.count, 100, "2 by 2 m at 0.2 m")
    }

    func testTheFileKeepsTheParts() throws {
        let parts = RoomLevelParts(floorPoints: [SIMD3(1, 0.35, 2)], ceilingPoints: [SIMD3(-1.25, 2.6, 0.5), SIMD3(0, 2.4, 0)])
        let file = LevelPointsFile(savedAt: Date(timeIntervalSince1970: 1_800_000_000), gridMeters: 0.02, points: [SIMD3(0, 0.8, 0)], parts: parts)
        let text = String(decoding: file.encoded(), as: UTF8.self)
        XCTAssertTrue(text.hasSuffix(",\"partsGridMeters\":0.2,\"floorParts\":[[1,0.35,2]],\"ceilingParts\":[[-1.25,2.6,0.5],[0,2.4,0]]}"), text)
        let read = try LevelPointsFile.decode(from: file.encoded())
        XCTAssertEqual(read, file)
        // A file without parts is written as before.
        let plain = LevelPointsFile(savedAt: file.savedAt, gridMeters: 0.02, points: [SIMD3(0, 0.8, 0)])
        XCTAssertTrue(String(decoding: plain.encoded(), as: UTF8.self).hasSuffix("\"points\":[[0,0.8,0]]}"))
        XCTAssertNil(try LevelPointsFile.decode(from: plain.encoded()).parts)
    }

    // MARK: Fix round 2 (review 2, N1 and N3): the parts are labeled once, and a lookup reads a few cells

    func testThePartsAreLabeledOnceAndALookupReadsOnlyTheSpotsOwnCells() throws {
        func index(width: Float, length: Float) throws -> RoomLevelPartsIndex {
            try XCTUnwrap(RoomLevelPartsIndex(RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: -width / 2...width / 2, z: -length / 2...length / 2, y: 3))))
        }
        let small = try index(width: 8, length: 6)
        let large = try index(width: 16, length: 12)
        XCTAssertEqual(small.ceiling.parts.count, 1)
        XCTAssertEqual(try XCTUnwrap(small.ceiling.parts.first).squareMeters, 48, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(large.ceiling.parts.first).squareMeters, 192, accuracy: 0.01)
        // The work of a lookup is the spot's own cells and one around them, whatever the size of the room.
        let spot = SIMD3<Float>(0.1, 2.99, 0.1)
        let looked = small.cells(around: spot, radius: 0.15)
        XCTAssertEqual(looked.count, large.cells(around: spot, radius: 0.15).count)
        XCTAssertLessThanOrEqual(looked.count, 13)
        XCTAssertEqual(large.parts(of: large.ceiling, around: spot, radius: 0.15, from: 2.9, to: 3.1).map(\.squareMeters), [192])
    }

    func testAPartNoSquareOf60CentimetersFitsInIsNarrow() throws {
        let index = try XCTUnwrap(RoomLevelPartsIndex(RoomLevelParts(floorPoints: [], ceilingPoints:
            grid(x: -4...4, z: -3...(-2.6), y: 2.6) + grid(x: -4...4, z: 2.4...3, y: 2.4))))
        let byHeight = Dictionary(uniqueKeysWithValues: index.ceiling.parts.map { (($0.height * 10).rounded(), $0) })
        XCTAssertEqual(byHeight[26]?.isNarrow, true, "0.4 m wide")
        XCTAssertEqual(byHeight[24]?.isNarrow, false, "0.6 m wide")
    }

    /// The line review of 2026-12-16: a damaged level-points file (a number no room reaches, or a grid of almost nothing)
    /// and a damaged vent size are looked up without a crash. Before the fix the cell numbers overflowed and stopped the app.
    func testADamagedFileOrVentSizeIsLookedUpWithoutACrash() throws {
        let index = try XCTUnwrap(RoomLevelPartsIndex(RoomLevelParts(floorPoints: [SIMD3(1e30, 0.1, 0)], ceilingPoints: grid(x: -1...1, z: -1...1, y: 3))))
        XCTAssertTrue(index.floor.parts.isEmpty, "a point no room reaches is no part")
        XCTAssertEqual(index.ceiling.parts.count, 1)
        XCTAssertNil(RoomLevelPartsIndex(RoomLevelParts(gridMeters: 1e-30, floorPoints: [SIMD3(1, 0.1, 1)], ceilingPoints: [])), "a grid of almost nothing")
        XCTAssertEqual(index.cells(around: SIMD3(1e30, 3, 0), radius: 0.15), [], "a spot no room reaches has no cells")
        let wide = index.cells(around: SIMD3(0, 3, 0), radius: 1e30)
        XCTAssertFalse(wide.isEmpty)
        XCTAssertEqual(index.parts(of: index.ceiling, around: SIMD3(0, 3, 0), radius: 1e30, from: 2.9, to: 3.1).count, 1)
    }

}
