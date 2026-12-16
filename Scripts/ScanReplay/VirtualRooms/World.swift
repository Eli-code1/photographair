import simd
import Foundation

typealias V = SIMD3<Double>
typealias P = SIMD2<Double>
struct Surface {
    let axis: Int, level: Double, low: V, high: V, material: Int
}

struct Camera: Codable {
    let eye: V, right: V, down: V, front: V
    init(_ eye: V, yaw: Double, pitch: Double) {
        self.eye = eye
        right = V(-cos(yaw),-sin(yaw),0)
        front = V(sin(yaw)*cos(pitch),-cos(yaw)*cos(pitch),sin(pitch))
        down = simd_cross(front,right)
    }
    func ray(_ x: Double, _ y: Double) -> V { front + right * x + down * y }
    var frame: RGBRoomFit.Frame {
        let pose = simd_double4x4(columns:(SIMD4(right,0),SIMD4(down,0),SIMD4(front,0),SIMD4(eye,1)))
        return .init(pose:pose,fx:164,fy:164,cx:128,cy:96,w:256,h:192)
    }
}

struct World {
    let name: String, width: Double, length: Double
    var outline: [P] = []
    var surfaces: [Surface] = []
    var objects: [[Double]] = []
    var height = 2.65
    var door: Double { width * 0.32 }
    var window: Double { length * 0.52 }
    init(_ name: String) {
        self.name = name
        width = name == "Studio" ? 4 : 6
        length = name == "Studio" ? 3 : name == "Gallery" ? 2.4 : 4.5
        let w = width, h = length
        outline = [P(0,0),P(w,0),P(w,h)]
        if name == "Alcove" { outline += [P(3.6,h),P(3.6,2.7),P(0,2.7)] }
        else { outline.append(P(0,h)) }
        for (i,a) in outline.enumerated() {
            let b = outline[(i+1)%outline.count]
            let axis = a.x == b.x ? 0 : 1
            surfaces.append(Surface(axis:axis,level:a[axis],low:V(simd_min(a,b),0),high:V(simd_max(a,b),height),material:0))
        }
        for z in [0.0,height] {
            surfaces.append(Surface(axis:2,level:z,low:V(0,0,z),high:V(w,h,z),material:z == 0 ? 1 : 2))
        }
        box(V(0.36,0.54,0),V(1.05,1.48,0.88),3)
        if name != "Gallery" { box(V(w-1.68,h-1.20,0),V(w-0.42,h-0.44,0.72),4) }
    }
    mutating func box(_ a: V,_ b: V,_ material: Int) {
        objects.append([a.x,a.y,b.x,b.y,b.z])
        for axis in 0...2 {
            for level in [a[axis],b[axis]] {
                surfaces.append(Surface(axis:axis,level:level,low:a,high:b,material:material))
            }
        }
    }
    func camera(_ t: Double, approach: Bool = false) -> Camera {
        let angle = t * 2 * Double.pi
        let move = approach ? 1.6 * pow(max(0,-cos(angle)),2) : 0
        let x = move + width/2 + (name == "Studio" ? 0.46 : 1.18)*sin(angle)
        let y = (name == "Alcove" ? 1.74 : length/2) + 0.32*cos(angle)
        return Camera(V(x,y,1.38+0.045*sin(angle*4)),yaw:angle-0.35,pitch:-0.09+0.32*sin(angle*3))
    }
    func hit(_ origin: V, _ dir: V) -> (V,Int,Int) {
        var range = 100.0, material = -1, axis = 0
        for s in surfaces {
            let k = s.axis
            if abs(dir[k]) < 1e-9 { continue }
            let z = (s.level-origin[k])/dir[k]
            if z <= 0 || z >= range { continue }
            let p = origin+dir*z
            let u = (k+1)%3, v = (k+2)%3
            if p[u] < s.low[u] || p[u] > s.high[u] || p[v] < s.low[v] || p[v] > s.high[v] { continue }
            range = z
            material = s.material
            axis = k
        }
        let p = origin+dir*range
        if material == 0 {
            if p.y < 0.001 && abs(p.x-door) < 0.45 && p.z < 2.05 { material = 5 }
            if p.x > width-0.001 && abs(p.y-window) < 0.78 && abs(p.z-1.55) < 0.59 { material = 6 }
        }
        return (p,material,axis)
    }
    // Mock AR plane observations, including one deliberate false positive in open space.
    func planes(_ visible: Set<Int>) -> [RGBCaptureFile.Plane] {
        func plane(_ kind: String,_ x: Double,_ y: Double,_ z: Double,_ w: Float,_ h: Float,_ east: Bool) -> RGBCaptureFile.Plane {
            let tangent: [Float] = east ? [0,0,-1,0] : [1,0,0,0]
            let normal: [Float] = east ? [-1,0,0,0] : [0,0,-1,0]
            let transform = tangent + normal + [0,1,0,0] + [Float(x),Float(z),Float(-y),1]
            return .init(kind:kind,horizontal:false,transformColumnMajor:transform,boundaryXZ:[],width:w,height:h,centerX:0,centerZ:0)
        }
        var p = [plane("door",width/2,length/2,1,0.85,2,false)]
        if visible.contains(5) { p.append(plane("door",door,0.025,1.025,0.9,2.05,false)) }
        if visible.contains(6) { p.append(plane("window",width-0.02,window,1.55,1.56,1.18,true)) }
        return p
    }
}
