import Foundation
import Network
import os

/// Receives now-playing updates from the optional TunePresence browser extension (YouTube Music,
/// Spotify Web, Tidal Web and other web players) over a loopback-only HTTP endpoint.
///
/// Protocol (v1):
///   POST /v1/now-playing   JSON body, `X-TunePresence: 1`, `Content-Type: application/json`
///   GET  /v1/ping          returns "ok" (used by the extension to test the connection)
///
/// Hardening: the listener binds to 127.0.0.1 only, validates the Host header (DNS-rebinding
/// defence), rejects requests without the custom header (so cross-site form posts fail), sends no
/// CORS headers, caps request size, connections and per-connection lifetime, and only accepts
/// public HTTPS artwork URLs.
public final class ExtensionBridge: MusicControlling, @unchecked Sendable {
    public static let defaultPort: UInt16 = 47391
    public static let maxRequestBytes = 24 * 1024
    public static let maxBodyBytes = 16 * 1024
    public static let maxConnections = 16
    public static let connectionTimeout: TimeInterval = 5
    public static let maxTextLength = 512
    public static let maxDuration: Double = 86_400
    public static let retryDelay: TimeInterval = 5
    /// How long an update stays valid without a new heartbeat from the extension.
    /// Playing updates expire quickly (a closed tab stops sending); paused updates tolerate
    /// Chromium's background-tab timer throttling (roughly one tick per minute).
    public static let playingStaleAfter: TimeInterval = 6
    public static let pausedStaleAfter: TimeInterval = 180

    // MARK: Payload

    public struct Payload: Codable, Equatable, Sendable {
        /// "youtube-music", "spotify", "tidal" or anything else (generic browser player).
        public var source: String?
        public var title: String
        public var artist: String?
        public var album: String?
        public var duration: Double?
        public var position: Double?
        /// "playing", "paused" or "stopped".
        public var state: String?
        public var artworkURL: String?
        public var url: String?
        public var trackID: String?
        /// Milliseconds since epoch when `position` was sampled (optional).
        public var timestamp: Double?

        public init(
            source: String? = nil,
            title: String,
            artist: String? = nil,
            album: String? = nil,
            duration: Double? = nil,
            position: Double? = nil,
            state: String? = nil,
            artworkURL: String? = nil,
            url: String? = nil,
            trackID: String? = nil,
            timestamp: Double? = nil
        ) {
            self.source = source
            self.title = title
            self.artist = artist
            self.album = album
            self.duration = duration
            self.position = position
            self.state = state
            self.artworkURL = artworkURL
            self.url = url
            self.trackID = trackID
            self.timestamp = timestamp
        }
    }

    public enum Status: Equatable, Sendable {
        case stopped
        case listening(port: UInt16)
        case failed(String)
    }

    public struct ConnectionInfo: Equatable, Sendable {
        public var lastSourceName: String?
        public var lastUpdate: Date?

        public init(lastSourceName: String? = nil, lastUpdate: Date? = nil) {
            self.lastSourceName = lastSourceName
            self.lastUpdate = lastUpdate
        }
    }

    // MARK: Thread-safe state

    /// State shared between the public API and the listener runtime. Separate from
    /// `ExtensionBridge` so queued cleanup work can hold it without retaining the bridge.
    private final class StateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var latest: NowPlaying?
        private var lastUpdate: Date?
        private var lastSourceName: String?
        private var status: Status = .stopped
        private var boundPort: UInt16
        private var cachedCover: (url: String, data: Data)?
        private var playbackHandler: (@Sendable () -> Void)?

        func setPlaybackHandler(_ handler: (@Sendable () -> Void)?) {
            lock.withLock { playbackHandler = handler }
        }

        func clearSession() {
            lock.withLock {
                latest = nil
                lastUpdate = nil
                lastSourceName = nil
                cachedCover = nil
            }
        }

        init(port: UInt16) {
            self.boundPort = port
        }

        func setStatus(_ newStatus: Status) {
            lock.lock()
            status = newStatus
            lock.unlock()
        }

        var currentStatus: Status {
            lock.lock()
            defer { lock.unlock() }
            return status
        }

        var port: UInt16 {
            lock.lock()
            defer { lock.unlock() }
            return boundPort
        }

        func setBoundPort(_ port: UInt16) {
            lock.lock()
            boundPort = port
            lock.unlock()
        }

        var connectionInfo: ConnectionInfo {
            lock.lock()
            defer { lock.unlock() }
            return ConnectionInfo(lastSourceName: lastSourceName, lastUpdate: lastUpdate)
        }

        func freshSnapshot(now: Date = Date()) -> NowPlaying? {
            lock.lock()
            defer { lock.unlock() }
            guard let snapshot = latest, let updated = lastUpdate else { return nil }
            let ttl = snapshot.state == .playing ? ExtensionBridge.playingStaleAfter : ExtensionBridge.pausedStaleAfter
            guard now.timeIntervalSince(updated) <= ttl else { return nil }
            return snapshot
        }

        func cachedArtwork(for url: String) -> Data? {
            lock.withLock { cachedCover?.url == url ? cachedCover?.data : nil }
        }

        func cacheArtwork(_ data: Data, for url: String) {
            lock.withLock {
                if latest?.artworkURL == url { cachedCover = (url, data) }
            }
        }

        func ingest(_ payload: Payload, receivedAt: Date = Date()) {
            let stateText = (payload.state ?? "playing").lowercased()
            let title = ExtensionBridge.clampText(payload.title)
            let artist = ExtensionBridge.clampText(payload.artist ?? "")
            let album = ExtensionBridge.clampText(payload.album ?? "")

            lock.lock()
            let previous = latest
            let previousUpdate = lastUpdate
            defer {
                // Heartbeats advance the sample clock without waking every other player bridge.
                let changed: Bool
                if let previous, let latest, let previousUpdate {
                    let ttl = previous.state == .playing ? ExtensionBridge.playingStaleAfter : ExtensionBridge.pausedStaleAfter
                    changed = receivedAt.timeIntervalSince(previousUpdate) > ttl
                        || !latest.continuesPlayback(of: previous, tolerance: 1.5)
                } else {
                    changed = previous != latest
                }
                if cachedCover?.url != latest?.artworkURL { cachedCover = nil }
                let notify = changed ? playbackHandler : nil
                lock.unlock()
                notify?()
            }

            if stateText == "stopped" || title.isEmpty {
                latest = nil
                lastUpdate = nil
                lastSourceName = nil
                return
            }

            let kind = ExtensionBridge.sourceKind(from: payload.source, url: payload.url)
            let sourceName = ExtensionBridge.sourceName(kind: kind, url: payload.url)

            // Clamp every number so hostile or buggy input can never overflow downstream math.
            let rawDuration = payload.duration ?? 0
            let duration = rawDuration.isFinite ? min(max(0, rawDuration), ExtensionBridge.maxDuration) : 0
            let rawPosition = payload.position ?? 0
            let safePosition = rawPosition.isFinite ? min(max(0, rawPosition), ExtensionBridge.maxDuration) : 0
            let position = duration > 0 ? min(safePosition, duration) : safePosition

            // Only trust a client timestamp that is recent and finite; otherwise sample "now".
            let receivedEpoch = receivedAt.timeIntervalSince1970
            let sampledAt: Date
            if let rawTimestamp = payload.timestamp, rawTimestamp.isFinite, rawTimestamp > 0 {
                let epoch = rawTimestamp / 1000
                if abs(receivedEpoch - epoch) < 3600 {
                    sampledAt = Date(timeIntervalSince1970: epoch)
                } else {
                    sampledAt = receivedAt
                }
            } else {
                sampledAt = receivedAt
            }

            let rawTrackID = payload.trackID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trackID = rawTrackID.isEmpty ? "\(title)|\(artist)|\(album)" : String(rawTrackID.prefix(256))

            latest = NowPlaying(
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                position: position,
                state: stateText == "paused" ? .paused : .playing,
                trackID: trackID,
                sampledAt: sampledAt,
                source: kind,
                sourceName: sourceName,
                artworkURL: SafeURL.validate(payload.artworkURL),
                sourceURL: SafeURL.validate(payload.url),
                isControllable: false
            )
            lastUpdate = receivedAt
            lastSourceName = sourceName
        }
    }

    // MARK: Loopback server runtime (queue-confined)

    /// Owns the NWListener and connections. It never references the bridge, so the bridge's
    /// `deinit` can queue `stop()` safely.
    private final class Runtime: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.tunepresence.extensionbridge")
        private let preferredPort: UInt16
        private let box: StateBox
        private let logger: Logger
        private var listener: NWListener?
        private var connections: [ObjectIdentifier: NWConnection] = [:]
        private var wantsRunning = false

        init(preferredPort: UInt16, box: StateBox, logger: Logger) {
            self.preferredPort = preferredPort
            self.box = box
            self.logger = logger
        }

        func start() {
            queue.async { [self] in
                wantsRunning = true
                guard listener == nil else { return }
                startListener()
            }
        }

        func stop() {
            queue.async { [self] in
                wantsRunning = false
                listener?.cancel()
                listener = nil
                connections.values.forEach { $0.cancel() }
                connections.removeAll()
                box.clearSession()
                box.setStatus(.stopped)
            }
        }

        private func startListener() {
            guard wantsRunning else { return }
            guard let port = NWEndpoint.Port(rawValue: preferredPort) else {
                box.setStatus(.failed("Invalid port"))
                return
            }
            do {
                let parameters = NWParameters.tcp
                parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
                parameters.allowLocalEndpointReuse = true
                let newListener = try NWListener(using: parameters)
                newListener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                    guard let self, let newListener, self.listener === newListener else { return }
                    switch state {
                    case .ready:
                        let actual = newListener.port?.rawValue ?? self.preferredPort
                        self.box.setBoundPort(actual)
                        self.box.setStatus(.listening(port: actual))
                        self.logger.info("Extension listener ready on 127.0.0.1:\(actual, privacy: .public)")
                    case .failed(let error):
                        self.logger.error("Extension listener failed: \(error.localizedDescription, privacy: .public); retrying")
                        self.box.setStatus(.failed(error.localizedDescription))
                        newListener.cancel()
                        if self.listener === newListener { self.listener = nil }
                        // The port may be temporarily occupied (for example by a previous instance
                        // that is still shutting down); keep retrying quietly while we should run.
                        self.queue.asyncAfter(deadline: .now() + ExtensionBridge.retryDelay) { [weak self] in
                            guard let self, self.wantsRunning, self.listener == nil else { return }
                            self.startListener()
                        }
                    default:
                        break
                    }
                }
                self.listener = newListener
                newListener.start(queue: queue)
            } catch {
                box.setStatus(.failed(error.localizedDescription))
                logger.error("Extension listener could not start: \(error.localizedDescription, privacy: .public)")
                queue.asyncAfter(deadline: .now() + ExtensionBridge.retryDelay) { [weak self] in
                    guard let self, self.wantsRunning, self.listener == nil else { return }
                    self.startListener()
                }
            }
        }

        private func accept(_ connection: NWConnection) {
            guard connections.count < ExtensionBridge.maxConnections else {
                connection.cancel()
                return
            }
            let id = ObjectIdentifier(connection)
            connections[id] = connection
            connection.start(queue: queue)
            receive(on: connection, buffer: Data())
            // Slow or half-open clients are dropped after a short deadline.
            queue.asyncAfter(deadline: .now() + ExtensionBridge.connectionTimeout) { [weak self] in
                guard let self, self.connections[id] != nil else { return }
                self.finish(connection, response: ExtensionBridge.httpResponse(status: 408, reason: "Request Timeout"))
            }
        }

        private func receive(on connection: NWConnection, buffer: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
                guard let self else {
                    connection.cancel()
                    return
                }
                var buffer = buffer
                if let data { buffer.append(data) }
                if buffer.count > ExtensionBridge.maxRequestBytes {
                    self.finish(connection, response: ExtensionBridge.httpResponse(status: 413, reason: "Payload Too Large"))
                    return
                }
                if ExtensionBridge.declaredBodyTooLarge(buffer) {
                    self.finish(connection, response: ExtensionBridge.httpResponse(status: 413, reason: "Payload Too Large"))
                    return
                }
                if let request = ExtensionBridge.parseRequest(buffer) {
                    let response = self.handle(request)
                    self.finish(connection, response: response)
                } else if isComplete || error != nil {
                    self.finish(connection, response: ExtensionBridge.httpResponse(status: 400, reason: "Bad Request"))
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            }
        }

        private func finish(_ connection: NWConnection, response: Data) {
            connection.send(content: response, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                self?.queue.async {
                    self?.connections.removeValue(forKey: ObjectIdentifier(connection))
                }
            })
        }

        private func handle(_ request: ExtensionBridge.HTTPRequest) -> Data {
            // DNS-rebinding defence: only accept requests addressed to our loopback listener.
            let port = box.port
            let allowedHosts: Set<String> = ["127.0.0.1:\(port)", "localhost:\(port)"]
            guard let host = request.headers["host"]?.lowercased(), allowedHosts.contains(host) else {
                return ExtensionBridge.httpResponse(status: 403, reason: "Forbidden")
            }
            if request.method == "GET", request.path == "/v1/ping" {
                return ExtensionBridge.httpResponse(status: 200, reason: "OK", body: Data("ok".utf8), contentType: "text/plain")
            }
            guard request.path == "/v1/now-playing" else {
                return ExtensionBridge.httpResponse(status: 404, reason: "Not Found")
            }
            guard request.method == "POST" else {
                return ExtensionBridge.httpResponse(status: 405, reason: "Method Not Allowed")
            }
            guard request.headers["x-tunepresence"] == "1" else {
                return ExtensionBridge.httpResponse(status: 403, reason: "Forbidden")
            }
            guard let contentType = request.headers["content-type"], contentType.lowercased().contains("application/json") else {
                return ExtensionBridge.httpResponse(status: 415, reason: "Unsupported Media Type")
            }
            guard let payload = try? JSONDecoder().decode(Payload.self, from: request.body) else {
                return ExtensionBridge.httpResponse(status: 400, reason: "Bad Request")
            }
            box.ingest(payload)
            return ExtensionBridge.httpResponse(status: 204, reason: "No Content")
        }
    }

    // MARK: Stored properties

    private let box: StateBox
    private let runtime: Runtime

    public init(port: UInt16 = ExtensionBridge.defaultPort) {
        let stateBox = StateBox(port: port)
        let logger = Logger(subsystem: "dev.tunepresence.app", category: "extension")
        self.box = stateBox
        self.runtime = Runtime(preferredPort: port, box: stateBox, logger: logger)
    }

    deinit {
        runtime.stop()
    }

    // MARK: Lifecycle

    /// Starts the loopback listener. Safe to call more than once.
    public func start() {
        runtime.start()
    }

    public func stop() {
        box.clearSession()
        runtime.stop()
    }

    func setPlaybackHandler(_ handler: (@Sendable () -> Void)?) {
        box.setPlaybackHandler(handler)
    }

    public var currentStatus: Status { box.currentStatus }
    public var connectionInfo: ConnectionInfo { box.connectionInfo }
    public var port: UInt16 { box.port }

    // MARK: MusicControlling

    public func fetchNowPlaying() async -> NowPlaying? {
        box.freshSnapshot()
    }

    public func fetchArtworkData() async -> Data? {
        guard let snapshot = box.freshSnapshot() else { return nil }
        return await fetchArtworkData(for: snapshot.trackKey)
    }

    public func fetchLocalArtworkData(for trackKey: String) async -> Data? {
        guard let snapshot = box.freshSnapshot(), snapshot.trackKey == trackKey,
              let url = snapshot.artworkURL else { return nil }
        return box.cachedArtwork(for: url)
    }

    public func fetchArtworkData(for trackKey: String) async -> Data? {
        guard let snapshot = box.freshSnapshot(), snapshot.trackKey == trackKey,
              let url = snapshot.artworkURL else { return nil }
        if let cached = box.cachedArtwork(for: url) { return cached }
        guard let data = await SafeImageDownloader.data(from: url, maxBytes: 8 * 1024 * 1024),
              box.freshSnapshot()?.trackKey == trackKey else { return nil }
        box.cacheArtwork(data, for: url)
        return data
    }

    public func send(_ command: PlaybackCommand) async {
        // Browser tabs cannot be controlled through the v1 extension protocol.
    }

    public func seek(to time: TimeInterval) async {}

    public func activeSourceSupportsControl() async -> Bool {
        await fetchNowPlaying() == nil
    }

    // MARK: Ingest (exposed internally for tests)

    func ingest(_ payload: Payload, receivedAt: Date = Date()) {
        box.ingest(payload, receivedAt: receivedAt)
    }

    private static func clampText(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > maxTextLength ? String(trimmed.prefix(maxTextLength)) : trimmed
    }

    static func sourceKind(from source: String?, url: String?) -> MediaSourceKind {
        let raw = (source ?? "").lowercased()
        if raw.contains("youtube") { return .youtubeMusic }
        if raw.contains("spotify") { return .spotify }
        if raw.contains("tidal") { return .tidal }
        let host = url.flatMap { URL(string: $0)?.host?.lowercased() } ?? ""
        if host.contains("music.youtube.com") || host.contains("youtube.com") { return .youtubeMusic }
        if host.contains("spotify.com") { return .spotify }
        if host.contains("tidal.com") { return .tidal }
        return .browser
    }

    static func sourceName(kind: MediaSourceKind, url: String?) -> String {
        switch kind {
        case .youtubeMusic: return "YouTube Music"
        case .spotify: return "Spotify"
        case .tidal: return "Tidal"
        default:
            if let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }) {
                return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            }
            return "Browser"
        }
    }

    // MARK: HTTP helpers (pure, unit-testable)

    struct HTTPRequest: Equatable {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    /// Parses the header block (without requiring the body). Returns nil until `\r\n\r\n` arrived.
    static func parseHeaders(_ data: Data) -> (method: String, path: String, headers: [String: String], bodyStart: Data.Index)? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let headerText = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8) else { return nil }
        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count >= 2 else { return nil }
        let method = String(requestLine[0]).uppercased()
        let path = String(requestLine[1]).components(separatedBy: "?").first ?? ""
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return (method, path, headers, headerEnd.upperBound)
    }

    /// True when the headers arrived and declare a body larger than the allowed maximum.
    static func declaredBodyTooLarge(_ data: Data) -> Bool {
        guard let parsed = parseHeaders(data) else { return false }
        let declared = Int(parsed.headers["content-length"] ?? "0") ?? 0
        return declared > maxBodyBytes || declared < 0
    }

    /// Returns a parsed request once the header terminator and the full body have arrived.
    static func parseRequest(_ data: Data) -> HTTPRequest? {
        guard let parsed = parseHeaders(data) else { return nil }
        let contentLength = Int(parsed.headers["content-length"] ?? "0") ?? 0
        guard contentLength >= 0, contentLength <= maxBodyBytes else { return nil }
        let bodyStart = parsed.bodyStart
        let available = data.distance(from: bodyStart, to: data.endIndex)
        guard available >= contentLength else { return nil }
        let bodyEnd = data.index(bodyStart, offsetBy: contentLength)
        return HTTPRequest(method: parsed.method, path: parsed.path, headers: parsed.headers, body: Data(data[bodyStart..<bodyEnd]))
    }

    static func httpResponse(status: Int, reason: String, body: Data = Data(), contentType: String? = nil) -> Data {
        var text = "HTTP/1.1 \(status) \(reason)\r\n"
        text += "Content-Length: \(body.count)\r\n"
        if let contentType { text += "Content-Type: \(contentType)\r\n" }
        text += "X-Content-Type-Options: nosniff\r\n"
        text += "Cache-Control: no-store\r\n"
        text += "Connection: close\r\n\r\n"
        var data = Data(text.utf8)
        data.append(body)
        return data
    }
}
