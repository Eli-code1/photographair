import CoreGraphics
import CoreVideo
import Foundation
import IndoorAirMapperCore
import Vision

/// The one-tap search on the device: Vision rectangle detection in a region around the middle of
/// the camera picture (the reticle), over the frames of the next seconds. The corners of each
/// rectangle are raycast like the detection pipeline does, and `VentOutlineMeasurement` decides
/// whether they look like a vent around the tap. The same outline seen in 3 frames is taken; at
/// the deadline the one seen most often is taken, or none.
@MainActor
final class VisionVentOutlineFinder: VentOutlineFinding {
    /// The region of the captured image searched, around its center, as a fraction of each side.
    nonisolated static let regionFraction: CGFloat = 0.45
    static let framesToAgree = 3
    static let frameInterval: Duration = .milliseconds(120)
    /// Two outlines are the same when their centers and sizes differ by less than this.
    static let sameOutlineMeters: Float = 0.02

    private let frameSource: any AnnotateFrameSource
    private let raycaster: any Raycasting
    private let roomID: UUID
    /// Frames looked at in the last search, also when nothing was found (device self test).
    private(set) var lastFrames = 0

    init(frameSource: any AnnotateFrameSource, raycaster: any Raycasting, roomID: UUID) {
        self.frameSource = frameSource
        self.raycaster = raycaster
        self.roomID = roomID
    }

    func findOutline(around tap: RaycastHit, deadline: Date) async -> VentOutlineFindingResult? {
        var seen: [(outline: VentOutline, count: Int)] = []
        var frames = 0
        while Date() < deadline, !Task.isCancelled {
            if let capture = frameSource.captureFrame(for: roomID), let pose = capture.pose {
                frames += 1
                let cameraPosition = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
                let rectangles = await Self.rectangles(in: VentOutlineFrame(pixelBuffer: capture.pixelBuffer))
                for rectangle in rectangles where Self.contains(rectangle, CGPoint(x: 0.5, y: 0.5)) {
                    guard let outline = outline(of: rectangle, tap: tap.position, cameraPosition: cameraPosition) else { continue }
                    if let index = seen.firstIndex(where: { Self.isSame($0.outline, outline) }) {
                        seen[index].count += 1
                        if seen[index].count >= Self.framesToAgree {
                            return VentOutlineFindingResult(outline: seen[index].outline, framesSearched: frames)
                        }
                    } else {
                        seen.append((outline, 1))
                    }
                }
            }
            lastFrames = frames
            try? await Task.sleep(for: Self.frameInterval)
        }
        lastFrames = frames
        return seen.max { $0.count < $1.count }.map { VentOutlineFindingResult(outline: $0.outline, framesSearched: frames) }
    }

    /// The four corners raycast onto the room, then the vent checks.
    private func outline(of rectangle: HVACImageCandidate, tap: SIMD3<Float>, cameraPosition: SIMD3<Float>) -> VentOutline? {
        var corners: [SIMD3<Float>] = []
        for corner in ImageCornerConversion.corners(of: rectangle) {
            guard case .success(let hit) = raycaster.raycast(normalizedImagePoint: corner) else { return nil }
            corners.append(hit.position)
        }
        return try? VentOutlineMeasurement.measure(corners: corners, tap: tap, cameraPosition: cameraPosition).get()
    }

    private static func isSame(_ a: VentOutline, _ b: VentOutline) -> Bool {
        simd_distance(a.center, b.center) < sameOutlineMeters
            && abs(Float(a.widthMeters - b.widthMeters)) < sameOutlineMeters
            && abs(Float(a.heightMeters - b.heightMeters)) < sameOutlineMeters
    }

    /// Point in a convex quadrilateral (image coordinates, top left origin).
    static func contains(_ rectangle: HVACImageCandidate, _ point: CGPoint) -> Bool {
        let corners = ImageCornerConversion.corners(of: rectangle)
        var sign: CGFloat = 0
        for index in 0..<4 {
            let a = corners[index], b = corners[(index + 1) % 4]
            let cross = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
            if cross == 0 { continue }
            if sign == 0 { sign = cross > 0 ? 1 : -1 } else if (cross > 0) != (sign > 0) { return false }
        }
        return true
    }

    /// Vision in the region around the center, off the main actor. The captured image is in the
    /// sensor's orientation, which is what ARKit's normalized image points use, so Vision gets it
    /// unrotated (as in `HVACFrameAnalysis`).
    nonisolated static func rectangles(in frame: VentOutlineFrame) async -> [HVACImageCandidate] {
        await Task.detached(priority: .userInitiated) {
            let request = VNDetectRectanglesRequest()
            request.minimumAspectRatio = RectangleDetectionSettings.minimumAspectRatio
            request.maximumAspectRatio = RectangleDetectionSettings.maximumAspectRatio
            request.minimumSize = 0.1
            request.maximumObservations = 6
            request.minimumConfidence = RectangleDetectionSettings.minimumConfidence
            request.quadratureTolerance = RectangleDetectionSettings.quadratureToleranceDegrees
            let side = regionFraction
            // Vision's region is normalized with the origin at the bottom left; a centered region is the same either way.
            let region = CGRect(x: (1 - side) / 2, y: (1 - side) / 2, width: side, height: side)
            request.regionOfInterest = region
            let handler = VNImageRequestHandler(cvPixelBuffer: frame.pixelBuffer, orientation: .up, options: [:])
            guard (try? handler.perform([request])) != nil else { return [] }
            return (request.results ?? []).compactMap { observation in
                // Results are normalized to the region; put them back into the whole image.
                func full(_ point: CGPoint) -> CGPoint {
                    CGPoint(x: region.minX + point.x * region.width, y: region.minY + point.y * region.height)
                }
                return ImageCornerConversion.candidate(
                    visionTopLeft: full(observation.topLeft),
                    visionTopRight: full(observation.topRight),
                    visionBottomRight: full(observation.bottomRight),
                    visionBottomLeft: full(observation.bottomLeft),
                    confidence: observation.confidence
                )
            }
        }.value
    }
}

/// A camera image handed to Vision. ARKit never writes to a delivered buffer again, and only
/// Vision reads it here, which is why it may cross to the detection task.
struct VentOutlineFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
}
