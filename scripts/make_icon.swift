#!/usr/bin/env swift
// Converts a square source image into a macOS-style rounded app icon and an .icns file.
// Usage: swift scripts/make_icon.swift <source-image> <output.icns> [docs-icon.png] [connector-icons-directory]
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("usage: make_icon.swift <source-image> <output.icns> [docs-icon.png] [connector-icons-directory]\n", stderr)
    exit(1)
}

let sourcePath = CommandLine.arguments[1]
let outputPath = CommandLine.arguments[2]
let fileManager = FileManager.default

guard let sourceImage = NSImage(contentsOfFile: sourcePath),
      let cgSource = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("error: could not load \(sourcePath)\n", stderr)
    exit(1)
}

let canvas: CGFloat = 1024

func renderIcon(size: CGFloat, compact: Bool = false) -> Data {
    let inset: CGFloat = compact ? 32 : (size <= 32 ? 72 : 100)
    let contentSize: CGFloat = canvas - inset * 2
    let radius: CGFloat = contentSize * 0.2237
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: Int(size),
        height: Int(size),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("could not create context") }

    let scale = size / canvas
    ctx.scaleBy(x: scale, y: scale)
    ctx.interpolationQuality = .high

    let rect = CGRect(x: inset, y: inset, width: contentSize, height: contentSize)
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft drop shadow under the icon tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 26 * scale, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.06, blue: 0.16, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to the rounded tile and draw the artwork.
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(cgSource, in: rect)

    // Subtle top highlight for depth.
    let highlight = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.05),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(
        highlight,
        start: CGPoint(x: 0, y: canvas - inset),
        end: CGPoint(x: 0, y: canvas * 0.52),
        options: []
    )
    ctx.restoreGState()

    // Crisp inner stroke.
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(3)
    ctx.strokePath()

    guard let cgImage = ctx.makeImage(),
          let data = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else {
        fatalError("could not encode PNG")
    }
    return data
}

let iconsetURL = fileManager.temporaryDirectory.appendingPathComponent("TunePresence-\(UUID().uuidString).iconset")
try fileManager.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

defer { try? fileManager.removeItem(at: iconsetURL) }

let entries: [(name: String, pixels: CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

for entry in entries {
    try renderIcon(size: entry.pixels).write(to: iconsetURL.appendingPathComponent(entry.name))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", outputPath]
try iconutil.run()
iconutil.waitUntilExit()

if iconutil.terminationStatus != 0 {
    fputs("error: iconutil failed\n", stderr)
    exit(1)
}
print("wrote \(outputPath)")

if CommandLine.arguments.count >= 4 {
    try renderIcon(size: 512).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
}
if CommandLine.arguments.count >= 5 {
    let directory = URL(fileURLWithPath: CommandLine.arguments[4], isDirectory: true)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    for size in [16, 32, 48, 128] {
        try renderIcon(size: CGFloat(size), compact: true)
            .write(to: directory.appendingPathComponent("icon-\(size).png"))
    }
}
