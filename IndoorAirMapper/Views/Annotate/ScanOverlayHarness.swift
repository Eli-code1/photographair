import IndoorAirMapperCore
import SwiftUI
import UIKit

#if DEBUG
/// UI tests only (`-scanOverlayHarness`): the outlines of the scan over a grey stand-in for
/// RoomPlan's view, since the simulator cannot scan a room (task 58). One sure outline (solid) and
/// one likely outline (dashed), each with its badge, driven by the real overlay. The outlines here
/// are made up and placed by hand; nothing is detected, rejected or stored. Design A: a tap that
/// marks opens the small type chooser; its answers show in the readout. Task b107: the callout
/// beside the first box, as during a scan. Task 115: one more made-up candidate the scan keeps hidden, near the top
/// right; taps again and again on it bring up its outline through the real rule (`ScanTapBringUpRule`), and taps
/// again and again where nothing is bring up nothing.
enum ScanOverlayHarness {
    static let launchArgument = "-scanOverlayHarness"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }
    /// Task b107, fix round 1: the first-box hint shows here only when a test asks for it
    /// (`-resetVentBoxHint`, or `-ventBoxHintStored` to read the stored flag), so other tests' pictures
    /// never depend on the order the tests ran in.
    static var startsWithoutHint: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains(VentBoxHint.resetArgument) && !arguments.contains(VentBoxHint.storedFlagArgument)
    }
    static let sureID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000058") ?? UUID()
    static let likelyID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000059") ?? UUID()
    static let hiddenID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000115") ?? UUID()

    /// Task 115: the hidden candidate, from 62 to 78 percent across and 10 to 18 percent down, so a test taps its
    /// middle at (0.70, 0.14) in any orientation.
    static func hidden(in size: CGSize) -> VentHighlight {
        let w = Float(size.width), h = Float(size.height)
        let corners = [SIMD2(w * 0.62, h * 0.10), SIMD2(w * 0.78, h * 0.10), SIMD2(w * 0.78, h * 0.18), SIMD2(w * 0.62, h * 0.18)]
        return VentHighlight(candidateID: hiddenID, screenCorners: corners, center: corners.reduce(SIMD2(0, 0), +) / 4, isMarked: false, style: .likely, opacity: 1)
    }

    static func highlights(in size: CGSize) -> [VentHighlight] {
        let w = Float(size.width), h = Float(size.height)
        func quad(_ x: Float, _ y: Float, _ width: Float, _ height: Float) -> [SIMD2<Float>] {
            [SIMD2(x, y), SIMD2(x + width, y + 6), SIMD2(x + width - 4, y + height), SIMD2(x - 6, y + height - 5)]
        }
        let sure = quad(w * 0.22, h * 0.25, w * 0.30, w * 0.24)
        let likely = quad(w * 0.48, h * 0.55, w * 0.26, w * 0.14)
        func center(_ corners: [SIMD2<Float>]) -> SIMD2<Float> { corners.reduce(SIMD2(0, 0), +) / 4 }
        return [
            VentHighlight(candidateID: sureID, screenCorners: sure, center: center(sure), isMarked: false, style: .sure, opacity: 1),
            VentHighlight(candidateID: likelyID, screenCorners: likely, center: center(likely), isMarked: false, style: .likely,
                          opacity: HVACLikelyCandidateRule.opacity(sightings: 6)),
        ]
    }
}

struct ScanOverlayHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if ScanOverlayHarness.isRequested {
            ScanOverlayHarnessView()
        } else {
            content()
        }
    }
}

private struct ScanOverlayHarnessView: View {
    @State private var marked: [UUID] = []
    @State private var dismissed: [UUID] = []
    /// Design A: the small type chooser, and the answers given in it.
    @State private var chooser: UUID?
    @State private var answers: [UUID: VentAirAnswer] = [:]
    /// Task b107: the callout beside the first box (`-resetVentBoxHint` shows it again).
    @State private var hint = VentBoxHintModel(startsOver: ScanOverlayHarness.startsWithoutHint)
    /// Task 115: the taps where no outline is, and whether they brought up the hidden candidate.
    @State private var offOutlineTaps: [ScanTap] = []
    @State private var broughtUpOutlines = ScanBroughtUpOutlines()
    private var broughtUp: Bool { broughtUpOutlines.ids.contains(ScanOverlayHarness.hiddenID) }
    @State private var repeatedWithNothing = 0
    /// Task 121: the grey stand-in for RoomPlan's capture view, kept across redraws as the scan keeps its one view.
    @State private var standIn = ScanOverlayHarnessStandIn()

    var body: some View {
        // Review 2, finding 2: while something is brought up, redrawn 4 times a second, so its badge waits only while
        // it is quick, as the scan's 15 refreshes a second do.
        TimelineView(.periodic(from: .now, by: broughtUp ? 0.25 : 3600)) { _ in
        GeometryReader { geometry in
            let quiet = broughtUpOutlines.quickIDs(at: ProcessInfo.processInfo.systemUptime)
            let hidden = ScanOverlayHarness.hidden(in: geometry.size)
            let shown = (ScanOverlayHarness.highlights(in: geometry.size) + (broughtUp ? [hidden] : []))
                .filter { !dismissed.contains($0.candidateID) }
                .map { highlight -> VentHighlight in
                    var copy = highlight
                    copy.isMarked = marked.contains(highlight.candidateID)
                    return copy
                }
            ZStack(alignment: .bottom) {
                // Task 115: as RoomPlan's view during the scan, it gets the taps no outline took. Task 121: through the
                // scan's own UIKit recognizer (`RoomPlanView`), never a SwiftUI tap gesture: from iOS 27 a SwiftUI tap
                // on the view behind takes the taps of the badges' buttons in front, which the scan screen never does.
                RoomPlanView(captureView: standIn) { point in
                    let origin = geometry.frame(in: .global).origin
                    tappedOffOutline(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y), hidden: hidden, shown: shown)
                }
                .ignoresSafeArea()
                VentHighlightOverlay(
                    highlights: shown, style: .scan, safeArea: geometry.safeAreaInsets,
                    onDismiss: { id in
                        hint.outlineTouched()
                        dismissed.append(id)
                        marked.removeAll { $0 == id }
                        answers[id] = nil
                        chooser = ScanTypeChooserRule.stillOpen(chooser, shown: shown.map(\.candidateID).filter { $0 != id })
                    },
                    // Review of task 115, M1: the check always takes the mark back.
                    onCheck: { id in apply(ScanBroughtUpOutlines.takeBack(id, marked: marked), for: id) },
                    quietBadges: quiet
                ) { id in
                    // Review of task 115, M1: quick taps on a brought-up outline only keep it.
                    apply(broughtUpOutlines.tap(on: id, marked: marked, at: ProcessInfo.processInfo.systemUptime), for: id)
                }
                .overlay {
                    VentBoxHintCallout(model: hint, highlights: shown, safeArea: geometry.safeAreaInsets, size: geometry.size)
                }
                .overlay {
                    if let id = chooser, let highlight = shown.first(where: { $0.candidateID == id }) {
                        ScanTypeChooser(highlight: highlight, safeArea: geometry.safeAreaInsets, size: geometry.size) { answer in
                            answers[id] = answer
                            chooser = nil
                        } onClose: {
                            chooser = nil
                        }
                    }
                }
                VStack(spacing: 2) {
                Text("chooser=\(chooser == nil ? "closed" : "open") answers=\(answers.values.map(\.rawValue).sorted().joined(separator: "|"))")
                    .font(.caption.monospaced())
                    .padding(6)
                    .background(.black.opacity(0.4))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("harness.chooserReadout")
                Text("quiet=\(quiet.count)")
                    .font(.caption.monospaced())
                    .padding(6)
                    .background(.black.opacity(0.4))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("harness.quietReadout")
                Text("broughtUp=\(broughtUp ? 1 : 0) nothingThere=\(repeatedWithNothing)")
                    .font(.caption.monospaced())
                    .padding(6)
                    .background(.black.opacity(0.4))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("harness.tapReadout")
                Text("marked=\(marked.count) dismissed=\(dismissed.count) shown=\(shown.count)")
                    .font(.caption.monospaced())
                    .padding(6)
                    .background(.black.opacity(0.4))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("harness.readout")
                }
            }
        }
        }
        .ignoresSafeArea()
    }

    /// Task 115: the real rule on the made-up hidden candidate, as `ScanVentHighlights.tapOffOutline` runs it.
    /// As `ScanVentHighlights.apply`: nothing happens when the marks didn't change.
    private func apply(_ marks: [UUID], for id: UUID) {
        hint.outlineTouched()
        guard marks != marked else { return }
        marked = marks
        if !marked.contains(id) { answers[id] = nil }
        chooser = ScanTypeChooserRule.afterTap(on: id, isMarkedNow: marked.contains(id), open: chooser)
    }

    private func tappedOffOutline(at location: CGPoint, hidden: VentHighlight, shown: [VentHighlight]) {
        let point = SIMD2(Float(location.x), Float(location.y))
        let now = ProcessInfo.processInfo.systemUptime
        let options = broughtUp || dismissed.contains(hidden.candidateID) ? [] : [
            ScanTapOption(
                candidateID: hidden.candidateID, screenCorners: hidden.screenCorners, screenCenter: hidden.center,
                roomCenter: SIMD3(0, 0, 0), seenByVentModel: 0, sightings: 5
            ),
        ]
        // Review minor 8 and review 2, minor 5: a tap just beside an outline brought up moments ago only keeps it.
        if let id = ScanTapBringUpRule.haloTap(at: point, among: shown, quick: broughtUpOutlines.quickIDs(at: now), options: options) {
            apply(broughtUpOutlines.keep(id, marked: marked, at: now), for: id)
            return
        }
        let outcome = ScanTapBringUpRule.after(
            ScanTap(time: now, screenPoint: point),
            earlier: offOutlineTaps, options: options
        )
        offOutlineTaps = outcome.taps
        if outcome.broughtUp == hidden.candidateID {
            broughtUpOutlines.bringUp(hidden.candidateID, at: now)
        } else if outcome.repeatedTaps == ScanTapBringUpConstants.tapsNeeded {
            repeatedWithNothing += 1
        }
    }
}

/// Task 121: the grey of the stand-in, top to bottom, as a UIKit view, since it sits where RoomPlan's view does.
final class ScanOverlayHarnessStandIn: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    init() {
        super.init(frame: .zero)
        if let gradient = layer as? CAGradientLayer {
            gradient.colors = [UIColor(white: 0.35, alpha: 1).cgColor, UIColor(white: 0.55, alpha: 1).cgColor]
        }
    }

    required init?(coder: NSCoder) { nil }
}
#endif
