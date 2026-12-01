import CoreGraphics
import Foundation
import IndoorAirMapperCore
import Observation
import UIKit
import simd

/// State and actions of the live AR annotation screen (spec §19 to §25, §36, §39, §46).
///
/// Every position comes from `environment.raycaster` against the shared session, and every change
/// is saved at once through the room's `AnnotationEditor` (spec §94). Nothing is stored when a
/// raycast fails, and placing is checked again immediately before each save
/// (docs/AR-SESSION-RULES.md rule 4), because a form can stay open while tracking degrades.
@MainActor
@Observable
final class AnnotateModel {
    enum Mode: Equatable {
        case idle
        /// Task 147: Sampler asks which sampler first (`SamplerTypeQuestion`), then aims with that type's hint.
        case choosingSamplerType
        case placingSampler
        case placingHVAC(HVACType)
        /// The three-corner size step for the vent in `pendingHVAC` (spec §38).
        case measuringVentSize(VentCorners)
        case measuring
        case moving(UUID)
        /// One-tap size (task 37): looking for the vent's outline around the tap.
        case findingOutline
        /// The outline is shown on the camera picture, with its size and "Looks Right".
        case reviewingOutline
        /// Task 89: the CO2 page asked for the place of its sensor; one hit, handed back.
        case placingCO2Sensor
    }

    enum Sheet: String, Identifiable {
        case samplerForm, hvacForm, photoForm, editSampler, editHVAC, hvacCandidates, markedCandidate
        var id: String { rawValue }
    }

    /// The Edit sheet of a sampler or vent shows; it is drawn from `selected`.
    var editSheetIsOpen: Bool { sheet == .editSampler || sheet == .editHVAC }

    struct PendingSampler {
        var hit: RaycastHit
        var values = SamplerFormValues.newPlacement()
        /// Audit ANNO-5: the frame its position was taken in, kept with it, so a later measurement's aim can't stand in.
        var aimToken: FrameGenerationToken?
    }

    /// Corner A, corner B at the other end of the same edge, then any point C on the opposite
    /// edge. A rejected corner is cleared alone, so the others are kept.
    struct VentCorners: Equatable {
        var points: [SIMD3<Float>?] = [nil, nil, nil]

        var nextIndex: Int? { points.firstIndex { $0 == nil } }

        static let hints = ["Aim at one corner", "Aim at the next corner along the same edge", "Aim at any point on the opposite edge"]
        static let buttonTitles = ["Set Corner", "Set Next Corner", "Set Opposite Edge"]
    }

    struct PendingHVAC {
        /// Audit ANNO-5: the frame its center was taken in, kept with it.
        var aimToken: FrameGenerationToken?
        var type: HVACType
        var placement: ManualHVACPlacement
        var trackingQuality: TrackingQuality
        /// Set only by the three-corner step. Its pose then replaces `placement.transform`.
        private(set) var rectangle: VentRectangle?
        /// The outline taken with "Looks Right": measured by the app when it was found, set by
        /// the user when the app offered it (task 47) or when its corners were dragged.
        private(set) var outline: VentOutline?
        private(set) var outlineOrigin: VentOutlineOrigin = .found
        /// Design D: the size row. The measured size (outline or corners) is its value; "Change"
        /// unfolds the sliders and common sizes, which then set the size.
        var size: VentFormSize
        /// The outline could not be found, so the form says so above the sizes.
        var outlineNotFound = false
        /// The way the air blows, framed by the pose the vent will be saved with.
        var direction: VentDirectionForm
        var notes = ""
        /// Task 36: the candidate the app saw here, found after placing. Nil when it saw none near.
        var seen: HVACSeenCandidate?
        /// True once the user took that candidate's picture and size.
        private(set) var usesSeen = false
        /// Task 66: the type as one picture question, opened with the type chosen before aiming.
        /// An answer changes the type; it is stored with the vent only once the person chose one.
        var airChoice: VentAirChoice {
            didSet {
                type = airChoice.storedType(shape: .rectangle)
                answerWasChosen = true
            }
        }
        private(set) var answerWasChosen = false
        var airAnswerToSave: VentAirAnswer? { answerWasChosen ? airChoice.answer : nil }

        init(type: HVACType, placement: ManualHVACPlacement, trackingQuality: TrackingQuality) {
            self.type = type
            self.placement = placement
            self.trackingQuality = trackingQuality
            // Design A: the answer given in the menu before aiming is the person's answer.
            airChoice = VentAirChoice.chosenBeforeAiming(type)
            answerWasChosen = true
            direction = VentDirectionForm.newPlacement(transform: placement.transform, normal: placement.surfaceNormal)
            size = VentFormSize(transform: placement.transform)
        }

        var savedTransform: SpatialTransform { rectangle?.transform ?? outline?.transform ?? placement.transform }

        /// The outline turns the vent to its edges like the corner rectangle does.
        mutating func setOutline(_ outline: VentOutline?, origin: VentOutlineOrigin = .found) {
            self.outline = outline
            outlineOrigin = origin
            if outline != nil {
                rectangle = nil
                usesSeen = false
            }
            direction = direction.reframed(transform: savedTransform, normal: placement.surfaceNormal)
            refreshMeasuredSize()
        }

        /// Width, height, and where they came from, for the one save.
        var sizeToSave: VentSizeToSave { size.toSave }

        /// The size row shows what was measured last: the corners, else the outline.
        private mutating func refreshMeasuredSize() {
            if let rectangle {
                size.setMeasured(VentMeasuredSize(widthMeters: rectangle.widthMeters, heightMeters: rectangle.heightMeters, source: .measuredByApp))
            } else if let outline {
                size.setMeasured(VentMeasuredSize(widthMeters: outline.widthMeters, heightMeters: outline.heightMeters, source: outlineOrigin.sizeSource))
            } else if size.measured != nil {
                size.setMeasured(nil)
            }
        }

        /// A measured rectangle turns the vent to its edges, so the dial is turned with it and
        /// keeps the choice and side.
        mutating func setRectangle(_ rectangle: VentRectangle?) {
            self.rectangle = rectangle
            if rectangle != nil { outline = nil }
            // A size measured by hand replaces the app's.
            usesSeen = false
            direction = direction.reframed(transform: savedTransform, normal: placement.surfaceNormal)
            refreshMeasuredSize()
        }

        /// Task 36: the vent keeps its place and takes the size, turn, and picture of what the app saw.
        mutating func useSeen() {
            guard let seen, let rectangle = HVACSeenCandidateFinder.rectangle(
                of: seen.candidate, at: placement.transform.position, surfaceNormal: placement.surfaceNormal
            ) else { return }
            setRectangle(rectangle)
            usesSeen = true
        }
    }

    struct PendingPhoto {
        var photo: EncodedPhoto
        var cameraTransform: SpatialTransform?
        /// `positionToken` when the photo was taken. The pose is stored only if the frame stayed
        /// verified since then (`mayStore`).
        var token: FrameGenerationToken?
        var category: PhotoCategory = .roomOverview
        var note = ""
    }

    enum Selected {
        case sampler(SamplerAnnotation)
        case hvac(HVACAnnotation)
        case measurement(MeasurementAnnotation)
        case referencePoint(ReferencePointAnnotation)
    }


    let projectID: UUID
    let roomID: UUID
    /// Task 53: the screen was opened for a room whose session had ended, to find the room
    /// again with the map saved with its scan (AnnotateModel+ComeBack.swift).
    let comesBack: Bool
    /// The search for the room while the session was started from the map, nil otherwise.
    var roomFinding: RoomFinding?
    /// Task 110: lining the room up by two corners, nil while the person hasn't asked for it (AnnotateModel+Corners.swift).
    var cornerLineUp: CornerLineUpState?
    /// Task 120 (audit S10): the room's name, read once, so the search names the room it looks for.
    private(set) var roomName: String?
    /// Task 120 (audit S1): the position check's one steady line, nil for the source's own line.
    private(set) var steadyCheckLine: String?
    @ObservationIgnored private var checkLine = PositionCheckLine()
    /// Task 120 (audit S7): the calm suggestion to turn on more lights, once a visit, while the room is dim.
    private(set) var showsLightSuggestion = false
    @ObservationIgnored private var dimLight = DimLightWatch()
    @ObservationIgnored private var lastLoggedStatusLine: String?
    /// Review S1 of task 120: the search's seconds at the last look, kept out of the observed `roomFinding` so the
    /// screen redraws only when the search's phase changes.
    @ObservationIgnored var lastSearchSeconds: TimeInterval = 0
    /// Task 120 (audit m1): a line in the CO2 panel for a few seconds after Place Here found no table under the spot.
    private(set) var co2PanelNote: String?
    @ObservationIgnored private var co2PanelNoteTask: Task<Void, Never>?
    /// Task 120 (audit m6): Back to the Reading is the person's choice, so the sheet leaves its choice open.
    @ObservationIgnored var wentBackToTheReading: (() -> Void)?
    /// Internal, not private, for the extensions in AnnotateModel+*.swift.
    @ObservationIgnored let environment: AppEnvironment
    /// Internal, not private, for the extensions in AnnotateModel+Selection.swift.
    @ObservationIgnored let editor: AnnotationEditor
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var confirmationTask: Task<Void, Never>?
    /// "Saved: Apollo A-01" for about two seconds after a save, nil otherwise.
    private(set) var savedConfirmation: String?
    @ObservationIgnored private var hasPrepared = false
    /// `positionToken` taken when the user aimed for the pending placement (for a vent also its
    /// corners, for a measurement its first point). Checked again right before storing.
    /// Audit ANNO-5: the frame of the measurement's first point only; a sampler or vent keeps its own token.
    @ObservationIgnored private(set) var aimToken: FrameGenerationToken?
    /// A save refused while a placement form is open is shown INSIDE the form: an alert of this
    /// screen cannot appear while it presents the sheet. Cleared on the next aim or discard.
    var formRefusal: String?
    /// The form being aimed again after a refusal: the next hit replaces only the position, so
    /// "What you typed is kept" is true.
    @ObservationIgnored private var reaimingSheet: Sheet?
    #if DEBUG
    /// Set by the AR view so the device self test can check markers, projections, and taps
    /// through the real view.
    struct DebugHooks {
        /// World transform of each marker root by annotation id.
        var markerWorldTransforms: () -> [UUID: simd_float4x4] = { [:] }
        /// Screen point of a world position (`ARView.project`).
        var screenPoint: (SIMD3<Float>) -> CGPoint? = { _ in nil }
        /// Screen point of a normalized camera image point, through the frame's display transform.
        var screenPointForImagePoint: (CGPoint) -> CGPoint? = { _ in nil }
        /// The same handler the tap gesture calls.
        var tap: (CGPoint) -> Void = { _ in }
        /// Form harness: runs inside a candidate confirm, between its first check and the write.
        var duringCandidateConfirm: (@MainActor () async -> Void)?
    }
    @ObservationIgnored var debugHooks = DebugHooks()
    /// What `close()` did, for the harness readout.
    private(set) var debugCloseActions: [String]?
    #endif

    private(set) var annotations: RoomAnnotations
    /// Bumped after every change the AR view must redraw markers for.
    private(set) var markerRevision = 0

    /// Reads what the editor saved and redraws the markers (after a save made elsewhere, such as
    /// a confirmed candidate).
    func refreshFromEditor() async {
        annotations = await editor.current
        markerRevision += 1
    }
    private(set) var isPreparing = true
    private(set) var isSaving = false
    /// `isPlacementAllowed` reads the newest frame and is not observable, so it is sampled here.
    private(set) var isPlacementAllowedNow = false
    /// Set while placing is locked by the alignment check and the user may record a choice to
    /// continue, as on the scan completion screen.
    private(set) var continuableVerdict: ScanAlignmentVerdict?

    var mode: Mode = .idle
    var sheet: Sheet?
    /// The screen's message with its title, chosen where it is set (review of task 95, Low 4).
    var alert: AnnotateAlert?
    /// The message's text. Setting a text shows it under "Not Placed"; a message with another title sets `alert`.
    var message: String? {
        get { alert?.text }
        set { alert = newValue.map(AnnotateAlert.notPlaced) }
    }
    var selectedID: UUID?
    var isChoosingHVACType = false
    /// Task 147: the answer to "Which sampler is it?" this visit, only picked out the next time the question shows.
    private(set) var samplerTypeAnswer: SamplerTypeChoice?
    /// The type being aimed at: its hint shows, and the form after the aim starts on it.
    private(set) var aimingSamplerType: SamplerTypeChoice = .aerosolSense
    @ObservationIgnored private var startsManualHVACAfterSheet = false
    var measurement = MeasurementSession()
    var pendingSampler: PendingSampler?
    var pendingHVAC: PendingHVAC?
    var pendingPhoto: PendingPhoto?
    /// Set by the AR view. The captured image is always in sensor landscape orientation.
    var interfaceOrientation: UIInterfaceOrientation = .landscapeRight
    /// Task 137: set by the AR view, read by the spinner while the camera picture is still black.
    @ObservationIgnored let cameraPictureLoading = CameraPictureLoadingSign()

    /// The room's coordinate frame as the session reports it. Injected so the form harness can
    /// drive every frame state; the app uses `SessionManagerFrameSource`.
    @ObservationIgnored let frameSource: any AnnotateFrameSource
    /// One-tap size (task 37): the outline being shown, and the camera it is drawn with.
    var reviewedOutline: VentOutline?
    /// Where the outline shown came from. The one of the candidate the app saw there (task 36)
    /// is `.seen` as it was measured, and a dragged corner makes it the user's found outline. An
    /// outline the app offered (task 47) stays offered however its corners are pulled.
    var reviewedOutlineOrigin: VentOutlineOrigin = .found
    @ObservationIgnored var outlineTap: SIMD3<Float>?
    @ObservationIgnored var outlineSearch: Task<Void, Never>?
    /// Frames the last search looked at, for the device self test.
    @ObservationIgnored var lastOutlineSearchFrames: Int?
    @ObservationIgnored let outlineFinder: any VentOutlineFinding
    /// The camera of the view on screen: set by the AR view while outlines are shown.
    var viewCamera: ViewCamera?
    /// Candidates tapped in the camera picture (task 37).
    var markedCandidateIDs: [UUID] = []
    /// The marked candidate whose confirm sheet is open.
    var markedRow: HVACCandidateRow?
    /// Task 66: the floor of the room model, for the likely answer of a vent placed by hand.
    var roomFloorY: Float?
    /// Task 104: the room model, read once per visit (task 133: moved into the scan's frame). The camera turns every vent
    /// with it as Review in 3D does, and
    /// draws it at its saved place (`VentSurfaceSnap.cameraTransform`, review S7), while Review in 3D lays it on the
    /// model's surface (`drawnTransform`).
    @ObservationIgnored private(set) var roomGeometry: RoomGeometry?
    /// Task 66: the candidates tapped as vents during the scan and not saved yet.
    var scanMarkIDs: [UUID] = []
    /// Task 66: the group of the marked ones opens by itself once per visit.
    var didOpenMarkedGroup = false
    @ObservationIgnored var candidateReview: HVACCandidateReviewModel?
    /// Every position comes from here. Injected so the form harness can hand fake hits to the
    /// real placement code; the app uses `environment.raycaster`.
    @ObservationIgnored private let raycaster: any Raycasting
    /// Sampled from `frameSource`, which reads the newest frame and is not observable.
    private(set) var frameVerifiedNow = false
    /// Build 75: sequences of position checks that failed on this visit, and the map they ran on.
    private(set) var failedCheckSequences = 0
    private(set) var savedMapOrigin: SavedMapOrigin = .noMap
    /// Build 78: a sensor's place counts for the offer to scan, as it does in the scan flow.
    private var co2SessionsOfTheRoom: [CO2Session] = []
    /// A scan flow opens behind this screen when it closes for a new scan.
    var canScanFromHere = false
    /// Task 111: opened from the Room Scanned screen to place the CO2 sensor, which shows again when this closes, in the
    /// same session of the scan. The vent search of that screen goes on (`AnnotateCloseRule`).
    @ObservationIgnored var returnsToTheScan = false
    /// Harness readout: whether the AR view would draw markers now.
    var showsMarkers: Bool { framePresentation.showsMarkers }
    @ObservationIgnored private var lastFramePresentation: AnnotateFramePresentation?
    /// Task 89: set by the CO2 page. The position of the sensor in the room's scan goes here, once.
    @ObservationIgnored var placesCO2Sensor: ((CodableVector3) -> Void)?
    /// Task 89: the sensor was placed or the person cancelled: the screen closes.
    private(set) var co2SensorPlacementEnded = false
    /// Build 75: placing the sensor can't happen on this visit: the CO2 sheet hears it, then the
    /// screen closes. The position check isn't changed by this and no position comes back.
    @ObservationIgnored var cannotPlaceCO2Sensor: (() -> Void)?
    /// Build 78: the line while the middle of the screen has no surface the iPad can measure.
    private(set) var aimLine: String?
    /// Task b89: what the sensor should keep away from, and (task b91) its good spots on furniture tops, made once
    /// per placing visit from the room's scan and vents. Nil outside the placing of the CO2 sensor.
    private(set) var sensorZones: MonitorPlacementZones?
    /// Task 108: the zones as the scan found them, the green on the scan's furniture boxes. `sensorZones` is these with
    /// the green moved onto the real tops the iPad measures (`MonitorSpotLiveTops`), and without the green whose real
    /// top isn't found yet or is too low or too high for a sensor.
    @ObservationIgnored private var plannedSensorZones: MonitorPlacementZones?
    @ObservationIgnored private var liveTops: MonitorSpotLiveTops?
    /// Review S3 of task 108: what the live readings were taken in. When it changes, or the position is checked and
    /// passes again, the readings start again.
    @ObservationIgnored private var liveTopsFrame: MonitorSpotLiveTops.Frame?
    #if DEBUG
    /// The iPad drive's made-up desk has no real top to measure: its green is drawn on the scan's box.
    @ObservationIgnored var debugGreenOnTheScanTops = false
    #endif
    /// Task b89: the aim marker's verdict on the point in the middle of the screen, from the same check that runs
    /// after the reading. Nil while there's no point to judge (the marker is the plain cross then).
    private(set) var sensorAim: MonitorAim?
    /// Fix round 1: a changed line is spoken to VoiceOver, at most once a second, the newest one last.
    @ObservationIgnored private var spokenLinePacing = SpokenLinePacing()
    /// Review 1 of task 141, I3: every line this screen speaks keeps one gap (`SpokenLineClock`).
    @ObservationIgnored let spokenLines = SpokenLineClock()
    /// Fix round 1 of task b91: the spots being worked out, cancelled when the screen closes.
    @ObservationIgnored private var sensorZonesTask: Task<Void, Never>?
    @ObservationIgnored private var spokenLineTask: Task<Void, Never>?
    @ObservationIgnored private var aimWatch = AimWatch()
    /// Task 104: the aim marker's line changes only after the aim held its new state for about half a second.
    @ObservationIgnored private var aimSteadiness = SteadyShown<MonitorAim>.aimMarker()
    /// Task 104, the guide's first version (co2-placement-ar-design.md): made once the spots are worked out, fed by
    /// the AR view, nil outside the placing of the CO2 sensor.
    private(set) var co2Guide: CO2GuideModel?
    /// Task 104: the aim's verdict before it is steadied, for the guide's own half-second rest (`CO2GuidePhase`).
    @ObservationIgnored private var rawSensorAim: MonitorAim?
    /// Task 135, fix round 2 (F4): the spots as the live tops draw them, and the patches left undrawn for a refused spot.
    @ObservationIgnored private var shownSensorSpots: MonitorPlacementSpots?
    @ObservationIgnored private var hiddenSensorPatches: Set<Int> = []
    @ObservationIgnored private var refusedGreenHold = RefusedGreenHold()
    /// Review m9 of task 104: the top of the CO2 sensor's hint panel in the window's points, measured by the panel, so
    /// the guide's edge arrow stays above it at any text size.
    @ObservationIgnored var co2PanelTopPoints: Float?
    /// Task 131: the test walk of a dev copy (`AnnotateModel+TestWalk.swift`): what the screen shows, changed only when
    /// a step, a corner or an answer changes; the full state with every look; and the top of its card, so the guide's
    /// edge arrow stays above it too. Nil with the switch off.
    var testWalk: TestWalk?
    @ObservationIgnored var testWalkState: TestWalk?
    @ObservationIgnored var testWalkCardTopPoints: Float?
    /// Task 104: Place Here was tapped; the white ghost shows for half a second before the screen closes.
    @ObservationIgnored private var co2PlacedTask: Task<Void, Never>?
    /// Build 78: the position check that starts without a tap (`PositionCheckAuto`).
    @ObservationIgnored private var automaticCheck: Task<Void, Never>?
    @ObservationIgnored private var lastCheckEndedAt: TimeInterval?
    /// Checks that started by themselves since the last tap or the last confirmed frame.
    @ObservationIgnored private var automaticChecksInARow = 0
    /// One `openPlacing` at a time: the search for the room, a tap and the automatic check all call it.
    @ObservationIgnored private var isOpeningPlacing = false
    /// Review of task 110, should-fix 1: Find the Room reads the saved map before the session starts from it. No check
    /// starts by itself meanwhile, so none can put a frame back that the new run is about to replace.
    @ObservationIgnored var isStartingTheSearchAgain = false

    init(projectID: UUID, roomID: UUID, environment: AppEnvironment, frameSource: (any AnnotateFrameSource)? = nil, raycaster: (any Raycasting)? = nil, outlineFinder: (any VentOutlineFinding)? = nil, comesBack: Bool = false) {
        self.projectID = projectID
        self.roomID = roomID
        self.comesBack = comesBack
        self.environment = environment
        self.frameSource = frameSource ?? SessionManagerFrameSource(environment: environment)
        self.raycaster = raycaster ?? environment.raycaster
        let source = self.frameSource
        self.outlineFinder = outlineFinder ?? VisionVentOutlineFinder(frameSource: source, raycaster: raycaster ?? environment.raycaster, roomID: roomID)
        editor = AnnotationEditor(store: environment.projectStore, projectID: projectID, roomID: roomID)
        annotations = RoomAnnotations(roomID: roomID)
    }

    /// The ONE read of whether the session holds the verified frame of this room. Everything
    /// that draws markers, places, or stores a camera pose goes through it.
    private var isFrameVerified: Bool {
        frameSource.isFrameVerified(for: roomID)
    }

    var frameState: AnnotateFrameState {
        AnnotateFrameState(
            isFrameVerified: frameVerifiedNow,
            isVerifyingFrame: frameSource.isVerifyingFrame,
            offersTryAgain: frameSource.offersTryAgainForFrame,
            hasGivenUp: frameSource.hasGivenUpOnFrame
        )
    }

    var framePresentation: AnnotateFramePresentation { AnnotateFramePresentation(frameState) }

    var sessionManager: ARSessionManager { environment.arSessionManager }
    /// Task 33: keeps a vent placed by hand as an answer the detection learns from.
    var answerRecorder: HVACAnswerRecorder { HVACAnswerRecorder(environment: environment) }

    /// The session holds the coordinate frame of this room. Without it nothing can be placed in AR.
    var isRoomActive: Bool { frameSource.holdsRoom(roomID) }

    var toolbarState: AnnotateToolbarState {
        AnnotateToolbarState(
            isRoomActive: isRoomActive,
            isPlacementAllowed: isPlacementAllowedNow,
            hasCameraFrame: sessionManager.trackingQuality != .unknown,
            isBusy: isPreparing || isSaving || sheet != nil,
            automaticHVACDetectionEnabled: environment.featureFlags.automaticHVACDetection,
            isFrameVerified: frameVerifiedNow
        )
    }

    var canPlace: Bool { AnnotateToolbarPolicy.canPlace(state: toolbarState) }

    /// Why placing is not possible or limited now, with the session manager's texts: the lock or the lost frame, or
    /// the spec §137 text when tracking is reduced. Task 120 (audit S2): one line at a time (`AnnotateStatusLine`);
    /// during the position check the steady line (S1); after a come back that gave up, the line names Find the Room
    /// Again (m7).
    var placementStatusMessage: String? {
        if let line = roomFindingLine { return line }
        var frameLine: String?
        if !frameVerifiedNow, let frame = frameSource.frameMessage {
            if let steadyCheckLine {
                frameLine = steadyCheckLine
            } else if frameSource.isVerifyingFrame, !isFindingRoom {
                frameLine = PositionCheckLine.sourceLine(frame)
            } else {
                frameLine = ComeBackGivenUp.line(for: frame, offersFindTheRoomAgain: offersFindTheRoomAgain, scanButtonTitle: savedMapOffer?.buttonTitle)
            }
        }
        return AnnotateStatusLine.line(frameLine: frameLine, blockLine: sessionManager.placementBlockMessage, trackingLine: sessionManager.trackingMessage)
    }

    /// Review m4 of task 120: the one line the top of the screen shows now, for the recorder.
    var screenStatusLine: String? {
        if showsCornerBanner, let corners = cornerLineUp {
            return corners.phase.line(placingCO2Sensor: mode == .placingCO2Sensor)
        }
        if isFindingRoom { return findingLine }
        return placementStatusMessage
    }

    /// Task 120 (audit m7): a visit that came back with the saved map and gave up offers the restart as a button.
    var offersFindTheRoomAgain: Bool {
        ComeBackGivenUp.offersFindTheRoomAgain(
            hasGivenUp: frameSource.hasGivenUpOnFrame, cameBackFromTheSavedMap: frameSource.cameBackFromTheSavedMap(for: roomID),
            isPlacingCO2Sensor: mode == .placingCO2Sensor
        )
    }

    /// "Find the Room Again" after three failed checks: the visit starts from the saved map once more.
    func findTheRoomAfterGivingUp() async {
        guard offersFindTheRoomAgain else { return }
        logFrame("come back: the person tapped Find the Room Again after the checks gave up")
        automaticChecksInARow = 0
        await findTheRoomAgain()
    }

    /// Task 120 (audit m3): while the CO2 sensor's panel shows, Done and the counts stay away (Cancel is there).
    var showsDoneAndCounts: Bool {
        AnnotateToolbarPolicy.showsDoneAndCounts(isPlacingCO2Sensor: mode == .placingCO2Sensor, panelShows: !isFindingRoom)
    }

    /// Build 75: the line and the button that say what fixes a room whose check keeps failing.
    var savedMapOffer: SavedMapOffer? {
        SavedMapAdvice.offer(
            origin: savedMapOrigin, failedSequences: failedCheckSequences,
            isFrameVerified: frameVerifiedNow, isConfirming: isPreparing || frameSource.isVerifyingFrame,
            canScanFromHere: canScanFromHere && placesCO2Sensor == nil,
            canRescanInPlace: ScanRules.canRescanInPlace(annotations: annotations, co2Sessions: co2SessionsOfTheRoom)
        )
    }

    var offersRetryWorldFrame: Bool {
        framePresentation.showsTryAgain && !isPreparing && !positionCheckStartsByItselfSoon
    }

    /// The pause between two checks that start by themselves: Try Again would only blink.
    private var positionCheckStartsByItselfSoon: Bool {
        PositionCheckAuto.startsByItselfSoon(
            waitsForCheck: frameSource.waitsForPositionCheck(for: roomID), trackingIsNormal: frameSource.isTrackingNormal,
            lastOutcome: frameSource.lastPositionCheckOutcome, automaticChecksInARow: automaticChecksInARow,
            failedAttempts: frameSource.failedPositionChecks
        )
    }

    // MARK: - Lifecycle

    /// Loads the annotations, continues the annotation configuration if the camera is off, waits
    /// for the frame of the scan, and lets the alignment gate decide (rules 2 and 5).
    func prepare() async {
        guard !hasPrepared else { return }
        hasPrepared = true
        defer { isPreparing = false }
        do {
            annotations = try await editor.load()
            roomName = try? await environment.projectStore.loadRoom(projectID: projectID, roomID: roomID).name
            // Task 133: the room model moved into the scan's frame, where the camera and every stored position are
            // (`CameraRoomModel`). The green, the guide, the live tops and the vent plates all take it from here.
            let geometry = try? await environment.projectStore.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
            // Task 104: the markers are drawn with the room model, as Review in 3D draws them, so read it first.
            roomGeometry = geometry
            markerRevision += 1
            roomFloorY = geometry?.spatialContext.floorY
            if mode == .placingCO2Sensor {
                startMakingSensorZones(geometry: geometry)
                startTheTestWalkIfOn()
            }
            await refreshScanMarks()
        } catch {
            alert = .couldNotRead(AppWords.placedNotReadable(error.localizedDescription))
        }
        AppLog.record("annotate", "prepare roomActive=\(isRoomActive) comesBack=\(comesBack) \(sessionManager.sessionDescription)")
        startRefreshing()
        if comesBack, !isRoomActive {
            await startComingBack()
            return
        }
        guard isRoomActive else { return }
        await markPlacementsOfThisVisit()
        resumeCandidateDetection()
        await openPlacing()
    }

    /// The one call that opens placing (rule 5). It makes one attempt to verify the frame when it
    /// is not verified, runs the alignment gate, and returns the text to show.
    /// Internal for AnnotateModel+ComeBack.swift.
    func openPlacing() async {
        guard !isOpeningPlacing else {
            logFrame("openPlacing already runs")
            return
        }
        isOpeningPlacing = true
        defer { isOpeningPlacing = false }
        let text = await frameSource.prepareForPlacing(projectID: projectID, roomID: roomID)
        logFrame("prepareForPlacing returned \(text == nil ? "ready" : "not ready")")
        lastCheckEndedAt = ProcessInfo.processInfo.systemUptime
        continuableVerdict = await continuableDocument()?.result.verdict
        refreshPlacementAllowed()
        AppLog.record("annotate", "prepared placementAllowed=\(sessionManager.isPlacementAllowed) \(sessionManager.sessionDescription)")
        await noteCheckSequence()
    }

    /// Counts a sequence of checks that really failed. The offer goes into the recording too.
    private func noteCheckSequence() async {
        guard SavedMapAdvice.sequenceFailed(lastOutcome: frameSource.lastPositionCheckOutcome, isFrameVerified: isFrameVerified) else { return }
        savedMapOrigin = await frameSource.savedMapOrigin(projectID: projectID, roomID: roomID)
        co2SessionsOfTheRoom = await frameSource.co2Sessions(projectID: projectID, roomID: roomID)
        failedCheckSequences += 1
        logFrame("position check sequence failed count=\(failedCheckSequences) map=\(savedMapOrigin.rawValue) offersScan=\(savedMapOffer != nil)")
    }

    /// Log line for every change of the frame state, also in the flight recorder.
    func logFrame(_ text: String) {
        AppLog.ar.info("annotate: \(text, privacy: .public)")
        AppLog.record("annotate", "\(text) \(sessionManager.sessionDescription)")
    }

    /// Continues automatic HVAC detection for this room without dropping its candidates.
    /// `start` would mean a new scan and clear them.
    func resumeCandidateDetection() {
        guard environment.featureFlags.automaticHVACDetection, isRoomActive else { return }
        environment.hvacPipeline.resume(projectID: projectID, roomID: roomID)
    }

    /// Done. Everything is already saved. The screen (`AnnotateView.close`) then reports
    /// `.annotationClosed`, and the session of the room ends with the camera screen (task 73,
    /// `SessionLifetimeRules`); the next opening comes back with the saved map. This model only
    /// stops what it started (`AnnotateCloseRule`).
    func close() {
        AppLog.record("annotate", "close \(sessionManager.sessionDescription)")
        refreshTask?.cancel()
        refreshTask = nil
        spokenLineTask?.cancel()
        spokenLineTask = nil
        sensorZonesTask?.cancel()
        sensorZonesTask = nil
        // Task 127 (A2, 4f): the visit's summary lines, before the room's session ends.
        // Task 131, review 1: the visit line says `testWalk=on` when the walk was on.
        co2Guide?.recordTheVisit(frameSource.comeBackMeasures, build: AppRecorder.buildNumber, copy: AppRecorder.copy, testWalk: testWalkState != nil)
        // Task 131: the test walk's line, with the visit line's build and copy.
        recordTheTestWalk(build: AppRecorder.buildNumber, copy: AppRecorder.copy)
        co2Guide?.cancel()
        liveTops = nil
        automaticCheck?.cancel()
        automaticCheck = nil
        confirmationTask?.cancel()
        co2PanelNoteTask?.cancel()
        endVisitIfTheRoomWasNotFound()
        // Done during the outline search: the search stops with the screen (review A, M3).
        cancelOutline()
        let actions = AnnotateCloseRule.actions(isRoomActive: isRoomActive, returnsToTheScan: returnsToTheScan)
        for action in actions {
            switch action {
            case .stopCandidateDetection: environment.hvacPipeline.stop()
            }
        }
        #if DEBUG
        debugCloseActions = actions.map(\.rawValue)
        #endif
    }

    /// "Try Again" after the frame of the scan was lost: a new attempt to put it back, then the
    /// alignment gate again (rules 2 and 5).
    func retryWorldFrame() async {
        guard offersRetryWorldFrame else { return }
        automaticChecksInARow = 0
        isPreparing = true
        defer { isPreparing = false }
        await openPlacing()
    }

    /// Records "Continue Anyway" or "Continue" for a scan that did not pass or could not run the
    /// alignment check, exactly as the scan completion screen does.
    func continueDespiteAlignment() async {
        guard let document = await continuableDocument() else { return }
        _ = await gate.recordChoice(for: document, projectID: projectID)
        continuableVerdict = await continuableDocument()?.result.verdict
        refreshPlacementAllowed()
    }

    /// The same button titles as the scan completion screen.
    var continueChoiceTitle: String? {
        switch continuableVerdict {
        case .suspect: return "Continue Anyway"
        case .insufficientData: return "Continue"
        case .aligned, nil: return nil
        }
    }

    private var gate: ScanAlignmentGate {
        ScanAlignmentGate(store: environment.projectStore, sessionManager: sessionManager, sampler: RaycastService(sessionManager: sessionManager))
    }

    private func continuableDocument() async -> ScanAlignmentDocument? {
        guard let document = await gate.storedDocument(projectID: projectID, roomID: roomID), !document.allowsPlacement else { return nil }
        switch document.result.verdict {
        case .suspect, .insufficientData: return document
        case .aligned: return nil
        }
    }

    private func startRefreshing() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                // Audit ANNO-9: ends with the model, also when the screen closed without `close()`.
                guard let self else { return }
                self.refreshPlacementAllowed()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Samples what is not observable. When the frame becomes verified again the markers are
    /// rebuilt without any action by the user.
    private func refreshPlacementAllowed() {
        watchRoomFinding()
        watchTheCheckLineAndTheLight()
        endCO2PlacementIfItCannotHappen()
        let verified = isFrameVerified
        startTheLiveTopsAgainIfThePositionChanged(verifiedAgain: verified && !frameVerifiedNow)
        if frameVerifiedNow != verified {
            frameVerifiedNow = verified
            if verified {
                markerRevision += 1
                automaticChecksInARow = 0
                // Task 118 (the flow audit's M2): what is placed from now on says how the frame was lined up.
                let record = sessionManager.frameAlignment
                Task { [editor] in await editor.setFrameAlignment(record) }
            } else if !AnnotateSelectionRule.keepsSelection(isFrameVerified: false, editSheetIsOpen: editSheetIsOpen) {
                // A marker the user can no longer see must not stay selected for Rotate or Delete. Audit H9: the one
                // whose Edit sheet is open stays, or the sheet goes blank and loses what was typed.
                selectedID = nil
            }
        }
        let placementAllowed = verified && frameSource.isPlacementAllowed(for: roomID)
        if isPlacementAllowedNow != placementAllowed { isPlacementAllowedNow = placementAllowed }
        let presentation = framePresentation
        if presentation != lastFramePresentation {
            lastFramePresentation = presentation
            logFrame("frame verified=\(verified) markers=\(presentation.showsMarkers) progress=\(presentation.showsProgress) tryAgain=\(presentation.showsTryAgain) review=\(presentation.showsOpenReview)")
        }
        startPositionCheckIfOneWaits()
        watchTheAim()
        judgeTheSensorAim()
    }

    /// Task 120 (audit S1, S7): the check's one steady line, and the suggestion in a dim room while the room is searched
    /// for or the position is checked. The recorder hears each change.
    private func watchTheCheckLineAndTheLight() {
        let now = ProcessInfo.processInfo.systemUptime
        let isChecking = !isFindingRoom && frameSource.isVerifyingFrame
        let line = checkLine.observe(isChecking: isChecking, request: frameSource.positionCheckRequest,
                                     askNumber: frameSource.positionCheckAskNumber, at: now)
        if steadyCheckLine != line {
            steadyCheckLine = line
            logFrame("position check line on screen: \(line ?? "the usual one")")
        }
        // Audit m14: the recorder hears the one line the banner really shows, not every line the session has. Review m4:
        // the corner banner's line while it shows, and the search's own wording (the CO2 sensor's in CO2 mode).
        let status = screenStatusLine
        if status != lastLoggedStatusLine {
            lastLoggedStatusLine = status
            logFrame("status line on screen: \(status ?? "none")")
        }
        let lumens = frameSource.lightLumens
        // Review S2: the allowance of the visit counts only once a banner showed it.
        let light = dimLight.observe(lumens: lumens, isWaiting: isFindingRoom || frameSource.isVerifyingFrame,
                                     isOnScreen: isFindingRoom || status != nil, at: now)
        if showsLightSuggestion != light {
            showsLightSuggestion = light
            logFrame("dim room suggestion \(light ? "shown" : "gone") light=\(lumens.map { String(format: "%.0f", $0) } ?? "none")")
        }
    }

    /// Task b89: the aimed point is only looked at, as `watchTheAim` does; a position comes from `place()`.
    private func judgeTheSensorAim() {
        var aim: MonitorAim?
        if mode == .placingCO2Sensor, let sensorZones, canPlace {
            var point = raycaster.aimedPoint()
            #if DEBUG
            if let debugAimPoint { point = debugAimPoint }
            #endif
            // Review S5 of task 108: over a top drawn on its box (its real surface not found), the aim on the real
            // surface is judged on the green under it.
            if let aimed = point, let onTheBox = liveTops?.onItsBox(aimed) { point = onTheBox }
            // Task 135, fix round 1 (m6): no "Good spot" over the green of a spot the guide refuses.
            aim = sensorZones.aim(at: point, refusedPatches: co2Guide?.refusedPatches ?? [])
        }
        rawSensorAim = aim
        // Task 104, the guide: far away the person follows the arrows, so nothing under the camera is judged.
        if let co2Guide, !co2Guide.judgesTheAim { aim = nil }
        // Task 104: a new line shows once the aim has stayed in it for half a second (`SteadyShown`).
        aim = aimSteadiness.observe(aim, at: ProcessInfo.processInfo.systemUptime)
        guard !(aim?.showsTheSame(as: sensorAim) ?? (sensorAim == nil)) else { return }
        if aim?.line != sensorAim?.line {
            let facts = aim.map { aim in "line=\"" + aim.line + "\" nearZone=\(aim.nearestZoneID != nil)" } ?? "none"
            AppLog.record("sensor", "co2 sensor aim " + facts)
            speakTheSensorLine(aim?.line)
        }
        sensorAim = aim
    }

    /// Task 104, the guide's first version: called by the AR view at most 15 times a second while the sensor is placed
    /// and the iPad's place is confirmed. `camera` is in the scan's numbers. Only looks: the raycasts here are the
    /// Place button's (`Raycasting`), and nothing they find is stored.
    func updateCO2Guide(camera: ViewCamera, now: TimeInterval, reduceMotion: Bool,
                        imagePoint: (SIMD3<Float>) -> CGPoint? = { _ in nil }) {
        guard mode == .placingCO2Sensor, let co2Guide, canPlace else { return }
        var aimedHit: RaycastHit?
        // Task 108: the aim's hit is a reading of the live tops too, while one is still looked for. Second review
        // S-new-2: only while a top in view is, so a top never on the screen doesn't keep the raycasts running.
        let cameraPosition = SIMD3<Float>(camera.cameraToWorld.columns.3.x, camera.cameraToWorld.columns.3.y, camera.cameraToWorld.columns.3.z)
        let looksForTops = liveTops.map { !$0.isSettled(from: cameraPosition, inView: { imagePoint($0) != nil }) } ?? false
        if co2Guide.judgesTheAim || looksForTops, case .success(let hit) = raycaster.raycastFromScreenCenter() { aimedHit = hit }
        // Review S1: the guide's own reading straight down under its spot is one more look for the live tops; the
        // ring, the pin and the see-through sensor stand on the green's agreed height, never on that one reading.
        var underTheSpot: RaycastHit?
        if let origin = co2Guide.wantsLiveTop(now: now), case .success(let hit) = raycaster.raycast(origin: origin, direction: SIMD3(0, -1, 0)) {
            co2Guide.liveTop(hit)
            underTheSpot = hit
        }
        lookForTheLiveTops(aimedHit: aimedHit, underTheSpot: underTheSpot, now: now, camera: cameraPosition, imagePoint: imagePoint)
        if !co2Guide.judgesTheAim { aimedHit = nil }
        // Review M1: the floor under the iPad, so the chevrons lie on the real floor, not the room model's.
        if let origin = co2Guide.wantsLiveFloor(now: now), case .success(let hit) = raycaster.raycast(origin: origin, direction: SIMD3(0, -1, 0)) {
            co2Guide.liveFloor(hit)
        }
        co2Guide.panelTopPoints = [co2PanelTopPoints, testWalkCardTopPoints].compactMap { $0 }.min()
        co2Guide.update(camera: camera, aim: rawSensorAim, aimedHit: aimedHit, now: now, reduceMotion: reduceMotion)
        drawTheRefusedSpotsAway()
        measureTheCO2Visit(co2Guide, camera: camera, now: now)
        lookTheTestWalk(camera: cameraPosition, now: now)
    }

    /// Task 127 (A2): the recorder's visit measures. The new probes straight down (the green's grid of 9, up to 8
    /// chevrons) run at most once a second each, beside the live tops' own raycasts, which stay as they are. Only
    /// looks: nothing found here is stored.
    private func measureTheCO2Visit(_ co2Guide: CO2GuideModel, camera: ViewCamera, now: TimeInterval) {
        func down(_ origins: [SIMD3<Float>]) -> [RaycastHit?] {
            origins.map { origin in
                if case .success(let hit) = raycaster.raycast(origin: origin, direction: SIMD3(0, -1, 0)) { return hit }
                return nil
            }
        }
        co2Guide.positionChecked(frameSource.lastPositionCheckMeasured)
        co2Guide.noteLight(frameSource.lightLumens, now: now)
        if let origins = co2Guide.wantsGreenProbe(now: now, camera: camera) {
            co2Guide.greenProbed(down(origins), planes: frameSource.levelPlanes())
        }
        if let origins = co2Guide.wantsChevronProbe(now: now) {
            co2Guide.chevronsProbed(down(origins))
        }
    }

    /// Task 131: Mark Corner's look at the middle of the screen, as Place Here's.
    func raycastForTheTestWalk() -> Result<RaycastHit, PlacementError> {
        raycaster.raycastFromScreenCenter()
    }

    /// Task 104: "Another Spot".
    func anotherCO2Spot() {
        co2Guide?.anotherSpot()
    }

    #if DEBUG
    /// The iPad drive's made-up aim, judged in place of the middle of the screen when the iPad stands too close to
    /// anything to measure. Nil everywhere else, so a person always sees the real aim.
    @ObservationIgnored var debugAimPoint: SIMD3<Float>?

    /// The iPad drive moved its made-up furniture: the zones and spots are made again from the saved room, as at the
    /// start of a visit.
    func debugRemakeSensorZones() async {
        guard mode == .placingCO2Sensor else { return }
        sensorZonesTask?.cancel()
        sensorZonesTask = nil
        let geometry = try? await environment.projectStore.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        roomGeometry = geometry
        markerRevision += 1
        let zones = await Self.makeSensorZones(geometry: geometry, vents: annotations.hvac)
        let targets = await Self.makeTargets(of: zones.spots)
        let scanFloor = await gate.storedDocument(projectID: projectID, roomID: roomID)?.result
        startShowing(zones, geometry: geometry, scanFloor: scanFloor, targets: targets)
    }
    #endif

    /// Fix round 1 of task b91: the spots are worked out away from the main thread while the placing screen goes on
    /// (the camera, the position check, the aim); the camera draws them when they arrive. A result that arrives after
    /// the camera closed, or after placing ended, is dropped.
    private func startMakingSensorZones(geometry: RoomGeometry?) {
        sensorZonesTask?.cancel()
        let vents = annotations.hvac
        let room = roomID.uuidString
        let started = ProcessInfo.processInfo.systemUptime
        // Review M1: the floor the scan's check found, for the chevrons (`GuideFloor`).
        let gate = gate
        let projectID = projectID
        let roomID = roomID
        sensorZonesTask = Task { [weak self] in
            let zones = await Self.makeSensorZones(geometry: geometry, vents: vents)
            let targets = await Self.makeTargets(of: zones.spots)
            let scanFloor = await gate.storedDocument(projectID: projectID, roomID: roomID)?.result
            let seconds = String(format: "%.2f", ProcessInfo.processInfo.systemUptime - started)
            guard let self, !Task.isCancelled, self.mode == .placingCO2Sensor else {
                AppLog.record("sensor", "co2 sensor zones room=\(room) dropped after \(seconds) s: placing ended first")
                return
            }
            self.sensorZonesTask = nil
            AppLog.record("sensor", "co2 sensor zones room=\(room) zones=\(zones.zones.count) " + Self.spotFacts(zones.spots) + " seconds=\(seconds)")
            // Review 3 of task 132: a floor spot the guide's route didn't confirm, so the fill's best point was taken.
            if let marked = zones.spots.fallback, !marked.isConfirmedByTheGuide {
                AppLog.record("sensor", "co2 sensor floor spot not confirmed by the route room=\(room) at="
                              + String(format: "(%.2f,%.2f,%.2f)", marked.position.x, marked.position.y, marked.position.z) + " using the fill's best point")
            }
            self.startShowing(zones, geometry: geometry, scanFloor: scanFloor, targets: targets)
        }
    }

    /// Task 108: the green waits for the real tops under it. Until the iPad has measured a top, its green isn't drawn
    /// and nothing over it gets a check mark; the guide leads to the spots meanwhile.
    private func startShowing(_ zones: MonitorPlacementZones, geometry: RoomGeometry?, scanFloor: ScanAlignmentResult?,
                              targets: [MonitorPlacementTarget]) {
        plannedSensorZones = zones
        var live: MonitorSpotLiveTops? = MonitorSpotLiveTops(spots: zones.spots, geometry: geometry)
        #if DEBUG
        if debugGreenOnTheScanTops { live = nil }
        #endif
        liveTops = live
        liveTopsFrame = currentLiveTopsFrame
        co2Guide?.cancel()
        co2Guide = CO2GuideModel(zones: zones, geometry: geometry, scanFloor: scanFloor, targets: targets)
        co2Guide?.spokenLines = spokenLines
        hiddenSensorPatches = []
        refusedGreenHold = RefusedGreenHold()
        showTheLiveTops()
        if let live {
            // Task 122: the marked spot's top too (it was left out, so a room with no green showed no height at all).
            let boxes = live.objectIDs.compactMap { id in
                zones.spots.patches.first { $0.objectID == id }.map { String(format: "%.3f", $0.topY - (roomFloorY ?? 0)) }
                    ?? zones.spots.fallback.flatMap { $0.objectID == id ? String(format: "%.3f", $0.position.y - (roomFloorY ?? 0)) : nil }
            }
            // Second review m-new-1: whether the scan found a sink or stove set into each top.
            let cutOuts = live.objectIDs.map { String(live.cutOutCount(of: $0)) }.joined(separator: ",")
            AppLog.record("sensor", "co2 sensor green waits for the real tops tops=\(live.objectIDs.count) boxTopsAboveFloor=\(boxes.joined(separator: ",")) cutOuts=\(cutOuts)")
        }
    }

    /// Task 108: the zones and the guide with the green where the live tops put it.
    private func showTheLiveTops() {
        guard let plannedSensorZones else { return }
        guard let liveTops else {
            sensorZones = plannedSensorZones
            shownSensorSpots = nil
            return
        }
        let shown = liveTops.shown(plannedSensorZones.spots)
        sensorZones = plannedSensorZones.showing(shown)
        co2Guide?.liveTopsChanged(liveTops, shown: shown)
        shownSensorSpots = shown
        drawTheRefusedSpotsAway(redrawn: true)
    }

    /// Task 135, fix round 2 (F4, the controller's decision): the green of a spot the guide refuses (no room for the
    /// whole sensor) isn't drawn; the guide keeps judging it on the green as it is (`shownSensorSpots`), so it comes
    /// back when a reading changes it. Placing there by hand works as before. Run after each redraw and each look.
    private func drawTheRefusedSpotsAway(redrawn: Bool = false) {
        guard let plannedSensorZones, let shownSensorSpots else { return }
        // Fix round 3 (R3): hidden only once refused for a second; shown again at once.
        let refused = refusedGreenHold.hidden(refused: co2Guide?.refusedPatches ?? [], now: ProcessInfo.processInfo.systemUptime)
        let changed = refused != hiddenSensorPatches
        guard changed || (redrawn && !refused.isEmpty) else { return }
        hiddenSensorPatches = refused
        sensorZones = plannedSensorZones.showing(shownSensorSpots.hiding(refused))
        if changed { AppLog.record("sensor", "co2 sensor green of refused spots not drawn patches=\(refused.sorted())") }
    }

    private var currentLiveTopsFrame: MonitorSpotLiveTops.Frame {
        MonitorSpotLiveTops.Frame(stamp: sessionManager.frameStamp, trueFloorShiftMeters: sessionManager.trueFloorShiftMeters,
                                  originMoves: sessionManager.originMovesAboveTheQuietLimits)
    }

    /// Review S3 of task 108: the readings are in the scan's numbers with the true floor shift and the origin of the
    /// moment they were taken. When the position is checked and passes again, the true floor shift changes, or the
    /// origin is moved by more than the quiet limits, they would hold the green off by the change: they start again.
    private func startTheLiveTopsAgainIfThePositionChanged(verifiedAgain: Bool) {
        guard mode == .placingCO2Sensor, var live = liveTops else { return }
        let frame = currentLiveTopsFrame
        let before = liveTopsFrame
        liveTopsFrame = frame
        guard MonitorSpotLiveTops.Frame.startsAgain(from: before, to: frame, verifiedAgain: verifiedAgain) else { return }
        live.startAgain()
        liveTops = live
        let why = verifiedAgain ? "checked again" : (before?.trueFloorShiftMeters != frame.trueFloorShiftMeters ? "true floor shift changed" : "origin moved")
        AppLog.record("sensor", "co2 sensor green starts again, the position \(why) trueFloorShift=\(String(format: "%.3f", frame.trueFloorShiftMeters))")
        // Review 1 of task 127, Minor 2: what the white sensor held was in the numbers of before.
        co2Guide?.forgetTheHeldSensor()
        showTheLiveTops()
    }

    /// Task 108: one look for the live tops of the green, at most ten a second: the aim's own hit, then a ray from the
    /// camera to a point of the green in view (`imagePoint` gives its place in the camera image, nil off the screen),
    /// else a ray straight down over it. All through `Raycasting`, as Place Here's; nothing found is stored.
    /// Review M1: the aim's hit counts as the aim's (it can rest on anything); review S5: a look whose point was on
    /// the screen counts toward the wait after which a top whose real surface isn't found is drawn on its box.
    private func lookForTheLiveTops(aimedHit: RaycastHit?, underTheSpot: RaycastHit?, now: TimeInterval,
                                    camera: SIMD3<Float>, imagePoint: (SIMD3<Float>) -> CGPoint?) {
        guard var live = liveTops, let plannedSensorZones else { return }
        var changed = false
        // Task 135: ARKit's planes of the real tops first, so a top found by this look is drawn only on its plane at once.
        // Fix round 1 (I2, m5): the planes are held, so only a real change redraws or logs.
        // Fix round 3 (R2, R5): with the time, so a plane's change lands only once it has lasted; every plane of the
        // frame, so a held one whose anchor ARKit dropped goes.
        if live.planesSeen(frameSource.levelPlanes(), at: now) {
            changed = true
            for cut in live.lastPlaneCuts where cut.leftOut != cut.leftOutBefore {
                AppLog.record("sensor", "co2 sensor green kept to the live plane of its top leftOut=\(cut.leftOut) before=\(cut.leftOutBefore)")
            }
        }
        // Second review of task 122: with the time, so a level moves only for a change that lasts.
        if let aimedHit { changed = live.read(aimedHit.position, normal: aimedHit.normal, from: .aim, at: now) || changed }
        if let underTheSpot { changed = live.read(underTheSpot.position, normal: underTheSpot.normal, from: .probe, at: now) || changed }
        // Second review S-new-2: only tops with a point on the screen are looked at; one out of view waits. S-new-4:
        // a camera ray that lands off a small green is followed by one to the green at the height it met, then one
        // straight down (`MonitorSpotLiveTops.reading`).
        func isInView(_ point: SIMD3<Float>) -> Bool { imagePoint(point) != nil }
        func cast(_ ray: MonitorSpotLiveTops.ProbeRay) -> MonitorSpotLiveTops.Hit? {
            switch ray {
            case .fromTheCamera(let point):
                guard let image = imagePoint(point), case .success(let found) = raycaster.raycast(normalizedImagePoint: image) else { return nil }
                return MonitorSpotLiveTops.Hit(position: found.position, normal: found.normal)
            case .straightDown(let origin):
                guard case .success(let found) = raycaster.raycast(origin: origin, direction: SIMD3(0, -1, 0)) else { return nil }
                return MonitorSpotLiveTops.Hit(position: found.position, normal: found.normal)
            }
        }
        if let probe = live.nextProbe(at: now, from: camera, inView: isInView) {
            let hit = live.reading(for: probe, inView: isInView, cast: cast)
            changed = live.probed(probe, hit: hit, inView: isInView(probe.point), at: now) || changed
        }
        let before = liveTops
        liveTops = live
        guard changed else { return }
        for id in live.objectIDs where before?.state(of: id) != live.state(of: id) {
            let state = live.state(of: id)
            let box = plannedSensorZones.spots.patches.first { $0.objectID == id }?.topY
                ?? plannedSensorZones.spots.fallback?.position.y ?? .nan
            let y: Float
            switch state {
            case .looking: y = .nan
            case .found(let found), .tooLow(let found), .tooHigh(let found), .onTheBox(let found): y = found
            }
            // Second review S-new-3: how far the person stood when a top fell back to its box.
            let from = state.name == "onTheBox" ? live.lookMeters(of: id).map { " from=" + String(format: "%.1f", $0) + "m" } ?? "" : ""
            AppLog.record("sensor", "co2 sensor green live top \(state.name) dy=\(String(format: "%.3f", y - box)) aboveFloor=\(String(format: "%.3f", y - (roomFloorY ?? .nan)))" + from)
        }
        showTheLiveTops()
    }

    /// Task b91: every grid point of every top runs the check, so a furnished room is judged away from the screen.
    /// Review 2 of task 104, m7: where on each patch the sensor is led to, away from the main thread too.
    private nonisolated static func makeTargets(of spots: MonitorPlacementSpots) async -> [MonitorPlacementTarget] {
        await Task.detached(priority: .userInitiated) {
            MonitorPlacementTarget.targets(of: spots)
        }.value
    }

    /// Review 2 of task 132, N1: a detached task doesn't hear its caller's cancel, so the cancel is passed on, and the
    /// package's search stops when placing ends or the room changes (`MonitorPlacementSpots.find`).
    private nonisolated static func makeSensorZones(geometry: RoomGeometry?, vents: [HVACAnnotation]) async -> MonitorPlacementZones {
        let search = Task.detached(priority: .userInitiated) {
            MonitorPlacementZones(geometry: geometry, vents: vents)
        }
        return await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
    }

    /// For the flight recorder: what the camera draws, never on a screen.
    static func spotFacts(_ spots: MonitorPlacementSpots) -> String {
        let best = spots.best.map { String(format: "%.2f", $0.areaSquareMeters) } ?? "none"
        let fallback = spots.fallback.map { $0.objectID == nil ? "floor" : "top" } ?? "none"
        return "patches=\(spots.patches.count) bestArea=\(best) fallback=\(fallback)"
    }

    /// Only with VoiceOver on. A line that changes again before it was spoken replaces the waiting one.
    private func speakTheSensorLine(_ line: String?) {
        spokenLineTask?.cancel()
        spokenLineTask = nil
        guard UIAccessibility.isVoiceOverRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let line, let wait = spokenLinePacing.wait(before: line, at: now) else {
            if line == nil { spokenLinePacing.spoke(nil, at: now) }
            return
        }
        spokenLineTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            // Review 1 of task 141, I3: and the gap to every other line of the screen.
            while !Task.isCancelled, let gap = self?.spokenLines.gapWait(), gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
            guard let self, !Task.isCancelled, self.sensorAim?.line == line else { return }
            self.spokenLinePacing.spoke(line, at: ProcessInfo.processInfo.systemUptime)
            self.spokenLines.speakNow(line)
        }
    }

    /// Build 78: a frame that became unverified is checked again without a tap.
    private func startPositionCheckIfOneWaits() {
        guard automaticCheck == nil, PositionCheckAuto.shouldStart(
            waitsForCheck: frameSource.waitsForPositionCheck(for: roomID),
            isBusy: isPreparing || isSaving || sheet != nil || isFindingRoom || isOpeningPlacing || isStartingTheSearchAgain,
            trackingIsNormal: frameSource.isTrackingNormal,
            lastOutcome: frameSource.lastPositionCheckOutcome,
            secondsSinceLastCheckEnded: lastCheckEndedAt.map { ProcessInfo.processInfo.systemUptime - $0 },
            automaticChecksInARow: automaticChecksInARow,
            failedAttempts: frameSource.failedPositionChecks
        ) else { return }
        automaticChecksInARow += 1
        logFrame("position check starts by itself inARow=\(automaticChecksInARow) last=\(frameSource.lastPositionCheckOutcome?.rawValue ?? "none")")
        automaticCheck = Task { [weak self] in
            await self?.openPlacing()
            self?.automaticCheck = nil
        }
    }

    /// Build 78: says what to do while the aim has no surface, before a tap finds that out. The
    /// result is only looked at and thrown away: a position comes from `place()` and nowhere else.
    private func watchTheAim() {
        let now = ProcessInfo.processInfo.systemUptime
        // Task 120 (audit S11): in CO2 mode only up close and while the sensor doesn't stand on the spot.
        let watches = AimWatch.watches(
            isPlacingCO2Sensor: mode == .placingCO2Sensor, guideJudgesTheAim: co2Guide?.judgesTheAim ?? true,
            sensorStandsOnTheSpot: co2Guide.map { $0.placeHereOriginUnderTheSpot != nil || $0.placeHereOriginUnderTheGhost != nil } ?? false
        )
        if placeButtonTitle != nil, canPlace, watches {
            aimWatch.observe(surfaceInAim: raycaster.hasSurfaceInAim(), at: now)
        } else {
            aimWatch.reset()
        }
        let line = aimWatch.line(at: now)
        if aimLine != line {
            aimLine = line
            logFrame("aim line \(line == nil ? "gone" : "shown") mode=\(String(describing: mode).prefix(40))")
        }
    }

    /// Build 78: while the sensor waits for its place there's one thing to do.
    var showsTools: Bool {
        AnnotateToolbarPolicy.showsTools(isPlacingCO2Sensor: mode == .placingCO2Sensor)
    }

    /// The line and the buttons of the search for the room. The way out while placing the CO2
    /// sensor is its own sheet.
    var findingLine: String? {
        guard let roomFinding else { return nil }
        return mode == .placingCO2Sensor ? CO2PlacementRules.findingLine(for: roomFinding.phase, roomName: roomName) : roomFinding.line(roomName: roomName)
    }

    var findingButtons: [RoomFindingButton] {
        guard let roomFinding else { return [] }
        return mode == .placingCO2Sensor ? CO2PlacementRules.findingButtons(for: roomFinding.phase) : roomFinding.buttons
    }

    /// "Back to the Reading" during the search: the person decides, not the clock.
    func goBackToTheReading() {
        logFrame("co2 sensor: the person went back during the search")
        // Task 120 (audit m6): the person's own choice, so the sheet doesn't say the iPad couldn't place it.
        guard let wentBack = wentBackToTheReading else {
            stopPlacingCO2SensorWithoutAPlace()
            return
        }
        placesCO2Sensor = nil
        cannotPlaceCO2Sensor = nil
        wentBackToTheReading = nil
        wentBack()
        mode = .idle
        co2SensorPlacementEnded = true
    }

    /// Only while the sensor still waits for its place.
    private func endCO2PlacementIfItCannotHappen() {
        guard placesCO2Sensor != nil, !co2SensorPlacementEnded,
              CO2PlacementRules.cannotPlace(isPreparing: isPreparing, isRoomActive: isRoomActive, finding: roomFinding?.phase, hasGivenUp: frameSource.hasGivenUpOnFrame) else { return }
        AppLog.record("sensor", "co2 sensor can't be placed room=\(roomID.uuidString) finding=\(roomFinding?.phase.rawValue ?? "none") givenUp=\(frameSource.hasGivenUpOnFrame) roomActive=\(isRoomActive)")
        stopPlacingCO2SensorWithoutAPlace()
    }

    private func stopPlacingCO2SensorWithoutAPlace() {
        placesCO2Sensor = nil
        cannotPlaceCO2Sensor?()
        cannotPlaceCO2Sensor = nil
        mode = .idle
        co2SensorPlacementEnded = true
    }

    // MARK: - Tools

    func choose(_ tool: AnnotateTool) {
        guard AnnotateToolbarPolicy.isEnabled(tool, state: toolbarState) else { return }
        leaveVentSizeStep()
        selectedID = nil
        measurement.discard()
        switch tool {
        case .sampler: mode = .choosingSamplerType
        case .hvac: isChoosingHVACType = true
        case .measure: mode = .measuring
        case .photo: capturePhoto()
        case .hvacCandidates:
            mode = .idle
            sheet = .hvacCandidates
        }
    }

    /// Task 147: the answer to "Which sampler is it?": aim with that type's hint.
    func chooseSamplerType(_ choice: SamplerTypeChoice) {
        guard mode == .choosingSamplerType else { return }
        samplerTypeAnswer = choice
        aimingSamplerType = choice
        // Review of task 147: aiming again for a form whose Save was refused, Sampler was tapped and answered: the form
        // that opens again keeps what was typed, with the type just answered.
        if reaimingSheet == .samplerForm, var kept = pendingSampler?.values, SamplerTypeChoice(samplerType: kept.samplerType) != choice {
            kept.samplerType = SamplerTypeQuestion.formValues(for: choice).samplerType
            pendingSampler?.values = kept
        }
        AppLog.record("annotate", "sampler type chosen before aiming type=\(choice.rawValue)")
        mode = .placingSampler
    }

    /// The answer picked out when the question shows.
    var preselectedSamplerType: SamplerTypeChoice {
        SamplerTypeQuestion.preselected(lastAnswer: samplerTypeAnswer,
                                        lastPlacedType: annotations.samplers.max { $0.createdAt < $1.createdAt }?.samplerType)
    }

    func chooseHVACType(_ type: HVACType) {
        leaveVentSizeStep()
        selectedID = nil
        mode = .placingHVAC(type)
    }

    /// "Add Missed HVAC Feature" on the candidate review (spec §36) closes the review and
    /// starts manual placement here.
    func beginManualHVACPlacement() {
        mode = .idle
        if sheet == .hvacCandidates {
            // The type choice is shown once the review sheet is gone (`sheetDismissed`), because
            // a dialog cannot be presented while the sheet is still animating away.
            startsManualHVACAfterSheet = true
            sheet = nil
        } else {
            isChoosingHVACType = true
        }
    }

    /// Choosing another tool during the size step abandons the vent that was being measured.
    private func leaveVentSizeStep() {
        if abandonOutlineStep() { return }
        guard case .measuringVentSize = mode else { return }
        pendingHVAC = nil
        mode = .idle
        markerRevision += 1
    }

    /// The outline search or review is left with the vent it was for. False when neither runs.
    private func abandonOutlineStep() -> Bool {
        guard mode == .findingOutline || mode == .reviewingOutline else { return false }
        cancelOutline()
        pendingHVAC = nil
        mode = .idle
        return true
    }

    /// "Aim Again" in a form whose save was refused: close the form, keep what was typed, and
    /// take a new position with the same tool.
    func aimAgain() {
        let form = sheet
        switch form {
        case .samplerForm:
            // The form already says which sampler (maybe changed there), so its hint shows without the question.
            aimingSamplerType = SamplerTypeChoice(samplerType: pendingSampler?.values.samplerType)
            mode = .placingSampler
        case .hvacForm:
            guard let type = pendingHVAC?.type else { return }
            mode = .placingHVAC(type)
        case .photoForm, .editSampler, .editHVAC, .hvacCandidates, .markedCandidate, nil: return
        }
        reaimingSheet = form
        formRefusal = nil
        sheet = nil
    }

    func cancelMode() {
        if mode == .placingCO2Sensor {
            // Task 89: Cancel goes back to the CO2 page, with nothing placed.
            mode = .idle
            co2SensorPlacementEnded = true
            return
        }
        if abandonOutlineStep() {
            markerRevision += 1
            return
        }
        if let form = reaimingSheet {
            // Back to the form that was being aimed again; what was typed is still there.
            reaimingSheet = nil
            mode = .idle
            sheet = form
            return
        }
        if case .measuringVentSize = mode {
            // Back to the vent form, whose values are kept.
            mode = .idle
            sheet = .hvacForm
            return
        }
        mode = .idle
        measurement.discard()
    }

    /// The candidate review gets this model's editor (one editor per room), and may have
    /// confirmed a vent through it, so markers are refreshed from the editor when it closes.
    func sheetDismissed(_ dismissed: Sheet?) async {
        if dismissed == .editSampler || dismissed == .editHVAC {
            formRefusal = nil
            // Audit H9: kept while its sheet was open; a marker that isn't drawn doesn't stay selected after.
            if !AnnotateSelectionRule.keepsSelection(isFrameVerified: frameVerifiedNow, editSheetIsOpen: false) { selectedID = nil }
        }
        if dismissed == .markedCandidate { dismissMarked() }
        if startsManualHVACAfterSheet {
            startsManualHVACAfterSheet = false
            isChoosingHVACType = true
        }
        if dismissed == .hvacCandidates {
            await refreshScanMarks()
            let before = Set(annotations.hvac.map(\.id))
            annotations = await editor.current
            markerRevision += 1
            // The review confirmed vents through this editor: say so like every other save.
            if let confirmed = annotations.hvac.last(where: { !before.contains($0.id) }) {
                showSaved(.hvac(confirmed.type))
            }
        }
    }

    /// For the candidate review opened from this screen: confirming stores a vent position, so
    /// it needs the verified frame at the moment of confirming. Nil when confirming is allowed.
    var candidateConfirmGate: CandidateConfirmGate {
        var gate = CandidateConfirmGate(
            token: { [frameSource, roomID] in frameSource.positionToken(for: roomID) },
            refusal: { [frameSource, roomID] token in frameSource.mayStore(positionTakenAt: token, roomID: roomID) }
        )
        #if DEBUG
        gate.debugBeforeWrite = { [weak self] in await self?.debugHooks.duringCandidateConfirm?() }
        #endif
        return gate
    }

    // MARK: - Placing

    var hint: String? {
        switch mode {
        case .idle: return nil
        case .choosingSamplerType: return SamplerTypeQuestion.question
        case .placingSampler: return SamplerTypeQuestion.aimHint(for: aimingSamplerType)
        case .placingHVAC(let type): return AnnotateMarkingTexts.aimAtVentCenter(type)
        case .measuringVentSize(let corners): return VentCorners.hints[corners.nextIndex ?? 0]
        case .measuring: return measurement.distanceText ?? AnnotateMarkingTexts.aimAtFirstPoint
        case .moving: return AnnotateMarkingTexts.aimAtNewPosition
        case .findingOutline: return VentOutlineTexts.findingHint
        case .reviewingOutline: return nil
        // Review S4 of task 104: while the spots are worked out the line says so, not "Go to the green spot".
        // Task 120 (audit S3): while the iPad's place is checked there's no panel line (the banner says what to do), and
        // while the green isn't drawn yet the line says what brings it: the pin far away, a look at the table up close.
        case .placingCO2Sensor:
            return CO2PlacingHint.hint(isPositionChecked: frameVerifiedNow, guideHint: co2Guide?.hint, stage: co2Guide?.stage,
                                       greenIsShown: co2Guide?.greenIsShownUnderTheTarget ?? true)
        }
    }

    var placeButtonTitle: String? {
        switch mode {
        case .idle, .choosingSamplerType: return nil
        case .placingSampler: return "Place Sampler"
        case .placingHVAC: return "Place"
        case .measuringVentSize(let corners): return VentCorners.buttonTitles[corners.nextIndex ?? 0]
        case .measuring: return measurement.nextPointTitle
        case .moving: return "Place Here"
        case .findingOutline, .reviewingOutline: return nil
        case .placingCO2Sensor: return CO2SessionText.placeHere
        }
    }

    /// `normalizedImagePoint` nil means the screen center (the reticle). The self test passes
    /// other image points through the same code.
    func place(normalizedImagePoint: CGPoint? = nil) {
        // Task 147: nothing is aimed at while the sampler's type is asked.
        if mode == .choosingSamplerType { return }
        // Task 104: the sensor was placed; its half second of white ghost is no second chance to place.
        if mode == .placingCO2Sensor, co2Guide?.isPlaced == true { return }
        // The sampled flag and the live frame: a hit taken just after the frame became
        // unverified is refused here, not only at Save.
        guard canPlace, frameSource.positionToken(for: roomID) != nil else {
            message = placementStatusMessage ?? AnnotateMarkingTexts.cannotPlaceNowMessage
            return
        }
        // Review 2 of task 104, M1: whenever the CO2 sensor's ghost is shown, Place Here stores where it stands. Task 127,
        // review 2 I1: which ray and how its hit is judged is the guide's (`CO2GuideModel.placeHereRay`).
        let guideRay = normalizedImagePoint == nil && mode == .placingCO2Sensor ? co2Guide?.placeHereRay : nil
        if let co2Guide, let guideRay {
            switch guideRay {
            case .theCross:
                break
            case .downUnderTheSpot(let origin):
                // With the ghost on the spot (the cross on a wall or on nothing), the top straight down under the spot,
                // through the same raycaster and checks as every position, and only where the ghost stands.
                placeOnTheTopUnderTheSpot(co2Guide, origin: origin)
                return
            case .downUnderTheGhost(let origin):
                // Task 127: the ghost is held where the aim was: the surface straight down under it, never the cross.
                placeUnderTheHeldSensor(co2Guide, origin: origin)
                return
            case .nothing:
                // Review 1 of task 127, I2: a held ghost off the screen: nothing is stored.
                AppLog.record("sensor", "co2 sensor place here stored nothing: the held sensor is off the screen")
                showCO2PanelNote(CO2GuideText.aimAtTheTop)
                return
            }
        }
        let result = normalizedImagePoint.map { raycaster.raycast(normalizedImagePoint: $0) }
            ?? raycaster.raycastFromScreenCenter()
        switch result {
        case .failure(let error):
            // Review 3 of task 127, Minor 1: the cross met nothing while the ghost stands under it: the ray under it.
            if error != .trackingTooPoor, guideRay == .theCross, let co2Guide, case .downUnderTheGhost(let origin)? = co2Guide.placeHereRay(afterTheCrossMet: nil) {
                AppLog.record("sensor", "co2 sensor place here: the cross met nothing, so the surface under the sensor")
                placeUnderTheHeldSensor(co2Guide, origin: origin)
                return
            }
            // Spec §138: say so and store nothing.
            message = error == .trackingTooPoor ? (placementStatusMessage ?? AnnotateMarkingTexts.cannotPlaceNowMessage) : error.errorDescription
        case .success(let hit):
            // Review 2 of task 127, I1: the tap's own hit counts only on the ghost's surface; else the ray under it.
            if guideRay == .theCross, let co2Guide, case .downUnderTheGhost(let origin)? = co2Guide.placeHereRay(afterTheCrossMet: hit) {
                AppLog.record("sensor", "co2 sensor place here: the cross met another surface than the sensor's, so the surface under the sensor")
                placeUnderTheHeldSensor(co2Guide, origin: origin)
                return
            }
            handle(hit)
        }
    }

    /// Review S1 of task 108: stored where the see-through sensor stands, on the green's agreed height.
    private func placeOnTheTopUnderTheSpot(_ co2Guide: CO2GuideModel, origin: SIMD3<Float>) {
        switch raycaster.raycast(origin: origin, direction: SIMD3(0, -1, 0)) {
        case .success(let hit) where co2Guide.isUnderTheSpot(hit):
            let stored = co2Guide.onTheSpotsHeight(hit)
            AppLog.record("sensor", "co2 sensor place here took the top under the spot dy=\(String(format: "%.3f", hit.position.y - stored.position.y))")
            // Review 1 of task 127, the open point: the cross was on another level surface that never held (a soft
            // bed), so the spot was stored while the real sensor may stand there.
            if let unheld = co2Guide.unheldAim {
                AppLog.record("sensor", "co2 sensor place here took the spot while the cross was on another level surface that never held "
                              + "dy=\(String(format: "%.3f", unheld.y - stored.position.y)) away=\(String(format: "%.2f", simd_distance(SIMD2(unheld.x, unheld.z), SIMD2(stored.position.x, stored.position.z))))")
            }
            handle(stored)
        case .success, .failure:
            AppLog.record("sensor", "co2 sensor place here found no top under the spot")
            // Task 120 (audit m1): said in the panel, not in an alert.
            showCO2PanelNote(CO2GuideText.aimAtTheTop)
        }
    }

    /// Task 127: the surface straight down under the held sensor, only where it stands.
    private func placeUnderTheHeldSensor(_ co2Guide: CO2GuideModel, origin: SIMD3<Float>) {
        switch raycaster.raycast(origin: origin, direction: SIMD3(0, -1, 0)) {
        case .success(let hit) where co2Guide.isUnderTheGhost(hit):
            AppLog.record("sensor", "co2 sensor place here took the surface under the held sensor")
            handle(hit)
        case .success, .failure:
            AppLog.record("sensor", "co2 sensor place here found no surface under the held sensor")
            showCO2PanelNote(CO2GuideText.aimAtTheTop)
        }
    }

    /// Task 120 (audit m1): the panel's second line for a few seconds.
    private func showCO2PanelNote(_ note: String) {
        co2PanelNoteTask?.cancel()
        co2PanelNote = note
        co2PanelNoteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            self.co2PanelNote = nil
        }
    }

    private func handle(_ hit: RaycastHit) {
        let token = frameSource.positionToken(for: roomID)
        switch mode {
        case .idle, .choosingSamplerType, .findingOutline, .reviewingOutline:
            return
        case .placingSampler:
            formRefusal = nil
            let kept = reaimingSheet == .samplerForm ? pendingSampler?.values : nil
            // Task 147: the form starts on the type that was aimed at.
            pendingSampler = PendingSampler(hit: hit, values: kept ?? SamplerTypeQuestion.formValues(for: aimingSamplerType), aimToken: token)
            reaimingSheet = nil
            mode = .idle
            sheet = .samplerForm
        case .placingHVAC(let type):
            guard let placement = ManualHVACPlacement.make(position: hit.position, normal: hit.normal) else {
                message = PlacementError.invalidTransform.errorDescription
                return
            }
            formRefusal = nil
            var vent = PendingHVAC(type: type, placement: placement, trackingQuality: hit.trackingQuality)
            vent.aimToken = token
            if reaimingSheet == .hvacForm, let kept = pendingHVAC {
                // A new center means a new plane: the size is measured again, the typed details stay.
                vent.direction = kept.direction.reframed(transform: vent.savedTransform, normal: placement.surfaceNormal)
                vent.notes = kept.notes
            }
            reaimingSheet = nil
            pendingHVAC = vent
            // Task 36's lookup of what the app saw here comes first, then the outline search (task 37).
            beginOutlineSearch(at: hit)
        case .measuringVentSize(var corners):
            // Every corner must be in the same verified frame as the vent's center.
            if let refusal = frameSource.mayStore(positionTakenAt: pendingHVAC?.aimToken, roomID: roomID) {
                // Back to the vent form with the reason and Aim Again; the typed details stay.
                pendingHVAC?.setRectangle(nil)
                mode = .idle
                formRefusal = refusal
                sheet = .hvacForm
                break
            }
            addVentCorner(hit.position, to: &corners)
        case .measuring:
            if case .pointA = measurement.stage, let refusal = frameSource.mayStore(positionTakenAt: aimToken, roomID: roomID) {
                // Point A belongs to a frame that is gone; start the measurement again.
                message = refusal
                measurement.discard()
                break
            }
            if case .noPoints = measurement.stage { aimToken = token }
            if !measurement.setPoint(hit.position, trackingQuality: hit.trackingQuality) {
                message = MeasurementSession.pointsTooCloseMessage
            }
        case .moving(let id):
            mode = .idle
            Task { await relocate(id: id, to: hit, token: token) }
        case .placingCO2Sensor:
            // The same check as every stored position: the hit is in the verified room of the scan.
            if let refusal = frameSource.mayStore(positionTakenAt: token, roomID: roomID) {
                message = refusal
                return
            }
            let spot = sensorZones?.aim(at: hit.position)?.line ?? "not judged"
            AppLog.record("sensor", "co2 sensor placed room=\(roomID.uuidString) x=\(hit.position.x) y=\(hit.position.y) z=\(hit.position.z) spot=\"" + spot + "\"")
            placesCO2Sensor?(CodableVector3(hit.position))
            placesCO2Sensor = nil
            // Task 104, the guide: the ghost turns solid white with a check mark for half a second, then the camera
            // closes and the CO2 page says "Placed with the camera". The place is already handed back.
            if let co2Guide {
                co2Guide.placed(at: hit.position)
                co2PlacedTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled else { return }
                    self.mode = .idle
                    self.co2SensorPlacementEnded = true
                }
            } else {
                mode = .idle
                co2SensorPlacementEnded = true
            }
        }
        markerRevision += 1
    }

    /// Starts the "Measure size" step from the vent form. Needs the measured plane of the vent.
    func beginVentSizeMeasurement() {
        guard pendingHVAC?.placement.surfaceNormal != nil else { return }
        sheet = nil
        mode = .measuringVentSize(VentCorners())
    }

    /// Checks the three corners against the vent's surface (`VentRectangleFromCorners`). A corner
    /// that is off the surface is cleared alone and the user aims at it again.
    private func addVentCorner(_ point: SIMD3<Float>, to corners: inout VentCorners) {
        guard let index = corners.nextIndex else { return }
        corners.points[index] = point
        let filled = corners.points.compactMap { $0 }
        guard filled.count == 3 else {
            mode = .measuringVentSize(corners)
            return
        }
        guard let pending = pendingHVAC, let normal = pending.placement.surfaceNormal else {
            mode = .idle
            return
        }
        switch VentRectangleFromCorners.rectangle(a: filled[0], b: filled[1], c: filled[2], planePoint: pending.placement.transform.position, planeNormal: normal) {
        case .success(let rectangle):
            pendingHVAC?.setRectangle(rectangle)
            mode = .idle
            sheet = .hvacForm
        case .failure(let reason):
            message = reason.message
            if let repeated = reason.cornerToRepeat {
                corners.points[repeated] = nil
            } else {
                corners = VentCorners()
            }
            mode = .measuringVentSize(corners)
        }
    }

    func discardPending() {
        formRefusal = nil
        reaimingSheet = nil
        aimToken = nil
        pendingSampler = nil
        pendingHVAC = nil
        pendingPhoto = nil
        sheet = nil
        markerRevision += 1
    }

    // MARK: - Photo

    /// Spec §46. The frame is used only inside this function. The camera image goes into a
    /// CIImage that the encoder owns, so the pixel buffer is released when encoding ends.
    func capturePhoto() {
        // The image and its pose come from ONE frame.
        guard let capture = frameSource.captureFrame(for: roomID) else {
            alert = .noPhoto(PhotoEncoder.noFrameMessage)
            return
        }
        let token = frameSource.positionToken(for: roomID)
        let pose = cameraPose(capture.pose, isVerified: token != nil)
        let source = PhotoEncoder.Source(pixelBuffer: capture.pixelBuffer, interfaceOrientation: interfaceOrientation)
        isSaving = true
        Task {
            let encoded = await PhotoEncoder.encode(source)
            isSaving = false
            guard let encoded else {
                alert = .noPhoto(PhotoEncoder.encodingFailedMessage)
                return
            }
            presentPhoto(encoded, pose: pose, token: token)
        }
    }

    /// The photo form for an encoded photo. Also used by the form harness with a fake image.
    func presentPhoto(_ photo: EncodedPhoto, pose: SpatialTransform?, token: FrameGenerationToken?) {
        formRefusal = nil
        pendingPhoto = PendingPhoto(photo: photo, cameraTransform: pose, token: token)
        sheet = .photoForm
    }

    /// The camera pose to store with a photo taken now: the session's verified pose, nil while
    /// the frame is not verified or tracking is not usable.
    func cameraPoseForPhoto() -> SpatialTransform? {
        cameraPose(frameSource.verifiedCameraTransform(for: roomID), isVerified: isFrameVerified)
    }

    private func cameraPose(_ pose: simd_float4x4?, isVerified: Bool) -> SpatialTransform? {
        var state = toolbarState
        state.isFrameVerified = isVerified
        guard AnnotateToolbarPolicy.recordsCameraPose(state: state), let pose else { return nil }
        return try? SpatialTransform(validating: pose)
    }

    /// Whether Save stores the photo's camera pose: only if the frame stayed verified since the
    /// photo was taken. The picture itself is saved either way.
    var photoPoseWillBeStored: Bool {
        guard let pending = pendingPhoto, pending.cameraTransform != nil else { return false }
        return frameSource.mayStore(positionTakenAt: pending.token, roomID: roomID) == nil
    }

    func savePhoto() async -> Bool {
        guard let pending = pendingPhoto else { return false }
        // Asked again at Save: the form can stay open while the frame is lost.
        let pose = photoPoseWillBeStored ? pending.cameraTransform : nil
        let saved = await performSave(what: "photo", feedback: .photo) {
            try await self.editor.addPhoto(
                imageData: pending.photo.data,
                fileExtension: pending.photo.fileExtension,
                category: pending.category,
                note: pending.note,
                cameraTransform: pose,
                now: Date()
            )
        }
        if saved { pendingPhoto = nil }
        return saved
    }

    // MARK: - Save plumbing

    /// Rule 4: a position aimed at `token` is stored only if the frame stayed verified since
    /// then and placing is allowed in this room right now (`frameSource.mayStore`). Otherwise
    /// nothing is stored and the reason is shown, inside the form when one is open.
    @discardableResult
    func performPlacementSave(token: FrameGenerationToken?, feedback: AnnotateSaveFeedback.Item? = nil, _ body: @escaping () async throws -> Void) async -> Bool {
        if let refusal = placementRefusal(token: token) {
            if sheet != nil {
                formRefusal = refusal
            } else {
                message = refusal
            }
            savedConfirmation = nil
            refreshPlacementAllowed()
            return false
        }
        formRefusal = nil
        return await performSave(what: "annotations", feedback: feedback, body)
    }

    private func placementRefusal(token: FrameGenerationToken?) -> String? {
        guard isRoomActive else { return PendingPositionRule.message(for: .otherRoom) }
        if let refusal = frameSource.mayStore(positionTakenAt: token, roomID: roomID) { return refusal }
        guard frameSource.isPlacementAllowed(for: roomID) else {
            return (placementStatusMessage ?? AnnotateMarkingTexts.cannotPlaceNowMessage) + "\n\n" + AnnotateMarkingTexts.nothingSavedLine
        }
        return nil
    }

    /// Every save names what it saved on success (`showSaved`), so the user sees that nothing
    /// waits for Done.
    @discardableResult
    func performSave(what: String, feedback: AnnotateSaveFeedback.Item? = nil, _ body: @escaping () async throws -> Void) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        var succeeded = true
        do {
            try await body()
        } catch {
            succeeded = false
            AppLog.persistence.error("Annotation save failed: \(error.localizedDescription, privacy: .public)")
            savedConfirmation = nil
            // Audit ANNO-8: a store's own error already says "try again"; it isn't said twice.
            let text = AnnotateSaveFailure.message(for: error)
            // Build 78: an alert of this screen can't appear over a form, so the Save would look
            // like it did nothing. The form says it.
            if sheet != nil {
                formRefusal = text
            } else {
                alert = .notSaved(text)
            }
        }
        environment.diagnostics.recordSave(succeeded: succeeded, what: what)
        annotations = await editor.current
        markerRevision += 1
        if succeeded, let feedback { showSaved(feedback) }
        return succeeded
    }

    /// A short confirmation that goes away by itself and is announced to VoiceOver. Nothing to
    /// dismiss, so it never gets in the way of the next placement.
    func showSaved(_ item: AnnotateSaveFeedback.Item) {
        let text = AnnotateSaveFeedback.text(for: item)
        savedConfirmation = text
        // Said at once (it answers the person's own tap), and counted for the gap of the screen's other lines.
        spokenLines.speakNow(text)
        confirmationTask?.cancel()
        confirmationTask = Task { [weak self] in
            // UI tests only: the 2 s line can be gone before a test's query starts on a slow simulator. A TestFlight
            // build never reads the argument (audit APP-5).
            let slow = AppBuild.isDebug && ProcessInfo.processInfo.arguments.contains("-uiTestingSlowConfirmation")
            let seconds = slow ? 6 : AnnotateSaveFeedback.displaySeconds
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.savedConfirmation = nil
        }
    }

    /// "2 samplers, 3 vents, 1 photo" for what the room has now.
    var countsText: String { AnnotateSaveFeedback.counts(annotations) }

    /// The name used in "Saved: changes to ..." and "Deleted: ...".
    func name(of selected: Selected) -> String {
        switch selected {
        case .sampler(let sampler): return AnnotateSaveFeedback.samplerName(samplerID: sampler.samplerID, samplerType: sampler.samplerType)
        case .hvac(let hvac): return AnnotateSaveFeedback.ventName(hvac.type)
        case .measurement: return "measurement"
        case .referencePoint(let point): return "reference point \(point.label)"
        }
    }
}
