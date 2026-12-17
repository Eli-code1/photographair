import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 129 (F1 of the AR testing plan): the measured points of level surfaces saved at the end of a scan, for the
/// offline check that RoomPlan's furniture box agrees with the real top (C5). All meshes here are made up.
final class LevelPointsTests: XCTestCase {
    private let floorY: Float = -1.2

    /// A flat rectangle at `height` above the floor, as two faces, counter-clockwise seen from above.
    private func top(x: ClosedRange<Float>, z: ClosedRange<Float>, height: Float, normals: Bool = true,
                     transform: simd_float4x4 = matrix_identity_float4x4, floor: Float? = nil) -> LevelPointsMesh {
        let y = (floor ?? floorY) + height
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

    /// Review 1, minor 6: past the coarsest grid only every n-th point is kept, so the cap holds.
    func testTheCapHoldsPastTheCoarsestGrid() {
        let room = LevelPointsRoom(floorY: floorY)
        let take = LevelPoints.take(from: [top(x: 0...1.2, z: 0...1.2, height: 0.75)], room: room, mostPoints: 100)
        XCTAssertEqual(take.gridMeters, 0.10, accuracy: 0.0001)
        XCTAssertEqual(take.keptEvery, 2, "144 points at 10 cm")
        XCTAssertEqual(take.points.count, 72)
        XCTAssertLessThanOrEqual(take.points.count, 100)
    }

    /// Review 1, minor 7: a face too large to fill is a broken face and gives no point at all.
    func testAFaceTooLargeToFillGivesNothing() {
        let take = LevelPoints.take(from: [top(x: 0...20, z: 0...20, height: 0.75)], floorY: floorY)
        XCTAssertEqual(take.points, [])
        XCTAssertEqual(take.levelFaceCount, 0)
    }

    /// Review 1, minor 6: points well outside the walls (seen through a door) are left out; the walls are the model's,
    /// so a point is taken into the model's numbers by the scan's frame offset first. The file keeps the scan's numbers.
    func testPointsOutsideTheWallsAreLeftOutInTheModelsNumbers() throws {
        let geometry = try LiveTopsRoom.room([])  // walls from 0 to 3 m in x and z, the floor at -1.25
        let floor = LiveTopsRoom.floorY
        let inside = top(x: 1...1.2, z: 1...1.2, height: 0.75, floor: floor)
        let nearTheWall = top(x: 3.2...3.4, z: 1...1.2, height: 0.75, floor: floor)  // within 0.5 m of the wall at x = 3
        let inTheHall = top(x: 5...5.2, z: 1...1.2, height: 0.75, floor: floor)
        let throughTheOffset = top(x: -0.8 ... -0.6, z: 1...1.2, height: 0.75, floor: floor)
        let meshes = [inside, nearTheWall, inTheHall, throughTheOffset]

        let plain = try XCTUnwrap(LevelPointsRoom(geometry: geometry, scan: nil))
        let take = LevelPoints.take(from: meshes, room: plain)
        XCTAssertEqual(take.points.count, 200)
        XCTAssertEqual(Set(take.points.map { Int(($0.x).rounded(.down)) }), [1, 3])
        XCTAssertEqual(take.outsideRoomCount, 200)

        // The scan's frame lies 1 m off the model in x: x in the scan is x + 1 in the model.
        var document = ScanAlignmentDocument(roomID: UUID(), checkedAt: Date(timeIntervalSince1970: 0),
                                             result: ScanAlignmentResult(sampleCount: 0, agreeingCount: 0, ignoredSampleCount: 0,
                                                                         medianDistanceMeters: 0, verdict: .aligned))
        document.scanFrameOffset = ScanFrameOffset(turnDegrees: 0, shiftXMeters: 1, shiftZMeters: 0, turnErrorDegrees: 0.1,
                                                   residualMeters: 0.01, wallSamples: 300)
        let offset = try XCTUnwrap(LevelPointsRoom(geometry: geometry, scan: document))
        let moved = LevelPoints.take(from: meshes, room: offset)
        XCTAssertEqual(Set(moved.points.map { Int(($0.x).rounded(.down)) }), [1, -1],
                       "the top at -0.7 is at 0.3 in the model, inside; the one at 3.3 is at 4.3, outside")
        XCTAssertTrue(moved.points.contains { abs($0.x - (-0.79)) < 0.0001 }, "the scan's numbers, not the model's")

        // Review 2, minor 4: a quarter turn, then the shift. A turn of 90 degrees about up takes (x, z) to (z, -x), then
        // the shift of 3 m in z: the top at x 1 to 1.2, z 1 to 1.2 lies at x 1 to 1.2, z 1.8 to 2 in the model, inside;
        // the top at x -1.2 to -1 lies at z 4 to 4.2, outside. Shifting first and turning after would swap the two.
        document.scanFrameOffset = ScanFrameOffset(turnDegrees: 90, shiftXMeters: 0, shiftZMeters: 3, turnErrorDegrees: 0.1,
                                                   residualMeters: 0.01, wallSamples: 300)
        let turned = try XCTUnwrap(LevelPointsRoom(geometry: geometry, scan: document))
        let behind = top(x: -1.2 ... -1, z: 1...1.2, height: 0.75, floor: floor)
        let turnedTake = LevelPoints.take(from: [inside, behind], room: turned)
        XCTAssertEqual(turnedTake.points.count, 100)
        XCTAssertTrue(turnedTake.points.allSatisfy { (1...1.2).contains($0.x) && (1...1.2).contains($0.z) }, "kept in the scan's numbers")
        XCTAssertEqual(turnedTake.outsideRoomCount, 100)
    }

    /// Review 2, important 2: a 6 by 4 m room cut in three by two full partitions (at x = 2 and x = 4). From a desk in
    /// the middle part most rays cross two walls, an even count, so the count of crossings alone calls it outside and
    /// dropped it. Only a point openly outside (most rays from it meet no wall) and beyond the margin is left out now.
    func testADeskBetweenTwoPartitionsIsKept() throws {
        let floor = LiveTopsRoom.floorY
        let middle = floor + 1.2
        func wall(x: Float, z: Float, length: Float, alongZ: Bool) throws -> RoomSurface {
            var transform = try LiveTopsRoom.transform(x, middle, z)
            if alongZ { transform = transform.rotatedAboutWorldY(radians: .pi / 2) }
            return RoomSurface(kind: .wall, transform: transform, dimensions: CodableVector3(x: length, y: 2.4, z: 0))
        }
        let geometry = RoomGeometry(source: .fixture, surfaces: [
            try wall(x: 3, z: 0, length: 6, alongZ: false), try wall(x: 3, z: 4, length: 6, alongZ: false),
            try wall(x: 0, z: 2, length: 4, alongZ: true), try wall(x: 6, z: 2, length: 4, alongZ: true),
            try wall(x: 2, z: 2, length: 4, alongZ: true), try wall(x: 4, z: 2, length: 4, alongZ: true),
            RoomSurface(kind: .floor, transform: try LiveTopsRoom.flat(3, floor, 2), dimensions: CodableVector3(x: 6, y: 4, z: 0)),
        ], capturedAt: Date(timeIntervalSince1970: 0))
        let between = top(x: 2.9...3.1, z: 1.9...2.1, height: 0.75, floor: floor)
        let west = top(x: 0.9...1.1, z: 1.9...2.1, height: 0.75, floor: floor)
        let hall = top(x: 8...8.2, z: 1.9...2.1, height: 0.75, floor: floor)
        let outline = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        XCTAssertFalse(outline.contains(SIMD3(3, floor + 0.75, 2)), "the count of crossings alone calls the middle desk outside")
        XCTAssertFalse(outline.isOpenlyOutside(SIMD3(3, floor + 0.75, 2)))

        let room = try XCTUnwrap(LevelPointsRoom(geometry: geometry, scan: nil))
        let take = LevelPoints.take(from: [between, west, hall], room: room)
        XCTAssertEqual(take.points.count, 200)
        XCTAssertEqual(take.points.filter { (2.9...3.1).contains($0.x) }.count, 100, "the desk in the middle")
        XCTAssertEqual(take.points.filter { (0.9...1.1).contains($0.x) }.count, 100, "the desk to the west")
        XCTAssertEqual(take.outsideRoomCount, 100, "the top in the hall")
    }

    /// Review 1, minor 3: the band hangs from the floor the scan's check measured, not the model's lowest corner.
    func testTheBandHangsFromTheFloorTheScanMeasured() throws {
        let geometry = try LiveTopsRoom.room([])
        let modelFloor = LiveTopsRoom.floorY
        // A coffee table 0.33 m over the model's floor, which the scan found 5 cm too low: 0.28 m over the real floor.
        let coffeeTable = top(x: 1...1.2, z: 1...1.2, height: 0.33, floor: modelFloor)
        let measured = ScanAlignmentResult(sampleCount: 200, agreeingCount: 190, ignoredSampleCount: 0, medianDistanceMeters: 0.01,
                                           verdict: .aligned, floorSampleCount: 80, floorOffsetMeters: 0.05, floorWasJudged: true,
                                           floorFoundMeters: 0.05)
        let document = ScanAlignmentDocument(roomID: UUID(), checkedAt: Date(timeIntervalSince1970: 0), result: measured)
        let byTheModel = try XCTUnwrap(LevelPointsRoom(geometry: geometry, scan: nil))
        let byTheScan = try XCTUnwrap(LevelPointsRoom(geometry: geometry, scan: document))
        XCTAssertFalse(byTheModel.floorIsTheScans)
        XCTAssertTrue(byTheScan.floorIsTheScans)
        XCTAssertEqual(byTheScan.floorY, modelFloor + 0.05, accuracy: 0.0001)
        XCTAssertEqual(LevelPoints.take(from: [coffeeTable], room: byTheModel).points.count, 100)
        XCTAssertEqual(LevelPoints.take(from: [coffeeTable], room: byTheScan).points.count, 0)
    }

    /// Review 1, minor 5: the takes of a room run one after another in the order they were handed in.
    func testTheTakesOfARoomRunOneAfterAnother() async {
        let writer = LevelPointsWriter()
        let room = UUID()
        let order = TakeOrder()
        writer.submit(roomID: room) {
            try? await Task.sleep(for: .milliseconds(100))
            await order.add(1)
        }
        let second = writer.submit(roomID: room) { await order.add(2) }
        await second.value
        let done = await order.items
        XCTAssertEqual(done, [1, 2])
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

    /// Task 128's review: the grid the points were taken on, after `savedAt`. Version 1 still; a file without it reads.
    func testTheFileSaysItsGridAfterTheDate() throws {
        let file = LevelPointsFile(savedAt: Date(timeIntervalSince1970: 1_795_000_000), gridMeters: 0.03, points: [SIMD3(1, 0.75, -2)])
        let text = try XCTUnwrap(String(data: file.encoded(), encoding: .utf8))
        XCTAssertEqual(text, #"{"version":1,"savedAt":"2026-11-18T11:06:40Z","gridMeters":0.03,"points":[[1,0.75,-2]]}"#)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "savedAt", "gridMeters", "points"])
        let back = try LevelPointsFile.decode(from: file.encoded())
        XCTAssertEqual(back.version, 1)
        XCTAssertEqual(back.gridMeters ?? 0, 0.03, accuracy: 0.00001)
        XCTAssertNil(try LevelPointsFile.decode(from: Data(#"{"version":1,"savedAt":"2026-11-18T11:06:40Z","points":[]}"#.utf8)).gridMeters,
                     "a file without the grid")
    }

    /// What this task writes, the offline room checks of task 128 read: the points and the grid.
    func testTheOfflineChecksReadWhatTheScanWrites() throws {
        let file = LevelPointsFile(savedAt: Date(timeIntervalSince1970: 1_795_000_000), gridMeters: 0.04,
                                   points: [SIMD3(1.235, -0.45, 2), SIMD3(-3.333, 0.75, -4.321)])
        let read = try FrozenRoomChecks.levelPointsFile(from: file.encoded())
        XCTAssertEqual(read.gridMeters ?? 0, 0.04, accuracy: 0.00001)
        XCTAssertEqual(read.points.count, 2)
        XCTAssertEqual(read.points[1].z, -4.321, accuracy: 0.00001)
        let withoutGrid = try FrozenRoomChecks.levelPointsFile(from: LevelPointsFile(savedAt: Date(timeIntervalSince1970: 0), points: []).encoded())
        XCTAssertNil(withoutGrid.gridMeters)
    }

    /// Review 3, minor 3: after every n-th point was kept the points lie farther apart than the grid, so the file leaves
    /// the key out, and the offline checks' reader takes the larger of the key and the spacing it measures.
    func testAThinnedFileLeavesItsGridOutAndTheReaderMeasuresTheSpacing() {
        let thinned = LevelPoints.take(from: [top(x: 0...1.2, z: 0...1.2, height: 0.75)], room: LevelPointsRoom(floorY: floorY), mostPoints: 100)
        XCTAssertEqual(thinned.keptEvery, 2)
        XCTAssertNil(LevelPointsFile.gridMeters(of: thinned), "no grid key after thinning")
        let plain = LevelPoints.take(from: [top(x: 0...0.2, z: 0...0.2, height: 0.75)], floorY: floorY)
        XCTAssertEqual(LevelPointsFile.gridMeters(of: plain) ?? 0, 0.02, accuracy: 0.00001)

        // Points 6 cm apart in a file that says 2 cm: the reader goes by the 6 cm; one that says 8 cm keeps 8.
        let sixApart = stride(from: Float(0), through: 1.2, by: 0.06).flatMap { x in
            stride(from: Float(0), through: 1.2, by: 0.06).map { z in SIMD3<Float>(x, 0.75, z) }
        }
        XCTAssertEqual(FrozenRoomChecks.PointIndex(sixApart, fileGridMeters: 0.02).spacingMeters, 0.06, accuracy: 0.001)
        XCTAssertEqual(FrozenRoomChecks.PointIndex(sixApart, fileGridMeters: 0.08).spacingMeters, 0.08, accuracy: 0.0001)
        XCTAssertEqual(FrozenRoomChecks.PointIndex(sixApart, fileGridMeters: nil).spacingMeters, 0.06, accuracy: 0.001)
    }

    func testTheSavedFileHasTheGridItWasTakenOn() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        func gridOfTheSavedFile(_ mesh: LevelPointsMesh) async -> Float? {
            _ = await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: .cameraScreenClosed, store: store, projectID: projectID,
                                             roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
            return await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)?.gridMeters
        }
        let fine = await gridOfTheSavedFile(top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.75))
        XCTAssertEqual(fine ?? 0, 0.02, accuracy: 0.00001)
        let capped = await gridOfTheSavedFile(top(x: 0...4, z: 0...4, height: floor - floorY + 0.75))
        XCTAssertEqual(capped ?? 0, 0.03, accuracy: 0.00001, "the cap moved the room to 3 cm")
    }

    func testAFileThatIsNotPointsIsRefused() {
        XCTAssertThrowsError(try LevelPointsFile.decode(from: Data(#"{"version":1,"savedAt":"2026-11-18T11:06:40Z","points":[[1,2]]}"#.utf8)))
        XCTAssertThrowsError(try LevelPointsFile.decode(from: Data(#"{"version":1,"points":[]}"#.utf8)))
        XCTAssertThrowsError(try LevelPointsFile.decode(from: Data("not json".utf8)))
    }

    /// The line review of 2026-12-16: a damaged file with a number no room reaches was read, and writing it again (a later
    /// take with fewer points keeps the saved ones) stopped the app, since the millimeters overflowed. It is refused now,
    /// so the take writes over it.
    func testAFileWithANumberNoRoomReachesIsRefused() async throws {
        let date = #""savedAt":"2026-11-18T11:06:40Z""#
        for damaged in [
            #"{"version":1,\#(date),"points":[[1e30,0,0]]}"#,
            #"{"version":1,\#(date),"points":[[0,1e20,0]]}"#,
            #"{"version":1,\#(date),"gridMeters":1e20,"points":[[0,0,0]]}"#,
            #"{"version":1,\#(date),"points":[],"partsGridMeters":1e20,"floorParts":[],"ceilingParts":[[0,2.5,0]]}"#,
            #"{"version":1,\#(date),"points":[],"partsGridMeters":0.3,"floorParts":[[0,0,-1e25]],"ceilingParts":[]}"#,
        ] {
            XCTAssertThrowsError(try LevelPointsFile.decode(from: Data(damaged.utf8)), damaged)
        }
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let points = Array(repeating: #"[0,1,0]"#, count: 1000).joined(separator: ",") + #",[1e20,1,0]"#
        try await store.saveArtifact(Data(#"{"version":1,\#(date),"points":[\#(points)]}"#.utf8), kind: .levelPoints,
                                     projectID: projectID, roomID: roomID)
        let line = await LevelPointsSaving.save([top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.75)], meshAnchorCount: 1,
                                                moment: .cameraScreenClosed, store: store, projectID: projectID, roomID: roomID,
                                                at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertTrue(line.hasPrefix("scan level points saved count=100 "), line)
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
        // The most a file holds, every number as long as a room's can be (a sign, one digit, three decimals).
        let most = (0..<LevelPoints.mostPoints).map { SIMD3<Float>(-3.333, -0.456, -4.321 + Float($0 % 2) * 0.001) }
        XCTAssertLessThan(LevelPointsFile(savedAt: Date(timeIntervalSince1970: 0), points: most).encoded().count, 600_000)
    }

    // MARK: - When the points are saved

    func testOnlyTheSessionOfTheScanWithItsPlaceHeldAndAMeshSaves() {
        let own = LevelPointsFrameSinceTheScan()
        XCTAssertNil(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, frame: own, meshAnchorCount: 3))
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .comeBack, frameHeld: true, frame: own, meshAnchorCount: 3),
                       .comeBackKeepsTheScanPoints)
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: false, frame: own, meshAnchorCount: 3), .positionNotHeld)
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, frame: own, meshAnchorCount: 0), .noMesh)
        XCTAssertNil(LevelPointsSaveRule.skipAfterTaking(pointCount: 10, savedPointCount: nil))
        XCTAssertNil(LevelPointsSaveRule.skipAfterTaking(pointCount: 10, savedPointCount: 10), "the newer mesh wins a tie")
        XCTAssertEqual(LevelPointsSaveRule.skipAfterTaking(pointCount: 9, savedPointCount: 10), .fewerThanSaved)
        XCTAssertEqual(LevelPointsSaveRule.skipAfterTaking(pointCount: 0, savedPointCount: nil), .noLevelSurface)
        XCTAssertEqual(LevelPointsSaveRule.skipLine(.noMesh, moment: .endOfScan, meshAnchorCount: 0, frame: own),
                       "scan level points not saved: reason=noMesh moment=endOfScan meshAnchors=0")
    }

    /// An estimate that found the walls `meters` and `degrees` off.
    private func estimate(meters: Float, degrees: Float) -> FrameCorrectionEstimate {
        var transform = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0)))
        transform.columns.3 = SIMD4(meters, 0, 0, 1)
        return .correction(FrameCorrection(transform: transform, yawDegrees: degrees, shift: SIMD3(meters, 0, 0), matchedWallSamples: 200,
                                           residualMeters: 0.008, shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100]))
    }

    /// One check that passed, with the floor it found (nil: not judged) and its estimate.
    private func checks(floor: Double?, _ estimate: FrameCorrectionEstimate?, measured: Bool = true) -> PassedChecksSinceTheScan {
        var checks = PassedChecksSinceTheScan()
        checks.passed(floorChangeMeters: floor)
        // A turn measured well (0.05 degrees of error) unless a test says otherwise.
        if measured { checks.measured(estimate.map { FrameCorrectionEstimateWithTheTurn(estimate: $0, turnHeldAtZero: false, turnErrorDegrees: 0.05) }) }
        return checks
    }

    private func skips(_ frame: LevelPointsFrameSinceTheScan) -> Bool {
        LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, frame: frame, meshAnchorCount: 40) == .frameMovedSinceTheScan
    }

    /// Review 1, important 1: a correction or a floor shift moves the session's numbers off the scan's.
    func testACorrectionOrAFloorShiftSkipsTheTake() {
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(floorShiftMeters: 0.04)))
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(floorShiftMeters: -0.016)))
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(correctionsApplied: 1)))
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(correctionInForce: true)))
        XCTAssertFalse(skips(LevelPointsFrameSinceTheScan()))
        XCTAssertTrue(LevelPointsFrameSinceTheScan().isTheScansOwn)
    }

    /// Review 2, important 1: a check that passed and found the frame where the scan left it keeps the take; each fact
    /// over its limit on its own skips it.
    func testAPassedCheckSkipsTheTakeOnlyWhenItFoundTheFrameOff() {
        let unchanged = checks(floor: 0.005, estimate(meters: 0.01, degrees: 0.1))
        XCTAssertTrue(unchanged.leftTheFrameAsTheScans)
        XCTAssertFalse(skips(LevelPointsFrameSinceTheScan(checks: unchanged)), "1 cm, 0.1 degrees, a floor 0.5 cm off")
        XCTAssertFalse(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: -0.015, .notNeeded))), "the estimator's not needed")

        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0.016, .notNeeded))), "the floor 1.6 cm off")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0.12, .notNeeded))),
                      "a floor 12 cm off, which leaves the true floor shift at 0")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: nil, .notNeeded))), "a check that didn't judge the floor")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0, estimate(meters: 0.033, degrees: 0)))),
                      "passed with the walls 3.3 cm off and nothing applied")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0, estimate(meters: 0, degrees: 0.4)))), "turned 0.4 degrees")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0, .cannotTell(.tooFewWallSamples)))), "it couldn't tell")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0, nil))), "no estimate at all")
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0, .notNeeded, measured: false))),
                      "its estimate is still being worked out")

        // Review 3, important 1: a check whose turn wasn't measured, in both shapes the estimator gives it.
        var leftOut = FrameCorrection(transform: matrix_identity_float4x4, yawDegrees: 0, shift: SIMD3(0.005, 0, 0), matchedWallSamples: 120,
                                      residualMeters: 0.01, shareWithinResidualLimit: 0.95, wallSamplesPerDirection: [60, 60])
        leftOut.turnLeftOut = true
        leftOut.measuredTurnDegrees = 0.8
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: checks(floor: 0, .correction(leftOut)))), "a correction with the turn left out")
        var heldAtZero = PassedChecksSinceTheScan()
        heldAtZero.passed(floorChangeMeters: 0)
        heldAtZero.measured(FrameCorrectionEstimateWithTheTurn(estimate: .notNeeded, turnHeldAtZero: true, turnErrorDegrees: 0.4))
        XCTAssertEqual(heldAtZero.withoutAnEstimate, 1)
        XCTAssertTrue(skips(LevelPointsFrameSinceTheScan(checks: heldAtZero)), "not needed, from the fit with the turn held at 0")

        // Review 4: the free fit's own answer, "not needed" or a small correction, with its turn error unknown or over 0.15.
        func free(_ estimate: FrameCorrectionEstimate, turnError: Float?) -> LevelPointsFrameSinceTheScan {
            var one = PassedChecksSinceTheScan()
            one.passed(floorChangeMeters: 0)
            one.measured(FrameCorrectionEstimateWithTheTurn(estimate: estimate, turnHeldAtZero: false, turnErrorDegrees: turnError))
            return LevelPointsFrameSinceTheScan(checks: one)
        }
        XCTAssertTrue(skips(free(.notNeeded, turnError: 0.5)), "not needed, with a turn 0.5 degrees unsure")
        XCTAssertTrue(skips(free(.notNeeded, turnError: nil)), "not needed, with the turn's error unknown")
        XCTAssertTrue(skips(free(estimate(meters: 0.01, degrees: 0.1), turnError: nil)), "a small correction, the turn's error unknown")
        XCTAssertTrue(skips(free(estimate(meters: 0.01, degrees: 0.1), turnError: 0.2)), "a small correction, the turn 0.2 degrees unsure")
        XCTAssertFalse(skips(free(.notNeeded, turnError: 0.15)), "an error of 0.15 degrees is still known")

        // The worst check counts: a good one after a bad one doesn't make it good.
        var two = checks(floor: 0, estimate(meters: 0.03, degrees: 0))
        two.passed(floorChangeMeters: 0)
        two.measured(FrameCorrectionEstimateWithTheTurn(estimate: .notNeeded, turnHeldAtZero: false, turnErrorDegrees: 0.05))
        XCTAssertFalse(two.leftTheFrameAsTheScans)
        XCTAssertEqual(two.count, 2)

        let line = LevelPointsSaveRule.skipLine(.frameMovedSinceTheScan, moment: .cameraScreenClosed, meshAnchorCount: 40,
                                                frame: LevelPointsFrameSinceTheScan(checks: checks(floor: 0.12, estimate(meters: 0.033, degrees: 0.25))))
        XCTAssertEqual(line, "scan level points not saved: reason=frameMovedSinceTheScan moment=cameraScreenClosed meshAnchors=40 "
            + "checks=1 floorChange=0.120 checkShift=0.033 checkTurn=0.25 withoutFloor=0 withoutEstimate=0 awaiting=0 "
            + "floorShift=0.000 corrections=0 correctionInForce=false")
    }

    /// Review 2, trace 2: the screen locks while the scan is processed. The end of the scan finds the place not held,
    /// so it writes nothing; the Room Scanned screen's own check passes and finds nothing moved; the close take writes
    /// the room's only file. Every mesh anchor was built after the lock, so there is nothing to mix.
    func testTheScreenLockedWhileTheScanWasProcessedStillGivesAFile() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        XCTAssertEqual(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: false, frame: LevelPointsFrameSinceTheScan(),
                                                             meshAnchorCount: 12), .positionNotHeld)
        let afterTheCheck = LevelPointsFrameSinceTheScan(checks: checks(floor: 0.004, .notNeeded))
        XCTAssertNil(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, frame: afterTheCheck, meshAnchorCount: 30))
        let line = await LevelPointsSaving.save([top(x: 0...0.4, z: 0...0.4, height: floor - floorY + 0.75)], meshAnchorCount: 30,
                                                moment: .cameraScreenClosed, store: store, projectID: projectID, roomID: roomID,
                                                at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertTrue(line.hasPrefix("scan level points saved count=400 "), line)
    }

    /// Review 2, trace 3: Control Center pulled down on the Room Scanned screen after the end of the scan's small file.
    /// Placing the CO2 sensor runs the check, it passes and finds nothing moved, and the fuller close take replaces it.
    func testControlCenterOnTheRoomScannedScreenKeepsTheFullerTake() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        func save(_ mesh: LevelPointsMesh, _ moment: LevelPointsSaveMoment) async -> String {
            await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: moment, store: store, projectID: projectID, roomID: roomID,
                                         at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        }
        _ = await save(top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.75), .endOfScan)
        let afterTheCheck = LevelPointsFrameSinceTheScan(checks: checks(floor: -0.008, estimate(meters: 0.012, degrees: 0.15)))
        XCTAssertNil(LevelPointsSaveRule.skipBeforeReading(session: .scan, frameHeld: true, frame: afterTheCheck, meshAnchorCount: 30))
        let fuller = await save(top(x: 0...0.6, z: 0...0.6, height: floor - floorY + 0.75), .cameraScreenClosed)
        XCTAssertTrue(fuller.hasPrefix("scan level points saved count=900 "), fuller)
        let kept = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(kept?.points.count, 900)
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
        XCTAssertTrue(line.contains(" mainMs=4 moment=endOfScan grid=0.02 keptEvery=1 floor=model outside=0 meshAnchors=1 faces=2 levelFaces=2"), line)
    }

    /// Review 1, minor 3: the saving reads the scan's check from scan-alignment.json and hangs the band from its floor.
    func testSavingHangsTheBandFromTheFloorInTheScansCheck() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let modelFloor = try await floor(of: store, projectID, roomID)
        let measured = ScanAlignmentResult(sampleCount: 200, agreeingCount: 190, ignoredSampleCount: 0, medianDistanceMeters: 0.01,
                                           verdict: .aligned, floorSampleCount: 80, floorOffsetMeters: 0.05, floorWasJudged: true,
                                           floorFoundMeters: 0.05)
        let document = ScanAlignmentDocument(roomID: roomID, checkedAt: Date(timeIntervalSince1970: 0), result: measured)
        try await store.saveArtifact(try JSONCoding.encoder().encode(document), kind: .scanAlignment, projectID: projectID, roomID: roomID)
        let low = top(x: 0...0.2, z: 0...0.2, height: modelFloor - floorY + 0.33)
        let desk = top(x: 1...1.2, z: 0...0.2, height: modelFloor - floorY + 0.75)
        let line = await LevelPointsSaving.save([low, desk], meshAnchorCount: 2, moment: .endOfScan, store: store, projectID: projectID,
                                                roomID: roomID, at: Date(timeIntervalSince1970: 1_795_000_000), mainThreadSeconds: 0,
                                                stillCurrent: { true })
        XCTAssertTrue(line.hasPrefix("scan level points saved count=100 "), line)
        XCTAssertTrue(line.contains(" floor=scan "), line)
    }

    func testSavingWritesNothingWithoutAFloorALevelTopOrWhenTheScanMovedOn() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let mesh = top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.8)
        let moved = await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: .endOfScan, store: store, projectID: projectID,
                                                 roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { false })
        XCTAssertEqual(moved, "scan level points not saved: reason=scanMovedOn moment=endOfScan meshAnchors=1 mainMs=0")
        let wall = top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 2.5)
        let high = await LevelPointsSaving.save([wall], meshAnchorCount: 1, moment: .cameraScreenClosed, store: store, projectID: projectID,
                                                roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertEqual(high, "scan level points not saved: reason=noLevelSurface moment=cameraScreenClosed meshAnchors=1 mainMs=0")
        let stored = await store.loadArtifact(.levelPoints, projectID: projectID, roomID: roomID)
        XCTAssertNil(stored)

        let (bare, bareProject, bareRoom) = try await makeRoom(geometry: false)
        let noFloor = await LevelPointsSaving.save([mesh], meshAnchorCount: 1, moment: .endOfScan, store: bare, projectID: bareProject,
                                                   roomID: bareRoom, at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertEqual(noFloor, "scan level points not saved: reason=noFloor moment=endOfScan meshAnchors=1 mainMs=0")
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
        XCTAssertEqual(fewer, "scan level points not saved: reason=fewerThanSaved moment=cameraScreenClosed meshAnchors=1 mainMs=0 count=100 saved=400")
        let kept = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(kept?.points.count, 400)
        let more = await save(top(x: 0...0.6, z: 0...0.4, height: floor - floorY + 0.8), .cameraScreenClosed)
        XCTAssertTrue(more.hasPrefix("scan level points saved count=600 "), more)
    }

    // MARK: - Task 142, fix round 1 (review 1, M2): the floor and ceiling parts are saved on their own merits

    /// A square of the ceiling `height` above the floor, facing down.
    private func ceiling(x: ClosedRange<Float>, z: ClosedRange<Float>, height: Float, floor: Float) -> LevelPointsMesh {
        var mesh = top(x: x, z: z, height: height, floor: floor)
        mesh.normals = Array(repeating: SIMD3(0, -1, 0), count: 4)
        return mesh
    }

    func testARoomWithNoTopsStillSavesItsCeilingParts() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let line = await LevelPointsSaving.save([ceiling(x: 0...1, z: 0...1, height: 2.5, floor: floor)], meshAnchorCount: 1, moment: .endOfScan,
                                                store: store, projectID: projectID, roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        XCTAssertTrue(line.hasPrefix("scan level points saved count=0 "), line)
        let read = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        let file = try XCTUnwrap(read)
        XCTAssertTrue(file.points.isEmpty)
        XCTAssertEqual(file.parts?.ceilingPoints.count, 25)
    }

    func testALaterTakeWithFewerTopsButMoreCeilingKeepsTheSavedTopsAndItsOwnParts() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        func save(_ meshes: [LevelPointsMesh], _ moment: LevelPointsSaveMoment) async -> String {
            await LevelPointsSaving.save(meshes, meshAnchorCount: meshes.count, moment: moment, store: store, projectID: projectID, roomID: roomID,
                                         at: Date(), mainThreadSeconds: 0, stillCurrent: { true })
        }
        _ = await save([top(x: 0...0.4, z: 0...0.4, height: floor - floorY + 0.75)], .endOfScan)
        let line = await save([top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.75), ceiling(x: 0...1, z: 0...1, height: 2.5, floor: floor)],
                              .cameraScreenClosed)
        XCTAssertTrue(line.hasPrefix("scan level points saved count=400 "), line)
        let read = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        let file = try XCTUnwrap(read)
        XCTAssertEqual(file.points.count, 400, "the saved tops")
        XCTAssertEqual(file.parts?.ceilingPoints.count, 25, "the newer ceiling")
        // A take with fewer of both is skipped, as before.
        let skipped = await save([top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.75)], .cameraScreenClosed)
        XCTAssertTrue(skipped.contains("reason=fewerThanSaved"), skipped)
        XCTAssertEqual(LevelPointsSaveRule.skipAfterTaking(pointCount: 0, partSquareMeters: 0, savedPointCount: nil), .noLevelSurface)
        XCTAssertNil(LevelPointsSaveRule.skipAfterTaking(pointCount: 0, partSquareMeters: 0.12, savedPointCount: nil))
        // Fix round 2 (review 2, M-b): by area, so a fuller mesh taken on a coarser grid with fewer points still wins.
        let sparse = RoomLevelParts(gridMeters: 0.2, floorPoints: [], ceilingPoints: Array(repeating: SIMD3(0, 2.5, 0), count: 100))
        let fuller = RoomLevelParts(gridMeters: 0.3, floorPoints: [], ceilingPoints: Array(repeating: SIMD3(0, 2.5, 0), count: 80))
        XCTAssertNil(LevelPointsSaveRule.skipAfterTaking(pointCount: 10, partSquareMeters: fuller.squareMeters, savedPointCount: 20,
                                                         savedPartSquareMeters: sparse.squareMeters), "7.2 square meters against 4")
    }

}

private actor TakeOrder {
    var items: [Int] = []
    func add(_ item: Int) { items.append(item) }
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

/// A new scan of the room that begins while the points are being written: the check before the write passed, so the
/// old scan's points landed on the room after the new scan began. They're put back as they were.
extension LevelPointsTests {
    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        /// True for the first `trueCalls` questions, false after.
        let trueCalls: Int
        init(trueCalls: Int) { self.trueCalls = trueCalls }
        func next() -> Bool { lock.withLock { calls += 1; return calls <= trueCalls } }
    }

    func testAScanThatMovedOnDuringTheWriteLeavesNoFileBehind() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        let answers = Answers(trueCalls: 1)
        let line = await LevelPointsSaving.save(
            [top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.8)], meshAnchorCount: 1, moment: .endOfScan, store: store,
            projectID: projectID, roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { answers.next() }
        )
        XCTAssertTrue(line.contains("reason=scanMovedOn"), line)
        let kept = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        XCTAssertNil(kept, "the old scan's points aren't left on the room")
    }

    func testAScanThatMovedOnDuringTheWritePutsTheFileBeforeBack() async throws {
        let (store, projectID, roomID) = try await makeRoom()
        let floor = try await floor(of: store, projectID, roomID)
        _ = await LevelPointsSaving.save(
            [top(x: 0...0.2, z: 0...0.2, height: floor - floorY + 0.8)], meshAnchorCount: 1, moment: .endOfScan, store: store,
            projectID: projectID, roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { true }
        )
        let answers = Answers(trueCalls: 1)
        _ = await LevelPointsSaving.save(
            [top(x: 0...0.4, z: 0...0.4, height: floor - floorY + 0.8)], meshAnchorCount: 1, moment: .cameraScreenClosed, store: store,
            projectID: projectID, roomID: roomID, at: Date(), mainThreadSeconds: 0, stillCurrent: { answers.next() }
        )
        let kept = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        XCTAssertEqual(kept?.points.count, 100, "the file from before the write, not the moved-on take's 400 points")
    }
}
