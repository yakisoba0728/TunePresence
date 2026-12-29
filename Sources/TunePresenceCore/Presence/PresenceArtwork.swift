import Foundation

/// Owns one current lookup and a bounded cache of resolved links and short-lived misses.
/// All bookkeeping lives on the main actor. Network and image work runs at utility priority.
@MainActor
final class PresenceArtwork {
    static let capacity = 64
    static let negativeTTL: TimeInterval = 180

    private struct Entry: Sendable {
        let artwork: ResolvedArtwork?
        let expiresAt: Date?
    }

    @MainActor
    private final class Request {
        let key: String
        let task: Task<Entry?, Never>
        var waiter: CheckedContinuation<ResolvedArtwork?, Never>?
        var deadline: Task<Void, Never>?

        init(key: String, task: Task<Entry?, Never>) {
            self.key = key
            self.task = task
        }

        func resume(_ result: ResolvedArtwork?) {
            deadline?.cancel()
            deadline = nil
            waiter?.resume(returning: result)
            waiter = nil
        }
    }

    private let catalog: any CatalogMatching
    private let music: any MusicControlling
    private let uploader: any ArtworkUploading
    private let imgbbUploader: (any ArtworkUploading)?
    private let animated: AnimatedArtworkResolver
    private let wait: Duration
    private var pending: Request?
    private var entries: [String: Entry] = [:]
    private var order: [String] = []

    init(
        catalog: any CatalogMatching, music: any MusicControlling, uploader: any ArtworkUploading,
        imgbbUploader: (any ArtworkUploading)?, animated: AnimatedArtworkResolver,
        wait: Duration = .milliseconds(1_100)
    ) {
        self.catalog = catalog
        self.music = music
        self.uploader = uploader
        self.imgbbUploader = imgbbUploader
        self.animated = animated
        self.wait = wait
    }

    func cancelPending() {
        pending?.task.cancel()
        pending?.resume(nil)
        pending = nil
    }

    func clear() {
        cancelPending()
        entries.removeAll()
        order.removeAll()
    }

    private func cached(_ key: String) -> Entry? {
        guard let entry = entries[key] else { return nil }
        if let deadline = entry.expiresAt, deadline <= Date() {
            entries[key] = nil
            order.removeAll { $0 == key }
            return nil
        }
        return entry
    }

    func cachedArtwork(for key: String) -> ResolvedArtwork? { cached(key)?.artwork }

    /// Wait briefly for a new lookup. If that deadline passes, the first activity can go out
    /// without a cover. The completion callback only fires for a late hit on the current request.
    func resolve(
        _ sample: NowPlaying, options: PresenceOptions,
        onLateHit: @escaping @MainActor () -> Void
    ) async -> ResolvedArtwork? {
        let key = sample.trackKey
        if pending?.key != key { cancelPending() }
        if let entry = cached(key) { return entry.artwork }
        guard pending == nil, options.useCatalogArtwork || options.uploadLocalArtwork else { return nil }

        let task = Task.detached(priority: .utility) { [catalog, music, uploader, imgbbUploader, animated] () -> Entry? in
            guard !Task.isCancelled else { return nil }
            let apiKey = options.imgbbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if options.useCatalogArtwork, var match = await catalog.match(for: sample) {
                if options.animatedArtwork, !apiKey.isEmpty, !Task.isCancelled,
                   let gif = await animated.gifURL(for: match, apiKey: apiKey) {
                    match.imageURL = gif.absoluteString
                }
                return Entry(artwork: match, expiresAt: nil)
            }

            guard options.uploadLocalArtwork, !Task.isCancelled else { return nil }
            let host: any ArtworkUploading
            switch options.artworkHost {
            case .litterbox: host = uploader
            case .imgbb:
                // Never redirect an upload to a host the user did not select.
                guard !apiKey.isEmpty else { return nil }
                host = imgbbUploader ?? ImgBBUploader(apiKey: apiKey)
            }
            guard let data = await music.fetchArtworkData(for: key), !data.isEmpty, !Task.isCancelled,
                  let uploaded = try? await host.upload(data, fileExtension: Self.imageFileExtension(for: data)) else { return nil }
            return Entry(artwork: ResolvedArtwork(imageURL: uploaded.url), expiresAt: uploaded.expiresAt)
        }
        let request = Request(key: key, task: task)
        pending = request
        return await withCheckedContinuation { continuation in
            request.waiter = continuation
            request.deadline = Task { [weak request, wait] in
                do { try await Task.sleep(for: wait) } catch { return }
                request?.resume(nil)
            }
            Task { [weak self] in
                let result = await task.value
                guard let self, self.pending === request else { return }
                self.pending = nil
                self.entries[key] = result ?? Entry(artwork: nil, expiresAt: Date().addingTimeInterval(Self.negativeTTL))
                self.order.append(key)
                if self.order.count > Self.capacity {
                    self.entries[self.order.removeFirst()] = nil
                }
                let late = request.waiter == nil
                request.resume(result?.artwork)
                if late, result != nil { onLateHit() }
            }
        }
    }

    nonisolated private static func imageFileExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if bytes.count >= 12, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], bytes[8..<12] == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        if bytes.starts(with: [0x42, 0x4D]) { return "bmp" }
        return "png"
    }
}
