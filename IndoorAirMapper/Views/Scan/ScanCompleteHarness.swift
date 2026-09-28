import SwiftUI
import IndoorAirMapperCore

#if DEBUG
/// UI tests only (`-scanCompleteHarness`): the scan completion screen with several warnings at
/// once, the way a real scan can end, since the simulator cannot scan a room.
enum ScanCompleteHarness {
    static let launchArgument = "-scanCompleteHarness"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }
}

struct ScanCompleteHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if ScanCompleteHarness.isRequested {
            ScrollView {
                ScanCompleteView(
                    warnings: [ScanFlowModel.emptyScanWarning, ScanFlowModel.modelFileWarning],
                    verdict: .suspect,
                    choiceError: nil,
                    searchesForHVAC: true,
                    onContinue: {},
                    onContinueWithChoice: {},
                    onScanAgain: {},
                    onClose: {}
                )
                .frame(maxWidth: .infinity)
            }
        } else {
            content()
        }
    }
}
#endif
