import XCTest
@testable import TunePresenceCore

final class AnimatedArtworkResolverTests: XCTestCase {
    // MARK: Pure helpers

    func testAlbumPageURLStripsTrackQuery() {
        let url = AnimatedArtworkResolver.albumPageURL(from: "https://music.apple.com/us/album/1989-taylors-version/1713845538?i=1713845539&uo=4")
        XCTAssertEqual(url?.absoluteString, "https://music.apple.com/us/album/1989-taylors-version/1713845538")
        XCTAssertNil(AnimatedArtworkResolver.albumPageURL(from: "https://example.com/us/album/x/1"))
        XCTAssertNil(AnimatedArtworkResolver.albumPageURL(from: "http://music.apple.com/us/album/x/1"))
        XCTAssertNil(AnimatedArtworkResolver.albumPageURL(from: nil))
        XCTAssertNil(AnimatedArtworkResolver.albumPageURL(from: "not a url"))
    }

    func testExtractAmbientVideoURL() {
        let html = """
        <html><body>
        <amp-ambient-video class="editorial-video svelte-k5wvu3" src="https://mvod.itunes.apple.com/itunes-assets/HLSMusic126/v4/92/2b/de/example_default.m3u8" layout="responsive"></amp-ambient-video>
        </body></html>
        """
        XCTAssertEqual(
            AnimatedArtworkResolver.extractAmbientVideoURL(from: html),
            "https://mvod.itunes.apple.com/itunes-assets/HLSMusic126/v4/92/2b/de/example_default.m3u8"
        )

        // Entities are decoded and single quotes work.
        let entities = "<amp-ambient-video data-x='1' SRC='https://mvod.itunes.apple.com/a.m3u8?x=1&amp;y=2'></amp-ambient-video>"
        XCTAssertEqual(AnimatedArtworkResolver.extractAmbientVideoURL(from: entities), "https://mvod.itunes.apple.com/a.m3u8?x=1&y=2")

        // Insecure or private-network URLs are rejected.
        XCTAssertNil(AnimatedArtworkResolver.extractAmbientVideoURL(from: "<amp-ambient-video src=\"http://mvod.itunes.apple.com/a.m3u8\">"))
        XCTAssertNil(AnimatedArtworkResolver.extractAmbientVideoURL(from: "<amp-ambient-video src=\"https://127.0.0.1/a.m3u8\">"))

        // Pages without an ambient video (or with a src on another element) yield nil.
        XCTAssertNil(AnimatedArtworkResolver.extractAmbientVideoURL(from: "<html><video src=\"https://mvod.itunes.apple.com/a.m3u8\"></video></html>"))
        XCTAssertNil(AnimatedArtworkResolver.extractAmbientVideoURL(from: "<amp-ambient-video class=\"x\"></amp-ambient-video>"))
        XCTAssertNil(AnimatedArtworkResolver.extractAmbientVideoURL(from: ""))
    }

    func testFrameTimes() {
        let long = AnimatedArtworkResolver.frameTimes(duration: 16.7, fps: 10, maxDuration: 2.6)
        XCTAssertEqual(long.count, 26)
        XCTAssertEqual(long.first, 0)
        XCTAssertEqual(long.last ?? 0, 2.5, accuracy: 0.0001)
        XCTAssertEqual(AnimatedArtworkResolver.frameTimes(duration: 1.0, fps: 10, maxDuration: 2.6).count, 10)
        XCTAssertTrue(AnimatedArtworkResolver.frameTimes(duration: 0).isEmpty)
        XCTAssertTrue(AnimatedArtworkResolver.frameTimes(duration: .nan).isEmpty)
        XCTAssertTrue(AnimatedArtworkResolver.frameTimes(duration: 5, fps: 0).isEmpty)
        XCTAssertTrue(AnimatedArtworkResolver.frameTimes(duration: 5, maxDuration: -.infinity).isEmpty)
        XCTAssertTrue(AnimatedArtworkResolver.frameTimes(duration: 5, maxDuration: 0).isEmpty)
        XCTAssertEqual(AnimatedArtworkResolver.frameTimes(duration: 5, fps: .greatestFiniteMagnitude).count, 120)
        // Very short clips still produce one frame.
        XCTAssertEqual(AnimatedArtworkResolver.frameTimes(duration: 0.02, fps: 10, maxDuration: 2.6).count, 1)
    }

    // MARK: Behaviour

    func testGifURLRequiresAPIKeyAndAlbumPage() async {
        let resolver = AnimatedArtworkResolver()
        let artwork = ResolvedArtwork(imageURL: "https://example.com/a.jpg", collectionViewURL: "https://music.apple.com/us/album/x/1")
        let noKey = await resolver.gifURL(for: artwork, apiKey: "   ")
        XCTAssertNil(noKey)
        let noPage = await resolver.gifURL(for: ResolvedArtwork(imageURL: "https://example.com/a.jpg", collectionViewURL: nil), apiKey: "key")
        XCTAssertNil(noPage)
    }

    func testGifURLReturnsNilWhenAlbumHasNoAmbientVideo() async {
        AnimatedStubURLProtocol.reset(html: "<html><body><h1>No video here</h1></body></html>")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnimatedStubURLProtocol.self]
        let resolver = AnimatedArtworkResolver(session: URLSession(configuration: configuration))
        let artwork = ResolvedArtwork(imageURL: "https://example.com/a.jpg", collectionViewURL: "https://music.apple.com/us/album/x/1")
        let result = await resolver.gifURL(for: artwork, apiKey: "key")
        XCTAssertNil(result)
    }

    // MARK: Live pipeline (network)

    func testLiveAlbumPageToGIF() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_NETWORK_TESTS"] == "1",
                          "Live catalog and artwork checks are opt-in")
        // "1989 (Taylor's Version)" has an animated cover.
        guard let page = AnimatedArtworkResolver.albumPageURL(from: "https://music.apple.com/us/album/1989-taylors-version/1713845538") else {
            return XCTFail("page URL")
        }
        guard let html = await AnimatedArtworkResolver.fetchHTML(page, session: .shared) else {
            throw XCTSkip("Network unavailable; skipping live animated artwork test")
        }
        guard let m3u8 = AnimatedArtworkResolver.extractAmbientVideoURL(from: html) else {
            throw XCTSkip("Album page no longer exposes an ambient video")
        }
        XCTAssertTrue(m3u8.hasSuffix(".m3u8"))
        let start = Date()
        guard let gif = await AnimatedArtworkResolver.makeGIF(from: m3u8) else {
            throw XCTSkip("Could not decode the HLS stream in this environment")
        }
        print("[AnimatedArtworkTests] live GIF: \(gif.count) bytes in \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
        XCTAssertEqual(Array(gif.prefix(6)), Array("GIF89a".utf8), "Output must be a GIF")
        XCTAssertLessThan(gif.count, 4 * 1024 * 1024, "GIF should stay small enough for ImgBB and Discord")
        XCTAssertGreaterThan(gif.count, 10_000, "A multi-frame GIF should not be tiny")
    }
}

/// Serves a fixed HTML document for the resolver's page fetch.
final class AnimatedStubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var html = ""

    static func reset(html: String) {
        lock.lock()
        self.html = html
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let html = Self.html
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(html.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
