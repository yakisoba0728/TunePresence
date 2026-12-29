#!/usr/bin/env swift
// Draw the full-bleed TunePresence record and its presence light without a font dependency.
// Usage: swift scripts/draw_icon.swift Resources/icon-source.png Resources/MenuBarTemplate@2x.png
import AppKit
import CoreGraphics
import Foundation

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ rgb: UInt32, _ opacity: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: colorSpace,
        components: [
            CGFloat(rgb >> 16) / 255, CGFloat((rgb >> 8) & 255) / 255,
            CGFloat(rgb & 255) / 255, opacity,
        ])!
}

let outputPath = CommandLine.arguments.dropFirst().first ?? "icon-source.png"

let ctx = CGContext(
    data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let center = CGPoint(x: 512, y: 512)
func gradient(_ colors: [CGColor], at stops: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: stops)!
}
func circle(_ r: CGFloat, at c: CGPoint = center) -> CGRect {
    CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
}
func light(_ c: CGPoint, _ radius: CGFloat, _ tint: UInt32, _ alpha: CGFloat) {
    ctx.drawRadialGradient(
        gradient([color(tint, alpha), color(tint, 0)]),
        startCenter: c, startRadius: 0, endCenter: c, endRadius: radius, options: [])
}

// Sleeve
let field = gradient(
    [color(0xFF9B5B), color(0xFF4159), color(0xED216B), color(0x9522BF), color(0x4E3DFA)],
    at: [0, 0.31, 0.55, 0.81, 1])
ctx.drawLinearGradient(
    field, start: CGPoint(x: 120, y: 1024), end: CGPoint(x: 775, y: 0),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
light(CGPoint(x: 110, y: 900), 490, 0xFFF0BF, 0.26)
light(CGPoint(x: 924, y: 193), 425, 0x4879FF, 0.64)

// Record, rim and reflected light across the grooves.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -27), blur: 54, color: color(0x1E0127, 0.63))
ctx.setFillColor(color(0x0A0514))
ctx.fillEllipse(in: circle(400))
ctx.restoreGState()
ctx.saveGState()
ctx.addEllipse(in: circle(396))
ctx.clip()
let vinyl: [UInt32] = [
    0x120C1D, 0x1B1328, 0x423248, 0x1D1627, 0x0F0A1A, 0x110E1C, 0x2E233E, 0x59475D, 0x2C223A, 0x171124, 0x120C1D,
]
CGContextDrawConicGradient(ctx, gradient(vinyl.map { color($0) }), center, -1.96)
light(CGPoint(x: 273, y: 895), 472, 0xFFB9A2, 0.24)
light(CGPoint(x: 900, y: 237), 410, 0x7B91FF, 0.28)
for i in 0..<24 {
    let r = CGFloat(378 - i * 8)
    ctx.setStrokeColor(color(0x05020E, 0.45))
    ctx.setLineWidth(2)
    ctx.strokeEllipse(in: circle(r))
    ctx.setStrokeColor(color(0xFFFFFF, i % 6 == 0 ? 0.19 : 0.09))
    ctx.setLineWidth(1.5)
    ctx.strokeEllipse(in: circle(r - 2))
}
ctx.setStrokeColor(color(0xFFFFFF, 0.18))
ctx.setLineWidth(4)
ctx.strokeEllipse(in: circle(394))
ctx.restoreGState()

// A single continuous silhouette keeps the note legible at 16 pt.
func note(in ctx: CGContext, scale: CGFloat, at c: CGPoint, fill: CGColor) {
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y)
    ctx.scaleBy(x: scale, y: scale)
    let p = CGMutablePath()
    p.move(to: CGPoint(x: -61, y: 131))
    p.addCurve(to: CGPoint(x: -27, y: 173), control1: CGPoint(x: -61, y: 156), control2: CGPoint(x: -50, y: 168))
    p.addLine(to: CGPoint(x: 135, y: 207))
    p.addCurve(to: CGPoint(x: 166, y: 179), control1: CGPoint(x: 155, y: 211), control2: CGPoint(x: 166, y: 200))
    p.addLine(to: CGPoint(x: 166, y: 132))
    p.addCurve(to: CGPoint(x: 141, y: 103), control1: CGPoint(x: 166, y: 116), control2: CGPoint(x: 158, y: 107))
    p.addLine(to: CGPoint(x: 8, y: 75))
    p.addLine(to: CGPoint(x: 8, y: -116))
    p.addCurve(to: CGPoint(x: -89, y: -212), control1: CGPoint(x: 8, y: -177), control2: CGPoint(x: -32, y: -202))
    p.addCurve(
        to: CGPoint(x: -197, y: -146), control1: CGPoint(x: -150, y: -223), control2: CGPoint(x: -197, y: -201))
    p.addCurve(
        to: CGPoint(x: -112, y: -64), control1: CGPoint(x: -197, y: -97), control2: CGPoint(x: -165, y: -75))
    p.addLine(to: CGPoint(x: -61, y: -53))
    p.closeSubpath()
    ctx.addPath(p)
    ctx.setFillColor(fill)
    ctx.fillPath()
    ctx.restoreGState()
}

ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x05021B, 0.52))
note(in: ctx, scale: 1.15, at: CGPoint(x: 535, y: 515), fill: color(0xFFFFFF))

// Presence light. The dark rim separates it from both the record and the sleeve.
let dot = CGPoint(x: 794, y: 230)
ctx.setFillColor(color(0x0D0B18))
ctx.fillEllipse(in: circle(120, at: dot))
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.addEllipse(in: circle(91, at: dot))
ctx.clip()
ctx.drawLinearGradient(
    gradient([color(0xA5FFD7), color(0x44F0AF), color(0x11C589)]), start: CGPoint(x: 795, y: 322),
    end: CGPoint(x: 795, y: 136), options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])

guard let image = ctx.makeImage(),
    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else {
    fatalError("could not render icon")
}
try data.write(to: URL(fileURLWithPath: outputPath))
print("wrote \(outputPath)")

// A separate mask lets macOS tint the menu extra for any menu bar.
if CommandLine.arguments.count > 2 {
    let mask = CGContext(
        data: nil, width: 36, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let light = CGPoint(x: 29.5, y: 6.5)
    mask.setFillColor(color(0))
    mask.fillEllipse(in: circle(16, at: CGPoint(x: 17, y: 19)))
    mask.setBlendMode(.clear)
    mask.fillEllipse(in: circle(7, at: light))
    note(in: mask, scale: 0.047, at: CGPoint(x: 17.7, y: 19.5), fill: color(0))
    mask.setBlendMode(.normal)
    mask.fillEllipse(in: circle(4.5, at: light))
    let data = NSBitmapImageRep(cgImage: mask.makeImage()!).representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
