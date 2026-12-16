#if DEBUG
import ARKit
import CoreImage
import ImageIO
import IndoorAirMapperCore
import SceneKit
import SwiftUI
import simd

/// Camera-only room scan, a test build for an iPhone without LiDAR. Local only: it never writes a production
/// Room, starts sync, or sends anything. Scans stay in the app's Application Support folder.
@MainActor
struct LocalRGBScanPrototypeView: View {
    @State private var capture = LocalRGBScanCapture()
    @State private var showWalls = false
    /// The method picked by name, so a result arriving mid-run (Combined comes last, but first in the list) can't
    /// switch what you're looking at. Nil shows the result's default.
    @State private var methodName: String?

    var body: some View {
        NavigationStack {
            Group {
                if !ARWorldTrackingConfiguration.isSupported {
                    ContentUnavailableView("Run This on an iPhone", systemImage: "camera.fill",
                                           description: Text("The camera scan needs a real iPhone or iPad."))
                } else if capture.isScanning {
                    scanning
                } else if let r = capture.result, !r.methods.isEmpty {
                    ResultView(result: r, methodName: $methodName, canShowWalls: capture.sessionLive,
                               showWalls: $showWalls, working: capture.processing, notice: capture.notice,
                               keepFixed: { m in capture.keepFixed(m); methodName = "Fixed" },
                               scanAgain: { methodName = nil; capture.start() },
                               done: { methodName = nil; capture.closeResult() })
                } else if let p = capture.processing {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(p).font(.callout).monospacedDigit().multilineTextAlignment(.center)
                        Text("Keep this screen open: the room shows in a few seconds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    home
                }
            }
            .navigationTitle("Camera-Only Scan")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: $showWalls) {
                if let r = capture.result, !r.methods.isEmpty {
                    WallsInRoomView(session: capture.session, method: r.methods[r.index(of: methodName)]) { showWalls = false }
                }
            }
        }
        // Attach to the stack. The group's children disappear whenever a scan changes phase.
        .onDisappear {
            if !showWalls { capture.stopCamera() }
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = capture.isScanning || capture.processing != nil
        }
        .onChange(of: capture.isScanning || capture.processing != nil) { _, busy in
            UIApplication.shared.isIdleTimerDisabled = busy
        }
    }

    private var home: some View {
        List {
            Section {
                Button {
                    methodName = nil
                    capture.start()
                } label: {
                    Label("Start Scan", systemImage: "viewfinder")
                }
                Text("Walk slowly around the room, pointing the iPhone at each wall. The floor plan at the top fills in as you go, and the hint says where to point next.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let notice = capture.notice {
                Section { Text(notice).font(.callout) }
            }
            if !capture.saved.isEmpty {
                Section("Earlier Scans") {
                    ForEach(capture.saved, id: \.url) { s in
                        Button {
                            methodName = nil
                            capture.open(s)
                        } label: {
                            HStack {
                                Text(s.date, format: .dateTime.month().day().hour().minute())
                                Spacer()
                                if capture.isProcessing(s) {
                                    Text("Processing")
                                } else if let a = s.area {
                                    Text(String(format: "%.1f m²", a)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                        .disabled(capture.isProcessing(s))
                    }
                }
            }
        }
        .task { capture.loadSaved() }
    }

    private var scanning: some View {
        ZStack(alignment: .top) {
            LiveEdgesView(session: capture.session, coach: capture.coach, live: capture.liveWalls,
                          floorY: capture.liveFloor ?? capture.floorGuess, surfaces: capture.liveSurfaces,
                          edges: capture.liveEdges.lines, objects: capture.liveObjects, openings: capture.liveOpenings)
                .ignoresSafeArea()
                .accessibilityLabel("Live camera with the room's edges drawn in")
            VStack(spacing: 10) {
                // No percent, like the LiDAR scan: a percent that judged the room itself either stalled or said done
                // early on the replays of Eli's scans (2026-12-12). The hint says when the room looks complete.
                Text(capture.status)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .accessibilityIdentifier("rgbCaptureStatus")
                Text(capture.trackingHint ?? capture.coach.hint)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: Capsule())
                Spacer()
                MiniRoomModel(coach: capture.coach, live: capture.liveWalls, floorY: capture.liveFloor ?? capture.floorGuess,
                              surfaces: capture.liveSurfaces, camera: capture.cameraXY, heading: capture.headingXY,
                              objects: capture.liveObjects)
                    .frame(width: 220, height: 160)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Small 3D model of what the iPhone has seen")
                HStack(spacing: 16) {
                    Button("Cancel", role: .cancel) { capture.reset() }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    Button("Finish Scan") { capture.finish() }
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)
                }
                .padding(.bottom, 24)
            }
            .padding(.top, 8)
            .padding(.horizontal, 12)
        }
        .task {
            while capture.isScanning && !Task.isCancelled {
                capture.sample()
                try? await Task.sleep(for: .milliseconds(450))
            }
        }
        .task {
            // ARKit's points every camera frame (the picture loop above reads only twice a second)
            while capture.isScanning && !Task.isCancelled {
                capture.readPoints()
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        .task {
            while capture.isScanning && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1.5)) }
                catch { return }
                await capture.coachTick()
            }
        }
    }
}

// MARK: - the room's edges over the camera

/// The traced wall lines to draw: wall feet (fit world ends), corners, and the heights they were traced at.
struct TracedLines: Sendable {
    /// Ends, and whether a picture showed the wall's top and its foot.
    var walls: [(SIMD2<Double>, SIMD2<Double>, Bool, Bool)] = []
    var corners: [SIMD2<Double>] = []
    var floorZ = 0.0
    var ceilingZ = 0.0
}

/// White lines on the room's edges as the iPhone finds them, the way the LiDAR scan draws them: along the top and
/// the foot of each wall the pictures have shown, and down each corner where two of them meet. Until a picture has
/// shown a wall's edge, ARKit's own wall surfaces. Never the fitting's guesses: those cut through the middle of
/// the room and didn't follow the edges the iPhone pointed at (Eli, 2026-12-13: "Where you just point it at the
/// corner and lines trace the edge").
private struct LiveEdgesView: UIViewRepresentable {
    let session: ARSession
    let coach: RGBCoachState
    let live: RGBLiveWalls.Result
    let floorY: Double?
    let surfaces: [RGBCaptureFile.Plane]
    /// The wall lines to draw (`CameraOnlyLiveEdgePlan`), worked out by the capture.
    let edges: [CameraOnlyLiveEdgePlan.Line]
    let objects: [RGBObjects.Found]
    /// Doors and windows found so far (fit world), each drawn as a white rectangle round it.
    let openings: [RGBFurniture.Opening]

    final class Coordinator: NSObject, ARSCNViewDelegate {
        let root = SCNNode()
        var drawn = ""
        /// Every line drawn, so each frame can keep it at least a few points wide however far away it is.
        private var lines: [SCNNode] = []
        private let lock = NSLock()

        func setLines(_ nodes: [SCNNode]) { lock.lock(); lines = nodes; lock.unlock() }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            guard let eye = renderer.pointOfView?.simdWorldPosition else { return }
            lock.lock(); let nodes = lines; lock.unlock()
            for n in nodes {
                let k = max(1, simd_distance(eye, n.simdWorldPosition) * LiveEdgesView.widthPerMetre / LiveEdgesView.radius)
                n.simdScale = SIMD3(k, 1, k)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.automaticallyUpdatesLighting = false
        view.delegate = context.coordinator
        view.scene.rootNode.addChildNode(context.coordinator.root)
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {
        let c = context.coordinator
        let key = signature
        guard key != c.drawn else { return }
        c.drawn = key
        c.root.childNodes.forEach { $0.removeFromParentNode() }
        defer { c.setLines(c.root.childNodes) }
        guard let floor = coach.floorZ ?? floorY else { return }
        func pt(_ p: SIMD2<Double>, _ z: Double) -> SIMD3<Float> { RGBConvert.arkitPoint(SIMD3(p.x, p.y, z)) }
        // Furniture named from the pictures: a white box round each piece, like the LiDAR scan's.
        for o in objects where o.corners.count == 4 {
            let tops = o.corners.map { pt($0, o.top) }, lows = o.corners.map { pt($0, o.bottom) }
            for k in 0..<4 {
                c.root.addChildNode(Self.line(tops[k], tops[(k + 1) % 4], .white))
                c.root.addChildNode(Self.line(lows[k], lows[(k + 1) % 4], .white))
                c.root.addChildNode(Self.line(lows[k], tops[k], .white))
            }
        }
        for o in openings where o.a.count >= 2 && o.b.count >= 2 {
            let a = SIMD2(o.a[0], o.a[1]), b = SIMD2(o.b[0], o.b[1])
            let q = [pt(a, o.bottom), pt(b, o.bottom), pt(b, o.top), pt(a, o.top)]
            for k in 0..<4 { c.root.addChildNode(Self.line(q[k], q[(k + 1) % 4], .white)) }
        }
        let named = objects.map { o in o.corners.reduce(SIMD2<Double>(0, 0), +) / 4 }
        // Tables and seats ARKit has found and the pictures haven't named: a white box from the floor up to the
        // surface.
        for p in surfaces {
            let m = p.transformColumnMajor
            let T = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                            SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
            let h = SIMD2(p.width / 2, p.height / 2), cc = SIMD2(p.centerX, p.centerZ)
            let local = [cc + SIMD2(-h.x, -h.y), cc + SIMD2(h.x, -h.y), cc + SIMD2(h.x, h.y), cc + SIMD2(-h.x, h.y)]
            let topPts = local.map { q -> SIMD3<Float> in let w = T * SIMD4(q.x, 0, q.y, 1); return SIMD3(w.x, w.y, w.z) }
            let mid = RGBConvert.fitPoint(topPts.reduce(SIMD3<Float>(0, 0, 0), +) / 4)
            guard !named.contains(where: { simd_distance($0, SIMD2(mid.x, mid.y)) < 0.6 }) else { continue }
            let low = topPts.map { SIMD3($0.x, Float(floor), $0.z) }
            for k in 0..<4 {
                c.root.addChildNode(Self.line(topPts[k], topPts[(k + 1) % 4], .white))
                c.root.addChildNode(Self.line(low[k], low[(k + 1) % 4], .white))
                c.root.addChildNode(Self.line(low[k], topPts[k], .white))
            }
        }
        // ARKit's own wall surfaces and the walls traced from the pictures, joined (`CameraOnlyLiveEdgePlan`). An edge
        // a picture has shown is solid; the other edge of the same wall is dashed (Codex, 2026-12-13: both were solid
        // when only one had been seen; then faint at 35 percent, which was hard to see on a light wall).
        for l in edges {
            let a = RGBConvert.arkitPoint(l.a), b = RGBConvert.arkitPoint(l.b)
            if l.seen { Self.pieces(a, b, Self.piece).forEach { c.root.addChildNode(Self.line($0.0, $0.1, .white)) } }
            else { Self.dashes(a, b).forEach { c.root.addChildNode(Self.line($0.0, $0.1, .white)) } }
        }
    }

    /// A line's own radius, and the least it may look from afar: about 0.25 percent of the distance, so a line 4 m
    /// away is as wide on screen as one 2 m away (Codex, 2026-12-15: lines across the room were hard to see).
    nonisolated static let radius: Float = 0.0045
    nonisolated static let widthPerMetre: Float = 0.0022
    /// Long lines go in pieces of at most this, so each piece widens by its own distance.
    static let piece: Float = 0.8

    static func pieces(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ most: Float) -> [(SIMD3<Float>, SIMD3<Float>)] {
        let n = max(1, Int((simd_distance(a, b) / most).rounded(.up)))
        return (0..<n).map { k in (a + (b - a) * Float(k) / Float(n), a + (b - a) * Float(k + 1) / Float(n)) }
    }

    /// 12 cm on, 8 cm off.
    static func dashes(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> [(SIMD3<Float>, SIMD3<Float>)] {
        let L = simd_distance(a, b)
        guard L > 0.2 else { return [(a, b)] }
        var out: [(SIMD3<Float>, SIMD3<Float>)] = [], t: Float = 0
        while t < L { out.append((a + (b - a) * (t / L), a + (b - a) * (min(t + 0.12, L) / L))); t += 0.2 }
        return out
    }

    private var signature: String {
        let f2 = { (v: SIMD2<Double>) in String(format: "%.2f,%.2f", v.x, v.y) }
        let walls = coach.walls.map { f2($0.a) + f2($0.b) + ($0.state == .settled ? "s" : "g") }.joined(separator: ";")
        let lw = live.walls.map { f2($0.a) + f2($0.b) }.joined(separator: ";") + "/" + live.corners.map(f2).joined(separator: ";")
        let target = "-"
        let surf = surfaces.map { String(format: "%.1f,%.1f,%.1f,%.1f,%.2f", $0.transformColumnMajor[12],
                                         $0.transformColumnMajor[14], $0.width, $0.height,
                                         $0.transformColumnMajor[13]) }.joined(separator: ";")
        let f3 = { (v: SIMD3<Double>) in String(format: "%.2f,%.2f,%.2f", v.x, v.y, v.z) }
        let tr = edges.map { f3($0.a) + f3($0.b) + ($0.seen ? "s" : "d") }.joined(separator: ";")
        let obj = objects.map { o in o.corners.map(f2).joined() + String(format: "%.2f,%.2f", o.bottom, o.top) }.joined(separator: ";")
            + "/" + openings.map { o in o.a.map { String(format: "%.2f", $0) }.joined() + o.b.map { String(format: "%.2f", $0) }.joined()
                + String(format: "%.2f,%.2f", o.bottom, o.top) }.joined(separator: ";")
        return [walls, lw, target, surf, tr, obj, String(format: "%.2f|%.2f|%.2f", coach.floorZ ?? 0, coach.ceilingZ ?? 0, floorY ?? 0)]
            .joined(separator: "|")
    }

    /// A white line with a dark rim round it, so it shows on a white wall as well as a dark one.
    static func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ color: UIColor) -> SCNNode {
        let d = b - a
        let L = simd_length(d)
        func tube(_ r: Float, _ col: UIColor, _ order: Int) -> SCNNode {
            let cyl = SCNCylinder(radius: CGFloat(r), height: CGFloat(max(L, 0.001)))
            let mat = SCNMaterial()
            mat.diffuse.contents = col
            mat.lightingModel = .constant
            mat.readsFromDepthBuffer = false
            mat.writesToDepthBuffer = false
            cyl.materials = [mat]
            let n = SCNNode(geometry: cyl)
            n.renderingOrder = order
            return n
        }
        let node = SCNNode()
        node.addChildNode(tube(radius * 1.9, UIColor.black.withAlphaComponent(0.45), 9))
        node.addChildNode(tube(radius, color, 10))
        node.simdPosition = (a + b) / 2
        if L > 1e-4 {
            let up = SIMD3<Float>(0, 1, 0), dir = d / L
            let axis = simd_cross(up, dir)
            let angle = acos(max(-1, min(1, simd_dot(up, dir))))
            if simd_length(axis) > 1e-5 {
                node.simdOrientation = simd_quatf(angle: angle, axis: simd_normalize(axis))
            } else if dir.y < 0 {
                node.simdOrientation = simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0))
            }
        }
        return node
    }
}

// MARK: - the small 3D model while scanning

/// The room as the iPhone has it so far, like the LiDAR scan's small model: the whole room seen from above at an
/// angle and centred on the room (not on you), solid shaded walls, a floor, furniture as grey blocks, and you as a
/// blue dot. It turns slowly to look the way you face. (The first version followed you from close behind, so in
/// Eli's recording it showed a floating box and then a jumble of slabs cut off by the frame.)
private struct MiniRoomModel: UIViewRepresentable {
    let coach: RGBCoachState
    let live: RGBLiveWalls.Result
    let floorY: Double?
    let surfaces: [RGBCaptureFile.Plane]
    let camera: SIMD2<Double>?
    let heading: SIMD2<Double>?
    var objects: [RGBObjects.Found] = []

    final class Coordinator {
        let content = SCNNode()
        let me = SCNNode()
        let eye = SCNNode()
        /// The farthest the room reaches from you, so all of it stays in view.
        var reach: Float = 3
        var drawn = ""
        var centre = SIMD3<Float>(0, 0, 0)
        var radius: Float = 3
        var yaw: Float = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.isUserInteractionEnabled = false
        let scene = SCNScene()
        let c = context.coordinator
        scene.rootNode.addChildNode(c.content)
        // You: a blue dot with the way you face as a pale blue wedge, drawn over the walls so a wall between you
        // and the view never hides you (Eli, 2026-12-13: clearer what is shown relative to you).
        func onTop(_ m: SCNMaterial) -> SCNMaterial { m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false; return m }
        let dot = SCNMaterial()
        dot.diffuse.contents = UIColor.systemBlue
        dot.lightingModel = .constant
        let disc = SCNNode(geometry: SCNCylinder(radius: 0.16, height: 0.02))
        disc.geometry?.materials = [onTop(dot)]
        disc.renderingOrder = 101
        let wedgePath = UIBezierPath()
        wedgePath.move(to: .zero)
        for k in 0...12 {
            let a = (-30.0 + 5.0 * Double(k)) * .pi / 180
            wedgePath.addLine(to: CGPoint(x: 1.3 * sin(a), y: 1.3 * cos(a)))
        }
        wedgePath.close()
        let wedge = SCNNode(geometry: SCNShape(path: wedgePath, extrusionDepth: 0.01))
        let cone = SCNMaterial()
        cone.diffuse.contents = UIColor.systemBlue.withAlphaComponent(0.4)
        cone.lightingModel = .constant
        cone.isDoubleSided = true
        wedge.geometry?.materials = [onTop(cone)]
        wedge.renderingOrder = 100
        wedge.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)  // the path's y becomes the way you face (-z)
        c.me.addChildNode(wedge)
        c.me.addChildNode(disc)
        scene.rootNode.addChildNode(c.me)
        c.eye.camera = SCNCamera()
        c.eye.camera?.fieldOfView = 40
        c.eye.camera?.zNear = 0.1
        c.eye.camera?.zFar = 100
        scene.rootNode.addChildNode(c.eye)
        // Soft light from above and one side, so walls and blocks read as solid.
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 800
        sun.simdEulerAngles = SIMD3(-1.0, 0.6, 0)
        scene.rootNode.addChildNode(sun)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 450
        scene.rootNode.addChildNode(fill)
        v.scene = scene
        v.pointOfView = c.eye
        return v
    }

    private static func material(_ color: UIColor, lit: Bool = true) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = lit ? .lambert : .constant
        m.isDoubleSided = true
        return m
    }

    private func panel(_ a: SIMD2<Double>, _ b: SIMD2<Double>, floor: Double, top: Double, color: UIColor) -> SCNNode? {
        let pa = RGBConvert.arkitPoint(SIMD3(a.x, a.y, floor)), pb = RGBConvert.arkitPoint(SIMD3(b.x, b.y, floor))
        let d = pb - pa
        let len = simd_length(d)
        guard len > 0.05 else { return nil }
        let h = Float(top - floor)
        let box = SCNBox(width: CGFloat(len + 0.08), height: CGFloat(h), length: 0.08, chamferRadius: 0)
        box.materials = [Self.material(color)]
        let n = SCNNode(geometry: box)
        n.simdPosition = (pa + pb) / 2 + SIMD3(0, h / 2, 0)
        n.simdEulerAngles = SIMD3(0, -atan2(d.z, d.x), 0)
        return n
    }

    private func block(_ corners: [SIMD2<Double>], bottom: Double, top: Double) -> SCNNode? {
        guard corners.count == 4 else { return nil }
        let p = corners.map { RGBConvert.arkitPoint(SIMD3($0.x, $0.y, bottom)) }
        let w = simd_distance(p[0], p[1]), l = simd_distance(p[1], p[2])
        let h = Float(max(0.05, top - bottom))
        guard w > 0.05, l > 0.05 else { return nil }
        let box = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: 0.03)
        box.materials = [Self.material(UIColor(white: 0.78, alpha: 1))]
        let n = SCNNode(geometry: box)
        n.simdPosition = (p[0] + p[2]) / 2 + SIMD3(0, h / 2, 0)
        let d = p[1] - p[0]
        n.simdEulerAngles = SIMD3(0, -atan2(d.z, d.x), 0)
        return n
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        let floor = coach.floorZ ?? floorY ?? 0
        let top = coach.ceilingZ ?? floor + 2.4
        let key = String(format: "%.2f|%.2f|", floor, top)
            + live.walls.map { String(format: "%.2f,%.2f,%.2f,%.2f", $0.a.x, $0.a.y, $0.b.x, $0.b.y) }.joined(separator: ";")
            + "|" + coach.walls.map { String(format: "%.2f,%.2f,%.2f,%.2f,%d", $0.a.x, $0.a.y, $0.b.x, $0.b.y,
                                                $0.state == .settled ? 1 : 0) }.joined(separator: ";")
            + "|" + coach.outline.map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: ";")
            + "|" + coach.furniture.map { String(format: "%.1f,%.1f", $0.corners[0].x, $0.corners[0].y) }.joined(separator: ";")
            + "|\(surfaces.count)"
            + "|" + objects.map { String(format: "%.1f,%.1f,%.1f", $0.corners[0].x, $0.corners[0].y, $0.top) }.joined(separator: ";")
        if key != c.drawn {
            c.drawn = key
            c.content.childNodes.forEach { $0.removeFromParentNode() }
            var pts: [SIMD2<Double>] = coach.outline + live.walls.flatMap { [$0.a, $0.b] }
            if pts.isEmpty, let cam = camera { pts = [cam] }
            // The floor inside the outline.
            if coach.outline.count >= 3 {
                let path = UIBezierPath()
                for (k, q) in coach.outline.enumerated() {
                    let a = RGBConvert.arkitPoint(SIMD3(q.x, q.y, floor))
                    let pt = CGPoint(x: CGFloat(a.x), y: CGFloat(-a.z))
                    if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.close()
                let shape = SCNShape(path: path, extrusionDepth: 0.04)
                shape.materials = [Self.material(UIColor(white: 0.93, alpha: 1))]
                let n = SCNNode(geometry: shape)
                n.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)
                n.simdPosition = SIMD3(0, Float(floor) - 0.02, 0)
                c.content.addChildNode(n)
            }
            // The same walls as over the camera: measured ones full height, guessed ones a low kerb, so the room's
            // shape shows without pretending a wall is there. Until the coach has a room, ARKit's own walls.
            if coach.walls.count >= 3 {
                for w in coach.walls {
                    let settled = w.state == .settled
                    if let n = panel(w.a, w.b, floor: floor, top: settled ? top : floor + 0.25,
                                     color: UIColor(white: settled ? 0.85 : 0.6, alpha: 1)) {
                        c.content.addChildNode(n)
                    }
                }
            } else {
                for w in live.walls {
                    if let n = panel(w.a, w.b, floor: floor, top: top, color: UIColor(white: 0.85, alpha: 1)) {
                        c.content.addChildNode(n)
                    }
                }
            }
            // Furniture named from the pictures first; the other boxes only where none of those stands.
            // Each drawn as a model of what it is (a bed, a chair), its front facing into the room.
            let named = objects.map { o in o.corners.reduce(SIMD2<Double>(0, 0), +) / 4 }
            let wallLines = coach.walls.isEmpty ? live.walls.map { ($0.a, $0.b) } : coach.walls.map { ($0.a, $0.b) }
            let roomMiddle = pts.isEmpty ? nil : pts.reduce(SIMD2<Double>(0, 0), +) / Double(pts.count)
            for o in objects {
                guard let at = RGBObjects.placement(corners: o.corners, walls: wallLines, roomMiddle: roomMiddle) else { continue }
                c.content.addChildNode(RGBFurnitureModels.node(
                    kind: o.kind, width: at.width, depth: at.depth, height: o.top - o.bottom,
                    centre: SIMD2(Float(at.centre.x), -Float(at.centre.y)), bottom: Float(o.bottom),
                    front: SIMD2(Float(at.front.x), -Float(at.front.y))))
            }
            for p in coach.furniture where !named.contains(where: { simd_distance($0, p.corners.reduce(SIMD2(0, 0), +) / 4) < 0.6 }) {
                if let n = block(p.corners, bottom: floor, top: p.top) { c.content.addChildNode(n) }
            }
            for p in surfaces {
                let m = p.transformColumnMajor
                let T = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                                SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
                let h = SIMD2(p.width / 2, p.height / 2), cc = SIMD2(p.centerX, p.centerZ)
                let corners = [cc + SIMD2(-h.x, -h.y), cc + SIMD2(h.x, -h.y), cc + SIMD2(h.x, h.y), cc + SIMD2(-h.x, h.y)]
                    .map { q -> SIMD2<Double> in
                        let w = T * SIMD4(q.x, 0, q.y, 1)
                        let f = RGBConvert.fitPoint(SIMD3(w.x, w.y, w.z))
                        return SIMD2(f.x, f.y)
                    }
                let mid = corners.reduce(SIMD2(0, 0), +) / 4
                let covered = coach.furniture.contains { simd_distance($0.corners.reduce(SIMD2(0, 0), +) / 4, mid) < 0.5 }
                    || named.contains { simd_distance($0, mid) < 0.6 }
                if !covered, let n = block(corners, bottom: floor, top: Double(m[13])) { c.content.addChildNode(n) }
            }
            // Frame the whole room: its middle and how far it reaches.
            if !pts.isEmpty {
                let lo = pts.reduce(pts[0]) { simd_min($0, $1) }, hi = pts.reduce(pts[0]) { simd_max($0, $1) }
                let mid = (lo + hi) / 2
                c.centre = RGBConvert.arkitPoint(SIMD3(mid.x, mid.y, floor + 0.6))
                c.radius = max(2, Float(simd_length(hi - lo)) / 2)
                if let cam = camera {
                    c.reach = max(2, Float(pts.map { simd_distance($0, cam) }.max() ?? 2))
                }
            }
        }
        // The view follows you: you in the middle, the way you face pointing up the screen, seen from above at 65
        // degrees, so what is ahead of you in the room is ahead in the model and left is left. Before it was the
        // room's middle at 50 degrees, and you were a dot somewhere inside it.
        var mine = c.centre
        if let cam = camera {
            let p = RGBConvert.arkitPoint(SIMD3(cam.x, cam.y, floor + 0.05))
            c.me.simdPosition = p
            mine = SIMD3(p.x, Float(floor) + 0.6, p.z)
        }
        if let h = heading, simd_length(h) > 0.1 {
            let f = RGBConvert.arkitPoint(SIMD3(h.x, h.y, 0))
            let target = atan2(f.x, f.z)
            var d = target - c.yaw
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            c.yaw += d * 0.5
        }
        let dist = (camera == nil ? c.radius : c.reach) * 2.4
        let back = SIMD3<Float>(-sin(c.yaw), 0, -cos(c.yaw))
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.3
        c.me.simdEulerAngles = SIMD3(0, atan2(-back.x, -back.z) + .pi, 0)
        c.eye.simdPosition = mine + back * dist * cos(1.13) + SIMD3(0, dist * sin(1.13), 0)
        c.eye.simdLook(at: mine)
        SCNTransaction.commit()
    }
}

// MARK: - result

private struct ResultView: View {
    let result: RGBScanResult
    @Binding var methodName: String?
    let canShowWalls: Bool
    @Binding var showWalls: Bool
    var working: String? = nil
    let notice: String?
    let keepFixed: (RGBScanResult.Method) -> Void
    let scanAgain: () -> Void
    let done: () -> Void
    @State private var editing = false

    var body: some View {
        let m = result.methods[result.index(of: methodName)]
        List {
            if let notice { Section { Text(notice).foregroundStyle(.orange) } }
            if let warning = m.fit.coverageWarning {
                Section { Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if let working {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Still working: \(working)").font(.callout).monospacedDigit()
                    }
                }
            }
            if result.methods.count > 1 {
                Section {
                    Picker("Method", selection: Binding(get: { m.name }, set: { methodName = $0 })) {
                        ForEach(result.methods, id: \.name) { x in Text(x.name).tag(x.name) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section {
                if m.fit.ok {
                    Room3DView(method: m)
                        .frame(height: 360)
                        .listRowInsets(EdgeInsets())
                } else {
                    Text("This method didn't find the room (\(m.fit.why ?? "unknown")).").foregroundStyle(.secondary)
                }
            } footer: {
                if m.fit.ok { Text("Drag to turn the room, pinch to zoom.") }
            }
            if m.fit.ok {
                Section("Floor Plan") {
                    FloorPlan(method: m)
                        .frame(height: 280)
                        .listRowInsets(EdgeInsets())
                    if working == nil, RGBPlan(method: m) != nil {
                        Button("Edit Room") { editing = true }
                    }
                }
            }
            Section(m.fit.coverageWarning == nil ? "Measured" : "Partial estimates") {
                LabeledContent("Floor area", value: m.fit.area.map { String(format: "%.1f m²", $0) } ?? "None")
                LabeledContent("Ceiling height",
                               value: (m.heightFromDepth ?? m.fit.height).map { String(format: "%.2f m", $0) } ?? "Not found")
                LabeledContent("Walls", value: "\(m.fit.walls?.filter { $0.length >= RGBRoomFit.minWall }.count ?? 0)")
                LabeledContent("Furniture", value: "\(m.furniture?.count ?? 0) pieces")
                LabeledContent("Doors", value: "\(m.openings?.filter { $0.kind == "door" }.count ?? 0)")
                LabeledContent("Windows", value: "\(m.openings?.filter { $0.kind == "window" }.count ?? 0)")
                LabeledContent("Walls seen well",
                               value: m.fit.seenShare.map { String(format: "%.0f%% of the outline", $0 * 100) } ?? "None")
            }
            Section("This Scan") {
                if let s = result.scanSeconds {
                    LabeledContent("Scan time", value: String(format: "%d:%02d", Int(s) / 60, Int(s) % 60))
                }
                LabeledContent("Pictures", value: "\(result.pictureCount)")
                LabeledContent("Points", value: "\(result.pointCount)")
                LabeledContent("Working time", value: String(format: "%.1f s", m.seconds))
                if m.picturesScaled > 0 {
                    LabeledContent("Pictures the model used", value: "\(m.picturesScaled)")
                }
            }
            Section {
                if canShowWalls && m.fit.ok {
                    Button("Show Walls in the Room") { showWalls = true }
                }
                Button("Scan Again", action: scanAgain)
                Button("Done", action: done)
            }
        }
        .fullScreenCover(isPresented: $editing) {
            // A fix starts from the last fix, and Reset to Scan goes back to the room the scan found.
            let shown = result.methods[result.index(of: methodName)]
            let scans = result.methods.filter { $0.name != "Fixed" }
            let source = shown.name != "Fixed" ? shown
                : scans.first { $0.name == "Combined" && $0.fit.ok } ?? scans.first { $0.fit.ok } ?? shown
            if let start = RGBPlan(method: shown), let scan = RGBPlan(method: source) {
                LocalRGBPlanEditor(plan: start, scanPlan: scan) { fixed in
                    editing = false
                    if let fixed { keepFixed(fixed.method(from: shown)) }
                }
            }
        }
    }
}

private struct FloorPlan: View {
    let method: RGBScanResult.Method
    private var fit: RGBRoomFit.Result { method.fit }

    var body: some View {
        Canvas { ctx, size in
            guard let walls = fit.walls, !walls.isEmpty else { return }
            let xs = walls.flatMap { [$0.a[0], $0.b[0]] }, ys = walls.flatMap { [$0.a[1], $0.b[1]] }
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let s = min((size.width - 60) / max(maxX - minX, 0.5), (size.height - 60) / max(maxY - minY, 0.5))
            let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
            func p(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: size.width / 2 + (x - cx) * s, y: size.height / 2 - (y - cy) * s)
            }
            var room = Path()
            room.move(to: p(walls[0].a[0], walls[0].a[1]))
            for w in walls { room.addLine(to: p(w.b[0], w.b[1])) }
            room.closeSubpath()
            ctx.fill(room, with: .color(.accentColor.opacity(0.12)))
            if let plan = RGBPlan(method: method) {
                for pc in plan.pieces {
                    let box = Path { path in
                        path.addLines(LocalRGBPlanEditor.boxCorners(pc).map { p($0.x, $0.y) })
                        path.closeSubpath()
                    }
                    ctx.fill(box, with: .color(.secondary.opacity(0.18)))
                    ctx.stroke(box, with: .color(.secondary), lineWidth: 1)
                }
            }
            for w in walls {
                var path = Path()
                path.move(to: p(w.a[0], w.a[1])); path.addLine(to: p(w.b[0], w.b[1]))
                ctx.stroke(path, with: .color(w.seen >= 0.5 ? .primary : .orange),
                           style: StrokeStyle(lineWidth: PlanDrawing.wallWidth(s), lineCap: .square))
                if w.length >= 0.5 {
                    let mid = p((w.a[0] + w.b[0]) / 2, (w.a[1] + w.b[1]) / 2)
                    ctx.draw(Text(String(format: "%.2f m", w.length)).font(.caption2).monospacedDigit(), at: mid)
                }
            }
            let middle = SIMD2(walls.map { $0.a[0] }.reduce(0, +), walls.map { $0.a[1] }.reduce(0, +)) / Double(walls.count)
            for o in method.openings ?? [] where o.a.count >= 2 && o.b.count >= 2 {
                PlanDrawing.opening(&ctx, kind: o.kind, a: SIMD2(o.a[0], o.a[1]), b: SIMD2(o.b[0], o.b[1]),
                                    roomMiddle: middle, s: s, map: { p($0.x, $0.y) }, selected: false)
            }
        }
        .accessibilityLabel("Floor plan")
    }
}

// MARK: - the room in 3D

/// The found room as the LiDAR scan shows it: walls standing from the floor to the ceiling, to turn and zoom.
private struct Room3DView: View {
    let method: RGBScanResult.Method

    var body: some View {
        let scene = Self.scene(method)
        SceneView(scene: scene, pointOfView: scene.rootNode.childNode(withName: "camera", recursively: false),
                  options: [.allowsCameraControl, .autoenablesDefaultLighting])
            .id(method.name)
            .accessibilityLabel("The room in 3D")
    }

    static func scene(_ m: RGBScanResult.Method) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor.secondarySystemBackground
        let fit = m.fit
        guard fit.ok, let walls = fit.walls, let rot = fit.rot else { return scene }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let h = Float(m.heightFromDepth ?? fit.height ?? 2.4)
        // SceneKit is y up: fit (x, y) on the floor becomes (x, 0, -y), as in ARKit.
        let corners = walls.map { R.transpose * SIMD2($0.a[0], $0.a[1]) }
        let centre = corners.reduce(SIMD2<Double>(0, 0), +) / Double(max(corners.count, 1))
        func p(_ v: SIMD2<Double>, _ y: Float) -> SIMD3<Float> {
            SIMD3(Float(v.x - centre.x), y, -Float(v.y - centre.y))
        }
        let root = SCNNode()
        let wallMat = SCNMaterial()
        wallMat.diffuse.contents = UIColor(white: 0.93, alpha: 1)
        wallMat.lightingModel = .lambert
        let thin = SCNMaterial()
        thin.diffuse.contents = UIColor(white: 0.25, alpha: 1)
        thin.lightingModel = .constant
        let fz0 = fit.floor ?? 0
        // Each door and window on the wall nearest its middle (within 30 cm), as a stretch along that wall.
        var cuts = [[(s0: Float, s1: Float, bottom: Float, top: Float, kind: String)]](repeating: [], count: walls.count)
        for o in m.openings ?? [] where o.a.count >= 2 && o.b.count >= 2 {
            let oa = p(R.transpose * SIMD2(o.a[0], o.a[1]), 0), ob = p(R.transpose * SIMD2(o.b[0], o.b[1]), 0)
            var best: (Float, Int, Float, Float)?
            for (i, w) in walls.enumerated() {
                let pa = p(R.transpose * SIMD2(w.a[0], w.a[1]), 0), pb = p(R.transpose * SIMD2(w.b[0], w.b[1]), 0)
                let L = simd_length(pb - pa)
                guard L > 0.05 else { continue }
                let e = (pb - pa) / L
                let u0 = simd_dot(oa - pa, e), u1 = simd_dot(ob - pa, e)
                let mid = pa + e * min(max((u0 + u1) / 2, 0), L)
                let dist = simd_length((oa + ob) / 2 - mid)
                if dist < 0.3, best == nil || dist < best!.0 { best = (dist, i, max(min(u0, u1), 0), min(max(u0, u1), L)) }
            }
            guard let (_, i, s0, s1) = best, s1 - s0 > 0.1 else { continue }
            cuts[i].append((s0, s1, Float(max(o.bottom - fz0, 0)), min(Float(o.top - fz0), h - 0.02), o.kind))
        }
        for (i, w) in walls.enumerated() {
            let a = R.transpose * SIMD2(w.a[0], w.a[1]), b = R.transpose * SIMD2(w.b[0], w.b[1])
            let pa = p(a, 0), pb = p(b, 0)
            let d = pb - pa
            let len = simd_length(d)
            guard len > 0.05 else { continue }
            let mat = wallMat.copy() as! SCNMaterial
            if w.seen < 0.5 { mat.diffuse.contents = UIColor(red: 1, green: 0.85, blue: 0.7, alpha: 1) }
            // The wall's own frame: x along it from its start, y up, z across (+z into the room).
            let group = SCNNode()
            group.simdPosition = pa
            let angle = -atan2(d.z, d.x)
            group.simdEulerAngles = SIMD3(0, angle, 0)
            let into: Float = simd_dot(-(pa + pb) / 2, SIMD3(sin(angle), 0, cos(angle))) >= 0 ? 1 : -1
            func slab(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float) {
                guard x1 - x0 > 0.005, y1 - y0 > 0.005 else { return }
                let box = SCNBox(width: CGFloat(x1 - x0), height: CGFloat(y1 - y0), length: 0.06, chamferRadius: 0)
                box.materials = [mat]
                let n = SCNNode(geometry: box)
                n.simdPosition = SIMD3((x0 + x1) / 2, (y0 + y1) / 2, 0)
                group.addChildNode(n)
            }
            // The wall with its doors and windows cut out: full height between them, and above and below each.
            var x = Float(0)
            for c in cuts[i].sorted(by: { $0.s0 < $1.s0 }) where c.s0 >= x - 0.01 {
                slab(x, c.s0, 0, h)
                slab(c.s0, c.s1, c.top, h)
                slab(c.s0, c.s1, 0, c.bottom)
                group.addChildNode(c.kind == "door"
                    ? Self.door(width: c.s1 - c.s0, height: c.top - c.bottom, into: into)
                    : Self.window(width: c.s1 - c.s0, height: c.top - c.bottom, into: into))
                group.childNodes.last?.simdPosition = SIMD3(c.s0, c.bottom, 0)
                x = c.s1
            }
            slab(x, len, 0, h)
            root.addChildNode(group)
            for y in [Float(0), h] { root.addChildNode(edge(p(a, y), p(b, y), thin)) }
            root.addChildNode(edge(p(a, 0), p(a, h), thin))
        }
        // Furniture, each drawn as a model of what it is (a bed, a chair, a sofa), standing where it was measured,
        // its front facing into the room, with its name above it.
        let fz = fit.floor ?? 0
        let roomWalls = walls.map { (SIMD2($0.a[0], $0.a[1]), SIMD2($0.b[0], $0.b[1])) }
        for b in m.furniture ?? [] {
            let lo = SIMD2(b.x0, b.y0), hi = SIMD2(b.x1, b.y1)
            let bottom = Float(max(b.bottom - fz, 0))
            // A box turned in the floor plan editor: its corners turned about its centre.
            let turn = b.turn ?? 0, mid0 = (lo + hi) / 2
            func turned(_ q: SIMD2<Double>) -> SIMD2<Double> {
                let v = q - mid0
                return mid0 + SIMD2(v.x * cos(turn) - v.y * sin(turn), v.x * sin(turn) + v.y * cos(turn))
            }
            let bh = Float(max(b.top - max(b.bottom, fz), 0.1))
            // The box's sides follow the room's own frame: placed there, then turned with the room.
            let local = [lo, SIMD2(hi.x, lo.y), hi, SIMD2(lo.x, hi.y)].map(turned)
            guard let at = RGBObjects.placement(corners: local, walls: roomWalls, roomMiddle: R * centre) else { continue }
            let mid = R.transpose * at.centre, front = R.transpose * at.front
            let c3 = p(mid, 0)
            root.addChildNode(RGBFurnitureModels.node(
                kind: b.kind, width: at.width, depth: at.depth, height: Double(bh),
                centre: SIMD2(c3.x, c3.z), bottom: bottom, front: SIMD2(Float(front.x), -Float(front.y))))
            let text = SCNText(string: b.kind == "object" ? "Object" : b.kind.capitalized, extrusionDepth: 0)
            text.font = .systemFont(ofSize: 0.14)
            text.flatness = 0.01
            let tm = SCNMaterial()
            tm.diffuse.contents = UIColor.darkGray
            tm.lightingModel = .constant
            text.materials = [tm]
            let label = SCNNode(geometry: text)
            let (minB, maxB) = label.boundingBox
            label.pivot = SCNMatrix4MakeTranslation((maxB.x - minB.x) / 2 + minB.x, 0, 0)
            label.simdPosition = p(mid, bottom + bh + 0.08)
            label.constraints = [SCNBillboardConstraint()]
            root.addChildNode(label)
        }
        // The floor.
        let path = UIBezierPath()
        for (k, c) in corners.enumerated() {
            let q = CGPoint(x: c.x - centre.x, y: c.y - centre.y)
            if k == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        path.close()
        let floor = SCNShape(path: path, extrusionDepth: 0.02)
        let fm = SCNMaterial()
        fm.diffuse.contents = UIColor(white: 0.8, alpha: 1)
        floor.materials = [fm]
        let fn = SCNNode(geometry: floor)
        fn.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)  // the shape's y becomes -z
        root.addChildNode(fn)
        scene.rootNode.addChildNode(root)
        // A camera looking down at the room from a corner.
        let span = Float(corners.map { simd_distance($0, centre) }.max() ?? 3)
        let cam = SCNNode()
        cam.name = "camera"
        cam.camera = SCNCamera()
        cam.camera?.zNear = 0.05
        cam.simdPosition = SIMD3(span * 1.3, h + span * 1.2, span * 1.3)
        cam.simdLook(at: SIMD3(0, h / 3, 0))
        scene.rootNode.addChildNode(cam)
        return scene
    }

    private static func part(_ w: Float, _ h: Float, _ d: Float, at c: SIMD3<Float>, _ m: SCNMaterial,
                             chamfer: Float = 0.004) -> SCNNode {
        let box = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(d), chamferRadius: CGFloat(chamfer))
        box.materials = [m]
        let n = SCNNode(geometry: box)
        n.simdPosition = c
        return n
    }

    private static func lit(_ c: UIColor, transparency: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = c
        m.lightingModel = .blinn
        m.transparency = transparency
        if transparency < 1 { m.isDoubleSided = true; m.writesToDepthBuffer = false }
        return m
    }

    /// A door in its frame, standing a little open into the room (so it reads as a door), with a handle. Built
    /// from its bottom left corner in the wall's frame (x along the wall, +z into the room when `into` is 1).
    static func door(width w: Float, height h: Float, into: Float) -> SCNNode {
        let g = SCNNode()
        let trim = lit(UIColor(white: 0.97, alpha: 1)), wood = lit(UIColor(red: 0.62, green: 0.45, blue: 0.30, alpha: 1))
        let metal = lit(UIColor(white: 0.55, alpha: 1))
        let t: Float = 0.05, depth: Float = 0.12
        g.addChildNode(part(t, h, depth, at: SIMD3(t / 2, h / 2, 0), trim))
        g.addChildNode(part(t, h, depth, at: SIMD3(w - t / 2, h / 2, 0), trim))
        g.addChildNode(part(w, t, depth, at: SIMD3(w / 2, h - t / 2, 0), trim))
        // The leaf hangs from the left jamb and is open 25 degrees into the room.
        let lw = max(w - 2 * t, 0.1), lh = max(h - t - 0.01, 0.3)
        let hinge = SCNNode()
        hinge.simdPosition = SIMD3(t, 0, into * 0.02)
        hinge.simdEulerAngles = SIMD3(0, -into * 25 * .pi / 180, 0)
        hinge.addChildNode(part(lw, lh, 0.04, at: SIMD3(lw / 2, lh / 2 + 0.005, 0), wood))
        // Two panels pressed into the leaf, and the handle on both faces.
        for (y0, y1) in [(lh * 0.08, lh * 0.45), (lh * 0.55, lh * 0.92)] {
            hinge.addChildNode(part(lw * 0.7, y1 - y0, 0.046, at: SIMD3(lw / 2, (y0 + y1) / 2, 0),
                                    lit(UIColor(red: 0.56, green: 0.40, blue: 0.26, alpha: 1))))
        }
        for side: Float in [-1, 1] {
            hinge.addChildNode(part(0.12, 0.02, 0.02, at: SIMD3(lw - 0.11, 1.0, side * 0.04), metal, chamfer: 0.008))
        }
        g.addChildNode(hinge)
        return g
    }

    /// A window in its frame: pale glass, a bar down the middle when it is wide, and a sill on the room's side.
    static func window(width w: Float, height h: Float, into: Float) -> SCNNode {
        let g = SCNNode()
        let trim = lit(UIColor(white: 0.97, alpha: 1))
        let glass = lit(UIColor(red: 0.62, green: 0.82, blue: 0.95, alpha: 1), transparency: 0.45)
        let t: Float = 0.05, depth: Float = 0.10
        g.addChildNode(part(t, h, depth, at: SIMD3(t / 2, h / 2, 0), trim))
        g.addChildNode(part(t, h, depth, at: SIMD3(w - t / 2, h / 2, 0), trim))
        g.addChildNode(part(w, t, depth, at: SIMD3(w / 2, h - t / 2, 0), trim))
        g.addChildNode(part(w, t, depth, at: SIMD3(w / 2, t / 2, 0), trim))
        g.addChildNode(part(max(w - 2 * t, 0.05), max(h - 2 * t, 0.05), 0.01, at: SIMD3(w / 2, h / 2, 0), glass, chamfer: 0))
        if w > 0.8 { g.addChildNode(part(0.035, h - 2 * t, 0.06, at: SIMD3(w / 2, h / 2, 0), trim)) }
        g.addChildNode(part(w + 0.08, 0.03, 0.16, at: SIMD3(w / 2, -0.015, into * 0.05), trim))
        return g
    }

    private static func edge(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ mat: SCNMaterial) -> SCNNode {
        let d = b - a
        let L = simd_length(d)
        let cyl = SCNCylinder(radius: 0.012, height: CGFloat(max(L, 0.001)))
        cyl.materials = [mat]
        let n = SCNNode(geometry: cyl)
        n.simdPosition = (a + b) / 2
        let up = SIMD3<Float>(0, 1, 0), dir = L > 0 ? d / L : up
        let axis = simd_cross(up, dir)
        if simd_length(axis) > 1e-5 {
            n.simdOrientation = simd_quatf(angle: acos(max(-1, min(1, simd_dot(up, dir)))), axis: simd_normalize(axis))
        }
        return n
    }
}

// MARK: - walls over the camera

private struct WallsInRoomView: View {
    let session: ARSession
    let method: RGBScanResult.Method
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            WallsARView(session: session, method: method).ignoresSafeArea()
            VStack(spacing: 8) {
                Text("Walk around: each found wall is drawn where the iPhone thinks it is. Orange walls had few points.")
                    .font(.callout)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(10)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                Button("Done", action: close).buttonStyle(.borderedProminent)
            }
            .padding()
        }
    }
}

private struct WallsARView: UIViewRepresentable {
    let session: ARSession
    let method: RGBScanResult.Method

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.automaticallyUpdatesLighting = false
        let root = SCNNode()
        let fit = method.fit
        guard fit.ok, let walls = fit.walls, let rot = fit.rot, let floor = fit.floor else { return view }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let height = method.heightFromDepth ?? fit.height ?? 2.4
        for w in walls where w.length >= 0.2 {
            let a = R.transpose * SIMD2(w.a[0], w.a[1]), b = R.transpose * SIMD2(w.b[0], w.b[1])
            let pa = RGBConvert.arkitPoint(SIMD3(a.x, a.y, floor)), pb = RGBConvert.arkitPoint(SIMD3(b.x, b.y, floor))
            let d = pb - pa
            let len = simd_length(SIMD2(d.x, d.z))
            let box = SCNBox(width: CGFloat(len), height: CGFloat(height), length: 0.01, chamferRadius: 0)
            let mat = SCNMaterial()
            mat.diffuse.contents = (w.seen >= 0.5 ? UIColor.systemTeal : UIColor.systemOrange).withAlphaComponent(0.35)
            mat.isDoubleSided = true
            mat.lightingModel = .constant
            box.materials = [mat]
            let node = SCNNode(geometry: box)
            node.simdPosition = SIMD3((pa.x + pb.x) / 2, pa.y + Float(height) / 2, (pa.z + pb.z) / 2)
            node.simdEulerAngles = SIMD3(0, -atan2(d.z, d.x), 0)
            root.addChildNode(node)
            let edge = SCNBox(width: CGFloat(len), height: 0.02, length: 0.02, chamferRadius: 0)
            let em = SCNMaterial()
            em.diffuse.contents = UIColor.white
            em.lightingModel = .constant
            edge.materials = [em]
            let e = SCNNode(geometry: edge)
            e.simdPosition = SIMD3(node.simdPosition.x, pa.y + 0.01, node.simdPosition.z)
            e.simdEulerAngles = node.simdEulerAngles
            root.addChildNode(e)
        }
        view.scene.rootNode.addChildNode(root)
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}

// MARK: - capture

@MainActor @Observable
final class LocalRGBScanCapture {
    struct SavedScan { let url: URL; let date: Date; let area: Double? }

    private struct GridCell: Hashable { let x: Int; let y: Int; let z: Int }

    let session = ARSession()
    private let imageContext = CIContext(options: [.cacheIntermediates: false])
    private var frames: [RGBCaptureFile.Frame] = []
    private var frameIds: [Int] = []
    private var nextFrameId = 0
    private var worldPoints: [GridCell: (SIMD3<Float>, Int)] = [:]
    /// Every sighting of each ARKit point by its identifier: ARKit refines a point each time it sees it again, and
    /// the grid above keeps only the first guess (the iPhone's points sat 11 to 16 cm from the LiDAR walls).
    private var tracks: [UInt64: RGBCaptureFile.Track] = [:]
    private static let maxTracks = 150000
    private var lastPointTime: TimeInterval = 0
    private var denseFrames: [RGBCaptureFile.Frame] = []
    private var lastDenseTime: TimeInterval = 0
    /// Up to 600 small pictures, three a second: about 3 minutes 20 seconds of scanning.
    private static let maxDense = 600
    /// The camera's turn at the last frame, to keep small pictures for moments the iPhone turns slowly (less blur).
    private var lastPose: simd_float4x4?
    private var lastPoseTime: TimeInterval = 0
    private var lastSamplePose: simd_float4x4?
    private var lastSampleTime: TimeInterval = 0
    private var sampleInterval: TimeInterval = 0.45
    private static let maxFrames = 64
    private static let maxPoints = 80000
    private var firstTimestamp: TimeInterval?
    private var lastTimestamp: TimeInterval?
    private var coaching = false
    private var coachMemory = RGBCoachMemory()
    /// The walls' floor edges from the lines in the camera pictures (RGBSeams.swift).
    private var seamMap = RGBSeamMap()
    private var seamBusy = false
    /// Which walk the background line finder and coach work for: a reply from a cancelled walk must not touch the
    /// next one (its walls, its coach or its busy flags).
    private var walk = 0
    private var seamWalls: [(SIMD2<Double>, SIMD2<Double>, Double)] = []
    /// The wall lines traced from the pictures, the way the LiDAR scan traces them (RGBEdgeTracer.swift): where
    /// each picture shows a wall meeting the ceiling or the floor. Labelled about three times a second.
    private(set) var tracer: RGBEdgeTracer?
    /// What the tracer shows right now (worked out when a picture is added, with ARKit's points).
    private(set) var traced = TracedLines()
    /// The lines drawn over the camera and the walls doors and windows go on: ARKit's walls and the traced ones
    /// together (`CameraOnlyLiveEdgePlan`), with a memory so a stretch at a limit doesn't flicker.
    private(set) var liveEdges = CameraOnlyLiveEdgePlan.Result()
    private var edgeMemory = CameraOnlyLiveEdgePlan.Memory()
    /// Doors and windows found so far during the scan: ARKit's, and the door and window model's on a picture every
    /// 2 seconds, placed on the walls drawn so far.
    private(set) var liveOpenings: [RGBFurniture.Opening] = []
    @ObservationIgnored private var openingModel: RGBOpenings.Loaded?
    @ObservationIgnored private var openingBusy = false
    @ObservationIgnored private var openingLast: TimeInterval = 0
    @ObservationIgnored private var openingSeen: [RGBOpenings.Sighting] = []
    @ObservationIgnored private var openingIndex = 0
    /// Furniture named from the pictures (RGBObjects): each labelled picture votes for what every ARKit point in view
    /// landed on.
    private(set) var liveObjects: [RGBObjects.Found] = []
    @ObservationIgnored private var objectVotes = RGBObjects.Votes<GridCell>()
    @ObservationIgnored private var wallLabels: RGBWallLabels?
    @ObservationIgnored private var labelsLoading = false
    @ObservationIgnored private var retryLabelsAt: TimeInterval = 0
    @ObservationIgnored private var traceBusy = false
    @ObservationIgnored private var lastTraceTime: TimeInterval = 0
    private(set) var isScanning = false
    private(set) var sessionLive = false
    private(set) var processing: String?
    private(set) var result: RGBScanResult?
    /// The folder of the scan whose result shows, so a fixed room is saved with it.
    private var resultDir: URL?
    private var pendingScans: Set<String> = []

    func isProcessing(_ scan: SavedScan) -> Bool {
        pendingScans.contains(scan.url.lastPathComponent)
    }
    private(set) var notice: String?
    private(set) var status = "Starting the camera"
    private(set) var trackingHint: String?
    private(set) var coach = RGBCoachState()
    private(set) var cameraXY: SIMD2<Double>?
    private(set) var headingXY: SIMD2<Double>?
    private(set) var saved: [SavedScan] = []
    /// ARKit's walls squared to the room, joined and met at the corners, for the lines over the camera.
    private(set) var liveWalls = RGBLiveWalls.Result()
    private(set) var floorGuess: Double?
    /// ARKit's floor height (fit world z), before the coach has one.
    private(set) var liveFloor: Double?
    /// ARKit's tables and seats while scanning, drawn as boxes over the camera.
    private(set) var liveSurfaces: [RGBCaptureFile.Plane] = []
    private var lastSurfaceUpdate: TimeInterval = 0
    var pointCount: Int { worldPoints.count }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported, !isScanning else { return }
        reset()
        let me = showing
        processing = "Checking camera access"
        Task {
            let granted = await CameraPermission.ensureGranted()
            guard showing == me else { return }
            processing = nil
            guard granted else {
                notice = "Camera access is off. Allow camera access in Settings, then try again."
                return
            }
            startCamera()
        }
    }

    private var cameraStartedAt: TimeInterval = 0

    private func startCamera() {
        cameraStartedAt = ProcessInfo.processInfo.systemUptime
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.isAutoFocusEnabled = true
        // ARKit's flat surfaces need no LiDAR; on A12 and later it also says what each one is (table, seat, door...).
        configuration.planeDetection = [.horizontal, .vertical]
        // In particular: no sceneDepth, smoothedSceneDepth, sceneReconstruction or RoomPlan.
        isScanning = true
        sessionLive = true
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func stopCamera() {
        session.pause()
        isScanning = false
        sessionLive = false
    }

    /// Which scan the screen shows. Work still running for an older scan (finished, then Done or Scan Again before
    /// its doors and depth models came in) checks this and keeps its hands off the screen; its own save still happens.
    private var showing = 0

    func closeResult() {
        showing += 1
        stopCamera()
        result = nil
        resultDir = nil
        processing = nil
        loadSaved()
    }

    func reset() {
        showing += 1
        stopCamera()
        result = nil
        resultDir = nil
        processing = nil
        notice = nil
        status = "Starting the camera"
        trackingHint = nil
        coach = RGBCoachState()
        coachMemory = RGBCoachMemory()
        liveSurfaces = []
        lastSurfaceUpdate = 0
        liveWalls = RGBLiveWalls.Result()
        liveFloor = nil
        floorGuess = nil
        seamMap = RGBSeamMap()
        seamBusy = false
        tracer = nil
        traced = TracedLines()
        liveEdges = CameraOnlyLiveEdgePlan.Result()
        edgeMemory = CameraOnlyLiveEdgePlan.Memory()
        liveOpenings = []
        openingSeen = []
        openingIndex = 0
        openingLast = 0
        liveObjects = []
        objectVotes = RGBObjects.Votes<GridCell>()
        traceBusy = false
        lastTraceTime = 0
        coaching = false
        walk += 1
        seamWalls = []
        cameraXY = nil
        headingXY = nil
        frames.removeAll(keepingCapacity: true)
        frameIds.removeAll(keepingCapacity: true)
        nextFrameId = 0
        worldPoints.removeAll(keepingCapacity: true)
        tracks.removeAll(keepingCapacity: true)
        denseFrames.removeAll(keepingCapacity: true)
        lastPointTime = 0
        lastDenseTime = 0
        lastPose = nil
        lastSamplePose = nil
        lastSampleTime = 0
        sampleInterval = 0.45
        firstTimestamp = nil
        lastTimestamp = nil
    }

    /// ARKit's points at camera rate, and a small picture three times a second for the depth-from-matching test and
    /// the 3D photo model (the 2-second pictures above often share nothing with their neighbours). Each small picture
    /// waits, up to 0.6 seconds, for a frame where the iPhone turns under 30 degrees a second, so fewer are blurred;
    /// 1024 pixels at quality 0.8 (640 at 0.7 until 2026-12-15, when the 3D photo model looked painted).
    func readPoints() {
        guard isScanning, let frame = session.currentFrame, frame.timestamp >= cameraStartedAt,
              frame.timestamp != lastPointTime else { return }
        lastPointTime = frame.timestamp
        guard case .normal = frame.camera.trackingState else { return }
        traceEdges(frame)
        let newest = nextFrameId - 1
        if let cloud = frame.rawFeaturePoints {
            for (i, point) in cloud.points.enumerated() {
                guard point.x.isFinite, point.y.isFinite, point.z.isFinite, simd_length(point) < 1000 else { continue }
                let id = cloud.identifiers[i]
                if tracks[id] != nil { tracks[id]!.add(point) }
                else if tracks.count < Self.maxTracks { tracks[id] = .init(point) }
                guard worldPoints.count < Self.maxPoints else { continue }
                let cell = GridCell(x: Int(floor(point.x / 0.045)), y: Int(floor(point.y / 0.045)), z: Int(floor(point.z / 0.045)))
                if worldPoints[cell] == nil { worldPoints[cell] = (point, newest) }
            }
        }
        var turnRate = Float.infinity  // radians a second since the last frame
        if let last = lastPose, frame.timestamp > lastPoseTime {
            let a = simd_float3x3(SIMD3(last.columns.0.x, last.columns.0.y, last.columns.0.z),
                                  SIMD3(last.columns.1.x, last.columns.1.y, last.columns.1.z),
                                  SIMD3(last.columns.2.x, last.columns.2.y, last.columns.2.z))
            let t = frame.camera.transform
            let b = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z),
                                  SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z),
                                  SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
            let r = a.transpose * b
            let c = max(-1, min(1, (r.columns.0.x + r.columns.1.y + r.columns.2.z - 1) / 2))
            turnRate = acos(c) / Float(frame.timestamp - lastPoseTime)
        }
        lastPose = frame.camera.transform
        lastPoseTime = frame.timestamp
        let sinceSmall = frame.timestamp - lastDenseTime
        if sinceSmall >= 1.0 / 3, turnRate < 0.52 || sinceSmall >= 0.6, denseFrames.count < Self.maxDense {
            let image = CIImage(cvPixelBuffer: frame.capturedImage)
            let scale = min(1, 1024 / max(image.extent.width, image.extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let extent = scaled.extent.integral
            if let jpeg = imageContext.jpegRepresentation(
                of: scaled.clampedToExtent().cropped(to: extent), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.8]) {
                let k = frame.camera.intrinsics, sc = Float(scale)
                denseFrames.append(.init(uptimeSeconds: frame.timestamp, jpeg: jpeg, width: Int(extent.width),
                                         height: Int(extent.height),
                                         intrinsicsColumnMajor: [k.columns.0.x * sc, k.columns.0.y * sc, k.columns.0.z,
                                                                 k.columns.1.x * sc, k.columns.1.y * sc, k.columns.1.z,
                                                                 k.columns.2.x * sc, k.columns.2.y * sc, k.columns.2.z],
                                         cameraToWorldColumnMajor: Self.columns(frame.camera.transform)))
                lastDenseTime = frame.timestamp
            }
        }
    }

    func sample() {
        guard isScanning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let frame = session.currentFrame, frame.timestamp >= cameraStartedAt, now - frame.timestamp < 5 else {
            if now - cameraStartedAt >= 5 {
                trackingHint = "The camera is not sending pictures. If it stays frozen, cancel and start again."
            }
            return
        }
        let pose = frame.camera.transform
        let pos = RGBConvert.fitPoint(SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z))
        let fwd = RGBConvert.fitPoint(-SIMD3(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z))
        cameraXY = SIMD2(pos.x, pos.y)
        headingXY = SIMD2(fwd.x, fwd.y)
        guard case .normal = frame.camera.trackingState else {
            trackingHint = "Slow down and point at something with detail, like a picture or a shelf."
            return
        }
        trackingHint = nil
        if frame.timestamp - lastSurfaceUpdate > 0.4 {
            lastSurfaceUpdate = frame.timestamp
            let planes = currentPlanes()
            liveSurfaces = planes.filter { $0.kind == "table" || $0.kind == "seat" }
            liveWalls = RGBLiveWalls.find(planes: planes, theta: coach.theta, outline: coach.outline, seams: seamWalls)
            liveFloor = RGBConvert.trustedFloor(planes, points: worldPoints.values.map { (SIMD2(Double($0.0.x), Double($0.0.z)), Double($0.0.y)) },
                                                cameraHeights: frames.map { Double($0.cameraToWorldColumnMajor[13]) }
                                                    + [Double(pose.columns.3.y)])
            // Until ARKit names the floor, the lines are drawn on the lowest level surface well below the iPhone,
            // or 1.35 m below it (held in the hand): without a floor no wall line showed for the first half
            // minute of Eli's 2026-12-12 scan. Only the drawing uses this guess, never the measuring.
            let camY = Double(pose.columns.3.y)
            floorGuess = planes.filter { $0.horizontal && Double($0.transformColumnMajor[13]) < camY - 0.7 }
                .map { Double($0.transformColumnMajor[13]) }.min() ?? camY - 1.35
            planEdges()
            placeLiveOpenings(planes)
        }
        lookForSeams(frame)
        if frame.timestamp > lastSampleTime + sampleInterval, isDistinct(from: lastSamplePose, to: pose) {
            let image = CIImage(cvPixelBuffer: frame.capturedImage)
            let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let extent = scaled.extent.integral
            let resized = scaled.clampedToExtent().cropped(to: extent)
            if let jpeg = imageContext.jpegRepresentation(
                of: resized, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.78]) {
                // Cover the full walk instead of silently dropping the end of a longer scan.
                if frames.count >= Self.maxFrames {
                    let keep = frames.indices.filter { $0.isMultiple(of: 2) }
                    frames = keep.map { frames[$0] }
                    frameIds = keep.map { frameIds[$0] }
                    sampleInterval *= 2
                }
                let k = frame.camera.intrinsics
                let xs = Float(scale), ys = Float(scale)
                frames.append(.init(uptimeSeconds: frame.timestamp, jpeg: jpeg, width: Int(extent.width),
                                    height: Int(extent.height),
                                    intrinsicsColumnMajor: [k.columns.0.x * xs, k.columns.0.y * ys, k.columns.0.z,
                                                            k.columns.1.x * xs, k.columns.1.y * ys, k.columns.1.z,
                                                            k.columns.2.x * xs, k.columns.2.y * ys, k.columns.2.z],
                                    cameraToWorldColumnMajor: Self.columns(pose)))
                frameIds.append(nextFrameId)
                nextFrameId += 1
                if let f = frames.last { lookForOpenings(f) }
                lastSampleTime = frame.timestamp
                lastSamplePose = pose
            }
        }
        if firstTimestamp == nil { firstTimestamp = frame.timestamp }
        lastTimestamp = frame.timestamp
        let seconds = Int(frame.timestamp - (firstTimestamp ?? frame.timestamp))
        status = "\(seconds / 60):\(String(format: "%02d", seconds % 60)) scanned"
    }

    /// Which saved picture each point belongs to: the newest kept picture taken no later than when it was seen.
    private func pointTags(_ ids: [Int], _ pointIds: [Int]) -> [Int] {
        pointIds.map { t in
            var lo = 0, hi = ids.count
            while lo < hi { let mid = (lo + hi) / 2; if ids[mid] <= t { lo = mid + 1 } else { hi = mid } }
            return max(0, lo - 1)
        }
    }

    /// `full`: with every point sighting and the small pictures (for the saved file only; the coach's look every
    /// 1.5 seconds doesn't need them).
    private func snapshot(full: Bool = false) -> RGBCaptureFile {
        let values = Array(worldPoints.values)
        let tags = pointTags(frameIds, values.map(\.1))
        return RGBCaptureFile(frames: frames, worldPointsXYZ: values.flatMap { [$0.0.x, $0.0.y, $0.0.z] },
                              pointFrameIndex: tags,
                              scanSeconds: lastTimestamp.flatMap { l in firstTimestamp.map { l - $0 } },
                              planes: currentPlanes(), tracks: full ? RGBCaptureFile.Tracks(Array(tracks.values)) : nil,
                              denseFrames: full && !denseFrames.isEmpty ? denseFrames : nil,
                              namedObjects: liveObjects.isEmpty ? nil : liveObjects.map {
                                  RGBCaptureFile.NamedObject(kind: $0.kind, cornersXY: $0.corners.flatMap { [$0.x, $0.y] },
                                                             bottom: $0.bottom, top: $0.top)
                              })
    }

    /// The lines in this camera picture, laid on the floor (one picture at a time, off the main thread).
    private func lookForSeams(_ frame: ARFrame) {
        guard !seamBusy, let floorZ = coach.floorZ ?? liveFloor else { return }
        let buf = frame.capturedImage
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard CVPixelBufferGetPlaneCount(buf) >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(buf, 0) else { return }
        let W = CVPixelBufferGetWidthOfPlane(buf, 0), H = CVPixelBufferGetHeightOfPlane(buf, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
        let step = max(1, W / 480)
        let w = W / step, h = H / step
        let src = base.assumingMemoryBound(to: UInt8.self)
        // The brightness plane, 4 x 4 blocks averaged (about 480 x 360).
        var grey = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var sum = 0
                for dy in 0..<step { let r = src + (y * step + dy) * row + x * step; for dx in 0..<step { sum += Int(r[dx]) } }
                grey[y * w + x] = UInt8(sum / (step * step))
            }
        }
        let k = frame.camera.intrinsics
        let fit = RGBConvert.fitFrame(cameraToWorld: Self.columns(frame.camera.transform),
                                      intrinsics: [k.columns.0.x, k.columns.0.y, k.columns.0.z, k.columns.1.x, k.columns.1.y,
                                                   k.columns.1.z, k.columns.2.x, k.columns.2.y, k.columns.2.z],
                                      width: W, height: H)
        seamBusy = true
        let mine = walk
        Task {
            let segs = await Task.detached(priority: .utility) { RGBLines.detect(grey, w: w, h: h) }.value
            guard self.walk == mine else { return }
            self.seamBusy = false
            guard self.isScanning else { return }
            self.seamMap.add(segs, frame: fit, imageW: w, imageH: h, floorZ: floorZ)
        }
    }

    /// Runs the door and window model on a kept picture, at most one every 2 seconds and one at a time.
    private func lookForOpenings(_ f: RGBCaptureFile.Frame) {
        guard RGBOpenings.available, !openingBusy, f.uptimeSeconds - openingLast >= 2 else { return }
        openingBusy = true
        openingLast = f.uptimeSeconds
        let frame = RGBConvert.fitFrame(cameraToWorld: f.cameraToWorldColumnMajor, intrinsics: f.intrinsicsColumnMajor,
                                        width: f.width, height: f.height)
        let jpeg = f.jpeg, index = openingIndex, loaded = openingModel
        openingIndex += 1
        let mine = walk
        Task {
            let (model, seen) = await Task.detached(priority: .utility) { () -> (RGBOpenings.Loaded?, [RGBOpenings.Sighting]) in
                guard let m = loaded ?? RGBOpenings.load() else { return (nil, []) }
                return (m, (try? RGBOpenings.look(m.model, jpeg: jpeg, frame: frame, index: index)) ?? [])
            }.value
            // This model is shared across walks. Always release it, even for a discarded result.
            self.openingBusy = false
            guard self.walk == mine else { return }
            if let model { self.openingModel = model }
            guard self.isScanning, !seen.isEmpty else { return }
            self.openingSeen += seen
            self.placeLiveOpenings(self.currentPlanes())
        }
    }

    /// The lines over the camera from ARKit's walls and the traced ones, once either changes.
    private func planEdges() {
        guard let floor = coach.floorZ ?? liveFloor ?? floorGuess else { return }
        liveEdges = CameraOnlyLiveEdgePlan.plan(live: liveWalls.walls.map { ($0.a, $0.b) }, floor: floor,
                                                top: coach.ceilingZ ?? floor + 2.4, traced: traced.walls,
                                                corners: traced.corners, tracedFloor: traced.floorZ,
                                                tracedTop: traced.ceilingZ, memory: &edgeMemory)
    }

    /// The doors and windows placed on the walls drawn so far, the same walls the lines show (Codex, 2026-12-15:
    /// placed on the traced walls only, tracing one wall dropped the doors and windows on the others).
    private func placeLiveOpenings(_ planes: [RGBCaptureFile.Plane]) {
        let segs = liveEdges.walls
        guard let floor = coach.floorZ ?? liveFloor ?? floorGuess, !segs.isEmpty else {
            liveOpenings = []
            return
        }
        var fit = RGBRoomFit.Result(ok: true, floor: floor, ceiling: coach.ceilingZ)
        fit.rot = [[1, 0], [0, 1]]
        fit.walls = segs.map { a, b in
            RGBRoomFit.Wall(a: [a.x, a.y], b: [b.x, b.y], axis: abs(b.y - a.y) > abs(b.x - a.x) ? 0 : 1,
                            length: simd_distance(a, b), seen: 1)
        }
        liveOpenings = RGBOpenings.merged(arkit: RGBFurniture.openings(planes, fit: fit),
                                          pictures: RGBOpenings.place(openingSeen, fit: fit))
    }

    /// Labels this camera picture (off the main thread) and adds its wall edges to the traced lines.
    private func traceEdges(_ frame: ARFrame) {
        guard frame.timestamp - lastTraceTime >= 0.3, !traceBusy else { return }
        guard let labeller = wallLabels else {
            if !labelsLoading, frame.timestamp >= retryLabelsAt {
                labelsLoading = true
                Task {
                    let loaded = await Task.detached(priority: .utility) { RGBWallLabels() }.value
                    self.labelsLoading = false
                    self.wallLabels = loaded
                    if loaded == nil { self.retryLabelsAt = ProcessInfo.processInfo.systemUptime + 10 }
                }
            }
            return
        }
        guard let floorZ = coach.floorZ ?? liveFloor ?? floorGuess else { return }
        let theta = coach.theta ?? liveWalls.theta ?? 0
        let ceilingZ = coach.ceilingZ ?? floorZ + 2.4
        let k = frame.camera.intrinsics
        let res = frame.camera.imageResolution
        let fit = RGBConvert.fitFrame(cameraToWorld: Self.columns(frame.camera.transform),
                                      intrinsics: [k.columns.0.x, k.columns.0.y, k.columns.0.z, k.columns.1.x, k.columns.1.y,
                                                   k.columns.1.z, k.columns.2.x, k.columns.2.y, k.columns.2.z],
                                      width: Int(res.width), height: Int(res.height))
        let turns = RGBDepth.uprightTurns(fit)
        nonisolated(unsafe) let buffer = frame.capturedImage
        traceBusy = true
        lastTraceTime = frame.timestamp
        let mine = walk
        // Labelling, laying every picture again when the room's direction or heights move, and choosing what to
        // show all run off the main thread (one at a time: traceBusy).
        let start = tracer ?? RGBEdgeTracer(theta: theta, floorZ: floorZ, ceilingZ: ceilingZ)
        let keyed = worldPoints.map { ($0.key, RGBConvert.fitPoint($0.value.0)) }
        let votes = objectVotes
        Task {
            let done = await Task.detached(priority: .utility) { () -> (RGBEdgeTracer, TracedLines, [RGBObjects.Found])? in
                guard let labels = labeller.labels(buffer, turns: turns) else { return nil }
                let points = keyed.map(\.1)
                var t = start
                let zs = points.map(\.z).sorted()
                t.update(theta: theta, floorZ: floorZ, ceilingZ: ceilingZ,
                         pointsTop: zs.count > 2000 ? zs[Int(Double(zs.count) * 0.995)] : nil)
                t.add(RGBEdgeTracer.picture(labels, frame: fit))
                let shown = t.shown(points: points)
                votes.add(labels, frame: fit, points: keyed)
                let named = keyed.compactMap { k, p in votes.kind(k).map { (p, $0) } }
                let objects = RGBObjects.boxes(named, floorZ: t.floorZ, theta: t.theta)
                return (t, TracedLines(walls: shown.walls, corners: shown.corners, floorZ: t.floorZ, ceilingZ: t.ceilingZ),
                        objects)
            }.value
            guard self.walk == mine else { return }
            self.traceBusy = false
            guard self.isScanning, let (t, lines, objects) = done else { return }
            self.tracer = t
            self.traced = lines
            self.planEdges()
            self.placeLiveOpenings(self.currentPlanes())
            self.liveObjects = objects
        }
    }

    /// ARKit's flat surfaces right now.
    private func currentPlanes() -> [RGBCaptureFile.Plane] {
        (session.currentFrame?.anchors ?? []).compactMap { $0 as? ARPlaneAnchor }.map { a in
            let kind: String
            switch a.classification {
            case .table: kind = "table"
            case .seat: kind = "seat"
            case .floor: kind = "floor"
            case .wall: kind = "wall"
            case .ceiling: kind = "ceiling"
            case .door: kind = "door"
            case .window: kind = "window"
            default: kind = "none"
            }
            let b = a.geometry.boundaryVertices
            return RGBCaptureFile.Plane(kind: kind, horizontal: a.alignment == .horizontal,
                                        transformColumnMajor: Self.columns(a.transform),
                                        boundaryXZ: b.flatMap { [$0.x, $0.z] },
                                        width: a.planeExtent.width, height: a.planeExtent.height,
                                        centerX: a.center.x, centerZ: a.center.z)
        }
    }

    func coachTick() async {
        guard isScanning, !coaching, frames.count >= 12 else {
            if frames.count < 12 { coach.percent = max(coach.percent, min(10, frames.count)) }
            return
        }
        coaching = true
        let mine = walk
        defer { if walk == mine { coaching = false } }
        let snap = snapshot()
        let cam = cameraXY.map { SIMD3($0.x, $0.y, 0) }
        let fwd = headingXY.map { SIMD3($0.x, $0.y, 0) }
        let start = coachMemory
        let seams = seamMap
        let lastEdges = seamWalls
        let fallbackTheta = liveWalls.theta, fallbackFloor = liveFloor
        let (state, after, edges) = await Task.detached(priority: .userInitiated) {
            () -> (RGBCoachState, RGBCoachMemory, [(SIMD2<Double>, SIMD2<Double>, Double)]) in
            var memory = start
            let P = RGBConvert.fitPoints(snap)
            let st = RGBCoach.evaluate(points: P, frames: RGBConvert.fitFrames(snap),
                                       camera: cam, forward: fwd, planes: snap.planes ?? [], seams: lastEdges,
                                       memory: &memory)
            var edges: [(SIMD2<Double>, SIMD2<Double>, Double)] = []
            if let theta = st.theta ?? fallbackTheta, let floor = st.floorZ ?? fallbackFloor {
                edges = seams.walls(theta: theta, points: P, floorZ: floor)
            }
            return (st, memory, edges)
        }.value
        guard isScanning, walk == mine else { return }
        seamWalls = edges
        coachMemory = after
        coach = state
    }

    func finish() {
        guard isScanning else { return }
        sample()
        isScanning = false
        guard frames.count >= 3, pointCount >= 20, hasCaptureBaseline else {
            stopCamera()
            notice = "That scan was too short to measure. Walk around more of the room next time."
            return
        }
        // The walls need 10 pictures with points and 150 points on walls (RGBRoomFit's own minimums), so a shorter
        // walk is saved as it is for testing but not fitted.
        guard frames.count >= 10, pointCount >= 150 else {
            let snap = snapshot(full: true)
            let me = showing
            Task {
                let dir = await save(snap)
                guard showing == me else { return }
                if dir == nil { notice = "That short scan could not be saved." }
                loadSaved()
            }
            stopCamera()
            notice = "That scan was too short to measure. Walk around more of the room next time."
            return
        }
        // The camera keeps running so the found walls can be shown in the room afterwards.
        findRoom(in: snapshot(full: true), savedIn: nil)
    }

    /// Saves the capture when it is new, finds the room in it and saves the result beside it. It keeps going if
    /// Eli leaves the app: the system shows the progress, and the models move off the graphics chip once the app is
    /// in the background. Saving and the models run off the main thread, so the screen never stops (a capture is
    /// about 160 MB as text since the sharper pictures, which froze Finish Scan while it was written).
    private func findRoom(in snap: RGBCaptureFile, savedIn existing: URL?) {
        showing += 1
        let me = showing
        resultDir = nil
        notice = nil
        processing = existing == nil ? "Saving the scan" : "Finding the room"
        result = nil
        // Only the depth models this iPhone has (a reopened scan asked for every model before).
        let kinds = RGBDepthKind.allCases.filter { RGBDepth.available($0) }
        let keep = RGBKeepRunning(title: "Finding the room",
                                  steps: 1 + snap.frames.count * kinds.count + min(snap.frames.count, RGBProcess.openingPictures) + 4)
        Task {
            var dir = existing
            if dir == nil {
                dir = await save(snap)
                if dir != nil { keep.step("Saved") }
                else if showing == me { notice = "This scan could not be saved. It will be lost when you leave." }
                if showing == me { processing = "Finding the room" }
            }
            if let dir { pendingScans.insert(dir.lastPathComponent) }
            let r = await Task.detached(priority: .userInitiated) { () -> RGBScanResult in
                RGBProcess.run(snap, kinds: kinds, progress: { msg in
                    Task { @MainActor in
                        keep.step(msg)
                        if self.showing == me, self.processing != nil { self.processing = msg }
                    }
                }, partial: { r in
                    Task { @MainActor in if self.showing == me, self.processing != nil, !r.methods.isEmpty { self.result = r } }
                })
            }.value
            var savedResult = false
            if let dir {
                if !r.methods.isEmpty {
                    savedResult = await Task.detached(priority: .userInitiated) {
                        do {
                            try LocalScanFiles.saveResult(r, in: dir)
                            return true
                        } catch { return false }
                    }.value
                }
                pendingScans.remove(dir.lastPathComponent)
            }
            keep.end(success: savedResult)
            guard showing == me else {
                if !isScanning, processing == nil, result == nil { loadSaved() }
                return
            }
            processing = nil
            guard !r.methods.isEmpty else {
                stopCamera()
                notice = "No floor plan was produced."
                return
            }
            resultDir = dir
            result = r
            if dir != nil, !savedResult {
                notice = "The scan was saved, but its floor plan could not be saved. Reopen the scan to try again."
            }
        }
    }

    // MARK: - files

    /// Where the camera-only scans are kept: Application Support, which iOS never clears to make room, left out of
    /// backups so a room's pictures stay on the iPhone. Scans kept in Caches by earlier builds move here once
    /// (`LocalScanFolderMove`: moved, never deleted, never overwritten).
    nonisolated private static let root: URL? = {
        let fm = FileManager.default
        guard let support = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        else { return nil }
        var root = support.appendingPathComponent("LocalRGBPrototype", isDirectory: true)
        try? fm.createDirectory(at: root.appendingPathComponent("scans", isDirectory: true), withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        if let caches = try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            let old = caches.appendingPathComponent("LocalRGBPrototype/scans", isDirectory: true)
            _ = LocalScanFolderMove.move(from: old, to: root.appendingPathComponent("scans", isDirectory: true))
        }
        return root
    }()

    /// App-private local storage. Never enters the project store, Photos, or the LabKey queue.
    private func save(_ snap: RGBCaptureFile) async -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let root = Self.root else { return nil }
            return try? LocalScanFiles.saveCapture(JSONEncoder().encode(snap), under: root, stamp: stamp)
        }.value
    }

    func loadSaved() {
        guard let root = Self.root?.appendingPathComponent("scans", isDirectory: true),
              let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])
        else { saved = []; return }
        saved = dirs.compactMap { d -> SavedScan? in
            let date = (try? d.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let r = (try? Data(contentsOf: d.appendingPathComponent("result.json")))
                .flatMap { try? JSONDecoder().decode(RGBScanResult.self, from: $0) }
            // The same method the result screen opens on.
            let best: Double? = r.flatMap { result in
                guard !result.methods.isEmpty else { return nil }
                let fit = result.methods[result.index(of: nil)].fit
                guard fit.ok, fit.coverageWarning == nil else { return nil }
                return fit.area
            }
            return SavedScan(url: d, date: date, area: best)
        }
        .sorted { $0.date > $1.date }
    }

    /// The fixed room as the method named Fixed, first in the list, replacing an earlier fix, saved with the scan.
    func keepFixed(_ m: RGBScanResult.Method) {
        guard var r = result else { return }
        r.methods.removeAll { $0.name == "Fixed" }
        r.methods.insert(m, at: 0)
        result = r
        guard let resultDir else {
            notice = "These edits are temporary. This scan has no saved copy."
            return
        }
        do {
            try LocalScanFiles.saveResult(r, in: resultDir)
            notice = nil
        } catch {
            notice = "Your edits could not be saved. They will be lost when you leave."
        }
    }

    // Decoding JSON checks element types, but the renderer also indexes coordinates in pairs.
    nonisolated private static func canDisplay(_ r: RGBScanResult) -> Bool {
        guard !r.methods.isEmpty else { return false }
        for method in r.methods {
            if let rot = method.fit.rot, rot.count != 2 || rot.contains(where: { $0.count != 2 }) { return false }
            for w in method.fit.walls ?? [] where w.a.count < 2 || w.b.count < 2 { return false }
            for o in method.openings ?? [] where o.a.count < 2 || o.b.count < 2 { return false }
        }
        return true
    }

    func open(_ s: SavedScan) {
        guard !isProcessing(s), processing == nil, !isScanning else { return }
        showing += 1
        let me = showing
        notice = nil
        resultDir = nil
        processing = "Opening scan"
        let dir = s.url
        Task {
            let (stored, capture) = await Task.detached(priority: .userInitiated) { () -> (RGBScanResult?, RGBCaptureFile?) in
                if let data = try? Data(contentsOf: dir.appendingPathComponent("result.json")),
                   let r = try? JSONDecoder().decode(RGBScanResult.self, from: data), Self.canDisplay(r) {
                    return (r, nil)
                }
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("capture.json")),
                      let snap = try? JSONDecoder().decode(RGBCaptureFile.self, from: data),
                      !snap.frames.isEmpty, snap.worldPointsXYZ.count.isMultiple(of: 3),
                      snap.planes?.allSatisfy({ $0.transformColumnMajor.count == 16 && $0.boundaryXZ.count.isMultiple(of: 2) }) ?? true,
                      snap.frames.allSatisfy({
                          $0.width > 0 && $0.height > 0 && $0.cameraToWorldColumnMajor.count == 16
                              && $0.intrinsicsColumnMajor.count == 9
                      }) else { return (nil, nil) }
                return (nil, snap)
            }.value
            guard showing == me else { return }
            processing = nil
            if let stored {
                sessionLive = false
                result = stored
                resultDir = dir
            } else if let capture {
                findRoom(in: capture, savedIn: dir)
            } else {
                notice = "This scan could not be opened. Its files have been left in place."
            }
        }
    }

    private var hasCaptureBaseline: Bool {
        guard let first = frames.first else { return false }
        let position: (RGBCaptureFile.Frame) -> SIMD3<Float> = { frame in
            let m = frame.cameraToWorldColumnMajor
            return SIMD3<Float>(m[12], m[13], m[14])
        }
        let origin = position(first)
        return frames.contains { simd_distance(origin, position($0)) >= 0.25 }
    }

    private func isDistinct(from old: simd_float4x4?, to new: simd_float4x4) -> Bool {
        guard let old else { return true }
        let delta = old.columns.3 - new.columns.3
        return simd_length(delta) >= 0.13 || simd_dot(old.columns.2, new.columns.2) < 0.972
    }

    private static func columns(_ m: simd_float4x4) -> [Float] {
        (0..<4).flatMap { c in (0..<4).map { r in m[c][r] } }
    }
}
#endif
