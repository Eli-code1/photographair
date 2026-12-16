import Foundation
import simd

extension World {
    // The renderer and scanner share intersections and poses. Images illustrate the scene,
    // while the fitting code consumes simulated feature positions rather than RGB pixels.
    func color(_ p: V, _ material: Int, _ axis: Int) -> V {
        var rgb = V(220,216,201)
        let x = p.x, y = p.y, z = p.z
        let light = max(0, 1 - abs(window-y)/length)
        let shade = 0.71 + 0.23*light + 0.11*x/width
        switch material {
        case 1:
            let row = floor(y*6), u = x + row*0.57
            let grain = sin(93*y + 1.5*sin(6*u)) + sin(156*y + 0.65*cos(9*u))
            rgb = V(185,144,103) * (0.95 + 0.055*sin(row*31)+0.022*grain)
            if y*6-row < 0.025 || u/1.4-floor(u/1.4) < 0.004 { rgb *= 0.77 }
            for b in objects {
                let dx = max(b[0]-x,x-b[2],0), dy = max(b[1]-y,y-b[3],0)
                rgb *= 1-0.42*exp(-7*(dx+dy))
            }
            if abs(y-window-0.21*(width-x)) < 0.72 && x > width-2.6 && x < width-0.45 {
                rgb += V(30,27,17)
            }
        case 2: rgb = V(241,242,238)
        case 3,4:
            let u = axis == 0 ? y : x
            let a = material == 3 ? objects[0] : objects[1]
            let q = axis == 2 ? 0 : (u-a[1-axis])/(a[3-axis]-a[1-axis])
            if axis == 2 || z > a[4]-0.055 { rgb = V(202,158,108)*(1+0.045*sin(100*y)) }
            else {
                rgb = material == 3 ? V(56,105,108) : V(51,79,103)
                if abs(q-0.5)<0.008 || z < 0.065 { rgb *= 0.55 }
                if abs(abs(q-0.5)-0.055)<0.013 && abs(z-a[4]*0.68)<0.06 { rgb = V(231,187,112) }
                if axis == 0 { rgb *= 0.8 }
            }
        case 5:
            let d = x-door
            rgb = V(155,103,73)*(1+0.04*sin(76*x+sin(z*5)))
            if abs(d)>0.402 || z>1.99 { rgb = V(94,64,47) }
            if abs(d-0.28)<0.07 && abs(z-1.01)<0.015 { rgb = V(245,206,125) }
        case 6:
            let d = y-window
            if abs(d)>0.735 || abs(z-1.55)>0.54 || abs(d)<0.024 || abs(z-1.59)<0.018 {
                return V(238,239,233)
            }
            if z<1.32+0.09*sin(y*7) { return V(84,136,114) }
            return V(164,211,236)+V(repeating:(2.15-z)*25)
        default:
            if axis == 0 { rgb = V(163,194,186) }
            if z < 0.09 { rgb = V(244,238,220) }
            if y > length-0.001 && abs(x-width*0.82)<0.52 && abs(z-1.6)<0.38 {
                rgb = V(116,81,57)
                if abs(x-width*0.82)<0.49 && abs(z-1.6)<0.35 {
                    rgb = z < 1.48+0.12*cos(x*7) ? V(44,98,105) : V(252,223,176)
                    if hypot(x-width*0.82-0.17,z-1.73)<0.095 { rgb=V(219,99,54) }
                }
            }
            rgb *= 1-0.13*exp(-6*max(0,min(z,height-z)))
        }
        return rgb*shade
    }

    func render(_ mode: String, _ url: URL) throws {
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        for i in 0..<96 {
            let cam = camera(Double(i)/96,approach:mode=="approach")
            var pixels = [UInt8](repeating:0,count:512*384*3)
            for row in 0..<384 {
                let base = cam.front + cam.down*((Double(row)-192)/328)
                for col in 0..<512 {
                    let dir = base+cam.right*((Double(col)-256)/328)
                    let (p,m,k) = hit(cam.eye,dir)
                    let v = color(p,m,k) * (mode=="dim" ? 0.36 : 1)
                    let n = (row*512+col)*3
                    for j in 0...2 { pixels[n+j] = UInt8(clamping:Int(v[j])) }
                }
            }
            try out.write(contentsOf:Data(pixels))
        }
    }
}
