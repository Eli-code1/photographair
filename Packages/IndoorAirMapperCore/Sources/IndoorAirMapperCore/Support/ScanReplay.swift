#if DEBUG
import Foundation
import simd

/// Test inputs in milliseconds. Frame times and the scanner callback are separate channels.
public enum ScanReplay: String, CaseIterable, Sendable {
    case normal, delayed, framesOnly, silent, frozen, cancelled, late
    public struct Sample: Codable, Sendable {
        public let ms: Int
        public let frameMS: Int?
        public let started: Bool
        public let cancelled: Bool
        public var fresh: Bool { frameMS.map { ms - $0 < 1000 } ?? false }
    }

    public func sample(_ ms: Int) -> Sample {
        let start: Int?
        switch self {
        case .normal: start = 600
        case .delayed: start = 9500
        case .late: start = 10500
        default: start = nil
        }
        let frame: Int? = self == .silent || ms < 100 ? nil : (self == .frozen ? 100 : ms)
        return Sample(ms: ms, frameMS: frame, started: start.map { ms >= $0 } ?? false,
                      cancelled: self == .cancelled && ms >= 2000)
    }

    public struct Segment: Codable, Sendable {
        public let a, b: SIMD2<Double>
        public let kind: String
    }

    /// Project a 4 x 3 m room through a moving pinhole camera. Output coordinates are fractions
    /// of the viewport. The highlighted edges come from the same planner as the camera-only app.
    public static func scene(frameMS: Int, scanning: Bool, aspect: Double) -> [Segment] {
        typealias P = SIMD2<Double>
        typealias V = SIMD3<Double>
        let t = Double(frameMS) / 1000
        let eye = P(0.32 * sin(t * 0.8), 1.24 - 0.15 * sin(t * 0.5))
        let yaw = 0.38 * sin(t * 0.85)
        let right = P(cos(yaw), sin(yaw)), forward = P(sin(yaw), -cos(yaw))
        let focal = 0.86
        func project(_ p: V) -> V {
            let v = P(p.x, p.y) - eye
            return V(simd_dot(v, right), p.z - 1.32, simd_dot(v, forward))
        }
        func screen(_ p: V) -> P { P(0.5 + focal * p.x / (p.z * aspect), 0.5 - focal * p.y / p.z) }
        var output: [Segment] = []
        func line(_ a: V, _ b: V, _ kind: String) {
            var u = project(a), v = project(b)
            let near = 0.08
            guard max(u.z, v.z) >= near else { return }
            if u.z < near { u += (v - u) * ((near - u.z) / (v.z - u.z)) }
            if v.z < near { v += (u - v) * ((near - v.z) / (u.z - v.z)) }
            output.append(Segment(a: screen(u), b: screen(v), kind: kind))
        }
        let corners = [P(-2,-1.5),P(2,-1.5),P(2,1.5),P(-2,1.5)]
        let walls = (0..<4).map { (corners[$0], corners[($0 + 1) % 4]) }
        for (a,b) in walls {
            for z in [0.0, 2.5] { line(V(a,z), V(b,z), "wall") }
            line(V(a,0), V(a,2.5), "wall")
        }
        for n in -4...4 {
            let x = Double(n) * 0.5
            line(V(x,-1.5,0),V(x,1.5,0),"grid")
            if abs(n) < 3 { line(V(-2,x,0),V(2,x,0),"grid") }
        }
        let door = [V(0.75,-1.5,0),V(0.75,-1.5,2),V(1.65,-1.5,2),V(1.65,-1.5,0)]
        for (a,b) in zip(door, door.dropFirst()) { line(a,b,"door") }
        guard scanning, t >= 1 else { return output }
        let count = min(4, 1 + Int((t - 1) / 1.5))
        let order = [0,1,3,2]
        let live = order.prefix(count).map { walls[$0] }
        let end = min(2, -1.8 + (t - 1) * 1.5)
        var memory = CameraOnlyLiveEdgePlan.Memory()
        let plan = CameraOnlyLiveEdgePlan.plan(live: live, floor: 0, top: 2.5,
            traced: [(P(-2.04,-1.48),P(end,-1.48),true,true)], corners: [],
            tracedFloor: 0, tracedTop: 2.5, memory: &memory)
        for l in plan.lines { line(l.a,l.b,"edge") }
        if t >= 4 { for (a,b) in zip(door, door.dropFirst()) { line(a,b,"opening") } }
        return output
    }
}
#endif
