import IndoorAirMapperCore
import Observation
import simd
import SwiftUI

/// Task b107, ruling 1: the callout beside the first box of a scan, "Boxes show possible vents. Tap
/// one if it's a vent.", with an arrow at the box. When it shows and when it goes is
/// `VentBoxHint`'s; this keeps it, runs its clock while it is on the screen, and stores that it was
/// seen on this iPad. Fix round 1 (review finding 1): only the seconds on the screen count, and the
/// flag is stored once it was readable (or a box was tapped while it showed).
@MainActor
@Observable
final class VentBoxHintModel {
    private(set) var hint: VentBoxHint
    /// Where it sat the refresh before, so it keeps its side while that still fits (review finding 7).
    @ObservationIgnored var lastPlacement: VentBoxHintLayout.Placement?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var clock: Task<Void, Never>?
    /// How often the seconds on the screen are added up while it shows.
    private static let tickInterval: Duration = .milliseconds(250)
    #if DEBUG
    /// The reset argument forgets the stored flag once per launch, not at every scan.
    private static var didReset = false
    #endif

    /// `startsOver`: the overlay harness of the UI tests starts with the hint gone unless a test asks
    /// for it (review finding 8), so no other test depends on the order the tests ran in.
    init(defaults: UserDefaults = .standard, startsOver: Bool = false) {
        #if DEBUG
        if !Self.didReset, ProcessInfo.processInfo.arguments.contains(VentBoxHint.resetArgument) {
            defaults.removeObject(forKey: VentBoxHint.storedKey)
            Self.didReset = true
        }
        #endif
        self.defaults = defaults
        hint = VentBoxHint(shownBefore: startsOver || defaults.bool(forKey: VentBoxHint.storedKey))
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// The boxes drawn now.
    func update(drawn: [UUID]) {
        var next = hint
        next.update(drawn: drawn)
        if next != hint { hint = next }
    }

    /// The callout came on the screen: its seconds count from now until it leaves.
    func appeared() {
        guard !hint.isOver else { return }
        hint.appeared(at: Self.now)
        AppLog.record("hvac", "vent box hint on the screen")
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tickInterval)
                guard !Task.isCancelled, let self else { return }
                self.hint.tick(at: Self.now)
                self.remember()
                if self.hint.isOver { return }
            }
        }
    }

    /// The callout left the screen: its box left the picture, or it didn't fit for a moment.
    func disappeared() {
        clock?.cancel()
        clock = nil
        hint.disappeared(at: Self.now)
        remember()
    }

    /// A tap on any box or its X.
    func outlineTouched() {
        guard !hint.isOver else { return }
        clock?.cancel()
        clock = nil
        hint.outlineTouched(at: Self.now)
        remember()
    }

    private func remember() {
        guard hint.isSeen, !defaults.bool(forKey: VentBoxHint.storedKey) else { return }
        defaults.set(true, forKey: VentBoxHint.storedKey)
        AppLog.record("hvac", "vent box hint seen")
    }
}

/// Over the boxes of the scan: the callout beside the box it points at, following it as the camera
/// moves (placed again from the box's corners at every refresh, `VentBoxHintLayout`). It takes no
/// touch, so a tap goes to the box or the scan underneath. When it can't fit beside its box without
/// covering the box, its X or the screen's own bars, it sits beside another box drawn where it fits
/// (review finding 5), or isn't drawn that moment.
struct VentBoxHintCallout: View {
    let model: VentBoxHintModel
    let highlights: [VentHighlight]
    var safeArea = EdgeInsets()
    let size: CGSize
    /// The screen's own controls, in this view's points.
    var keptClear: [CGRect] = []

    var body: some View {
        ZStack {
            if model.hint.shows, let placement = placement() {
                bubble(placement)
                    .onAppear { model.appeared() }
                    .onDisappear { model.disappeared() }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .onChange(of: highlights.map(\.candidateID), initial: true) { _, drawn in model.update(drawn: drawn) }
    }

    /// Beside the box it points at, else beside the first other box where it fits.
    private func placement() -> VentBoxHintLayout.Placement? {
        guard let anchorID = model.hint.anchorID else { return nil }
        let ordered = highlights.filter { $0.candidateID == anchorID } + highlights.filter { $0.candidateID != anchorID }
        for highlight in ordered {
            if let placement = placement(for: highlight) {
                model.lastPlacement = placement
                return placement
            }
        }
        return nil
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
            in: safe, keptClear: clear, otherOutlines: others, previous: model.lastPlacement
        )
    }

    /// Framed to the callout and its arrow only (review finding 6), so the material and the shadow
    /// cover about 250 by 74 points, not the whole camera picture.
    private func bubble(_ placement: VentBoxHintLayout.Placement) -> some View {
        let footprint = placement.footprint
        let origin = CGPoint(x: CGFloat(footprint.minimum.x), y: CGFloat(footprint.minimum.y))
        let frameSize = CGSize(width: CGFloat(footprint.maximum.x - footprint.minimum.x), height: CGFloat(footprint.maximum.y - footprint.minimum.y))
        let shape = VentBoxHintShape(placement: placement, origin: origin)
        let textOffset = CGSize(width: CGFloat(placement.rect.minimum.x) - origin.x, height: CGFloat(placement.rect.minimum.y) - origin.y)
        return ZStack(alignment: .topLeading) {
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
                .frame(width: CGFloat(VentBoxHintLayout.width), height: CGFloat(VentBoxHintLayout.height))
                .accessibilityIdentifier("scan.ventBoxHint")
                .padding(EdgeInsets(top: textOffset.height, leading: textOffset.width, bottom: 0, trailing: 0))
        }
        .frame(width: frameSize.width, height: frameSize.height, alignment: .topLeading)
        .position(x: origin.x + frameSize.width / 2, y: origin.y + frameSize.height / 2)
    }
}

/// The callout's box with its arrow, one outline, so the teal edge runs around the arrow too. Drawn
/// in the callout's own frame, whose top left corner is `origin` on the screen.
private struct VentBoxHintShape: Shape {
    let placement: VentBoxHintLayout.Placement
    let origin: CGPoint

    func path(in _: CGRect) -> Path {
        let r = CGRect(
            x: CGFloat(placement.rect.minimum.x) - origin.x, y: CGFloat(placement.rect.minimum.y) - origin.y,
            width: CGFloat(VentBoxHintLayout.width), height: CGFloat(VentBoxHintLayout.height)
        )
        let c = CGFloat(VentBoxHintLayout.cornerRadius)
        let a = CGFloat(VentBoxHintLayout.arrowHalfWidth)
        let tip = CGPoint(x: CGFloat(placement.arrowTip.x) - origin.x, y: CGFloat(placement.arrowTip.y) - origin.y)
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
