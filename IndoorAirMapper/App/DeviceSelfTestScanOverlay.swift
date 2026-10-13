#if DEBUG
// Debug builds only. The `scanOverlay` mode of the device self test (task 56). It NEEDS A PERSON
// who scans the room twice. Does RoomPlan keep working while the outlines of sure vents are drawn
// over its view? Two scans of 20 s in one run: the first with the overlay on, the second with it
// off. The switch of Settings > Diagnostics is put back as it was at the end.
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest scanOverlay
//
// Per scan (overlay=on, overlay=off) it prints:
//   scanOverlay detection   framesRead framesAnalyzed (frames read and analyzed by the vent detection)
//   scanOverlay roomPlan    the coaching states RoomPlan gave, with counts
//   scanOverlay room        walls objects of the processed room, and the scan check's verdict
//   scanOverlay camera      fps from the frame timestamps during the capture, the largest gap
//   scanOverlay outlined    the sure candidates outlined (count, most at once, sizes)
//   scanOverlay likely      task 58: the likely candidates outlined dashed (count, most at once, sizes)
//   scanOverlay outlinedBySource  task 60: of those outlined, seen by the detector or by rectangles only
//   scanOverlay dismissed   task 58: the taps on an X. Always 0: the test taps nothing
//   scanOverlay chooser     design A: the taps that marked an outline and opened the small type
//                           chooser, and the tiles tapped in it. Simulated 0: the person's taps only
// and at the end one line `scanOverlay compare`: the same walls within one, the same verdict, and
// the frame rate within 10 percent, each true or false, and pass.
//
// Only the iPad shows (task 58): whether likely outlines appear on a first scan and how soon,
// whether the dashed ones grow clearer while the person looks, whether an X can be hit while
// moving, and whether a badge ever sits over RoomPlan's or the app's buttons. The person may tap
// an X or an outline during the scan; the test itself taps nothing, so `dismissed` counts the
// person's taps only.

import ARKit
import Foundation
import IndoorAirMapperCore

extension DeviceSelfTest {
    static let scanOverlaySeconds = 20.0
    /// Read faster than the camera's 60 frames per second, so every frame is seen.
    static let frameReadMilliseconds = 8
    /// The scan keeps working under the overlay (task 56): the same walls within this many, ...
    static let scanOverlayWallTolerance = 1
    /// ... and the frame rate within this share of the scan without it.
    static let scanOverlayFrameRateTolerance = 0.10

    struct OverlayScanResult {
        var walls: Int?
        var objects: Int?
        var verdict: String
        var framesPerSecond: Double?
    }

    func runScanOverlay() async throws {
        let before = environment.featureFlags.scanVentHighlights
        defer { environment.featureFlags.scanVentHighlights = before }
        emit("scanOverlay flags automaticHVACDetection=\(environment.featureFlags.automaticHVACDetection) overlayBefore=\(before)")
        let project = try await makeProject()
        var results: [Bool: OverlayScanResult] = [:]
        for overlay in [true, false] {
            environment.featureFlags.scanVentHighlights = overlay
            await count(seconds: 5, text: "Scan \(overlay ? 1 : 2) of 2 starts. Scan the room slowly for 20 seconds: walls, floor, and the vents.")
            results[overlay] = try await scanWithOverlay(overlay, in: project)
            if case .complete = target?.model.phase { target?.model.closeAfterCompletion() }
            dismissScanFlow()
            try await Task.sleep(for: .seconds(2))
        }
        instruction = "Done. You can put the iPad down."
        guard let on = results[true], let off = results[false] else { throw SelfTestFailure("a scan is missing") }
        let sameWalls = on.walls.flatMap { a in off.walls.map { abs(a - $0) <= Self.scanOverlayWallTolerance } } ?? false
        let sameVerdict = on.verdict == off.verdict
        let ratio = on.framesPerSecond.flatMap { a in off.framesPerSecond.map { $0 > 0 ? a / $0 : 0 } }
        let sameRate = ratio.map { abs($0 - 1) <= Self.scanOverlayFrameRateTolerance } ?? false
        emit("scanOverlay compare wallsOn=\(on.walls.map(String.init) ?? "none") wallsOff=\(off.walls.map(String.init) ?? "none") sameWalls=\(sameWalls) "
            + "verdictOn=\(on.verdict) verdictOff=\(off.verdict) sameVerdict=\(sameVerdict) "
            + "fpsRatio=\(ratio.map { String(format: "%.3f", $0) } ?? "none") sameRate=\(sameRate) pass=\(sameWalls && sameVerdict && sameRate)")
    }

    private func count(seconds: Int, text: String) async {
        instruction = text
        for left in stride(from: seconds, to: 0, by: -1) {
            countdown = left
            try? await Task.sleep(for: .seconds(1))
        }
        countdown = nil
        // Nothing of the self test covers RoomPlan's view while it captures.
        instruction = nil
    }

    private func scanWithOverlay(_ overlay: Bool, in project: Project) async throws -> OverlayScanResult {
        let label = overlay ? "on" : "off"
        _ = RoomPlanInstructionLog.take()
        let session = environment.arSessionManager.session
        let pipeline = environment.hvacPipeline
        let samples = OverlayScanSamples()
        let sampler = Task { @MainActor [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(Self.frameReadMilliseconds))
                guard let model = self?.target?.model else { continue }
                guard model.phase == .capturing else {
                    if samples.wasCapturing { break } else { continue }
                }
                samples.wasCapturing = true
                samples.searches = model.searchesForHVAC
                if let timestamp = session.currentFrame?.timestamp, timestamp != samples.timestamps.last { samples.timestamps.append(timestamp) }
                tick += 1
                if tick % 25 == 0 {
                    samples.detection = (pipeline.stats.framesRead, pipeline.stats.framesAnalyzed)
                    let running = ScanVentHighlights.running
                    let now = running?.outlinedCandidates ?? []
                    let styles = running?.outlinedStyles ?? [:]
                    let sure = now.filter { styles[$0.id] != .likely }, likely = now.filter { styles[$0.id] == .likely }
                    samples.mostAtOnce = max(samples.mostAtOnce, sure.count)
                    samples.mostLikelyAtOnce = max(samples.mostLikelyAtOnce, likely.count)
                    for candidate in sure { samples.outlined[candidate.id] = candidate }
                    for candidate in likely { samples.likely[candidate.id] = candidate }
                    samples.dismissTaps = running?.dismissCount ?? samples.dismissTaps
                    samples.chooserTaps = running?.chooserCount ?? samples.chooserTaps
                    samples.chooserAnswers = running?.answerCount ?? samples.chooserAnswers
                }
            }
        }
        let scan = try await scanRoom(named: "Self Test Overlay \(label)", in: project, captureSeconds: Self.scanOverlaySeconds)
        sampler.cancel()
        let timestamps = samples.timestamps, detection = samples.detection, outlined = samples.outlined, mostAtOnce = samples.mostAtOnce
        await reportResult(of: scan)

        emit("scanOverlay overlay=\(label) detection searchesForHVAC=\(samples.searches) framesRead=\(detection.read) framesAnalyzed=\(detection.analyzed)")
        let states = RoomPlanInstructionLog.take().sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        emit("scanOverlay overlay=\(label) roomPlan instructions=\(states.isEmpty ? "none" : states.joined(separator: ","))")
        let counts = scan.model.lastSummary?.elementCounts
        let verdict: String
        if case .complete(let completion) = scan.model.phase {
            verdict = completion.verdict?.rawValue ?? "none"
        } else {
            verdict = "scanNotComplete"
        }
        emit("scanOverlay overlay=\(label) room walls=\(counts.map { String($0.walls) } ?? "none") objects=\(counts.map { String($0.objects) } ?? "none") verdict=\(verdict)")
        let gaps = zip(timestamps.dropFirst(), timestamps).map { $0 - $1 }
        let span = (timestamps.last ?? 0) - (timestamps.first ?? 0)
        let fps = timestamps.count > 1 && span > 0 ? Double(timestamps.count - 1) / span : nil
        emit("scanOverlay overlay=\(label) camera frames=\(timestamps.count) seconds=\(String(format: "%.1f", span)) "
            + "fps=\(fps.map { String(format: "%.1f", $0) } ?? "none") largestGapMs=\(String(format: "%.0f", (gaps.max() ?? 0) * 1000))")
        func sizes(_ candidates: [UUID: HVACCandidate]) -> String {
            let list = candidates.values.sorted { $0.observationCount > $1.observationCount }
                .map { String(format: "%.2fx%.2f", $0.widthMeters, $0.heightMeters) }
            return list.isEmpty ? "none" : list.joined(separator: ",")
        }
        emit("scanOverlay overlay=\(label) outlined count=\(outlined.count) mostAtOnce=\(mostAtOnce) sizes=\(sizes(outlined))")
        // Task 58: a candidate can be likely first and sure later; it is counted in both then.
        emit("scanOverlay overlay=\(label) likely count=\(samples.likely.count) mostAtOnce=\(samples.mostLikelyAtOnce) sizes=\(sizes(samples.likely))")
        emit("scanOverlay overlay=\(label) dismissed taps=\(samples.dismissTaps) simulated=0")
        // Design A: the small type chooser after a tap that marks an outline.
        emit("scanOverlay overlay=\(label) chooser taps=\(samples.chooserTaps) answers=\(samples.chooserAnswers) simulated=0")
        // Task 60: of every candidate outlined in this run, sure or likely, how many the trained
        // detector saw and how many only the rectangle search saw.
        let everyOutlined = outlined.merging(samples.likely) { newer, _ in newer }
        emit(HVACOutlineSources.line(label: label, outlined: Array(everyOutlined.values)))
        return OverlayScanResult(walls: counts?.walls, objects: counts?.objects, verdict: verdict, framesPerSecond: fps)
    }
}
/// What the sampler saw during one capture. Main actor only.
@MainActor
final class OverlayScanSamples {
    var timestamps: [TimeInterval] = []
    var detection = (read: 0, analyzed: 0)
    var outlined: [UUID: HVACCandidate] = [:]
    var mostAtOnce = 0
    /// Task 58.
    var likely: [UUID: HVACCandidate] = [:]
    /// Design A: the chooser opened by a tap that marked, and the tiles tapped in it.
    var chooserTaps = 0
    var chooserAnswers = 0
    var mostLikelyAtOnce = 0
    var dismissTaps = 0
    var searches = false
    var wasCapturing = false
}
#endif
