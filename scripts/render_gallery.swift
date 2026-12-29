#!/usr/bin/env swift
// Compose the README from real, offline SwiftUI captures.
// Run from the repository root after scripts/render_snapshots.sh.
import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let input = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "snapshots", isDirectory: true)
let output = root.appendingPathComponent("docs/screenshots", isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func image(_ name: String, in folder: URL = input) -> CGImage {
    let url = folder.appendingPathComponent(name + ".png")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("Missing \(url.path)") }
    return image
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat(hex >> 16) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha
    ])!
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

struct Canvas {
    let ctx: CGContext
    let rect: CGRect

    init(width: Int, height: Int, background: UInt32) {
        ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(color(background))
        ctx.fill(rect)
    }

    func glow(_ hex: UInt32, strength: CGFloat, x: CGFloat, y: CGFloat, radius: CGFloat) {
        let center = CGPoint(x: x, y: y)
        ctx.drawRadialGradient(gradient([color(hex, strength), color(hex, 0)]),
                               startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    func player(_ name: String, center: CGPoint, width: CGFloat) {
        let panel = image("popover-" + name)
        let height = (width * CGFloat(panel.height) / CGFloat(panel.width)).rounded()
        let frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height).integral
        let radius = width * 0.062
        let path = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -28), blur: 61, color: color(0x060314, 0.55))
        ctx.setFillColor(color(0x171522))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(panel, in: frame)
        ctx.addPath(path)
        ctx.setLineWidth(3)
        ctx.setStrokeColor(color(0xFFFFFF, 0.26))
        ctx.strokePath()
        ctx.restoreGState()
    }

    func text(_ string: String, point: CGPoint, size: CGFloat, weight: NSFont.Weight, spacing: CGFloat, ink: UInt32) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let line = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .kern: spacing,
            .foregroundColor: NSColor(cgColor: color(ink))!
        ])
        precondition(line.size().width < 1110, "Text exceeds the safe width")
        line.draw(at: point)
    }

    func write(_ name: String) throws {
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        let url = output.appendingPathComponent(name + ".jpg")
        let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.93])!
        try data.write(to: url, options: .atomic)
        print("wrote \(url.lastPathComponent)")
    }
}

func banner(korean: Bool) throws {
    let art = Canvas(width: 2000, height: 1000, background: 0x0E0D18)
    let ctx = art.ctx
    art.glow(0x58306B, strength: 0.41, x: 168, y: 1240, radius: 841)
    art.glow(0xFF635A, strength: 0.70, x: 1662, y: 1087, radius: 990)
    art.glow(0x713DFF, strength: 0.83, x: 1923, y: -134, radius: 1037)
    // Concentric grooves echo the record on the app icon.
    let center = CGPoint(x: 1580, y: 500)
    for index in 0..<60 {
        let r = CGFloat(330 + index * 8)
        let lum = (index.isMultiple(of: 6) ? 0.18 : 0.08) * (1 - CGFloat(index) / 62)
        ctx.setStrokeColor(color(0xFFF3F1, lum))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }
    // The visual pulse follows the same curve as the elapsed portion of the scrubber.
    ctx.saveGState()
    for index in 0...16 {
        let offset = CGFloat(index)
        let alpha = (0.54 - offset * 0.025)
        ctx.beginPath()
        for x in stride(from: -4, through: 2004, by: 4) {
            let t = CGFloat(x)
            let envelope = exp(-pow((t - 1170) / 510, 2))
            let y = 91 + t * 0.12 + (47 + 97 * envelope) * sin(t / 176 + offset * 0.097)
                + 19 * sin(t / 85 + offset * 0.09) - offset * 2.1
            let point = CGPoint(x: t, y: y)
            if x == -4 { ctx.move(to: point) } else { ctx.addLine(to: point) }
        }
        ctx.setLineWidth(1.9)
        ctx.replacePathWithStrokedPath()
        ctx.saveGState()
        ctx.clip()
        ctx.drawLinearGradient(gradient([color(0xFF9676, alpha), color(0xF45285, alpha), color(0x9755FB, alpha),
                                         color(0x7E7BFF, alpha)]),
                               start: .zero, end: CGPoint(x: 2000, y: 0), options: [])
        ctx.restoreGState()
    }
    ctx.restoreGState()
    ctx.draw(image("icon", in: output), in: CGRect(x: 106, y: 587, width: 246, height: 246))
    art.text("TunePresence", point: CGPoint(x: 124, y: 406), size: 148, weight: .bold, spacing: -2.9, ink: 0xFFFFFF)
    art.text(korean ? "지금 듣는 음악을 Discord에." : "Now playing, on Discord.",
             point: CGPoint(x: 134, y: 326), size: korean ? 60 : 63, weight: .medium, spacing: -0.9, ink: 0xE0DAE9)
    art.player(korean ? "ko-dark" : "playing-dark", center: center, width: 562)
    try art.write(korean ? "hero-ko" : "hero")
}

func players(korean: Bool) throws {
    let art = Canvas(width: 2000, height: 1080, background: 0x242035)
    art.glow(0x4B94D8, strength: 0.63, x: 185, y: 995, radius: 1040)
    art.glow(0x993258, strength: 0.63, x: 952, y: 113, radius: 1050)
    art.glow(0xE29563, strength: 0.52, x: 1864, y: 920, radius: 1050)
    let suffix = korean ? "-ko" : ""
    art.player("spotify\(suffix)-dark", center: CGPoint(x: 394, y: 540), width: 548)
    art.player("private\(suffix)-light", center: CGPoint(x: 1000, y: 540), width: 548)
    art.player("youtube\(suffix)-dark", center: CGPoint(x: 1606, y: 540), width: 548)
    try art.write(korean ? "players-ko" : "players")
}

for korean in [false, true] {
    try banner(korean: korean)
    try players(korean: korean)
}

// Keep existing links to individual captures working. Only the documentation
// contains the demo images, so none of this artwork is added to the .app.
let individual = [
    "welcome", "sharing", "welcome-ko", "sharing-ko", "window-playing-dark",
    "popover-playing-dark", "popover-playing-light", "popover-ko-dark",
    "popover-airplay-dark", "popover-blue-dark", "popover-empty-dark", "popover-paused-dark",
    "popover-private-dark", "popover-spotify-dark", "popover-youtube-dark",
    "settings-general-dark", "settings-sources-dark", "settings-presence-dark",
    "settings-presence-light", "settings-presence-ko-dark", "settings-artwork-dark",
    "settings-advanced-dark", "settings-about-dark"
]
for name in individual {
    let filename = name + ".png"
    try Data(contentsOf: input.appendingPathComponent(filename))
        .write(to: output.appendingPathComponent(filename), options: .atomic)
}
