#!/usr/bin/env swift
// Draws the full-bleed TunePresence icon artwork (1024x1024 PNG) using CoreGraphics.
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

// Background gradient: hot pink -> magenta -> violet.
let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFF2D55), color(0xF0247F), color(0x9B4DFF), color(0x6A4DF5)] as CFArray,
    locations: [0.0, 0.38, 0.78, 1.0]
)!
ctx.drawLinearGradient(
    gradient,
    start: CGPoint(x: 0, y: size),
    end: CGPoint(x: size, y: 0),
    options: []
)

// Soft light bloom top-left and deep violet vignette bottom-right.
let bloom = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFFFFFF, 0.34), color(0xFFFFFF, 0.0)] as CFArray,
    locations: [0, 1]
)!
ctx.drawRadialGradient(
    bloom,
    startCenter: CGPoint(x: 250, y: 820),
    startRadius: 0,
    endCenter: CGPoint(x: 250, y: 820),
    endRadius: 620,
    options: []
)
let vignette = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0x3B1A8F, 0.0), color(0x2A0F6B, 0.42)] as CFArray,
    locations: [0, 1]
)!
ctx.drawRadialGradient(
    vignette,
    startCenter: CGPoint(x: 560, y: 520),
    startRadius: 260,
    endCenter: CGPoint(x: 560, y: 520),
    endRadius: 760,
    options: []
)

// --- Beamed music note (♫) -------------------------------------------------
let noteColor = color(0xFFFFFF)
let noteTop = color(0xFFF2F8)

func notePath() -> CGPath {
    let path = CGMutablePath()

    // Left note head.
    let leftHead = CGPath(ellipseIn: CGRect(x: -68, y: -47, width: 136, height: 94), transform: nil)
    var tilt = CGAffineTransform(translationX: 408, y: 352).rotated(by: -0.34)
    path.addPath(leftHead.copy(using: &tilt)!)

    // Right note head.
    let rightHead = CGPath(ellipseIn: CGRect(x: -68, y: -47, width: 136, height: 94), transform: nil)
    tilt = CGAffineTransform(translationX: 632, y: 398).rotated(by: -0.34)
    path.addPath(rightHead.copy(using: &tilt)!)

    // Left stem.
    path.addRect(CGRect(x: 456, y: 352, width: 28, height: 356))
    // Right stem.
    path.addRect(CGRect(x: 680, y: 398, width: 28, height: 356))

    // Beam connecting the stem tops.
    path.move(to: CGPoint(x: 456, y: 708))
    path.addLine(to: CGPoint(x: 708, y: 754))
    path.addLine(to: CGPoint(x: 708, y: 692))
    path.addLine(to: CGPoint(x: 456, y: 646))
    path.closeSubpath()

    return path
}

// Note shadow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: color(0x1A0638, 0.45))
ctx.addPath(notePath())
ctx.setFillColor(noteColor)
ctx.fillPath()
ctx.restoreGState()

// Note fill with a subtle vertical gradient.
ctx.saveGState()
ctx.addPath(notePath())
ctx.clip()
let noteGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [noteTop, noteColor, color(0xF3E6FF)] as CFArray,
    locations: [0, 0.55, 1]
)!
ctx.drawLinearGradient(
    noteGradient,
    start: CGPoint(x: 0, y: 780),
    end: CGPoint(x: 0, y: 280),
    options: []
)
// Glassy diagonal sheen across the note.
let sheen = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFFFFFF, 0.0), color(0xFFFFFF, 0.55), color(0xFFFFFF, 0.0)] as CFArray,
    locations: [0.0, 0.5, 1.0]
)!
ctx.drawLinearGradient(
    sheen,
    start: CGPoint(x: 380, y: 420),
    end: CGPoint(x: 620, y: 780),
    options: []
)
ctx.restoreGState()

// --- Online status dot (bottom-right) --------------------------------------
let dotCenter = CGPoint(x: 744, y: 286)
let dotRadius: CGFloat = 64

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: color(0x1A0638, 0.45))
ctx.setFillColor(color(0xFFFFFF))
ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotRadius - 16, y: dotCenter.y - dotRadius - 16, width: (dotRadius + 16) * 2, height: (dotRadius + 16) * 2))
ctx.restoreGState()

ctx.saveGState()
ctx.addEllipse(in: CGRect(x: dotCenter.x - dotRadius, y: dotCenter.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
ctx.clip()
let dotGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0x5EF08A), color(0x22C55E), color(0x16A34A)] as CFArray,
    locations: [0, 0.55, 1]
)!
ctx.drawLinearGradient(
    dotGradient,
    start: CGPoint(x: dotCenter.x, y: dotCenter.y + dotRadius),
    end: CGPoint(x: dotCenter.x, y: dotCenter.y - dotRadius),
    options: []
)
ctx.restoreGState()

guard let image = ctx.makeImage() else { fatalError("no image") }
let rep = NSBitmapImageRep(cgImage: image)
guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
try data.write(to: URL(fileURLWithPath: outputPath))
print("wrote \(outputPath)")
