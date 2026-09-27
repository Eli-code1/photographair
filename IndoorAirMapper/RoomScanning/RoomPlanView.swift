import SwiftUI
import UIKit

/// Shows the capture view of a `RoomCapturing` service inside SwiftUI.
struct RoomPlanView: UIViewRepresentable {
    let captureView: UIView

    /// The capture view is placed inside a container instead of being returned directly.
    /// SwiftUI may build the representable more than once, and the one RoomCaptureView that is
    /// bound to the shared ARSession must simply move to the newest container.
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        embed(captureView, in: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if captureView.superview !== container {
            embed(captureView, in: container)
        }
    }

    private func embed(_ view: UIView, in container: UIView) {
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }
}
