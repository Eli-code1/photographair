#if DEBUG
import SwiftUI
import UIKit

/// The full-screen floor plan editor for the camera-only scan's room (docs/superpowers/specs/2026-12-14-floor-plan-
/// editing-design.md). It draws an `RGBPlan`, finds what a touch is on, and calls the plan's own edits; every rule
/// lives in RGBPlanEdit.swift. Touches follow Polycam's and magicplan's editors: tap to select (a panel shows the
/// thing's values), drag to move, blue handles to size and turn, tap a length to type it.
struct LocalRGBPlanEditor: View {
    let scanPlan: RGBPlan
    let done: (RGBPlan?) -> Void

    @StateObject private var history: PlanHistory
    @Environment(\.undoManager) private var undoManager
    @State private var selection: Selection?
    @State private var zoom: Double = 1
    @State private var zoomAtStart: Double?
    @State private var pan: CGSize = .zero
    @State private var drag: DragState?
    @State private var guide: Guide?
    @State private var adding: String?  // "door" or "window" while waiting for a wall tap
    @State private var number: NumberEdit?
    @State private var askUnlock: [Int]?
    @State private var lastTap: SIMD2<Double>?
    /// The plan's scale and middle are fixed when the editor opens, so the room never jumps while you drag.
    private let base: (scale: Double, middle: SIMD2<Double>)

    init(plan: RGBPlan, scanPlan: RGBPlan, done: @escaping (RGBPlan?) -> Void) {
        self.scanPlan = scanPlan
        self.done = done
        _history = StateObject(wrappedValue: PlanHistory(plan))
        let all = plan.corners + scanPlan.corners
        let lo = SIMD2(all.map(\.x).min() ?? 0, all.map(\.y).min() ?? 0)
        let hi = SIMD2(all.map(\.x).max() ?? 1, all.map(\.y).max() ?? 1)
        base = (1 / max(hi.x - lo.x, hi.y - lo.y, 1), (lo + hi) / 2)
    }

    enum Selection: Equatable { case wall(Int), corner(Int), piece(Int), gap(Int) }

    private enum Grab { case wall(Int), corner(Int), piece(Int), pieceCorner(Int, SIMD2<Double>), pieceTurn(Int),
                        gap(Int), gapEnd(Int, Double), pan }

    private struct DragState {
        var grab: Grab
        var before: RGBPlan
        var panBefore: CGSize
    }

    private struct Guide { var a: SIMD2<Double>, b: SIMD2<Double> }

    struct NumberEdit: Identifiable {
        let id = UUID()
        var title: String
        var value: Double
        var apply: (Double) -> Void
    }

    private var plan: RGBPlan { history.plan }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    canvas(geo.size)
                }
                panel
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
            }
            .navigationTitle("Edit Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finish(nil) } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Reset to Scan") { change { $0 = scanPlan }; selection = nil }
                        .disabled(plan == scanPlan)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { history.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(!history.canUndo)
                    Button { history.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                        .disabled(!history.canRedo)
                    Spacer()
                    Menu {
                        Button("Furniture") { addFurniture() }
                        Button("Door") { adding = "door"; selection = nil }
                        Button("Window") { adding = "window"; selection = nil }
                    } label: { Label("Add", systemImage: "plus") }
                    Spacer()
                    Button("Done") { finish(history.plan) }.bold()
                }
            }
            .onAppear { history.undoManager = undoManager }
            .sheet(item: $number) { n in NumberSheet(edit: n) }
            .alert("Unlock Length?", isPresented: Binding(get: { askUnlock != nil }, set: { if !$0 { askUnlock = nil } })) {
                Button("Unlock") {
                    if let ws = askUnlock { change { for w in ws { $0.locked.remove(w) } } }
                    askUnlock = nil
                }
                Button("Cancel", role: .cancel) { askUnlock = nil }
            } message: {
                Text("Moving this wall changes a length you set.")
            }
        }
    }

    private func finish(_ p: RGBPlan?) {
        history.forget()
        done(p)
    }

    // MARK: - the panel

    @ViewBuilder private var panel: some View {
        if let adding {
            Text("Tap the wall for the \(adding).").foregroundStyle(.secondary)
        } else {
            switch selection {
            case .wall(let i) where i < plan.count:
                HStack {
                    lengthButton("Wall", plan.length(i), locked: plan.locked.contains(i)) { setLength(i) }
                    Spacer()
                    if isStep(i) {
                        Button("Remove Step") { change { _ = $0.removeStep(i) }; selection = nil }
                    }
                    Button("Split Wall") {
                        let at = lastTap ?? plan.point(i, plan.length(i) / 2)
                        var mid: Int?
                        change { mid = $0.splitWall(i, at: at) }
                        if let mid { selection = .wall(mid) }
                    }
                    .disabled(plan.length(i) < 0.3)
                }
                .buttonStyle(.bordered)
            case .corner:
                Text("Drag the corner to move both walls.").foregroundStyle(.secondary)
            case .piece(let k) where k < plan.pieces.count:
                let pc = plan.pieces[k]
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("Kind", selection: Binding(get: { pc.kind }, set: { v in change { $0.setKind(k, v) } })) {
                            ForEach(Self.kinds, id: \.self) { Text(Self.name(of: $0)).tag($0) }
                        }
                        Spacer()
                        Button("Duplicate") { var c = 0; change { c = $0.duplicatePiece(k) }; selection = .piece(c) }
                        Button("Delete", role: .destructive) { change { $0.pieces.remove(at: k) }; selection = nil }
                    }
                    HStack {
                        lengthButton("Width", pc.width) {
                            ask("Width", pc.width) { v in change { $0.resizePiece(k, width: v, depth: $0.pieces[k].depth) } }
                        }
                        lengthButton("Depth", pc.depth) {
                            ask("Depth", pc.depth) { v in change { $0.resizePiece(k, width: $0.pieces[k].width, depth: v) } }
                        }
                        lengthButton("Height", pc.top - pc.bottom) {
                            ask("Height", pc.top - pc.bottom) { v in change { $0.pieces[k].top = $0.pieces[k].bottom + max(0.05, v) } }
                        }
                    }
                }
                .buttonStyle(.bordered)
            case .gap(let k) where k < plan.gaps.count:
                let g = plan.gaps[k]
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("Kind", selection: Binding(get: { g.kind }, set: { v in change { $0.gaps[k].kind = v } })) {
                            Text("Door").tag("door")
                            Text("Window").tag("window")
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)
                        Spacer()
                        Button("Duplicate") {
                            var c: Int?
                            change { c = $0.duplicateGap(k) }
                            if let c { selection = .gap(c) }
                        }
                        .disabled({ var q = plan; return q.duplicateGap(k) == nil }())
                        Button("Delete", role: .destructive) { change { $0.gaps.remove(at: k) }; selection = nil }
                    }
                    HStack {
                        lengthButton("Width", g.width) { ask("Width", g.width) { v in change { $0.setGapWidth(k, v) } } }
                        lengthButton("Height", g.top - g.bottom) {
                            ask("Height", g.top - g.bottom) { v in change { $0.setGapHeight(k, v) } }
                        }
                        if g.kind == "window" {
                            lengthButton("Off the floor", g.bottom - plan.floor) {
                                ask("Height Off the Floor", g.bottom - plan.floor) { v in
                                    change {
                                        let h = $0.gaps[k].top - $0.gaps[k].bottom
                                        $0.gaps[k].bottom = $0.floor + max(0, v)
                                        $0.gaps[k].top = $0.gaps[k].bottom + h
                                    }
                                }
                            }
                        }
                    }
                }
                .buttonStyle(.bordered)
            default:
                HStack {
                    lengthButton("Ceiling height", plan.height) {
                        ask("Set Height", plan.height) { v in change { $0.height = min(max(v, 1.8), 6) } }
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Text(String(format: "%.1f m²", plan.area)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    private func lengthButton(_ label: String, _ v: Double, locked: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label).foregroundStyle(.secondary)
                Text(String(format: "%.2f m", v)).monospacedDigit()
                if locked { Image(systemName: "lock.fill").font(.caption).accessibilityLabel("Locked") }
            }
        }
    }

    private func ask(_ title: String, _ v: Double, apply: @escaping (Double) -> Void) {
        number = NumberEdit(title: title, value: v, apply: apply)
    }

    private func setLength(_ i: Int) {
        ask("Set Length", plan.length(i)) { v in change { _ = $0.setLength(i, v) } }
    }

    /// A wall is the middle of a step when the walls two along on each side line up.
    private func isStep(_ i: Int) -> Bool {
        guard plan.count >= 6 else { return false }
        let a = plan.prev(plan.prev(i)), b = plan.next(plan.next(i))
        return plan.axes[a] == plan.axes[b] && abs(plan.position(a) - plan.position(b)) < 0.01
    }

    static let kinds = ["storage", "table", "bed", "chair", "sofa", "toilet", "sink", "refrigerator", "oven",
                        "television", "stairs", "object"]
    static func name(of kind: String) -> String { kind == "object" || kind.isEmpty ? "Other" : kind.capitalized }

    private func addFurniture() {
        adding = nil
        var k = 0
        change { k = $0.addPiece(kind: "object", at: $0.corners.reduce(SIMD2<Double>(0, 0), +) / Double(max($0.count, 1))) }
        selection = .piece(k)
    }

    /// One undoable change.
    private func change(_ edit: (inout RGBPlan) -> Void) {
        let before = history.plan
        edit(&history.plan)
        history.commit(before: before)
    }

    // MARK: - drawing

    private struct Transform {
        var s: Double, centre: CGPoint, middle: SIMD2<Double>
        func screen(_ p: SIMD2<Double>) -> CGPoint {
            CGPoint(x: centre.x + (p.x - middle.x) * s, y: centre.y - (p.y - middle.y) * s)
        }
        func room(_ q: CGPoint) -> SIMD2<Double> {
            SIMD2(middle.x + (q.x - centre.x) / s, middle.y - (q.y - centre.y) / s)
        }
        /// A screen movement as a room movement.
        func delta(_ t: CGSize) -> SIMD2<Double> { SIMD2(t.width / s, -t.height / s) }
    }

    private func transform(_ size: CGSize) -> Transform {
        let s = base.scale * min(size.width, size.height) * 0.8 * zoom
        return Transform(s: s, centre: CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height),
                         middle: base.middle)
    }

    private func canvas(_ size: CGSize) -> some View {
        let t = transform(size)
        let p = plan
        return Canvas { ctx, _ in
            // The floor.
            var room = Path()
            room.addLines(p.corners.map(t.screen))
            room.closeSubpath()
            ctx.fill(room, with: .color(.accentColor.opacity(0.10)))
            // Furniture under the walls.
            for (k, pc) in p.pieces.enumerated() {
                let sel = selection == .piece(k)
                let box = Path { path in path.addLines(Self.boxCorners(pc).map(t.screen)); path.closeSubpath() }
                ctx.fill(box, with: .color(.secondary.opacity(0.18)))
                ctx.stroke(box, with: .color(sel ? .blue : .secondary), lineWidth: sel ? 2.5 : 1.5)
                ctx.draw(Text(Self.name(of: pc.kind)).font(.caption2).foregroundStyle(.secondary), at: t.screen(pc.centre))
            }
            // Walls, with their lengths outside the room.
            let middle = p.corners.reduce(SIMD2<Double>(0, 0), +) / Double(max(p.count, 1))
            for i in 0..<p.count {
                let (a, b) = p.ends(i)
                let sel = selection == .wall(i)
                ctx.stroke(Path { $0.move(to: t.screen(a)); $0.addLine(to: t.screen(b)) },
                           with: .color(sel ? .blue : .primary),
                           style: StrokeStyle(lineWidth: PlanDrawing.wallWidth(t.s), lineCap: .square))
                if p.length(i) >= 0.25 {
                    let m = (a + b) / 2
                    var out = p.axes[i] == 0 ? SIMD2(1.0, 0) : SIMD2(0, 1.0)
                    if ((m - middle) * out).sum() < 0 { out = -out }
                    let off = 12 + PlanDrawing.wallWidth(t.s) / 2
                    let at = t.screen(m), q = CGPoint(x: at.x + out.x * off, y: at.y - out.y * off)
                    let len = String(format: "%.2f m", p.length(i))
                    let label = p.locked.contains(i) ? Text("\(Image(systemName: "lock.fill")) \(len)") : Text(len)
                    ctx.draw(label.font(.caption2).monospacedDigit()
                        .foregroundStyle(sel ? Color.blue : Color.primary), at: q)
                }
            }
            // Doors and windows over the walls, drawn as floor plans draw them.
            for (k, g) in p.gaps.enumerated() {
                let a = p.point(g.wall, g.along - g.width / 2), b = p.point(g.wall, g.along + g.width / 2)
                PlanDrawing.opening(&ctx, kind: g.kind, a: a, b: b, roomMiddle: middle, s: t.s, map: t.screen,
                                    selected: selection == .gap(k))
            }
            // Corners.
            for k in 0..<p.count {
                let q = t.screen(p.corners[k]), sel = selection == .corner(k)
                let r: CGFloat = sel ? 8 : 3.5
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)),
                         with: .color(sel ? .blue : .primary))
            }
            // Handles of the selection.
            for h in handles(p, t) { Self.drawHandle(&ctx, h.at, turn: h.turn) }
            // The guide line while something lines up.
            if let guide {
                let a = guide.a + (guide.a - guide.b) * 20, b = guide.b + (guide.b - guide.a) * 20
                ctx.stroke(Path { $0.move(to: t.screen(a)); $0.addLine(to: t.screen(b)) },
                           with: .color(.blue.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
            }
        }
        .contentShape(Rectangle())
        .gesture(dragGesture(t))
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                // A pinch never moves what the first finger was on.
                if zoomAtStart == nil, let ds = drag {
                    history.plan = ds.before
                    guide = nil
                    drag = DragState(grab: .pan, before: ds.before, panBefore: pan)
                }
                let z0 = zoomAtStart ?? zoom
                zoomAtStart = z0
                zoom = min(max(z0 * v.magnification, 0.5), 8)
            }
            .onEnded { _ in zoomAtStart = nil })
        .accessibilityLabel("Floor plan")
        .accessibilityHint("Tap a wall, corner, piece of furniture, door or window to change it.")
    }

    /// The four corners of a piece, turned.
    static func boxCorners(_ pc: RGBPlan.Piece) -> [SIMD2<Double>] { RGBPlan.corners(of: pc) }

    private struct Handle { var at: CGPoint, grab: Grab, turn: Bool }

    private func handles(_ p: RGBPlan, _ t: Transform) -> [Handle] {
        switch selection {
        case .piece(let k) where k < p.pieces.count:
            let pc = p.pieces[k]
            let cs = Self.boxCorners(pc)
            let signs = [SIMD2(-1.0, -1.0), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
            var h = zip(cs, signs).map { Handle(at: t.screen($0), grab: .pieceCorner(k, $1), turn: false) }
            // The turn handle 30 points beyond the middle of the piece's far side.
            let top = (cs[2] + cs[3]) / 2, dir = top - pc.centre
            let len = (dir * dir).sum().squareRoot()
            let at = top + (len > 0 ? dir / len : SIMD2(0, 1)) * (30 / t.s)
            h.append(Handle(at: t.screen(at), grab: .pieceTurn(k), turn: true))
            return h
        case .gap(let k) where k < p.gaps.count:
            let g = p.gaps[k]
            return [-1.0, 1.0].map { e in
                Handle(at: t.screen(p.point(g.wall, g.along + e * g.width / 2)), grab: .gapEnd(k, e), turn: false)
            }
        default:
            return []
        }
    }

    private static func drawHandle(_ ctx: inout GraphicsContext, _ q: CGPoint, turn: Bool) {
        let r: CGFloat = turn ? 10 : 7
        let rect = CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)
        ctx.fill(Path(ellipseIn: rect), with: .color(.white))
        ctx.stroke(Path(ellipseIn: rect), with: .color(.blue), lineWidth: 2)
        if turn {
            ctx.draw(Image(systemName: "arrow.clockwise").resizable(), in: rect.insetBy(dx: 4, dy: 4))
        }
    }

    // MARK: - touches

    /// The nearest thing within 22 points of a touch: the selection's handles first, then doors and windows,
    /// corners, walls, and furniture.
    private func hit(_ q: CGPoint, _ t: Transform) -> (Grab, Selection?)? {
        let p = plan
        func d(_ a: CGPoint) -> Double { hypot(a.x - q.x, a.y - q.y) }
        func segment(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
            let A = t.screen(a), B = t.screen(b)
            let ab = CGPoint(x: B.x - A.x, y: B.y - A.y), l2 = ab.x * ab.x + ab.y * ab.y
            let u = l2 > 0 ? min(max(((q.x - A.x) * ab.x + (q.y - A.y) * ab.y) / l2, 0), 1) : 0
            return d(CGPoint(x: A.x + ab.x * u, y: A.y + ab.y * u))
        }
        let reach = 22.0
        if let h = handles(p, t).min(by: { d($0.at) < d($1.at) }), d(h.at) <= reach { return (h.grab, selection) }
        var best: (Double, Grab, Selection)?
        func consider(_ dist: Double, _ g: Grab, _ s: Selection) {
            if dist <= reach, best == nil || dist < best!.0 - 1 { best = (dist, g, s) }
        }
        for (k, g) in p.gaps.enumerated() {
            consider(segment(p.point(g.wall, g.along - g.width / 2), p.point(g.wall, g.along + g.width / 2)) - 4,
                     .gap(k), .gap(k))
        }
        for k in 0..<p.count { consider(d(t.screen(p.corners[k])) - 6, .corner(k), .corner(k)) }
        for i in 0..<p.count { let (a, b) = p.ends(i); consider(segment(a, b), .wall(i), .wall(i)) }
        if let best { return (best.1, best.2) }
        // Furniture: inside the box (the last drawn is on top).
        let r = t.room(q)
        for (k, pc) in p.pieces.enumerated().reversed() {
            let l = r - pc.centre, c = cos(-pc.turn), s = sin(-pc.turn)
            let u = SIMD2(l.x * c - l.y * s, l.x * s + l.y * c)
            if abs(u.x) <= pc.width / 2 + 0.05, abs(u.y) <= pc.depth / 2 + 0.05 { return (.piece(k), .piece(k)) }
        }
        return nil
    }

    private func dragGesture(_ t: Transform) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if drag == nil {
                    drag = DragState(grab: hit(v.startLocation, t)?.0 ?? .pan, before: plan, panBefore: pan)
                }
                guard zoomAtStart == nil, let ds = drag, hypot(v.translation.width, v.translation.height) > 4 else { return }
                let fast = hypot(v.velocity.width, v.velocity.height) > 400
                apply(ds, t.delta(v.translation), at: t.room(v.location), fast: fast, translation: v.translation)
            }
            .onEnded { v in
                let ds = drag
                drag = nil
                guide = nil
                if zoomAtStart == nil, hypot(v.translation.width, v.translation.height) <= 4 {
                    tap(v.location, t)
                    return
                }
                if let ds, history.plan != ds.before { history.commit(before: ds.before) }
            }
    }

    private func tap(_ q: CGPoint, _ t: Transform) {
        let found = hit(q, t)
        lastTap = t.room(q)
        if let kind = adding {
            if case .wall(let i)? = found?.1 {
                var k = 0
                change { k = $0.addGap(kind: kind, wall: i, near: t.room(q)) }
                selection = .gap(k)
                adding = nil
            }
            return
        }
        // A second tap on a selected wall's length sets it (magicplan's blue measurement).
        if case .wall(let i)? = found?.1, selection == .wall(i) {
            setLength(i)
            return
        }
        selection = found?.1
    }

    private func apply(_ ds: DragState, _ d: SIMD2<Double>, at r: SIMD2<Double>, fast: Bool, translation: CGSize) {
        var p = ds.before
        var g: Guide?
        func snap(_ v: Double) -> Double { RGBPlan.snap(v, fast: fast) }
        switch ds.grab {
        case .pan:
            pan = CGSize(width: ds.panBefore.width + translation.width, height: ds.panBefore.height + translation.height)
            return
        case .wall(let i):
            selection = .wall(i)
            if p.locked.contains(p.prev(i)) || p.locked.contains(p.next(i)) {
                if askUnlock == nil { askUnlock = [p.prev(i), p.next(i)] }
                drag = nil
                return
            }
            let a = p.align(i, offset: snap(d[p.axes[i]]))
            p.moveWall(i, by: a.d)
            if let j = a.guide { g = Guide(a: p.ends(j).0, b: p.ends(j).1) }
        case .corner(let k):
            selection = .corner(k)
            let w1 = p.prev(k), w2 = k
            let touched = [p.prev(w1), w1, w2, p.next(w2)]
            if touched.contains(where: { p.locked.contains($0) }) {
                if askUnlock == nil { askUnlock = touched }
                drag = nil
                return
            }
            for w in [w1, w2] {
                let a = p.align(w, offset: snap(d[p.axes[w]]))
                p.moveWall(w, by: a.d)
                if let j = a.guide { g = Guide(a: p.ends(j).0, b: p.ends(j).1) }
            }
        case .piece(let k):
            selection = .piece(k)
            p.movePiece(k, to: ds.before.pieces[k].centre + SIMD2(snap(d.x), snap(d.y)))
            if let j = p.snapPieceToWalls(k) { g = Guide(a: p.ends(j).0, b: p.ends(j).1) }
        case .pieceCorner(let k, let sign):
            let pc = ds.before.pieces[k]
            let c = cos(-pc.turn), s = sin(-pc.turn)
            let local = SIMD2(d.x * c - d.y * s, d.x * s + d.y * c)
            let w = max(RGBPlan.minPiece, snap(pc.width + local.x * sign.x))
            let dp = max(RGBPlan.minPiece, snap(pc.depth + local.y * sign.y))
            p.resizePiece(k, width: w, depth: dp)
            // The opposite corner stays where it was.
            let shift = SIMD2((w - pc.width) * sign.x, (dp - pc.depth) * sign.y) / 2
            let c2 = cos(pc.turn), s2 = sin(pc.turn)
            p.movePiece(k, to: pc.centre + SIMD2(shift.x * c2 - shift.y * s2, shift.x * s2 + shift.y * c2))
        case .pieceTurn(let k):
            let pc = ds.before.pieces[k]
            let v = r - pc.centre
            p.turnPiece(k, to: atan2(v.y, v.x) - .pi / 2)
            let snapped = abs(p.pieces[k].turn - (p.pieces[k].turn / (.pi / 2)).rounded() * .pi / 2) < 1e-9
            if snapped { g = Guide(a: pc.centre, b: pc.centre + SIMD2(-sin(p.pieces[k].turn), cos(p.pieces[k].turn))) }
        case .gap(let k):
            selection = .gap(k)
            let gp = ds.before.gaps[k]
            let dir = p.point(gp.wall, 1) - p.point(gp.wall, 0)
            p.slideGap(k, along: gp.along + snap((d * dir).sum()))
        case .gapEnd(let k, let e):
            let gp = ds.before.gaps[k]
            let dir = p.point(gp.wall, 1) - p.point(gp.wall, 0)
            let m = snap((d * dir).sum())
            p.setGapWidth(k, gp.width + m * e)
            p.slideGap(k, along: gp.along + (p.gaps[k].width - gp.width) / 2 * e)
        }
        if g != nil && guide == nil { Haptics.tick() }
        guide = g
        history.plan = p
    }
}

/// Walls, doors and windows drawn as floor plans draw them, for the editor and the result's floor plan.
enum PlanDrawing {
    /// Walls about 10 cm thick at the plan's scale, between 5 and 12 points.
    static func wallWidth(_ s: Double) -> CGFloat { CGFloat(min(max(0.1 * s, 5), 12)) }

    /// A door: the wall open between its two jambs, the leaf standing open into the room from its hinge, and the
    /// arc it swings through. A window: the wall's thickness glazed (pale blue) between its jambs, with the glass
    /// as a line down the middle.
    static func opening(_ ctx: inout GraphicsContext, kind: String, a: SIMD2<Double>, b: SIMD2<Double>,
                        roomMiddle: SIMD2<Double>, s: Double, map: (SIMD2<Double>) -> CGPoint, selected: Bool) {
        let ab = b - a, L = (ab * ab).sum().squareRoot()
        guard L > 0.01 else { return }
        let e = ab / L
        var n = SIMD2(-e.y, e.x)
        if (((a + b) / 2 - roomMiddle) * n).sum() > 0 { n = -n }  // n points into the room
        let ww = Double(wallWidth(s)), hw = ww / 2 / s
        let ink: Color = selected ? .blue : .primary
        func line(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Path { Path { $0.move(to: map(p)); $0.addLine(to: map(q)) } }
        // The wall is open here.
        ctx.stroke(line(a, b), with: .color(Color(uiColor: .systemBackground)), lineWidth: ww + 2)
        // The jambs.
        for c in [a, b] { ctx.stroke(line(c - n * hw, c + n * hw), with: .color(ink), lineWidth: 1.5) }
        if kind == "door" {
            let tip = a + n * L
            ctx.stroke(line(a, tip), with: .color(ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            let start = atan2(-(tip - a).y, (tip - a).x), end = atan2(-(b - a).y, (b - a).x)
            var d = end - start
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            var arc = Path()
            arc.addArc(center: map(a), radius: L * s, startAngle: .radians(start), endAngle: .radians(end), clockwise: d < 0)
            ctx.stroke(arc, with: .color(ink.opacity(0.6)), lineWidth: 1)
        } else {
            let frame = Path { $0.addLines([a + n * hw, b + n * hw, b - n * hw, a - n * hw].map(map)); $0.closeSubpath() }
            ctx.fill(frame, with: .color(Color.cyan.opacity(0.25)))
            ctx.stroke(frame, with: .color(ink), lineWidth: 1)
            ctx.stroke(line(a, b), with: .color(ink), lineWidth: 1)
        }
        if selected {
            // The width, beside it outside the room.
            let q = map((a + b) / 2 - n * (hw + 14 / s))
            ctx.draw(Text(String(format: "%.2f m", L)).font(.caption2).monospacedDigit().foregroundStyle(.blue), at: q)
        }
    }
}

private enum Haptics {
    @MainActor static let generator = UISelectionFeedbackGenerator()
    @MainActor static func tick() { generator.selectionChanged() }
}

/// The plan and its undo, through the window's undo manager when there is one, so the three finger swipe and
/// shake undo too.
@MainActor
final class PlanHistory: ObservableObject {
    @Published var plan: RGBPlan
    @Published private var version = 0
    var undoManager: UndoManager? {
        didSet { if undoManager == nil { undoManager = own } }
    }
    private let own = UndoManager()

    init(_ plan: RGBPlan) {
        self.plan = plan
        undoManager = own
    }

    var canUndo: Bool { _ = version; return undoManager?.canUndo ?? false }
    var canRedo: Bool { _ = version; return undoManager?.canRedo ?? false }

    func commit(before: RGBPlan) {
        guard before != plan else { return }
        register(before)
    }

    private func register(_ old: RGBPlan) {
        undoManager?.registerUndo(withTarget: self) { h in
            let now = h.plan
            h.plan = old
            h.register(now)
        }
        undoManager?.setActionName("Edit Room")
        version += 1
    }

    func undo() { undoManager?.undo(); version += 1 }
    func redo() { undoManager?.redo(); version += 1 }
    func forget() { undoManager?.removeAllActions(withTarget: self) }
}

/// Set Length, Set Height and the other numbers: metres to type, then Apply.
private struct NumberSheet: View {
    let edit: LocalRGBPlanEditor.NumberEdit
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                HStack {
                    TextField("Metres", text: $text)
                        .keyboardType(.decimalPad)
                        .focused($focused)
                        .monospacedDigit()
                    Text("m").foregroundStyle(.secondary)
                }
            }
            .navigationTitle(edit.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        if let v = Double(text.replacingOccurrences(of: ",", with: ".")), v > 0 { edit.apply(v) }
                        dismiss()
                    }
                    .disabled(Double(text.replacingOccurrences(of: ",", with: ".")) == nil)
                }
            }
        }
        .presentationDetents([.height(200)])
        .onAppear { text = String(format: "%.2f", edit.value); focused = true }
    }
}
#endif
