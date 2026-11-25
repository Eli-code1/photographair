import XCTest
import simd
@testable import IndoorAirMapperCore

final class OpeningDrawingTests: XCTestCase {
    private let depth: Float = 0.05

    private func plan(_ id: UUID, _ state: SurfaceOpeningState, details: OpeningAnnotation? = nil, geometry: RoomGeometry? = nil) throws -> OpeningDrawingPlan {
        let room = try geometry ?? OpeningTestRooms.classroom()
        let surface = try XCTUnwrap(OpeningTestRooms.surface(id, in: room))
        return OpeningDrawing.plan(surface: surface, geometry: room, state: state, details: details, depth: depth)
    }

    private func part(_ name: String, in plan: OpeningDrawingPlan) throws -> FurniturePart {
        try XCTUnwrap(plan.parts.first { $0.name == name }, "no \(name)")
    }

    // MARK: Hinge and swing

    func testTheHingeIsTheEdgeNearerTheClosestWallCorner() throws {
        // The north door is 0.35 m from the corner at x = -4. Its local +X points to world -X (turned 180 degrees).
        XCTAssertEqual(try plan(OpeningTestRooms.northDoorID, .open).hingeSign, 1)
    }

    func testACenteredDoorHingesOnItsLocalMinusXEdge() throws {
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .open).hingeSign, -1)
    }

    func testTheDoorSwingsIntoTheRoom() throws {
        // South door: local +Z is world +Z, into the room. North door: local +Z is world -Z, also into the room.
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .open).swingSign, 1)
        XCTAssertEqual(try plan(OpeningTestRooms.northDoorID, .open).swingSign, 1)
        // A door whose normal faces out of the room swings the other way along its own Z.
        var geometry = try OpeningTestRooms.classroom()
        let index = try XCTUnwrap(geometry.surfaces.firstIndex { $0.id == OpeningTestRooms.southDoorID })
        geometry.surfaces[index].transform = geometry.surfaces[index].transform.rotatedAboutWorldY(radians: .pi)
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .open, geometry: geometry).swingSign, -1)
    }

    func testTheUserCanFlipTheHingeAndTheSwing() throws {
        var details = OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID)
        details.hingeFlipped = true
        details.swingFlipped = true
        let flipped = try plan(OpeningTestRooms.southDoorID, .open, details: details)
        XCTAssertEqual(flipped.hingeSign, 1)
        XCTAssertEqual(flipped.swingSign, -1)
    }

    func testTheHingeChoiceSurvivesTurningTheRoom() throws {
        let turned = try OpeningTestRooms.rotated(try OpeningTestRooms.classroom(), radians: 0.7, offset: SIMD3(2, 0, -5))
        XCTAssertEqual(try plan(OpeningTestRooms.northDoorID, .open, geometry: turned).hingeSign, 1)
        XCTAssertEqual(try plan(OpeningTestRooms.northDoorID, .open, geometry: turned).swingSign, 1)
    }

    // MARK: Leaf and pane

    func testAnOpenDoorLeafTurnsAboutItsHingeEdgeByEightyDegrees() throws {
        let open = try plan(OpeningTestRooms.southDoorID, .open)
        XCTAssertEqual(open.leafAngleDegrees, 80, accuracy: 0.001)
        let leaf = try part("leaf", in: open)
        XCTAssertEqual(leaf.rotationAxis, SIMD3(0, 1, 0))
        let closedLeaf = try part("leaf", in: try plan(OpeningTestRooms.southDoorID, .closed))
        let leafWidth: Float = {
            if case let .box(size, _) = closedLeaf.shape { return size.x }
            return 0
        }()
        // The hinge edge (local -X side here) stays where it was; the free edge moves into the room (+Z).
        let hingeX = closedLeaf.position.x - leafWidth / 2
        let rotation = simd_quatf(angle: leaf.rotationRadians, axis: leaf.rotationAxis)
        let hingeEdge = leaf.position + rotation.act(SIMD3(-leafWidth / 2, 0, 0))
        let freeEdge = leaf.position + rotation.act(SIMD3(leafWidth / 2, 0, 0))
        XCTAssertEqual(hingeEdge.x, hingeX, accuracy: 1e-4)
        XCTAssertEqual(hingeEdge.z, closedLeaf.position.z, accuracy: 1e-4)
        XCTAssertGreaterThan(freeEdge.z, leafWidth * 0.9)
    }

    func testAPartlyOpenDoorIsAtThirtyDegreesAndAClosedOneIsFlush() throws {
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .partiallyOpen).leafAngleDegrees, 30, accuracy: 0.001)
        let closed = try plan(OpeningTestRooms.southDoorID, .closed)
        XCTAssertEqual(closed.leafAngleDegrees, 0)
        XCTAssertEqual(try part("leaf", in: closed).rotationRadians, 0)
        XCTAssertEqual(closed.parts, FurnitureDesigner.openingParts(kind: .door, width: 0.9, height: 2.1, depth: depth))
    }

    func testTheHandleMovesWithTheLeaf() throws {
        let open = try plan(OpeningTestRooms.southDoorID, .open)
        XCTAssertEqual(try part("handle", in: open).rotationRadians, try part("leaf", in: open).rotationRadians)
        XCTAssertGreaterThan(try part("handle", in: open).position.z, 0.3)
    }

    func testTheHandleIsOnTheFreeEdgeForEveryHingeAndSwing() throws {
        for door in [OpeningTestRooms.southDoorID, OpeningTestRooms.northDoorID] {
            for hingeFlipped in [false, true] {
                for swingFlipped in [false, true] {
                    let details = OpeningAnnotation(surfaceID: door, hingeFlipped: hingeFlipped, swingFlipped: swingFlipped)
                    for state in [SurfaceOpeningState.closed, .partiallyOpen, .open] {
                        let drawn = try plan(door, state, details: details)
                        let handle = try part("handle", in: drawn)
                        let hingeX = drawn.hingeSign * (0.9 / 2 - 0.05)
                        let fromHinge = simd_distance(SIMD2(handle.position.x, handle.position.z), SIMD2(hingeX, 0))
                        let label = "door \(door) hinge \(drawn.hingeSign) swing \(drawn.swingSign) \(state)"
                        XCTAssertGreaterThan(fromHinge, 0.55, "the handle is far from the hinge: \(label)")
                        if state == .closed {
                            XCTAssertEqual(handle.position.x.sign == .minus ? Float(-1) : 1, -drawn.hingeSign, label)
                        }
                    }
                }
            }
        }
    }

    func testAnOpenWindowTiltsItsPaneIntoTheRoom() throws {
        let open = try plan(OpeningTestRooms.eastWindowID, .open)
        XCTAssertGreaterThan(open.paneTiltDegrees, 0)
        let glass = try part("glass", in: open)
        XCTAssertEqual(glass.rotationAxis, SIMD3(1, 0, 0))
        // The top of the pane leans into the room (local +Z for this window), the bottom stays in the frame.
        XCTAssertGreaterThan(glass.position.z, 0.05)
        let partly = try plan(OpeningTestRooms.eastWindowID, .partiallyOpen)
        XCTAssertLessThan(partly.paneTiltDegrees, open.paneTiltDegrees)
        XCTAssertGreaterThan(partly.paneTiltDegrees, 0)
        let closed = try plan(OpeningTestRooms.eastWindowID, .closed)
        XCTAssertEqual(closed.paneTiltDegrees, 0)
        // Task b108: flat in the wall as before, with its pane filled so it reads as closed.
        XCTAssertEqual(closed.parts.map(\.position), FurnitureDesigner.openingParts(kind: .window, width: 1.5, height: 1.2, depth: depth).map(\.position))
        XCTAssertEqual(try plan(OpeningTestRooms.eastWindowID, .doesNotOpen).parts, closed.parts)
    }

    /// Task 103 (the owner, build 97: "the open window drawings look HORRIBLE, like a cross weirdly sticking out"): an
    /// open or partly open window is one glass pane with a thin sash, tilted in from its bottom hinge. No cross of
    /// bars, and seen from the front nothing reaches past the frame; nothing leaves the wall on the outside.
    func testAnOpenWindowIsOnePaneTiltedInWithNothingPastItsFrame() throws {
        let width: Float = 1.5, height: Float = 1.2
        for state in [SurfaceOpeningState.open, .partiallyOpen] {
            let open = try plan(OpeningTestRooms.eastWindowID, state)
            let names = Set(open.parts.map(\.name))
            XCTAssertFalse(names.contains("barVertical") || names.contains("barHorizontal"), "\(state): no cross")
            XCTAssertTrue(OpeningDrawing.sashParts.isSubset(of: names), "\(state): a sash around the pane")
            for name in ["frameLeft", "frameRight", "frameTop", "frameBottom"] {
                XCTAssertEqual(try part(name, in: open).rotationRadians, 0, "\(state): the frame stays in the wall")
            }
            for part in open.parts {
                guard case let .box(size, _) = part.shape else { continue }
                let turn = simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
                for x in [-size.x / 2, size.x / 2] {
                    for y in [-size.y / 2, size.y / 2] {
                        for z in [-size.z / 2, size.z / 2] {
                            let corner = part.position + turn.act(SIMD3(x, y, z))
                            let label = "\(state) \(part.name) \(corner)"
                            XCTAssertLessThanOrEqual(abs(corner.x), width / 2 + 1e-4, label)
                            XCTAssertLessThanOrEqual(abs(corner.y), height / 2 + 1e-4, label)
                            XCTAssertGreaterThanOrEqual(corner.z * open.swingSign, -depth / 2 - 1e-4, "not out of the wall's outer face: \(label)")
                        }
                    }
                }
            }
            // Tilted in, but close to the frame: the top of the pane comes in no more than a third of a meter.
            let sashTop = try part("sashTop", in: open)
            XCTAssertGreaterThan(sashTop.position.z * open.swingSign, 0.05, "\(state): the top leans into the room")
            XCTAssertLessThan(sashTop.position.z * open.swingSign, 0.35, "\(state)")
        }
        // Closed, it is the closed window as before, cross included.
        XCTAssertTrue(try plan(OpeningTestRooms.eastWindowID, .closed).parts.contains { $0.name == "barVertical" })
        XCTAssertFalse(try plan(OpeningTestRooms.eastWindowID, .closed).parts.contains { OpeningDrawing.sashParts.contains($0.name) })
    }

    func testNotKnownIsDrawnClosed() throws {
        let unknown = try plan(OpeningTestRooms.southDoorID, .unknown)
        XCTAssertEqual(unknown.leafAngleDegrees, 0)
        XCTAssertEqual(unknown.parts, try plan(OpeningTestRooms.southDoorID, .closed).parts)
    }

    // MARK: Name plates (task b85: a name instead of the "?")

    func testEveryDoorAndWindowCarriesItsNameInEveryState() throws {
        let room = try OpeningTestRooms.classroom()
        for id in [OpeningTestRooms.southDoorID, OpeningTestRooms.northDoorID, OpeningTestRooms.eastWindowID, OpeningTestRooms.westWindowID] {
            let surface = try XCTUnwrap(OpeningTestRooms.surface(id, in: room))
            for state in SurfaceOpeningState.allCases {
                let drawn = OpeningDrawing.plan(surface: surface, geometry: room, state: state, details: nil, name: "Front Window", depth: depth)
                XCTAssertEqual(drawn.namePlate, "Front Window", "\(id) \(state)")
                // Where the "?" sat: the middle of the opening, a little way out on the room side.
                XCTAssertEqual(drawn.namePlatePosition.x, 0, "\(id) \(state)")
                XCTAssertEqual(drawn.namePlatePosition.y, 0, "\(id) \(state)")
                XCTAssertGreaterThan(drawn.namePlatePosition.z * drawn.swingSign, depth / 2, "on the room side: \(id) \(state)")
            }
        }
    }

    func testAnOpeningWithoutANameIsCalledDoorOrWindow() throws {
        let room = try OpeningTestRooms.classroom()
        let door = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.southDoorID, in: room))
        let window = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.eastWindowID, in: room))
        XCTAssertEqual(OpeningDrawing.plan(surface: door, geometry: room, state: .closed, details: nil, depth: depth).namePlate, "Door")
        XCTAssertEqual(OpeningDrawing.plan(surface: window, geometry: room, state: .unknown, details: nil, name: "  ", depth: depth).namePlate, "Window")
    }

    func testTheDescriptionSaysWhatIsDrawn() throws {
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .open).drawnDescription, "open leaf=80 plate=Door")
        XCTAssertEqual(try plan(OpeningTestRooms.eastWindowID, .closed).drawnDescription, "closed pane=0 glass=filled plate=Window")
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .unknown).drawnDescription, "unknown leaf=0 plate=Door")
    }
}
