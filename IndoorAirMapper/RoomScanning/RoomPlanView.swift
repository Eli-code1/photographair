import SwiftUI
import UIKit

/// Shows the capture view of a `RoomCapturing` service inside SwiftUI.
struct RoomPlanView: UIViewRepresentable {
    let captureView: UIView
    /// Task 115: a tap that reached the camera view (no outline or control over it took it), in window points. The
    /// tap still goes on to RoomPlan's view: the recognizer only watches.
    var onTap: ((CGPoint) -> Void)?

    /// The capture view is placed inside a container instead of being returned directly.
    /// SwiftUI may build the representable more than once, and the one RoomCaptureView that is
    /// bound to the shared ARSession must simply move to the newest container.
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        embed(captureView, in: container)
        let recognizer = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        // Review of task 115, minor 7: alongside any gesture RoomPlan's view has, never instead of it.
        recognizer.delegate = context.coordinator
        container.addGestureRecognizer(recognizer)
        context.coordinator.onTap = onTap
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if captureView.superview !== container {
            embed(captureView, in: container)
        }
        context.coordinator.onTap = onTap
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: ((CGPoint) -> Void)?

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            onTap?(recognizer.location(in: nil))
        }
    }

    private func embed(_ view: UIView, in container: UIView) {
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }
}
