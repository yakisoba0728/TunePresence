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

    /// Starts loading artwork for the snapshot if it is not cached yet.
    /// Tries Music.app's own artwork first and falls back to `remoteURL` (the catalog cover).
    func load(for snapshot: NowPlaying?, remoteURL: String? = nil) {
        guard let snapshot, snapshot.state != .stopped else { return }
        let key = snapshot.trackKey
        guard images[key] == nil else { return }

        if !localAttempted.contains(key) {
            localAttempted.insert(key)
            localTasks[key] = Task { [weak self] in
                let data = await self?.music.fetchArtworkData()
                guard let self else { return }
                self.localTasks[key] = nil
                if let data, let image = NSImage(data: data), Self.isUsable(image) {
                    self.logger.info("Artwork source: Music.app (\(data.count, privacy: .public) bytes) for \(key, privacy: .public)")
                    self.store(image, for: key)
                } else {
                    self.logger.info("Music.app artwork unavailable for \(key, privacy: .public); using catalog artwork")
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
                self.logger.info("Artwork source: catalog URL for \(key, privacy: .public)")
                self.store(image, for: key)
            } else {
                self.logger.error("Artwork download failed for \(key, privacy: .public)")
            }
        }
    }

    private static func downloadImage(from url: URL) async -> NSImage? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("TunePresence/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = NSImage(data: data), isUsable(image) else { return nil }
            return image
        } catch {
            return nil
        }
    }

    private static func isUsable(_ image: NSImage) -> Bool {
        image.isValid && image.size.width > 1 && image.size.height > 1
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
            localAttempted.remove(evicted)
            remoteAttempted.remove(evicted)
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
        localTasks.values.forEach { $0.cancel() }
        remoteTasks.values.forEach { $0.cancel() }
        localTasks.removeAll()
        remoteTasks.removeAll()
        localAttempted.removeAll()
        remoteAttempted.removeAll()
        images.removeAll()
        backdrops.removeAll()
        order.removeAll()
    }
}
