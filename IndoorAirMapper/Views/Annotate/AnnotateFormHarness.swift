#if DEBUG
// Debug builds only. `-annotateFormHarness` shows the real annotation screen (`AnnotateScreen`,
// with its real sheets, dialogs, and alerts) over a throwaway store on disk with the demo room,
// and buttons that put the model into each pending state with FAKE raycast hits. The simulator
// cannot raycast, so without this the placement forms were never shown in any automated test,
// and a crash on Cancel and Save reached the iPad (2026-09-27).
//
// The fake hits are clearly fake and never reach a real project: the harness builds its own
// AppEnvironment over a new store in the temporary folder (audit TEST-2: on disk, so every save
// is encoded and read back as on an iPad, and a value the disk refuses fails here too).

import IndoorAirMapperCore
import SwiftUI
import UIKit
import simd

enum AnnotateFormHarness {
    static let launchArgument = "-annotateFormHarness"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

}

/// Fake raycasts for the harness: NOT measured positions. Points on a ceiling plane, in turn,
/// so any three in a row span a vent rectangle and any two differ for a measurement. The real
/// placement code (`AnnotateModel.place`) receives them exactly as it would a LiDAR hit.
@MainActor
final class HarnessOutlineFinder: VentOutlineFinding {
    /// Off: "not found" at once, so the vent form opens with the sizes (as most tests expect).
    var findsOutline = false
    /// Task 47: on, the app's own offered outline follows "not found" (the real `VentOutlineOffer`).
    var offersOutlineWhenNotFound = false
    weak var model: AnnotateModel?

    /// NOT a measurement: a 40 by 20 cm outline around the tap on the ceiling, seen from a camera
    /// 1.5 m below it and a little to the side, so the real overlay, drag, and size code runs.
    /// The same camera is set for an outline the app offers.
    func findOutline(around tap: RaycastHit, deadline: Date) async -> VentOutlineFindingResult? {
        guard findsOutline || offersOutlineWhenNotFound, let normal = tap.normal else { return nil }
        let bounds = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds }.first ?? CGRect(x: 0, y: 0, width: 820, height: 1180)
        let eye = tap.position + normal * 1.5 + SIMD3<Float>(0, 0, 0.4)
        let camera = ViewCamera.looking(from: eye, at: tap.position, verticalFOVRadians: 60 * .pi / 180, viewportSize: SIMD2(Float(bounds.width), Float(bounds.height)))
        model?.viewCamera = camera
        guard findsOutline else { return nil }
        let x = SIMD3<Float>(1, 0, 0), y = SIMD3<Float>(0, 0, 1)
        let c = tap.position
        let corners = [c - x * 0.2 - y * 0.1, c + x * 0.2 - y * 0.1, c + x * 0.2 + y * 0.1, c - x * 0.2 + y * 0.1]
        guard case .success(let outline) = VentOutlineMeasurement.measure(corners: corners, tap: c, cameraPosition: eye) else { return nil }
        return VentOutlineFindingResult(outline: outline, framesSearched: 1)
    }
}

@MainActor
final class HarnessRaycaster: Raycasting {
    private static let points: [SIMD3<Float>] = [
        SIMD3(1.0, 2.7, -1.5), SIMD3(0.7, 2.7, -1.7), SIMD3(1.3, 2.7, -1.7), SIMD3(1.0, 2.7, -1.3),
    ]
    private var next = 0
    private weak var frameSource: HarnessFrameSource?
    /// Makes the frame unverified while the next raycast runs, as if the iPad lost its position
    /// between aiming and storing.
    var losesFrameOnNextHit = false

    init(frameSource: HarnessFrameSource) {
        self.frameSource = frameSource
    }

    func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError> {
        raycastFromScreenCenter()
    }

    func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Result<RaycastHit, PlacementError> {
        raycastFromScreenCenter()
    }

    func raycastFromScreenCenter() -> Result<RaycastHit, PlacementError> {
        let point = Self.points[next % Self.points.count]
        next += 1
        if losesFrameOnNextHit {
            losesFrameOnNextHit = false
            frameSource?.state = .unverified
        }
        // Ceiling hit: the raycast result's local Y is the surface normal, pointing down into the room.
        var matrix = matrix_identity_float4x4
        matrix.columns.1 = SIMD4<Float>(0, -1, 0, 0)
        matrix.columns.2 = SIMD4<Float>(0, 0, -1, 0)
        matrix.columns.3 = SIMD4<Float>(point, 1)
        guard let transform = try? SpatialTransform(validating: matrix) else { return .failure(.invalidTransform) }
        return .success(RaycastHit(transform: transform, position: point, normal: SIMD3<Float>(0, -1, 0), trackingQuality: .normal))
    }
}

/// Shows the harness instead of `content` when `-annotateFormHarness` was passed.
struct AnnotateFormHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if AnnotateFormHarness.isRequested {
            AnnotateFormHarnessView()
        } else {
            content()
        }
    }
}

/// A frame source the harness controls. It holds the demo room and starts verified.
@MainActor
@Observable
final class HarnessFrameSource: AnnotateFrameSource {
    enum State: String { case verified, verifying, unverified, gaveUp }

    var state: State = .verified {
        didSet { observe() }
    }
    /// The harness's demo room, set before the model opens.
    var roomID: UUID? {
        didSet { observe() }
    }
    private(set) var prepareCalls = 0
    private(set) var frameGeneration = FrameGenerationState()

    private func observe() {
        frameGeneration.observe(roomID: roomID, scanGeneration: 1, isFrameVerified: state == .verified)
    }

    func holdsRoom(_ roomID: UUID) -> Bool { true }
    func isPlacementAllowed(for roomID: UUID) -> Bool { state == .verified }
    /// The harness has no camera; photos are made with `presentPhoto` and a fake image.
    func captureFrame(for roomID: UUID) -> AnnotateFrameCapture? { nil }
    func isFrameVerified(for roomID: UUID) -> Bool { state == .verified }
    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4? {
        state == .verified ? matrix_identity_float4x4 : nil
    }
    var frameMessage: String? {
        state == .verified ? nil : SessionManagerFrameSource.checkingMessage
    }
    var offersTryAgainForFrame: Bool { state == .unverified }
    var isVerifyingFrame: Bool { state == .verifying }
    var hasGivenUpOnFrame: Bool { state == .gaveUp }

    // Build 75: a check that keeps failing, on a map the harness says where it came from.
    var checksKeepFailing = false
    var mapOrigin: SavedMapOrigin = .theScan
    private(set) var lastPositionCheckOutcome: FrameVerificationOutcome?

    func savedMapOrigin(projectID: UUID, roomID: UUID) async -> SavedMapOrigin { mapOrigin }

    /// A tap of Try Again verifies the frame, as a successful attempt would.
    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String? {
        prepareCalls += 1
        if checksKeepFailing {
            state = .unverified
            lastPositionCheckOutcome = .failed
            return frameMessage
        }
        if state == .unverified { state = .verified }
        return frameMessage
    }

    // Task 53: the simulator has no ARKit that finds a room in a saved map, so the harness
    // plays the search: the seconds that passed and whether the room was found are set by
    // its buttons. NOT a measurement.
    /// Seconds since the session was started from the map, nil while it was not.
    var findingSeconds: TimeInterval?
    var roomFound = false
    private(set) var visitEnded = false

    func startComingBack(projectID: UUID, roomID: UUID) async -> Bool {
        findingSeconds = 0
        roomFound = false
        visitEnded = false
        // Nothing is known about the frame until the room is found.
        state = .unverified
        return true
    }

    func roomFindingReading(for roomID: UUID) -> RoomFindingReading? {
        findingSeconds.map { RoomFindingReading(secondsSinceStart: $0, isFound: roomFound) }
    }

    func endVisitBeforeTheRoomWasFound(roomID: UUID) {
        visitEnded = true
    }

    func cameBackFromTheSavedMap(for roomID: UUID) -> Bool {
        findingSeconds != nil
    }

    // Task 120: what the check asks for, the light, and Find the Room again, played by the harness. NOT measurements.
    var positionCheckRequest: WorldFrameTexts.Request?
    var lightLumens: Float?

    func findTheRoomAgain(projectID: UUID, roomID: UUID) async -> Bool {
        findingSeconds = 0
        roomFound = false
        state = .unverified
        return true
    }
}

private struct AnnotateFormHarnessView: View {
    @State private var environment = AppEnvironment(
        projectStore: ProjectStore(rootDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("AnnotateHarness-\(UUID().uuidString)", isDirectory: true)),
        featureFlags: .defaults,
        isLiDARSupported: false
    )
    @State private var frameSource = HarnessFrameSource()
    @State private var raycaster: HarnessRaycaster?
    @State private var model: AnnotateModel?
    @State private var events = HarnessEvents()
    @State private var overlay = HarnessOverlay()
    @State private var outlineFinder = HarnessOutlineFinder()

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let model {
                if events.isScreenOpen {
                    AnnotateScreen(
                        model: model,
                        session: environment.arSessionManager,
                        onClose: {
                            model.close()
                            events.items.append("done")
                            events.isScreenOpen = false
                        },
                        onOpenReview: { events.items.append("openReview") },
                        onScanAgain: { events.items.append("scanAgain") },
                        showsCamera: false
                    )
                } else {
                    // Closed and opened again, as the room screen does (task 38 keeps one camera view).
                    Button("Open Again") {
                        events.items.append("reopened")
                        events.isScreenOpen = true
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("harness.reopen")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HarnessControls(model: model, frameSource: frameSource, raycaster: raycaster)
            } else {
                ProgressView()
            }
        }
        .environment(environment)
        .task {
            guard model == nil, let bundle = try? await DemoClassroom.install(into: environment.projectStore) else { return }
            frameSource.roomID = bundle.room.id
            let fakeRaycaster = HarnessRaycaster(frameSource: frameSource)
            raycaster = fakeRaycaster
            seedCandidates(roomID: bundle.room.id)
            let created = AnnotateModel(projectID: bundle.project.id, roomID: bundle.room.id, environment: environment, frameSource: frameSource, raycaster: fakeRaycaster, outlineFinder: outlineFinder)
            created.canScanFromHere = true
            outlineFinder.model = created
            await created.prepare()
            model = created
            overlay.show(HarnessFrameControls(model: created, frameSource: frameSource, raycaster: fakeRaycaster, events: events, outlineFinder: outlineFinder, regions: overlay.regions))
        }
    }
}

extension AnnotateFormHarnessView {
    /// The package's demo candidates, moved 1.5 m so they are not hidden by the demo room's
    /// saved vents, with an "aligned" check, so confirming is decided by the frame alone.
    fileprivate func seedCandidates(roomID: UUID) {
        let candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates.map { candidate -> HVACCandidate in
            var moved = candidate
            moved.center = CodableVector3(x: candidate.center.x + 1.5, y: candidate.center.y, z: candidate.center.z)
            return moved
        }
        environment.hvacPipeline.memory[roomID] = HVACDetectionPipeline.RoomMemory(tracker: HVACCandidateTracker(), carried: candidates)
        HVACCandidateSeeder.alignmentDocuments[roomID] = ScanAlignmentDocument(
            roomID: roomID,
            checkedAt: Date(),
            result: ScanAlignmentResult(sampleCount: 20, agreeingCount: 18, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned)
        )
    }
}

private struct HarnessControls: View {
    let model: AnnotateModel
    let frameSource: HarnessFrameSource
    let raycaster: HarnessRaycaster?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Each form is reached through the real tools and Place, with a fake hit.
            button("harness.samplerForm", "Sampler Form") {
                model.choose(.sampler)
                // Task 147: the question's picked out answer, as a tap on it would.
                model.chooseSamplerType(model.preselectedSamplerType)
                model.place()
            }
            button("harness.hvacForm", "HVAC Form") {
                model.chooseHVACType(.supply)
                model.place()
            }
            button("harness.photoForm", "Photo Form") {
                // The pose and its token go through the same decisions as a real photo.
                // Design batch E: a real small picture, so the form can show the photo.
                model.presentPhoto(EncodedPhoto(data: HarnessControls.harnessPhoto(), fileExtension: "jpg"), pose: model.cameraPoseForPhoto(), token: frameSource.positionToken(for: model.roomID))
            }
            button("harness.editSampler", "Edit Sampler") {
                model.selectedID = model.annotations.samplers.first?.id
                model.beginEdit()
            }
            button("harness.editHVAC", "Edit HVAC") {
                model.selectedID = model.annotations.hvac.first?.id
                model.beginEdit()
            }
            button("harness.selectSampler", "Select Sampler") {
                model.select(annotationID: model.annotations.samplers.first?.id)
            }
            button("harness.hvacTypes", "HVAC Types") { model.isChoosingHVACType = true }
            button("harness.candidates", "Candidates") { model.choose(.hvacCandidates) }
            button("harness.saveSamplerNow", "Save Sampler") {
                model.choose(.sampler)
                model.chooseSamplerType(.apollo)
                model.place()
                model.pendingSampler?.values.samplerID = "A-01"
                model.pendingSampler?.values.samplerType = "Apollo"
                Task {
                    if await model.saveSampler() { model.sheet = nil }
                }
            }
            button("harness.alert", "Alert") { model.message = "Harness message" }
            // Review 1 of task 141, I0a: in this column, so the frame column keeps Verified inside its window.
            // Task 141: the camera's first accessibility action, run as VoiceOver runs it (UI tests can't pick a custom
            // action), and the names it offers now.
            button("harness.cameraAction", "Camera Action") {
                let size = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds.size }.first ?? CGSize(width: 820, height: 1180)
                if let first = model.cameraAccessibilityChoices.first { model.performCameraAccessibilityAction(first.action, viewportSize: size) }
            }
            Text(model.cameraAccessibilityChoices.map(\.name).joined(separator: "|").isEmpty ? "none" : model.cameraAccessibilityChoices.map(\.name).joined(separator: "|"))
                .font(.system(size: 4).monospaced())
                .accessibilityIdentifier("harness.cameraActions")
            // Task 137: the harness's camera is a black stand-in; these play the picture still black, then showing. Here,
            // not in the frame column, whose window has no room for more buttons.
            button("harness.cameraBlack", "Camera Black") { model.cameraPictureLoading.debugOpenedBlack() }
            button("harness.cameraShows", "Camera Shows") { model.cameraPictureLoading.readView(brightness: 0.45, cameraIsLive: true) }
        }
        .buttonStyle(.bordered)
        // Task 85: under the strip of frame buttons on an iPhone.
        .padding(.top, HarnessOverlay.isCompact ? 210 : 60)
        .padding(.leading, 12)
    }

    private func button(_ identifier: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).accessibilityIdentifier(identifier)
    }

    /// A plain picture of a wall with a vent on it, drawn here, as a JPEG.
    static func harnessPhoto() -> Data {
        let size = CGSize(width: 800, height: 600)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(white: 0.86, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.62, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 470, width: size.width, height: 130))
            UIColor(white: 0.97, alpha: 1).setFill()
            let vent = CGRect(x: 300, y: 120, width: 200, height: 120)
            context.fill(vent)
            UIColor(white: 0.55, alpha: 1).setFill()
            for row in 0..<6 { context.fill(CGRect(x: vent.minX + 14, y: vent.minY + 14 + CGFloat(row) * 16, width: vent.width - 28, height: 5)) }
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }
}

/// The frame switches and the readout, in a window of its own above every sheet, so a test can
/// lose the frame while a placement form is open and read what was stored behind it. Placed in
/// the strip right of the centered iPad form sheet and below the status panel, where it covers
/// nothing the tests tap.
private struct HarnessFrameControls: View {
    let model: AnnotateModel
    let frameSource: HarnessFrameSource
    let raycaster: HarnessRaycaster?
    let events: HarnessEvents
    let outlineFinder: HarnessOutlineFinder
    /// Task 85: where each button is, so the overlay window takes only the taps on a button.
    let regions: HarnessHitRegions
    /// "screen=N highlights=M" after "Camera Moves".
    @State private var redraws = "none"

    /// Task 85: on an iPhone the buttons stand in rows across the screen under the nav bar of a
    /// sheet, because a column at the right side sat over the trailing controls of the full-width
    /// sheets (Change, the size switch) and over the corners of a found outline, and swallowed
    /// their taps. The rows cannot be at the very top: taps there go to the status bar.
    private var compact: Bool { HarnessOverlay.isCompact }

    var body: some View {
        let layout = compact ? AnyLayout(HarnessFlowRows()) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        layout {
            button("harness.frameVerified", "Verified") { frameSource.state = .verified }
            button("harness.frameVerifying", "Verifying") { frameSource.state = .verifying }
            button("harness.frameUnverified", "Unverified") { frameSource.state = .unverified }
            button("harness.frameGaveUp", "Gave Up") { frameSource.state = .gaveUp }
            button("harness.losesFrameOnNextHit", "Lose Next") { raycaster?.losesFrameOnNextHit = true }
            button("harness.outlineFound", "Outline On") { outlineFinder.findsOutline = true }
            button("harness.outlineOffered", "Offer On") { outlineFinder.offersOutlineWhenNotFound = true }
            // A camera low in the room looking up at two of the seeded ceiling candidates.
            button("harness.closeScreen", "Close Screen") { events.isScreenOpen = false }
            button("harness.highlights", "Highlights") {
                let bounds = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds }.first ?? CGRect(x: 0, y: 0, width: 820, height: 1180)
                model.viewCamera = ViewCamera.looking(from: SIMD3(1, -1.5, 0.75), at: SIMD3(1, 3, 0.75), verticalFOVRadians: 100 * .pi / 180, viewportSize: SIMD2(Float(bounds.width), Float(bounds.height)))
            }
            // Task 53: the search for the room, played by the harness.
            button("harness.comeBack", "Come Back") { Task { await model.startComingBack() } }
            button("harness.findingPlus60", "+60 s") { frameSource.findingSeconds = (frameSource.findingSeconds ?? 0) + 60 }
            button("harness.roomFound", "Found") { frameSource.roomFound = true }
            // Task 120: what the check asks for, and a dim room.
            button("harness.askFloor", "Ask Floor") { frameSource.positionCheckRequest = .forTheFloor }
            button("harness.askWalls", "Ask Walls") { frameSource.positionCheckRequest = .toLookAround }
            button("harness.dimRoom", "Dim Room") { frameSource.lightLumens = 100 }
            // Build 75: the position check fails, on a map of the scan or one not marked.
            button("harness.checkFailsMapOfScan", "Fail Scan Map") { failCheck(on: .theScan) }
            button("harness.checkFailsMapNotKnown", "Fail Old Map") { failCheck(on: .notKnown) }
            // Review A, I1: one second of a camera that moves every frame, as a hand-held iPad
            // does; the readout then says how often the screen and the highlights were drawn.
            button("harness.cameraMoves", "Camera Moves") {
                Task { @MainActor in
                    let bounds = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds }.first ?? CGRect(x: 0, y: 0, width: 820, height: 1180)
                    AnnotateRedrawCount.startMeasuring()
                    for step in 0..<60 {
                        let eye = SIMD3<Float>(1 + Float(step) * 0.001, -1.5, 0.75)
                        let camera = ViewCamera.looking(from: eye, at: SIMD3(1, 3, 0.75), verticalFOVRadians: 100 * .pi / 180, viewportSize: SIMD2(Float(bounds.width), Float(bounds.height)))
                        if model.needsViewCamera { model.viewCamera = camera }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                    redraws = AnnotateRedrawCount.measuredSummary
                }
            }
            button("harness.losesFrameDuringConfirm", "Lose In Confirm") {
                model.debugHooks.duringCandidateConfirm = { [frameSource] in
                    frameSource.state = .unverified
                    await Task.yield()
                }
            }
            Text(readout)
                .font(.system(size: 4).monospaced())
                .accessibilityIdentifier("harness.readout")
            Text(redraws)
                .font(.system(size: 4).monospaced())
                .accessibilityIdentifier("harness.redraws")
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }

    private func failCheck(on origin: SavedMapOrigin) {
        frameSource.checksKeepFailing = true
        frameSource.mapOrigin = origin
        Task { await model.openPlacing() }
    }

    private var readout: String {
        let annotations = model.annotations
        return "samplers=\(annotations.samplers.count) hvac=\(annotations.hvac.count) referencePoints=\(annotations.referencePoints.count) "
            + "photos=\(annotations.photos.count) sheet=\(model.sheet?.rawValue ?? "none") mode=\(model.mode == .idle ? "idle" : "busy") "
            + "samplerIDs=\(annotations.samplers.map(\.samplerID).joined(separator: "|")) "
            + "notes=\(annotations.samplers.compactMap(\.notes).joined(separator: "|"))|\(annotations.hvac.compactMap(\.notes).joined(separator: "|")) "
            + "markersShown=\(model.showsMarkers) samplerTool=\(AnnotateToolbarPolicy.isEnabled(.sampler, state: model.toolbarState)) "
            + "measurements=\(annotations.measurements.count) hvacSized=\(annotations.hvac.filter { $0.widthMeters != nil }.count) "
            + "firstSamplerPosition=\(annotations.samplers.first.map { String(format: "%.2f,%.2f,%.2f", $0.transform.position.x, $0.transform.position.y, $0.transform.position.z) } ?? "none") "
            + "firstHVACX=\(annotations.hvac.first.map { String(format: "%.2f", $0.transform.position.x) } ?? "none") "
            + "storedPhotoPose=\(annotations.photos.last.map { $0.cameraTransform == nil ? "nil" : "stored" } ?? "none") "
            + "formRefusal=\(model.formRefusal == nil ? "none" : "shown") alert=\(model.message == nil ? "none" : "shown") "
            + "prepareCalls=\(frameSource.prepareCalls) closeActions=\(model.debugCloseActions?.joined(separator: "|") ?? "notClosed") "
            + "pendingNotes=\((model.pendingHVAC?.notes ?? "none").replacingOccurrences(of: " ", with: "_")) "
            + "marked=\(model.markedCandidateIDs.count) highlights=\(model.highlights.count) "
            + "lastHVACSize=\(annotations.hvac.last.flatMap { hvac in hvac.widthMeters.map { String(format: "%.0fx%.0f:%@", $0 * 100, (hvac.heightMeters ?? 0) * 100, hvac.sizeSource?.rawValue ?? "none") } } ?? "none") "
            + "photoPose=\(model.pendingPhoto.map { $0.cameraTransform == nil ? "nil" : "stored" } ?? "none") events=\(events.items.joined(separator: "|")) "
            + "finding=\(model.roomFinding?.phase.rawValue ?? "none") visitEnded=\(frameSource.visitEnded) "
            + "lightLine=\(model.showsLightSuggestion) "
            + "afterComingBack=\(annotations.samplers.last?.provenance.placedAfterRelocalization.map { "\($0)" } ?? "none") "
            + "selected=\(model.selectedID == nil ? "none" : "one")"
    }

    private func button(_ identifier: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .accessibilityIdentifier(identifier)
            .font(compact ? .system(size: 9) : .caption2)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { regions.rects[identifier] = $0 }
    }
}

/// Task 85: the frames of the harness buttons in the overlay window, for its hit test.
@MainActor
final class HarnessHitRegions {
    var rects: [String: CGRect] = [:]
}

/// Task 85: on an iPhone the overlay window lies over the rows of the full-width sheets, so it
/// takes only the taps that land on one of its buttons; every other touch falls through.
private final class HarnessPassThroughWindow: UIWindow {
    var regions: HarnessHitRegions?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let regions, !regions.rects.values.contains(where: { $0.insetBy(dx: -2, dy: -2).contains(point) }) { return nil }
        return super.hitTest(point, with: event)
    }
}

/// Task 85: the harness buttons in rows that wrap at the width, for the strip across an iPhone.
private struct HarnessFlowRows: Layout {
    var spacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// What Done and Open Review in 3D did, for the readout.
@MainActor
@Observable
final class HarnessEvents {
    var items: [String] = []
    var isScreenOpen = true
}

/// Holds the overlay window for the harness's lifetime.
@MainActor
final class HarnessOverlay {
    private var window: UIWindow?
    let regions = HarnessHitRegions()

    /// Task 85: an iPhone (one compact width; the iPad's narrowest window is wider).
    static var isCompact: Bool {
        let bounds = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds }.first
        return (bounds?.width ?? 1000) < 500
    }

    func show(_ root: some View) {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let bounds = scene.coordinateSpace.bounds
        let width: CGFloat = 112
        let overlay = HarnessPassThroughWindow(windowScene: scene)
        // Task 85: a strip across an iPhone under the nav bar of a sheet (see `HarnessFrameControls`),
        // taking only the taps on its buttons; the column at the right side on an iPad, as before.
        if Self.isCompact {
            overlay.frame = CGRect(x: 0, y: 120, width: bounds.width, height: 80)
            overlay.regions = regions
        } else {
            overlay.frame = CGRect(x: bounds.width - width - 4, y: 270, width: width, height: 520)
        }
        overlay.windowLevel = .alert + 1
        let host = UIHostingController(rootView: root)
        // The keyboard is no safe area here: it moved the buttons out of the window on an iPhone.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        overlay.rootViewController = host
        overlay.isHidden = false
        window = overlay
    }
}
#endif
