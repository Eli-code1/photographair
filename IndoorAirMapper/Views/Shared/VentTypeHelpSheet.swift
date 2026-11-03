import IndoorAirMapperCore
import SwiftUI

/// A small "How to Tell" button for every place where a vent type is chosen. It owns its own
/// sheet state, so embedding it never touches the presenting screen's state.
struct VentTypeHelpButton: View {
    @State private var isShowingHelp = false

    var body: some View {
        Button {
            isShowingHelp = true
        } label: {
            Label(VentTypeHelp.buttonTitle, systemImage: "questionmark.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("ventHelp.button")
        .sheet(isPresented: $isShowingHelp) { VentTypeHelpSheet() }
    }
}

/// Explains each vent type with checks a person can do in the room. Static text only.
struct VentTypeHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                // Help to read, nothing to tap: on the screen's background.
                Section {
                    Group {
                        Text(VentTypeHelp.intro)
                        Text(VentTypeHelp.tissueTest)
                    }
                    .plainLine()
                }
                ForEach(VentTypeHelp.entries) { entry in
                    Section(entry.title) {
                        HStack(alignment: .top, spacing: 16) {
                            VentAirDirectionDrawing(direction: entry.airDirection)
                                .frame(width: 88, height: 72)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.whatItDoes).font(.headline)
                                Text(entry.whatYouCanCheck).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ventHelp.entry.\(entry.type.rawValue)")
                        .plainLine()
                    }
                }
                Section {
                    Group {
                        Label(VentTypeHelp.returnOrExhaust, systemImage: "building.2")
                        Label(VentTypeHelp.systemOff, systemImage: "power")
                        Label(VentTypeHelp.notSure, systemImage: "checkmark.circle")
                    }
                    .plainLine()
                }
            }
            .accessibilityIdentifier("ventHelp.sheet")
            .navigationTitle(VentTypeHelp.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("ventHelp.doneButton")
                }
            }
        }
    }
}

/// A grille (a box with slats) with arrows showing which way the air goes. Shapes only.
struct VentAirDirectionDrawing: View {
    let direction: VentTypeHelp.AirDirection

    var body: some View {
        Canvas { context, size in
            let grille = CGRect(x: 0, y: size.height * 0.2, width: size.width * 0.28, height: size.height * 0.6)
            context.stroke(Path(roundedRect: grille, cornerRadius: 3), with: .color(.primary), lineWidth: 2)
            for index in 1...4 {
                let y = grille.minY + grille.height * CGFloat(index) / 5
                var slat = Path()
                slat.move(to: CGPoint(x: grille.minX + 4, y: y))
                slat.addLine(to: CGPoint(x: grille.maxX - 4, y: y))
                context.stroke(slat, with: .color(.secondary), lineWidth: 1.5)
            }
            let color = Color.accentColor
            let near = grille.maxX + 8
            let far = size.width - 4
            let rows = [size.height * 0.32, size.height * 0.5, size.height * 0.68]
            switch direction {
            case .outOfGrille:
                for y in rows { context.stroke(arrow(from: CGPoint(x: near, y: y), to: CGPoint(x: far, y: y)), with: .color(color), lineWidth: 2) }
            case .intoGrille:
                for y in rows { context.stroke(arrow(from: CGPoint(x: far, y: y), to: CGPoint(x: near, y: y)), with: .color(color), lineWidth: 2) }
            case .intoGrilleAndOutside:
                for y in rows { context.stroke(arrow(from: CGPoint(x: far, y: y), to: CGPoint(x: near, y: y)), with: .color(color), lineWidth: 2) }
                // Behind the grille the air leaves the building: an arrow up and away from the box.
                let top = CGPoint(x: grille.midX, y: 2)
                context.stroke(arrow(from: CGPoint(x: grille.midX, y: grille.minY - 2), to: top), with: .color(color), lineWidth: 2)
            case .notKnown:
                context.draw(Text("?").font(.title.bold()).foregroundStyle(color), at: CGPoint(x: (near + far) / 2, y: size.height / 2))
            }
        }
    }

    private func arrow(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength: CGFloat = 7
        for offset in [CGFloat.pi * 0.8, -CGFloat.pi * 0.8] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + headLength * cos(angle + offset), y: end.y + headLength * sin(angle + offset)))
        }
        return path
    }
}
