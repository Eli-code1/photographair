#if DEBUG
import ARKit
import CoreImage
import ImageIO
import SceneKit
import SwiftUI
import simd

/// Camera-only room scan, a test build for an iPhone without LiDAR. Local only: it never writes a production
/// Room, starts sync, or sends anything. Scans stay in the app's own Caches folder.
@MainActor
struct LocalRGBScanPrototypeView: View {
    @State private var capture = LocalRGBScanCapture()
    @State private var showWalls = false
    @State private var method = 0

    var body: some View {
        NavigationStack {
            Group {
                if !ARWorldTrackingConfiguration.isSupported {
                    ContentUnavailableView("Run This on an iPhone", systemImage: "camera.fill",
                                           description: Text("The camera scan needs a real iPhone or iPad."))
                } else if capture.isScanning {
                    scanning
                } else if let p = capture.processing {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(p).font(.callout).monospacedDigit().multilineTextAlignment(.center)
                        Text("Keep this screen open: finding the room takes a minute or two.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else if let r = capture.result {
                    ResultView(result: r, method: $method, canShowWalls: capture.sessionLive,
                               showWalls: $showWalls, scanAgain: { capture.start() }, done: { capture.closeResult() })
                } else {
                    home
                }
            }
            .navigationTitle("Camera-Only Scan")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear { capture.stopCamera() }
            // The screen stays on while scanning and finding the room: a locked iPhone pauses the work.
            .onChange(of: capture.isScanning || capture.processing != nil, initial: true) { _, busy in
                UIApplication.shared.isIdleTimerDisabled = busy
            }
            .fullScreenCover(isPresented: $showWalls) {
                if let r = capture.result, r.methods.indices.contains(method) {
                    WallsInRoomView(session: capture.session, method: r.methods[method]) { showWalls = false }
                }
            }
        }
    }

    private var home: some View {
        List {
            Section {
                Button {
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
                            capture.open(s)
                        } label: {
                            HStack {
                                Text(s.date, format: .dateTime.month().day().hour().minute())
                                Spacer()
                                if let a = s.area {
                                    Text(String(format: "%.1f m²", a)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                    }
                }
            }
        }
        .task { capture.loadSaved() }
    }

    private var scanning: some View {
        ZStack(alignment: .top) {
            LocalRGBCameraPreview(session: capture.session)
                .ignoresSafeArea()
                .accessibilityLabel("Live camera")
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    MiniPlan(state: capture.coach, camera: capture.cameraXY, heading: capture.headingXY)
                        .frame(width: 150, height: 150)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(capture.coach.percent)%")
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .accessibilityLabel("\(capture.coach.percent) percent complete")
                        ProgressView(value: Double(capture.coach.percent), total: 100)
                            .tint(capture.coach.percent >= 95 ? .green : .orange)
                        Text(capture.status)
                            .font(.caption)
                            .monospacedDigit()
                            .accessibilityIdentifier("rgbCaptureStatus")
                    }
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                }
                Text(capture.trackingHint ?? capture.coach.hint)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: Capsule())
                Spacer()
                HStack(spacing: 16) {
                    Button("Cancel", role: .cancel) { capture.reset() }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    Button("Finish Scan") { capture.finish() }
                        .buttonStyle(.borderedProminent)
                        .tint(capture.coach.percent >= 95 ? .green : .accentColor)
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
            while capture.isScanning && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await capture.coachTick()
            }
        }
    }
}

// MARK: - live floor plan

private struct MiniPlan: View {
    let state: RGBCoachState
    let camera: SIMD2<Double>?
    let heading: SIMD2<Double>?

    var body: some View {
        Canvas { ctx, size in
            // Framed on the walls only, so the plan doesn't zoom as you walk; you stay at its edge if outside.
            var pts: [SIMD2<Double>] = state.walls.flatMap { [$0.a, $0.b] }
            if pts.isEmpty, let c = camera { pts.append(c) }
            guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(),
                  let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else {
                ctx.draw(Text("Floor plan").font(.caption2).foregroundStyle(.white.opacity(0.7)),
                         at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let span = max(maxX - minX, maxY - minY, 2.0)
            let s = (min(size.width, size.height) - 16) / span
            let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
            func p(_ v: SIMD2<Double>) -> CGPoint {
                CGPoint(x: size.width / 2 + (v.x - cx) * s, y: size.height / 2 - (v.y - cy) * s)
            }
            for w in state.walls {
                var path = Path()
                path.move(to: p(w.a)); path.addLine(to: p(w.b))
                ctx.stroke(path, with: .color(w.state == .settled ? .green : .orange), lineWidth: 3)
            }
            if let m = state.weakest {
                let q = p(m)
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(.orange))
            }
            if let c = camera {
                var q = p(c)
                q.x = min(max(q.x, 6), size.width - 6)
                q.y = min(max(q.y, 6), size.height - 6)
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(.white))
                if let h = heading, simd_length(h) > 0.1 {
                    let d = simd_normalize(h)
                    var path = Path()
                    path.move(to: q)
                    path.addLine(to: CGPoint(x: q.x + d.x * 16, y: q.y - d.y * 16))
                    ctx.stroke(path, with: .color(.white), lineWidth: 2)
                }
            }
        }
        .accessibilityLabel("Floor plan so far")
    }
}

// MARK: - result

private struct ResultView: View {
    let result: RGBScanResult
    @Binding var method: Int
    let canShowWalls: Bool
    @Binding var showWalls: Bool
    let scanAgain: () -> Void
    let done: () -> Void

    var body: some View {
        let m = result.methods[min(method, result.methods.count - 1)]
        List {
            if result.methods.count > 1 {
                Section {
                    Picker("Method", selection: $method) {
                        ForEach(result.methods.indices, id: \.self) { i in Text(result.methods[i].name).tag(i) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section {
                if m.fit.ok {
                    FloorPlan(fit: m.fit)
                        .frame(height: 320)
                        .listRowInsets(EdgeInsets())
                } else {
                    Text("This method didn't find the room (\(m.fit.why ?? "unknown")).").foregroundStyle(.secondary)
                }
            }
            Section("Measured") {
                LabeledContent("Floor area", value: m.fit.area.map { String(format: "%.1f m²", $0) } ?? "None")
                LabeledContent("Ceiling height",
                               value: (m.heightFromDepth ?? m.fit.height).map { String(format: "%.2f m", $0) } ?? "Not found")
                LabeledContent("Walls", value: "\(m.fit.walls?.filter { $0.length >= RGBRoomFit.minWall }.count ?? 0)")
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
    }
}

private struct FloorPlan: View {
    let fit: RGBRoomFit.Result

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
            for w in walls {
                var path = Path()
                path.move(to: p(w.a[0], w.a[1])); path.addLine(to: p(w.b[0], w.b[1]))
                ctx.stroke(path, with: .color(w.seen >= 0.5 ? .primary : .orange), lineWidth: 3)
                if w.length >= 0.5 {
                    let mid = p((w.a[0] + w.b[0]) / 2, (w.a[1] + w.b[1]) / 2)
                    ctx.draw(Text(String(format: "%.2f m", w.length)).font(.caption2).monospacedDigit(), at: mid)
                }
            }
        }
        .accessibilityLabel("Floor plan")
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

/// ARKit can estimate camera poses and visual landmarks without requesting scene depth or a mesh.
@MainActor
private struct LocalRGBCameraPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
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
    private var lastSamplePose: simd_float4x4?
    private var lastSampleTime: TimeInterval = 0
    private var sampleInterval: TimeInterval = 0.45
    private static let maxFrames = 64
    private static let maxPoints = 80000
    private var firstTimestamp: TimeInterval?
    private var lastTimestamp: TimeInterval?
    private var coaching = false
    private var coachMemory = RGBCoachMemory()
    private(set) var isScanning = false
    private(set) var sessionLive = false
    private(set) var processing: String?
    private(set) var result: RGBScanResult?
    private(set) var notice: String?
    private(set) var status = "Starting the camera"
    private(set) var trackingHint: String?
    private(set) var coach = RGBCoachState()
    private(set) var cameraXY: SIMD2<Double>?
    private(set) var headingXY: SIMD2<Double>?
    private(set) var saved: [SavedScan] = []
    var pointCount: Int { worldPoints.count }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported else { return }
        reset()
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.isAutoFocusEnabled = true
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

    func closeResult() {
        stopCamera()
        result = nil
        loadSaved()
    }

    func reset() {
        stopCamera()
        result = nil
        processing = nil
        notice = nil
        status = "Starting the camera"
        trackingHint = nil
        coach = RGBCoachState()
        coachMemory = RGBCoachMemory()
        cameraXY = nil
        headingXY = nil
        frames.removeAll(keepingCapacity: true)
        frameIds.removeAll(keepingCapacity: true)
        nextFrameId = 0
        worldPoints.removeAll(keepingCapacity: true)
        lastSamplePose = nil
        lastSampleTime = 0
        sampleInterval = 0.45
        firstTimestamp = nil
        lastTimestamp = nil
    }

    func sample() {
        guard isScanning, let frame = session.currentFrame else { return }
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
        let newest = nextFrameId - 1
        if let cloud = frame.rawFeaturePoints {
            for point in cloud.points {
                guard worldPoints.count < Self.maxPoints else { break }
                guard point.x.isFinite, point.y.isFinite, point.z.isFinite, simd_length(point) < 1000 else { continue }
                let cell = GridCell(x: Int(floor(point.x / 0.045)), y: Int(floor(point.y / 0.045)), z: Int(floor(point.z / 0.045)))
                if worldPoints[cell] == nil { worldPoints[cell] = (point, newest) }
            }
        }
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
                lastSampleTime = frame.timestamp
                lastSamplePose = pose
            }
        }
        if firstTimestamp == nil { firstTimestamp = frame.timestamp }
        lastTimestamp = frame.timestamp
        let seconds = Int(frame.timestamp - (firstTimestamp ?? frame.timestamp))
        status = "\(seconds / 60):\(String(format: "%02d", seconds % 60)) · \(frames.count) pictures · \(pointCount) points"
    }

    /// Which saved picture each point belongs to: the newest kept picture taken no later than when it was seen.
    private func pointTags(_ ids: [Int], _ pointIds: [Int]) -> [Int] {
        pointIds.map { t in
            var lo = 0, hi = ids.count
            while lo < hi { let mid = (lo + hi) / 2; if ids[mid] <= t { lo = mid + 1 } else { hi = mid } }
            return max(0, lo - 1)
        }
    }

    private func snapshot() -> RGBCaptureFile {
        let values = Array(worldPoints.values)
        let tags = pointTags(frameIds, values.map(\.1))
        return RGBCaptureFile(frames: frames, worldPointsXYZ: values.flatMap { [$0.0.x, $0.0.y, $0.0.z] },
                              pointFrameIndex: tags,
                              scanSeconds: lastTimestamp.flatMap { l in firstTimestamp.map { l - $0 } })
    }

    func coachTick() async {
        guard isScanning, !coaching, frames.count >= 12 else {
            if frames.count < 12 { coach.percent = max(coach.percent, min(10, frames.count)) }
            return
        }
        coaching = true
        defer { coaching = false }
        let snap = snapshot()
        let cam = cameraXY.map { SIMD3($0.x, $0.y, 0) }
        let fwd = headingXY.map { SIMD3($0.x, $0.y, 0) }
        let start = coachMemory
        let (state, after) = await Task.detached(priority: .userInitiated) { () -> (RGBCoachState, RGBCoachMemory) in
            var memory = start
            let st = RGBCoach.evaluate(points: RGBConvert.fitPoints(snap), frames: RGBConvert.fitFrames(snap),
                                       camera: cam, forward: fwd, memory: &memory)
            return (st, memory)
        }.value
        guard isScanning else { return }
        coachMemory = after
        coach = state
    }

    func finish() {
        sample()
        isScanning = false
        guard frames.count >= 3, pointCount >= 20, hasCaptureBaseline else {
            stopCamera()
            notice = "That scan was too short to measure. Walk around more of the room next time."
            return
        }
        // The camera keeps running so the found walls can be shown in the room afterwards.
        let snap = snapshot()
        let dir = save(snap)
        processing = "Finding the room"
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> RGBScanResult in
                RGBProcess.run(snap, kinds: RGBDepthKind.allCases) { msg in
                    Task { @MainActor in self.processing = msg }
                }
            }.value
            if let dir, let data = try? JSONEncoder().encode(r) {
                try? data.write(to: dir.appendingPathComponent("result.json"), options: .atomic)
            }
            processing = nil
            result = r
        }
    }

    // MARK: - files

    private static var root: URL? {
        try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("LocalRGBPrototype", isDirectory: true)
    }

    /// App-private local cache. Never enters the project store, Photos, or the LabKey queue.
    private func save(_ snap: RGBCaptureFile) -> URL? {
        guard let root = Self.root else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = root.appendingPathComponent("scans/\(stamp)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snap)
            try data.write(to: dir.appendingPathComponent("capture.json"), options: [.atomic, .completeFileProtection])
            try data.write(to: root.appendingPathComponent("last-capture.json"), options: [.atomic, .completeFileProtection])
            return dir
        } catch {
            notice = "The scan couldn't be saved on the iPhone, so it's shown once only."
            return nil
        }
    }

    func loadSaved() {
        guard let root = Self.root?.appendingPathComponent("scans", isDirectory: true),
              let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])
        else { saved = []; return }
        saved = dirs.compactMap { d -> SavedScan? in
            let date = (try? d.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let r = (try? Data(contentsOf: d.appendingPathComponent("result.json")))
                .flatMap { try? JSONDecoder().decode(RGBScanResult.self, from: $0) }
            let best = r?.methods.last(where: { $0.fit.ok })?.fit.area
            return SavedScan(url: d, date: date, area: best)
        }
        .sorted { $0.date > $1.date }
    }

    func open(_ s: SavedScan) {
        if let data = try? Data(contentsOf: s.url.appendingPathComponent("result.json")),
           let r = try? JSONDecoder().decode(RGBScanResult.self, from: data) {
            sessionLive = false
            result = r
        } else if let data = try? Data(contentsOf: s.url.appendingPathComponent("capture.json")),
                  let snap = try? JSONDecoder().decode(RGBCaptureFile.self, from: data) {
            processing = "Finding the room"
            Task {
                let r = await Task.detached(priority: .userInitiated) {
                    RGBProcess.run(snap, kinds: RGBDepthKind.allCases) { msg in
                        Task { @MainActor in self.processing = msg }
                    }
                }.value
                if let d = try? JSONEncoder().encode(r) {
                    try? d.write(to: s.url.appendingPathComponent("result.json"), options: .atomic)
                }
                processing = nil
                result = r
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
