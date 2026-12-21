#!/usr/bin/env swift
// Draws the full-bleed TunePresence icon artwork (1024x1024 PNG).
// The glyph is Apple's own SF Symbol "music.note", so it matches macOS iconography.
// Usage: swift scripts/draw_icon.swift <output.png>
import AppKit
import CoreGraphics
import Foundation

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-source.png"
let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("no context") }

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

// MARK: Background — warm coral through magenta into violet.

let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFF3B5C), color(0xEF2A72), color(0xBE2AA6), color(0x6C3BF4)] as CFArray,
    locations: [0.0, 0.34, 0.66, 1.0]
)!
ctx.drawLinearGradient(
    gradient,
    start: CGPoint(x: 60, y: size - 40),
    end: CGPoint(x: size - 40, y: 40),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// Soft top-left light source.
let bloom = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFFFFFF, 0.24), color(0xFFFFFF, 0.05), color(0xFFFFFF, 0.0)] as CFArray,
    locations: [0, 0.45, 1]
)!
ctx.drawRadialGradient(
    bloom,
    startCenter: CGPoint(x: 210, y: 850),
    startRadius: 0,
    endCenter: CGPoint(x: 210, y: 850),
    endRadius: 640,
    options: []
)

// Depth in the bottom-right corner.
let shade = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0x2E0B6E, 0.0), color(0x2E0B6E, 0.42)] as CFArray,
    locations: [0, 1]
)!
ctx.drawRadialGradient(
    shade,
    startCenter: CGPoint(x: 520, y: 560),
    startRadius: 300,
    endCenter: CGPoint(x: 520, y: 560),
    endRadius: 820,
    options: []
)

// MARK: Music note glyph (SF Symbol)

let pointSize: CGFloat = 420
guard let baseSymbol = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil) else {
    fatalError("SF Symbol music.note is unavailable")
}
let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .bold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white]))
guard let symbol = baseSymbol.withSymbolConfiguration(configuration) else {
    fatalError("could not configure symbol")
}

let symbolSize = symbol.size
let targetHeight: CGFloat = 560
let scale = targetHeight / max(symbolSize.height, 1)
let glyphWidth = symbolSize.width * scale
let glyphHeight = symbolSize.height * scale
// Optical centering: slightly up and left so the green presence dot balances the composition.
let glyphRect = CGRect(
    x: (size - glyphWidth) / 2 - 16,
    y: (size - glyphHeight) / 2 + 22,
    width: glyphWidth,
    height: glyphHeight
)

// Soft shadow under the glyph.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 38, color: color(0x2A075E, 0.48))
drawSymbol(symbol, in: glyphRect, context: ctx)
ctx.restoreGState()

// The glyph itself with a gentle top-to-bottom white tint.
drawSymbol(symbol, in: glyphRect, context: ctx)

// Subtle specular sheen across the upper half of the glyph.
ctx.saveGState()
ctx.setBlendMode(.sourceAtop)
let sheen = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFFFFFF, 0.0), color(0xFFFFFF, 0.0)] as CFArray,
    locations: [0, 1]
)!
_ = sheen
ctx.restoreGState()

// MARK: Presence dot (bottom-right)

let dotCenter = CGPoint(x: 768, y: 250)
let dotRadius: CGFloat = 46
let ringWidth: CGFloat = 13

// White ring with a soft shadow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x2A075E, 0.42))
ctx.setFillColor(color(0xFFFFFF))
let ringRect = CGRect(
    x: dotCenter.x - dotRadius - ringWidth,
    y: dotCenter.y - dotRadius - ringWidth,
    width: (dotRadius + ringWidth) * 2,
    height: (dotRadius + ringWidth) * 2
)
ctx.fillEllipse(in: ringRect)
ctx.restoreGState()

// Green dot with a subtle top-lit gradient.
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: dotCenter.x - dotRadius, y: dotCenter.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
ctx.clip()
let dotGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0x7CF59B), color(0x34D058), color(0x1FA84A)] as CFArray,
    locations: [0, 0.5, 1]
)!
ctx.drawLinearGradient(
    dotGradient,
    start: CGPoint(x: dotCenter.x, y: dotCenter.y + dotRadius),
    end: CGPoint(x: dotCenter.x, y: dotCenter.y - dotRadius),
    options: []
)
ctx.restoreGState()

// MARK: Output

guard let image = ctx.makeImage() else { fatalError("no image") }
let rep = NSBitmapImageRep(cgImage: image)
guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
try data.write(to: URL(fileURLWithPath: outputPath))
print("wrote \(outputPath)")

/// Draws a white template symbol into a CoreGraphics context (y-up coordinates).
func drawSymbol(_ symbol: NSImage, in rect: CGRect, context: CGContext) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
}
