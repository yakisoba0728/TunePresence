import XCTest
@testable import TunePresenceCore

// MARK: - URLProtocol stub

/// Intercepts URLSession traffic for `ITunesCatalogTests`. Named uniquely so it cannot collide
/// with stubs declared in other test files of the same test target.
final class CatalogStubURLProtocol: URLProtocol {
    struct Stub {
        var statusCode: Int = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body: Data = Data()
        var error: Error?
        var delay: TimeInterval = 0

        static func json(_ text: String, status: Int = 200, delay: TimeInterval = 0) -> Stub {
            Stub(statusCode: status, body: Data(text.utf8), delay: delay)
        }

        static func failure(_ error: Error, delay: TimeInterval = 0) -> Stub {
            Stub(error: error, delay: delay)
        }
    }

    typealias Handler = (URLRequest) throws -> Stub

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?
    nonisolated(unsafe) private static var recorded: [URLRequest] = []

    private let instanceLock = NSLock()
    private var workItem: DispatchWorkItem?
    private var stopped = false

    static func install(_ handler: @escaping Handler) {
        lock.lock()
        defer { lock.unlock() }
        self.handler = handler
        recorded = []
    }

    static func uninstall() {
        lock.lock()
        defer { lock.unlock() }
        handler = nil
        recorded = []
    }

    static var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// Records the request and returns the current handler; the handler is invoked outside the
    /// lock so it may inspect `requests` without deadlocking.
    private static func record(_ request: URLRequest) -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
        return handler
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.record(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        let stub: Stub
        do {
            stub = try handler(request)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        let work = DispatchWorkItem { [weak self] in self?.deliver(stub) }
        instanceLock.lock()
        if stopped {
            instanceLock.unlock()
            return
        }
        workItem = work
        instanceLock.unlock()

        if stub.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + stub.delay, execute: work)
        } else {
            work.perform()
        }
    }

    override func stopLoading() {
        instanceLock.lock()
        stopped = true
        workItem?.cancel()
        workItem = nil
        instanceLock.unlock()
    }

    private func deliver(_ stub: Stub) {
        instanceLock.lock()
        let isStopped = stopped
        instanceLock.unlock()
        guard !isStopped else { return }

        if let error = stub.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        guard let url = request.url,
              let http = HTTPURLResponse(
                url: url,
                statusCode: stub.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: stub.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !stub.body.isEmpty {
            client?.urlProtocol(self, didLoad: stub.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

// MARK: - Tests

final class ITunesCatalogTests: XCTestCase {
    private enum Sample {
        static let artwork100 = "https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5e/e6/85/cover.jpg/100x100bb.jpg"
        static let artwork600 = "https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5e/e6/85/cover.jpg/600x600bb.jpg"
        static let trackView = "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238&uo=4"
        static let collectionView = "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238&uo=4"
        static let artistView = "https://music.apple.com/us/artist/valorant-music/1520884523?uo=4"
        static let albumURL = "https://music.apple.com/us/album/ticking-away/1833385237?uo=4"
        static let strippedAlbumURL = "https://music.apple.com/us/album/ticking-away/1833385237"
    }

    private var tempDirectory: URL!
    private var session: URLSession!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ITunesCatalogTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogStubURLProtocol.self]
        configuration.timeoutIntervalForRequest = 10
        session = URLSession(configuration: configuration)
    }

    override func tearDownWithError() throws {
        CatalogStubURLProtocol.uninstall()
        session.invalidateAndCancel()
        session = nil
        try? FileManager.default.removeItem(at: tempDirectory)
        tempDirectory = nil
    }

    // MARK: Fixtures

    private func tickingAway(
        trackID: String = "",
        title: String = "Ticking Away",
        album: String = "Ticking Away - Single",
        duration: TimeInterval = 205.27
    ) -> NowPlaying {
        NowPlaying(
            title: title,
            artist: "VALORANT Music, Grabbitz & bbno$",
            album: album,
            albumArtist: "",
            duration: duration,
            trackID: trackID
        )
    }

    private func makeResult(
        trackName: String? = "Ticking Away",
        trackTimeMillis: Double? = 205_271,
        artistName: String? = "VALORANT Music, Grabbitz & bbno$",
        collectionId: Int64? = 1_833_385_237,
        collectionName: String? = "Ticking Away - Single",
        artworkUrl100: String? = Sample.artwork100,
        artistViewUrl: String? = Sample.artistView,
        collectionViewUrl: String? = Sample.collectionView,
        trackViewUrl: String? = Sample.trackView
    ) -> ITunesCatalog.ITunesSearchResult {
        ITunesCatalog.ITunesSearchResult(
            trackName: trackName,
            trackTimeMillis: trackTimeMillis,
            artistName: artistName,
            collectionId: collectionId,
            collectionName: collectionName,
            artworkUrl100: artworkUrl100,
            artistViewUrl: artistViewUrl,
            collectionViewUrl: collectionViewUrl,
            trackViewUrl: trackViewUrl
        )
    }

    private func makeCatalog(storefronts: [String] = ["US", "JP", "KR"]) -> ITunesCatalog {
        ITunesCatalog(storefronts: storefronts, cacheDirectory: tempDirectory, session: session)
    }

    private func cacheFileURL() -> URL {
        tempDirectory.appendingPathComponent("catalog-cache.json")
    }

    private func readCacheFile() throws -> [String: ITunesCatalog.CacheEntry] {
        let data = try Data(contentsOf: cacheFileURL())
        return try JSONDecoder().decode([String: ITunesCatalog.CacheEntry].self, from: data)
    }

    private func searchJSON(_ results: [[String: Any]]) -> String {
        let payload: [String: Any] = ["resultCount": results.count, "results": results]
        let data = try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func jsonResult(overrides: [String: Any] = [:]) -> [String: Any] {
        var base: [String: Any] = [
            "trackName": "Ticking Away",
            "trackTimeMillis": 205_271,
            "artistName": "VALORANT Music, Grabbitz & bbno$",
            "collectionId": 1_833_385_237,
            "collectionName": "Ticking Away - Single",
            "artworkUrl100": Sample.artwork100,
            "artistViewUrl": Sample.artistView,
            "collectionViewUrl": Sample.collectionView,
            "trackViewUrl": Sample.trackView,
        ]
        for (key, value) in overrides { base[key] = value }
        return base
    }

    private static func queryValue(_ name: String, in request: URLRequest) -> String? {
        guard let url = request.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return nil
        }
        return items.first(where: { $0.name == name })?.value
    }

    private static func term(from request: URLRequest) -> String? {
        queryValue("term", in: request)
    }

    // MARK: Normalization

    func testNormalizeAppliesNFKCTrimsCollapsesWhitespaceAndLowercases() {
        XCTAssertEqual(ITunesCatalog.normalize("  Ｔｉｃｋｉｎｇ \t\n  Away  "), "ticking away")
        XCTAssertEqual(ITunesCatalog.normalize("Cafe\u{301}"), "café")
        XCTAssertEqual(ITunesCatalog.normalize("A\u{00A0}B"), "a b")
        XCTAssertEqual(ITunesCatalog.normalize(""), "")
        XCTAssertEqual(ITunesCatalog.normalize("   \n\t "), "")
    }

    func testStripEditionSuffixRemovesTrailingEPAndSingle() {
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Ticking Away - Single"), "ticking away")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album - EP"), "some album")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album - single"), "some album")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album  -  EP"), "some album")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album"), "some album")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album - E.P."), "some album - e.p.")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album - Live"), "some album - live")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix("Some Album (Deluxe Edition) - EP"), "some album (deluxe edition)")
        XCTAssertEqual(ITunesCatalog.stripEditionSuffix(""), "")
    }

    func testStrippingTrailingParenthetical() {
        XCTAssertEqual(ITunesCatalog.strippingTrailingParenthetical("Ticking Away (Deluxe Edition)"), "Ticking Away")
        XCTAssertEqual(ITunesCatalog.strippingTrailingParenthetical("  Album (Deluxe) (Remastered) "), "Album")
        XCTAssertEqual(ITunesCatalog.strippingTrailingParenthetical("Album （Deluxe Edition）"), "Album")
        XCTAssertNil(ITunesCatalog.strippingTrailingParenthetical("Ticking Away"))
        XCTAssertNil(ITunesCatalog.strippingTrailingParenthetical("Ticking Away (Live"))
        XCTAssertNil(ITunesCatalog.strippingTrailingParenthetical("(Deluxe Edition)"))
        XCTAssertNil(ITunesCatalog.strippingTrailingParenthetical("(What's the Story) Morning Glory?"))
        XCTAssertNil(ITunesCatalog.strippingTrailingParenthetical(""))
    }

    func testSearchArtistPrefersAlbumArtistAndFallsBackToArtist() {
        var np = tickingAway()
        np.albumArtist = "  Album Artist  "
        XCTAssertEqual(ITunesCatalog.searchArtist(for: np), "Album Artist")
        np.albumArtist = "   "
        XCTAssertEqual(ITunesCatalog.searchArtist(for: np), "VALORANT Music, Grabbitz & bbno$")
        np.artist = "  Track Artist "
        XCTAssertEqual(ITunesCatalog.searchArtist(for: np), "Track Artist")
    }

    func testSearchTermForEachMode() {
        var np = tickingAway()
        XCTAssertEqual(ITunesCatalog.searchTerm(for: np, mode: .artistAlbum), "VALORANT Music, Grabbitz & bbno$ Ticking Away - Single")
        XCTAssertEqual(ITunesCatalog.searchTerm(for: np, mode: .artistTrack), "Ticking Away VALORANT Music, Grabbitz & bbno$")
        XCTAssertEqual(ITunesCatalog.searchTerm(for: np, mode: .trackOnly), "Ticking Away")

        np.albumArtist = "Album Artist"
        XCTAssertEqual(ITunesCatalog.searchTerm(for: np, mode: .artistAlbum), "Album Artist Ticking Away - Single")
        XCTAssertEqual(ITunesCatalog.searchTerm(for: np, mode: .artistTrack), "Ticking Away Album Artist")

        let fullwidth = NowPlaying(title: "  Ｔｉｃｋｉｎｇ Away ", artist: " Artist ", album: " Album ")
        XCTAssertEqual(ITunesCatalog.searchTerm(for: fullwidth, mode: .artistAlbum), "Artist Album")
        XCTAssertEqual(ITunesCatalog.searchTerm(for: fullwidth, mode: .artistTrack), "Ticking Away Artist")
        XCTAssertEqual(ITunesCatalog.searchTerm(for: fullwidth, mode: .trackOnly), "Ticking Away")
    }

    func testSearchURLBuildsExpectedQuery() throws {
        let url = try XCTUnwrap(ITunesCatalog.searchURL(term: "Rock & Roll 1+1", country: "JP"))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "itunes.apple.com")
        XCTAssertEqual(url.path, "/search")
        XCTAssertTrue(url.absoluteString.contains("term=Rock%20%26%20Roll%201%2B1"), url.absoluteString)

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "media" })?.value, "music")
        XCTAssertEqual(items.first(where: { $0.name == "entity" })?.value, "song")
        XCTAssertEqual(items.first(where: { $0.name == "term" })?.value, "Rock & Roll 1+1")
        XCTAssertEqual(items.first(where: { $0.name == "country" })?.value, "JP")
    }

    // MARK: Predicates

    func testDurationMatches() {
        XCTAssertTrue(ITunesCatalog.durationMatches(205.27, 205_271))
        XCTAssertTrue(ITunesCatalog.durationMatches(205.27, 200_272)) // 4.998s apart
        XCTAssertTrue(ITunesCatalog.durationMatches(200, 205_000)) // exactly 5s apart
        XCTAssertFalse(ITunesCatalog.durationMatches(200, 205_001)) // just over 5s apart
        XCTAssertFalse(ITunesCatalog.durationMatches(205.27, 235_000))
        // Unknown durations on either side are tolerated.
        XCTAssertTrue(ITunesCatalog.durationMatches(0, 205_271))
        XCTAssertTrue(ITunesCatalog.durationMatches(-1, 205_271))
        XCTAssertTrue(ITunesCatalog.durationMatches(205.27, nil))
        XCTAssertTrue(ITunesCatalog.durationMatches(205.27, 0))
        XCTAssertTrue(ITunesCatalog.durationMatches(0, nil))
    }

    func testTrackMatchesRequiresNormalizedTitleAndDuration() {
        let np = tickingAway()
        XCTAssertTrue(ITunesCatalog.trackMatches(nowPlaying: np, result: makeResult()))
        XCTAssertTrue(ITunesCatalog.trackMatches(nowPlaying: np, result: makeResult(trackName: "  ＴＩＣＫＩＮＧ   AWAY ")))
        XCTAssertFalse(ITunesCatalog.trackMatches(nowPlaying: np, result: makeResult(trackName: "Ticking Away (Live)")))
        XCTAssertFalse(ITunesCatalog.trackMatches(nowPlaying: np, result: makeResult(trackName: nil)))
        XCTAssertFalse(ITunesCatalog.trackMatches(nowPlaying: np, result: makeResult(trackTimeMillis: 240_000)))
        XCTAssertTrue(ITunesCatalog.trackMatches(nowPlaying: np, result: makeResult(trackTimeMillis: nil)))
        XCTAssertFalse(ITunesCatalog.trackMatches(nowPlaying: tickingAway(title: ""), result: makeResult(trackName: "")))
    }

    func testAlbumMatchesNormalizesAndStripsEditionSuffix() {
        let np = tickingAway()
        XCTAssertTrue(ITunesCatalog.albumMatches(nowPlaying: np, result: makeResult(collectionName: "Ticking Away - Single")))
        XCTAssertTrue(ITunesCatalog.albumMatches(nowPlaying: np, result: makeResult(collectionName: "Ticking Away - EP")))
        XCTAssertTrue(ITunesCatalog.albumMatches(nowPlaying: np, result: makeResult(collectionName: "Ｔｉｃｋｉｎｇ  Away")))
        XCTAssertFalse(ITunesCatalog.albumMatches(nowPlaying: np, result: makeResult(collectionName: "VALORANT Sounds, Vol. 1")))
        XCTAssertFalse(ITunesCatalog.albumMatches(nowPlaying: np, result: makeResult(collectionName: nil)))
        // Empty album metadata on the playing track matches any album; artist-album mode is skipped.
        XCTAssertTrue(ITunesCatalog.albumMatches(nowPlaying: tickingAway(album: ""), result: makeResult(collectionName: "Anything")))
    }

    // MARK: URL helpers

    func testUpgradeArtworkURL() {
        XCTAssertEqual(ITunesCatalog.upgradeArtworkURL(Sample.artwork100), Sample.artwork600)
        XCTAssertEqual(ITunesCatalog.upgradeArtworkURL("https://example.com/art/100x100.png"), "https://example.com/art/600x600.png")
        XCTAssertEqual(ITunesCatalog.upgradeArtworkURL("https://example.com/art/600x600bb.jpg"), "https://example.com/art/600x600bb.jpg")
        XCTAssertEqual(ITunesCatalog.upgradeArtworkURL("https://example.com/art/no-size.jpg"), "https://example.com/art/no-size.jpg")
        XCTAssertEqual(ITunesCatalog.upgradeArtworkURL("  https://example.com/art/100x100bb.jpg  "), "https://example.com/art/600x600bb.jpg")
        XCTAssertNil(ITunesCatalog.upgradeArtworkURL(nil))
        XCTAssertNil(ITunesCatalog.upgradeArtworkURL(""))
        XCTAssertNil(ITunesCatalog.upgradeArtworkURL("   "))
        XCTAssertNil(ITunesCatalog.upgradeArtworkURL("http://example.com/art/100x100bb.jpg"))
        XCTAssertNil(ITunesCatalog.upgradeArtworkURL("not a url/100x100bb.jpg"))
        let tooLong = "https://example.com/" + String(repeating: "a", count: 500) + "/100x100bb.jpg"
        XCTAssertNil(ITunesCatalog.upgradeArtworkURL(tooLong))
    }

    func testValidHTTPSURLEnforcesSchemeLengthAndHost() {
        let url = "https://music.apple.com/us/album/ticking-away/1833385237"
        XCTAssertEqual(ITunesCatalog.validHTTPSURL(url, maxLength: 256), url)
        XCTAssertEqual(ITunesCatalog.validHTTPSURL("  \(url)  ", maxLength: 256), url)
        XCTAssertEqual(ITunesCatalog.validHTTPSURL(url, maxLength: url.count), url)
        XCTAssertNil(ITunesCatalog.validHTTPSURL(url, maxLength: url.count - 1))
        XCTAssertNil(ITunesCatalog.validHTTPSURL("http://music.apple.com/us/album/ticking-away/1833385237", maxLength: 256))
        XCTAssertNil(ITunesCatalog.validHTTPSURL("ftp://music.apple.com/us/album/ticking-away/1833385237", maxLength: 256))
        XCTAssertNil(ITunesCatalog.validHTTPSURL("https://", maxLength: 256))
        XCTAssertNil(ITunesCatalog.validHTTPSURL("not a url", maxLength: 256))
        XCTAssertNil(ITunesCatalog.validHTTPSURL("", maxLength: 256))
        XCTAssertNil(ITunesCatalog.validHTTPSURL(nil, maxLength: 256))
    }

    func testStrippingTrackItemRemovesOnlyTrackID() {
        XCTAssertEqual(
            ITunesCatalog.strippingTrackItem(from: "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238&uo=4"),
            "https://music.apple.com/us/album/ticking-away/1833385237?uo=4"
        )
        XCTAssertEqual(
            ITunesCatalog.strippingTrackItem(from: "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238"),
            "https://music.apple.com/us/album/ticking-away/1833385237"
        )
        XCTAssertEqual(
            ITunesCatalog.strippingTrackItem(from: "https://music.apple.com/us/album/ticking-away/1833385237"),
            "https://music.apple.com/us/album/ticking-away/1833385237"
        )
        XCTAssertNil(ITunesCatalog.strippingTrackItem(from: nil))
        XCTAssertNil(ITunesCatalog.strippingTrackItem(from: "   "))
    }

    // MARK: artist-album mode

    func testArtistAlbumModeReturnsExactTrackMatch() {
        let cover = makeResult(
            artistName: "Some Cover Band",
            collectionId: 99,
            artworkUrl100: "https://example.com/cover/100x100bb.jpg"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [cover, makeResult()], mode: .artistAlbum)
        XCTAssertEqual(
            artwork,
            ResolvedArtwork(
                imageURL: Sample.artwork600,
                trackViewURL: Sample.trackView,
                artistViewURL: Sample.artistView,
                collectionViewURL: Sample.collectionView
            )
        )
    }

    func testArtistAlbumModePrefersExactTrackAmongAlbumHits() {
        let otherTrack = makeResult(
            trackName: "Another Song",
            trackTimeMillis: 190_000,
            artworkUrl100: "https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/other/100x100bb.jpg",
            collectionViewUrl: "https://music.apple.com/us/album/ticking-away/1833385237?i=1111111111&uo=4",
            trackViewUrl: "https://music.apple.com/us/album/ticking-away/1833385237?i=1111111111&uo=4"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [otherTrack, makeResult()], mode: .artistAlbum)
        // Artwork and track-specific links come from the exact hit, not the first album hit.
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.trackView)
        XCTAssertEqual(artwork?.collectionViewURL, Sample.collectionView)
    }

    func testArtistAlbumModeReturnsAlbumLevelMatchWithTrackIDStripped() {
        let otherTrack = makeResult(
            trackName: "Another Song",
            trackTimeMillis: 190_000,
            collectionViewUrl: "https://music.apple.com/us/album/ticking-away/1833385237?i=9999999999&uo=4",
            trackViewUrl: "https://music.apple.com/us/album/ticking-away/1833385237?i=9999999999&uo=4"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [otherTrack], mode: .artistAlbum)
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.albumURL)
        XCTAssertEqual(artwork?.collectionViewURL, Sample.albumURL)
        XCTAssertEqual(artwork?.artistViewURL, Sample.artistView)
        XCTAssertFalse(artwork?.trackViewURL?.contains("i=") ?? true)
    }

    func testArtistAlbumModeAlbumLevelFallsBackToStrippedTrackViewURL() {
        let otherTrack = makeResult(
            trackName: "Another Song",
            collectionViewUrl: nil,
            trackViewUrl: "https://music.apple.com/us/album/ticking-away/1833385237?i=9999999999"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [otherTrack], mode: .artistAlbum)
        XCTAssertEqual(artwork?.trackViewURL, Sample.strippedAlbumURL)
        XCTAssertEqual(artwork?.collectionViewURL, Sample.strippedAlbumURL)
    }

    func testArtistAlbumModeRejectsWrongArtist() {
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(artistName: "The Cover Band")], mode: .artistAlbum))
        // A missing artist name cannot contain the search artist either.
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(artistName: nil)], mode: .artistAlbum))
    }

    func testArtistAlbumModeUsesAlbumArtistForArtistFilter() {
        // Track artist is a featured performer; the album artist is what identifies the release.
        let albumArtistMatches = NowPlaying(
            title: "Ticking Away",
            artist: "bbno$",
            album: "Ticking Away - Single",
            albumArtist: "VALORANT Music, Grabbitz & bbno$",
            duration: 205.27
        )
        XCTAssertEqual(
            ITunesCatalog.match(nowPlaying: albumArtistMatches, results: [makeResult()], mode: .artistAlbum)?.imageURL,
            Sample.artwork600
        )

        // When albumArtist is set, the track artist is not used for the filter.
        let albumArtistMismatch = NowPlaying(
            title: "Ticking Away",
            artist: "VALORANT Music, Grabbitz & bbno$",
            album: "Ticking Away - Single",
            albumArtist: "Different Album Artist",
            duration: 205.27
        )
        XCTAssertNil(ITunesCatalog.match(nowPlaying: albumArtistMismatch, results: [makeResult()], mode: .artistAlbum))
    }

    func testArtistAlbumModeRejectsAmbiguousCollections() {
        let single = makeResult(trackName: "Another Song", collectionId: 111, collectionName: "Ticking Away - Single")
        let compilation = makeResult(trackName: "Another Song", collectionId: 222, collectionName: "Ticking Away - Single")
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [single, compilation], mode: .artistAlbum))
    }

    func testArtistAlbumModeRejectsAmbiguousCollectionsEvenWithExactTrack() {
        let exact = makeResult(collectionId: 111)
        let other = makeResult(trackName: "Another Song", collectionId: 222)
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [exact, other], mode: .artistAlbum))
    }

    func testArtistAlbumModeRejectsMissingCollectionIDsWhenMultipleHits() {
        let first = makeResult(trackName: "Another Song", collectionId: nil)
        let second = makeResult(trackName: "Another Song", collectionId: nil)
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [first, second], mode: .artistAlbum))
        // A single hit without a collection id is not ambiguous.
        XCTAssertNotNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [first], mode: .artistAlbum))
    }

    func testArtistAlbumModeIsSkippedWhenAlbumIsEmpty() {
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(album: ""), results: [makeResult()], mode: .artistAlbum))
    }

    // MARK: artist-track / track-only modes

    func testArtistTrackModeRequiresAlbumAndTrackMatch() {
        let wrongAlbum = makeResult(collectionName: "Some Other Album")
        let wrongTitle = makeResult(trackName: "Different Song")
        let artwork = ITunesCatalog.match(
            nowPlaying: tickingAway(),
            results: [wrongAlbum, wrongTitle, makeResult()],
            mode: .artistTrack
        )
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.trackView)
        XCTAssertEqual(artwork?.collectionViewURL, Sample.collectionView)
    }

    func testArtistTrackModeRejectsCoverWithDifferentDuration() {
        // Same title and album name, but 30 seconds off: a cover / karaoke version.
        let cover = makeResult(
            trackTimeMillis: 235_000,
            artistName: "Karaoke Hits",
            artworkUrl100: "https://example.com/karaoke/100x100bb.jpg"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [cover, makeResult()], mode: .artistTrack)
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.trackView)
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [cover], mode: .artistTrack))
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [cover], mode: .trackOnly))
    }

    func testArtistTrackModeToleratesMissingDurations() {
        let missingAPIDuration = makeResult(trackTimeMillis: nil)
        XCTAssertEqual(
            ITunesCatalog.match(nowPlaying: tickingAway(), results: [missingAPIDuration], mode: .artistTrack)?.imageURL,
            Sample.artwork600
        )
        XCTAssertEqual(
            ITunesCatalog.match(nowPlaying: tickingAway(duration: 0), results: [makeResult()], mode: .artistTrack)?.imageURL,
            Sample.artwork600
        )
    }

    func testTrackOnlyModeAcceptsFirstAlbumAndTrackMatch() {
        let wrongDuration = makeResult(trackTimeMillis: 150_000, artistName: "Other Artist")
        let wrongAlbum = makeResult(collectionName: "Different Album")
        let matchBySomeoneElse = makeResult(artistName: "Some Other Artist")
        let secondMatch = makeResult(artistName: "Yet Another Artist", artworkUrl100: "https://example.com/second/100x100bb.jpg")
        let artwork = ITunesCatalog.match(
            nowPlaying: tickingAway(),
            results: [wrongDuration, wrongAlbum, matchBySomeoneElse, secondMatch],
            mode: .trackOnly
        )
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.trackView)
    }

    func testTrackOnlyModeTreatsEmptyAlbumAsWildcard() {
        let np = tickingAway(album: "")
        XCTAssertEqual(
            ITunesCatalog.match(nowPlaying: np, results: [makeResult()], mode: .trackOnly)?.imageURL,
            Sample.artwork600
        )
        // Title and duration still have to match.
        XCTAssertNil(ITunesCatalog.match(nowPlaying: np, results: [makeResult(trackName: "Other")], mode: .trackOnly))
    }

    // MARK: Artwork and link validation

    func testMatchRejectsMissingOrInvalidArtworkURL() {
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(artworkUrl100: nil)], mode: .artistAlbum))
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(artworkUrl100: "")], mode: .artistAlbum))
        XCTAssertNil(ITunesCatalog.match(
            nowPlaying: tickingAway(),
            results: [makeResult(artworkUrl100: "http://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg")],
            mode: .artistAlbum
        ))
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(artworkUrl100: "not a url")], mode: .artistAlbum))
        let tooLong = "https://is1-ssl.mzstatic.com/" + String(repeating: "a", count: 500) + "/100x100bb.jpg"
        XCTAssertNil(ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(artworkUrl100: tooLong)], mode: .artistAlbum))
    }

    func testMatchValidatesAndFallsBackLinks() {
        // Invalid track link falls back to the collection link; invalid artist link is dropped.
        let result = makeResult(
            artistViewUrl: "http://music.apple.com/us/artist/x/1",
            trackViewUrl: "http://music.apple.com/us/album/ticking-away/1833385237?i=1833385238"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [result], mode: .artistTrack)
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertNil(artwork?.artistViewURL)
        XCTAssertEqual(artwork?.trackViewURL, Sample.collectionView)
        XCTAssertEqual(artwork?.collectionViewURL, Sample.collectionView)
    }

    func testMatchUsesCollectionViewURLWhenTrackViewURLMissing() {
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [makeResult(trackViewUrl: nil)], mode: .artistTrack)
        XCTAssertEqual(artwork?.trackViewURL, Sample.collectionView)
        XCTAssertEqual(artwork?.collectionViewURL, Sample.collectionView)
    }

    func testMatchDropsOversizedLinks() {
        let longTail = String(repeating: "x", count: 230)
        let oversized = "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238&token=\(longTail)"
        XCTAssertGreaterThan(oversized.count, 256)
        let result = makeResult(
            artistViewUrl: oversized,
            collectionViewUrl: oversized,
            trackViewUrl: "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238"
        )
        let artwork = ITunesCatalog.match(nowPlaying: tickingAway(), results: [result], mode: .artistTrack)
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertNil(artwork?.artistViewURL)
        XCTAssertNil(artwork?.collectionViewURL)
        XCTAssertEqual(artwork?.trackViewURL, "https://music.apple.com/us/album/ticking-away/1833385237?i=1833385238")

        // Artwork is still usable when every link is missing or invalid.
        let linksGone = makeResult(artistViewUrl: nil, collectionViewUrl: nil, trackViewUrl: nil)
        let bare = ITunesCatalog.match(nowPlaying: tickingAway(), results: [linksGone], mode: .artistTrack)
        XCTAssertEqual(bare?.imageURL, Sample.artwork600)
        XCTAssertNil(bare?.trackViewURL)
        XCTAssertNil(bare?.collectionViewURL)
        XCTAssertNil(bare?.artistViewURL)
    }

    // MARK: Decoding and cache keys

    func testDecodesResponseWithMissingAndNullFields() throws {
        let json = """
        {"resultCount": 2, "results": [
            {"trackName": "Only A Title"},
            {"trackName": null, "trackTimeMillis": "oops", "artistName": "Artist", "collectionId": 42,
             "collectionName": "Album", "artworkUrl100": "https://example.com/100x100bb.jpg", "trackViewUrl": null}
        ]}
        """
        let response = try JSONDecoder().decode(ITunesCatalog.ITunesSearchResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.resultCount, 2)
        XCTAssertEqual(response.results?.count, 2)

        let first = try XCTUnwrap(response.results?.first)
        XCTAssertEqual(first.trackName, "Only A Title")
        XCTAssertNil(first.trackTimeMillis)
        XCTAssertNil(first.artistName)
        XCTAssertNil(first.collectionId)
        XCTAssertNil(first.collectionName)
        XCTAssertNil(first.artworkUrl100)
        XCTAssertNil(first.artistViewUrl)
        XCTAssertNil(first.collectionViewUrl)
        XCTAssertNil(first.trackViewUrl)

        let second = try XCTUnwrap(response.results?.last)
        XCTAssertNil(second.trackName)
        XCTAssertNil(second.trackTimeMillis) // an unexpected type is ignored instead of failing the payload
        XCTAssertEqual(second.artistName, "Artist")
        XCTAssertEqual(second.collectionId, 42)
        XCTAssertEqual(second.collectionName, "Album")
        XCTAssertNil(second.trackViewUrl)

        let empty = try JSONDecoder().decode(ITunesCatalog.ITunesSearchResponse.self, from: Data("{\"resultCount\":0}".utf8))
        XCTAssertEqual(empty.resultCount, 0)
        XCTAssertNil(empty.results)
    }

    func testCacheKeyUsesTrackIDOrNormalizedMetadata() {
        XCTAssertEqual(ITunesCatalog.cacheKey(for: tickingAway(trackID: "ABC-123")), "appleMusic:ABC-123")
        XCTAssertEqual(ITunesCatalog.cacheKey(for: tickingAway(trackID: "  ABC-123  ")), "appleMusic:ABC-123")
        XCTAssertEqual(
            ITunesCatalog.cacheKey(for: tickingAway(trackID: "   ")),
            "appleMusic:ticking away|valorant music, grabbitz & bbno$|ticking away - single"
        )
        let messy = NowPlaying(
            title: "  Ｔｉｃｋｉｎｇ   Away ",
            artist: " VALORANT  Music ",
            album: " Ticking Away - Single ",
            trackID: ""
        )
        XCTAssertEqual(ITunesCatalog.cacheKey(for: messy), "appleMusic:ticking away|valorant music|ticking away - single")
    }

    // MARK: Full lookup flow (mock URLProtocol)

    func testMatchForTrackUsesArtistAlbumQueryAndDecodesResponse() async throws {
        CatalogStubURLProtocol.install { _ in
            .json(self.searchJSON([self.jsonResult()]))
        }
        let catalog = makeCatalog(storefronts: ["US", "JP", "KR"])
        let artwork = await catalog.match(for: tickingAway(trackID: "TRACK-1"))

        XCTAssertEqual(
            artwork,
            ResolvedArtwork(
                imageURL: Sample.artwork600,
                trackViewURL: Sample.trackView,
                artistViewURL: Sample.artistView,
                collectionViewURL: Sample.collectionView
            )
        )

        let requests = CatalogStubURLProtocol.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.host, "itunes.apple.com")
        XCTAssertEqual(request.url?.path, "/search")
        XCTAssertEqual(Self.queryValue("media", in: request), "music")
        XCTAssertEqual(Self.queryValue("entity", in: request), "song")
        XCTAssertEqual(Self.queryValue("country", in: request), "US")
        XCTAssertEqual(Self.queryValue("term", in: request), "VALORANT Music, Grabbitz & bbno$ Ticking Away - Single")
    }

    func testMatchFallsBackToArtistTrackModeWhenAlbumSearchIsEmpty() async {
        CatalogStubURLProtocol.install { request in
            if Self.term(from: request) == "Ticking Away VALORANT Music, Grabbitz & bbno$" {
                return .json(self.searchJSON([self.jsonResult()]))
            }
            return .json(self.searchJSON([]))
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.trackView)
        XCTAssertEqual(CatalogStubURLProtocol.requests.compactMap(Self.term(from:)), [
            "VALORANT Music, Grabbitz & bbno$ Ticking Away - Single",
            "Ticking Away VALORANT Music, Grabbitz & bbno$",
        ])
    }

    func testMatchFallsBackToTrackOnlyModeWhenEarlierModesMiss() async {
        CatalogStubURLProtocol.install { request in
            if Self.term(from: request) == "Ticking Away" {
                return .json(self.searchJSON([self.jsonResult()]))
            }
            return .json(self.searchJSON([]))
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(CatalogStubURLProtocol.requests.compactMap(Self.term(from:)), [
            "VALORANT Music, Grabbitz & bbno$ Ticking Away - Single",
            "Ticking Away VALORANT Music, Grabbitz & bbno$",
            "Ticking Away",
        ])
    }

    func testStorefrontsAreTriedInOrderAndNormalized() async {
        CatalogStubURLProtocol.install { request in
            if Self.queryValue("country", in: request) == "US" {
                return .json(self.searchJSON([self.jsonResult()]))
            }
            return .json(self.searchJSON([]))
        }
        let catalog = makeCatalog(storefronts: [" jp ", "us", "JP", "", "  "])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertNotNil(artwork)
        XCTAssertEqual(
            CatalogStubURLProtocol.requests.compactMap { Self.queryValue("country", in: $0) },
            ["JP", "US"]
        )
    }

    func testRetriesAfter404ThenSucceeds() async {
        var attempts = 0
        CatalogStubURLProtocol.install { _ in
            attempts += 1
            if attempts == 1 { return .json("Not Found", status: 404) }
            return .json(self.searchJSON([self.jsonResult()]))
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(attempts, 2)
        let requests = CatalogStubURLProtocol.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.url, requests.last?.url)
    }

    func testRetriesAfterTransportErrorThenSucceeds() async {
        var attempts = 0
        CatalogStubURLProtocol.install { _ in
            attempts += 1
            if attempts == 1 { return .failure(URLError(.timedOut)) }
            return .json(self.searchJSON([self.jsonResult()]))
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(attempts, 2)
    }

    func testExhaustedHTTPFailuresAbortLookup() async {
        CatalogStubURLProtocol.install { _ in .json("Server Error", status: 500) }
        let catalog = makeCatalog(storefronts: ["US", "JP"])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertNil(artwork)
        // 3 attempts per storefront, then the lookup stops instead of trying looser modes.
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 6)
    }

    func testHTTPFailureOnOneStorefrontContinuesWithNext() async {
        CatalogStubURLProtocol.install { request in
            if Self.queryValue("country", in: request) == "US" {
                return .json("Service Unavailable", status: 503)
            }
            return .json(self.searchJSON([self.jsonResult()]))
        }
        let catalog = makeCatalog(storefronts: ["US", "JP"])
        let artwork = await catalog.match(for: tickingAway())

        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(
            CatalogStubURLProtocol.requests.compactMap { Self.queryValue("country", in: $0) },
            ["US", "US", "US", "JP"]
        )
    }

    func testNetworkFailureReturnsNilAndIsNotCached() async {
        CatalogStubURLProtocol.install { _ in .failure(URLError(.notConnectedToInternet)) }
        let catalog = makeCatalog(storefronts: ["US", "JP", "KR"])
        let np = tickingAway(trackID: "TRACK-OFFLINE")

        let offline = await catalog.match(for: np)
        XCTAssertNil(offline)
        // 3 attempts against the first storefront, then the lookup gives up on the dead network.
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheFileURL().path))

        // The failure was transient, so it was not cached as a miss: the next call hits the network.
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let online = await catalog.match(for: np)
        XCTAssertEqual(online?.imageURL, Sample.artwork600)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)
    }

    func testPositiveResultIsCachedInMemoryAndOnDisk() async throws {
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "TRACK-1")

        let first = await catalog.match(for: np)
        XCTAssertNotNil(first)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)

        // Second call is served from memory.
        let second = await catalog.match(for: np)
        XCTAssertEqual(second, first)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)

        // A fresh instance with the same cache directory is served from disk.
        let reloaded = makeCatalog(storefronts: ["US"])
        let third = await reloaded.match(for: np)
        XCTAssertEqual(third, first)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)

        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFileURL().path))
        let entries = try readCacheFile()
        XCTAssertEqual(entries["US|appleMusic:TRACK-1"]?.artwork, first)
        XCTAssertEqual(
            entries["US|appleMusic:TRACK-1"]?.expiresAt.timeIntervalSinceNow ?? 0,
            ITunesCatalog.positiveCacheTTL,
            accuracy: 10
        )
    }

    func testCacheFallsBackToMetadataKeyWhenTrackIDIsEmpty() async {
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "")

        _ = await catalog.match(for: np)
        // Same track with different whitespace/case in metadata maps to the same cache key.
        let variant = NowPlaying(
            title: "  TICKING   away ",
            artist: "valorant music, grabbitz & bbno$",
            album: "Ticking Away - Single",
            duration: 205.27
        )
        let cached = await catalog.match(for: variant)
        XCTAssertNotNil(cached)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)

        let entries = try? readCacheFile()
        XCTAssertNotNil(entries?["US|appleMusic:ticking away|valorant music, grabbitz & bbno$|ticking away - single"])
    }

    func testMissIsCachedForOneHour() async throws {
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "MISS-TRACK")

        let first = await catalog.match(for: np)
        XCTAssertNil(first)
        // artist-album, artist-track and track-only were all queried once.
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 3)

        let second = await catalog.match(for: np)
        XCTAssertNil(second)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 3)

        // The miss survives a restart.
        let reloaded = makeCatalog(storefronts: ["US"])
        let third = await reloaded.match(for: np)
        XCTAssertNil(third)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 3)

        let entries = try readCacheFile()
        XCTAssertNotNil(entries["US|appleMusic:MISS-TRACK"])
        XCTAssertNil(entries["US|appleMusic:MISS-TRACK"]?.artwork)
        XCTAssertEqual(
            entries["US|appleMusic:MISS-TRACK"]?.expiresAt.timeIntervalSinceNow ?? 0,
            ITunesCatalog.negativeCacheTTL,
            accuracy: 10
        )
    }

    func testClearCacheForcesNewRequestAndDeletesFile() async {
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "TRACK-1")

        _ = await catalog.match(for: np)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFileURL().path))

        await catalog.clearCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheFileURL().path))

        let again = await catalog.match(for: np)
        XCTAssertNotNil(again)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFileURL().path))
    }

    func testExpiredCacheEntryTriggersNewLookup() async throws {
        let stale = ResolvedArtwork(imageURL: "https://example.com/stale-600x600bb.jpg")
        let expired = ITunesCatalog.CacheEntry(artwork: stale, expiresAt: Date().addingTimeInterval(-60))
        let data = try JSONEncoder().encode(["US|appleMusic:TRACK-OLD": expired])
        try data.write(to: cacheFileURL(), options: .atomic)

        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let artwork = await catalog.match(for: tickingAway(trackID: "TRACK-OLD"))

        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)
        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertNotEqual(artwork, stale)
    }

    func testValidCacheEntryIsServedFromDiskWithoutNetwork() async throws {
        let cached = ResolvedArtwork(imageURL: "https://example.com/cached-600x600bb.jpg", trackViewURL: "https://music.apple.com/us/album/x/1")
        let entry = ITunesCatalog.CacheEntry(artwork: cached, expiresAt: Date().addingTimeInterval(3600))
        let data = try JSONEncoder().encode(["US|appleMusic:TRACK-NEW": entry])
        try data.write(to: cacheFileURL(), options: .atomic)

        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let artwork = await catalog.match(for: tickingAway(trackID: "TRACK-NEW"))

        XCTAssertEqual(artwork, cached)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 0)
    }

    func testUpdateStorefrontsScopesCachedResultsToRegion() async {
        CatalogStubURLProtocol.install { request in
            let country = Self.queryValue("country", in: request)
            if country == "US" || country == "GB" {
                return .json(self.searchJSON([self.jsonResult()]))
            }
            return .json(self.searchJSON([]))
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let trackA = tickingAway(trackID: "TRACK-A")
        let trackB = tickingAway(trackID: "TRACK-B")

        let first = await catalog.match(for: trackA)
        XCTAssertNotNil(first)
        XCTAssertEqual(CatalogStubURLProtocol.requests.compactMap { Self.queryValue("country", in: $0) }, ["US"])

        await catalog.updateStorefronts(["kr", " ", "KR", "gb"])
        // The current track needs links for the new region too.
        let refreshed = await catalog.match(for: trackA)
        XCTAssertEqual(refreshed, first)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 3)

        // A new track uses the updated storefronts: KR first (no result), then GB (match).
        let second = await catalog.match(for: trackB)
        XCTAssertNotNil(second)
        XCTAssertEqual(
            CatalogStubURLProtocol.requests.compactMap { Self.queryValue("country", in: $0) },
            ["US", "KR", "GB", "KR", "GB"]
        )
        await catalog.updateStorefronts(["US"])
        _ = await catalog.match(for: trackA)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 5, "Returning to a region should reuse its match")
    }

    func testCacheCapacityPrunesExpiredAndOldestEntries() {
        let now = Date(timeIntervalSince1970: 200)
        var cache = [String: ITunesCatalog.CacheEntry]()
        for i in 0...(ITunesCatalog.maxCacheEntries + 50) {
            cache[String(i)] = .init(artwork: nil, expiresAt: now.addingTimeInterval(Double(i)))
        }
        let valid = ITunesCatalog.pruned(cache, now: now)
        XCTAssertLessThanOrEqual(valid.count, ITunesCatalog.maxCacheEntries)
        XCTAssertNil(valid["0"])
        XCTAssertNil(valid["1"])
        XCTAssertNotNil(valid[String(ITunesCatalog.maxCacheEntries + 50)])
    }

    func testUpdateStorefrontsFallsBackToDefaultsWhenEmpty() async {
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let catalog = makeCatalog(storefronts: ["US"])
        await catalog.updateStorefronts(["", "   "])
        let artwork = await catalog.match(for: tickingAway(trackID: "TRACK-DEFAULT"))
        XCTAssertNotNil(artwork)
        XCTAssertEqual(CatalogStubURLProtocol.requests.compactMap { Self.queryValue("country", in: $0) }, ["US"])
    }

    func testParentheticalAlbumSuffixIsRetriedOnce() async {
        CatalogStubURLProtocol.install { request in
            if Self.term(from: request) == "VALORANT Music, Grabbitz & bbno$ Ticking Away" {
                return .json(self.searchJSON([self.jsonResult()]))
            }
            return .json(self.searchJSON([]))
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "DELUXE-1", album: "Ticking Away (Deluxe Edition)")

        let artwork = await catalog.match(for: np)

        XCTAssertEqual(artwork?.imageURL, Sample.artwork600)
        XCTAssertEqual(artwork?.trackViewURL, Sample.trackView)
        XCTAssertEqual(CatalogStubURLProtocol.requests.compactMap(Self.term(from:)), [
            "VALORANT Music, Grabbitz & bbno$ Ticking Away (Deluxe Edition)", // artist-album, first pass
            "Ticking Away VALORANT Music, Grabbitz & bbno$", // artist-track, first pass
            "Ticking Away", // track-only, first pass
            "VALORANT Music, Grabbitz & bbno$ Ticking Away", // artist-album, retry without the suffix
        ])
    }

    func testParentheticalAlbumRetryHappensAtMostOnce() async {
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([])) }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "NESTED-1", album: "Ticking Away (Deluxe (Edition))")

        let artwork = await catalog.match(for: np)

        XCTAssertNil(artwork)
        // First pass (3 modes) + one retry (3 modes); the stripped album has no trailing suffix.
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 6)
        XCTAssertEqual(CatalogStubURLProtocol.requests.last.flatMap(Self.term(from:)), "Ticking Away")
    }

    func testConcurrentLookupsForSameTrackShareOneRequest() async {
        CatalogStubURLProtocol.install { _ in
            .json(self.searchJSON([self.jsonResult()]), delay: 0.2)
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "TRACK-1")

        async let firstCall = catalog.match(for: np)
        async let secondCall = catalog.match(for: np)
        let first = await firstCall
        let second = await secondCall

        XCTAssertNotNil(first)
        XCTAssertEqual(first, second)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)
    }

    func testCancelledLookupReturnsNilAndIsNotCached() async {
        CatalogStubURLProtocol.install { _ in
            .json(self.searchJSON([self.jsonResult()]), delay: 1.0)
        }
        let catalog = makeCatalog(storefronts: ["US"])
        let np = tickingAway(trackID: "TRACK-CANCEL")

        let task = Task { await catalog.match(for: np) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        let result = await task.value

        XCTAssertNil(result)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheFileURL().path))

        // Nothing was cached: a fresh lookup hits the network again and succeeds.
        CatalogStubURLProtocol.install { _ in .json(self.searchJSON([self.jsonResult()])) }
        let retried = await catalog.match(for: np)
        XCTAssertNotNil(retried)
        XCTAssertEqual(CatalogStubURLProtocol.requests.count, 1)
    }

    // MARK: Live lookup

    func testLiveLookupForTickingAway() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_NETWORK_TESTS"] == "1",
                          "Live catalog and artwork checks are opt-in")
        let catalog = ITunesCatalog(cacheDirectory: tempDirectory)
        let nowPlaying = NowPlaying(
            title: "Ticking Away",
            artist: "VALORANT Music, Grabbitz & bbno$",
            album: "Ticking Away - Single",
            albumArtist: "",
            duration: 205.27
        )

        let artwork = await catalog.match(for: nowPlaying)
        guard let artwork else {
            // Distinguish "offline" from "the API returned no match" so offline runs are skipped.
            if await !Self.isNetworkAvailable() {
                throw XCTSkip("Network unavailable; skipping live iTunes catalog lookup.")
            }
            XCTFail("Expected a catalog match for Ticking Away")
            return
        }

        print("Live catalog lookup for Ticking Away: \(artwork)")
        XCTAssertTrue(artwork.imageURL.contains("mzstatic.com"), "imageURL: \(artwork.imageURL)")
        XCTAssertTrue(artwork.imageURL.contains("600x600bb"), "imageURL: \(artwork.imageURL)")
        XCTAssertTrue(artwork.imageURL.hasPrefix("https://"))
        XCTAssertLessThanOrEqual(artwork.imageURL.count, 512)

        let trackViewURL = try XCTUnwrap(artwork.trackViewURL, "Expected an Apple Music track link")
        XCTAssertTrue(trackViewURL.hasPrefix("https://"))
        XCTAssertLessThanOrEqual(trackViewURL.count, 256)
        XCTAssertTrue(trackViewURL.contains("music.apple.com"), "trackViewURL: \(trackViewURL)")

        if let collectionViewURL = artwork.collectionViewURL {
            XCTAssertTrue(collectionViewURL.hasPrefix("https://"))
            XCTAssertLessThanOrEqual(collectionViewURL.count, 256)
        }
        if let artistViewURL = artwork.artistViewURL {
            XCTAssertTrue(artistViewURL.hasPrefix("https://"))
            XCTAssertLessThanOrEqual(artistViewURL.count, 256)
        }
    }

    private static func isNetworkAvailable() async -> Bool {
        guard let url = URL(string: "https://itunes.apple.com/search?media=music&entity=song&term=probe&country=US&limit=1") else {
            return false
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return response is HTTPURLResponse
        } catch {
            return false
        }
    }
}
