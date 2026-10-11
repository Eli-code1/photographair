import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 47, point 2: when no outline is found, one is offered to pull into shape. Made-up room.
final class VentOutlineOfferTests: XCTestCase {
    /// A room turned by 30 degrees: the near wall runs along `along`, 1 m from the tap, the far
    /// one across it, 3 m away.
    private let along = simd_normalize(SIMD3<Float>(cos(Float.pi / 6), 0, sin(Float.pi / 6)))
    private var across: SIMD3<Float> { simd_normalize(simd_cross(SIMD3(0, 1, 0), along)) }
    private let tap = SIMD3<Float>(0.5, 2.7, -1)

    private func wall(center: SIMD3<Float>, direction: SIMD3<Float>, width: Float = 4) throws -> RoomSurface {
        let x = simd_normalize(direction), y = SIMD3<Float>(0, 1, 0)
        let z = simd_cross(x, y)
        let matrix = simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(center, 1))
        return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: 2.7, z: 0))
    }

    private func walls() throws -> [RoomSurface] {
        let floorPoint = SIMD3<Float>(tap.x, 1.35, tap.z)
        return [
            try wall(center: floorPoint + across * 1, direction: along),
            try wall(center: floorPoint + along * 3, direction: across),
        ]
    }

    private func xAxis(of outline: VentOutline) -> SIMD3<Float> {
        let column = outline.transform.simdMatrix.columns.0
        return SIMD3(column.x, column.y, column.z)
    }

    func testOnACeilingTheOutlineIs30By30CentimetersAtTheTapTurnedAlongTheNearestWall() throws {
        let camera = SIMD3<Float>(0.5, 1.5, 0)
        let outline = try XCTUnwrap(VentOutlineOffer.outline(tap: tap, normal: SIMD3(0, -1, 0), cameraPosition: camera, walls: walls(), seen: nil))
        XCTAssertEqual(outline.widthMeters, 0.30, accuracy: 0.001)
        XCTAssertEqual(outline.heightMeters, 0.30, accuracy: 0.001)
        XCTAssertLessThan(simd_distance(outline.center, tap), 0.001)
        XCTAssertEqual(simd_dot(outline.normal, SIMD3(0, -1, 0)), 1, accuracy: 0.001, "in the plane of the ceiling, facing the camera")
        XCTAssertEqual(abs(simd_dot(xAxis(of: outline), along)), 1, accuracy: 0.001, "turned along the nearest wall")
        for corner in outline.corners { XCTAssertEqual(corner.y, 2.7, accuracy: 0.001) }
    }

    func testOnAWallTheOutlineIs30By15CentimetersAlongTheWall() throws {
        let floorPoint = SIMD3<Float>(tap.x, 1.35, tap.z)
        let onWall = floorPoint + across * 1 + SIMD3(0, 0.9, 0)
        let outline = try XCTUnwrap(VentOutlineOffer.outline(tap: onWall, normal: -across, cameraPosition: onWall - across * 2, walls: walls(), seen: nil))
        XCTAssertEqual(outline.widthMeters, 0.30, accuracy: 0.001)
        XCTAssertEqual(outline.heightMeters, 0.15, accuracy: 0.001)
        XCTAssertEqual(abs(simd_dot(xAxis(of: outline), along)), 1, accuracy: 0.001)
        XCTAssertEqual(simd_dot(outline.normal, -across), 1, accuracy: 0.001)
    }

    func testOnAFloorTheOutlineIs30By15Centimeters() throws {
        let onFloor = SIMD3<Float>(tap.x, 0, tap.z)
        let outline = try XCTUnwrap(VentOutlineOffer.outline(tap: onFloor, normal: SIMD3(0, 1, 0), cameraPosition: onFloor + SIMD3(0, 1.4, 0.8), walls: walls(), seen: nil))
        XCTAssertEqual(outline.widthMeters, 0.30, accuracy: 0.001)
        XCTAssertEqual(outline.heightMeters, 0.15, accuracy: 0.001)
        XCTAssertEqual(abs(simd_dot(xAxis(of: outline), along)), 1, accuracy: 0.001)
    }

    func testAVentTheAppSawThereGivesItsSize() throws {
        let seen = candidate(width: 1.20, height: 0.11)
        let outline = try XCTUnwrap(VentOutlineOffer.outline(tap: tap, normal: SIMD3(0, -1, 0), cameraPosition: SIMD3(0.5, 1.5, 0), walls: walls(), seen: seen))
        XCTAssertEqual(outline.widthMeters, 1.20, accuracy: 0.001)
        XCTAssertEqual(outline.heightMeters, 0.11, accuracy: 0.001)
        // A seen size that is not one of a vent is not offered: the plain size is.
        let tile = candidate(width: 2.5, height: 2.5)
        let plain = try XCTUnwrap(VentOutlineOffer.outline(tap: tap, normal: SIMD3(0, -1, 0), cameraPosition: SIMD3(0.5, 1.5, 0), walls: walls(), seen: tile))
        XCTAssertEqual(plain.widthMeters, 0.30, accuracy: 0.001)
    }

    func testWithoutWallsAnOutlineIsStillOfferedInThePlaneOfTheSurface() throws {
        let outline = try XCTUnwrap(VentOutlineOffer.outline(tap: tap, normal: SIMD3(0, -1, 0), cameraPosition: SIMD3(0.5, 1.5, 0), walls: [], seen: nil))
        XCTAssertEqual(outline.widthMeters, 0.30, accuracy: 0.001)
        XCTAssertEqual(abs(xAxis(of: outline).y), 0, accuracy: 0.001)
    }

    /// The normal ARKit gives may point either way; the outline faces the camera.
    func testTheOutlineFacesTheCamera() throws {
        let outline = try XCTUnwrap(VentOutlineOffer.outline(tap: tap, normal: SIMD3(0, 1, 0), cameraPosition: SIMD3(0.5, 1.5, 0), walls: walls(), seen: nil))
        XCTAssertEqual(outline.normal.y, -1, accuracy: 0.001)
        XCTAssertEqual(outline.heightMeters, 0.30, accuracy: 0.001, "a ceiling, as the camera sees it")
    }

    func testNothingIsOfferedWithoutAUsableTap() throws {
        XCTAssertNil(VentOutlineOffer.outline(tap: SIMD3(.nan, 0, 0), normal: SIMD3(0, -1, 0), cameraPosition: .zero, walls: try walls(), seen: nil))
        XCTAssertNil(VentOutlineOffer.outline(tap: tap, normal: .zero, cameraPosition: .zero, walls: try walls(), seen: nil))
    }

    func testTheSizeSourceSaysWhoSetTheSize() {
        XCTAssertEqual(VentOutlineOrigin.found.sizeSource, .measuredByApp)
        XCTAssertEqual(VentOutlineOrigin.offered.sizeSource, .userEntered, "the app did not measure an outline it offered")
        XCTAssertEqual(VentOutlineOrigin.seen.sizeSource, .measuredByApp)
    }

    func testAnOutlineWhoseCornersWereDraggedWasSetByTheUser() {
        XCTAssertEqual(VentOutlineOrigin.found.afterCornerMoved, .adjusted)
        XCTAssertEqual(VentOutlineOrigin.seen.afterCornerMoved, .adjusted)
        XCTAssertEqual(VentOutlineOrigin.offered.afterCornerMoved, .offered, "an offered outline stays offered, so its text stays")
        XCTAssertEqual(VentOutlineOrigin.adjusted.afterCornerMoved, .adjusted)
        XCTAssertEqual(VentOutlineOrigin.adjusted.sizeSource, .userEntered, "a size pulled into shape by hand is not measured by the app")
    }

    func testTheTextsArePlain() {
        XCTAssertEqual(VentOutlineTexts.offeredMessage, "The app could not find the edges. Pull the corners to the edges of the vent.")
        XCTAssertTrue(AppMessage.annotateEdgesNotFound.texts.contains(VentOutlineTexts.offeredMessage))
        XCTAssertTrue(AppMessage.annotateOutlineHints.texts.contains(VentOutlineTexts.setByYouNote))
        XCTAssertEqual(AppMessage.annotateEdgesNotFound.kind, .information)
        for text in [VentOutlineTexts.offeredMessage, VentOutlineTexts.setByYouNote] {
            for word in ["tracking", "frame", "coordinate", "\u{2014}", "!"] { XCTAssertFalse(text.lowercased().contains(word), text) }
        }
    }

    private func candidate(width: Float, height: Float) -> HVACCandidate {
        var candidate = HVACCandidatesDocument.demo(roomID: UUID()).candidates[0]
        candidate.center = CodableVector3(tap)
        candidate.normal = CodableVector3(x: 0, y: -1, z: 0)
        candidate.widthMeters = width
        candidate.heightMeters = height
        return candidate
    }
}
