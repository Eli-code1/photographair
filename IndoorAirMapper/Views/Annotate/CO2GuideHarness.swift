import IndoorAirMapperCore
import SwiftUI
import simd

#if DEBUG
/// UI tests only (`-co2GuideHarness`): the CO2 sensor guide's screen pieces over a grey stand-in for the camera, since
/// the simulator has no camera (task 104, co2-placement-ar-design.md "How to test it"). The real marker, edge arrow and
/// panel, driven by made-up phases; the real package rules decide the hint, the line and the arrows.
///
/// - `-co2GuidePhase far|close|onGreen|offGreen|bestInRoom|floor|placed` (far when left out)
/// - `-co2GuideSpots N`: how many spots the room has (Another Spot shows with two or more)
/// - `-co2GuideArrows`: the edge arrow at eight angles round the screen, and one for a spot straight behind
/// - `-co2GuideLargeText`: Larger Text; `-co2GuideReduceMotion`: the marker changes colour without growing
/// - `-co2GuideScene <view>` (task 116): the made-up room through a virtual camera, with the strip, the green, the
///   sensor and the big arrow (`CO2GuideHarnessScene`); task 119: `-co2GuideSeconds <s>` for a moment of the chevrons'
///   motion
/// - Task 131: with the Test Walk switch on (`-diagnostics.testWalk YES`), the walk's card above the panel, its step
///   from the phase (far: Follow the arrows; close: Hold still; onGreen: held 5 s, Tap two corners;
///   `-co2GuideTestWalkFinding`: the room not found yet); Mark Corner takes two made-up corners of the made-up table.
enum CO2GuideHarness {
    static let launchArgument = "-co2GuideHarness"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    static func value(after argument: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    static func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// A camera at chest height looking level along -z, for the arrows.
    static func camera(in size: CGSize) -> ViewCamera {
        ViewCamera.looking(from: SIMD3(0, 1.3, 0), at: SIMD3(0, 1.3, -1), verticalFOVRadians: .pi / 3,
                           viewportSize: SIMD2(Float(size.width), Float(size.height)))
    }

    /// Eight made-up spots round the screen's edge (right, down right, down, ... in 45 degree steps), then one straight
    /// behind.
    static func arrowTargets() -> [SIMD3<Float>] {
        let around: [SIMD3<Float>] = (0..<8).map { step in
            let angle = Float(step) * .pi / 4
            return SIMD3(0, 1.3, 0) + SIMD3(cos(angle) * 5, -sin(angle) * 5, -1)
        }
        return around + [SIMD3(0.2, 1.0, 3)]
    }
}

struct CO2GuideHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if CO2GuideHarness.isRequested {
            CO2GuideHarnessView()
        } else {
            content()
        }
    }
}

private struct CO2GuideHarnessView: View {
    @State private var phase = CO2GuideHarness.value(after: "-co2GuidePhase") ?? "far"
    @State private var target = 0
    private let spots = Int(CO2GuideHarness.value(after: "-co2GuideSpots") ?? "1") ?? 1
    private let showsArrows = CO2GuideHarness.has("-co2GuideArrows")
    private let largeText = CO2GuideHarness.has("-co2GuideLargeText")
    private let reduceMotion = CO2GuideHarness.has("-co2GuideReduceMotion")
    private let sceneView = CO2GuideHarness.value(after: CO2GuideHarnessScene.argument)
    /// Task 131.
    @State private var walk = CO2GuideHarnessView.madeUpWalk()
    private static let walkRoomID = UUID(uuidString: "1A2B3C4D-0000-4000-8000-000000000131")!
    /// The made-up table under the spot: 1.0 by 0.5 m, 0.75 m high, its middle at (0, -2).
    private static let walkTable = RoomObject(id: UUID(uuidString: "7AB1E131-0000-4000-8000-000000000131")!, category: "table", transform: (try? SpatialTransform(translation: SIMD3(0, 0.375, -2)))!,
                                              dimensions: CodableVector3(SIMD3(1.0, 0.75, 0.5)), confidence: .high)
    /// 3 and 4 cm off the table's near left corner, then on its near right one.
    private static let walkCorners: [SIMD3<Float>] = [SIMD3(-0.47, 0.75, -1.71), SIMD3(0.5, 0.75, -1.75)]

    private static func madeUpWalk() -> TestWalk? {
        guard UserDefaults.standard.bool(forKey: TestWalkText.storageKey) else { return nil }
        var walk = TestWalk()
        if CO2GuideHarness.has("-co2GuideTestWalkFinding") { return walk }
        switch CO2GuideHarness.value(after: "-co2GuidePhase") ?? "far" {
        case "close", "offGreen", "floor":
            walk.look(placingIsOpen: true, isClose: true, awayMeters: 0.3, camera: SIMD3(0, 1.3, 0), now: 0)
        case "onGreen", "bestInRoom", "placed":
            for look in 0...80 { walk.look(placingIsOpen: true, isClose: true, awayMeters: 0.3, camera: SIMD3(0, 1.3, 0), now: Double(look) / 15) }
        default:
            walk.look(placingIsOpen: true, isClose: false, awayMeters: 2.5, camera: SIMD3(0, 1.3, 0), now: 0)
        }
        return walk
    }

    private var walkReadout: String {
        guard let walk else { return "" }
        return " walk=\(walk.step.rawValue) " + walk.recordLine(build: AppRecorder.buildNumber, copy: AppRecorder.copy,
                                                               roomID: Self.walkRoomID, visit: 1)
    }

    private var stage: CO2GuidePhase.Stage {
        switch phase {
        case "close", "floor": return .close
        case "onGreen", "bestInRoom", "placed": return .onGreen
        case "offGreen": return .offGreen
        default: return .far
        }
    }

    private var madeUpTarget: MonitorPlacementTarget {
        MonitorPlacementTarget(position: SIMD3(0, 0.75, -2), alongX: SIMD3(1, 0, 0), objectID: phase == "floor" ? nil : UUID(),
                               patchIndex: phase == "floor" ? nil : 0, roomMeters: 0.2, areaSquareMeters: 0.3, isBest: true)
    }

    private var aim: MonitorAim? {
        let check = MonitorPlacementCheck.check(position: CodableVector3(.zero), statedHeightMeters: nil, geometry: nil, vents: [])
        switch phase {
        case "onGreen", "placed":
            return MonitorAim(look: .good, check: check, nearestZoneID: nil, symbol: SensorSpotText.goodSymbol, line: SensorSpotText.good)
        case "bestInRoom":
            return MonitorAim(look: .bestInRoom, check: check, nearestZoneID: nil, symbol: SensorSpotText.goodSymbol, line: SensorSpotText.bestInRoom)
        case "offGreen":
            let look = MonitorAim.Look.advice(.fartherFromWindowOrDoor)
            return MonitorAim(look: look, check: check, nearestZoneID: nil, symbol: SensorSpotText.symbol(for: look, thing: .door),
                              line: SensorSpotText.line(for: look, thing: .door))
        default:
            return nil
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let camera = CO2GuideHarness.camera(in: geometry.size)
            let pointers = showsArrows ? CO2GuideHarness.arrowTargets().map { EdgePointer.pointer(camera: camera, target: $0, bottomInset: CO2GuideConstants.panelClearancePoints,
                                                                                                              topInset: CO2GuideConstants.topClearancePoints) } : []
            let room = sceneView == nil ? nil : CO2GuideHarnessScene.room
            let cue = sceneView.flatMap { view in room.flatMap { CO2GuideHarnessScene.cue(view, room: $0, size: geometry.size) } }
            ZStack {
                if let sceneView, let room {
                    CO2GuideHarnessSceneView(view: sceneView, room: room)
                } else {
                    LinearGradient(colors: [Color(white: 0.35), Color(white: 0.55)], startPoint: .top, endPoint: .bottom)
                }
                if let cue {
                    CO2GuideTurnCueView(cue: cue, reduceMotionOverride: reduceMotion)
                }
                ForEach(Array(pointers.enumerated()), id: \.offset) { index, pointer in
                    if let pointer {
                        CO2GuideEdgeArrow(pointer: pointer, identifier: "annotate.co2Guide.arrow.\(index)")
                    }
                }
                // Task 119 (audit S7): with the sensor drawn at the aim, a small dot.
                SensorAimMarker(aim: aim, showsLine: aim.map(CO2GuidePhase.showsLine) ?? true, isPlaced: phase == "placed",
                                stepsBack: sceneView?.hasPrefix("sensor") == true, reduceMotionOverride: reduceMotion)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                VStack(spacing: 8) {
                    Spacer()
                    if let shown = walk {
                        TestWalkCard(walk: shown, canMarkCorner: true, onMarkCorner: {
                            guard var next = walk else { return }
                            next.markCorner(Self.walkCorners[min(next.corners.count, Self.walkCorners.count - 1)], box: Self.walkTable)
                            walk = next
                        }, onGreen: { walk?.answer($0) }, onSensor: { walk?.answer($0) })
                        .padding(.horizontal, 16)
                    }
                    CO2GuidePanel(
                        hint: CO2GuidePhase.hint(for: stage, target: madeUpTarget), aimLine: nil,
                        showsAnotherSpot: spots > 1 && phase != "placed", canPlace: phase != "placed",
                        onCancel: {}, onAnotherSpot: { target = (target + 1) % max(spots, 1) }, onPlace: { phase = "placed" }
                    )
                    .padding(.horizontal, 16)
                    Text(readout(pointers) + (sceneView.map { " scene=\($0) cue=\(cue?.kind.rawValue ?? "none")" } ?? "")
                         + (sceneView.flatMap { view in room.map { " " + stripReadout(view, room: $0) } } ?? "") + walkReadout)
                        .font(.caption.monospaced())
                        .padding(6)
                        .background(.black.opacity(0.4))
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("co2GuideHarness.readout")
                }
                .padding(.bottom, 24)
            }
        }
        .ignoresSafeArea()
        .dynamicTypeSize(largeText ? .accessibility3 : .large)
    }

    /// Task 119: what the strip draws in a scene view and how far its end lies from the desk's edge.
    private func stripReadout(_ view: String, room: CO2GuideHarnessScene.Room) -> String {
        let strip = CO2GuideHarnessScene.strip(view, room: room)
        let trail = GuideChevronTrail(points: room.stripPoints, floorY: 0)
        let end = trail.place(at: strip.endMeters).map { CO2GuideHarnessScene.distanceToTheDesk($0.point, room: room) } ?? -1
        return "stripHidden=\(strip.hiddenBecause?.rawValue ?? "none") stripOpacity=\(String(format: "%.2f", strip.opacity)) "
            + "stripEndToDesk=\(String(format: "%.2f", end))"
    }

    private func readout(_ pointers: [EdgePointer.Pointer?]) -> String {
        let line = aim.map { CO2GuidePhase.showsLine(of: $0) ? "shown" : "hidden" } ?? "none"
        let sides = pointers.map { $0?.side.rawValue ?? "none" }.joined(separator: "|")
        return "phase=\(phase) stage=\(stage.rawValue) target=\(target) line=\(line) arrows=\(sides)"
    }
}
#endif
