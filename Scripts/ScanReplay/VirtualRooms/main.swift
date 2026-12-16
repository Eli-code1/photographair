import Foundation
import simd

struct RandomStream {
    var seed: UInt64
    mutating func unit() -> Double {
        seed = 6364136223846793005 &* seed &+ 1442695040888963407
        return Double(seed >> 11) / 9007199254740992.0
    }
}
struct Record: Codable {
    var room: String, condition: String, seed: Int
    var outline: [P], furniture: [[Double]], path: [Camera], accepted: [Bool]
    var points: [V], counts: [Int]
    var walls: [[P]], boxes: [[P]], openings: [[P]]
    var area: Double, estimate: Double?, overlap: Double, wallError: Double?
    var warning: String?, failure: String?, detected: Int, falseOpenings: Int, matchedObjects: Int
}

func area(_ poly: [P]) -> Double {
    zip(poly,poly.dropFirst()+poly.prefix(1)).reduce(0.0) { n, pair in
        n + (pair.0.x*pair.1.y-pair.1.x*pair.0.y)/2
    }
}
func inside(_ p: P,_ edges: [[P]]) -> Bool {
    var yes = false
    for e in edges {
        let a=e[0], b=e[1]
        if (a.y>p.y) != (b.y>p.y) && p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { yes.toggle() }
    }
    return yes
}
func score(_ w: World, _ mode: String, _ seed: Int) -> Record {
    var rng = RandomStream(seed: UInt64(seed))
    var path = [Camera](), accepted = [Bool](), counts = [Int]()
    var observations = [V](), frames = [RGBRoomFit.Frame](), visible = Set<Int>()
    for i in 0..<48 {
        let camera = w.camera(Double(i)/48, approach: mode == "approach")
        precondition(camera.down.z < 0 && abs(simd_determinant(camera.frame.pose)-1) < 1e-8)
        path.append(camera)
        let keep = !(mode == "tracking" && (8..<42).contains(i)) && !(mode == "interrupted" && i >= 7)
        accepted.append(keep)
        defer { counts.append(observations.count) }
        if !keep { continue }
        frames.append(camera.frame)
        let noise = mode == "dim" ? 0.045 : mode == "blur" ? 0.065 : 0.012
        let probability = mode == "dim" ? 0.18 : mode == "blur" ? 0.32 : 0.78
        for _ in 0..<640 {
            let x = (rng.unit()-0.5)*256/164, y = (rng.unit()-0.5)*192/164
            let retain = rng.unit(), jitter = V(rng.unit()-0.5,rng.unit()-0.5,rng.unit()-0.5)
            guard retain < probability else { continue }
            let (p,material,_) = w.hit(camera.eye,camera.ray(x,y))
            guard material >= 0, simd_distance(p,camera.eye)<5 else { continue }
            visible.insert(material)
            if material == 6 { continue }
            observations.append(p+jitter*noise)
        }
    }
    let fit = RGBRoomFit.fitPoints(observations, frames:frames)
    let c = cos(fit.theta ?? 0), s = sin(fit.theta ?? 0)
    func world(_ x: Double, _ y: Double) -> P { P(c*x-s*y,s*x+c*y) }
    func point(_ p: [Double]) -> P { world(p[0],p[1]) }
    let walls = (fit.walls ?? []).map { [point($0.a),point($0.b)] }
    let truth = w.outline.indices.map { [w.outline[$0], w.outline[($0+1)%w.outline.count]] }
    var union=0, both=0
    let ends = walls.flatMap { $0 } + w.outline
    let minX = ends.map(\.x).min()!, maxX = ends.map(\.x).max()!
    let minY = ends.map(\.y).min()!, maxY = ends.map(\.y).max()!
    for x in stride(from:minX+0.01,to:maxX,by:0.02) {
        for y in stride(from:minY+0.01,to:maxY,by:0.02) {
            let a = inside(P(x,y),truth), b = inside(P(x,y),walls)
            if a || b { union += 1 }
            if a && b { both += 1 }
        }
    }
    func deviation(_ source: [[P]],_ target: [[P]]) -> Double {
        var worst = 0.0
        for edge in source {
            for i in 0...100 {
                let p = edge[0]+(edge[1]-edge[0])*(Double(i)/100)
                let d = target.map { e -> Double in
                    let u = e[1]-e[0]
                    let t = min(1,max(0,simd_dot(p-e[0],u)/max(1e-12,simd_length_squared(u))))
                    return simd_distance(p,e[0]+t*u)
                }.min()!
                worst = max(worst,d)
            }
        }
        return worst
    }
    var boxes = [[P]](), matched = Set<Int>()
    if fit.ok {
        let (n,g) = RGBRoomFit.normals(observations)
        let sets = RGBRoomFit.buildSets(observations,frames:frames,N:n,good:g)
        let found = RGBFurniture.find(sets:sets,fit:fit,dense:false,rawPoints:observations)
        for b in RGBFurniture.combine(planes:[],voxels:found,fit:fit) {
            let center = world((b.x0+b.x1)/2,(b.y0+b.y1)/2)
            boxes.append([world(b.x0,b.y0),world(b.x1,b.y0),world(b.x1,b.y1),world(b.x0,b.y1)])
            for (k,o) in w.objects.enumerated() where simd_distance(center,P((o[0]+o[2])/2,(o[1]+o[3])/2)) < 0.45 {
                if !matched.contains(k) { matched.insert(k); break }
            }
        }
    }
    let opened = RGBFurniture.openings(w.planes(visible),fit:fit)
    let openings = opened.map { [point($0.a),point($0.b)] }
    var correct = Set<String>()
    for (k,o) in opened.enumerated() {
        let goal = o.kind == "door" ? P(w.door,0) : P(w.width,w.window)
        if simd_distance((openings[k][0]+openings[k][1])/2,goal) < 0.3 { correct.insert(o.kind) }
    }
    return Record(room:w.name,condition:mode,seed:seed,outline:w.outline,furniture:w.objects,path:path,
                  accepted:accepted,points:observations,counts:counts,walls:walls,boxes:boxes,openings:openings,
                  area:abs(area(w.outline)),estimate:fit.area,overlap:Double(both)/Double(max(1,union)),
                  wallError:walls.isEmpty ? nil : max(deviation(walls,truth),deviation(truth,walls)),
                  warning:fit.coverageWarning,failure:fit.why,detected:correct.count,falseOpenings:opened.count-correct.count,matchedObjects:matched.count)
}

let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
if CommandLine.arguments.contains("--render") || CommandLine.arguments.contains("--all") {
    for name in ["Studio-clear", "Studio-dim", "Gallery-blur", "Studio-tracking", "Alcove-clear", "Alcove-approach"] {
        let pair = name.components(separatedBy:"-")
        let url = folder.appendingPathComponent(name+".rgb")
        try Data().write(to:url)
        try World(pair[0]).render(pair[1],url)
    }
    if !CommandLine.arguments.contains("--all") { exit(0) }
}
// Matched tops with a 5 cm gap, first with a real separation, then with a continuous top.
func checkFurniture() {
    let boxes = [0.0,0.65].map { RGBFurniture.Box(x0:$0,x1:$0+0.60,y0:0,y1:0.8,bottom:0,top:0.8,kind:"object",cells:48) }
    func count(_ p: [V]) -> Int {
        return RGBFurniture.joiningSupportedTops(boxes,points:p,rotation:matrix_identity_double2x2).count
    }
    precondition(count([]) == 2)
    precondition(count([V(0.625,0.15,0.8),V(0.625,0.15,0.8),V(0.625,0.15,0.8)]) == 2)
    precondition(count([V(0.625,0.15,0.8),V(0.625,0.35,0.8),V(0.625,0.55,0.8)]) == 1)
}
checkFurniture()
var records = [Record]()
for name in ["Studio","Gallery","Alcove"] {
    let w = World(name)
    for mode in ["clear","dim","blur","tracking","interrupted"] + (name == "Alcove" ? ["approach"] : []) {
        for seed in [17,61,103] {
            var r = score(w,mode,seed)
            print(name,mode,seed,String(format:"%.2f %.2f %.2f",r.estimate ?? -1,r.overlap,r.wallError ?? -1),r.detected,r.falseOpenings,r.matchedObjects,r.boxes.count,r.failure ?? r.warning ?? "")
            if seed == 17 { try JSONEncoder().encode(r).write(to:folder.appendingPathComponent(name+"-"+mode+".json")) }
            r.points = []; r.path = []; r.counts = []; r.accepted = []
            records.append(r)
        }
    }
}
try JSONEncoder().encode(records).write(to:folder.appendingPathComponent("results.json"))
