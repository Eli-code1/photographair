import IndoorAirMapperCore
import Observation
import simd
import SwiftUI

/// Task b107, ruling 1: the callout beside the first box of a scan, "Boxes show possible vents. Tap
/// one if it's a vent.", with an arrow at the box. When it shows and when it goes is
/// `VentBoxHint`'s; this keeps it, stores that it was seen on this iPad, and runs its clock.
@MainActor
@Observable
final class VentBoxHintModel {
    private(set) var hint: VentBoxHint
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var clock: Task<Void, Never>?
    #if DEBUG
    /// The reset argument forgets the stored flag once per launch, not at every scan.
    private static var didReset = false
    #endif

    init(defaults: UserDefaults = .standard) {
        #if DEBUG
        if !Self.didReset, ProcessInfo.processInfo.arguments.contains(VentBoxHint.resetArgument) {
            defaults.removeObject(forKey: VentBoxHint.storedKey)
            Self.didReset = true
        }
        #endif
        self.defaults = defaults
        hint = VentBoxHint(shownBefore: defaults.bool(forKey: VentBoxHint.storedKey))
    }

    /// The boxes drawn now.
    func update(drawn: [UUID]) {
        var next = hint
        next.update(drawn: drawn)
        if next != hint { hint = next }
    }

    /// The callout came on the screen: stored at once, gone after `VentBoxHint.seconds`.
    func appeared() {
        guard hint.appeared() else { return }
        remember()
        AppLog.record("hvac", "vent box hint shown")
        clock = Task { [weak self] in
            try? await Task.sleep(for: .seconds(VentBoxHint.seconds))
            guard !Task.isCancelled else { return }
            self?.hint.timeUp()
        }
    }

    /// A tap on any box or its X.
    func outlineTouched() {
        guard !hint.isOver else { return }
        hint.outlineTouched()
        clock?.cancel()
        remember()
    }

    private func remember() {
        guard hint.remembersShown else { return }
        defaults.set(true, forKey: VentBoxHint.storedKey)
    }
}

/// Over the boxes of the scan: the callout beside the box it points at, following it as the camera
/// moves (placed again from the box's corners at every refresh, `VentBoxHintLayout`). It takes no
/// touch, so a tap goes to the box or the scan underneath. Not drawn when it cannot fit without
/// covering the box, its X or the screen's own bars.
struct VentBoxHintCallout: View {
    let model: VentBoxHintModel
    let highlights: [VentHighlight]
    var safeArea = EdgeInsets()
    let size: CGSize
    /// The screen's own controls, in this view's points.
    var keptClear: [CGRect] = []

    var body: some View {
        ZStack {
            if model.hint.shows, let id = model.hint.anchorID,
               let highlight = highlights.first(where: { $0.candidateID == id }),
               let placement = placement(for: highlight) {
                bubble(placement)
                    .onAppear { model.appeared() }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .onChange(of: highlights.map(\.candidateID), initial: true) { _, drawn in model.update(drawn: drawn) }
    }

    private func placement(for highlight: VentHighlight) -> VentBoxHintLayout.Placement? {
        let safe = VentHighlightBadgeLayout.ScreenRect(
            minimum: SIMD2(Float(safeArea.leading), Float(safeArea.top)),
            maximum: SIMD2(Float(size.width - safeArea.trailing), Float(size.height - safeArea.bottom))
        )
        let clear = keptClear.map {
            VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(Float($0.minX), Float($0.minY)), maximum: SIMD2(Float($0.maxX), Float($0.maxY)))
        }
        let others = highlights.filter { $0.candidateID != highlight.candidateID }.map { other in
            VentHighlightBadgeLayout.ScreenRect(
                minimum: other.screenCorners.reduce(SIMD2(Float.infinity, .infinity), simd_min),
                maximum: other.screenCorners.reduce(SIMD2(-Float.infinity, -.infinity), simd_max)
            )
        }
        return VentBoxHintLayout.place(
            outline: highlight.screenCorners,
            badgeCenter: VentHighlightBadgeLayout.center(of: highlight, in: safe, keptClear: clear),
            in: safe, keptClear: clear, otherOutlines: others
        )
    }

    private func bubble(_ placement: VentBoxHintLayout.Placement) -> some View {
        let shape = VentBoxHintShape(placement: placement)
        let width = CGFloat(VentBoxHintLayout.width), height = CGFloat(VentBoxHintLayout.height)
        let center = CGPoint(x: CGFloat(placement.center.x), y: CGFloat(placement.center.y))
        return ZStack {
            // Thick material with the text color of the light or dark look: it reads over any
            // camera picture. The teal edge ties it to the boxes.
            shape.fill(.thickMaterial)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                .accessibilityHidden(true)
            shape.stroke(Color.teal, lineWidth: 1.5)
                .accessibilityHidden(true)
            Text(VentBoxHintText.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .frame(width: width, height: height)
                .position(center)
                .accessibilityIdentifier("scan.ventBoxHint")
        }
    }
}

/// The callout's box with its arrow, one outline, so the teal edge runs around the arrow too.
private struct VentBoxHintShape: Shape {
    let placement: VentBoxHintLayout.Placement

    func path(in _: CGRect) -> Path {
        let r = CGRect(
            x: CGFloat(placement.rect.minimum.x), y: CGFloat(placement.rect.minimum.y),
            width: CGFloat(VentBoxHintLayout.width), height: CGFloat(VentBoxHintLayout.height)
        )
        let c = CGFloat(VentBoxHintLayout.cornerRadius)
        let a = CGFloat(VentBoxHintLayout.arrowHalfWidth)
        let tip = CGPoint(x: CGFloat(placement.arrowTip.x), y: CGFloat(placement.arrowTip.y))
        var path = Path()
        path.move(to: CGPoint(x: r.minX + c, y: r.minY))
        if placement.side == .below {
            path.addLine(to: CGPoint(x: tip.x - a, y: r.minY))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: tip.x + a, y: r.minY))
        }
        path.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + c), radius: c)
        if placement.side == .left {
            path.addLine(to: CGPoint(x: r.maxX, y: tip.y - a))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: r.maxX, y: tip.y + a))
        }
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - c, y: r.maxY), radius: c)
        if placement.side == .above {
            path.addLine(to: CGPoint(x: tip.x + a, y: r.maxY))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: tip.x - a, y: r.maxY))
        }
        path.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - c), radius: c)
        if placement.side == .right {
            path.addLine(to: CGPoint(x: r.minX, y: tip.y + a))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: r.minX, y: tip.y - a))
        }
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + c, y: r.minY), radius: c)
        path.closeSubpath()
        return path
    }
}
