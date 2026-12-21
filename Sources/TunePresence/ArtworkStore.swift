import AppKit
import Observation
import os
import TunePresenceCore

/// Loads and caches album artwork for the UI: first from Music.app itself (the exact cover,
/// including local files), then falling back to the catalog artwork URL used for Discord.
@MainActor
@Observable
final class ArtworkStore {
    private let music: MusicControlling
    private(set) var images: [String: NSImage] = [:]
    /// Tiny downscaled copies of the artwork used as smooth ambient backdrops.
    private(set) var backdrops: [String: NSImage] = [:]
    /// Accent colours sampled from each cover, used to tint the panel's controls.
    private(set) var palettes: [String: AccentPalette] = [:]

    @ObservationIgnored private var localTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var remoteTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var localAttempted: Set<String> = []
    @ObservationIgnored private var remoteAttempted: Set<String> = []
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private let logger = Logger(subsystem: "dev.tunepresence.app", category: "artwork")
    private let maxCachedImages = 16

    init(music: MusicControlling) {
        self.music = music
    }

    func image(for snapshot: NowPlaying?) -> NSImage? {
        guard let snapshot else { return nil }
        return images[snapshot.trackKey]
    }

    /// Pre-blurred (heavily downscaled) artwork for the popover background.
    func backdrop(for snapshot: NowPlaying?) -> NSImage? {
        guard let snapshot else { return nil }
        return backdrops[snapshot.trackKey]
    }

    /// Accent palette for the snapshot's cover, or the app's default palette when no cover is loaded yet.
    func palette(for snapshot: NowPlaying?) -> AccentPalette {
        guard let snapshot, let palette = palettes[snapshot.trackKey] else { return .fallback }
        return palette
    }

    /// Starts loading artwork for the snapshot if it is not cached yet.
    /// Tries Music.app's own artwork first and falls back to `remoteURL` (the catalog cover).
    func load(for snapshot: NowPlaying?, remoteURL: String? = nil) {
        guard let snapshot, snapshot.state != .stopped else { return }
        let key = snapshot.trackKey
        guard images[key] == nil else { return }

        if !localAttempted.contains(key) {
            localAttempted.insert(key)
            localTasks[key] = Task { [weak self] in
                let data = await self?.music.fetchArtworkData(for: snapshot.trackKey)
                guard let self else { return }
                self.localTasks[key] = nil
                if let data, let image = NSImage(data: data), Self.isUsable(image) {
                    self.logger.info("Artwork source: source app (\(data.count, privacy: .public) bytes)")
                    self.store(image, for: key)
                } else {
                    self.logger.info("Source artwork unavailable; using catalog artwork")
                    self.loadRemote(for: key, urlString: remoteURL)
                }
            }
        } else if remoteTasks[key] == nil, !remoteAttempted.contains(key) {
            loadRemote(for: key, urlString: remoteURL)
        }
    }

    private func loadRemote(for key: String, urlString: String?) {
        guard images[key] == nil, remoteTasks[key] == nil, !remoteAttempted.contains(key) else { return }
        guard let urlString, let url = URL(string: urlString), url.scheme?.lowercased() == "https" else { return }
        remoteAttempted.insert(key)
        remoteTasks[key] = Task { [weak self] in
            let image = await Self.downloadImage(from: url)
            guard let self else { return }
            self.remoteTasks[key] = nil
            if let image {
                self.logger.info("Artwork source: catalog URL")
                self.store(image, for: key)
            } else {
                self.logger.error("Artwork download failed")
            }
        }
    }

    private static func downloadImage(from url: URL) async -> NSImage? {
        guard let data = await SafeImageDownloader.data(from: url.absoluteString, maxBytes: 8 * 1024 * 1024, timeout: 8),
              let image = NSImage(data: data), isUsable(image) else { return nil }
        return image
    }

    private static func isUsable(_ image: NSImage) -> Bool {
        image.isValid && image.size.width > 1 && image.size.height > 1
    }

    private func store(_ image: NSImage, for key: String) {
        images[key] = image
        if let derived = Self.makeBackdrop(from: image) {
            backdrops[key] = derived.backdrop
            palettes[key] = derived.palette
        }
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxCachedImages {
            let evicted = order.removeFirst()
            images[evicted] = nil
            backdrops[evicted] = nil
            palettes[evicted] = nil
            localAttempted.remove(evicted)
            remoteAttempted.remove(evicted)
        }
    }

    /// Downscales the artwork to a 20x20 bitmap: upscaled again it becomes a smooth colour wash,
    /// and its pixels are sampled to derive the panel's accent colours.
    private static func makeBackdrop(from image: NSImage) -> (backdrop: NSImage, palette: AccentPalette)? {
        let side = 20
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        let small = NSImage(size: NSSize(width: side, height: side))
        small.addRepresentation(rep)
        return (small, palette(from: rep))
    }

    /// Averages the cover's pixels (favouring colourful, mid-bright ones) into a two-colour accent palette.
    private static func palette(from rep: NSBitmapImageRep) -> AccentPalette {
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, totalWeight = 0.0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let r = Double(color.redComponent), g = Double(color.greenComponent), b = Double(color.blueComponent)
                let maxC = max(r, g, b), minC = min(r, g, b)
                let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
                let brightness = maxC
                // Skip pure black/white and let saturated mid-tones dominate the average.
                let weight = 0.12 + saturation * 1.5 + (brightness > 0.12 && brightness < 0.96 ? 0.25 : 0)
                sumR += r * weight
                sumG += g * weight
                sumB += b * weight
                totalWeight += weight
            }
        }
        guard totalWeight > 0 else { return .fallback }
        let average = NSColor(srgbRed: sumR / totalWeight, green: sumG / totalWeight, blue: sumB / totalWeight, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        guard saturation > 0.06 else { return .fallback }
        let primary = NSColor(
            hue: hue,
            saturation: min(max(saturation * 1.05, 0.62), 0.9),
            brightness: min(max(brightness, 0.78), 0.96),
            alpha: 1
        )
        // Pick a neighbouring hue that pairs naturally with the dominant one:
        // pink/red drifts toward violet, yellow/green toward teal, cyan/blue toward indigo.
        let offset: CGFloat
        if hue >= 0.78 {
            offset = -0.16
        } else if hue < 0.16 {
            offset = -0.08
        } else if hue < 0.45 {
            offset = 0.07
        } else {
            offset = 0.075
        }
        let secondaryHue = (hue + offset + 1).truncatingRemainder(dividingBy: 1)
        let secondary = NSColor(
            hue: secondaryHue,
            saturation: min(max(saturation * 0.98, 0.58), 0.88),
            brightness: min(max(brightness * 0.9, 0.7), 0.9),
            alpha: 1
        )
        return AccentPalette(primary: primary, secondary: secondary)
    }

    func clear() {
        localTasks.values.forEach { $0.cancel() }
        remoteTasks.values.forEach { $0.cancel() }
        localTasks.removeAll()
        remoteTasks.removeAll()
        localAttempted.removeAll()
        remoteAttempted.removeAll()
        images.removeAll()
        backdrops.removeAll()
        palettes.removeAll()
        order.removeAll()
    }
}
