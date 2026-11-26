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

    /// Every corner of every part of a plan, in the opening's own frame.
    private func corners(of part: FurniturePart) -> [SIMD3<Float>] {
        guard case let .box(size, _) = part.shape else { return [] }
        let turn = simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
        var result: [SIMD3<Float>] = []
        for x in [-size.x / 2, size.x / 2] {
            for y in [-size.y / 2, size.y / 2] {
                for z in [-size.z / 2, size.z / 2] {
                    result.append(part.position + turn.act(SIMD3(x, y, z)))
                }
            }
        }
        return result
    }

    private func span(_ names: Set<String>, in plan: OpeningDrawingPlan, _ axis: KeyPath<SIMD3<Float>, Float>) -> (low: Float, high: Float) {
        let values = plan.parts.filter { names.contains($0.name) }.flatMap(corners(of:)).map { $0[keyPath: axis] }
        return (values.min() ?? .nan, values.max() ?? .nan)
    }

    /// Task 106 (the owner: "focus on US windows"): an open window is a double hung window, the most common kind in
    /// the US. The upper sash stays at the top on the outer side; the lower sash, on the room side, is raised in front
    /// of it, leaving a clear gap at the bottom of the opening: half the inner height open, a fifth partly open.
    func testAnOpenWindowHasItsLowerSashRaisedInFrontOfTheUpperOne() throws {
        let width: Float = 1.5, height: Float = 1.2, frame: Float = 0.05
        let bottom = -height / 2 + frame, top = height / 2 - frame, inner = height - frame * 2
        for (state, share) in [(SurfaceOpeningState.open, Float(0.5)), (.partiallyOpen, 0.2)] {
            let open = try plan(OpeningTestRooms.eastWindowID, state)
            XCTAssertEqual(open.openGapShare, share, "\(state)")
            XCTAssertEqual(open.leafAngleDegrees, 0, "\(state)")
            let names = Set(open.parts.map(\.name))
            XCTAssertTrue(OpeningDrawing.upperSashParts.isSubset(of: names), "\(state): the upper sash")
            XCTAssertTrue(OpeningDrawing.lowerSashParts.isSubset(of: names), "\(state): the lower sash")
            XCTAssertTrue(names.isDisjoint(with: OpeningDrawing.closedPaneParts), "\(state): no closed pane, no cross")
            for name in ["frameLeft", "frameRight", "frameTop", "frameBottom"] {
                XCTAssertEqual(try part(name, in: open).position, try part(name, in: plan(OpeningTestRooms.eastWindowID, .closed)).position, "\(state): the frame stays")
            }
            for part in open.parts {
                XCTAssertEqual(part.rotationRadians, 0, "\(state) \(part.name): nothing is turned")
            }
            // The upper sash fills the top half of the opening; the lower sash is raised by the gap.
            let upper = span(OpeningDrawing.upperSashParts, in: open, \.y)
            XCTAssertEqual(upper.low, bottom + inner / 2, accuracy: 1e-4, "\(state)")
            XCTAssertEqual(upper.high, top, accuracy: 1e-4, "\(state)")
            let lower = span(OpeningDrawing.lowerSashParts, in: open, \.y)
            XCTAssertEqual(lower.low, bottom + share * inner, accuracy: 1e-4, "\(state): the clear gap at the bottom")
            XCTAssertEqual(lower.high - lower.low, inner / 2, accuracy: 1e-4, "\(state): each sash is half the opening")
            // Nothing is drawn in the gap.
            for part in open.parts where !part.name.hasPrefix("frame") {
                XCTAssertGreaterThanOrEqual(corners(of: part).map(\.y).min() ?? 0, lower.low - 1e-4, "\(state) \(part.name): the gap is clear")
            }
            // The lower sash is on the room side, the upper on the outer side, and their glass doesn't touch.
            let lowerZ = span(OpeningDrawing.lowerSashParts, in: open, \.z), upperZ = span(OpeningDrawing.upperSashParts, in: open, \.z)
            XCTAssertGreaterThan(min(lowerZ.low * open.swingSign, lowerZ.high * open.swingSign), 0, "\(state): lower sash in front, on the room side")
            XCTAssertLessThan(max(upperZ.low * open.swingSign, upperZ.high * open.swingSign), 0, "\(state): upper sash behind, on the outer side")
            // The glass of each sash stands out of the review's 2 cm wall on its own side, so it shows from both sides.
            let lowerGlass = span(["lowerGlass"], in: open, \.z), upperGlass = span(["upperGlass"], in: open, \.z)
            XCTAssertGreaterThan(max(lowerGlass.low * open.swingSign, lowerGlass.high * open.swingSign), 0.01, "\(state)")
            XCTAssertLessThan(min(upperGlass.low * open.swingSign, upperGlass.high * open.swingSign), -0.01, "\(state)")
            XCTAssertEqual(try part("lowerGlass", in: open).material, .closedPane, "\(state): the same soft blue glass")
            XCTAssertEqual(try part("upperGlass", in: open).material, .closedPane, "\(state)")
            XCTAssertEqual(try part("lowerSashTop", in: open).material, .painted, "\(state): rails in the frame's paint")
        }
        let open = try plan(OpeningTestRooms.eastWindowID, .open), partly = try plan(OpeningTestRooms.eastWindowID, .partiallyOpen)
        XCTAssertGreaterThan(open.openGapShare, partly.openGapShare, "open more, partly open less")
        let closed = try plan(OpeningTestRooms.eastWindowID, .closed)
        XCTAssertEqual(closed.openGapShare, 0)
        // Task b108: flat in the wall as before, with its pane filled so it reads as closed, cross included.
        XCTAssertEqual(closed.parts.map(\.position), FurnitureDesigner.openingParts(kind: .window, width: width, height: height, depth: depth).map(\.position))
        XCTAssertTrue(closed.parts.contains { $0.name == "barVertical" })
        XCTAssertTrue(Set(closed.parts.map(\.name)).isDisjoint(with: OpeningDrawing.lowerSashParts.union(OpeningDrawing.upperSashParts)))
        XCTAssertEqual(try plan(OpeningTestRooms.eastWindowID, .doesNotOpen).parts, closed.parts)
    }

    /// Nothing reaches past the frame seen from the front, and nothing leaves the opening's depth on either face, for
    /// either side the room is on and for a small window.
    func testAnOpenWindowStaysInsideItsFrame() throws {
        var details = OpeningAnnotation(surfaceID: OpeningTestRooms.eastWindowID)
        details.swingFlipped = true
        for flipped in [nil, details] {
            for state in [SurfaceOpeningState.open, .partiallyOpen] {
                let open = try plan(OpeningTestRooms.eastWindowID, state, details: flipped)
                for part in open.parts {
                    for corner in corners(of: part) {
                        let label = "\(state) flipped \(flipped != nil) \(part.name) \(corner)"
                        XCTAssertLessThanOrEqual(abs(corner.x), 1.5 / 2 + 1e-4, label)
                        XCTAssertLessThanOrEqual(abs(corner.y), 1.2 / 2 + 1e-4, label)
                        XCTAssertLessThanOrEqual(abs(corner.z), depth / 2 + 1e-4, "inside the opening's depth: \(label)")
                    }
                }
            }
        }
        let room = try OpeningTestRooms.classroom()
        var small = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.eastWindowID, in: room))
        small.dimensions = CodableVector3(x: 0.3, y: 0.25, z: 0)
        let drawn = OpeningDrawing.plan(surface: small, geometry: room, state: .open, details: nil, depth: depth)
        for part in drawn.parts {
            for corner in corners(of: part) {
                XCTAssertLessThanOrEqual(abs(corner.x), 0.15 + 1e-4, "\(part.name)")
                XCTAssertLessThanOrEqual(abs(corner.y), 0.125 + 1e-4, "\(part.name)")
            }
        }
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
        XCTAssertEqual(try plan(OpeningTestRooms.eastWindowID, .closed).drawnDescription, "closed gap=0 glass=filled plate=Window")
        XCTAssertEqual(try plan(OpeningTestRooms.southDoorID, .unknown).drawnDescription, "unknown leaf=0 plate=Door")
    }
}
