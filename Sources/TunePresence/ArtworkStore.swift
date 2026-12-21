import AppKit
import Observation
import TunePresenceCore

/// Loads and caches the real album artwork from Music.app for display in the UI.
@MainActor
@Observable
final class ArtworkStore {
    private let music: MusicControlling
    private(set) var images: [String: NSImage] = [:]
    /// Tiny downscaled copies of the artwork used as smooth ambient backdrops.
    private(set) var backdrops: [String: NSImage] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var order: [String] = []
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

    /// Starts loading artwork for the snapshot if it is not cached yet.
    func load(for snapshot: NowPlaying?) {
        guard let snapshot, snapshot.state != .stopped else { return }
        let key = snapshot.trackKey
        guard images[key] == nil, tasks[key] == nil else { return }
        tasks[key] = Task { [weak self] in
            let data = await self?.music.fetchArtworkData()
            guard let self else { return }
            self.tasks[key] = nil
            guard let data, let image = NSImage(data: data) else { return }
            self.store(image, for: key)
        }
    }

    private func store(_ image: NSImage, for key: String) {
        images[key] = image
        backdrops[key] = Self.makeBackdrop(from: image)
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxCachedImages {
            let evicted = order.removeFirst()
            images[evicted] = nil
            backdrops[evicted] = nil
        }
    }

    /// Downscales the artwork to a 20x20 bitmap; upscaled again it becomes a smooth color wash.
    private static func makeBackdrop(from image: NSImage) -> NSImage? {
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
        return small
    }

    func clear() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        images.removeAll()
        backdrops.removeAll()
        order.removeAll()
    }
}
