import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 133: a made-up 5 by 5 m room around the scan's origin, with a desk, a bed and a door. Its scan measured the
/// room model off the scan's own frame by a turn of 3 degrees and a shift of 30 cm and -10 cm (`ScanFrameOffset`), so
/// the saved model is the real room moved by that offset. Every position the camera takes lies in the real room. The
/// camera screens must draw and decide from the model moved back into the scan's frame (`CameraRoomModel`).
final class CameraRoomModelTests: XCTestCase {
    private let floorY: Float = -1.25
    private let roomID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let deskID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
    private let offset = ScanFrameOffset(turnDegrees: 3, shiftXMeters: 0.30, shiftZMeters: -0.10, turnErrorDegrees: 0.05,
                                         residualMeters: 0.008, wallSamples: 400)

    // MARK: - The room

    /// The room as it really is, in the scan's frame: where every raycast lands.
    private func realRoom() throws -> RoomGeometry {
        let middle = floorY + 1.2
        func at(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform { try SpatialTransform(translation: SIMD3(x, y, z)) }
        func id(_ last: String) -> UUID { UUID(uuidString: "00000000-0000-0000-0000-0000000000" + last)! }
        var flat = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        flat.columns.3 = SIMD4<Float>(0, floorY, 0, 1)
        let size = CodableVector3(x: 5, y: 2.4, z: 0)
        let back = RoomSurface(id: id("A4"), kind: .wall, transform: try at(0, middle, 2.5), dimensions: size)
        let surfaces = [
            RoomSurface(id: id("A1"), kind: .wall, transform: try at(0, middle, -2.5), dimensions: size),
            RoomSurface(id: id("A2"), kind: .wall, transform: try at(-2.5, middle, 0).rotatedAboutWorldY(radians: .pi / 2), dimensions: size),
            RoomSurface(id: id("A3"), kind: .wall, transform: try at(2.5, middle, 0).rotatedAboutWorldY(radians: .pi / 2), dimensions: size),
            back,
            RoomSurface(id: id("B1"), kind: .door, transform: try at(1.5, floorY + 1.0, 2.5), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0),
                        parentID: back.id),
            RoomSurface(id: id("C1"), kind: .floor, transform: try SpatialTransform(validating: flat), dimensions: CodableVector3(x: 5, y: 5, z: 0)),
        ]
        let desk = RoomObject(id: deskID, category: "table", transform: try at(-1.0, floorY + 0.375, -1.0),
                              dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.6))
        let bed = RoomObject(id: id("D2"), category: "bed", transform: try at(1.3, floorY + 0.325, 1.0), dimensions: CodableVector3(x: 1.4, y: 0.65, z: 2.0))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [desk, bed], capturedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    /// What RoomPlan saved: the real room moved by the offset, from the scan's frame to the model's.
    private func savedModel() throws -> RoomGeometry {
        let real = try realRoom()
        let modelFromScan = offset.modelFromScan
        var saved = real
        saved.surfaces = try real.surfaces.map { surface in
            var copy = surface
            copy.transform = try SpatialTransform(validating: modelFromScan * surface.transform.simdMatrix)
            return copy
        }
        saved.objects = try real.objects.map { object in
            var copy = object
            copy.transform = try SpatialTransform(validating: modelFromScan * object.transform.simdMatrix)
            return copy
        }
        return saved
    }

    private func alignment(_ offset: ScanFrameOffset?, measured: ScanFrameMeasured?, roomID: UUID? = nil) -> ScanAlignmentDocument {
        var document = ScanAlignmentDocument.notChecked(roomID: roomID ?? self.roomID, at: Date(timeIntervalSince1970: 1_800_000_000), reason: .frameNotHeld)
        document.scanFrameOffset = offset
        document.scanFrameMeasured = measured
        return document
    }

    private func cameraModel() throws -> RoomGeometry {
        try XCTUnwrap(CameraRoomModel.inTheScanFrame(try savedModel(), alignment: alignment(offset, measured: .strong)))
    }

    private func largestDistance(_ a: SpatialTransform, _ b: SpatialTransform) -> Float {
        let m = a.simdMatrix, n = b.simdMatrix
        return [0, 1, 2, 3].map { simd_distance(m[$0], n[$0]) }.max() ?? .infinity
    }

    /// Whether `point`, seen from above, lies on the real desk's top (`margin` in from its edge, negative: out past it).
    private func onTheRealDesk(_ point: SIMD3<Float>, margin: Float = -0.001) throws -> Bool {
        let desk = try XCTUnwrap(try realRoom().objects.first { $0.id == deskID })
        let local = desk.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let half = desk.dimensions.simd / 2
        return abs(local.x) <= half.x - margin && abs(local.z) <= half.z - margin
    }

    private var realDeskTopY: Float { floorY + 0.75 }

    // MARK: - The model the camera uses

    func testTheCameraModelIsTheRealRoomAndTheSavedOneIsOff() throws {
        let real = try realRoom()
        let saved = try savedModel()
        let camera = try cameraModel()
        XCTAssertEqual(camera.surfaces.map(\.id), real.surfaces.map(\.id))
        XCTAssertEqual(camera.objects.map(\.id), real.objects.map(\.id))
        for (moved, wanted) in zip(camera.surfaces, real.surfaces) {
            XCTAssertLessThan(largestDistance(moved.transform, wanted.transform), 1e-4, "\(moved.kind)")
            XCTAssertEqual(moved.dimensions, wanted.dimensions)
        }
        for (moved, wanted) in zip(camera.objects, real.objects) {
            XCTAssertLessThan(largestDistance(moved.transform, wanted.transform), 1e-4, moved.category)
        }
        // The saved desk is about 30 cm off the real one.
        let savedDesk = try XCTUnwrap(saved.objects.first { $0.id == deskID }).transform.position
        let realDesk = try XCTUnwrap(real.objects.first { $0.id == deskID }).transform.position
        XCTAssertGreaterThan(simd_distance(savedDesk, realDesk), 0.25)
    }

    /// The offset has no height part: every height of the camera's model is the saved one (to a hundredth of a
    /// millimetre, the float rounding of the turn), so the floor, the true floor shift and the scan's own floor
    /// (`floorFoundMeters`) keep agreeing.
    func testTheOffsetMovesNoHeight() throws {
        let saved = try savedModel()
        let camera = try cameraModel()
        XCTAssertEqual(try XCTUnwrap(camera.floorY), try XCTUnwrap(saved.floorY), accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(camera.spatialContext.ceilingY), try XCTUnwrap(saved.spatialContext.ceilingY), accuracy: 1e-5)
        for (moved, before) in zip(camera.surfaces, saved.surfaces) {
            XCTAssertEqual(moved.transform.position.y, before.transform.position.y, accuracy: 1e-5)
            for (a, b) in zip(moved.worldCorners, before.worldCorners) { XCTAssertEqual(a.y, b.y, accuracy: 1e-5) }
        }
        for (moved, before) in zip(camera.objects, saved.objects) {
            XCTAssertEqual(moved.transform.position.y, before.transform.position.y, accuracy: 1e-5)
        }
    }

    // MARK: - The green, the guide and the measures

    func testTheGreenLandsOnTheRealDesk() throws {
        let spots = MonitorPlacementSpots.find(geometry: try cameraModel(), vents: [])
        let best = try XCTUnwrap(spots.best, "the desk has green")
        XCTAssertEqual(best.objectID, deskID)
        XCTAssertFalse(best.points.isEmpty)
        for point in best.points {
            XCTAssertTrue(try onTheRealDesk(point), "\(point)")
            XCTAssertEqual(point.y, realDeskTopY, accuracy: 0.001)
        }
        for rectangle in best.rectangles {
            let m = rectangle.transform.simdMatrix
            for a: Float in [-1, 1] {
                for b: Float in [-1, 1] {
                    let corner = m * SIMD4<Float>(a * rectangle.width / 2, 0, b * rectangle.depth / 2, 1)
                    XCTAssertTrue(try onTheRealDesk(SIMD3(corner.x, corner.y, corner.z)), "corner \(corner)")
                }
            }
        }
        let target = try XCTUnwrap(SensorSpotGuide.target(of: spots))
        XCTAssertTrue(try onTheRealDesk(target, margin: 0.05))
        // The bug: on the saved model's numbers the green hangs off the real desk.
        let off = try XCTUnwrap(MonitorPlacementSpots.find(geometry: try savedModel(), vents: []).best)
        XCTAssertTrue(try off.points.contains { !(try onTheRealDesk($0, margin: -0.05)) }, "the saved model's green is off the real desk")
    }

    func testTheGuidesWallsDoorGapAndFurnitureAreTheRealRooms() throws {
        let real = try realRoom()
        let camera = try cameraModel()
        let wanted = SensorSpotGuide.wallPieces(in: real)
        let pieces = SensorSpotGuide.wallPieces(in: camera)
        XCTAssertEqual(pieces.count, wanted.count)
        XCTAssertGreaterThan(wanted.count, 4, "the door cuts a gap in the back wall")
        for (piece, want) in zip(pieces, wanted) {
            XCTAssertLessThan(max(simd_distance(piece.0, want.0), simd_distance(piece.1, want.1)), 0.001)
        }
        let floorY = try XCTUnwrap(camera.floorY)
        let footprints = SensorSpotGuide.footprints(in: camera, floorY: floorY)
        let realFootprints = SensorSpotGuide.footprints(in: real, floorY: floorY)
        XCTAssertEqual(footprints.count, realFootprints.count)
        for x in stride(from: Float(-2.4), through: 2.4, by: 0.3) {
            for z in stride(from: Float(-2.4), through: 2.4, by: 0.3) {
                let point = SIMD2(x, z)
                for (footprint, want) in zip(footprints, realFootprints) {
                    XCTAssertEqual(footprint.distance(to: point), want.distance(to: point), accuracy: 0.001)
                }
            }
        }
        // The way to the spot is the real room's, and keeps clear of the real walls.
        let spots = MonitorPlacementSpots.find(geometry: camera, vents: [])
        let target = try XCTUnwrap(SensorSpotGuide.target(of: spots))
        let realSpots = MonitorPlacementSpots.find(geometry: real, vents: [])
        let realTarget = try XCTUnwrap(SensorSpotGuide.target(of: realSpots))
        // The middle cell of the green can tie with the one beside it (float rounding), so within one grid cell.
        XCTAssertLessThanOrEqual(simd_distance(target, realTarget), MonitorPlacementSpots.gridSpacingMeters + 0.001)
        XCTAssertTrue(try onTheRealDesk(target, margin: 0.05))
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: camera, target: target, targetObjectID: deskID))
        let realGuide = try XCTUnwrap(SensorSpotGuide(geometry: real, target: target, targetObjectID: deskID))
        let person = SIMD3<Float>(1.8, floorY + 1.3, -1.8)
        let way = try XCTUnwrap(guide.way(from: person))
        let realWay = try XCTUnwrap(realGuide.way(from: person))
        XCTAssertEqual(way.points.count, realWay.points.count)
        for (point, want) in zip(way.points, realWay.points) {
            XCTAssertLessThan(simd_distance(point, want), 0.01)
        }
        for point in way.points {
            let clearance = wanted.map { SensorSpotGuide.distance(SIMD2(point.x, point.z), toSegment: $0) }.min() ?? 0
            XCTAssertGreaterThanOrEqual(clearance, SensorSpotGuideConstants.wallClearanceMeters - 0.01)
        }
    }

    /// Task 127's visit measures on the real room: rays straight down over the drawn green meet the real desk, the
    /// check passes where the sensor stands, and the live tops find the real desk's top under the green.
    func testTheMeasuresHoldOnTheRealDesk() throws {
        let camera = try cameraModel()
        // A ray straight down in the real room: the desk's top where it is over the desk, else the floor.
        func down(_ point: SIMD3<Float>) throws -> SIMD3<Float>? {
            try onTheRealDesk(point) ? SIMD3(point.x, realDeskTopY, point.z) : SIMD3(point.x, floorY, point.z)
        }
        func support(_ geometry: RoomGeometry) throws -> GreenSupport.Result {
            let best = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).best)
            let points = GreenSupport.gridPoints(of: best.rectangles)
            return GreenSupport.judge(points: points, hits: try points.map(down))
        }
        let held = try support(camera)
        XCTAssertEqual(held.probed, CO2GuideMeasureConstants.gridSide * CO2GuideMeasureConstants.gridSide)
        XCTAssertEqual(held.share, 1)
        XCTAssertEqual(try XCTUnwrap(held.overhangMeters), 0, accuracy: 1e-6)
        XCTAssertLessThan(try support(try savedModel()).share, 1, "the saved model's green hangs off the real desk")

        let spots = MonitorPlacementSpots.find(geometry: camera, vents: [])
        let target = try XCTUnwrap(SensorSpotGuide.target(of: spots))
        XCTAssertEqual(MonitorPlacementCheck.check(position: CodableVector3(target), statedHeightMeters: nil, geometry: camera, vents: []).verdict, .fine)

        var live = MonitorSpotLiveTops(spots: spots, geometry: camera)
        let best = try XCTUnwrap(spots.best)
        var now: TimeInterval = 100
        for point in best.points {
            live.read(SIMD3(point.x, realDeskTopY, point.z), normal: SIMD3(0, 1, 0), from: .probe, at: now)
            now += 0.1
        }
        guard case .found(let y) = live.state(of: deskID) else { return XCTFail("the real desk's top is found: \(live.state(of: deskID))") }
        XCTAssertEqual(y, realDeskTopY, accuracy: 0.001)
        let shown = try XCTUnwrap(live.shown(spots).best)
        for point in shown.points { XCTAssertTrue(try onTheRealDesk(point), "\(point)") }
    }

    // MARK: - A room without an offset

    func testARoomWithoutAnOffsetIsUnchangedToTheBit() throws {
        let saved = try savedModel()
        let encoder = JSONCoding.encoder()
        let before = try encoder.encode(saved)
        let spots = MonitorPlacementSpots.find(geometry: saved, vents: [])
        let documents: [ScanAlignmentDocument?] = [
            nil,
            alignment(nil, measured: nil),
            alignment(nil, measured: .withinTwoCentimeters),
            alignment(nil, measured: .weak),
            alignment(nil, measured: .notMeasured),
        ]
        for document in documents {
            let camera = try XCTUnwrap(CameraRoomModel.inTheScanFrame(saved, alignment: document))
            XCTAssertEqual(camera, saved)
            XCTAssertEqual(try encoder.encode(camera), before, "\(String(describing: document?.scanFrameMeasured))")
            XCTAssertEqual(MonitorPlacementSpots.find(geometry: camera, vents: []), spots)
        }
        XCTAssertNil(CameraRoomModel.inTheScanFrame(nil, alignment: alignment(offset, measured: .strong)))
    }

    func testTheFileIsReadAsThePositionCheckReadsIt() throws {
        let data = try JSONCoding.encoder().encode(alignment(offset, measured: .strong))
        XCTAssertEqual(CameraRoomModel.alignment(from: data, roomID: roomID)?.scanFrameOffset, offset)
        XCTAssertNil(CameraRoomModel.alignment(from: data, roomID: UUID()), "another room's file moves nothing")
        XCTAssertNil(CameraRoomModel.alignment(from: Data("not json".utf8), roomID: roomID))
        XCTAssertNil(CameraRoomModel.alignment(from: nil, roomID: roomID))
    }

    // MARK: - The store

    /// The camera screens read the moved model; room-geometry.json keeps the model as RoomPlan made it.
    func testTheStoreHandsTheCameraTheMovedModelAndKeepsTheFile() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Made up", date: Date(timeIntervalSince1970: 1_800_000_000)))
        let room = try await store.createRoom(projectID: project.id, name: "Room")
        let none = try await store.loadGeometryInTheScanFrame(projectID: project.id, roomID: room.id)
        XCTAssertNil(none, "no scan, no model")
        let saved = try savedModel()
        try await store.saveGeometry(saved, projectID: project.id, roomID: room.id)
        let real = try realRoom()

        let withoutTheFile = try await store.loadGeometryInTheScanFrame(projectID: project.id, roomID: room.id)
        XCTAssertEqual(withoutTheFile, saved, "no scan-alignment.json")
        let file = try JSONCoding.encoder().encode(alignment(offset, measured: .strong, roomID: room.id))
        try await store.saveArtifact(file, kind: .scanAlignment, projectID: project.id, roomID: room.id)
        let loaded = try await store.loadGeometryInTheScanFrame(projectID: project.id, roomID: room.id)
        let camera = try XCTUnwrap(loaded)
        for (moved, wanted) in zip(camera.objects, real.objects) {
            XCTAssertLessThan(largestDistance(moved.transform, wanted.transform), 1e-4)
        }
        let stored = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        XCTAssertEqual(stored, saved, "the room's file is as RoomPlan made it")

        let another = try JSONCoding.encoder().encode(alignment(offset, measured: .strong, roomID: UUID()))
        try await store.saveArtifact(another, kind: .scanAlignment, projectID: project.id, roomID: room.id)
        let withAnotherRoomsFile = try await store.loadGeometryInTheScanFrame(projectID: project.id, roomID: room.id)
        XCTAssertEqual(withAnotherRoomsFile, saved)
    }

    // MARK: - Review in 3D and what is stored (the coordinator's follow-up)

    private func storeWithTheRoom(offset: ScanFrameOffset?) async throws -> (InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Made up", date: Date(timeIntervalSince1970: 1_800_000_000)))
        let room = try await store.createRoom(projectID: project.id, name: "Room")
        try await store.saveGeometry(offset == nil ? try realRoom() : try savedModel(), projectID: project.id, roomID: room.id)
        let file = try JSONCoding.encoder().encode(alignment(offset, measured: offset == nil ? .withinTwoCentimeters : .strong, roomID: room.id))
        try await store.saveArtifact(file, kind: .scanAlignment, projectID: project.id, roomID: room.id)
        return (store, project.id, room.id)
    }

    private func provenance(_ method: PlacementMethod) -> AnnotationProvenance {
        AnnotationProvenance(placementMethod: method, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false,
                             trackingQualityAtPlacement: method == .lidarRaycast ? .normal : .unknown)
    }

    /// A real spot on the desk, in the scan's frame: where the camera's raycast lands.
    private var realSpot: SIMD3<Float> { SIMD3(-0.8, realDeskTopY, -0.9) }

    /// A sampler placed by hand in Review in 3D (a tap on the model the screen reads) and one placed with the camera at
    /// the same real spot are stored at the same place.
    func testASamplerPlacedByHandAndOneByTheCameraAtTheSameRealSpotAreStoredTogether() async throws {
        let (store, projectID, roomID) = try await storeWithTheRoom(offset: offset)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        // The camera: Place Here stores the raycast's point.
        try await editor.addSampler(values: SamplerFormValues(samplerID: "Camera"), transform: try SpatialTransform(translation: realSpot),
                                    surfaceNormal: SIMD3(0, 1, 0), provenance: provenance(.lidarRaycast), now: Date(timeIntervalSince1970: 1_800_000_100))
        // Review in 3D: a tap from its camera, up and to the side, on the model the screen reads, onto the desk's top.
        let readForReview = try await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        let reviewModel = try XCTUnwrap(readForReview)
        let eye = realSpot + SIMD3(1.2, 1.4, 0.9)
        guard case .hit(let hit) = PlacementTargeting.target(origin: eye, direction: realSpot - eye, surface: .tableOrShelf,
                                                             geometry: reviewModel, isPlanView: false) else { return XCTFail("the tap meets the desk") }
        try await editor.addSampler(values: SamplerFormValues(samplerID: "Review"), transform: try SpatialTransform(translation: hit.position),
                                    surfaceNormal: hit.normal, provenance: provenance(.roomModelTap), now: Date(timeIntervalSince1970: 1_800_000_200))

        let stored = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        let camera = try XCTUnwrap(stored.samplers.first { $0.samplerID == "Camera" }).transform.position
        let review = try XCTUnwrap(stored.samplers.first { $0.samplerID == "Review" }).transform.position
        XCTAssertLessThan(simd_distance(camera, review), 0.005, "camera \(camera), review \(review)")
        XCTAssertLessThan(simd_distance(camera, realSpot), 1e-5)
        XCTAssertEqual(stored.handPlacedInTheScansFrame, true, "the file says its hand-placed things are in the scan's frame")

        // A person taps the desk where Review in 3D draws it. On the moved model the middle of the drawn desk is the
        // real desk's middle; on the saved model's numbers (before) it was the saved desk's, about 30 cm off.
        func tapOnTheMiddleOfTheDrawnDesk(_ geometry: RoomGeometry) throws -> SIMD3<Float>? {
            let desk = try XCTUnwrap(geometry.objects.first { $0.id == deskID })
            let middle = desk.transform.position + SIMD3(0, desk.dimensions.y / 2, 0)
            guard case .hit(let hit) = PlacementTargeting.target(origin: middle + SIMD3(0, 1.5, 0), direction: SIMD3(0, -1, 0), surface: .tableOrShelf,
                                                                 geometry: geometry, isPlanView: false) else { return nil }
            return hit.position
        }
        let realMiddle = try XCTUnwrap(try realRoom().objects.first { $0.id == deskID }).transform.position + SIMD3(0, 0.375, 0)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(try tapOnTheMiddleOfTheDrawnDesk(reviewModel)), realMiddle), 0.001)
        XCTAssertGreaterThan(simd_distance(try XCTUnwrap(try tapOnTheMiddleOfTheDrawnDesk(try savedModel())), realMiddle), 0.25)
    }

    /// A file from before, in a room with an offset: its hand-placed sampler and vent were on the saved model's numbers.
    /// The first opening moves them into the scan's frame once, marks the file, and leaves the camera's alone.
    func testAnOlderFileIsMovedIntoTheScansFrameOnceAndMarked() async throws {
        let (store, projectID, roomID) = try await storeWithTheRoom(offset: offset)
        let onTheModel = offset.modelFromScan * SIMD4<Float>(realSpot, 1)
        let modelNormal = offset.modelFromScan * SIMD4<Float>(1, 0, 0, 0)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var older = RoomAnnotations(roomID: roomID)
        older.samplers = [
            SamplerAnnotation(samplerID: "Review", transform: try SpatialTransform(translation: SIMD3(onTheModel.x, onTheModel.y, onTheModel.z)),
                              createdAt: date, updatedAt: date, provenance: provenance(.roomModelTap)),
            SamplerAnnotation(samplerID: "Camera", transform: try SpatialTransform(translation: realSpot), createdAt: date, updatedAt: date,
                              provenance: provenance(.lidarRaycast)),
        ]
        older.hvac = [HVACAnnotation(type: .supply, transform: try SpatialTransform(translation: SIMD3(onTheModel.x, onTheModel.y + 1, onTheModel.z)),
                                     surfaceNormal: CodableVector3(SIMD3(modelNormal.x, modelNormal.y, modelNormal.z)), detectionMethod: .manual,
                                     userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance(.manualEntry))]
        try await store.saveAnnotations(older, projectID: projectID)

        let opened = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        let file = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(file.handPlacedInTheScansFrame, true, "saved once, marked")
        for annotations in [opened, file] {
            let review = try XCTUnwrap(annotations.samplers.first { $0.samplerID == "Review" }).transform.position
            XCTAssertLessThan(simd_distance(review, realSpot), 1e-4)
            XCTAssertEqual(try XCTUnwrap(annotations.samplers.first { $0.samplerID == "Camera" }).transform.position, realSpot)
            let vent = try XCTUnwrap(annotations.hvac.first)
            XCTAssertLessThan(simd_distance(vent.transform.position, realSpot + SIMD3(0, 1, 0)), 1e-4)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(vent.surfaceNormal).simd, SIMD3(1, 0, 0)), 1e-4, "the facing turns with it")
        }
        // Marked: the next opening moves nothing again.
        let again = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(again.samplers, file.samplers)
        XCTAssertEqual(again.hvac.map(\.transform), file.hvac.map(\.transform))
    }

    /// A room without an offset (every room today): the file is never marked or moved, and stays as it was to the byte.
    func testARoomWithoutAnOffsetKeepsItsFileToTheByte() async throws {
        let (store, projectID, roomID) = try await storeWithTheRoom(offset: nil)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.samplers = [SamplerAnnotation(samplerID: "Review", transform: try SpatialTransform(translation: realSpot), createdAt: date,
                                                  updatedAt: date, provenance: provenance(.roomModelTap))]
        try await store.saveAnnotations(annotations, projectID: projectID)
        let before = try JSONCoding.encoder().encode(try await store.loadAnnotations(projectID: projectID, roomID: roomID))
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let opened = try await editor.load()
        XCTAssertNil(opened.handPlacedInTheScansFrame)
        let afterOpening = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(try JSONCoding.encoder().encode(afterOpening), before)
        try await editor.addSampler(values: SamplerFormValues(samplerID: "Two"), transform: try SpatialTransform(translation: realSpot + SIMD3(0.1, 0, 0)),
                                    surfaceNormal: nil, provenance: provenance(.roomModelTap), now: date)
        let saved = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertNil(saved.handPlacedInTheScansFrame, "nothing new in the file of a room without an offset")
        XCTAssertFalse(String(decoding: try JSONCoding.encoder().encode(saved), as: UTF8.self).contains("handPlacedInTheScansFrame"))
        XCTAssertEqual(HandPlacedFrame.inTheScansFrame(saved, offset: nil), saved)
    }

    /// A camera vent on the real wall in a room with an offset keeps its place: saving moves a vent into the room only
    /// against the model in the scan's frame (task b85's rule), never by the model's own offset.
    func testACameraVentOnTheRealWallKeepsItsPlace() async throws {
        let (store, projectID, roomID) = try await storeWithTheRoom(offset: offset)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let onTheWall = SIMD3<Float>(2.49, floorY + 2.0, 1.8)
        let vent = try await editor.addManualHVAC(type: .supply, transform: try SpatialTransform(translation: onTheWall), surfaceNormal: SIMD3(-1, 0, 0),
                                                  widthMeters: 0.3, heightMeters: 0.15, trackingQuality: .normal, now: Date(timeIntervalSince1970: 1_800_000_000))
        let file = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        let stored = try XCTUnwrap(file.hvac.first { $0.id == vent.id })
        XCTAssertLessThan(simd_distance(stored.transform.position, onTheWall), 0.02)
    }

    // MARK: - The vent search's rules and the one reader

    func testRulesReadBeforeTheAlignmentFileAreReadAgain() async throws {
        XCTAssertTrue(CameraRoomModel.readsAgain(hasKept: false, keptWithTheAlignment: false))
        XCTAssertTrue(CameraRoomModel.readsAgain(hasKept: false, keptWithTheAlignment: true))
        XCTAssertTrue(CameraRoomModel.readsAgain(hasKept: true, keptWithTheAlignment: false), "built before the file: read again")
        XCTAssertFalse(CameraRoomModel.readsAgain(hasKept: true, keptWithTheAlignment: true))

        // The end of a scan: the model is saved, then scan-alignment.json.
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Made up", date: Date(timeIntervalSince1970: 1_800_000_000)))
        let room = try await store.createRoom(projectID: project.id, name: "Room")
        try await store.saveGeometry(try savedModel(), projectID: project.id, roomID: room.id)
        let between = try await store.readCameraRoomModel(projectID: project.id, roomID: room.id)
        XCTAssertFalse(between.alignmentWasRead)
        XCTAssertEqual(between.geometry, try savedModel())
        try await store.saveArtifact(try JSONCoding.encoder().encode(alignment(offset, measured: .strong, roomID: room.id)), kind: .scanAlignment,
                                     projectID: project.id, roomID: room.id)
        let after = try await store.readCameraRoomModel(projectID: project.id, roomID: room.id)
        XCTAssertTrue(after.alignmentWasRead)
        XCTAssertEqual(after.geometry, try cameraModel())
        let read = await store.loadScanAlignment(projectID: project.id, roomID: room.id)
        XCTAssertEqual(read?.scanFrameOffset, offset)
    }
}
