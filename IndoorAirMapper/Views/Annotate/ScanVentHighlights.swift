import ARKit
import IndoorAirMapperCore
import Observation
import SwiftUI
import UIKit

/// The owner's idea during the scan (task 37): the candidates the detection is sure of (task 56)
/// and those that are likely (task 58, dashed) while RoomPlan captures are drawn over RoomPlan's capture view, from the camera pose of the newest frame. A
/// tap marks one; the scan goes on.
///
/// Task 66: a tap is stored at once as a mark in the room's files (`HVACScanMarkStore`), so the
/// list after the scan opens with "Marked during the scan". The vent itself is saved there, with
/// its type, through the candidate review's checks (the stored alignment result, task 10).
///
/// Task 115: taps again and again on one spot of the camera view where no outline is bring up the outline of the
/// candidate the scan keeps hidden there (`ScanTapBringUpRule`), drawn as a found vent is, so one more tap keeps it.
/// Task 136: every such tap also has the camera picture under the finger searched at once
/// (`HVACDetectionPipeline.searchUnderTap`), so a vent the search had not kept can still come up, and a burst that finds
/// nothing says why in the flight recorder (`ScanTapNothingThere`).
@MainActor
@Observable
final class ScanVentHighlights {
    private(set) var highlights: [VentHighlight] = []
    private(set) var markedIDs: [UUID] = []
    /// Design A (review D, change 22): the outline whose small type chooser is open, at most one.
    private(set) var chooserID: UUID?
    /// Task 115: the hidden candidates whose outline repeated taps brought up in this capture, each with the time it was
    /// last touched, so quick taps on it only keep it (review M1).
    private(set) var broughtUp = ScanBroughtUpOutlines()
    var broughtUpIDs: Set<UUID> { broughtUp.ids }
    /// Review 2, finding 2: the brought-up outlines still quick, whose badge takes no taps.
    private(set) var quietBadgeIDs: Set<UUID> = []
    /// Task b107: the callout beside the first box, once on this iPad. A tap on any box or its X ends it.
    let hint = VentBoxHintModel()
    @ObservationIgnored private let sessionManager: ARSessionManager
    @ObservationIgnored private let pipeline: HVACDetectionPipeline
    @ObservationIgnored private let roomID: () -> UUID
    /// Task 130, review 1: how the capture ended, read when the outlines stop, for the recorder's line.
    @ObservationIgnored private let captureEnd: () -> VentOutlineScore.CaptureEnd
    @ObservationIgnored private let projectID: UUID
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The candidates and the room of the newest refresh, for the X.
    @ObservationIgnored private var lastScan: (candidates: [HVACCandidate], context: RoomSpatialContext) = ([], RoomSpatialContext())
    /// The size of the overlay, which covers RoomPlan's capture view exactly.
    @ObservationIgnored var viewportSize: CGSize = .zero
    /// Task 115: where the overlay sits on the screen, in global points, so a tap the camera view saw lands on it.
    @ObservationIgnored var layerOrigin: CGPoint = .zero
    /// Task 115: the camera of the newest refresh, and the taps where no outline is, kept for the next one.
    @ObservationIgnored private var lastCamera: ViewCamera?
    @ObservationIgnored private var offOutlineTaps: [ScanTap] = []
    /// Task 136: the search of the camera picture under a tap now running, the newest tap that came while it ran (it is
    /// searched next), and the newest tap a "found no candidate there" line was written for, so a tap gets one line.
    @ObservationIgnored private var pictureSearch: Task<Void, Never>?
    @ObservationIgnored private var tapWaitingForSearch: (tap: ScanTap, camera: ViewCamera)?
    @ObservationIgnored private var lastReportedTapTime: TimeInterval?
    /// Review 1 of task 141, I2: until when a vent that comes up answers the camera's Look for a Vent at the Center, so
    /// VoiceOver moves to it.
    @ObservationIgnored private var lookedAtTheCenterUntil: TimeInterval = 0
    /// Task 130: the numbers of this capture's outlines, written to the flight recorder as one line when it ends.
    @ObservationIgnored private var score: VentOutlineScore?
    /// Task 130, review 1: the build the recorder's line names, as the visit score line of task 127 does: the
    /// archive's own number, or the newest release notes entry's for a dev copy.
    /// Task 127, review 2: the one rule, worked out once for the app (`AppRecorder`).
    private static var buildNumber: Int? { AppRecorder.buildNumber }
    /// Review 2, minor 1: a dev copy or the archive, as the visit score line says.
    private static var copy: VentOutlineScore.Copy { AppRecorder.copy }
    /// About 15 times a second: the outlines follow the camera without a redraw at every frame.
    private static let refreshInterval: Duration = .milliseconds(66)
    /// The near and far planes only shape the projection matrix; the field of view comes from it.
    private static let projectionNearMeters: CGFloat = 0.01
    private static let projectionFarMeters: CGFloat = 100
    #if DEBUG
    /// The candidates outlined now, for the `scanOverlay` self test (task 56).
    @ObservationIgnored private(set) var outlinedCandidates: [HVACCandidate] = []
    /// Task 58: how each of them is drawn, sure (solid) or likely (dashed).
    @ObservationIgnored private(set) var outlinedStyles: [UUID: VentHighlightStyle] = [:]
    /// Task 58: how often the X was tapped in this capture, for the same self test.
    @ObservationIgnored private(set) var dismissCount = 0
    /// Design A: how often the chooser opened, and how often a tile of it was tapped.
    @ObservationIgnored private(set) var chooserCount = 0
    @ObservationIgnored private(set) var answerCount = 0
    /// The overlay drawn over RoomPlan's view now, read by that self test.
    static weak var running: ScanVentHighlights?
    #endif

    init(
        sessionManager: ARSessionManager, pipeline: HVACDetectionPipeline, store: any ProjectStoring, projectID: UUID, roomID: @escaping () -> UUID,
        captureEnd: @escaping () -> VentOutlineScore.CaptureEnd
    ) {
        self.captureEnd = captureEnd
        self.sessionManager = sessionManager
        self.pipeline = pipeline
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
    }

    /// The layer is shown once per capture, so a start is a new capture: the marks of the scan
    /// before do not carry over to "Scan Again" (review A, M8).
    func start() {
        guard task == nil else { return }
        markedIDs = []
        chooserID = nil
        broughtUp = ScanBroughtUpOutlines()
        quietBadgeIDs = []
        offOutlineTaps = []
        endPictureSearch()
        // Review 2, minor 8: no doors or windows of an earlier capture; RoomPlan's next report of this room fills it.
        LiveRoomOpenings.reset()
        lastCamera = nil
        score = VentOutlineScore(startedAt: HVACDetectionPipeline.searchTime(uptime: ProcessInfo.processInfo.systemUptime))
        #if DEBUG
        dismissCount = 0
        chooserCount = 0
        answerCount = 0
        Self.running = self
        #endif
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }

    func stop() {
        // Task 130: the scan's outline numbers, once per capture, with the marks it ended with.
        if task != nil, let score { AppLog.record("hvac", score.recorderLine(marked: markedIDs, build: Self.buildNumber, copy: Self.copy, ended: captureEnd())) }
        score = nil
        task?.cancel()
        task = nil
        highlights = []
        chooserID = nil
        offOutlineTaps = []
        endPictureSearch()
        lastCamera = nil
        // Review of task 115, S3: what taps brought up was held for this capture only.
        pipeline.releaseTapHolds(roomID: roomID())
        #if DEBUG
        if Self.running === self { Self.running = nil }
        #endif
    }

    /// A tap inside an outline. Review of task 115, M1: on one taps brought up, a quick tap only keeps it
    /// (`ScanBroughtUpOutlines`); every other tap toggles as before.
    func tap(_ id: UUID) {
        hint.outlineTouched()
        apply(broughtUp.tap(on: id, marked: markedIDs, at: ProcessInfo.processInfo.systemUptime), for: id)
    }

    /// The check badge on a marked outline: it takes the mark back, brought up or not.
    func takeBack(_ id: UUID) {
        hint.outlineTouched()
        apply(ScanBroughtUpOutlines.takeBack(id, marked: markedIDs), for: id)
    }

    private func apply(_ marks: [UUID], for id: UUID) {
        updateQuietBadges()
        guard marks != markedIDs else { return }
        markedIDs = marks
        // Task 60, fix round 1: a mark keeps the candidate (stable from the tap on), so an early
        // outline of the detector is offered after the scan too. Taking the mark back leaves it a
        // candidate in the list.
        let isMarked = markedIDs.contains(id)
        if isMarked { score?.marked(id) } else { score?.unmarked(id) }
        if isMarked { pipeline.markDuringScan(id, roomID: roomID()) } else { pipeline.unmarkDuringScan(id, roomID: roomID()) }
        highlights = highlights.map { var h = $0; h.isMarked = markedIDs.contains(h.candidateID); return h }
        // Design A: a tap that marks opens the small chooser near the outline.
        chooserID = ScanTypeChooserRule.afterTap(on: id, isMarkedNow: isMarked, open: chooserID)
        #if DEBUG
        if isMarked { chooserCount += 1 }
        #endif
        // Task 66: stored at once, so Continue loses nothing.
        let store = store, projectID = projectID, room = roomID()
        Task { await HVACScanMarkStore.set(id, marked: isMarked, store: store, projectID: projectID, roomID: room) }
    }

    /// Design A: a tile of the chooser. The answer is stored with the mark at once and the chooser
    /// goes; the scan goes on.
    func answer(_ answer: VentAirAnswer, for id: UUID) {
        chooserID = nil
        #if DEBUG
        answerCount += 1
        #endif
        let store = store, projectID = projectID, room = roomID()
        Task { await HVACScanMarkStore.answer(id, answer, store: store, projectID: projectID, roomID: room) }
    }

    /// Design A: the close X of the chooser. The mark stays, without an answer.
    func closeChooser() {
        chooserID = nil
    }

    /// Task 58, the X: the candidate is rejected now and its outline goes away at once. The scan
    /// goes on.
    func dismiss(_ id: UUID) {
        hint.outlineTouched()
        guard let candidate = lastScan.candidates.first(where: { $0.id == id }) else { return }
        score?.dismissed(id)
        markedIDs.removeAll { $0 == id }
        broughtUp.forget(id)
        highlights.removeAll { $0.candidateID == id }
        chooserID = ScanTypeChooserRule.stillOpen(chooserID, shown: highlights.map(\.candidateID))
        #if DEBUG
        dismissCount += 1
        #endif
        let context = lastScan.context, room = roomID(), store = store, projectID = projectID
        Task {
            await HVACScanMarkStore.set(id, marked: false, store: store, projectID: projectID, roomID: room)
            await pipeline.dismissDuringScan(candidate, roomID: room, context: context, at: Date())
        }
    }

    /// Task 115: a tap on the camera view where no outline, X or chooser is (the camera view underneath saw it), in
    /// global points. Taps again and again on one spot bring up the hidden candidate there; with nothing there, nothing
    /// changes on the screen. A tap on an outline never comes here: the outline takes it (`tap`).
    func tapOffOutline(atGlobal point: CGPoint) {
        guard task != nil, let camera = lastCamera else { return }
        let local = SIMD2(Float(point.x - layerOrigin.x), Float(point.y - layerOrigin.y))
        guard local.x >= 0, local.y >= 0, local.x <= camera.viewportSize.x, local.y <= camera.viewportSize.y else { return }
        // Where the tap lands in the room, so taps on one spot count together when the iPad turned between them. A
        // raycast reads the session; it changes nothing in it. Review minor 6: in the scan's numbers, as the candidates
        // are (the floor shift of a position check taken out, as the vent search does).
        let shift = sessionManager.trueFloorShiftMeters
        let roomPoint = camera.ray(through: local).flatMap { ray in
            (try? pipeline.raycaster.candidateRaycast(origin: ray.origin, direction: ray.direction).get().position)
                .map { TrueFloorShift.ventSearch(position: $0, shiftMeters: shift) }
        }
        let looked = hiddenOptions(camera: camera)
        // Review minor 8 and review 2, minor 5: a tap just beside an outline brought up moments ago only keeps it, unless
        // it is on another hidden vent.
        let now = ProcessInfo.processInfo.systemUptime
        if let id = ScanTapBringUpRule.haloTap(at: local, among: highlights, quick: broughtUp.quickIDs(at: now), options: looked.options) {
            hint.outlineTouched()
            apply(broughtUp.keep(id, marked: markedIDs, at: now), for: id)
            return
        }
        // Task 136, review 1, minor 5: with which way the iPad faced, so a turn between two taps is seen.
        let tap = ScanTap(time: now, screenPoint: local, roomPoint: roomPoint, viewDirection: camera.forward)
        let outcome = ScanTapBringUpRule.after(tap, earlier: offOutlineTaps, options: looked.options)
        offOutlineTaps = outcome.taps
        if let id = outcome.broughtUp, let candidate = looked.explained.kept.first(where: { $0.id == id }) {
            bringUp(candidate, taps: outcome.repeatedTaps, foundByPictureSearch: false, at: now)
        } else {
            // Task 136: nothing kept under the finger yet: the camera picture under it is searched at once, and the taps
            // are asked again when that is done.
            searchPicture(under: tap, camera: camera)
        }
    }

    /// Review 1 of task 141, I2: the camera's accessibility action, Look for a Vent at the Center: the same taps where no
    /// outline is, on the middle of the view, as many as bring a vent up, so the same rule and the same picture search
    /// run with the same recorder lines. A vent that comes up is where VoiceOver goes next; with nothing there the
    /// screen stays as it is and says nothing, as for a finger.
    func lookAtTheCenter() {
        let taps = CameraAccessibility.centerTaps(origin: SIMD2(Float(layerOrigin.x), Float(layerOrigin.y)),
                                                  size: SIMD2(Float(viewportSize.width), Float(viewportSize.height)))
        guard !taps.isEmpty, task != nil else { return }
        AppLog.record("hvac", "accessibility: look for a vent at the center")
        lookedAtTheCenterUntil = ProcessInfo.processInfo.systemUptime + ScanTapBringUpConstants.withinSeconds + 2
        for tap in taps { tapOffOutline(atGlobal: CGPoint(x: CGFloat(tap.x), y: CGFloat(tap.y))) }
    }

    /// Task 115: the hidden candidates (with why the others are left out, task 136) and those of them the camera shows now.
    private func hiddenOptions(camera: ViewCamera) -> (explained: HVACHiddenCandidatePool.Explained, options: [ScanTapOption]) {
        let outlinedIDs = Set(highlights.map(\.candidateID))
        let outlined = lastScan.candidates.filter { outlinedIDs.contains($0.id) }
        let explained = pipeline.explainedHiddenScanCandidates(for: roomID(), outlined: outlined)
        return (explained, ScanTapBringUpRule.options(candidates: explained.kept, camera: camera, excluding: outlinedIDs))
    }

    private func bringUp(_ candidate: HVACCandidate, taps: Int, foundByPictureSearch: Bool, at now: TimeInterval) {
        // Review 1, minor 3: the taps start over, so a tap waiting for a search has nothing left to find.
        tapWaitingForSearch = nil
        broughtUp.bringUp(candidate.id, at: now)
        score?.broughtUp(candidate.id)
        updateQuietBadges()
        pipeline.bringUpByTaps(candidate.id, roomID: roomID())
        AppLog.record("hvac", ScanTapBringUpRule.recorderLine(candidate, taps: taps, foundByPictureSearch: foundByPictureSearch))
        refresh()
        if now < lookedAtTheCenterUntil {
            lookedAtTheCenterUntil = 0
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    /// Task 136: one search at a time; a tap that comes meanwhile is searched next (the newest one only).
    private func searchPicture(under tap: ScanTap, camera: ViewCamera) {
        guard pictureSearch == nil else {
            // Review 1, minor 1: with its own camera, so its region is where its finger was.
            tapWaitingForSearch = (tap, camera)
            return
        }
        let room = roomID()
        pictureSearch = Task { [weak self] in
            guard let pipeline = self?.pipeline else { return }
            let searched = await pipeline.searchUnderTap(view: camera, screenPoint: tap.screenPoint, tapRoomPoint: tap.roomPoint, roomID: room)
            guard !Task.isCancelled, let self else { return }
            self.pictureSearch = nil
            self.finishPictureSearch(of: tap, camera: camera, searched: searched)
            if let next = self.tapWaitingForSearch, self.task != nil {
                self.tapWaitingForSearch = nil
                self.searchPicture(under: next.tap, camera: next.camera)
            }
        }
    }

    /// Task 136: what the picture under the finger showed is among the candidates now. With taps enough on that spot
    /// the newest brings up the one under its finger; with nothing there, the recorder's line says what was near and
    /// what the search found (`ScanTapNothingThere`), once per tap.
    private func finishPictureSearch(of tap: ScanTap, camera tapCamera: ViewCamera, searched: HVACDetectionPipeline.TapSearchOutcome) {
        guard task != nil else { return }
        let camera = lastCamera ?? tapCamera
        let now = ProcessInfo.processInfo.systemUptime
        let looked = hiddenOptions(camera: camera)
        guard let outcome = ScanTapBringUpRule.afterPictureSearch(of: tap, taps: offOutlineTaps, now: now, options: looked.options) else { return }
        if let id = outcome.broughtUp, let candidate = looked.explained.kept.first(where: { $0.id == id }) {
            offOutlineTaps = outcome.taps
            // Review 1, minor 2: only what this search's own rectangles joined or made.
            bringUp(candidate, taps: outcome.repeatedTaps, foundByPictureSearch: searched.placedIDs.contains(id), at: now)
            return
        }
        guard outcome.repeatedTaps >= ScanTapBringUpConstants.tapsNeeded, let newest = outcome.tap, newest.time != lastReportedTapTime else { return }
        lastReportedTapTime = newest.time
        let nearest = ScanTapBringUpRule.nearest(to: newest.screenPoint, among: looked.options)
        let leftOut = looked.explained.leftOut
        let leftOutNearest = ScanTapBringUpRule.nearest(
            to: newest.screenPoint, among: ScanTapBringUpRule.options(candidates: leftOut.map(\.candidate), camera: camera, excluding: [])
        )
        let line = ScanTapNothingThere(
            taps: outcome.repeatedTaps, hidden: looked.explained.kept.count, onScreen: looked.options.count,
            nearestPoints: nearest?.points, leftOutPoints: leftOutNearest?.points,
            leftOutReason: leftOutNearest.flatMap { near in leftOut.first { $0.candidate.id == near.id }?.reason },
            pictureSearch: searched.result
        ).line
        AppLog.record("hvac", line)
    }

    private func endPictureSearch() {
        pictureSearch?.cancel()
        pictureSearch = nil
        tapWaitingForSearch = nil
        lastReportedTapTime = nil
    }

    /// Review 2, finding 2: which badges wait now. Set only when it changes, so the overlay redraws only then.
    private func updateQuietBadges() {
        let quiet = broughtUp.quickIDs(at: ProcessInfo.processInfo.systemUptime)
        if quiet != quietBadgeIDs { quietBadgeIDs = quiet }
    }

    /// The camera of the view on screen from the newest frame. The frame is used only here.
    /// Through `currentFrameWhileRunning` (rule 8a): a camera that stalls gives no outlines, not
    /// outlines frozen on an old pose (review A, M7).
    private func refresh() {
        // Review 1 of task 130: no outline until this room's vent search runs for this capture. On a Scan Again the
        // room's memory still holds the capture before until then, at places that mean nothing in the new session.
        guard VentHighlightPlanner.scanOutlinesMayShow(searchIsRunning: pipeline.isRunning, searchRoomID: pipeline.currentRoom?.roomID, roomID: roomID()) else {
            lastCamera = nil
            lastScan = ([], RoomSpatialContext())
            if !highlights.isEmpty {
                highlights = []
                chooserID = nil
                #if DEBUG
                outlinedCandidates = []
                outlinedStyles = [:]
                #endif
            }
            return
        }
        guard viewportSize.width > 0, viewportSize.height > 0,
              let frame = sessionManager.currentFrameWhileRunning,
              let orientation = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.interfaceOrientation }).first
        else { lastCamera = nil; return }
        let projection = frame.camera.projectionMatrix(for: orientation, viewportSize: viewportSize, zNear: Self.projectionNearMeters, zFar: Self.projectionFarMeters)
        let yScale = projection.columns.1.y
        guard yScale.isFinite, yScale > 0 else { lastCamera = nil; return }
        let camera = ViewCamera(
            cameraToWorld: frame.camera.viewMatrix(for: orientation).inverse,
            verticalFOVRadians: 2 * atan(1 / yScale),
            viewportSize: SIMD2(Float(viewportSize.width), Float(viewportSize.height))
        )
        // Task 56: of the candidates task 36 offers, those the app is sure of, and since task 58
        // the likely ones after them.
        lastCamera = camera
        updateQuietBadges()
        let scan = pipeline.scanCandidates(for: roomID(), including: broughtUpIDs)
        lastScan = scan
        let next = VentHighlightPlanner.scanHighlights(
            candidates: scan.candidates, context: scan.context, camera: camera, marked: markedIDs, broughtUp: broughtUpIDs
        )
        // Task 130: every refresh, so an outline that goes while its vent is in the picture is seen going.
        score?.drawn(next, candidates: scan.candidates, camera: camera, broughtUp: broughtUpIDs, at: HVACDetectionPipeline.searchTime(uptime: frame.timestamp))
        if next != highlights {
            highlights = next
            chooserID = ScanTypeChooserRule.stillOpen(chooserID, shown: next.map(\.candidateID))
            #if DEBUG
            outlinedCandidates = scan.candidates.filter { candidate in next.contains { $0.candidateID == candidate.id } }
            outlinedStyles = Dictionary(next.map { ($0.candidateID, $0.style) }, uniquingKeysWith: { first, _ in first })
            #endif
        }
    }
}

extension ScanFlowModel.Phase {
    /// Task 130, review 1: how a capture ended, read when its outlines stop (the phase has moved on by then).
    var outlineCaptureEnd: VentOutlineScore.CaptureEnd {
        switch self {
        case .processing, .complete: .finished
        case .failed: .failed
        case .preparing, .rescanBlocked, .guidance, .starting, .capturing, .cancelled: .cancelled
        }
    }
}

/// Over RoomPlan's capture view: the outlines only; every touch outside them goes to the view underneath.
struct ScanVentHighlightLayer: View {
    let highlights: ScanVentHighlights
    /// Task 58 fix 1: the scan screen's own controls, in global points.
    var keptClear: [CGRect] = []

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            let clear = keptClear.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
            VentHighlightOverlay(
                highlights: highlights.highlights, style: .scan, safeArea: geometry.safeAreaInsets,
                onDismiss: { highlights.dismiss($0) },
                onCheck: { highlights.takeBack($0) },
                quietBadges: highlights.quietBadgeIDs,
                keptClear: clear
            ) { highlights.tap($0) }
                .overlay {
                    // Task b107: the first box of a scan on this iPad says what the boxes are.
                    VentBoxHintCallout(
                        model: highlights.hint, highlights: highlights.highlights, safeArea: geometry.safeAreaInsets,
                        size: geometry.size, keptClear: clear
                    )
                }
                .overlay {
                    // Design A: the small type chooser near the outline it was opened for.
                    if let id = highlights.chooserID, let highlight = highlights.highlights.first(where: { $0.candidateID == id }) {
                        ScanTypeChooser(highlight: highlight, safeArea: geometry.safeAreaInsets, size: geometry.size) { answer in
                            highlights.answer(answer, for: id)
                        } onClose: {
                            highlights.closeChooser()
                        }
                    }
                }
                .onAppear {
                    highlights.viewportSize = geometry.size
                    highlights.layerOrigin = origin
                    highlights.start()
                }
                .onChange(of: geometry.size) { _, size in highlights.viewportSize = size }
                .onChange(of: origin) { _, newOrigin in highlights.layerOrigin = newOrigin }
                .onDisappear { highlights.stop() }
        }
        .ignoresSafeArea()
    }
}
