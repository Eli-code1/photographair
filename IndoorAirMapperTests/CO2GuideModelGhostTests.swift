import XCTest
import simd
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Review 2 of task 127: the white sensor's hold as the camera screen runs it (`CO2GuideModel`), with no camera: a
/// made-up 5 by 5 m room with a desk (its green, the spot) and a bed, looks at 15 a second with made-up cameras and
/// raycast hits. None of the owner's rooms or readings.
@MainActor
final class CO2GuideModelGhostTests: XCTestCase {
    private let floorY: Float = -1.25
    private let up = SIMD3<Float>(0, 1, 0)
    private let step: TimeInterval = 1.0 / 15

    private func room() throws -> RoomGeometry {
        let middle = floorY + 1.2
        func at(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform { try SpatialTransform(translation: SIMD3(x, y, z)) }
        var flat = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        flat.columns.3 = SIMD4<Float>(2.5, floorY, 2.5, 1)
        let walls = [
            RoomSurface(kind: .wall, transform: try at(2.5, middle, 0), dimensions: CodableVector3(x: 5, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try at(2.5, middle, 5), dimensions: CodableVector3(x: 5, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try at(0, middle, 2.5).rotatedAboutWorldY(radians: .pi / 2), dimensions: CodableVector3(x: 5, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try at(5, middle, 2.5).rotatedAboutWorldY(radians: .pi / 2), dimensions: CodableVector3(x: 5, y: 2.4, z: 0)),
            RoomSurface(kind: .floor, transform: try SpatialTransform(validating: flat), dimensions: CodableVector3(x: 5, y: 5, z: 0)),
        ]
        let desk = RoomObject(category: "table", transform: try at(1.5, floorY + 0.375, 1.5), dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.6))
        let bed = RoomObject(category: "bed", transform: try at(3.8, floorY + 0.325, 3.5), dimensions: CodableVector3(x: 1.4, y: 0.65, z: 2.0))
        return RoomGeometry(source: .fixture, surfaces: walls, objects: [desk, bed], capturedAt: Date(timeIntervalSince1970: 0))
    }

    private struct Visit {
        let model: CO2GuideModel
        let spot: SIMD3<Float>
        /// On the bed, 0.65 m up, about 2.8 m from the spot: in the band, no green.
        let bed: SIMD3<Float>
        let floor: SIMD3<Float>
        let person: SIMD3<Float>
    }

    private func visit() throws -> Visit {
        let geometry = try room()
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        let model = CO2GuideModel(zones: zones, geometry: geometry)
        let target = try XCTUnwrap(model.target, "the desk has a spot")
        XCTAssertNotNil(target.patchIndex)
        return Visit(model: model, spot: target.position, bed: SIMD3(3.4, floorY + 0.65, 3.0), floor: SIMD3(2.0, floorY, 2.2),
                     person: SIMD3(target.position.x + 0.9, floorY + 1.3, target.position.z + 0.3))
    }

    /// A camera at `position` looking at `point`.
    private func camera(at position: SIMD3<Float>, lookingAt point: SIMD3<Float>) -> ViewCamera {
        let forward = simd_normalize(point - position)
        let right = simd_normalize(simd_cross(forward, up))
        let cameraUp = simd_cross(right, forward)
        let matrix = simd_float4x4(columns: (SIMD4(right, 0), SIMD4(cameraUp, 0), SIMD4(-forward, 0), SIMD4(position, 1)))
        return ViewCamera(cameraToWorld: matrix, verticalFOVRadians: 1.0, viewportSize: SIMD2(1366, 1024))
    }

    private func hit(_ point: SIMD3<Float>, normal: SIMD3<Float>? = SIMD3(0, 1, 0)) throws -> RaycastHit {
        RaycastHit(transform: try SpatialTransform(translation: point), position: point, normal: normal, trackingQuality: .normal)
    }

    private func wall(_ visit: Visit) throws -> RaycastHit { try hit(SIMD3(visit.spot.x, visit.spot.y + 0.4, 0.01), normal: SIMD3(0, 0, 1)) }

    /// One look of the camera screen: the cross on `aimed` (nil: no surface), the camera looking at `lookAt`.
    private func look(_ visit: Visit, _ aimed: RaycastHit?, lookAt: SIMD3<Float>? = nil, now: TimeInterval) {
        visit.model.update(camera: camera(at: visit.person, lookingAt: lookAt ?? aimed?.position ?? visit.spot), aim: nil,
                           aimedHit: aimed, now: now, reduceMotion: true)
    }

    // 1. The build 102 flip: the spot and the bed every look.
    func testTheFlipBetweenTheSpotAndTheBedNeverMovesTheGhostNorTheMarker() throws {
        let visit = try visit()
        let bed = try hit(visit.bed)
        var now: TimeInterval = 100
        look(visit, nil, now: now)
        let first = try XCTUnwrap(visit.model.ghost?.position)
        for index in 1...150 {
            now += 0.07
            look(visit, index % 2 == 0 ? bed : nil, now: now)
            XCTAssertEqual(visit.model.ghostPlace, .atTheSpot, "look \(index)")
            XCTAssertEqual(visit.model.ghost?.position, first, "look \(index)")
            XCTAssertFalse(visit.model.sensorStandsAtTheAim, "the aim marker doesn't flicker, look \(index)")
        }
        XCTAssertEqual(visit.model.measures.ghost.moves, 0)
    }

    // 2. Floor hits up close with the spot on a top.
    func testTheFloorUpCloseKeepsTheGhostOnTheSpot() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        for _ in 0..<15 { look(visit, try hit(visit.floor), now: now); now += step }
        XCTAssertEqual(visit.model.ghostPlace, .atTheSpot)
        XCTAssertEqual(visit.model.placeHereTakes, .theTopUnderTheSpot)
        XCTAssertEqual(visit.model.placeHereRay, .downUnderTheSpot(visit.spot + SIMD3(0, 0.3, 0)))
    }

    private func onTheBed(_ visit: Visit, from now: inout TimeInterval) throws {
        look(visit, nil, now: now)
        for _ in 0..<6 { now += step; look(visit, try hit(visit.bed), now: now) }
    }

    // 3. A steady 0.3 s on the bed: one move.
    func testASteadyThirdOfASecondOnTheBedMovesTheGhostOnce() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        XCTAssertEqual(visit.model.ghostPlace, .atTheAim)
        XCTAssertEqual(visit.model.ghostAimHit, visit.bed)
        XCTAssertEqual(visit.model.placeHereTakes, .theAim)
        XCTAssertEqual(visit.model.placeHereRay, .theCross)
        XCTAssertEqual(visit.model.measures.ghost.moves, 1, "the recorder counts the hold's one move")
    }

    // 4. The cross leaves the bed for a wall: held there, Place Here goes straight down under it.
    func testHeldOnTheBedPlaceHereTakesTheSurfaceUnderTheGhost() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        now += step
        look(visit, try wall(visit), lookAt: visit.bed, now: now)
        XCTAssertEqual(visit.model.ghostPlace, .atTheAim, "held")
        XCTAssertEqual(visit.model.placeHereRay, .downUnderTheGhost(visit.bed + SIMD3(0, 0.3, 0)))
        XCTAssertTrue(visit.model.isUnderTheGhost(try hit(visit.bed + SIMD3(0.01, -0.01, 0))))
        XCTAssertFalse(visit.model.isUnderTheGhost(try hit(visit.bed + SIMD3(0, 0.06, 0))), "a book 6 cm higher")
    }

    // 5. The camera turned away while held: nothing is stored.
    func testAHeldGhostOffTheScreenStoresNothing() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        now += step
        let away = visit.person + (visit.person - visit.bed)
        look(visit, try wall(visit), lookAt: away, now: now)
        XCTAssertEqual(visit.model.ghostPlace, .atTheAim)
        XCTAssertEqual(visit.model.placeHereTakes, .nothing)
        XCTAssertEqual(visit.model.placeHereRay, .nothing)
    }

    // 6. Half a second after the cross left: back on the spot.
    func testHalfASecondAfterTheCrossLeftTheGhostIsBackOnTheSpot() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        let wall = try wall(visit)
        // The wall and the floor (both no place for the sensor): back to the spot within the drop back time.
        var index = 0
        while visit.model.ghostPlace == .atTheAim, index < 30 {
            now += step
            index += 1
            look(visit, index % 2 == 0 ? wall : try hit(visit.floor), lookAt: visit.bed, now: now)
        }
        XCTAssertEqual(visit.model.ghostPlace, .atTheSpot)
        XCTAssertNil(visit.model.ghostAimHit)
        XCTAssertLessThanOrEqual(Double(index) * step, CO2GuideConstants.ghostDropBackSeconds + 2 * step)
        XCTAssertEqual(visit.model.measures.ghost.moves, 2, "to the bed, back to the spot")
    }

    // 7. Review 2, I1: the tap's own hit meets the floor under a ghost on the bed.
    func testATapWhoseCrossMeetsTheFloorStoresTheSurfaceUnderTheGhost() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        XCTAssertEqual(visit.model.placeHereRay, .theCross)
        XCTAssertEqual(visit.model.placeHereRay(afterTheCrossMet: try hit(visit.floor)), .downUnderTheGhost(visit.bed + SIMD3(0, 0.3, 0)),
                       "never the floor, 0.65 m under the ghost")
        XCTAssertEqual(visit.model.placeHereRay(afterTheCrossMet: try hit(visit.bed, normal: SIMD3(0, 0.6, 0.8))),
                       .downUnderTheGhost(visit.bed + SIMD3(0, 0.3, 0)), "the bed not level on this look")
        XCTAssertNil(visit.model.placeHereRay(afterTheCrossMet: try hit(visit.bed + SIMD3(0.05, 0.01, 0))), "the ghost's own surface: stored")
    }

    // 8. Forgotten (as after a target change): the next look shows at once.
    func testAForgottenHoldShowsTheNextLookAtOnce() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        visit.model.forgetTheHeldSensor()
        XCTAssertNil(visit.model.ghostAimHit)
        now += step
        look(visit, try wall(visit), now: now)
        XCTAssertEqual(visit.model.ghostPlace, .atTheSpot, "at once, no hold left from before")
    }

    // 9. The recorder: the soft bed that never held.
    func testTheSoftBedThatNeverHeldIsKeptForTheRecorder() throws {
        let visit = try visit()
        var now: TimeInterval = 100
        look(visit, nil, now: now)
        now += step
        look(visit, try hit(visit.bed), now: now)
        XCTAssertEqual(visit.model.ghostPlace, .atTheSpot)
        XCTAssertEqual(visit.model.unheldAim, visit.bed, "Place Here on the spot now says the cross was on the bed")
        now += step
        look(visit, nil, now: now)
        XCTAssertNil(visit.model.unheldAim)
    }

    // Review 3, Minor 2: the green as the app draws it, lifted onto the live top the iPad found 2 cm under the box.
    func testTheLiftedGreenIsTheTargetsGreenAndOneSurface() throws {
        let geometry = try room()
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        let model = CO2GuideModel(zones: zones, geometry: geometry)
        let desk = try XCTUnwrap(model.target?.objectID)
        var live = MonitorSpotLiveTops(spots: zones.spots, geometry: geometry)
        let realTop = floorY + 0.75 - 0.02
        let places: [SIMD2<Float>] = [SIMD2(1.1, 1.35), SIMD2(1.4, 1.65), SIMD2(1.7, 1.4), SIMD2(1.9, 1.6), SIMD2(1.25, 1.5), SIMD2(1.75, 1.55)]
        for pass in 0..<30 {
            for (index, place) in places.enumerated() {
                live.read(SIMD3(place.x, realTop, place.y), normal: up, at: Double(pass * places.count + index) * 0.1)
            }
        }
        XCTAssertEqual(try XCTUnwrap(live.state(of: desk).drawnY), realTop, accuracy: 0.005, "the desk's real top is found")
        model.liveTopsChanged(live, shown: live.shown(zones.spots))
        let target = try XCTUnwrap(model.target)
        let spot = try XCTUnwrap(model.spotOnTheTop)
        XCTAssertEqual(spot.y, realTop, accuracy: 0.005, "the spot stands on the lifted green")
        let person = SIMD3(spot.x + 0.9, floorY + 1.3, spot.z + 0.3)
        let visit = Visit(model: model, spot: spot, bed: SIMD3(3.4, floorY + 0.65, 3.0), floor: SIMD3(2.0, floorY, 2.2), person: person)
        // The lifted green 20 cm along the desk from the spot, read at the real top.
        let onTheGreen = SIMD3(spot.x - 0.2, realTop + 0.005, spot.z)
        XCTAssertNotNil(target.patchIndex)
        // On the bed, then the cross flips between the lifted green and nothing: it waits with the spot, so the ghost
        // leaves the bed at the hold's 0.3 s, not the drop back's 0.5 s.
        var now: TimeInterval = 100
        try onTheBed(visit, from: &now)
        XCTAssertEqual(model.ghostAimHit, visit.bed)
        let started = now + step
        var leftAt: TimeInterval?
        for index in 1...12 {
            now += step
            look(visit, index % 2 == 1 ? try hit(onTheGreen) : nil, lookAt: spot, now: now)
            if leftAt == nil, model.ghostAimHit != visit.bed { leftAt = now }
        }
        XCTAssertLessThan((leftAt ?? 9) - started, CO2GuideConstants.ghostDropBackSeconds - 1e-6, "the lifted green counts as the target's green")
        // Steady on the lifted green: the ghost follows the cross there, and a tap 50 cm on along the same green is the
        // same surface (one patch), so the tap's own hit is stored.
        for _ in 0..<6 { now += step; look(visit, try hit(onTheGreen), lookAt: spot, now: now) }
        XCTAssertEqual(model.ghostPlace, .atTheAim)
        XCTAssertEqual(model.placeHereRay, .theCross)
        XCTAssertNil(model.placeHereRay(afterTheCrossMet: try hit(SIMD3(spot.x + 0.3, realTop - 0.005, spot.z))), "one surface: the tap's hit")
        XCTAssertEqual(model.placeHereRay(afterTheCrossMet: try hit(visit.floor)), .downUnderTheGhost(onTheGreen + SIMD3(0, 0.3, 0)))
        // Review 3, Minor 1: a tap whose raycast met nothing takes the ray under the ghost.
        XCTAssertEqual(model.placeHereRay(afterTheCrossMet: nil), .downUnderTheGhost(onTheGreen + SIMD3(0, 0.3, 0)))
    }

    // Task 133: a room whose scan measured the model off the scan's own frame by 3 degrees and a shift of 30 cm and
    // -10 cm. The model is read as the placing screen reads it (`loadGeometryInTheScanFrame`, AnnotateModel.prepare),
    // so the drawn green, the spot and the white sensor stand on the real desk, where the camera's raycasts land.
    func testTheGreenAndTheGhostUseTheModelMovedIntoTheScansFrame() async throws {
        let real = try room()
        let offset = ScanFrameOffset(turnDegrees: 3, shiftXMeters: 0.30, shiftZMeters: -0.10, turnErrorDegrees: 0.05,
                                     residualMeters: 0.008, wallSamples: 400)
        var saved = real
        saved.surfaces = try real.surfaces.map { surface in
            var copy = surface
            copy.transform = try SpatialTransform(validating: offset.modelFromScan * surface.transform.simdMatrix)
            return copy
        }
        saved.objects = try real.objects.map { object in
            var copy = object
            copy.transform = try SpatialTransform(validating: offset.modelFromScan * object.transform.simdMatrix)
            return copy
        }
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Made up", date: Date(timeIntervalSince1970: 0)))
        let record = try await store.createRoom(projectID: project.id, name: "Room")
        try await store.saveGeometry(saved, projectID: project.id, roomID: record.id)
        var alignment = ScanAlignmentDocument.notChecked(roomID: record.id, at: Date(timeIntervalSince1970: 0), reason: .frameNotHeld)
        alignment.scanFrameOffset = offset
        alignment.scanFrameMeasured = .strong
        try await store.saveArtifact(try JSONCoding.encoder().encode(alignment), kind: .scanAlignment, projectID: project.id, roomID: record.id)

        let desk = try XCTUnwrap(real.objects.first { $0.category == "table" })
        func onTheRealDesk(_ point: SIMD3<Float>, margin: Float = -0.001) -> Bool {
            let local = desk.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
            return abs(local.x) <= desk.dimensions.x / 2 - margin && abs(local.z) <= desk.dimensions.z / 2 - margin
        }

        let loaded = try await store.loadGeometryInTheScanFrame(projectID: project.id, roomID: record.id)
        let geometry = try XCTUnwrap(loaded)
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        let model = CO2GuideModel(zones: zones, geometry: geometry)
        let target = try XCTUnwrap(model.target, "the desk has a spot")
        XCTAssertEqual(target.objectID, desk.id)
        XCTAssertTrue(onTheRealDesk(target.position, margin: 0.05), "the spot is on the real desk")
        let green = try XCTUnwrap(zones.spots.best)
        for point in green.points { XCTAssertTrue(onTheRealDesk(point), "the drawn green at \(point)") }
        for drawing in zones.spots.drawings {
            for point in drawing.positions { XCTAssertTrue(onTheRealDesk(point), "the drawn green's mesh at \(point)") }
        }

        let visit = Visit(model: model, spot: target.position, bed: SIMD3(3.4, floorY + 0.65, 3.0), floor: SIMD3(2.0, floorY, 2.2),
                          person: SIMD3(target.position.x + 0.9, floorY + 1.3, target.position.z + 0.3))
        var now: TimeInterval = 100
        for _ in 0..<15 { look(visit, try hit(visit.floor), now: now); now += step }
        let ghost = try XCTUnwrap(model.ghost?.position)
        XCTAssertTrue(onTheRealDesk(ghost, margin: 0.05), "the white sensor stands on the real desk")
        XCTAssertEqual(model.ghostPlace, .atTheSpot)
        XCTAssertEqual(model.placeHereRay, .downUnderTheSpot(target.position + SIMD3(0, 0.3, 0)), "Place Here casts down onto the real desk")

        // The bug the move fixes: the saved model's green hangs off the real desk.
        let off = try XCTUnwrap(MonitorPlacementZones(geometry: saved, vents: []).spots.best)
        XCTAssertTrue(off.points.contains { !onTheRealDesk($0, margin: -0.05) })
    }
}
