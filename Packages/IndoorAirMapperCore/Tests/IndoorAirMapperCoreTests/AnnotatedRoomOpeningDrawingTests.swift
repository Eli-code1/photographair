import XCTest
import simd
@testable import IndoorAirMapperCore

/// Doors and windows in the exported 3D model are drawn as the 3D review of the app draws them:
/// an open door with its leaf swung open, an open window with its lower sash raised. Both ask
/// `OpeningDrawing`.
final class AnnotatedRoomOpeningDrawingTests: XCTestCase {
    private typealias Drawing = AnnotatedRoomSceneBuilder.Drawing
    private let date = OpeningTestRooms.start

    private func openings(_ geometry: RoomGeometry, room: RoomRecord, states: [(UUID, SurfaceKind, SurfaceOpeningState)] = []) throws -> RoomOpenings {
        var log = OpeningStateLog(roomID: room.id)
        for (index, (id, kind, state)) in states.enumerated() {
            log = try log.appending(.change(
                target: .surface(id), targetName: "Opening", surfaceKind: kind, from: nil, to: state.rawValue,
                occurredAt: date.addingTimeInterval(Double(index)), recordedAt: date.addingTimeInterval(Double(index)), source: .user
            ))
        }
        return RoomOpenings(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id), log: log)
    }

    private func structure(states: [(UUID, SurfaceKind, SurfaceOpeningState)] = []) throws -> (nodes: [USDNode], openings: RoomOpenings, geometry: RoomGeometry) {
        let geometry = try OpeningTestRooms.classroom()
        let room = OpeningTestRooms.room()
        let openings = try openings(geometry, room: room, states: states)
        let scene = AnnotatedRoomSceneBuilder.scene(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id), openings: openings, appVersion: "test", exportedAt: date)
        return (try XCTUnwrap(scene.children.first { $0.name == "Structure" }).children, openings, geometry)
    }

    private func node(for surfaceID: UUID, in nodes: [USDNode]) throws -> USDNode {
        try XCTUnwrap(nodes.first { $0.attributes.contains(USDAttribute(name: "surfaceID", value: surfaceID.uuidString)) })
    }

    private func attribute(_ name: String, of node: USDNode) -> String? {
        node.attributes.first { $0.name == name }?.value
    }

    /// Every drawn part has the place and the turn of the same part in the plan of the review.
    private func assertDrawnLikeTheReview(_ node: USDNode, surfaceID: UUID, openings: RoomOpenings, geometry: RoomGeometry, file: StaticString = #filePath, line: UInt = #line) throws {
        let surface = try XCTUnwrap(OpeningTestRooms.surface(surfaceID, in: geometry))
        let plan = try XCTUnwrap(openings.drawingPlan(for: surface, depth: Drawing.panelThickness))
        XCTAssertEqual(node.transform, surface.transform.simdMatrix, file: file, line: line)
        XCTAssertEqual(node.children.count, plan.parts.count, file: file, line: line)
        for (drawn, part) in zip(node.children, plan.parts) {
            XCTAssertEqual(drawn.name, USDAWriter.identifier(part.name), file: file, line: line)
            var expected = part.rotationRadians != 0 && simd_length(part.rotationAxis) > 0
                ? simd_float4x4(simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis)))
                : matrix_identity_float4x4
            expected.columns.3 = SIMD4(part.position, 1)
            for column in 0..<4 {
                XCTAssertEqual(simd_distance(drawn.transform[column], expected[column]), 0, accuracy: 1e-5, "\(part.name) column \(column)", file: file, line: line)
            }
        }
    }

    func testClosedDoorIsDrawnClosed() throws {
        let (nodes, openings, geometry) = try structure(states: [(OpeningTestRooms.southDoorID, .door, .closed)])
        let door = try node(for: OpeningTestRooms.southDoorID, in: nodes)

        XCTAssertEqual(attribute("state", of: door), "closed")
        XCTAssertEqual(attribute("leafAngleDegrees", of: door), "0")
        let leaf = try XCTUnwrap(door.children.first { $0.name == "leaf" })
        XCTAssertEqual(simd_distance(leaf.transform.columns.0, SIMD4(1, 0, 0, 0)), 0, accuracy: 1e-6, "not turned")
        try assertDrawnLikeTheReview(door, surfaceID: OpeningTestRooms.southDoorID, openings: openings, geometry: geometry)
    }

    func testOpenDoorHasItsLeafSwungOpenAsInTheReview() throws {
        let (nodes, openings, geometry) = try structure(states: [(OpeningTestRooms.southDoorID, .door, .open)])
        let door = try node(for: OpeningTestRooms.southDoorID, in: nodes)

        XCTAssertEqual(attribute("state", of: door), "open")
        XCTAssertEqual(attribute("leafAngleDegrees", of: door), "80")
        let leaf = try XCTUnwrap(door.children.first { $0.name == "leaf" })
        let turned = acos(min(max(leaf.transform.columns.0.x, -1), 1)) * 180 / .pi
        XCTAssertEqual(turned, OpeningConstants.openDoorDegrees, accuracy: 0.01)
        // The frame stays in the wall.
        let frame = try XCTUnwrap(door.children.first { $0.name == "frameTop" })
        XCTAssertEqual(simd_distance(frame.transform.columns.0, SIMD4(1, 0, 0, 0)), 0, accuracy: 1e-6)
        try assertDrawnLikeTheReview(door, surfaceID: OpeningTestRooms.southDoorID, openings: openings, geometry: geometry)
    }

    func testPartlyOpenDoorAndOpenWindowAreDrawnAsInTheReview() throws {
        let (nodes, openings, geometry) = try structure(states: [
            (OpeningTestRooms.northDoorID, .door, .partiallyOpen),
            (OpeningTestRooms.eastWindowID, .window, .open),
            (OpeningTestRooms.westWindowID, .window, .doesNotOpen),
        ])
        let door = try node(for: OpeningTestRooms.northDoorID, in: nodes)
        XCTAssertEqual(attribute("leafAngleDegrees", of: door), "30")
        try assertDrawnLikeTheReview(door, surfaceID: OpeningTestRooms.northDoorID, openings: openings, geometry: geometry)

        let window = try node(for: OpeningTestRooms.eastWindowID, in: nodes)
        XCTAssertEqual(attribute("state", of: window), "open")
        XCTAssertEqual(attribute("openGapShare", of: window), "0.5")
        XCTAssertNil(attribute("paneTiltDegrees", of: window), "no tilt any more")
        try assertDrawnLikeTheReview(window, surfaceID: OpeningTestRooms.eastWindowID, openings: openings, geometry: geometry)

        let fixed = try node(for: OpeningTestRooms.westWindowID, in: nodes)
        XCTAssertEqual(attribute("state", of: fixed), "doesNotOpen")
        XCTAssertEqual(attribute("openGapShare", of: fixed), "0")
    }

    func testStateThatIsNotKnownIsDrawnClosedAndSaysThatItIsNotKnown() throws {
        let (nodes, _, _) = try structure()
        // The window of the scan has no state, and nobody set one.
        let window = try node(for: OpeningTestRooms.westWindowID, in: nodes)
        XCTAssertEqual(attribute("state", of: window), "unknown")
        XCTAssertEqual(attribute("openGapShare", of: window), "0")
        // The scan saw this door open.
        let door = try node(for: OpeningTestRooms.northDoorID, in: nodes)
        XCTAssertEqual(attribute("state", of: door), "open")
    }

    func testWithoutALogTheStatesOfTheScanAndTheRoomAreDrawn() throws {
        let geometry = try OpeningTestRooms.classroom()
        let room = OpeningTestRooms.room(doors: .closed)
        let scene = AnnotatedRoomSceneBuilder.scene(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id), appVersion: "test", exportedAt: date)
        let nodes = try XCTUnwrap(scene.children.first { $0.name == "Structure" }).children
        XCTAssertEqual(attribute("state", of: try node(for: OpeningTestRooms.northDoorID, in: nodes)), "closed", "the answer for the whole room wins over the scan")
    }

    func testWallsAndFloorAreAsBeforeAndHingeAndSwingAreMarkedAsGuesses() throws {
        let (nodes, _, geometry) = try structure(states: [(OpeningTestRooms.southDoorID, .door, .open)])
        XCTAssertEqual(nodes.filter { $0.name.hasPrefix("Wall_") }.count, geometry.surfaces.filter { $0.kind == .wall }.count)
        XCTAssertEqual(nodes.filter { $0.name.hasPrefix("Door_") }.count, 2)
        XCTAssertEqual(nodes.filter { $0.name.hasPrefix("Window_") }.count, 2)
        let door = try node(for: OpeningTestRooms.southDoorID, in: nodes)
        XCTAssertEqual(attribute("hingeAndSwingAre", of: door), "guessed, the scan does not record them")
        XCTAssertEqual(attribute("stateIs", of: door), "recorded in the app")
    }

    func testExportReadsTheStatesFromTheLogOfTheRoom() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Demo", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Classroom 101")
        try await store.saveGeometry(try OpeningTestRooms.classroom(), projectID: project.id, roomID: room.id)
        let log = try OpeningStateLog(roomID: room.id).appending(.change(
            target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 2", surfaceKind: .door, from: nil, to: SurfaceOpeningState.open.rawValue,
            occurredAt: date, recordedAt: date, source: .user
        ))
        try await store.saveOpeningStateLog(log, projectID: project.id)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("OpeningDrawingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: output) }

        let result = try await AnnotatedRoomModelExportService(store: store, outputDirectory: output, appVersion: "test").exportModels(projectID: project.id)
        let file = try XCTUnwrap(result.files.first)
        let text = String(decoding: try ZipArchiveReader(url: file.url).data(forEntryPath: "room.usda"), as: UTF8.self)

        let door = try XCTUnwrap(text.range(of: "custom string indoorAirMapper:surfaceID = \"\(OpeningTestRooms.southDoorID.uuidString)\""))
        let after = text[door.upperBound...].prefix(600)
        XCTAssertTrue(after.contains("indoorAirMapper:state = \"open\"") || text[..<door.lowerBound].suffix(600).contains("indoorAirMapper:state = \"open\""), String(after))

        let check = try USDToolRunner.run("usdchecker", ["--arkit", file.url.path])
        XCTAssertEqual(check.status, 0, check.text)
        XCTAssertTrue(check.text.contains("Success"), check.text)
    }
}
