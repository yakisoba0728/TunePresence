import Accelerate
import AppKit
import ImageIO
import Observation
import TunePresenceCore

/// Decoded covers for the player. Only a stable, playing Music.app track can
/// prepare its cover while hidden. Background catalog downloads are opt-in.
@MainActor
@Observable
final class ArtworkStore {
    private let music: MusicControlling
    private let download: @Sendable (String) async -> Data?
    private let preload: @Sendable (String) async -> Data?
    private let retryDelay: Duration
    private let preparationDelay: Duration
    private let localHeadStart: Duration

    struct Cover {
        // Keep the decoded pixels independent of the current screen scale.
        let image: CGImage
        let backdrop: NSImage?
        let palette: AccentPalette
    }

    private(set) var covers = [String: Cover]()
    @ObservationIgnored private var order = [String]()
    // One request owns all results for one track. A cancelled read may still return,
    // even after the user has switched back to the same song.
    @MainActor private final class Request {
        let key: String
        let isMusic: Bool
        var visible = false
        var fallbackURL: String?
        var attemptedURL: String?
        var preloaded = false
        var attempts = 0
        var start: Task<Void, Never>?
        var source: Task<Void, Never>?
        var sourceDeadline: ContinuousClock.Instant?
        var headStart: Task<Void, Never>?
        var fallback: Task<Void, Never>?
        var retry: Task<Void, Never>?

        init(_ item: NowPlaying) {
            key = item.trackKey
            isMusic = item.source == .appleMusic
        }

        func cancelForegroundWork() {
            headStart?.cancel()
            headStart = nil
            fallback?.cancel()
            fallback = nil
            retry?.cancel()
            retry = nil
            fallbackURL = nil
            attemptedURL = nil
            visible = false
        }
    }

    @ObservationIgnored private var request: Request?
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
        preparationDelay: Duration = .milliseconds(180),
        localHeadStart: Duration = .milliseconds(140),
        preload: @escaping @Sendable (String) async -> Data? = {
            await SafeImageDownloader.data(from: $0, maxBytes: 2 * 1024 * 1024, timeout: 4, appleArtworkOnly: true)
        },
        download: @escaping @Sendable (String) async -> Data? = {
            await SafeImageDownloader.data(from: $0, maxBytes: 8 * 1024 * 1024, timeout: 8)
        }
    ) {
        self.music = music
        self.allowNetwork = allowNetwork
        self.retryDelay = retryDelay
        self.preparationDelay = preparationDelay
        self.localHeadStart = localHeadStart
        self.download = download
        self.preload = preload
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

    /// Called on a confirmed track or state change, never on progress ticks.
    /// Coalesce rapid skips before requesting local bytes.
    func prepareWhileHidden(for item: NowPlaying?) {
        hidePlayer(keeping: item)
        guard let item, item.source == .appleMusic, item.state == .playing,
              covers[item.trackKey] == nil, request == nil else { return }
        let pending = Request(item)
        request = pending
        pending.start = Task { [weak self, weak pending, preparationDelay] in
            do { try await Task.sleep(for: preparationDelay, tolerance: .milliseconds(20)) } catch { return }
            guard let self, let pending, self.request === pending, !Task.isCancelled else { return }
            self.readSource(pending)
        }
    }

    /// The URL must come from the catalog result for this exact song. Do not
    /// search again, contact an upload host, or retry while the window is hidden.
    func setPreloadURL(_ url: String?, for item: NowPlaying?) {
        guard let pending = request, pending.isMusic, pending.key == item?.trackKey,
              !pending.visible else { return }
        guard allowNetwork, item?.state == .playing, let url,
              SafeImageDownloader.isAppleArtwork(URL(string: url)) else {
            pending.cancelForegroundWork()
            return
        }
        pending.fallbackURL = url
        if pending.attempts > 0 { advance(pending) }
    }

    /// The visible player adopts a pending local read or skips its settling delay.
    func load(for snapshot: NowPlaying?, remoteURL: String? = nil) {
        guard let snapshot, snapshot.state != .stopped else { suspend(); return }
        let key = snapshot.trackKey
        if request?.key != key { suspend() }
        if covers[key] != nil {
            if order.last != key {
                order.removeAll { $0 == key }
                order.append(key)
            }
            return
        }

        let pending = request ?? Request(snapshot)
        request = pending
        let opening = !pending.visible
        pending.visible = true
        if allowNetwork, let remoteURL, remoteURL != pending.fallbackURL {
            pending.fallbackURL = remoteURL
            pending.retry?.cancel()
            pending.retry = nil
        }
        if opening, pending.source == nil, pending.fallback == nil {
            // A hidden miss must not delay the next foreground attempt.
            pending.attemptedURL = nil
            if pending.fallbackURL == nil { pending.attempts = 0 }
        }
        if pending.attempts == 0 {
            pending.start?.cancel()
            readSource(pending)
        } else {
            advance(pending)
        }
    }

    private func readSource(_ pending: Request) {
        pending.start = nil
        pending.attempts += 1
        pending.sourceDeadline = .now + localHeadStart
        let key = pending.key
        let localOnly = pending.isMusic || !allowNetwork
        pending.source = Task(priority: pending.visible ? .userInitiated : .utility) { [weak self, weak pending, music] in
            guard !Task.isCancelled else { return }
            let data = localOnly
                ? await music.fetchLocalArtworkData(for: key)
                : await music.fetchArtworkData(for: key)
            let image = await Self.thumbnail(data)
            guard !Task.isCancelled, let self, let pending, self.request === pending else { return }
            pending.source = nil
            pending.headStart?.cancel()
            pending.headStart = nil
            self.finish(image, for: pending)
        }
        advance(pending)
    }

    /// A local Music.app script can be slow. Give it a short head start, then let an
    /// already resolved catalog URL provide the cover without waiting on AppleScript.
    private func advance(_ pending: Request) {
        let background = !pending.visible
        if background, pending.source != nil || pending.preloaded { return }
        if allowNetwork, let url = pending.fallbackURL, pending.attemptedURL != url,
           pending.fallback == nil, pending.source == nil || pending.isMusic {
            // Count from the start of the local read, even when the URL arrives
            // late. A definite miss should start the download immediately.
            if pending.source != nil, let deadline = pending.sourceDeadline, .now < deadline {
                guard pending.headStart == nil else { return }
                pending.headStart = Task { [weak self, weak pending] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard !Task.isCancelled, let self, let pending, self.request === pending else { return }
                    pending.headStart = nil
                    self.advance(pending)
                }
                return
            }
            pending.attemptedURL = url
            if background { pending.preloaded = true }
            let fetch = background ? preload : download
            pending.fallback = Task { [weak self, weak pending] in
                guard !Task.isCancelled else { return }
                let image = await Self.thumbnail(await fetch(url))
                guard !Task.isCancelled, let self, let pending, self.request === pending else { return }
                pending.fallback = nil
                // The player may have opened during a constrained background
                // transfer. Give it the normal foreground limits on a miss.
                if background && pending.visible && image == nil { pending.attemptedURL = nil }
                self.finish(image, for: pending)
            }
            return
        }
        // Retry a miss only once. A late catalog URL can bypass the wait without
        // re-running a source read that already failed.
        guard !background, pending.source == nil, pending.fallback == nil, pending.retry == nil,
              pending.attempts == 1 else { return }
        pending.retry = Task { [weak self, weak pending, retryDelay] in
            do { try await Task.sleep(for: retryDelay) } catch { return }
            guard !Task.isCancelled, let self, let pending, self.request === pending else { return }
            pending.retry = nil
            pending.attemptedURL = nil
            self.readSource(pending)
        }
    }

    private func finish(_ image: CGImage?, for pending: Request) {
        if let image {
            suspend()
            store(image, for: pending.key)
        } else {
            advance(pending)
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

    private func suspend() {
        request?.start?.cancel()
        request?.source?.cancel()
        request?.cancelForegroundWork()
        request = nil
    }

    /// Keep at most one decoded image or one in-flight Music.app read. A quick
    /// close/reopen must not restart an expensive local artwork query.
    func hidePlayer(keeping snapshot: NowPlaying?) {
        if let request, request.isMusic, request.key == snapshot?.trackKey,
           snapshot?.state == .playing, request.source != nil || request.start != nil {
            request.cancelForegroundWork()
        } else {
            suspend()
        }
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
