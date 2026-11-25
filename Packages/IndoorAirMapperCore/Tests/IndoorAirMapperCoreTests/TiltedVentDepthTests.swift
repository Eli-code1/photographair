import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 87 (the owner's scan of build 96: a wooden register in the corner where the wall meets the floor, its face
/// slanting up out of the wall foot, found by the vent model and laid flat on the floor in Review in 3D). A box of the
/// vent model is placed on one center hit, so its facing was never measured and task b115's slant could not apply.
/// Now the depth inside the box gives it a measured facing: the middle of the box sampled, a plane fitted, the fit
/// checked, and that facing counted like a four-corner one.
///
/// A made-up room 4 by 3 by 2.5 m (walls at x = -2 and 2, z = -1.5 and 1.5, the floor at y = 0), as
/// `SlantedLowVentTests`, and made-up depth pictures drawn from made-up cameras (the iPad's camera, fx 1593 at 1920 by
/// 1440, and a depth picture of 256 by 192). The owner's rooms never enter the repository.
final class TiltedVentDepthTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let intoRoom = SIMD3<Float>(1, 0, 0)
    private let up = SIMD3<Float>(0, 1, 0)
    private let wallX: Float = -2

    // MARK: - A made-up room drawn in depth

    private struct Quad {
        var center: SIMD3<Float>
        var widthAxis: SIMD3<Float>
        var heightAxis: SIMD3<Float>
        var width: Float
        var height: Float

        var normal: SIMD3<Float> { simd_normalize(simd_cross(widthAxis, heightAxis)) }

        /// Top left, top right, bottom right, bottom left.
        var corners: [SIMD3<Float>] {
            let w = simd_normalize(widthAxis) * width / 2
            let h = simd_normalize(heightAxis) * height / 2
            return [center - w + h, center + w + h, center + w - h, center - w - h]
        }

        func hitDistance(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Float? {
            let along = simd_dot(direction, normal)
            guard abs(along) > 1e-9 else { return nil }
            let t = simd_dot(center - origin, normal) / along
            guard t > 0 else { return nil }
            let offset = origin + t * direction - center
            guard abs(simd_dot(offset, simd_normalize(widthAxis))) <= width / 2,
                  abs(simd_dot(offset, simd_normalize(heightAxis))) <= height / 2 else { return nil }
            return t
        }
    }

    private enum Element {
        case plane(point: SIMD3<Float>, normal: SIMD3<Float>)
        case quad(Quad)

        func hitDistance(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Float? {
            switch self {
            case .plane(let point, let normal):
                let along = simd_dot(direction, normal)
                guard abs(along) > 1e-9 else { return nil }
                let t = simd_dot(point - origin, normal) / along
                return t > 0 ? t : nil
            case .quad(let quad):
                return quad.hitDistance(origin: origin, direction: direction)
            }
        }
    }

    private var westWall: Element { .plane(point: SIMD3(wallX, 0, 0), normal: SIMD3(1, 0, 0)) }
    private var floor: Element { .plane(point: .zero, normal: SIMD3(0, 1, 0)) }

    /// Review L1: `rollDegrees` turns the camera about its view, 90 for the iPad held upright (the sensor's right then
    /// points down).
    private func camera(at eye: SIMD3<Float>, lookingAt target: SIMD3<Float>, rollDegrees: Float = 0) -> CapturedCamera {
        let forward = simd_normalize(target - eye)
        var right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
        var up = simd_cross(right, forward)
        let roll = rollDegrees * .pi / 180
        (right, up) = (cos(roll) * right - sin(roll) * up, sin(roll) * right + cos(roll) * up)
        let toWorld = simd_float4x4(columns: (SIMD4(right, 0), SIMD4(up, 0), SIMD4(-forward, 0), SIMD4(eye, 1)))
        let intrinsics = simd_float3x3(columns: (SIMD3(1593, 0, 0), SIMD3(0, 1593, 0), SIMD3(955, 720, 1)))
        return CapturedCamera(cameraToWorld: toWorld, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
    }

    /// The depth picture of the made-up room as the camera sees it: the distance along the view to the nearest
    /// surface, of high confidence; where nothing is hit, no depth and low confidence. `confident` can lower it.
    private func depth(of elements: [Element], seenBy camera: CapturedCamera, confident: (Int, Int) -> Bool = { _, _ in true }) throws -> DepthImage {
        let width = 256, height = 192
        let k = DepthSampling.scaledIntrinsics(camera.intrinsics, imageSize: camera.imageResolution, depthSize: SIMD2(Float(width), Float(height)))
        let m = camera.cameraToWorld
        let rotation = simd_float3x3(columns: (
            SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
            SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
            SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        ))
        var depths = [Float](repeating: 0, count: width * height)
        var confidence = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                // One unit along this direction is one meter of depth along the view.
                let local = SIMD3<Float>((Float(x) - k.columns.2.x) / k.columns.0.x, -(Float(y) - k.columns.2.y) / k.columns.1.y, -1)
                let direction = rotation * local
                guard let t = elements.compactMap({ $0.hitDistance(origin: camera.position, direction: direction) }).min() else { continue }
                depths[y * width + x] = t
                confidence[y * width + x] = confident(x, y) ? 2 : 0
            }
        }
        return try XCTUnwrap(DepthImage(width: width, height: height, depthMeters: depths, confidence: confidence))
    }

    /// The upright box the vent model gives around a quad, `margin` of each side wider on every side (its boxes are
    /// loose), placed on its center as task 65 places it.
    private func detectorBox(around quad: Quad, seenBy camera: CapturedCamera, margin: CGFloat = 0.1) throws -> HVACImageCandidate {
        let points = try quad.corners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        var minX = CGFloat(points.map(\.x).min()!), maxX = CGFloat(points.map(\.x).max()!)
        var minY = CGFloat(points.map(\.y).min()!), maxY = CGFloat(points.map(\.y).max()!)
        let padX = (maxX - minX) * margin, padY = (maxY - minY) * margin
        minX -= padX; maxX += padX; minY -= padY; maxY += padY
        var box = HVACImageCandidate(
            topLeft: CGPoint(x: minX, y: minY), topRight: CGPoint(x: maxX, y: minY),
            bottomRight: CGPoint(x: maxX, y: maxY), bottomLeft: CGPoint(x: minX, y: maxY), visionConfidence: 0.81
        )
        box.source = .detector
        box.boxSource = .detectorPlane
        return box
    }

    private func degrees(between a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b))))) * 180 / .pi
    }

    /// Into the room from the west wall, turned `degrees` up.
    private func slanted(_ degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        return simd_normalize(cos(angle) * intoRoom + sin(angle) * up)
    }

    /// The face of a box at the foot of the west wall, slanting `degrees` up out of it, `along` the wall and `up` the
    /// slant. Its normal faces into the room and up.
    private func slantedFace(center: SIMD3<Float>, degrees: Float, along: Float, upTheSlant: Float) -> Quad {
        let angle = degrees * .pi / 180
        return Quad(center: center, widthAxis: SIMD3(0, 0, -1), heightAxis: SIMD3(-sin(angle), cos(angle), 0), width: along, height: upTheSlant)
    }

    /// b115's kick box, its face 0.16 m out from the wall and 0.09 m above the floor, 0.25 by 0.10 m.
    private func kickBoxFace(degrees: Float = 40) -> Quad {
        slantedFace(center: SIMD3(-1.84, 0.09, 0.4), degrees: degrees, along: 0.25, upTheSlant: 0.10)
    }

    /// A register filling the corner: its face runs from the floor right up to the wall, 0.20 m up the slant at 40
    /// degrees, 0.30 m along the wall. The loose box of the vent model around it is longer than the corner holds.
    private func cornerRegisterFace() -> Quad {
        let length: Float = 0.20
        let angle: Float = 40 * .pi / 180
        let center = SIMD3<Float>(wallX + length * sin(angle) / 2, length * cos(angle) / 2, -0.5)
        return slantedFace(center: center, degrees: 40, along: 0.30, upTheSlant: length)
    }

    private func floorRegister() -> Quad {
        Quad(center: SIMD3(-1.85, 0.002, -0.3), widthAxis: SIMD3(0, 0, 1), heightAxis: SIMD3(1, 0, 0), width: 0.30, height: 0.10)
    }

    private func wallGrille(height y: Float, size: SIMD2<Float> = SIMD2(0.30, 0.15)) -> Quad {
        Quad(center: SIMD3(wallX + 0.002, y, 0.6), widthAxis: SIMD3(0, 0, -1), heightAxis: SIMD3(0, 1, 0), width: size.x, height: size.y)
    }

    /// Where a person stands to look at the vent from in front of it: about 1.5 to 2 m away, the iPad at 1.1 to 1.5 m.
    /// (A thin vent seen turned in the picture is refused, see `testAThinVentSeenTurnedInThePictureIsRefused`.)
    private func eyes(around target: SIMD3<Float>) -> [SIMD3<Float>] {
        [SIMD3<Float>(-0.5, 1.3, 0), SIMD3(-0.7, 1.1, 0.05), SIMD3(-0.4, 1.5, -0.05), SIMD3(-0.6, 1.2, 0.08), SIMD3(-0.6, 1.4, -0.08)]
            .map { $0 + SIMD3(0, 0, target.z) }
    }

    // MARK: - The least squares plane

    func testThePlaneThroughPointsOfATiltedSurface() throws {
        let normal = simd_normalize(SIMD3<Float>(0.6, 0.7, -0.2))
        let u = simd_normalize(simd_cross(normal, SIMD3(0, 0, 1)))
        let v = simd_cross(normal, u)
        let origin = SIMD3<Float>(1, 2, 3)
        var points: [SIMD3<Float>] = []
        for i in -3...3 {
            for j in -3...3 {
                // A millimeter of relief either way, alternating.
                let relief: Float = (i + j) % 2 == 0 ? 0.001 : -0.001
                points.append(origin + Float(i) * 0.02 * u + Float(j) * 0.015 * v + relief * normal)
            }
        }
        let fit = try XCTUnwrap(PlaneFitting.leastSquares(points))
        XCTAssertLessThan(min(degrees(between: fit.normal, normal), degrees(between: -fit.normal, normal)), 0.5)
        XCTAssertEqual(simd_length(fit.normal), 1, accuracy: 1e-4)
        XCTAssertLessThan(simd_distance(fit.centroid, origin), 1e-3)
        XCTAssertEqual(fit.rmsResidualMeters, 0.001, accuracy: 1e-4)
        XCTAssertEqual(fit.pointCount, 49)
    }

    func testNoPlaneThroughTooFewOrCollinearPoints() {
        XCTAssertNil(PlaneFitting.leastSquares([SIMD3(0, 0, 0), SIMD3(1, 0, 0)]))
        XCTAssertNil(PlaneFitting.leastSquares((0..<10).map { SIMD3(Float($0) * 0.1, Float($0) * 0.2, 0) }), "points on a line")
        XCTAssertNil(PlaneFitting.leastSquares([SIMD3(0, 0, 0), SIMD3(.nan, 0, 0), SIMD3(0, 1, 0)]))
    }

    // MARK: - The facing measured in the box

    func testTheSlantedFaceIsMeasuredInTheBox() throws {
        for tilt: Float in [30, 40, 55] {
            let face = kickBoxFace(degrees: tilt)
            let camera = camera(at: SIMD3(-0.5, 1.3, 0.5), lookingAt: face.center)
            let picture = try depth(of: [westWall, floor, .quad(face)], seenBy: camera)
            let plane = try XCTUnwrap(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: face, seenBy: camera), depth: picture, camera: camera), "\(tilt) degrees")
            XCTAssertLessThan(degrees(between: plane.normal, slanted(tilt)), 1, "\(tilt) degrees: the face's own facing, toward the camera")
            XCTAssertLessThan(abs(simd_dot(plane.point - face.center, face.normal)), 0.002, "on the face")
            XCTAssertGreaterThanOrEqual(plane.pointCount, HVACDetectorBoxDepth.minimumPoints)
        }
    }

    func testTheCornerRegisterIsMeasuredThoughItsLooseBoxHoldsTheWallAndTheFloor() throws {
        let face = cornerRegisterFace()
        let camera = camera(at: SIMD3(-0.5, 1.3, -0.3), lookingAt: face.center)
        let picture = try depth(of: [westWall, floor, .quad(face)], seenBy: camera)
        let box = try detectorBox(around: face, seenBy: camera, margin: 0.15)
        let plane = try XCTUnwrap(HVACDetectorBoxDepth.plane(ofBox: box, depth: picture, camera: camera))
        XCTAssertLessThan(degrees(between: plane.normal, slanted(40)), 1, "only the middle of the box is measured: the face")
    }

    func testAFlushFloorRegisterAndAWallGrilleAreMeasuredFlat() throws {
        let register = floorRegister()
        let above = camera(at: SIMD3(-0.6, 1.4, -0.2), lookingAt: register.center)
        let onFloor = try XCTUnwrap(HVACDetectorBoxDepth.plane(
            ofBox: try detectorBox(around: register, seenBy: above), depth: try depth(of: [westWall, floor, .quad(register)], seenBy: above), camera: above
        ))
        XCTAssertLessThan(degrees(between: onFloor.normal, up), 1, "the floor's facing")

        let grille = wallGrille(height: 0.5)
        let facing = camera(at: SIMD3(-0.5, 1.3, 0.4), lookingAt: grille.center)
        let onWall = try XCTUnwrap(HVACDetectorBoxDepth.plane(
            ofBox: try detectorBox(around: grille, seenBy: facing), depth: try depth(of: [westWall, floor, .quad(grille)], seenBy: facing), camera: facing
        ))
        XCTAssertLessThan(degrees(between: onWall.normal, intoRoom), 1, "the wall's facing")
    }

    /// Clutter in front of the grille (a chair leg, a toy) must not invent a slant: the fit is refused.
    func testClutterInFrontOfTheGrilleGivesNoFacing() throws {
        let face = kickBoxFace()
        let camera = camera(at: SIMD3(-0.5, 1.3, 0.5), lookingAt: face.center)
        let box = try detectorBox(around: face, seenBy: camera)
        // A board standing upright 0.3 m in front of the face, covering its left side in the picture.
        let toCamera = simd_normalize(camera.position - face.center)
        let boardRight = simd_normalize(simd_cross(SIMD3(0, 1, 0), toCamera))
        let board = Quad(center: face.center + 0.3 * toCamera - 0.06 * boardRight, widthAxis: boardRight, heightAxis: SIMD3(0, 1, 0), width: 0.08, height: 0.4)
        let cluttered = try depth(of: [westWall, floor, .quad(face), .quad(board)], seenBy: camera)
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: box, depth: cluttered, camera: camera))
    }

    /// A box on the bare corner of the wall and the floor sees two surfaces meeting, not one slanted face.
    func testABoxOnTheBareCornerOfWallAndFloorGivesNoSlant() throws {
        let nothing = Quad(center: SIMD3(wallX + 0.04, 0.04, 0.4), widthAxis: SIMD3(0, 0, -1), heightAxis: simd_normalize(SIMD3(-1, 1, 0)), width: 0.25, height: 0.12)
        let camera = camera(at: SIMD3(-0.5, 1.3, 0.5), lookingAt: nothing.center)
        let picture = try depth(of: [westWall, floor], seenBy: camera)
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: nothing, seenBy: camera), depth: picture, camera: camera))
    }

    func testTooLittleOrBunchedDepthGivesNoFacing() throws {
        let face = kickBoxFace()
        let camera = camera(at: SIMD3(-0.5, 1.3, 0.5), lookingAt: face.center)
        let box = try detectorBox(around: face, seenBy: camera)
        let none = try depth(of: [westWall, floor, .quad(face)], seenBy: camera) { _, _ in false }
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: box, depth: none, camera: camera), "no depth of high confidence")
        // Depth only in the upper left quarter of the box's middle.
        let center = try XCTUnwrap(ImageCornerConversion.center(of: box))
        let bunched = try depth(of: [westWall, floor, .quad(face)], seenBy: camera) { x, y in
            CGFloat(x) < center.x * 256 && CGFloat(y) < center.y * 192
        }
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: box, depth: bunched, camera: camera), "all in one corner of the box")
        // A vent so small that the middle of its box holds few depth pixels.
        let small = slantedFace(center: face.center, degrees: 40, along: 0.10, upTheSlant: 0.04)
        let tiny = try depth(of: [westWall, floor, .quad(small)], seenBy: camera)
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: small, seenBy: camera), depth: tiny, camera: camera), "too few depth pixels")
    }

    /// Review L1: the iPad held upright, its camera turned a quarter about its view, measures the same facing.
    func testTheFacingIsTheSameWithTheIPadHeldUpright() throws {
        let face = kickBoxFace()
        let eye = SIMD3<Float>(-0.5, 1.3, 0.5)
        for roll: Float in [90, -90] {
            let camera = camera(at: eye, lookingAt: face.center, rollDegrees: roll)
            let picture = try depth(of: [westWall, floor, .quad(face)], seenBy: camera)
            let plane = try XCTUnwrap(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: face, seenBy: camera), depth: picture, camera: camera), "rolled \(roll)")
            XCTAssertLessThan(degrees(between: plane.normal, slanted(40)), 1, "rolled \(roll)")
        }
    }

    /// Review L2: a depth map of another shape than the camera picture does not show the same view, so it is not read.
    func testADepthMapOfAnotherShapeIsNotRead() throws {
        let face = kickBoxFace()
        let camera = camera(at: SIMD3(-0.5, 1.3, 0.5), lookingAt: face.center)
        let box = try detectorBox(around: face, seenBy: camera)
        let picture = try depth(of: [westWall, floor, .quad(face)], seenBy: camera)
        XCTAssertNotNil(HVACDetectorBoxDepth.plane(ofBox: box, depth: picture, camera: camera))
        // The same values read as 16 by 9 (a 1920 by 1080 picture would be 256 by 144).
        let rows = 144
        let wide = try XCTUnwrap(DepthImage(width: 256, height: rows, depthMeters: Array(picture.depthMeters.prefix(256 * rows)), confidence: Array(picture.confidence.prefix(256 * rows))))
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: box, depth: wide, camera: camera))
    }

    /// Review S1's ring has a price: the corners of the upright box around a long thin vent turned in the picture fall
    /// off it, so that frame gives no depth facing and the box goes on its center hit. Frames from in front give it.
    func testAThinVentSeenTurnedInThePictureIsRefused() throws {
        let face = kickBoxFace()
        let elements: [Element] = [westWall, floor, .quad(face)]
        let turned = camera(at: SIMD3(-0.5, 1.3, face.center.z - 0.45), lookingAt: face.center)
        XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: face, seenBy: turned), depth: try depth(of: elements, seenBy: turned), camera: turned))
        let inFront = camera(at: SIMD3(-0.5, 1.3, face.center.z), lookingAt: face.center)
        XCTAssertNotNil(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: face, seenBy: inFront), depth: try depth(of: elements, seenBy: inFront), camera: inFront))
    }

    // MARK: Review S1: a rounded wall foot in the depth is not a slanted face

    /// The iPad's depth map is filled in from sparse LiDAR points, so the corner of a wall and the floor comes out
    /// rounded. Drawn here as a 45 degree bevel of `size` up the wall and out over the floor, in front of whatever is
    /// at the wall foot.
    private func bevel(size: Float, z: Float) -> Quad {
        Quad(center: SIMD3(wallX + size / 2, size / 2, z), widthAxis: SIMD3(0, 0, -1), heightAxis: simd_normalize(SIMD3(-1, 1, 0)), width: 1.2, height: size * Float(2).squareRoot())
    }

    func testAFlushFloorRegisterAtTheWallWithARoundedWallFootGetsNoFacing() throws {
        let register = Quad(center: SIMD3(wallX + 0.10, 0.002, -0.3), widthAxis: SIMD3(0, 0, 1), heightAxis: SIMD3(1, 0, 0), width: 0.30, height: 0.20)
        let rounded = bevel(size: 0.12, z: -0.3)
        for eye in [SIMD3<Float>(-0.6, 1.4, -0.3), SIMD3(-0.6, 1.4, 0.1), SIMD3(-0.7, 1.3, -0.7)] {
            let camera = camera(at: eye, lookingAt: register.center)
            let picture = try depth(of: [westWall, floor, .quad(register), .quad(rounded)], seenBy: camera)
            XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: register, seenBy: camera), depth: picture, camera: camera), "from \(eye)")
        }
    }

    func testALowWallReturnWithARoundedWallFootGetsNoFacing() throws {
        let grille = Quad(center: SIMD3(wallX + 0.002, 0.10, 0.6), widthAxis: SIMD3(0, 0, -1), heightAxis: SIMD3(0, 1, 0), width: 0.30, height: 0.20)
        let rounded = bevel(size: 0.14, z: 0.6)
        for eye in [SIMD3<Float>(-0.5, 1.3, 0.6), SIMD3(-0.5, 1.3, 0.2), SIMD3(-0.8, 0.9, 1.0)] {
            let camera = camera(at: eye, lookingAt: grille.center)
            let picture = try depth(of: [westWall, floor, .quad(grille), .quad(rounded)], seenBy: camera)
            XCTAssertNil(HVACDetectorBoxDepth.plane(ofBox: try detectorBox(around: grille, seenBy: camera), depth: picture, camera: camera), "from \(eye)")
        }
    }

    func testADepthImageOfTheWrongSizeIsRefused() {
        XCTAssertNil(DepthImage(width: 4, height: 3, depthMeters: [Float](repeating: 1, count: 11), confidence: [UInt8](repeating: 2, count: 12)))
        XCTAssertNil(DepthImage(width: 0, height: 3, depthMeters: [], confidence: []))
        XCTAssertNotNil(DepthImage(width: 4, height: 3, depthMeters: [Float](repeating: 1, count: 12), confidence: [UInt8](repeating: 2, count: 12)))
    }

    // MARK: - The observation

    func testTheBoxIsLaidOnTheMeasuredPlaneAndSaysSo() throws {
        let face = kickBoxFace()
        let camera = camera(at: SIMD3(-0.5, 1.3, 0.5), lookingAt: face.center)
        let box = try detectorBox(around: face, seenBy: camera)
        let plane = try XCTUnwrap(HVACDetectorBoxDepth.plane(ofBox: box, depth: try depth(of: [westWall, floor, .quad(face)], seenBy: camera), camera: camera))
        let observation = try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: box, onDepthPlane: plane, camera: camera, timestamp: 3))
        XCTAssertTrue(observation.facingMeasuredByDepth)
        XCTAssertEqual(observation.boxSource, .detectorPlane)
        XCTAssertEqual(observation.source, .detector)
        XCTAssertLessThan(degrees(between: observation.normal, slanted(40)), 1)
        XCTAssertLessThan(simd_distance(observation.center, face.center), 0.01, "the box's center on the face")
        XCTAssertGreaterThan(simd_dot(observation.normal, camera.position - observation.center), 0, "toward the camera")
        XCTAssertEqual(observation.timestamp, 3)

        // A box laid on its center hit, as before, does not say so.
        let onHit = try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: box, centerHit: face.center, surfaceNormal: up, camera: camera, timestamp: 3))
        XCTAssertFalse(onHit.facingMeasuredByDepth)
    }

    // MARK: - The tracker counts it as a measured facing

    /// The sightings of one vent from the cameras around it: on the depth plane when the fit passes, else on the
    /// center hit (the made-up raycast reads the louvers, 55 degrees up), as the app does.
    private func sightings(of quad: Quad, in elements: [Element], margin: CGFloat = 0.1, depthFrom eyes: [SIMD3<Float>], centerHitsFrom hitEyes: [SIMD3<Float>] = [], hitNormal: SIMD3<Float>? = nil) throws -> [HVACWorldObservation] {
        var made: [HVACWorldObservation] = []
        for (index, eye) in eyes.enumerated() {
            let camera = camera(at: eye, lookingAt: quad.center)
            let box = try detectorBox(around: quad, seenBy: camera, margin: margin)
            let plane = try XCTUnwrap(HVACDetectorBoxDepth.plane(ofBox: box, depth: try depth(of: elements, seenBy: camera), camera: camera), "from \(eye)")
            made.append(try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: box, onDepthPlane: plane, camera: camera, timestamp: TimeInterval(index))))
        }
        for (index, eye) in hitEyes.enumerated() {
            let camera = camera(at: eye, lookingAt: quad.center)
            let box = try detectorBox(around: quad, seenBy: camera, margin: margin)
            made.append(try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: box, centerHit: quad.center, surfaceNormal: hitNormal ?? slanted(55), camera: camera, timestamp: TimeInterval(eyes.count + index))))
        }
        return made
    }

    private func candidate(from observations: [HVACWorldObservation]) throws -> HVACCandidate {
        var tracker = HVACCandidateTracker()
        observations.forEach { tracker.ingest($0) }
        XCTAssertEqual(tracker.candidates.count, 1, "one vent")
        return try XCTUnwrap(tracker.candidates.first)
    }

    func testTheTrackerCountsDepthFacingsAsMeasuredFacings() throws {
        let face = kickBoxFace()
        let seen = try candidate(from: sightings(of: face, in: [westWall, floor, .quad(face)], depthFrom: eyes(around: face.center), centerHitsFrom: [SIMD3(-0.4, 1.2, 0.4)]))
        XCTAssertEqual(seen.observationCount, 6)
        XCTAssertEqual(seen.cornerSightings, 5, "the five depth fits, not the center hit")
        XCTAssertEqual(seen.depthPlaneSightings, 5)
        XCTAssertEqual(seen.centerHitSightings, 6, "every box was still laid at its center")
        XCTAssertLessThan(degrees(between: try XCTUnwrap(seen.cornerNormal?.simd), slanted(40)), 1)
        XCTAssertGreaterThan(try XCTUnwrap(seen.cornerAgreement), 0.999, "every view read the same face")
        XCTAssertTrue(seen.facingIsMeasuredOnlyByDepth)
        let decoded = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONCoding.encoder().encode(seen))
        XCTAssertEqual(decoded, seen)

        // A candidate with no depth fit writes no count.
        let hitOnly = try candidate(from: sightings(of: face, in: [], depthFrom: [], centerHitsFrom: [SIMD3(-0.4, 1.2, 0.4)]))
        XCTAssertNil(hitOnly.depthPlaneSightings)
        XCTAssertFalse(hitOnly.facingIsMeasuredOnlyByDepth)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(hitOnly)) as? [String: Any])
        XCTAssertNil(object["depthPlaneSightings"])
    }

    // MARK: - b115 now applies to the vent model's boxes

    private var geometry: RoomGeometry?

    /// The same room, its walls with the same ids, for the whole test.
    private func room() throws -> RoomGeometry {
        if let geometry { return geometry }
        let made = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date)
        geometry = made
        return made
    }

    private func westWallSurface(_ geometry: RoomGeometry) throws -> RoomSurface {
        try XCTUnwrap(geometry.surfaces.first { $0.kind == .wall && abs($0.transform.position.x - wallX) < 0.01 })
    }

    private struct NotKept: Error {}

    private func place(of candidate: HVACCandidate, file: StaticString = #filePath, line: UInt = #line) throws -> HVACCandidatePlace {
        guard case .kept(let place) = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room())).verdict(for: candidate) else {
            XCTFail("kept", file: file, line: line)
            throw NotKept()
        }
        return place
    }

    private func saved(_ candidate: HVACCandidate) async throws -> HVACAnnotation {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try room(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let kept = try XCTUnwrap(HVACCandidateSelection.select([candidate], geometry: try room()).kept.first)
        return try await editor.confirmCandidate(kept, score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .floor), type: .supply, now: Support.date)
    }

    func testAKickBoxSeenOnlyByTheVentModelIsSavedSlantedOnItsWallFoot() async throws {
        let face = kickBoxFace()
        let seen = try candidate(from: sightings(of: face, in: [westWall, floor, .quad(face)], depthFrom: eyes(around: face.center)))
        let place = try place(of: seen)
        XCTAssertEqual(place.surface, .wall(try westWallSurface(try room()).id))
        XCTAssertLessThan(degrees(between: place.normal.simd, slanted(40)), 1, "its measured facing")
        let vent = try await saved(seen)
        XCTAssertEqual(vent.plateTiltDegrees, 40)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: try room()))
        XCTAssertEqual(pose.surface, .wall)
        XCTAssertEqual(pose.tiltDegrees, 40)
        XCTAssertLessThan(degrees(between: pose.plateNormal, slanted(40)), 1, "drawn slanted as measured")
    }

    /// The owner's case in a made-up room: the face fills the corner, so the vent model's loose box, laid on it,
    /// reaches past the wall and the floor. Only the middle of the box was measured, so only that part must lie in
    /// the room. A plate measured at its four corners keeps b115's test on the whole plate, as before.
    func testTheCornerRegisterIsSavedSlantedThoughItsLooseBoxReachesPastTheWallAndFloor() async throws {
        let face = cornerRegisterFace()
        let seen = try candidate(from: sightings(of: face, in: [westWall, floor, .quad(face)], margin: 0.15, depthFrom: eyes(around: face.center)))
        let facing = try XCTUnwrap(seen.cornerFacing)
        let whole = try XCTUnwrap(SlantedWallFootVent.plate(of: seen, facing: facing).map {
            SlantedWallFootVent.Plate(transform: $0.transform, widthMeters: Float(seen.widthMeters), heightMeters: Float(seen.heightMeters))
        })
        XCTAssertNil(SlantedWallFootVent.wall(center: seen.center.simd, normal: facing.simd, plate: whole, geometry: try room()), "the whole loose box would reach through")

        let place = try place(of: seen)
        XCTAssertEqual(place.surface, .wall(try westWallSurface(try room()).id))
        XCTAssertLessThan(degrees(between: place.normal.simd, slanted(40)), 1)
        let vent = try await saved(seen)
        XCTAssertEqual(vent.plateTiltDegrees, 40)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: try room()))
        XCTAssertEqual(pose.tiltDegrees, 40)
        XCTAssertLessThan(degrees(between: pose.plateNormal, slanted(40)), 1)

        var atItsCorners = seen
        atItsCorners.depthPlaneSightings = nil
        guard case .kept(let flat) = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room())).verdict(for: atItsCorners) else { return XCTFail("kept") }
        XCTAssertEqual(flat.surface, .floor, "four corners measured the whole plate, which reaches through: flat, as before")
    }

    func testAFloorRegisterFlushWithTheFloorNearAWallStaysFlat() async throws {
        let register = floorRegister()
        let seen = try candidate(from: sightings(of: register, in: [westWall, floor, .quad(register)], depthFrom: [-0.4, -0.2, 0, 0.2, 0.4].map { SIMD3(-0.6, 1.4, register.center.z + $0) }))
        XCTAssertEqual(seen.depthPlaneSightings, 5)
        let place = try place(of: seen)
        XCTAssertEqual(place.surface, .floor)
        XCTAssertEqual(place.normal.simd, up)
        let vent = try await saved(seen)
        XCTAssertNil(vent.plateTiltDegrees)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: try room()))
        XCTAssertEqual(pose.surface, .floor)
        XCTAssertNil(pose.tiltDegrees)
    }

    func testAWallGrilleKeepsFacingOutOfItsWall() async throws {
        for (y, size) in [(Float(0.5), SIMD2<Float>(0.30, 0.15)), (0.12, SIMD2(0.30, 0.10)), (2.2, SIMD2(0.30, 0.15))] {
            let grille = wallGrille(height: y, size: size)
            let seen = try candidate(from: sightings(of: grille, in: [westWall, floor, .quad(grille)], depthFrom: eyes(around: grille.center)))
            let place = try place(of: seen)
            XCTAssertEqual(place.surface, .wall(try westWallSurface(try room()).id), "\(y) m up")
            XCTAssertLessThan(degrees(between: place.normal.simd, intoRoom), 1, "\(y) m up: out of its wall")
            let vent = try await saved(seen)
            XCTAssertNil(vent.plateTiltDegrees, "\(y) m up")
            let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: try room()))
            XCTAssertEqual(pose.surface, .wall, "\(y) m up")
            XCTAssertLessThan(degrees(between: pose.plateNormal, intoRoom), 1, "\(y) m up")
        }
    }

    /// Review M1: on a real grille some frames pass the depth's checks and some fall back to the center hit, which in
    /// the owner's scan landed on the floor's plane (straight up) or could land on the wall's. Both kinds of box are one
    /// vent: one candidate, saved slanted.
    func testDepthFitsAndCenterHitsOnTheFloorOrWallAreOneVentSavedSlanted() async throws {
        let face = cornerRegisterFace()
        let elements: [Element] = [westWall, floor, .quad(face)]
        let around = eyes(around: face.center)
        let hitEyes = [SIMD3<Float>(-0.4, 1.2, -0.5), SIMD3(-0.6, 1.4, -0.2), SIMD3(-0.5, 1.3, -0.8)]
        for hitNormal in [up, intoRoom] {
            let fits = try sightings(of: face, in: elements, margin: 0.15, depthFrom: around)
            let hits = try sightings(of: face, in: elements, margin: 0.15, depthFrom: [], centerHitsFrom: hitEyes, hitNormal: hitNormal)
            // As the frames come: a fit, a hit, a fit, a hit, a fit, a hit, then two fits.
            let mixed = [fits[0], hits[0], fits[1], hits[1], fits[2], hits[2], fits[3], fits[4]]
            let seen = try candidate(from: mixed)
            XCTAssertEqual(seen.observationCount, 8, "hits read \(hitNormal)")
            XCTAssertEqual(seen.depthPlaneSightings, 5)
            XCTAssertLessThan(degrees(between: try XCTUnwrap(seen.cornerFacing?.simd), slanted(40)), 1, "the depth fits' facing")
            let place = try place(of: seen)
            XCTAssertEqual(place.surface, .wall(try westWallSurface(try room()).id), "hits read \(hitNormal)")
            let vent = try await saved(seen)
            XCTAssertEqual(vent.plateTiltDegrees, 40, "hits read \(hitNormal)")
        }
    }

    /// Review M1: the wider join is for two boxes of the vent model laid on a plane, and not past 60 degrees: a wall
    /// grille and a floor register side by side at the wall foot stay two vents, as a rectangle and a box 30 degrees
    /// apart do.
    func testAWallGrilleAndAFloorRegisterSideBySideStayTwo() throws {
        func box(_ normal: SIMD3<Float>, at center: SIMD3<Float>, source: HVACCandidateSource, boxSource: HVACBoxSource?, time: TimeInterval) -> HVACWorldObservation {
            var made = HVACWorldObservation(center: center, normal: normal, widthMeters: 0.30, heightMeters: 0.12, planeFitErrorMeters: 0, visionConfidence: 0.8, timestamp: time, widthDirection: SIMD3(0, 0, 1))
            made.source = source
            made.boxSource = boxSource
            return made
        }
        var tracker = HVACCandidateTracker()
        tracker.ingest(box(intoRoom, at: SIMD3(wallX + 0.01, 0.10, 0.4), source: .detector, boxSource: .detectorPlane, time: 0))
        tracker.ingest(box(up, at: SIMD3(wallX + 0.10, 0.01, 0.4), source: .detector, boxSource: .detectorPlane, time: 1))
        XCTAssertEqual(tracker.candidates.count, 2, "90 degrees apart")

        var mixed = HVACCandidateTracker()
        mixed.ingest(box(slanted(40), at: SIMD3(-1.84, 0.09, 0.4), source: .rectangle, boxSource: nil, time: 0))
        mixed.ingest(box(slanted(70), at: SIMD3(-1.84, 0.09, 0.4), source: .detector, boxSource: .detectorPlane, time: 1))
        XCTAssertEqual(mixed.candidates.count, 2, "a rectangle keeps the 25 degrees")

        var boxes = HVACCandidateTracker()
        boxes.ingest(box(slanted(40), at: SIMD3(-1.84, 0.09, 0.4), source: .detector, boxSource: .detectorPlane, time: 0))
        boxes.ingest(box(slanted(85), at: SIMD3(-1.84, 0.09, 0.4), source: .detector, boxSource: .detectorPlane, time: 1))
        XCTAssertEqual(boxes.candidates.count, 1, "two boxes on a plane, 45 degrees apart")
    }

    /// Fewer than b115's 3 measured sightings, with center hits: flat on the floor, as before.
    func testTwoDepthFitsAndCenterHitsStayFlat() async throws {
        let face = kickBoxFace()
        let hits = [SIMD3<Float>(-0.5, 1.3, 0.0), SIMD3(-0.5, 1.3, 0.8), SIMD3(-0.4, 1.2, 0.4)]
        let seen = try candidate(from: sightings(of: face, in: [westWall, floor, .quad(face)], depthFrom: Array(eyes(around: face.center).prefix(2)), centerHitsFrom: hits))
        XCTAssertEqual(seen.cornerSightings, 2)
        XCTAssertNil(seen.cornerFacing)
        let place = try place(of: seen)
        XCTAssertEqual(place.surface, .floor)
        let vent = try await saved(seen)
        XCTAssertNil(vent.plateTiltDegrees)
    }
}
