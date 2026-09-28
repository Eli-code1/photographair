import XCTest
import simd
@testable import IndoorAirMapperCore

/// The owner's baseboard supplies were stored with normals 28 and 32 degrees off their wall, because
/// the placement ray hit the louvers. The plate is drawn flat on the wall, and the lean becomes the
/// direction control's preselected choice.
final class VentSurfaceSnapTests: XCTestCase {
    private let demo = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
    private var eastX: Float { demo.geometry.boundsMax?.x ?? .nan }

    private func baseboardVent(normal: SIMD3<Float>, x: Float? = nil, direction: CodableVector3? = nil, pattern: DischargePattern = .unknown) throws -> HVACAnnotation {
        let position = SIMD3<Float>(x ?? eastX - 0.03, 0.2, 0.5)
        return HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform.planeAligned(center: position, normal: normal),
            widthMeters: 0.3, heightMeters: 0.1,
            surfaceNormal: CodableVector3(normal),
            direction: direction,
            dischargePattern: pattern,
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    private func leaningUp(degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        return SIMD3(-cos(angle), sin(angle), 0)
    }

    func testTheOwnersRegistersAreDrawnFlatOnTheirWall() throws {
        for normal in [SIMD3<Float>(-0.87, 0.48, 0.12), leaningUp(degrees: 32)] {
            let vent = try baseboardVent(normal: normal)
            let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: demo.geometry), "\(normal)")
            XCTAssertEqual(pose.surface, .wall)
            XCTAssertLessThan(simd_distance(pose.normal, SIMD3(-1, 0, 0)), 1e-4)
            XCTAssertEqual(pose.transform.position.x, eastX, accuracy: 1e-4, "projected onto the wall")
            XCTAssertEqual(pose.transform.position.y, 0.2, accuracy: 1e-4)
            let localZ = pose.transform.simdMatrix.columns.2
            XCTAssertLessThan(simd_distance(SIMD3(localZ.x, localZ.y, localZ.z), SIMD3(-1, 0, 0)), 1e-4, "the plate lies in the wall")
            XCTAssertEqual(VentSurfaceSnap.note(for: vent, geometry: demo.geometry), "Shown flat on the wall")
        }
    }

    func testTheTurnInThePlaneIsKept() throws {
        let vent = try baseboardVent(normal: SIMD3(-1, 0, 0))
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: demo.geometry))
        XCTAssertLessThan(simd_distance(pose.transform.simdMatrix.columns.0, vent.transform.simdMatrix.columns.0), 1e-4)
    }

    func testAVentFarFromEverySurfaceKeepsItsOwnPose() throws {
        let vent = try baseboardVent(normal: leaningUp(degrees: 30), x: eastX - 0.5)
        XCTAssertNil(VentSurfaceSnap.pose(for: vent, geometry: demo.geometry))
        XCTAssertEqual(VentSurfaceSnap.drawnTransform(for: vent, geometry: demo.geometry), vent.transform)
        XCTAssertNil(VentSurfaceSnap.note(for: vent, geometry: demo.geometry))
    }

    func testAVentLeaningTooFarKeepsItsOwnPose() throws {
        XCTAssertNil(VentSurfaceSnap.pose(for: try baseboardVent(normal: leaningUp(degrees: 50)), geometry: demo.geometry))
    }

    func testWithoutARoomModelOrANormalNothingIsSnapped() throws {
        let vent = try baseboardVent(normal: leaningUp(degrees: 30))
        XCTAssertNil(VentSurfaceSnap.pose(for: vent, geometry: nil))
        var unmeasured = vent
        unmeasured.surfaceNormal = nil
        XCTAssertNil(VentSurfaceSnap.pose(for: unmeasured, geometry: demo.geometry))
    }

    func testAVentFlatOnItsWallGetsNoNote() throws {
        let vent = try baseboardVent(normal: SIMD3(-1, 0, 0), x: eastX)
        XCTAssertNotNil(VentSurfaceSnap.pose(for: vent, geometry: demo.geometry))
        XCTAssertNil(VentSurfaceSnap.note(for: vent, geometry: demo.geometry))
    }

    func testBetweenTwoSurfacesTheOneNearerInAngleWins() throws {
        // Two walls meeting at a 120 degree corner, their normals 60 degrees apart. The vent sits in
        // the corner, 25 degrees from wall A and 35 degrees from wall B.
        let normalA = SIMD3<Float>(0, 0, 1)
        let normalB = simd_quatf(angle: .pi / 3, axis: SIMD3(0, 1, 0)).act(normalA)
        func wall(normal: SIMD3<Float>) throws -> RoomSurface {
            RoomSurface(kind: .wall, transform: try SpatialTransform.planeAligned(center: .zero, normal: normal), dimensions: CodableVector3(x: 4, y: 3, z: 0))
        }
        let geometry = RoomGeometry(source: .fixture, surfaces: [try wall(normal: normalA), try wall(normal: normalB)], capturedAt: Date(timeIntervalSince1970: 0))
        let measured = simd_quatf(angle: 25 * .pi / 180, axis: SIMD3(0, 1, 0)).act(normalA)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(transform: try SpatialTransform(translation: SIMD3(0, 0.5, 0.05)), measuredNormal: measured, geometry: geometry))
        XCTAssertLessThan(simd_distance(pose.normal, normalA), 1e-4)
    }

    func testACeilingVentSnapsToTheCeiling() throws {
        let ceilingY = try XCTUnwrap(demo.geometry.ceilingY)
        let tilted = simd_normalize(SIMD3<Float>(0.3, -1, 0))
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(transform: try SpatialTransform(translation: SIMD3(0, ceilingY - 0.05, 0)), measuredNormal: tilted, geometry: demo.geometry))
        XCTAssertEqual(pose.surface, .ceiling)
        XCTAssertEqual(pose.transform.position.y, ceilingY, accuracy: 1e-4)
        XCTAssertEqual(pose.note, "Shown flat on the ceiling")
    }

    // MARK: Direction from the measurement

    func testTheLeanOfTheMeasuredNormalIsOfferedAsTheChoice() throws {
        let vent = try baseboardVent(normal: SIMD3(-0.87, 0.48, 0.12))
        let form = VentDirectionForm(vent: vent, geometry: demo.geometry)
        XCTAssertEqual(form.frame.surface, .wall)
        XCTAssertLessThan(simd_distance(form.frame.normal, SIMD3(-1, 0, 0)), 1e-4, "the choices are built on the wall, not on the leaning normal")
        XCTAssertEqual(form.selection, .choice(.outAndUp, side: nil))
        XCTAssertTrue(form.isFromMeasurement)
        let saved = form.applied(to: vent)
        XCTAssertEqual(saved.dischargePattern, .linear)
        XCTAssertEqual(VentDirectionForm(vent: saved, geometry: demo.geometry).selection, .choice(.outAndUp, side: nil))
        XCTAssertFalse(VentDirectionForm(vent: saved, geometry: demo.geometry).isFromMeasurement)
    }

    func testAChosenDirectionIsNotReplacedByTheMeasurement() throws {
        let vent = try baseboardVent(normal: leaningUp(degrees: 30), pattern: .custom)
        let form = VentDirectionForm(vent: vent, geometry: demo.geometry)
        XCTAssertEqual(form.selection, .custom)
        XCTAssertFalse(form.isFromMeasurement)
    }

    func testAVentFlatOnItsWallHasNoMeasuredChoice() throws {
        let form = VentDirectionForm(vent: try baseboardVent(normal: SIMD3(-1, 0, 0)), geometry: demo.geometry)
        XCTAssertEqual(form.selection, .choice(.notSure, side: nil))
        XCTAssertFalse(form.isFromMeasurement)
    }
}
