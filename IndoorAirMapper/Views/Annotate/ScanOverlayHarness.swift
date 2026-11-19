import IndoorAirMapperCore
import SwiftUI

#if DEBUG
/// UI tests only (`-scanOverlayHarness`): the outlines of the scan over a grey stand-in for
/// RoomPlan's view, since the simulator cannot scan a room (task 58). One sure outline (solid) and
/// one likely outline (dashed), each with its badge, driven by the real overlay. The outlines here
/// are made up and placed by hand; nothing is detected, rejected or stored. Design A: a tap that
/// marks opens the small type chooser; its answers show in the readout. Task b107: the callout
/// beside the first box, as during a scan.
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

    var body: some View {
        GeometryReader { geometry in
            let shown = ScanOverlayHarness.highlights(in: geometry.size)
                .filter { !dismissed.contains($0.candidateID) }
                .map { highlight -> VentHighlight in
                    var copy = highlight
                    copy.isMarked = marked.contains(highlight.candidateID)
                    return copy
                }
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Color(white: 0.35), Color(white: 0.55)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                VentHighlightOverlay(
                    highlights: shown, style: .scan, safeArea: geometry.safeAreaInsets,
                    onDismiss: { id in
                        hint.outlineTouched()
                        dismissed.append(id)
                        marked.removeAll { $0 == id }
                        answers[id] = nil
                        chooser = ScanTypeChooserRule.stillOpen(chooser, shown: shown.map(\.candidateID).filter { $0 != id })
                    }
                ) { id in
                    hint.outlineTouched()
                    marked = VentHighlightPlanner.toggled(marked, id)
                    if !marked.contains(id) { answers[id] = nil }
                    chooser = ScanTypeChooserRule.afterTap(on: id, isMarkedNow: marked.contains(id), open: chooser)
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
                Text("marked=\(marked.count) dismissed=\(dismissed.count) shown=\(shown.count)")
                    .font(.caption.monospaced())
                    .padding(6)
                    .background(.black.opacity(0.4))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("harness.readout")
                }
            }
        }
        .ignoresSafeArea()
    }
}
#endif
