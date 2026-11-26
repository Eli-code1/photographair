import SwiftUI
import IndoorAirMapperCore

#if DEBUG
/// UI tests only (`-scanCompleteHarness`): the scan completion screen with several warnings at
/// once, the way a real scan can end, since the simulator cannot scan a room.
enum ScanCompleteHarness {
    static let launchArgument = "-scanCompleteHarness"
    /// With this argument too: a scan with small findings only, with the numbers of a scan
    /// of the owner (the walls agree, the floor was read 0.36 m under the floor of the room
    /// model, one wall has things in front of it).
    static let smallFindingsArgument = "-scanCompleteSmallFindings"
    /// Build 78: the simulator has no map, so a walk of the screens asks for the line.
    static let weakMapArgument = "-scanCompleteWeakMap"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }
    /// Design batch B: the guidance before a scan, which the simulator never reaches (no LiDAR).
    static let guidanceArgument = "-scanGuidanceHarness"
    static var showsGuidance: Bool { ProcessInfo.processInfo.arguments.contains(guidanceArgument) }
    /// The bars and lines of the capture screen over a bright stand-in for RoomPlan's view.
    static let captureArgument = "-scanCaptureHarness"
    static var showsCapture: Bool { ProcessInfo.processInfo.arguments.contains(captureArgument) }
    static let brightWall: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(white: 0.92, alpha: 1)
        return view
    }()
    /// Task b85: with this argument too (and `-seedHVACCandidates`, optionally `-seedScanMark`), a
    /// scan that is fine of the seeded test room, with its vent candidates under the title.
    static let candidatesArgument = "-scanCompleteCandidates"
    static var showsCandidates: Bool { ProcessInfo.processInfo.arguments.contains(candidatesArgument) }
    static var showsSmallFindings: Bool { ProcessInfo.processInfo.arguments.contains(smallFindingsArgument) }

    static var smallFindings: ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 1134, agreeingCount: 812, ignoredSampleCount: 1246, medianDistanceMeters: 0.0195, verdict: .suspect,
            floorSampleCount: 97, floorOffsetMeters: 0.357, floorWasJudged: true, floorFoundMeters: -0.357,
            findingKind: .small, reason: .floorHeightDoesNotMatch, wallDirectionCount: 2, depthSampleCount: 2477,
            ruleVersion: ScanAlignmentConstants.ruleVersion,
            directions: [
                ScanAlignmentDirection(facingDegrees: 33, sampleCount: 278, agreeingCount: 226),
                ScanAlignmentDirection(facingDegrees: 123, sampleCount: 262, agreeingCount: 219),
                ScanAlignmentDirection(facingDegrees: 213, sampleCount: 299, agreeingCount: 87, isCluttered: true),
                ScanAlignmentDirection(facingDegrees: 303, sampleCount: 295, agreeingCount: 280),
            ]
        )
    }
}

struct ScanCompleteHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if ScanCompleteHarness.showsGuidance {
            ScanGuidanceView(onStart: {}, onCancel: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if ScanCompleteHarness.showsCapture {
            ScanCaptureView(
                captureView: ScanCompleteHarness.brightWall,
                isProcessing: false,
                isFinishAllowed: { _ in true },
                trackingMessage: nil,
                // Task 109: the hint of what is still missing, in place of the countdown that went.
                finishHint: { _ in ScanCaptureAdvice.finishHint(for: [.wallsMissing, .floorMissing]) },
                onCancel: {},
                onFinish: {}
            )
        } else if ScanCompleteHarness.isRequested, ScanCompleteHarness.showsCandidates {
            ScanCompleteCandidatesHarness()
        } else if ScanCompleteHarness.isRequested {
            ScrollView {
                if ScanCompleteHarness.showsSmallFindings {
                    ScanCompleteView(
                        warnings: [],
                        verdict: .suspect,
                        alignmentResult: ScanCompleteHarness.smallFindings,
                        choiceError: nil,
                        onContinue: {},
                        onContinueWithChoice: {},
                        onScanAgain: {},
                        onClose: {}
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    ScanCompleteView(
                        warnings: [ScanFlowModel.emptyScanWarning, ScanFlowModel.modelFileWarning],
                        verdict: .suspect,
                        choiceError: nil,
                        weakMapLine: {
                            ProcessInfo.processInfo.arguments.contains(ScanCompleteHarness.weakMapArgument) ? WorldMapCaptureHint.completionText : nil
                        },
                        onContinue: {},
                        onContinueWithChoice: {},
                        onScanAgain: {},
                        onClose: {}
                    )
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            content()
        }
    }
}
/// Task b85: the demo project and the seeded test room (the root view, which seeds them, is not
/// shown under the harness), then the screen of a scan that is fine with the room's candidates.
private struct ScanCompleteCandidatesHarness: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var room: (projectID: UUID, roomID: UUID)?
    /// Task b114: with `-seedPictureReview` and a key, the line of pictures that wait.
    @State private var picturesWaiting = 0

    var body: some View {
        Group {
            if let room {
                ScrollView {
                    ScanCompleteView(
                        warnings: [],
                        verdict: .aligned,
                        choiceError: nil,
                        vents: AnyView(ScanCompletionVentsSection(
                            projectID: room.projectID, roomID: room.roomID, reloadKey: "", isCheckingPosition: false, isActive: true
                        )),
                        picturesWaiting: picturesWaiting,
                        onContinue: {},
                        onContinueWithChoice: {},
                        onScanAgain: {},
                        onClose: {}
                    )
                    .frame(maxWidth: .infinity)
                }
            } else {
                ProgressView()
            }
        }
        .task {
            guard room == nil else { return }
            let store = environment.projectStore
            try? await DemoSeeder.seed(into: store)
            await HVACCandidateSeeder.seedIfRequested(arguments: ProcessInfo.processInfo.arguments, environment: environment)
            guard let project = try? await store.loadProject(id: DemoClassroom.projectID),
                  let seeded = try? await store.roomSummaries(projectID: project.id).first(where: { $0.room.name == HVACCandidateSeeder.roomName })?.room else { return }
            room = (project.id, seeded.id)
            picturesWaiting = await environment.picturesWaiting.waiting(projectID: project.id, roomID: seeded.id, sendsToLab: environment.syncEngine.sendsToLab)
        }
    }
}
#endif
