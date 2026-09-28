// Renders the Indoor Air Mapper app icon: an InBio Apollo air sampler standing on a
// LiDAR style floor plan, marked by a location ring. Writes three 1024 x 1024 PNGs
// (default, dark, tinted) for the AppIcon asset catalog. See README.md in this folder.
//
// Usage: swift Design/AppIcon/RenderAppIcon.swift <output directory>

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvas: CGFloat = 1024
/// Where the sampler stands on the floor plan, a little toward the far wall so the door stays visible.
let samplerSpot = CGPoint(x: 10, y: -30)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: alpha)
}

func faded(_ color: CGColor, _ alpha: CGFloat) -> CGColor {
    color.copy(alpha: alpha) ?? color
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                             colors: colors as CFArray, locations: locations) else {
        fail("could not build gradient")
    }
    return g
}

struct Palette {
    var backgroundTop: CGColor
    var backgroundBottom: CGColor
    var glow: CGColor
    var floor: CGColor
    var gridLine: CGColor
    var wall: CGColor
    var windowGlass: CGColor
    var ring: CGColor
    var shadow: CGColor
    var bodyFrontTop: CGColor
    var bodyFrontBottom: CGColor
    var bodyTop: CGColor
    var bodySide: CGColor
    var bezel: CGColor
    var grille: CGColor
    var blade: CGColor
    var hub: CGColor
    var guardRing: CGColor
    var cassette: CGColor
    var cassetteRim: CGColor
    var dot: CGColor
}

// Sampler colors come from the Apollo reference photos: warm off-white plastic (#E7E4DD),
// dark navy fan (#232C42), red-orange maker dot (#E2542F). The map sits on a deep
// teal-to-navy field that starts near the app accent (#007A85) so the light body pops.
let defaultPalette = Palette(
    backgroundTop: hex(0x0A838E), backgroundBottom: hex(0x0A1F3D), glow: hex(0x3CCAD3, 0.30),
    floor: hex(0xFFFFFF, 0.06), gridLine: hex(0xFFFFFF, 0.13), wall: hex(0xC4F1F3),
    windowGlass: hex(0x6FE0E8), ring: hex(0x7FE8EF), shadow: hex(0x020915, 0.55),
    bodyFrontTop: hex(0xF7F5F0), bodyFrontBottom: hex(0xDDD9D0), bodyTop: hex(0xFDFCF9), bodySide: hex(0xBDB7AB),
    bezel: hex(0xCCC7BD), grille: hex(0x232C42), blade: hex(0x55679A), hub: hex(0x171D2D),
    guardRing: hex(0xE7E4DD, 0.5), cassette: hex(0xE7E4DD), cassetteRim: hex(0x232C42), dot: hex(0xE2542F))

let darkPalette = Palette(
    backgroundTop: hex(0x08323A), backgroundBottom: hex(0x03070F), glow: hex(0x1E8C96, 0.28),
    floor: hex(0xFFFFFF, 0.04), gridLine: hex(0xFFFFFF, 0.08), wall: hex(0x7FCFD5),
    windowGlass: hex(0x4FC3CC), ring: hex(0x5FD6DE), shadow: hex(0x000000, 0.6),
    bodyFrontTop: hex(0xE9E6E0), bodyFrontBottom: hex(0xC9C5BB), bodyTop: hex(0xF1EFEA), bodySide: hex(0x9F998E),
    bezel: hex(0xB5B0A6), grille: hex(0x1C2336), blade: hex(0x3C4A6E), hub: hex(0x10141F),
    guardRing: hex(0xE7E4DD, 0.4), cassette: hex(0xD9D6CE), cassetteRim: hex(0x1C2336), dot: hex(0xD24A27))

// The system tints this one by luminance, so it is pure grayscale with a dark field,
// a bright sampler, and a dark grille for the strongest contrast at small sizes.
let tintedPalette = Palette(
    backgroundTop: hex(0x2E2E2E), backgroundBottom: hex(0x050505), glow: hex(0x8A8A8A, 0.18),
    floor: hex(0xFFFFFF, 0.05), gridLine: hex(0xFFFFFF, 0.10), wall: hex(0xB4B4B4),
    windowGlass: hex(0x8C8C8C), ring: hex(0xC8C8C8), shadow: hex(0x000000, 0.6),
    bodyFrontTop: hex(0xFAFAFA), bodyFrontBottom: hex(0xDCDCDC), bodyTop: hex(0xFFFFFF), bodySide: hex(0xA8A8A8),
    bezel: hex(0xC4C4C4), grille: hex(0x1C1C1C), blade: hex(0x505050), hub: hex(0x0A0A0A),
    guardRing: hex(0xE6E6E6, 0.45), cassette: hex(0xE6E6E6), cassetteRim: hex(0x1C1C1C), dot: hex(0x7A7A7A))

func makeContext() -> CGContext {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8,
                              bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fail("could not create bitmap context") }
    // Flip so y grows downward, which matches how the layout numbers below were designed.
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    return ctx
}

func writePNG(_ ctx: CGContext, to path: String) {
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil)
    else { fail("could not encode \(path)") }
    CGImageDestinationAddImage(dest, image, nil)
    if !CGImageDestinationFinalize(dest) { fail("could not write \(path)") }
}

/// Oblique projection used for the whole scene: the floor plan is rotated about 24 degrees
/// and squashed vertically, and height goes straight up the screen.
struct Projection {
    let origin = CGPoint(x: 512, y: 640)
    let xAxis: CGPoint
    let yAxis: CGPoint

    init(angle: CGFloat = 0.42, squash: CGFloat = 0.55) {
        xAxis = CGPoint(x: cos(angle), y: squash * sin(angle))
        yAxis = CGPoint(x: -sin(angle), y: squash * cos(angle))
    }

    /// x runs along the sampler's width, y toward the viewer, z up.
    func point(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat = 0) -> CGPoint {
        CGPoint(x: origin.x + xAxis.x * x + yAxis.x * y, y: origin.y + xAxis.y * x + yAxis.y * y - z)
    }

    var floorTransform: CGAffineTransform {
        CGAffineTransform(a: xAxis.x, b: xAxis.y, c: yAxis.x, d: yAxis.y, tx: origin.x, ty: origin.y)
    }

    /// Maps a flat drawing (x right, y down) onto a vertical plane facing the viewer.
    func frontTransform(topLeft: CGPoint) -> CGAffineTransform {
        CGAffineTransform(a: xAxis.x, b: xAxis.y, c: 0, d: 1, tx: topLeft.x, ty: topLeft.y)
    }
}

func drawBackground(_ ctx: CGContext, _ p: Palette) {
    ctx.drawLinearGradient(gradient([p.backgroundTop, p.backgroundBottom], [0, 1]),
                           start: CGPoint(x: 200, y: 0), end: CGPoint(x: 700, y: canvas),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let center = CGPoint(x: 512, y: 470)
    ctx.drawRadialGradient(gradient([p.glow, faded(p.glow, 0)], [0, 1]),
                           startCenter: center, startRadius: 0, endCenter: center, endRadius: 520, options: [])
}

/// The room as seen in a LiDAR scan: floor with grid, walls, a door with its swing, a window.
/// Drawn in floor coordinates, centered on the origin.
func drawFloorPlan(_ ctx: CGContext, _ p: Palette, _ proj: Projection) {
    let half: CGFloat = 295
    let room = CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half)
    let wall: CGFloat = 30
    ctx.saveGState()
    ctx.concatenate(proj.floorTransform)

    ctx.setFillColor(p.floor)
    ctx.fill(room)
    ctx.setStrokeColor(p.gridLine)
    ctx.setLineWidth(3.5)
    for step in stride(from: room.minX + 100, to: room.maxX, by: 100) {
        ctx.move(to: CGPoint(x: step, y: room.minY)); ctx.addLine(to: CGPoint(x: step, y: room.maxY))
        ctx.move(to: CGPoint(x: room.minX, y: step)); ctx.addLine(to: CGPoint(x: room.maxX, y: step))
    }
    ctx.strokePath()

    // Walls run all the way round except a door gap on the near wall, left side.
    let doorStart = room.minX + 70, doorEnd = room.minX + 230
    ctx.setStrokeColor(p.wall)
    ctx.setLineWidth(wall)
    ctx.setLineCap(.square)
    ctx.setLineJoin(.miter)
    ctx.move(to: CGPoint(x: doorEnd, y: room.maxY))
    ctx.addLine(to: CGPoint(x: room.maxX, y: room.maxY))
    ctx.addLine(to: CGPoint(x: room.maxX, y: room.minY))
    ctx.addLine(to: CGPoint(x: room.minX, y: room.minY))
    ctx.addLine(to: CGPoint(x: room.minX, y: room.maxY))
    ctx.addLine(to: CGPoint(x: doorStart, y: room.maxY))
    ctx.strokePath()

    let doorWidth = doorEnd - doorStart
    let hinge = CGPoint(x: doorStart, y: room.maxY)
    ctx.setLineCap(.round)
    ctx.setLineWidth(wall * 0.45)
    ctx.move(to: hinge); ctx.addLine(to: CGPoint(x: hinge.x, y: hinge.y - doorWidth)); ctx.strokePath()
    ctx.setLineWidth(wall * 0.3)
    ctx.setLineDash(phase: 0, lengths: [wall * 0.45, wall * 0.65])
    ctx.addArc(center: hinge, radius: doorWidth, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])

    // Window on the right wall: the wall is replaced by two thin glass lines.
    let windowTop = room.minY + 70, windowBottom = room.minY + 250
    ctx.setLineCap(.butt)
    ctx.setBlendMode(.copy)
    ctx.setStrokeColor(p.backgroundBottom)
    ctx.setLineWidth(wall + 2)
    ctx.move(to: CGPoint(x: room.maxX, y: windowTop)); ctx.addLine(to: CGPoint(x: room.maxX, y: windowBottom))
    ctx.strokePath()
    ctx.setBlendMode(.normal)
    ctx.setStrokeColor(p.windowGlass)
    ctx.setLineWidth(wall * 0.3)
    for offset in [-wall * 0.33, wall * 0.33] {
        ctx.move(to: CGPoint(x: room.maxX + offset, y: windowTop - wall / 2))
        ctx.addLine(to: CGPoint(x: room.maxX + offset, y: windowBottom + wall / 2))
    }
    ctx.strokePath()

    // Location ring: where the sampler sits.
    let ringCenter = samplerSpot
    let radius: CGFloat = 235
    ctx.setFillColor(faded(p.ring, 0.16))
    ctx.addEllipse(in: CGRect(x: ringCenter.x - radius, y: ringCenter.y - radius, width: 2 * radius, height: 2 * radius))
    ctx.fillPath()
    ctx.setStrokeColor(p.ring)
    ctx.setLineWidth(18)
    ctx.addEllipse(in: CGRect(x: ringCenter.x - radius, y: ringCenter.y - radius, width: 2 * radius, height: 2 * radius))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawShadow(_ ctx: CGContext, _ p: Palette, _ proj: Projection) {
    ctx.saveGState()
    ctx.concatenate(proj.floorTransform)
    let center = CGPoint(x: samplerSpot.x + 25, y: samplerSpot.y + 25)
    ctx.drawRadialGradient(gradient([p.shadow, faded(p.shadow, 0)], [0.35, 1]),
                           startCenter: center, startRadius: 0, endCenter: center, endRadius: 250, options: [])
    ctx.restoreGState()
}

/// Round fan grille: navy disc, swept blades, dark hub, light guard rings.
func drawFan(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, _ p: Palette) {
    func polar(_ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle))
    }
    ctx.setFillColor(p.grille)
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    ctx.fillPath()

    let hubRadius = r * 0.30, tipRadius = r * 0.9
    let bladeCount = 7
    ctx.setFillColor(p.blade)
    for i in 0..<bladeCount {
        let a = CGFloat(i) * 2 * .pi / CGFloat(bladeCount)
        ctx.move(to: polar(hubRadius, a))
        ctx.addQuadCurve(to: polar(tipRadius, a + 0.55), control: polar(tipRadius * 0.72, a - 0.05))
        ctx.addQuadCurve(to: polar(hubRadius, a + 0.62), control: polar(tipRadius * 0.75, a + 0.62))
        ctx.closePath()
    }
    ctx.fillPath()

    ctx.setFillColor(p.hub)
    ctx.addEllipse(in: CGRect(x: c.x - hubRadius, y: c.y - hubRadius, width: 2 * hubRadius, height: 2 * hubRadius))
    ctx.fillPath()

    ctx.setStrokeColor(p.guardRing)
    ctx.setLineWidth(r * 0.035)
    for f: CGFloat in [0.62, 0.86] {
        ctx.addEllipse(in: CGRect(x: c.x - r * f, y: c.y - r * f, width: 2 * r * f, height: 2 * r * f))
    }
    ctx.strokePath()
}

/// The Apollo: a rounded cube, one big front fan grille, the filter cassette in its top slot,
/// and the small red-orange dot low on the front. No lettering.
func drawApollo(_ ctx: CGContext, _ p: Palette, _ proj: Projection) {
    let width: CGFloat = 340, depth: CGFloat = 175, height: CGFloat = 340
    let corner: CGFloat = 26
    let hw = width / 2, hd = depth / 2
    func pt(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint {
        proj.point(samplerSpot.x + x, samplerSpot.y + y, z)
    }

    // Silhouette in the side color; the round-joined stroke softens every outer corner.
    let hull = CGMutablePath()
    hull.addLines(between: [pt(-hw, hd, 0), pt(hw, hd, 0), pt(hw, -hd, 0),
                            pt(hw, -hd, height), pt(-hw, -hd, height), pt(-hw, hd, height)])
    hull.closeSubpath()
    ctx.setFillColor(p.bodySide)
    ctx.setStrokeColor(p.bodySide)
    ctx.setLineWidth(corner * 2)
    ctx.setLineJoin(.round)
    ctx.addPath(hull)
    ctx.drawPath(using: .fillStroke)

    let top = CGMutablePath()
    top.addLines(between: [pt(-hw, hd, height), pt(hw, hd, height), pt(hw, -hd, height), pt(-hw, -hd, height)])
    top.closeSubpath()
    ctx.setFillColor(p.bodyTop)
    ctx.setStrokeColor(p.bodyTop)
    ctx.addPath(top)
    ctx.drawPath(using: .fillStroke)

    // Filter cassette standing in the top slot, flat end up.
    let slotY = hd * 0.72, cassetteHalf = width * 0.27, rise: CGFloat = 34
    let cassette = CGMutablePath()
    cassette.addLines(between: [pt(-cassetteHalf, slotY, height), pt(-cassetteHalf, slotY, height + rise),
                                pt(cassetteHalf, slotY, height + rise), pt(cassetteHalf, slotY, height)])
    ctx.setFillColor(p.cassetteRim)
    ctx.setStrokeColor(p.cassetteRim)
    ctx.setLineWidth(10)
    ctx.move(to: pt(-cassetteHalf - 14, slotY, height)); ctx.addLine(to: pt(cassetteHalf + 14, slotY, height))
    ctx.strokePath()
    ctx.setFillColor(p.cassette)
    ctx.setLineWidth(6)
    ctx.addPath(cassette)
    ctx.closePath()
    ctx.drawPath(using: .fillStroke)

    // Front face in its own flat frame.
    let topLeft = pt(-hw, hd, height)
    let faceCenter = CGPoint(x: hw, y: height * 0.5)
    let fanRadius = width * 0.39
    ctx.saveGState()
    ctx.concatenate(proj.frontTransform(topLeft: topLeft))
    let face = CGPath(roundedRect: CGRect(x: -corner, y: -corner, width: width + 2 * corner, height: height + 2 * corner),
                      cornerWidth: corner * 2.4, cornerHeight: corner * 2.4, transform: nil)
    ctx.saveGState()
    ctx.addPath(face)
    ctx.clip()
    ctx.drawLinearGradient(gradient([p.bodyFrontTop, p.bodyFrontBottom], [0, 1]),
                           start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: height), options: [])
    ctx.restoreGState()

    let bezel = fanRadius * 1.09
    ctx.setFillColor(p.bezel)
    ctx.addEllipse(in: CGRect(x: faceCenter.x - bezel, y: faceCenter.y - bezel, width: 2 * bezel, height: 2 * bezel))
    ctx.fillPath()
    drawFan(ctx, center: faceCenter, radius: fanRadius, p)

    // The cassette hangs from the slot down in front of the fan: flat sides, round end.
    let loop = CGMutablePath()
    loop.move(to: CGPoint(x: faceCenter.x - cassetteHalf, y: 0))
    loop.addLine(to: CGPoint(x: faceCenter.x - cassetteHalf, y: faceCenter.y))
    loop.addArc(center: faceCenter, radius: cassetteHalf, startAngle: .pi, endAngle: 0, clockwise: true)
    loop.addLine(to: CGPoint(x: faceCenter.x + cassetteHalf, y: 0))
    ctx.setStrokeColor(p.cassette)
    ctx.setLineWidth(13)
    ctx.addPath(loop)
    ctx.strokePath()

    let dotRadius = width * 0.036
    ctx.setFillColor(p.dot)
    ctx.addEllipse(in: CGRect(x: width * 0.8 - dotRadius, y: height * 0.9 - dotRadius,
                              width: 2 * dotRadius, height: 2 * dotRadius))
    ctx.fillPath()
    ctx.restoreGState()
}

func renderIcon(_ p: Palette) -> CGContext {
    let ctx = makeContext()
    let proj = Projection()
    drawBackground(ctx, p)
    drawFloorPlan(ctx, p, proj)
    drawShadow(ctx, p, proj)
    drawApollo(ctx, p, proj)
    return ctx
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else { fail("usage: swift RenderAppIcon.swift <output directory>") }
let outputDirectory = arguments[1]
let variants: [(file: String, palette: Palette)] = [
    ("AppIcon-Default.png", defaultPalette),
    ("AppIcon-Dark.png", darkPalette),
    ("AppIcon-Tinted.png", tintedPalette),
]
for variant in variants {
    let path = (outputDirectory as NSString).appendingPathComponent(variant.file)
    writePNG(renderIcon(variant.palette), to: path)
    print("wrote \(path)")
}
