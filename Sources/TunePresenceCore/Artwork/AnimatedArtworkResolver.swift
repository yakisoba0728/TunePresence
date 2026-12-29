import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// Turns an album's animated cover (Apple Music's ambient video) into a looping GIF and hosts it on
/// ImgBB so Discord can show it as the large image.
///
/// Opt-in: only used when the user enables animated artwork and has provided an ImgBB API key.
/// Everything is native — the HLS stream is decoded with AVFoundation and the GIF is assembled with
/// ImageIO, so no external tools are required. Any failure simply returns `nil` and the caller keeps
/// the static artwork.
public actor AnimatedArtworkResolver {
    public struct Options: Sendable {
        public var fps: Double = 10
        public var maxDuration: Double = 2.6
        public var maxPixelSize: CGFloat = 300

        public init(fps: Double = 10, maxDuration: Double = 2.6, maxPixelSize: CGFloat = 300) {
            self.fps = fps
            self.maxDuration = maxDuration
            self.maxPixelSize = maxPixelSize
        }
    }

    private let session: URLSession
    private let options: Options
    private let uploaderFactory: @Sendable (String) -> any ArtworkUploading
    private let logger = Logger(subsystem: "dev.tunepresence.app", category: "animated-artwork")
    private var cache: [String: URL] = [:]
    private var cacheOrder: [String] = []
    private static let cacheLimit = 128
    private var inFlight: [String: Task<URL?, Never>] = [:]

    public init(
        session: URLSession = .shared,
        options: Options = Options(),
        uploaderFactory: @escaping @Sendable (String) -> any ArtworkUploading = { ImgBBUploader(apiKey: $0) }
    ) {
        self.session = session
        self.options = options
        self.uploaderFactory = uploaderFactory
    }

    /// Returns a hosted GIF URL for the album's animated artwork, or `nil` when the album has none
    /// or anything along the way fails.
    public func gifURL(for artwork: ResolvedArtwork, apiKey: String) async -> URL? {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Task.isCancelled, !key.isEmpty, let page = Self.albumPageURL(from: artwork.collectionViewURL) else { return nil }
        let cacheKey = page.absoluteString
        if let cached = cache[cacheKey] { return cached }
        if let running = inFlight[cacheKey], !running.isCancelled {
            let result = await running.value
            return Task.isCancelled ? nil : result
        }

        let session = self.session
        let options = self.options
        let uploaderFactory = self.uploaderFactory
        let task = Task<URL?, Never> {
            guard !Task.isCancelled, let html = await Self.fetchHTML(page, session: session) else { return nil }
            guard !Task.isCancelled, let m3u8 = Self.extractAmbientVideoURL(from: html) else { return nil }
            guard let gif = await Self.makeGIF(from: m3u8, options: options) else { return nil }
            guard !Task.isCancelled else { return nil }
            do {
                let uploaded = try await uploaderFactory(key).upload(gif, fileExtension: "gif")
                return URL(string: uploaded.url)
            } catch {
                return nil
            }
        }
        inFlight[cacheKey] = task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard inFlight[cacheKey] == task else { return nil }
        inFlight[cacheKey] = nil
        guard !Task.isCancelled, !task.isCancelled else { return nil }
        if let result {
            cache[cacheKey] = result
            cacheOrder.append(cacheKey)
            if cacheOrder.count > Self.cacheLimit {
                cache[cacheOrder.removeFirst()] = nil
            }
            logger.info("Animated artwork ready")
        } else {
            logger.info("No animated artwork available for this album")
        }
        return result
    }

    public func clearCache() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        cache.removeAll()
        cacheOrder.removeAll()
    }

    // MARK: Pure helpers (unit-testable)

    /// The album's web page URL without any track-specific query (`?i=`) or fragment.
    public static func albumPageURL(from collectionViewURL: String?) -> URL? {
        guard let raw = SafeURL.validate(collectionViewURL), var components = URLComponents(string: raw) else { return nil }
        components.query = nil
        components.fragment = nil
        guard let url = components.url, let host = url.host?.lowercased(),
              host == "music.apple.com" || host.hasSuffix(".music.apple.com") else { return nil }
        return url
    }

    /// Extracts the HLS URL from `<amp-ambient-video … src="https://…m3u8…">` in an Apple Music album page.
    public static func extractAmbientVideoURL(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: "<amp-ambient-video\\b[^>]*?\\bsrc\\s*=\\s*[\"']([^\"']+)[\"']",
            options: [.caseInsensitive]
        ) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        let raw = ns.substring(with: match.range(at: 1))
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SafeURL.validate(raw)
    }

    /// Frame timestamps (in seconds) for a clip of `duration`, capped at `maxDuration`.
    public static func frameTimes(duration: Double, fps: Double = 10, maxDuration: Double = 2.6) -> [Double] {
        guard duration.isFinite, duration > 0, fps.isFinite, fps > 0, maxDuration.isFinite, maxDuration > 0 else { return [] }
        let total = min(duration, maxDuration)
        let count = max(1, Int(min(total * fps, 120)))
        return (0..<count).map { Double($0) / fps }
    }

    // MARK: Networking & GIF assembly

    static func fetchHTML(_ url: URL, session: URLSession) async -> String? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        do {
            let (data, http) = try await HTTPBodyLimit.data(for: request, session: session, maxBytes: 4 * 1024 * 1024)
            guard (200..<300).contains(http.statusCode) else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    /// Decodes the first few seconds of an HLS stream with AVFoundation and encodes them as a GIF.
    static func makeGIF(from m3u8: String, options: Options = Options()) async -> Data? {
        guard !Task.isCancelled, options.maxPixelSize.isFinite, options.maxPixelSize > 0,
              SafeURL.validate(m3u8) != nil, let url = URL(string: m3u8) else { return nil }
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration).seconds
            let times = frameTimes(duration: duration, fps: options.fps, maxDuration: options.maxDuration)
            guard !times.isEmpty else { return nil }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let side = min(options.maxPixelSize, 512)
            generator.maximumSize = CGSize(width: side, height: side)
            // Nearest available frame: exact seeking is unreliable (and slow) over HLS.
            generator.requestedTimeToleranceBefore = .positiveInfinity
            generator.requestedTimeToleranceAfter = .positiveInfinity

            guard let output = CFDataCreateMutable(nil, 0),
                  let destination = CGImageDestinationCreateWithData(
                      output,
                      UTType.gif.identifier as CFString,
                      times.count,
                      nil
                  ) else { return nil }
            CGImageDestinationSetProperties(
                destination,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
            )
            let delay = 1.0 / options.fps
            var added = 0
            for seconds in times {
                guard !Task.isCancelled else { return nil }
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                if let (image, _) = try? await generator.image(at: time) {
                    let frameProperties: [CFString: Any] = [
                        kCGImagePropertyGIFDelayTime: delay,
                        kCGImagePropertyGIFUnclampedDelayTime: delay,
                    ]
                    CGImageDestinationAddImage(
                        destination,
                        image,
                        [kCGImagePropertyGIFDictionary: frameProperties] as CFDictionary
                    )
                    added += 1
                }
            }
            guard !Task.isCancelled, added >= 2, CGImageDestinationFinalize(destination) else { return nil }
            var data = output as Data
            // ImageIO labels looping GIFs as GIF87a even though it writes the NETSCAPE2.0 loop
            // extension; bump the version tag to GIF89a so every decoder treats it as animated.
            if data.count > 6, data.prefix(6) == Data("GIF87a".utf8) {
                data.replaceSubrange(4..<5, with: Data("9".utf8))
            }
            return data
        } catch {
            return nil
        }
    }
}
