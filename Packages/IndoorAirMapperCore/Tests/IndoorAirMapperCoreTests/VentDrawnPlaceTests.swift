import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 104 (the owner, build 97: "the realignment on CO2 monitor placement showed the supply vent in a different spot
/// from where it is"). The camera view drew each vent where it was saved, while Review in 3D drew it flat on the
/// surface it lies on (`VentSurfaceSnap.drawnTransform`). In the owner's room a return saved 9.5 cm in front of its
/// wall was drawn on the wall in Review in 3D and in the air in the camera. Both screens now draw with the room model
/// (`AnnotationMarkerFactory.hvacMarker` takes it, with no default), so these are the places both draw. A made-up room,
/// not the owner's: the scan's origin about where the iPad was held, so the floor is 1.25 m below it.
final class VentDrawnPlaceTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let floorY: Float = -1.25
    private let wallHeight: Float = 2.4

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// A 4 m by 3 m room, x -2 to 2 and z -3 to 0, its walls facing in.
    private func room() throws -> RoomGeometry {
        let middle = floorY + wallHeight / 2
        let surfaces = [
            RoomSurface(kind: .wall, transform: try transform(0, middle, -3), dimensions: CodableVector3(x: 4, y: wallHeight, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, middle, 0).rotatedAboutWorldY(radians: .pi), dimensions: CodableVector3(x: 4, y: wallHeight, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(-2, middle, -1.5).rotatedAboutWorldY(radians: .pi / 2), dimensions: CodableVector3(x: 3, y: wallHeight, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(2, middle, -1.5).rotatedAboutWorldY(radians: -.pi / 2), dimensions: CodableVector3(x: 3, y: wallHeight, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(0, floorY, -1.5), dimensions: CodableVector3(x: 4, y: 3, z: 0)),
        ]
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: date)
    }

    private func vent(_ type: HVACType, at position: SIMD3<Float>, normal: SIMD3<Float>) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type, transform: try SpatialTransform.planeAligned(center: position, normal: normal),
            widthMeters: 0.3, heightMeters: 0.1, surfaceNormal: CodableVector3(normal),
            detectionMethod: .visionAutomatic, userConfirmed: true, createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true)
        )
    }

    func testAReturnSavedInFrontOfItsWallIsDrawnOnTheWall() throws {
        let geometry = try room()
        let lean: Float = 7 * .pi / 180
        // 9.5 cm out from the wall at x = -2, facing into the room and a little down, as the scan measured it.
        let saved = SIMD3<Float>(-1.905, 1.0, -1.0)
        let wallReturn = try vent(.returnAir, at: saved, normal: SIMD3(cos(lean), -sin(lean), 0))
        let drawn = VentSurfaceSnap.drawnTransform(for: wallReturn, geometry: geometry).position
        XCTAssertEqual(drawn.x, -2, accuracy: 1e-4, "on the wall, where Review in 3D draws it")
        XCTAssertEqual(drawn.y, saved.y, accuracy: 1e-4)
        XCTAssertEqual(drawn.z, saved.z, accuracy: 1e-4)
        XCTAssertEqual(simd_distance(drawn, saved), 0.095, accuracy: 1e-3, "drawn where it was saved, it was 9.5 cm off")
        XCTAssertEqual(VentSurfaceSnap.drawnTransform(for: wallReturn, geometry: nil), wallReturn.transform, "no room model: where saved")
    }

    /// Review S7: the camera draws over the real room, and a vent's saved place came from the camera on the real
    /// grille, while the model's wall may lie several centimetres from the real one. So the camera keeps the saved
    /// place and takes only the turn of the surface: the plate lies flat, square to the wall, where it was saved.
    func testInTheCameraAReturnKeepsItsSavedPlaceAndLiesSquareToItsWall() throws {
        let geometry = try room()
        let lean: Float = 7 * .pi / 180
        let saved = SIMD3<Float>(-1.905, 1.0, -1.0)
        let wallReturn = try vent(.returnAir, at: saved, normal: SIMD3(cos(lean), -sin(lean), 0))
        let camera = VentSurfaceSnap.cameraTransform(for: wallReturn, geometry: geometry)
        XCTAssertEqual(simd_distance(camera.position, saved), 0, accuracy: 1e-4, "where its picture put it, not on the model's wall")
        let review = VentSurfaceSnap.drawnTransform(for: wallReturn, geometry: geometry).simdMatrix
        let matrix = camera.simdMatrix
        for column in 0..<3 {
            XCTAssertEqual(simd_distance(matrix[column], review[column]), 0, accuracy: 1e-4, "turned as Review in 3D turns it, flat to the wall")
        }
        XCTAssertEqual(VentSurfaceSnap.cameraTransform(for: wallReturn, geometry: nil), wallReturn.transform, "no room model: as saved")
        // With task 103's plate drawing: the camera keeps the saved place (no slide out of the model's slabs, which the
        // camera doesn't draw), and the label stands on that plate's top edge, as in Review in 3D.
        let inTheCamera = VentPlateDrawing.drawnInTheCamera(for: wallReturn, in: VentPlateDrawing.Room(geometry: geometry))
        XCTAssertEqual(inTheCamera.transform, camera)
        XCTAssertEqual(inTheCamera.labelAnchor.x, saved.x, accuracy: 1e-4)
        XCTAssertEqual(inTheCamera.labelAnchor.z, saved.z, accuracy: 1e-4)
        XCTAssertEqual(inTheCamera.labelAnchor.y, saved.y + 0.05, accuracy: 0.002, "the top of a 10 cm high plate square to the wall")
    }

    func testAFloorRegisterAndACeilingReturnAreDrawnOnTheirSurfaces() throws {
        let geometry = try room()
        // Against the wall at x = 2, set into the floor, as the scan saves a floor register (on the floor).
        let register = try vent(.supply, at: SIMD3(1.97, floorY, -1.5), normal: SIMD3(0, 1, 0))
        XCTAssertEqual(VentSurfaceSnap.drawnTransform(for: register, geometry: geometry).position, register.transform.position)
        let ceilingY = floorY + wallHeight
        let ceilingReturn = try vent(.returnAir, at: SIMD3(0.5, ceilingY - 0.005, -2), normal: SIMD3(0, -1, 0))
        XCTAssertEqual(VentSurfaceSnap.drawnTransform(for: ceilingReturn, geometry: geometry).position.y, ceilingY, accuracy: 1e-4)
    }
}
