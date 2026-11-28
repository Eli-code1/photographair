import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 129 (F1 of the AR testing plan): the measured points of level surfaces saved at the end of a scan, for the
/// offline check that RoomPlan's furniture box agrees with the real top (C5). All meshes here are made up.
final class LevelPointsTests: XCTestCase {
    private let floorY: Float = -1.2

    /// A flat rectangle at `height` above the floor, as two faces, counter-clockwise seen from above.
    private func top(x: ClosedRange<Float>, z: ClosedRange<Float>, height: Float, normals: Bool = true,
                     transform: simd_float4x4 = matrix_identity_float4x4) -> LevelPointsMesh {
        let y = floorY + height
        let vertices: [SIMD3<Float>] = [
            SIMD3(x.lowerBound, y, z.upperBound), SIMD3(x.upperBound, y, z.upperBound),
            SIMD3(x.upperBound, y, z.lowerBound), SIMD3(x.lowerBound, y, z.lowerBound),
        ]
        return LevelPointsMesh(
            transform: transform, vertices: vertices,
            normals: normals ? Array(repeating: SIMD3(0, 1, 0), count: 4) : [],
            faces: [0, 1, 2, 0, 2, 3]
        )
    }

    private func tilted(degrees: Float, height: Float) -> LevelPointsMesh {
        let angle = degrees * .pi / 180
        let rotation = simd_float4x4(simd_quatf(angle: angle, axis: SIMD3(1, 0, 0)))
        var translated = rotation
        translated.columns.3 = SIMD4(0, floorY + height, 0, 1)
        var mesh = top(x: -0.5...0.5, z: -0.5...0.5, height: 0, transform: translated)
        mesh.vertices = mesh.vertices.map { SIMD3($0.x, 0, $0.z) }
        return mesh
    }

    // MARK: - The file and where it lives

    func testTheFileIsARoomFileThatANewScanRemovesAndSetsAside() async throws {
        XCTAssertEqual(RoomArtifact.levelPoints.fileName, "level-points.json")
        XCTAssertTrue(SetAsideScanFiles.artifacts.contains(.levelPoints), "it is in the frame of its scan, so it goes aside with it")
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date(timeIntervalSince1970: 0)))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        try await store.saveArtifact(Data("{}".utf8), kind: .levelPoints, projectID: project.id, roomID: room.id)
        _ = try await ScanRules.removePreviousScan(store: store, projectID: project.id, roomID: room.id, at: Date(timeIntervalSince1970: 10))
        let left = await store.loadArtifact(.levelPoints, projectID: project.id, roomID: room.id)
        XCTAssertNil(left, "a new scan has a new frame, so the points of the scan before go")
    }

    // MARK: - Which faces count

    func testOnlyFacesThatPointUpWithinTenDegreesAreLevel() {
        XCTAssertTrue(LevelPoints.isLevel(normal: SIMD3(0, 1, 0)))
        XCTAssertTrue(LevelPoints.isLevel(normal: SIMD3(0, 3, 0)), "the length of the normal does not matter")
        let nine = 9 * Float.pi / 180, eleven = 11 * Float.pi / 180
        XCTAssertTrue(LevelPoints.isLevel(normal: SIMD3(sin(nine), cos(nine), 0)))
        XCTAssertFalse(LevelPoints.isLevel(normal: SIMD3(sin(eleven), cos(eleven), 0)))
        XCTAssertFalse(LevelPoints.isLevel(normal: SIMD3(0, -1, 0)), "the underside of a shelf is not a top")
        XCTAssertFalse(LevelPoints.isLevel(normal: SIMD3(1, 0, 0)))
        XCTAssertFalse(LevelPoints.isLevel(normal: .zero))
        XCTAssertFalse(LevelPoints.isLevel(normal: SIMD3(.nan, 1, 0)))
    }

    func testATableTopGivesPointsOnATwoCentimeterGridAtItsHeight() {
        let take = LevelPoints.take(from: [top(x: 0...1, z: 0...0.5, height: 0.75)], floorY: floorY)
        XCTAssertEqual(take.gridMeters, 0.02)
        XCTAssertEqual(take.points.count, 50 * 25)
        XCTAssertEqual(take.faceCount, 2)
        XCTAssertEqual(take.levelFaceCount, 2)
        for point in take.points {
            XCTAssertEqual(point.y, floorY + 0.75, accuracy: 0.0001)
            XCTAssertTrue((0...1).contains(point.x) && (0...0.5).contains(point.z), "\(point)")
        }
        let xs = Set(take.points.map { Int(($0.x * 1000).rounded()) })
        XCTAssertEqual(xs.count, 50)
        XCTAssertTrue(xs.contains(10) && xs.contains(30) && xs.contains(990), "cell middles: \(xs.sorted().prefix(4))")
    }

    func testOnlyTheBandFromThirtyCentimetersToOneSixtyAboveTheFloorIsKept() {
        let meshes = [
            top(x: 0...0.2, z: 0...0.2, height: 0),       // the floor
            top(x: 0...0.2, z: 0...0.2, height: 0.29),    // just under the band
            top(x: 1...1.2, z: 0...0.2, height: 0.3),     // the lowest top kept
            top(x: 2...2.2, z: 0...0.2, height: 1.6),     // the highest top kept
            top(x: 3...3.2, z: 0...0.2, height: 1.61),    // just over it
            top(x: 4...4.2, z: 0...0.2, height: 2.4),     // a cupboard's top
        ]
        let take = LevelPoints.take(from: meshes, floorY: floorY)
        XCTAssertEqual(take.points.count, 2 * 100)
        XCTAssertEqual(Set(take.points.map { Int(($0.x).rounded(.down)) }), [1, 2])
        XCTAssertEqual(take.faceCount, 12)
    }

    func testWallsSlopesAndUndersidesGiveNoPoints() {
        let wall = LevelPointsMesh(
            transform: matrix_identity_float4x4,
            vertices: [SIMD3(0, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 0.5, 0), SIMD3(0, 0.5, 0)],
            normals: Array(repeating: SIMD3(0, 0, 1), count: 4), faces: [0, 1, 2, 0, 2, 3]
        )
        var underside = top(x: 0...0.5, z: 0...0.5, height: 1.0)
        underside.normals = Array(repeating: SIMD3(0, -1, 0), count: 4)
        let take = LevelPoints.take(from: [wall, underside, tilted(degrees: 15, height: 0.8)], floorY: floorY)
        XCTAssertEqual(take.points, [])
        XCTAssertEqual(take.levelFaceCount, 0)
        XCTAssertGreaterThan(LevelPoints.take(from: [tilted(degrees: 8, height: 0.8)], floorY: floorY).points.count, 2000,
                             "a top tilted under ten degrees counts")
    }

    func testTheVertexNormalsSayWhichSideIsUpWhateverTheWinding() {
        var clockwise = top(x: 0...0.2, z: 0...0.2, height: 0.8)
        clockwise.faces = [0, 2, 1, 0, 3, 2]
        XCTAssertEqual(LevelPoints.take(from: [clockwise], floorY: floorY).points.count, 100)
        // Without normals the winding decides: counter-clockwise seen from above is up.
        XCTAssertEqual(LevelPoints.take(from: [top(x: 0...0.2, z: 0...0.2, height: 0.8, normals: false)], floorY: floorY).points.count, 100)
        clockwise.normals = []
        XCTAssertEqual(LevelPoints.take(from: [clockwise], floorY: floorY).points.count, 0)
    }

    func testTheAnchorsTransformPutsThePointsInTheWorld() {
        var transform = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)))
        transform.columns.3 = SIMD4(5, 0.2, -3, 1)
        var mesh = top(x: 0...0.2, z: 0...0.1, height: 0, transform: transform)
        mesh.vertices = mesh.vertices.map { SIMD3($0.x, 0, $0.z) }
        let take = LevelPoints.take(from: [mesh], floorY: floorY)
        XCTAssertEqual(take.points.count, 50)
        for point in take.points {
            XCTAssertEqual(point.y, 0.2, accuracy: 0.0001)
            // Turned a quarter about up: local x runs along world -z, local z along world x.
            XCTAssertTrue((5...5.1).contains(point.x) && (-3.2 ... -3).contains(point.z), "\(point)")
        }
    }

    func testATopSeenInTwoAnchorsIsKeptOnce() {
        let once = LevelPoints.take(from: [top(x: 0...0.6, z: 0...0.4, height: 0.9)], floorY: floorY)
        let twice = LevelPoints.take(from: [top(x: 0...0.6, z: 0...0.4, height: 0.9), top(x: 0...0.6, z: 0...0.4, height: 0.905)], floorY: floorY)
        XCTAssertEqual(twice.points.count, once.points.count)
        // A shelf over a desk in the same spot keeps both.
        let stacked = LevelPoints.take(from: [top(x: 0...0.6, z: 0...0.4, height: 0.9), top(x: 0...0.6, z: 0...0.4, height: 1.4)], floorY: floorY)
        XCTAssertEqual(stacked.points.count, 2 * once.points.count)
    }

    func testAFaceSmallerThanACellStillGivesItsMiddle() {
        let y = floorY + 1
        let tiny = LevelPointsMesh(
            transform: matrix_identity_float4x4,
            vertices: [SIMD3(0.001, y, 0.009), SIMD3(0.009, y, 0.009), SIMD3(0.005, y, 0.002)],
            normals: [], faces: [0, 1, 2]
        )
        let take = LevelPoints.take(from: [tiny], floorY: floorY)
        XCTAssertEqual(take.points.count, 1)
        XCTAssertEqual(take.points.first?.x ?? 0, 0.005, accuracy: 0.0001)
    }

    func testBrokenFacesAreSkipped() {
        let y = floorY + 1
        let broken = LevelPointsMesh(
            transform: matrix_identity_float4x4,
            vertices: [SIMD3(0, y, 0.1), SIMD3(0.1, y, 0.1), SIMD3(0.1, y, 0), SIMD3(.nan, y, 0), SIMD3(0.2, y, 0.2)],
            normals: [], faces: [0, 1, 3, 0, 1, 9, 0, 0, 1, 4, 4, 4, 0, 1]
        )
        let take = LevelPoints.take(from: [broken], floorY: floorY)
        XCTAssertEqual(take.points, [])
        XCTAssertEqual(take.faceCount, 4, "whole faces only; the two indices left over are no face")
    }

    func testARoomWithMoreTopsThanTheFileHoldsGetsACoarserGrid() {
        let take = LevelPoints.take(from: [top(x: 0...4, z: 0...4, height: 0.75)], floorY: floorY)
        XCTAssertEqual(take.gridMeters, 0.03, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(take.points.count, LevelPoints.mostPoints)
        XCTAssertGreaterThan(take.points.count, 15_000)
    }

    // MARK: - The file's coding

    func testTheFileHasTheAgreedKeysAndMillimeterNumbers() throws {
        let savedAt = Date(timeIntervalSince1970: 1_795_000_000)
        let file = LevelPointsFile(savedAt: savedAt, points: [SIMD3(1.23456, -0.45, 2), SIMD3(-0.0004, 0.0006, -12.5)])
        let data = file.encoded()
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertEqual(text, #"{"version":1,"savedAt":"2026-11-18T11:06:40Z","points":[[1.235,-0.45,2],[0,0.001,-12.5]]}"#)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "savedAt", "points"])
        let back = try LevelPointsFile.decode(from: data)
        XCTAssertEqual(back.version, 1)
        XCTAssertEqual(back.savedAt, savedAt)
        XCTAssertEqual(back.points.count, 2)
        XCTAssertEqual(back.points[0].x, 1.235, accuracy: 0.00001)
        XCTAssertEqual(back.points[1].z, -12.5, accuracy: 0.00001)
    }

    func testAFileThatIsNotPointsIsRefused() {
        XCTAssertThrowsError(try LevelPointsFile.decode(from: Data(#"{"version":1,"savedAt":"2026-11-18T11:06:40Z","points":[[1,2]]}"#.utf8)))
        XCTAssertThrowsError(try LevelPointsFile.decode(from: Data(#"{"version":1,"points":[]}"#.utf8)))
        XCTAssertThrowsError(try LevelPointsFile.decode(from: Data("not json".utf8)))
    }

    func testATypicalRoomStaysAFewHundredKilobytes() {
        // About six square meters of tops: two desks, a table, a counter and a sill.
        let meshes = [
            top(x: 0...1.6, z: 0...0.8, height: 0.74), top(x: 2...3.6, z: 0...0.8, height: 0.74),
            top(x: 0...1.8, z: 2...2.9, height: 0.76), top(x: -2...0.4, z: 4...4.6, height: 0.91),
            top(x: 4...6, z: -1 ... -0.76, height: 0.85),
        ]
        let take = LevelPoints.take(from: meshes, floorY: floorY)
        let bytes = LevelPointsFile(savedAt: Date(timeIntervalSince1970: 0), points: take.points).encoded().count
        XCTAssertEqual(take.gridMeters, 0.02)
        XCTAssertGreaterThan(bytes, 200_000)
        XCTAssertLessThan(bytes, 400_000, "\(take.points.count) points, \(bytes) bytes")
        let most = (0..<LevelPoints.mostPoints).map { SIMD3<Float>(Float($0) * -0.001 - 3.333, -0.456, -4.321) }
        XCTAssertLessThan(LevelPointsFile(savedAt: Date(timeIntervalSince1970: 0), points: most).encoded().count, 650_000)
    }

    // MARK: - When the points are saved

    func testOnlyTheSessionOfTheScanWithItsPlaceHeldAndAMeshSaves() {
        XCTAssertNil(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, meshAnchorCount: 3))
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .comeBack, frameHeld: true, meshAnchorCount: 3), .comeBackKeepsTheScanPoints)
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: false, meshAnchorCount: 3), .positionNotHeld)
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, meshAnchorCount: 0), .noMesh)
        XCTAssertNil(LevelPointsSaveRule.skipAfterTaking(pointCount: 10, savedPointCount: nil))
        XCTAssertNil(LevelPointsSaveRule.skipAfterTaking(pointCount: 10, savedPointCount: 10), "the newer mesh wins a tie")
        XCTAssertEqual(LevelPointsSaveRule.skipAfterTaking(pointCount: 9, savedPointCount: 10), .fewerThanSaved)
        XCTAssertEqual(LevelPointsSaveRule.skipAfterTaking(pointCount: 0, savedPointCount: nil), .noLevelSurface)
        XCTAssertEqual(LevelPointsSaveRule.skipLine(.noMesh, moment: .endOfScan, meshAnchorCount: 0),
                       "scan level points not saved: reason=noMesh moment=endOfScan meshAnchors=0")
    }

    private func makeRoom(geometry: Bool = true) async throws -> (InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date(timeIntervalSince1970: 0)))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        if geometry {
            try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)
        }
        return (store, project.id, room.id)
    }

    private func floor(of store: InMemoryProjectStore, _ projectID: UUID, _ roomID: UUID) async throws -> Float {
        let geometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        return try XCTUnwrap(geometry?.floorY)
    }

    func testSavingWritesTheFileAndSaysSoInOneLine() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let mesh = top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.8)
        let line = await LevelPointsSaving.save(
            [mesh], meshAnchorCount: 1, moment: .endOfScan, store: store, projectID: projectID, roomID: roomID,
            at: Date(timeIntervalSince1970: 1_795_000_000), mainThreadSeconds: 0.004, stillCurrent: { true }
        )
        let saved = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        let file = try XCTUnwrap(saved)
        XCTAssertEqual(file.points.count, 100)
        let bytes = file.encoded().count
        XCTAssertTrue(line.hasPrefix("scan level points saved count=100 bytes=\(bytes) ms="), line)
        XCTAssertTrue(line.contains(" mainMs=4 moment=endOfScan grid=0.02 meshAnchors=1 faces=2 levelFaces=2"), line)
    }

    func testSavingWritesNothingWithoutAFloorALevelTopOrWhenTheScanMovedOn() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let mesh = top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.8)
        let moved = await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: .endOfScan, store: store, projectID: projectID,
                                                 roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { false })
        XCTAssertEqual(moved, "scan level points not saved: reason=scanMovedOn moment=endOfScan meshAnchors=1")
        let wall = top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 2.5)
        let high = await LevelPointsSaving.save([wall], meshAnchorCount: 1, moment: .cameraScreenClosed, store: store, projectID: projectID,
                                                roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertEqual(high, "scan level points not saved: reason=noLevelSurface moment=cameraScreenClosed meshAnchors=1")
        let stored = await store.loadArtifact(.levelPoints, projectID: projectID, roomID: roomID)
        XCTAssertNil(stored)

        let (bare, bareProject, bareRoom) = try await makeRoom(geometry: false)
        let noFloor = await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: .endOfScan, store: bare, projectID: bareProject,
                                                   roomID: bareRoom, at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertEqual(noFloor, "scan level points not saved: reason=noFloor moment=endOfScan meshAnchors=1")
    }

    func testALaterTakeReplacesTheFileOnlyWithAtLeastAsManyPoints() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let small = top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.8)
        let big = top(x: 0...0.4, z: 0...0.4, height: floor - floorY + 0.8)
        func save(_ mesh: LevelPointsMesh, _ moment: LevelPointsSaveMoment) async -> String {
            await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: moment, store: store, projectID: projectID, roomID: roomID,
                                         at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        }
        _ = await save(big, .endOfScan)
        let fewer = await save(small, .cameraScreenClosed)
        XCTAssertEqual(fewer, "scan level points not saved: reason=fewerThanSaved moment=cameraScreenClosed meshAnchors=1 count=100 saved=400")
        let kept = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(kept?.points.count, 400)
        let more = await save(top(x: 0...0.6, z: 0...0.4, height: floor - floorY + 0.8), .cameraScreenClosed)
        XCTAssertTrue(more.hasPrefix("scan level points saved count=600 "), more)
    }
}

/// Task 129: level-points.json goes in the export as the iPad saved it.
final class ExportLevelPointsTests: ExportServiceTestCase {
    func testARoomWithLevelPointsExportsThemAsSaved() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let file = LevelPointsFile(savedAt: Date(timeIntervalSince1970: 1_795_000_000), points: [SIMD3(0.51, -0.45, 1.23), SIMD3(0.53, -0.45, 1.23)])
        let bytes = try await LevelPointsFiles.save(file, store: store, projectID: project.id, roomID: room.id)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertEqual(try entry(result, "rooms/room-214/level-points.json"), file.encoded())
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        let files = try XCTUnwrap(rooms.first?["files"] as? [[String: Any]])
        XCTAssertTrue(files.contains { $0["path"] as? String == "level-points.json" && $0["bytes"] as? Int == bytes })
        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
    }

    func testARoomWithoutLevelPointsExportsAsBefore() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)

        let result = try await makeService(store).exportProject(id: project.id)

        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        let files = try XCTUnwrap(rooms.first?["files"] as? [[String: Any]])
        XCTAssertFalse(files.contains { $0["path"] as? String == "level-points.json" })
        XCTAssertTrue(result.report.passed)
    }

    func testTheReadmeNamesTheFile() {
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("level-points.json"))
        for line in readme.split(separator: "\n") {
            XCTAssertLessThanOrEqual(line.count, ExportReadme.lineWidth, String(line))
        }
    }
}
