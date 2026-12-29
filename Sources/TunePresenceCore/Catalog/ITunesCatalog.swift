import Foundation

/// Resolves a playing track to Apple Music catalog artwork and links through the public
/// iTunes Search API.
///
/// Matching is deliberately strict: a result is only accepted when its album, track title and
/// (when both sides report it) duration line up, so tribute albums, covers and karaoke tracks
/// that reuse the original titles are not mistaken for the real release.
///
/// Lookups are cached in memory and in `catalog-cache.json` (hits for 7 days, misses for 1 hour).
public actor ITunesCatalog {
    // MARK: Configuration

    public static let defaultStorefronts: [String] = ["US", "JP", "KR"]
    /// How long a successful lookup is served from the cache.
    public static let positiveCacheTTL: TimeInterval = 7 * 24 * 60 * 60
    /// How long a miss is cached before the catalog is queried again.
    public static let negativeCacheTTL: TimeInterval = 60 * 60

    static let searchEndpoint = "https://itunes.apple.com/search"
    static let requestTimeout: TimeInterval = 4
    static let resourceTimeout: TimeInterval = 6
    static let maxAttempts = 3
    static let retryBackoffNanoseconds: UInt64 = 200_000_000
    static let maxLinkLength = 256
    static let maxImageLength = 512
    /// Keep serialization and memory use bounded even on long-running machines.
    static let maxCacheEntries = 512
    static let cacheFileName = "catalog-cache.json"

    // MARK: State

    private var storefronts: [String]
    private let cacheFileURL: URL
    private let session: URLSession

    private var cache: [String: CacheEntry] = [:]
    private var didLoadCache = false
    private var inFlight: [String: InFlightLookup] = [:]

    // MARK: Init

    /// - Parameters:
    ///   - storefronts: ISO country codes of the iTunes storefronts to search, in priority order.
    ///   - cacheDirectory: Directory that holds `catalog-cache.json`. Defaults to
    ///     `~/Library/Application Support/TunePresence`.
    ///   - session: Session used for search requests. When `nil`, an ephemeral session with short
    ///     timeouts (4s request / 6s resource) and `waitsForConnectivity = false` is created.
    public init(
        storefronts: [String] = ["US", "JP", "KR"],
        cacheDirectory: URL? = nil,
        session: URLSession? = nil
    ) {
        self.storefronts = Self.effectiveStorefronts(storefronts)
        self.cacheFileURL = Self.cacheFileURL(directory: cacheDirectory)
        self.session = session ?? Self.makeDefaultSession()
    }

    // MARK: Public API

    /// Looks up artwork and links for `nowPlaying`. Returns `nil` when no confident match exists
    /// or the catalog cannot be reached. Never throws.
    public func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork? {
        if Task.isCancelled { return nil }
        loadCacheIfNeeded()

        let storefronts = self.storefronts
        let key = "\(storefronts.joined(separator: ","))|\(Self.cacheKey(for: nowPlaying))"
        if let entry = cache[key] {
            if entry.expiresAt > Date() {
                return entry.artwork
            }
            cache.removeValue(forKey: key)
        }

        let lookupKey = key
        if let existing = inFlight[lookupKey] {
            // Someone already asked for this track with the same storefronts; share the result.
            existing.waiters += 1
            let token = existing.token
            let outcome = await withTaskCancellationHandler {
                await existing.task.value
            } onCancel: {
                Task { await self.cancelWaiter(lookupKey: lookupKey, token: token) }
            }
            releaseWaiter(lookupKey: lookupKey, token: token)
            return Self.artwork(from: outcome)
        }

        let token = UUID()
        let session = self.session
        let task = Task {
            await self.performLookup(for: nowPlaying, cacheKey: key, storefronts: storefronts, session: session)
        }
        inFlight[lookupKey] = InFlightLookup(token: token, task: task)

        // If the caller is cancelled while waiting, the shared lookup is only cancelled when no
        // other caller is waiting for it. A cancelled lookup is never cached.
        let outcome = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.cancelWaiter(lookupKey: lookupKey, token: token) }
        }
        releaseWaiter(lookupKey: lookupKey, token: token)
        return Self.artwork(from: outcome)
    }

    /// Decrements the waiter count for an in-flight lookup and cancels it when nobody is left.
    private func cancelWaiter(lookupKey: String, token: UUID) {
        guard let entry = inFlight[lookupKey], entry.token == token else { return }
        entry.waiters -= 1
        if entry.waiters <= 0 {
            entry.task.cancel()
            inFlight[lookupKey] = nil
        }
    }

    /// Drops a finished waiter and forgets the lookup once nobody is waiting anymore.
    private func releaseWaiter(lookupKey: String, token: UUID) {
        guard let entry = inFlight[lookupKey], entry.token == token else { return }
        entry.waiters -= 1
        if entry.waiters <= 0 {
            inFlight[lookupKey] = nil
        }
    }

    /// Empties the in-memory cache, deletes the cache file and cancels in-flight lookups.
    public func clearCache() {
        cache.removeAll()
        didLoadCache = true
        for lookup in inFlight.values {
            lookup.task.cancel()
        }
        inFlight.removeAll()
        try? FileManager.default.removeItem(at: cacheFileURL)
    }

    /// Each storefront list has its own hits and misses, including after a restart.
    public func updateStorefronts(_ storefronts: [String]) {
        self.storefronts = Self.effectiveStorefronts(storefronts)
    }

    // MARK: Lookup orchestration

    private enum LookupOutcome: Sendable {
        case hit(ResolvedArtwork)
        case miss
        case cancelled
    }

    private final class InFlightLookup {
        let token: UUID
        let task: Task<LookupOutcome, Never>
        var waiters: Int

        init(token: UUID, task: Task<LookupOutcome, Never>) {
            self.token = token
            self.task = task
            self.waiters = 1
        }
    }

    private static func artwork(from outcome: LookupOutcome) -> ResolvedArtwork? {
        if case .hit(let artwork) = outcome { return artwork }
        return nil
    }

    private func performLookup(
        for nowPlaying: NowPlaying,
        cacheKey: String,
        storefronts: [String],
        session: URLSession
    ) async -> LookupOutcome {
        let outcome = await Self.resolve(nowPlaying: nowPlaying, storefronts: storefronts, session: session)
        if Task.isCancelled { return .cancelled }

        let now = Date()
        switch outcome {
        case .found(let artwork):
            cache[cacheKey] = CacheEntry(artwork: artwork, expiresAt: now.addingTimeInterval(Self.positiveCacheTTL))
            saveCache()
            return .hit(artwork)
        case .notFound:
            // A real miss is cached briefly so the catalog is not hammered for unmatched tracks.
            cache[cacheKey] = CacheEntry(artwork: nil, expiresAt: now.addingTimeInterval(Self.negativeCacheTTL))
            saveCache()
            return .miss
        case .aborted:
            // Transient failure (network down, API errors): report a miss to this caller but do
            // not cache it, so the next lookup tries again.
            return .miss
        }
    }

    // MARK: Cache persistence

    struct CacheEntry: Codable, Sendable, Equatable {
        /// `nil` records a miss, so fruitless lookups are not repeated immediately.
        var artwork: ResolvedArtwork?
        var expiresAt: Date
    }

    /// Source-prefixed track key: the persistent/track ID when available, otherwise the
    /// normalized `title|artist|album`. Long keys (for example extension-supplied IDs) are
    /// shortened with a stable hash so cache entries stay bounded.
    static func cacheKey(for nowPlaying: NowPlaying) -> String {
        let prefix = nowPlaying.source.rawValue
        let trackID = nowPlaying.trackID.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        if !trackID.isEmpty {
            raw = "\(prefix):\(trackID)"
        } else {
            raw = "\(prefix):" + [nowPlaying.title, nowPlaying.artist, nowPlaying.album]
                .map(normalize)
                .joined(separator: "|")
        }
        guard raw.count > 200 else { return raw }
        return String(raw.prefix(180)) + "#" + stableHashHex(raw)
    }

    /// Deterministic FNV-1a 64-bit hash rendered as hex (stable across launches, unlike `hashValue`).
    static func stableHashHex(_ value: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    static func cacheFileURL(directory: URL?) -> URL {
        if let directory {
            return directory.appendingPathComponent(cacheFileName, isDirectory: false)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("TunePresence", isDirectory: true)
            .appendingPathComponent(cacheFileName, isDirectory: false)
    }

    private func loadCacheIfNeeded() {
        guard !didLoadCache else { return }
        didLoadCache = true
        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else {
            return
        }
        cache = Self.pruned(decoded)
    }

    static func pruned(_ entries: [String: CacheEntry], now: Date = Date()) -> [String: CacheEntry] {
        let valid = entries.filter { $0.value.expiresAt > now }
        guard valid.count > maxCacheEntries else { return valid }
        // Hits outlast misses. Reclaim a batch so the next additions need no sort.
        let keep = valid.sorted { $0.value.expiresAt > $1.value.expiresAt }.prefix(maxCacheEntries * 7 / 8)
        return Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }

    private func saveCache() {
        cache = Self.pruned(cache)
        do {
            let directory = cacheFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            // The cache contains listening history: keep it private to the current user.
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let data = try JSONEncoder().encode(cache)
            try data.write(to: cacheFileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheFileURL.path)
        } catch {
            // The cache is only an optimization; persistence failures must never fail a lookup.
        }
    }

    // MARK: Storefronts

    static func sanitizedStorefronts(_ storefronts: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in storefronts {
            let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !code.isEmpty, seen.insert(code).inserted else { continue }
            result.append(code)
        }
        return result
    }

    /// Sanitized storefronts, falling back to the defaults when nothing usable was provided.
    static func effectiveStorefronts(_ storefronts: [String]) -> [String] {
        let sanitized = sanitizedStorefronts(storefronts)
        return sanitized.isEmpty ? defaultStorefronts : sanitized
    }

    // MARK: Models

    /// Search strategies, tried in order from strictest to loosest.
    public enum SearchMode: String, CaseIterable, Sendable {
        case artistAlbum = "artist-album"
        case artistTrack = "artist-track"
        case trackOnly = "track-only"
    }

    /// A single song result from the iTunes Search API. Every field is optional because the API
    /// omits fields for some items and returns `null` for others.
    struct ITunesSearchResult: Codable, Sendable, Equatable {
        var trackName: String?
        var trackTimeMillis: Double?
        var artistName: String?
        var collectionId: Int64?
        var collectionName: String?
        var artworkUrl100: String?
        var artistViewUrl: String?
        var collectionViewUrl: String?
        var trackViewUrl: String?

        init(
            trackName: String? = nil,
            trackTimeMillis: Double? = nil,
            artistName: String? = nil,
            collectionId: Int64? = nil,
            collectionName: String? = nil,
            artworkUrl100: String? = nil,
            artistViewUrl: String? = nil,
            collectionViewUrl: String? = nil,
            trackViewUrl: String? = nil
        ) {
            self.trackName = trackName
            self.trackTimeMillis = trackTimeMillis
            self.artistName = artistName
            self.collectionId = collectionId
            self.collectionName = collectionName
            self.artworkUrl100 = artworkUrl100
            self.artistViewUrl = artistViewUrl
            self.collectionViewUrl = collectionViewUrl
            self.trackViewUrl = trackViewUrl
        }

        private enum CodingKeys: String, CodingKey {
            case trackName, trackTimeMillis, artistName, collectionId, collectionName
            case artworkUrl100, artistViewUrl, collectionViewUrl, trackViewUrl
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // Every field is decoded independently so one unexpected type or missing key in the
            // response cannot invalidate the whole payload.
            trackName = try? container.decodeIfPresent(String.self, forKey: .trackName)
            trackTimeMillis = try? container.decodeIfPresent(Double.self, forKey: .trackTimeMillis)
            artistName = try? container.decodeIfPresent(String.self, forKey: .artistName)
            collectionId = try? container.decodeIfPresent(Int64.self, forKey: .collectionId)
            collectionName = try? container.decodeIfPresent(String.self, forKey: .collectionName)
            artworkUrl100 = try? container.decodeIfPresent(String.self, forKey: .artworkUrl100)
            artistViewUrl = try? container.decodeIfPresent(String.self, forKey: .artistViewUrl)
            collectionViewUrl = try? container.decodeIfPresent(String.self, forKey: .collectionViewUrl)
            trackViewUrl = try? container.decodeIfPresent(String.self, forKey: .trackViewUrl)
        }
    }

    struct ITunesSearchResponse: Codable, Sendable, Equatable {
        var resultCount: Int?
        var results: [ITunesSearchResult]?

        init(resultCount: Int? = nil, results: [ITunesSearchResult]? = nil) {
            self.resultCount = resultCount
            self.results = results
        }

        private enum CodingKeys: String, CodingKey {
            case resultCount, results
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            resultCount = try? container.decodeIfPresent(Int.self, forKey: .resultCount)
            results = try? container.decodeIfPresent([ITunesSearchResult].self, forKey: .results)
        }
    }

    // MARK: Normalization

    /// NFKC-normalizes, trims, collapses whitespace runs to a single space and lowercases `value`.
    static func normalize(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    /// Normalizes an album name and strips a trailing ` - EP` / ` - Single` edition suffix.
    static func stripEditionSuffix(_ name: String) -> String {
        var normalized = normalize(name)
        for suffix in [" - ep", " - single"] where normalized.hasSuffix(suffix) {
            normalized = String(normalized.dropLast(suffix.count))
                .trimmingCharacters(in: .whitespaces)
            break
        }
        return normalized
    }

    /// Removes a trailing parenthesized suffix such as `(Deluxe Edition)`, e.g.
    /// `"Album (Deluxe Edition)"` → `"Album"`. Returns `nil` when there is no such suffix or when
    /// nothing would remain.
    static func strippingTrailingParenthetical(_ album: String) -> String? {
        let trimmed = album.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"), let opening = trimmed.firstIndex(of: "(") else { return nil }
        let stripped = String(trimmed[..<opening]).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    /// The artist used to build search terms and filter album hits: album artist when present,
    /// otherwise the track artist.
    static func searchArtist(for nowPlaying: NowPlaying) -> String {
        let albumArtist = nowPlaying.albumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !albumArtist.isEmpty { return albumArtist }
        return nowPlaying.artist.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Search term for a mode: `"<artist> <album>"`, `"<title> <artist>"` or `"<title>"`.
    static func searchTerm(for nowPlaying: NowPlaying, mode: SearchMode) -> String {
        let artist = searchArtist(for: nowPlaying)
        let title = nowPlaying.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = nowPlaying.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        switch mode {
        case .artistAlbum:
            raw = [artist, album].filter { !$0.isEmpty }.joined(separator: " ")
        case .artistTrack:
            raw = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        case .trackOnly:
            raw = title
        }
        return raw.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Matching predicates

    /// Both durations are in seconds. A missing or non-positive value on either side counts as
    /// "unknown" and matches; otherwise the two must be within 5 seconds of each other.
    static func durationMatches(_ duration: TimeInterval, _ trackTimeMillis: Double?) -> Bool {
        guard duration > 0, let milliseconds = trackTimeMillis, milliseconds > 0 else { return true }
        return abs(milliseconds / 1000 - duration) <= 5
    }

    static func trackMatches(nowPlaying: NowPlaying, result: ITunesSearchResult) -> Bool {
        let title = normalize(nowPlaying.title)
        guard !title.isEmpty, normalize(result.trackName ?? "") == title else { return false }
        return durationMatches(nowPlaying.duration, result.trackTimeMillis)
    }

    static func albumMatches(nowPlaying: NowPlaying, result: ITunesSearchResult) -> Bool {
        let album = stripEditionSuffix(nowPlaying.album)
        // Without album metadata on the playing track there is nothing to compare against; the
        // title (and, in `artist-track` mode, the search term) still has to match.
        guard !album.isEmpty else { return true }
        return album == stripEditionSuffix(result.collectionName ?? "")
    }

    static func artistMatches(nowPlaying: NowPlaying, result: ITunesSearchResult) -> Bool {
        let artist = normalize(searchArtist(for: nowPlaying))
        guard !artist.isEmpty else { return true }
        return normalize(result.artistName ?? "").contains(artist)
    }

    /// `artist-album` mode: keep hits whose album matches and whose artist contains the search
    /// artist. All hits must belong to one collection, otherwise the release is ambiguous.
    /// An exact track hit wins; otherwise the first hit is returned as an album-level match.
    static func matchAlbum(
        nowPlaying: NowPlaying,
        results: [ITunesSearchResult]
    ) -> (result: ITunesSearchResult, isAlbumLevel: Bool)? {
        guard !stripEditionSuffix(nowPlaying.album).isEmpty else { return nil }
        let hits = results.filter {
            albumMatches(nowPlaying: nowPlaying, result: $0) && artistMatches(nowPlaying: nowPlaying, result: $0)
        }
        guard let first = hits.first else { return nil }
        if hits.count > 1 {
            guard let collectionId = first.collectionId,
                  hits.allSatisfy({ $0.collectionId == collectionId }) else {
                return nil
            }
        }
        if let exact = hits.first(where: { trackMatches(nowPlaying: nowPlaying, result: $0) }) {
            return (exact, false)
        }
        return (first, true)
    }

    /// Pure matching entry point: applies `mode` to the already-decoded search `results` and
    /// returns the resolved artwork, or `nil` when nothing qualifies.
    static func match(nowPlaying: NowPlaying, results: [ITunesSearchResult], mode: SearchMode) -> ResolvedArtwork? {
        switch mode {
        case .artistAlbum:
            guard let hit = matchAlbum(nowPlaying: nowPlaying, results: results) else { return nil }
            return artwork(from: hit.result, albumLevel: hit.isAlbumLevel)
        case .artistTrack, .trackOnly:
            guard let hit = results.first(where: {
                albumMatches(nowPlaying: nowPlaying, result: $0) && trackMatches(nowPlaying: nowPlaying, result: $0)
            }) else {
                return nil
            }
            return artwork(from: hit, albumLevel: false)
        }
    }

    // MARK: URL handling

    /// Accepts only absolute `https` URLs with a host and at most `maxLength` characters.
    static func validHTTPSURL(_ value: String?, maxLength: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength,
              let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Upgrades Apple's 100×100 artwork thumbnail to 600×600 and validates the result as an
    /// `https` URL of at most 512 characters. Returns `nil` when there is no usable artwork URL.
    static func upgradeArtworkURL(_ urlString: String?) -> String? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        var upgraded = raw
        if let range = upgraded.range(of: "100x100bb") {
            upgraded.replaceSubrange(range, with: "600x600bb")
        } else if let range = upgraded.range(of: "100x100") {
            upgraded.replaceSubrange(range, with: "600x600")
        }
        return validHTTPSURL(upgraded, maxLength: maxImageLength)
    }

    /// Removes the `i` query item (the track id inside an album URL) so the link opens the album.
    static func strippingTrackItem(from urlString: String?) -> String? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              var components = URLComponents(string: raw) else {
            return nil
        }
        guard let items = components.queryItems, items.contains(where: { $0.name == "i" }) else {
            return raw
        }
        let remaining = items.filter { $0.name != "i" }
        components.queryItems = remaining.isEmpty ? nil : remaining
        return components.string
    }

    /// Builds the resolved artwork for an accepted search result.
    static func artwork(from result: ITunesSearchResult, albumLevel: Bool) -> ResolvedArtwork? {
        guard let imageURL = upgradeArtworkURL(result.artworkUrl100) else { return nil }
        let artistViewURL = validHTTPSURL(result.artistViewUrl, maxLength: maxLinkLength)

        let trackViewURL: String?
        let collectionViewURL: String?
        if albumLevel {
            // The accepted hit may be a different song from the same album. Its links carry
            // `?i=<track>` and would open that song, so drop the track id to open the album.
            let candidates = [result.collectionViewUrl, result.trackViewUrl].compactMap { strippingTrackItem(from: $0) }
            let albumURL = candidates.compactMap { validHTTPSURL($0, maxLength: maxLinkLength) }.first
            trackViewURL = albumURL
            collectionViewURL = albumURL
        } else {
            let collection = validHTTPSURL(result.collectionViewUrl, maxLength: maxLinkLength)
            let track = validHTTPSURL(result.trackViewUrl, maxLength: maxLinkLength)
            trackViewURL = track ?? collection
            collectionViewURL = collection
        }

        return ResolvedArtwork(
            imageURL: imageURL,
            trackViewURL: trackViewURL,
            artistViewURL: artistViewURL,
            collectionViewURL: collectionViewURL
        )
    }

    // MARK: Networking

    enum FetchOutcome: Sendable {
        case success([ITunesSearchResult])
        case httpFailure
        case unreachable
        case cancelled
    }

    enum ResolutionOutcome: Sendable {
        case found(ResolvedArtwork)
        case notFound
        /// The network is unavailable or the API rejected every storefront; fallbacks are pointless.
        case aborted
    }

    static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    static func searchURL(term: String, country: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/search"
        components.queryItems = [
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: country),
        ]
        // `URLComponents` leaves "+" unescaped in query values, but search backends commonly
        // decode it as a space. Encode it explicitly so titles such as "1+1" survive intact.
        if let query = components.percentEncodedQuery {
            components.percentEncodedQuery = query.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }

    /// Fetches the raw search results for one term/storefront. Non-2xx responses, unreadable
    /// bodies and transport errors are retried up to `maxAttempts` times with a 200 ms backoff.
    static func fetchResults(term: String, country: String, session: URLSession) async -> FetchOutcome {
        guard let url = searchURL(term: term, country: country) else { return .httpFailure }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let decoder = JSONDecoder()
        var lastFailure = FetchOutcome.httpFailure

        for attempt in 1...maxAttempts {
            if Task.isCancelled { return .cancelled }
            do {
                let (data, http) = try await HTTPBodyLimit.data(
                    for: request,
                    session: session,
                    maxBytes: HTTPBodyLimit.catalogJSONBytes
                )
                if !(200...299).contains(http.statusCode) {
                    lastFailure = .httpFailure
                } else if let decoded = try? decoder.decode(ITunesSearchResponse.self, from: data) {
                    return .success(decoded.results ?? [])
                } else {
                    // A 2xx with an unreadable body (e.g. a captive-portal page) is treated as transient.
                    lastFailure = .httpFailure
                }
            } catch is CancellationError {
                return .cancelled
            } catch HTTPBodyLimitError.tooLarge {
                // Never buffer an oversized response; treat it like a failed request (not a miss).
                lastFailure = .httpFailure
            } catch let error as URLError where error.code == .cancelled {
                return .cancelled
            } catch {
                lastFailure = .unreachable
            }

            if attempt < maxAttempts {
                do {
                    try await Task.sleep(nanoseconds: retryBackoffNanoseconds)
                } catch {
                    return .cancelled
                }
            }
        }
        return lastFailure
    }

    /// Runs every mode against every storefront in order and stops at the first accepted match.
    static func resolveOnce(
        nowPlaying: NowPlaying,
        storefronts: [String],
        session: URLSession
    ) async -> ResolutionOutcome {
        for mode in SearchMode.allCases {
            if Task.isCancelled { return .aborted }
            // `artist-album` is meaningless without an album name; the looser modes still work.
            if mode == .artistAlbum, stripEditionSuffix(nowPlaying.album).isEmpty { continue }

            let term = searchTerm(for: nowPlaying, mode: mode)
            guard !term.isEmpty else { continue }

            var attempted = 0
            var failed = 0
            for storefront in storefronts {
                if Task.isCancelled { return .aborted }
                switch await fetchResults(term: term, country: storefront, session: session) {
                case .success(let results):
                    attempted += 1
                    if let artwork = match(nowPlaying: nowPlaying, results: results, mode: mode) {
                        return .found(artwork)
                    }
                case .cancelled:
                    return .aborted
                case .unreachable:
                    // The network itself is unavailable; other storefronts and modes would fail
                    // the same way, so stop instead of hammering the API.
                    return .aborted
                case .httpFailure:
                    attempted += 1
                    failed += 1
                }
            }
            // Every storefront rejected the request; looser modes would hit the same wall.
            if attempted > 0, failed == attempted { return .aborted }
        }
        return .notFound
    }

    /// Full lookup: the normal search, then (when the album carries a trailing parenthesized
    /// suffix such as `(Deluxe Edition)`) one retry with that suffix removed.
    static func resolve(
        nowPlaying: NowPlaying,
        storefronts: [String],
        session: URLSession
    ) async -> ResolutionOutcome {
        switch await resolveOnce(nowPlaying: nowPlaying, storefronts: storefronts, session: session) {
        case .found(let artwork):
            return .found(artwork)
        case .aborted:
            return .aborted
        case .notFound:
            break
        }

        if Task.isCancelled { return .aborted }
        guard let strippedAlbum = strippingTrailingParenthetical(nowPlaying.album) else { return .notFound }
        var retry = nowPlaying
        retry.album = strippedAlbum
        switch await resolveOnce(nowPlaying: retry, storefronts: storefronts, session: session) {
        case .found(let artwork):
            return .found(artwork)
        case .notFound:
            return .notFound
        case .aborted:
            return .aborted
        }
    }
}
