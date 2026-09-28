import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentDirectionMappingTests: XCTestCase {
    private let ceiling = VentDirectionFrame(normal: SIMD3(0, -1, 0), widthAxis: SIMD3(1, 0, 0))
    private let floor = VentDirectionFrame(normal: SIMD3(0, 1, 0), widthAxis: SIMD3(0, 0, -1))
    /// A wall facing into the room along +Z, turned 30 degrees about world up.
    private let rotatedWallNormal = simd_quatf(angle: .pi / 6, axis: SIMD3(0, 1, 0)).act(SIMD3<Float>(0, 0, 1))
    private var rotatedWall: VentDirectionFrame { VentDirectionFrame(normal: rotatedWallNormal, widthAxis: SIMD3(1, 0, 0)) }

    // MARK: Surfaces and choices

    func testSurfaceComesFromTheNormal() {
        XCTAssertEqual(ceiling.surface, .ceiling)
        XCTAssertEqual(floor.surface, .floor)
        XCTAssertEqual(rotatedWall.surface, .wall)
        XCTAssertEqual(VentDirectionFrame(normal: nil, widthAxis: SIMD3(1, 0, 0)).surface, .ceiling, "A vent without a measured normal is taken as the usual ceiling supply.")
    }

    func testChoicesPerSurfaceUseThePlainWords() {
        XCTAssertEqual(VentDirectionChoice.choices(for: .ceiling).map(\.title), ["Straight down", "To all sides", "To two sides", "To one side", "Not sure"])
        XCTAssertEqual(VentDirectionChoice.choices(for: .wall).map(\.title), ["Straight out", "Out and down", "Out and up", "Along the wall to the left", "Along the wall to the right", "Not sure"])
        XCTAssertEqual(VentDirectionChoice.choices(for: .floor).map(\.title), ["Straight up", "Up and to one side", "Not sure"])
        XCTAssertEqual(VentDirectionChoice.allCases.filter(\.needsSide), [.toTwoSides, .toOneSide, .upAndToOneSide])
    }

    // MARK: Dial

    func testDialPositionsOnACeilingArePlanViewDirections() {
        // Plan view with the vent's width axis (+X) at the top: right of it is +Z.
        let expected: [SIMD3<Float>] = [
            SIMD3(1, 0, 0), SIMD3(0.7071, 0, 0.7071), SIMD3(0, 0, 1), SIMD3(-0.7071, 0, 0.7071),
            SIMD3(-1, 0, 0), SIMD3(-0.7071, 0, -0.7071), SIMD3(0, 0, -1), SIMD3(0.7071, 0, -0.7071),
        ]
        for (position, vector) in zip(VentDialPosition.allCases, expected) {
            assertClose(ceiling.direction(of: position), vector, "\(position)")
        }
    }

    func testDialTopFollowsATurnedCeilingVent() {
        let turned = VentDirectionFrame(normal: SIMD3(0, -1, 0), widthAxis: SIMD3(0, 0.2, -1))
        assertClose(turned.direction(of: .top), SIMD3(0, 0, -1))
        assertClose(turned.direction(of: .right), SIMD3(1, 0, 0))
    }

    func testDialPositionsOnARotatedWallAreSeenFacingTheWall() {
        let n = rotatedWallNormal
        // Facing the wall means looking along -n. The right hand is then -n x up.
        let right = simd_normalize(simd_cross(-n, SIMD3(0, 1, 0)))
        assertClose(right, SIMD3(cos(Float.pi / 6), 0, -sin(Float.pi / 6)))
        let up = SIMD3<Float>(0, 1, 0)
        let expected: [SIMD3<Float>] = [
            up, simd_normalize(up + right), right, simd_normalize(right - up),
            -up, simd_normalize(-up - right), -right, simd_normalize(up - right),
        ]
        for (position, vector) in zip(VentDialPosition.allCases, expected) {
            assertClose(rotatedWall.direction(of: position), vector, "\(position)")
            XCTAssertEqual(simd_dot(rotatedWall.direction(of: position), n), 0, accuracy: 1e-5, "dial directions lie in the wall")
        }
    }

    func testTappingNearAPositionPicksIt() {
        XCTAssertEqual(VentDialPosition.nearest(to: SIMD2(0.1, 1)), .top)
        XCTAssertEqual(VentDialPosition.nearest(to: SIMD2(0.9, 0.8)), .topRight)
        XCTAssertEqual(VentDialPosition.nearest(to: SIMD2(-1, -0.1)), .left)
        XCTAssertEqual(VentDialPosition.nearest(to: SIMD2(-0.2, 1)), .top)
        XCTAssertNil(VentDialPosition.nearest(to: .zero))
    }

    func testEveryDialPositionHasAName() {
        XCTAssertEqual(VentDialPosition.allCases.map(\.title), ["Top", "Top right", "Right", "Bottom right", "Bottom", "Bottom left", "Left", "Top left"])
    }

    // MARK: Choice to stored values and back

    func testEveryChoiceRoundTripsOnItsSurface() {
        for frame in [ceiling, floor, rotatedWall] {
            for choice in VentDirectionChoice.choices(for: frame.surface) {
                let sides: [VentDialPosition?] = choice.needsSide ? VentDialPosition.allCases : [nil]
                for side in sides {
                    let stored = VentDirectionMapping.storedValues(for: choice, side: side, frame: frame)
                    XCTAssertEqual(VentDirectionMapping.selection(for: stored, frame: frame), .choice(choice, side: side), "\(frame.surface) \(choice) \(String(describing: side))")
                }
            }
        }
    }

    func testCeilingChoicesStoreWhatTheAirflowEstimateReads() throws {
        XCTAssertEqual(VentDirectionMapping.storedValues(for: .straightDown, side: nil, frame: ceiling), VentDirectionStoredValues(dischargePattern: .downward, direction: nil))
        XCTAssertEqual(VentDirectionMapping.storedValues(for: .toAllSides, side: nil, frame: ceiling), VentDirectionStoredValues(dischargePattern: .fourWay, direction: nil))
        XCTAssertEqual(VentDirectionMapping.storedValues(for: .notSure, side: nil, frame: ceiling), VentDirectionStoredValues(dischargePattern: .unknown, direction: nil))
        let oneSide = VentDirectionMapping.storedValues(for: .toOneSide, side: .right, frame: ceiling)
        XCTAssertEqual(oneSide.dischargePattern, .linear)
        assertClose(try XCTUnwrap(oneSide.direction).simd, SIMD3(0, 0, 1))
        let twoSides = VentDirectionMapping.storedValues(for: .toTwoSides, side: .left, frame: ceiling)
        XCTAssertEqual(twoSides.dischargePattern, .custom)
        assertClose(try XCTUnwrap(twoSides.direction).simd, SIMD3(0, 0, -1))
    }

    func testWallAndFloorChoicesStoreTheirDirections() throws {
        let n = rotatedWallNormal
        let right = rotatedWall.dialRight
        let tilt = VentDirectionConstants.tiltDegrees * .pi / 180
        let along = VentDirectionConstants.alongWallDegrees * .pi / 180
        let cases: [(VentDirectionChoice, SIMD3<Float>)] = [
            (.straightOut, n),
            (.outAndDown, cos(tilt) * n - sin(tilt) * SIMD3(0, 1, 0)),
            (.outAndUp, cos(tilt) * n + sin(tilt) * SIMD3(0, 1, 0)),
            (.alongWallLeft, cos(along) * n - sin(along) * right),
            (.alongWallRight, cos(along) * n + sin(along) * right),
        ]
        for (choice, expected) in cases {
            let stored = VentDirectionMapping.storedValues(for: choice, side: nil, frame: rotatedWall)
            XCTAssertEqual(stored.dischargePattern, .linear)
            assertClose(try XCTUnwrap(stored.direction).simd, simd_normalize(expected), "\(choice)")
        }
        let up = VentDirectionMapping.storedValues(for: .upAndToOneSide, side: .top, frame: floor)
        assertClose(try XCTUnwrap(up.direction).simd, simd_normalize(SIMD3(0, 1, -1)))
    }

    func testOlderStoredValuesOpenOnTheMatchingChoice() {
        // The demo room stores its downward supply with the down direction spelled out.
        XCTAssertEqual(VentDirectionMapping.selection(for: VentDirectionStoredValues(dischargePattern: .downward, direction: CodableVector3(x: 0, y: -1, z: 0)), frame: ceiling), .choice(.straightDown, side: nil))
        XCTAssertEqual(VentDirectionMapping.selection(for: VentDirectionStoredValues(dischargePattern: .linear, direction: nil), frame: rotatedWall), .choice(.straightOut, side: nil))
        XCTAssertEqual(VentDirectionMapping.selection(for: VentDirectionStoredValues(dischargePattern: .linear, direction: nil), frame: floor), .choice(.straightUp, side: nil))
    }

    func testValuesThatFitNoChoiceAreCustom() {
        let custom: [VentDirectionStoredValues] = [
            VentDirectionStoredValues(dischargePattern: .custom, direction: nil),
            VentDirectionStoredValues(dischargePattern: .linear, direction: nil),
            VentDirectionStoredValues(dischargePattern: .linear, direction: CodableVector3(x: 0.3, y: -1, z: 0.1)),
            VentDirectionStoredValues(dischargePattern: .fourWay, direction: CodableVector3(x: 1, y: 0, z: 0)),
            VentDirectionStoredValues(dischargePattern: .unknown, direction: CodableVector3(x: 1, y: 0, z: 0)),
        ]
        for stored in custom {
            XCTAssertEqual(VentDirectionMapping.selection(for: stored, frame: ceiling), .custom, "\(stored)")
        }
        XCTAssertEqual(VentDirectionMapping.selection(for: VentDirectionStoredValues(dischargePattern: .downward, direction: nil), frame: rotatedWall), .custom)
    }

    func testASmallDifferenceStillMatchesAndALargeOneDoesNot() {
        let nearlyRight = simd_quatf(angle: 5 * .pi / 180, axis: SIMD3(0, 1, 0)).act(SIMD3<Float>(0, 0, 1))
        XCTAssertEqual(VentDirectionMapping.selection(for: VentDirectionStoredValues(dischargePattern: .linear, direction: CodableVector3(nearlyRight)), frame: ceiling), .choice(.toOneSide, side: .right))
        let between = simd_quatf(angle: 22 * .pi / 180, axis: SIMD3(0, 1, 0)).act(SIMD3<Float>(0, 0, 1))
        XCTAssertEqual(VentDirectionMapping.selection(for: VentDirectionStoredValues(dischargePattern: .linear, direction: CodableVector3(between)), frame: ceiling), .custom)
    }

    private func assertClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), 1e-3, "\(a) is not \(b). \(message)", file: file, line: line)
    }
}
