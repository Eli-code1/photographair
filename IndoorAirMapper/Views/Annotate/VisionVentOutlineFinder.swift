import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import IndoorAirMapperCore
import Vision

/// The one-tap search on the device: Vision rectangle detection in a region around the middle of
/// the camera picture (the reticle), over the frames of the next seconds. The corners of each
/// rectangle are raycast along the rays of the camera that took the image, rectangles in one line are joined
/// (task 40), slots side by side are joined (task 47), and `VentOutlineMeasurement` decides whether they look like a vent around the tap. The same outline seen in 3 frames is taken; at
/// the deadline the one seen most often is taken, or none.
@MainActor
final class VisionVentOutlineFinder: VentOutlineFinding {
    /// The region of the captured image searched, around its center, as a fraction of each side.
    nonisolated static let regionFraction: CGFloat = 0.45
    static let framesToAgree = 3
    static let frameInterval: Duration = .milliseconds(120)
    /// Two outlines are the same when their centers and sizes differ by less than this.
    static let sameOutlineMeters: Float = 0.02
    let offersOutlineWhenNotFound = true

    private let frameSource: any AnnotateFrameSource
    private let raycaster: any Raycasting
    private let roomID: UUID
    /// Frames looked at in the last search, also when nothing was found (device self test).
    private(set) var lastFrames = 0
    /// Rectangles of the last search whose one missing corner was put on the plane of the other three (device self test).
    private(set) var completedCorners = 0

    init(frameSource: any AnnotateFrameSource, raycaster: any Raycasting, roomID: UUID) {
        self.frameSource = frameSource
        self.raycaster = raycaster
        self.roomID = roomID
    }

    func findOutline(around tap: RaycastHit, deadline: Date) async -> VentOutlineFindingResult? {
        var seen: [(outline: VentOutline, count: Int)] = []
        var frames = 0
        completedCorners = 0
        while Date() < deadline, !Task.isCancelled {
            if let capture = frameSource.captureFrame(for: roomID), let pose = capture.pose {
                frames += 1
                let cameraPosition = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
                let rectangles = await Self.rectangles(in: VentOutlineFrame(pixelBuffer: capture.pixelBuffer))
                // Task 40: groups of slats in one line are joined first, so the whole register
                // counts; task 47: then the slots of a slot diffuser, side by side.
                let cornerSets = rectangles.compactMap { surfaceCorners(of: $0, camera: capture.camera, tap: tap.position) }
                if let outline = VentOutlineMeasurement.measureJoined(cornerSets: cornerSets, tap: tap.position, cameraPosition: cameraPosition).first {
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

    /// The four corners raycast onto the room along the rays of the camera whose image Vision
    /// read, not from the newest frame: the iPad moves during Vision's await (review A, I2).
    /// Task 47: one corner that misses is put on the plane of the other three
    /// (`VentOutlineCornerCompletion`); two that miss drop the rectangle.
    private func surfaceCorners(of rectangle: HVACImageCandidate, camera: CapturedCamera?, tap: SIMD3<Float>) -> [SIMD3<Float>]? {
        guard let camera else { return nil }
        let points = ImageCornerConversion.corners(of: rectangle).map { SIMD2(Float($0.x), Float($0.y)) }
        let result = VentOutlineCornerCasting.corners(imagePoints: points, camera: camera, tap: tap) { origin, direction in
            guard case .success(let hit) = raycaster.raycast(origin: origin, direction: direction) else { return nil }
            return hit.position
        }
        if result?.completedOne == true { completedCorners += 1 }
        return result?.corners
    }

    private static func isSame(_ a: VentOutline, _ b: VentOutline) -> Bool {
        simd_distance(a.center, b.center) < sameOutlineMeters
            && abs(Float(a.widthMeters - b.widthMeters)) < sameOutlineMeters
            && abs(Float(a.heightMeters - b.heightMeters)) < sameOutlineMeters
    }

    /// Vision in the region around the center, off the main actor. The captured image is in the
    /// sensor's orientation, which is what ARKit's normalized image points use, so Vision gets it
    /// unrotated (as in `HVACFrameAnalysis`). Task 142: the region is cut out and searched as a picture of its own
    /// (`VentOutlineSearchRegion`), and the corners are put back into the whole picture. Until then the search set
    /// Vision's region of interest and mapped the corners back from it, but Vision already gives them in the whole
    /// picture, so the outline came out shrunk toward the middle.
    nonisolated static func rectangles(in frame: VentOutlineFrame) async -> [HVACImageCandidate] {
        await Task.detached(priority: .userInitiated) {
            let pixelBuffer = frame.pixelBuffer
            let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
            // Core Image's pixel rects have their origin at the bottom left, as Vision's normalized ones do.
            guard let rect = VentOutlineSearchRegion.pixelRect(of: VentOutlineSearchRegion.centered(fraction: regionFraction), imageWidth: width, imageHeight: height),
                  let cut = VentOutlineCutContext.shared.createCGImage(CIImage(cvPixelBuffer: pixelBuffer), from: rect) else { return [] }
            let covered = VentOutlineSearchRegion.covered(by: rect, imageWidth: width, imageHeight: height)
            let request = VNDetectRectanglesRequest()
            // Task 47: smaller and thinner than during the scan (a far ceiling vent, one slot of
            // a slot diffuser); the ones nearest the middle are measured.
            request.minimumAspectRatio = VentOutlineConstants.searchMinimumAspectRatio
            request.maximumAspectRatio = RectangleDetectionSettings.maximumAspectRatio
            // Fix round 1 (review 1, M4): Vision measures the size from the picture it reads, the cut; the search's
            // smallest rectangle stays measured against the whole picture, as before the cut.
            request.minimumSize = min(VentOutlineConstants.searchMinimumSize / Float(regionFraction), 1)
            request.maximumObservations = VentOutlineConstants.searchVisionObservations
            request.minimumConfidence = RectangleDetectionSettings.minimumConfidence
            request.quadratureTolerance = RectangleDetectionSettings.quadratureToleranceDegrees
            let handler = VNImageRequestHandler(cgImage: cut, orientation: .up, options: [:])
            guard (try? handler.perform([request])) != nil else { return [] }
            let found = (request.results ?? []).compactMap { observation -> HVACImageCandidate? in
                func whole(_ point: CGPoint) -> CGPoint { VentOutlineSearchRegion.wholePicturePoint(point, cutCovering: covered) }
                return ImageCornerConversion.candidate(
                    visionTopLeft: whole(observation.topLeft),
                    visionTopRight: whole(observation.topRight),
                    visionBottomRight: whole(observation.bottomRight),
                    visionBottomLeft: whole(observation.bottomLeft),
                    confidence: observation.confidence
                )
            }
            return VentOutlineSearch.nearestToMiddle(found)
        }.value
    }
}

/// Task 142: one Core Image context for the cuts of the one-tap search: a context is expensive to make and safe to use
/// from several threads.
enum VentOutlineCutContext {
    static let shared = CIContext(options: [.cacheIntermediates: false])
}

/// A camera image handed to Vision. ARKit never writes to a delivered buffer again, and only
/// Vision reads it here, which is why it may cross to the detection task.
struct VentOutlineFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
}
