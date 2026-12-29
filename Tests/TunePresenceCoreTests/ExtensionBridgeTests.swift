import XCTest
@testable import TunePresenceCore

final class ExtensionBridgeTests: XCTestCase {
    // MARK: Payload / ingest

    func testIngestPlayingPayloadProducesSnapshot() async {
        let bridge = ExtensionBridge(port: 47421)
        let now = Date()
        bridge.ingest(ExtensionBridge.Payload(
            source: "youtube-music",
            title: "Ditto",
            artist: "NewJeans",
            album: "OMG",
            duration: 214,
            position: 30,
            state: "playing",
            artworkURL: "https://lh3.googleusercontent.com/abc=w544-h544",
            url: "https://music.youtube.com/watch?v=abc123",
            trackID: "abc123",
            timestamp: now.timeIntervalSince1970 * 1000
        ), receivedAt: now)

        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertEqual(snapshot?.title, "Ditto")
        XCTAssertEqual(snapshot?.artist, "NewJeans")
        XCTAssertEqual(snapshot?.album, "OMG")
        XCTAssertEqual(snapshot?.duration, 214)
        XCTAssertEqual(snapshot?.position ?? 0, 30, accuracy: 0.01)
        XCTAssertEqual(snapshot?.state, .playing)
        XCTAssertEqual(snapshot?.source, .youtubeMusic)
        XCTAssertEqual(snapshot?.sourceName, "YouTube Music")
        XCTAssertEqual(snapshot?.trackID, "abc123")
        XCTAssertEqual(snapshot?.artworkURL, "https://lh3.googleusercontent.com/abc=w544-h544")
        XCTAssertEqual(snapshot?.sourceURL, "https://music.youtube.com/watch?v=abc123")
        XCTAssertEqual(snapshot?.isControllable, false)
        XCTAssertEqual(bridge.connectionInfo.lastSourceName, "YouTube Music")
    }

    func testIngestPausedState() async {
        let bridge = ExtensionBridge(port: 47421)
        bridge.ingest(ExtensionBridge.Payload(source: "spotify", title: "Song", artist: "Artist", duration: 180, position: 400, state: "paused", url: "https://open.spotify.com/track/xyz"))
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertEqual(snapshot?.state, .paused)
        XCTAssertEqual(snapshot?.source, .spotify)
        XCTAssertEqual(snapshot?.sourceName, "Spotify")
        XCTAssertEqual(snapshot?.position, 180, "Position is clamped to duration")
    }

    func testStoppedClearsSnapshot() async {
        let bridge = ExtensionBridge(port: 47421)
        bridge.ingest(ExtensionBridge.Payload(source: "tidal", title: "Song", state: "playing"))
        let first = await bridge.fetchNowPlaying()
        XCTAssertNotNil(first)
        bridge.ingest(ExtensionBridge.Payload(source: "tidal", title: "", state: "stopped"))
        let second = await bridge.fetchNowPlaying()
        XCTAssertNil(second)
    }

    func testStalePlayingUpdateExpiresButPausedLastsLonger() async {
        let bridge = ExtensionBridge(port: 47421)
        let old = Date().addingTimeInterval(-(ExtensionBridge.playingStaleAfter + 1))
        bridge.ingest(ExtensionBridge.Payload(source: "youtube-music", title: "Old", state: "playing"), receivedAt: old)
        let playing = await bridge.fetchNowPlaying()
        XCTAssertNil(playing, "A playing update older than playingStaleAfter must be ignored")

        bridge.ingest(ExtensionBridge.Payload(source: "youtube-music", title: "Old Paused", state: "paused"), receivedAt: old)
        let paused = await bridge.fetchNowPlaying()
        XCTAssertEqual(paused?.title, "Old Paused", "Paused updates stay valid longer")
    }

    func testNonHTTPSArtworkIsRejected() async {
        let bridge = ExtensionBridge(port: 47421)
        bridge.ingest(ExtensionBridge.Payload(source: "browser", title: "Song", artworkURL: "http://example.com/a.jpg", url: "javascript:alert(1)"))
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertNil(snapshot?.artworkURL)
        XCTAssertNil(snapshot?.sourceURL)
        XCTAssertEqual(snapshot?.source, .browser)
    }

    func testHostileNumbersAreClamped() async {
        let bridge = ExtensionBridge(port: 47421)
        let now = Date()
        bridge.ingest(ExtensionBridge.Payload(
            source: "youtube-music",
            title: "Huge",
            duration: 1e308,
            position: 1e308,
            state: "playing",
            timestamp: 1e300
        ), receivedAt: now)
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertEqual(snapshot?.duration, ExtensionBridge.maxDuration)
        XCTAssertEqual(snapshot?.position, ExtensionBridge.maxDuration)
        XCTAssertEqual(snapshot?.sampledAt.timeIntervalSince(now) ?? 99, 0, accuracy: 0.01, "Unreasonable timestamps fall back to receive time")

        // Negative / NaN values are sanitized too.
        bridge.ingest(ExtensionBridge.Payload(source: "spotify", title: "Negative", duration: -5, position: -10, state: "playing"), receivedAt: now)
        let negative = await bridge.fetchNowPlaying()
        XCTAssertEqual(negative?.duration, 0)
        XCTAssertEqual(negative?.position, 0)

        // Oversized text is truncated.
        bridge.ingest(ExtensionBridge.Payload(source: "browser", title: String(repeating: "A", count: 5000), state: "playing"), receivedAt: now)
        let long = await bridge.fetchNowPlaying()
        XCTAssertEqual(long?.title.count, ExtensionBridge.maxTextLength)
    }

    func testArtworkAndPageURLsMustBePublicHTTPS() async {
        let bridge = ExtensionBridge(port: 47421)
        bridge.ingest(ExtensionBridge.Payload(
            source: "browser",
            title: "SSRF",
            state: "playing",
            artworkURL: "https://127.0.0.1/secret.png",
            url: "https://localhost/admin"
        ))
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertNil(snapshot?.artworkURL)
        XCTAssertNil(snapshot?.sourceURL)

        bridge.ingest(ExtensionBridge.Payload(
            source: "browser",
            title: "Public",
            state: "playing",
            artworkURL: "https://lh3.googleusercontent.com/abc",
            url: "https://soundcloud.com/artist/track"
        ))
        let publicSnapshot = await bridge.fetchNowPlaying()
        XCTAssertEqual(publicSnapshot?.artworkURL, "https://lh3.googleusercontent.com/abc")
        XCTAssertEqual(publicSnapshot?.sourceURL, "https://soundcloud.com/artist/track")
    }

    func testDeclaredOversizedBodyIsDetected() {
        let headers = Data("POST /v1/now-playing HTTP/1.1\r\nHost: 127.0.0.1:47391\r\nContent-Length: 17000\r\n\r\n".utf8)
        XCTAssertTrue(ExtensionBridge.declaredBodyTooLarge(headers))
        let ok = Data("POST /v1/now-playing HTTP/1.1\r\nHost: 127.0.0.1:47391\r\nContent-Length: 100\r\n\r\n".utf8)
        XCTAssertFalse(ExtensionBridge.declaredBodyTooLarge(ok))
        XCTAssertFalse(ExtensionBridge.declaredBodyTooLarge(Data("POST /v1/now".utf8)))
    }

    func testSourceMapping() {
        XCTAssertEqual(ExtensionBridge.sourceKind(from: "youtube-music", url: nil), .youtubeMusic)
        XCTAssertEqual(ExtensionBridge.sourceKind(from: "spotify", url: nil), .spotify)
        XCTAssertEqual(ExtensionBridge.sourceKind(from: "tidal", url: nil), .tidal)
        XCTAssertEqual(ExtensionBridge.sourceKind(from: nil, url: "https://soundcloud.com/a/b"), .browser)
        XCTAssertEqual(ExtensionBridge.sourceName(kind: .browser, url: "https://www.soundcloud.com/a/b"), "soundcloud.com")
        XCTAssertEqual(ExtensionBridge.sourceName(kind: .browser, url: nil), "Browser")
        XCTAssertEqual(ExtensionBridge.sourceName(kind: .tidal, url: nil), "Tidal")
    }

    // MARK: HTTP parsing

    func testParseRequestCompletePost() {
        let body = #"{"title":"Song","state":"playing"}"#
        let raw = "POST /v1/now-playing HTTP/1.1\r\nHost: 127.0.0.1:47391\r\nContent-Type: application/json\r\nX-TunePresence: 1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let parsed = ExtensionBridge.parseRequest(Data(raw.utf8))
        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/v1/now-playing")
        XCTAssertEqual(parsed?.headers["x-tunepresence"], "1")
        XCTAssertEqual(parsed?.headers["content-type"], "application/json")
        XCTAssertEqual(String(decoding: parsed?.body ?? Data(), as: UTF8.self), body)
    }

    func testParseRequestIncompleteReturnsNil() {
        XCTAssertNil(ExtensionBridge.parseRequest(Data("POST /v1/now-playing HTTP/1.1\r\nContent-Length: 10\r\n\r\n".utf8)))
        XCTAssertNil(ExtensionBridge.parseRequest(Data("GET /v1/ping HTTP/1.1\r\n".utf8)))
    }

    func testParseRequestStripsQueryAndRejectsOversizedBody() {
        let get = "GET /v1/ping?x=1 HTTP/1.1\r\n\r\n"
        XCTAssertEqual(ExtensionBridge.parseRequest(Data(get.utf8))?.path, "/v1/ping")
        let huge = "POST /v1/now-playing HTTP/1.1\r\nContent-Length: \(ExtensionBridge.maxBodyBytes + 1)\r\n\r\n"
        XCTAssertNil(ExtensionBridge.parseRequest(Data(huge.utf8)))
    }

    // MARK: Live loopback server

    func testLoopbackServerAcceptsSignedPostAndRejectsOthers() async throws {
        let port: UInt16 = 47422
        let bridge = ExtensionBridge(port: port)
        bridge.start()
        defer { bridge.stop() }

        // Wait for the listener.
        var ready = false
        for _ in 0..<40 {
            if case .listening = bridge.currentStatus { ready = true; break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(ready, "Listener should become ready, status: \(bridge.currentStatus)")

        let base = URL(string: "http://127.0.0.1:\(port)")!
        let session = URLSession(configuration: .ephemeral)

        // Ping.
        let (pingData, pingResponse) = try await session.data(from: base.appendingPathComponent("v1/ping"))
        XCTAssertEqual((pingResponse as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(decoding: pingData, as: UTF8.self), "ok")

        // Signed POST.
        var request = URLRequest(url: base.appendingPathComponent("v1/now-playing"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-TunePresence")
        let payload = #"{"source":"youtube-music","title":"Loopback Test","artist":"Tester","duration":200,"position":12,"state":"playing"}"#
        request.httpBody = Data(payload.utf8)
        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertEqual(snapshot?.title, "Loopback Test")
        XCTAssertEqual(snapshot?.source, .youtubeMusic)

        // Missing custom header → 403.
        var unsigned = request
        unsigned.setValue(nil, forHTTPHeaderField: "X-TunePresence")
        let (_, unsignedResponse) = try await session.data(for: unsigned)
        XCTAssertEqual((unsignedResponse as? HTTPURLResponse)?.statusCode, 403)

        // Wrong content type → 415.
        var wrongType = request
        wrongType.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        let (_, wrongTypeResponse) = try await session.data(for: wrongType)
        XCTAssertEqual((wrongTypeResponse as? HTTPURLResponse)?.statusCode, 415)

        // Malformed JSON → 400.
        var badJSON = request
        badJSON.httpBody = Data("not json".utf8)
        let (_, badJSONResponse) = try await session.data(for: badJSON)
        XCTAssertEqual((badJSONResponse as? HTTPURLResponse)?.statusCode, 400)

        // Unknown path → 404.
        let (_, notFound) = try await session.data(from: base.appendingPathComponent("v1/unknown"))
        XCTAssertEqual((notFound as? HTTPURLResponse)?.statusCode, 404)

        // DNS-rebinding style request with a foreign Host header → 403.
        let foreignHost = try rawHTTP(port: port, request: "GET /v1/ping HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n")
        XCTAssertTrue(foreignHost.contains(" 403 "), "Foreign Host must be rejected, got: \(foreignHost.prefix(40))")

        // Oversized declared body → immediate 413 (no hang).
        let oversized = try rawHTTP(port: port, request: "POST /v1/now-playing HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nX-TunePresence: 1\r\nContent-Type: application/json\r\nContent-Length: 17000\r\n\r\n")
        XCTAssertTrue(oversized.contains(" 413 "), "Oversized body must be rejected with 413, got: \(oversized.prefix(40))")
    }

    /// Sends a raw HTTP request over a POSIX socket and returns the response text.
    private func rawHTTP(port: UInt16, request: String) throws -> String {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketPointer in
                connect(fd, socketPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(connectResult, 0)
        let bytes = Array(request.utf8)
        _ = bytes.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let read = recv(fd, &buffer, buffer.count, 0)
            if read <= 0 { break }
            response.append(buffer, count: read)
        }
        return String(decoding: response, as: UTF8.self)
    }
}

final class SafeURLTests: XCTestCase {
    func testPublicHTTPSValidation() {
        XCTAssertTrue(SafeURL.isPublicHTTPS(URL(string: "https://is1-ssl.mzstatic.com/image/thumb/abc.jpg")))
        XCTAssertTrue(SafeURL.isPublicHTTPS(URL(string: "https://i.scdn.co/image/abc")))
        XCTAssertTrue(SafeURL.isPublicHTTPS(URL(string: "https://lh3.googleusercontent.com/abc")))

        // Scheme and credentials.
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "http://example.com/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "file:///etc/passwd")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://user:pass@example.com/a.png")))

        // Loopback, private, link-local and reserved hosts.
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://127.0.0.1/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://localhost/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://foo.localhost/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://10.0.0.5/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://172.16.0.1/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://192.168.1.10/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://169.254.169.254/latest/meta-data")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://100.64.0.1/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://[::1]/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://printer.local/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://intranet/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(URL(string: "https://example.com:8443/a.png")))
        XCTAssertFalse(SafeURL.isPublicHTTPS(nil))

        // Public IP literals and standard ports are fine.
        XCTAssertTrue(SafeURL.isPublicHTTPS(URL(string: "https://93.184.216.34/a.png")))
        XCTAssertTrue(SafeURL.isPublicHTTPS(URL(string: "https://example.com:443/a.png")))
    }

    func testValidateTrimsAndCapsLength() {
        XCTAssertEqual(SafeURL.validate("  https://example.com/a.png  "), "https://example.com/a.png")
        XCTAssertNil(SafeURL.validate("https://example.com/" + String(repeating: "a", count: 1100)))
        XCTAssertNil(SafeURL.validate(""))
        XCTAssertNil(SafeURL.validate("javascript:alert(1)"))
    }
}

extension ExtensionBridgeTests {
    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func record() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    func testHeartbeatDoesNotWakeOtherBridgesButSeeksAndStateChangesDo() async {
        let events = Events()
        let bridge = ExtensionBridge()
        bridge.setPlaybackHandler { events.record() }
        let now = Date()
        var update = ExtensionBridge.Payload(title: "One", duration: 200, position: 3, state: "playing")
        bridge.ingest(update, receivedAt: now)
        update.position = 5
        bridge.ingest(update, receivedAt: now.addingTimeInterval(2))
        XCTAssertEqual(events.value, 1)
        update.position = 61
        bridge.ingest(update, receivedAt: now.addingTimeInterval(3))
        update.state = "paused"
        bridge.ingest(update, receivedAt: now.addingTimeInterval(4))
        XCTAssertEqual(events.value, 3)
        bridge.ingest(update, receivedAt: now.addingTimeInterval(12))
        XCTAssertEqual(events.value, 3)
        update.state = "stopped"
        bridge.ingest(update, receivedAt: now.addingTimeInterval(13))
        XCTAssertEqual(events.value, 4)
    }

    func testStoppingListenerDropsThePreviousSessionImmediately() async {
        let bridge = ExtensionBridge()
        bridge.ingest(.init(title: "Old", state: "paused"))
        bridge.stop()
        let track = await bridge.fetchNowPlaying()
        XCTAssertNil(track)
        XCTAssertNil(bridge.connectionInfo.lastUpdate)
    }
}
