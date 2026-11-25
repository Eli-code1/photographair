// Task 94 (code audit TEST-1): draws the two made-up pictures the picture check test runs the real checks on, a sign
// with large printed words and a plain wall, into IndoorAirMapperUITests/PictureCheckFixtures/. Drawn here, so they are
// ours to give away (CC0). Run from the repository root: swift Tools/make-picture-check-fixtures.swift
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: "IndoorAirMapperUITests/PictureCheckFixtures", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let width = 1280, height = 960

func save(_ name: String, draw: (CGContext) -> Void) {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    draw(context)
    let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    CGImageDestinationFinalize(destination)
}

// A wall: a soft grey, a little lighter at the top, nothing on it.
save("wall.jpg") { context in
    let colors = [CGColor(gray: 0.78, alpha: 1), CGColor(gray: 0.88, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: colors, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
}

// A sign: printed words a person could read, as on a door or a whiteboard.
save("sign.jpg") { context in
    context.setFillColor(CGColor(gray: 0.85, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 160, y: 260, width: 960, height: 440))
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 110, nil)
    for (index, words) in ["ROOM 214", "LAB MEETING"].enumerated() {
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1)] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, words as CFString, attributes))
        let bounds = CTLineGetImageBounds(line, context)
        context.textPosition = CGPoint(x: (CGFloat(width) - bounds.width) / 2, y: 520 - CGFloat(index) * 170)
        CTLineDraw(line, context)
    }
}
print("wrote wall.jpg and sign.jpg")
