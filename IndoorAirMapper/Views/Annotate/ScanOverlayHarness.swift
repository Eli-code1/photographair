import IndoorAirMapperCore
import SwiftUI

#if DEBUG
/// UI tests only (`-scanOverlayHarness`): the outlines of the scan over a grey stand-in for
/// RoomPlan's view, since the simulator cannot scan a room (task 58). One sure outline (solid) and
/// one likely outline (dashed), each with its badge, driven by the real overlay. The outlines here
/// are made up and placed by hand; nothing is detected, rejected or stored.
enum ScanOverlayHarness {
    static let launchArgument = "-scanOverlayHarness"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }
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
                    onDismiss: { dismissed.append($0) }
                ) { marked = VentHighlightPlanner.toggled(marked, $0) }
                Text("marked=\(marked.count) dismissed=\(dismissed.count) shown=\(shown.count)")
                    .font(.caption.monospaced())
                    .padding(6)
                    .background(.black.opacity(0.4))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("harness.readout")
            }
        }
        .ignoresSafeArea()
    }
}
#endif
