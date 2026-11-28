import IndoorAirMapperCore
import SwiftUI
import UIKit

/// The live capture with its top bar (spec §13), and the processing state that follows.
/// Design batch B (F4): no standing hint at the bottom; the hints that come when something is
/// missing (walls, floor, look up) stay. Task 109: no countdown, and no minimum time before "Finish Room".
struct ScanCaptureView: View {
    static let processingText = "Processing room scan..."

    let captureView: UIView?
    let isProcessing: Bool
    /// False before the capture has started, and for a short while when the iPad has lost its place.
    let isFinishAllowed: (Date) -> Bool
    let trackingMessage: String?
    /// What the user should know about the capture now, with what to do. Nil for nothing.
    var warning: (Date) -> String? = { _ in nil }
    /// True when the warning is one the user must act on now (the iPad lost its place). Every
    /// other one is a hint in the plain look (task 39).
    var warningIsUrgent: (Date) -> Bool = { _ in false }
    /// What "Finish Room" still needs: what has not been seen yet ("Still missing: the floor.").
    let finishHint: (Date) -> String?
    /// What a tap on "Finish Room" asks first, when something was hardly seen. Nil for nothing.
    var finishQuestion: (Date) -> ScanFinishQuestion? = { _ in nil }
    /// The question is on screen.
    var onFinishQuestion: () -> Void = {}
    /// The answer to the question: true for "Finish Anyway". The receiver finishes the capture.
    var onFinishAnswer: (Bool) -> Void = { _ in }
    /// False only when both Diagnostics switches that save pictures are off (`ScanPrivacyNote`).
    var showsPrivacyNote = true
    /// Task 89: true until RoomPlan says the capture is running (`ScanCameraStart`).
    var isStartingCamera: (Date) -> Bool = { _ in false }
    let onCancel: () -> Void
    let onFinish: () -> Void
    /// Task 115: a tap on the camera picture that no outline or control took, in window points.
    var onCameraTap: ((CGPoint) -> Void)?
    /// Review 1 of task 141, I2: the camera's Look for a Vent at the Center, given only while the vent outlines show.
    var onLookForAVent: (() -> Void)?

    @State private var question: ScanFinishQuestion?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let captureView {
                RoomPlanView(captureView: captureView, onTap: onCameraTap)
                    .ignoresSafeArea()
            }
            // Review 1 of task 141, I2: the camera as one element with its one action, for VoiceOver and Switch
            // Control. It takes no touches; a double tap on it does nothing (it never taps the picture's middle).
            if let onLookForAVent {
                Color.clear
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel(CameraAccessibilityText.cameraLabel)
                    .accessibilityIdentifier("scan.camera")
                    .accessibilityAction {}
                    .accessibilityActions {
                        ForEach(CameraAccessibility.scanActionNames(outlinesShow: true), id: \.self) { name in
                            Button(name, action: onLookForAVent)
                        }
                    }
                    // Build 104: no sort priority, as on the placing screen. Sorted after the buttons, this full screen
                    // element answered touch over Cancel, Finish and the vent badges on iOS 27.
            }
            // Redrawn every second so the hints follow what the iPad has seen.
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let stillMissing = isProcessing ? nil : finishHint(timeline.date)
                VStack(spacing: 12) {
                    // Task 58 fix 1: no vent badge is drawn over the bars and lines of this screen.
                    topBar(isFinishEnabled: !isProcessing && isFinishAllowed(timeline.date))
                        .keptClearOfVentBadges()
                    // A problem of the capture is told while it can still be fixed, not on the
                    // completion screen.
                    if !isProcessing, let warning = warning(timeline.date) {
                        banner(warning, isUrgent: warningIsUrgent(timeline.date))
                            .accessibilityIdentifier("scan.captureWarning")
                            .keptClearOfVentBadges()
                    } else if let trackingMessage {
                        banner(trackingMessage)
                            .accessibilityIdentifier("scan.trackingMessage")
                            .keptClearOfVentBadges()
                    }
                    Spacer()
                    // Task 89: the camera can take seconds to start the first time; the screen says so meanwhile.
                    if !isProcessing, isStartingCamera(timeline.date) {
                        startingIndicator
                        Spacer()
                    }
                    VStack(spacing: 12) {
                        if isProcessing {
                            processingIndicator
                        } else {
                            if let stillMissing {
                                banner(stillMissing)
                                    .accessibilityIdentifier("scan.finishHint")
                            }
                            if showsPrivacyNote {
                                ScanPrivacyLine()
                            }
                        }
                    }
                    .keptClearOfVentBadges()
                }
                .padding()
                // Task 141: VoiceOver hears the line that shows, calmly (`StatusLineAnnouncing`).
                // Review 1 of task 141, m4: the urgent warning (the iPad lost its place) is said again each time it comes back.
                .announcesStatusLine(spokenLine(at: timeline.date, stillMissing: stillMissing),
                                     repeatsWhenBack: !isProcessing && warning(timeline.date) != nil && warningIsUrgent(timeline.date))
            }
        }
        // "Finish Room" is never off for something that was hardly seen. It says what it is,
        // and the user decides.
        .alert(
            question?.title ?? "",
            isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
            presenting: question
        ) { asked in
            Button(asked.keepScanningTitle, role: .cancel) { onFinishAnswer(false) }
                .accessibilityIdentifier("scan.finishQuestion.keepScanning")
            Button(asked.finishAnywayTitle) { onFinishAnswer(true) }
                .accessibilityIdentifier("scan.finishQuestion.finishAnyway")
        } message: { asked in
            Text(asked.advice)
        }
    }

    /// The one line VoiceOver hears: the warning or the line at the top first, then the camera starting, then what
    /// Finish Room still needs.
    private func spokenLine(at date: Date, stillMissing: String?) -> String? {
        if isProcessing { return Self.processingText }
        if let warning = warning(date) { return warning }
        if let trackingMessage { return trackingMessage }
        if isStartingCamera(date) { return ScanCameraStart.text }
        return stillMissing
    }

    private func finishTapped() {
        guard let asked = finishQuestion(Date()) else {
            onFinish()
            return
        }
        question = asked
        onFinishQuestion()
    }

    private func topBar(isFinishEnabled: Bool) -> some View {
        HStack {
            // Cancel works during the whole capture. It promises that the room stays unchanged,
            // which is no longer true once the finished scan is being saved.
            Button("Cancel", role: .cancel, action: onCancel)
                .disabled(isProcessing)
                .accessibilityIdentifier("scan.cancelButton")
            Spacer()
            Button("Finish Room", action: finishTapped)
                .fontWeight(.semibold)
                .disabled(!isFinishEnabled)
                .accessibilityIdentifier("scan.finishButton")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .background(.clear)
        .tint(.white)
    }

    private var startingIndicator: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.white)
            Text(ScanCameraStart.text)
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.black.opacity(0.6), in: Capsule())
        .accessibilityIdentifier("scan.cameraStartingIndicator")
    }

    private var processingIndicator: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.white)
            Text(Self.processingText)
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.black.opacity(0.6), in: Capsule())
        .accessibilityIdentifier("scan.processingIndicator")
    }

    private func banner(_ text: String, isUrgent: Bool = false) -> some View {
        Text(text)
            .font(isUrgent ? .headline : .subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(isUrgent ? .black : .white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(isUrgent ? AnyShapeStyle(.yellow) : AnyShapeStyle(.black.opacity(0.6)), in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    ScanCaptureView(
        captureView: nil,
        isProcessing: false,
        isFinishAllowed: { _ in true },
        trackingMessage: nil,
        finishHint: { _ in ScanCaptureAdvice.finishHint(for: [.wallsMissing, .floorMissing]) },
        onCancel: {},
        onFinish: {}
    )
}
