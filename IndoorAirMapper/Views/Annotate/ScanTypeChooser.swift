import IndoorAirMapperCore
import SwiftUI

/// Design batch A, point 4 (review D, change 22): the small type chooser over the camera picture
/// during the scan, near the outline that was just marked. The same three tiles as the type
/// question and a close X. Plain SwiftUI over RoomPlan's view: no sheet, nothing that stops the
/// scan, no model asked. Where it sits is `ScanTypeChooserRule.center`.
struct ScanTypeChooser: View {
    let highlight: VentHighlight
    var safeArea = EdgeInsets()
    let size: CGSize
    let onAnswer: (VentAirAnswer) -> Void
    let onClose: () -> Void

    var body: some View {
        let corners = highlight.screenCorners
        let minimum = corners.reduce(SIMD2<Float>(.infinity, .infinity)) { SIMD2(min($0.x, $1.x), min($0.y, $1.y)) }
        let maximum = corners.reduce(SIMD2<Float>(-.infinity, -.infinity)) { SIMD2(max($0.x, $1.x), max($0.y, $1.y)) }
        let safe = VentHighlightBadgeLayout.ScreenRect(
            minimum: SIMD2(Float(safeArea.leading), Float(safeArea.top)),
            maximum: SIMD2(Float(size.width - safeArea.trailing), Float(size.height - safeArea.bottom))
        )
        let center = ScanTypeChooserRule.center(outlineMinimum: minimum, outlineMaximum: maximum, in: safe)
        HStack(spacing: CGFloat(ScanTypeChooserRule.spacing)) {
            ForEach(ScanTypeChooserRule.tiles, id: \.self) { answer in
                Button { onAnswer(answer) } label: {
                    VStack(spacing: 4) {
                        VentAirPicture(answer: answer)
                            .scaleEffect(0.55)
                            .frame(height: 36)
                        Text(VentAirQuestionText.title(answer))
                            .font(.caption2.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(.primary)
                    }
                    .frame(width: CGFloat(ScanTypeChooserRule.tileSide), height: CGFloat(ScanTypeChooserRule.tileSide))
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(VentAirQuestionText.title(answer))
                .accessibilityIdentifier("scanChooser.answer.\(answer.rawValue)")
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: CGFloat(ScanTypeChooserRule.closeSide), height: CGFloat(ScanTypeChooserRule.closeSide))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ScanTypeChooserRule.closeLabel)
            .accessibilityIdentifier("scanChooser.close")
        }
        .padding(CGFloat(ScanTypeChooserRule.padding))
        .frame(width: CGFloat(ScanTypeChooserRule.width), height: CGFloat(ScanTypeChooserRule.height))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .position(x: CGFloat(center.x), y: CGFloat(center.y))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(VentAirQuestionText.question)
        .accessibilityIdentifier("scanChooser")
    }
}
