import Accelerate
import AppKit
import ImageIO
import Observation
import TunePresenceCore

/// UI-only cover cache. Hidden panels do not schedule downloads or retries.
@MainActor
@Observable
final class ArtworkStore {
    private let music: MusicControlling
    private let download: @Sendable (String) async -> Data?
    private let retryDelay: Duration

    struct Cover {
        // Keep the decoded pixels independent of the current screen scale.
        let image: CGImage
        let backdrop: NSImage?
        let palette: AccentPalette
    }

    private(set) var covers = [String: Cover]()
    @ObservationIgnored private var order = [String]()
    @ObservationIgnored private var activeKey: String?
    @ObservationIgnored private var fallbackURL: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var retrying = false
    @ObservationIgnored var allowNetwork: Bool {
        didSet {
            if oldValue != allowNetwork { suspend() }
        }
    }
    static let capacity = 4
    nonisolated static let pixelLimit = 512

    init(
        music: MusicControlling, allowNetwork: Bool = true,
        retryDelay: Duration = .seconds(30),
        download: @escaping @Sendable (String) async -> Data? = {
            await SafeImageDownloader.data(from: $0, maxBytes: 8 * 1024 * 1024, timeout: 8)
        }
    ) {
        self.music = music
        self.allowNetwork = allowNetwork
        self.retryDelay = retryDelay
        self.download = download
    }

    func image(for snapshot: NowPlaying?) -> CGImage? {
        snapshot.flatMap { covers[$0.trackKey]?.image }
    }

    func backdrop(for snapshot: NowPlaying?) -> NSImage? {
        snapshot.flatMap { covers[$0.trackKey]?.backdrop }
    }

    func palette(for snapshot: NowPlaying?) -> AccentPalette {
        snapshot.flatMap { covers[$0.trackKey]?.palette } ?? .fallback
    }

    /// Prefer the player's artwork. A late catalog result can complete an earlier miss.
    func load(for snapshot: NowPlaying?, remoteURL: String? = nil) {
        guard let snapshot, snapshot.state != .stopped else { suspend(); return }
        let key = snapshot.trackKey
        if activeKey != key {
            suspend()
            activeKey = key
        }
        if covers[key] != nil {
            if order.last != key {
                order.removeAll { $0 == key }
                order.append(key)
            }
            return
        }
        if allowNetwork, let remoteURL, remoteURL != fallbackURL {
            fallbackURL = remoteURL
            if retrying {
                task?.cancel()
                task = nil
                retrying = false
            }
        }
        guard task == nil else { return }
        let network = allowNetwork
        task = Task { [weak self, music, download, retryDelay] in
            // One bounded retry handles a transient failure without a recurring timer.
            for attempt in 0...1 {
                guard !Task.isCancelled else { return }
                let data: Data?
                if network {
                    data = await music.fetchArtworkData(for: key)
                } else {
                    data = await music.fetchLocalArtworkData(for: key)
                }
                guard !Task.isCancelled else { return }
                var result = await Self.thumbnail(data)
                guard !Task.isCancelled else { return }
                let url = self?.fallbackURL
                if result == nil, network, let url {
                    result = await Self.thumbnail(await download(url))
                }
                guard !Task.isCancelled, self?.activeKey == key else { return }
                if let result {
                    self?.store(result, for: key)
                    break
                }
                if attempt == 0, self?.fallbackURL == url {
                    self?.retrying = true
                    do { try await Task.sleep(for: retryDelay) } catch { return }
                    self?.retrying = false
                }
            }
            guard !Task.isCancelled else { return }
            self?.task = nil
        }
    }

    /// Decode a display-sized first frame off the main actor instead of retaining full-size covers.
    nonisolated private static func thumbnail(_ data: Data?) async -> CGImage? {
        guard !Task.isCancelled, let data, !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 1, image.height > 1 else { return nil }
        return image
    }

    private func store(_ frame: CGImage, for key: String) {
        let derived = Self.makeBackdrop(from: frame)
        covers[key] = Cover(image: frame, backdrop: derived?.backdrop, palette: derived?.palette ?? .fallback)
        order.append(key)
        while order.count > Self.capacity { covers[order.removeFirst()] = nil }
    }

    func suspend() {
        task?.cancel()
        task = nil
        retrying = false
        activeKey = nil
        fallbackURL = nil
    }

    /// Keep at most the cover that can be reused when the last hidden panel reopens.
    func hidePlayer(keeping snapshot: NowPlaying?) {
        suspend()
        guard let key = snapshot?.trackKey, let current = covers[key] else {
            covers.removeAll()
            order.removeAll()
            return
        }
        guard covers.count > 1 else { return }
        covers = [key: current]
        order = [key]
    }

    func clear() {
        suspend()
        covers.removeAll()
        order.removeAll()
    }

    /// Sample the original colours, then soften the tiny bitmap once. This avoids
    /// magnifying pixel edges behind the cover or blurring a full window at draw time.
    private static func makeBackdrop(from image: CGImage) -> (backdrop: NSImage, palette: AccentPalette)? {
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
        guard let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let accent = palette(from: rep)
        if let bytes = rep.bitmapData {
            let count = rep.bytesPerRow * side
            var source = vImage_Buffer(data: bytes, height: vImagePixelCount(side),
                                       width: vImagePixelCount(side), rowBytes: rep.bytesPerRow)
            var target = source
            target.data = .allocate(byteCount: count, alignment: 16)
            defer { target.data.deallocate() }
            if vImageTentConvolve_ARGB8888(&source, &target, nil, 0, 0, 9, 9, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError {
                memcpy(bytes, target.data, count)
            }
        }
        let small = NSImage(size: NSSize(width: side, height: side))
        small.addRepresentation(rep)
        return (small, accent)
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
}
