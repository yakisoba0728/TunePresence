import XCTest
@testable import TunePresenceCore

final class HTTPBodyLimitTests: XCTestCase {
    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BodyLimitStubProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func request(_ path: String = "https://example.com/data") -> URLRequest {
        URLRequest(url: URL(string: path)!)
    }

    override func setUp() {
        super.setUp()
        BodyLimitStubProtocol.reset()
    }

    func testAlreadyCancelledRequestIsNotStarted() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await HTTPBodyLimit.data(for: request(), session: makeSession(), maxBytes: 1024)
        }
        do {
            try await task.value
            XCTFail("Expected a cancellation error")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testSmallBodyIsReturned() async throws {
        BodyLimitStubProtocol.configure(body: Data("hello".utf8), status: 200, declaredLength: nil)
        let (data, response) = try await HTTPBodyLimit.data(for: request(), session: makeSession(), maxBytes: 1024)
        XCTAssertEqual(data, Data("hello".utf8))
        XCTAssertEqual(response.statusCode, 200)
    }

    func testDeclaredContentLengthAboveLimitFailsFast() async {
        BodyLimitStubProtocol.configure(body: Data(repeating: 0x41, count: 4096), status: 200, declaredLength: 1_000_000)
        do {
            _ = try await HTTPBodyLimit.data(for: request(), session: makeSession(), maxBytes: 1024)
            XCTFail("expected tooLarge")
        } catch {
            XCTAssertEqual(error as? HTTPBodyLimitError, .tooLarge)
        }
    }

    func testStreamedBodyAboveLimitIsRejectedWithoutContentLength() async {
        // No Content-Length header: the cap must still stop the download once the body grows too big.
        BodyLimitStubProtocol.configure(body: Data(repeating: 0x42, count: 64 * 1024), status: 200, declaredLength: nil)
        do {
            _ = try await HTTPBodyLimit.data(for: request(), session: makeSession(), maxBytes: 4096)
            XCTFail("expected tooLarge")
        } catch {
            XCTAssertEqual(error as? HTTPBodyLimitError, .tooLarge)
        }
    }

    func testBackgroundArtworkAllowsOnlyAppleCatalogHosts() {
        XCTAssertTrue(SafeImageDownloader.isAppleArtwork(URL(string: "https://is1-ssl.mzstatic.com/image/thumb/a.jpg")))
        XCTAssertTrue(SafeImageDownloader.isAppleArtwork(URL(string: "https://IS2.MZSTATIC.COM/a.jpg")))
        for value in ["http://is1.mzstatic.com/a.jpg", "https://example.com/a.jpg",
                      "https://notmzstatic.com/a.jpg", "https://is1.mzstatic.com.example.org/a.jpg",
                      "https://is1.mzstatic.com:8080/a.jpg"] {
            XCTAssertFalse(SafeImageDownloader.isAppleArtwork(URL(string: value)), value)
        }
        XCTAssertFalse(SafeImageDownloader.isAppleArtwork(nil))
    }

    func testCoverDownloadEnforcesStreamedLimitAndAcceptsExactSize() async {
        let config = makeSession().configuration
        let body = Data(repeating: 0x31, count: 1024)
        BodyLimitStubProtocol.configure(body: body, status: 200, declaredLength: nil)
        let over = await SafeImageDownloader.download(request(), configuration: config, maxBytes: 1023)
        let exact = await SafeImageDownloader.download(request(), configuration: config, maxBytes: 1024)
        XCTAssertNil(over)
        XCTAssertEqual(exact, body)
    }

    func testCoverDownloadRejectsLargeHeaderEmptyBodyAndErrors() async {
        let config = makeSession().configuration
        for (status, body, length) in [(200, Data([0x31]), 10_000), (200, Data(), 0), (404, Data([0x31]), 1)] {
            BodyLimitStubProtocol.configure(body: body, status: status, declaredLength: length)
            let result = await SafeImageDownloader.download(request(), configuration: config, maxBytes: 1024)
            XCTAssertNil(result)
        }
    }

    func testNonHTTPResponseIsRejected() async {
        BodyLimitStubProtocol.configure(body: Data("x".utf8), status: 200, declaredLength: nil, forceNonHTTP: true)
        do {
            _ = try await HTTPBodyLimit.data(for: request("https://example.com/file"), session: makeSession(), maxBytes: 1024)
            XCTFail("expected notHTTP")
        } catch {
            XCTAssertEqual(error as? HTTPBodyLimitError, .notHTTP)
        }
    }

    func testCatalogRejectsOversizedResponseAndDoesNotCacheIt() async {
        CatalogStubURLProtocol.install { _ in
            // A syntactically valid JSON response that is far larger than the catalog limit.
            let padding = String(repeating: "x", count: HTTPBodyLimit.catalogJSONBytes + 1024)
            return .json("{\"resultCount\":1,\"results\":[{\"trackName\":\"\(padding)\"}]}")
        }
        defer { CatalogStubURLProtocol.uninstall() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-oversize-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogStubURLProtocol.self]
        let catalog = ITunesCatalog(storefronts: ["US"], cacheDirectory: directory, session: URLSession(configuration: configuration))
        let np = NowPlaying(title: "Ticking Away", artist: "VALORANT Music", album: "Ticking Away - Single", duration: 205, trackID: "OVERSIZE-1")
        let first = await catalog.match(for: np)
        XCTAssertNil(first)
        // A second lookup should hit the network again (the failure was not cached as a miss).
        let second = await catalog.match(for: np)
        XCTAssertNil(second)
        let requests = CatalogStubURLProtocol.requests.count
        XCTAssertGreaterThanOrEqual(requests, 2, "Oversized responses must not be cached as a miss")
    }

    func testImgBBRejectsOversizedUploadResponse() async {
        ImgBBStubProtocol.reset()
        ImgBBStubProtocol.respond(status: 200, body: Data(repeating: 0x41, count: HTTPBodyLimit.uploadResponseBytes + 512))
        let uploader = ImgBBUploader(apiKey: "k", session: ImgBBStubProtocol.makeSession())
        do {
            _ = try await uploader.upload(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00]), fileExtension: "png")
            XCTFail("expected invalidResponse")
        } catch {
            XCTAssertEqual(error as? ArtworkUploadError, .invalidResponse)
        }
    }

    func testLitterboxRejectsOversizedUploadResponse() async {
        LitterboxStubURLProtocol.install { _ in
            .text("https://files.catbox.moe/" + String(repeating: "a", count: HTTPBodyLimit.uploadResponseBytes + 512))
        }
        defer { LitterboxStubURLProtocol.uninstall() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LitterboxStubURLProtocol.self]
        let uploader = LitterboxUploader(session: URLSession(configuration: configuration))
        do {
            _ = try await uploader.upload(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00]), fileExtension: "png")
            XCTFail("expected invalidResponse")
        } catch {
            XCTAssertEqual(error as? ArtworkUploadError, .invalidResponse)
        }
    }
}

/// Minimal URLProtocol stub for HTTPBodyLimit tests.
final class BodyLimitStubProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var body = Data()
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var declaredLength: Int?
    nonisolated(unsafe) private static var forceNonHTTP = false

    static func reset() {
        lock.lock()
        body = Data()
        status = 200
        declaredLength = nil
        forceNonHTTP = false
        lock.unlock()
    }

    static func configure(body: Data, status: Int, declaredLength: Int?, forceNonHTTP: Bool = false) {
        lock.lock()
        self.body = body
        self.status = status
        self.declaredLength = declaredLength
        self.forceNonHTTP = forceNonHTTP
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let body = Self.body
        let status = Self.status
        let declared = Self.declaredLength
        let nonHTTP = Self.forceNonHTTP
        Self.lock.unlock()

        guard !nonHTTP, let url = request.url else {
            let response = URLResponse(url: request.url ?? URL(string: "https://example.com")!, mimeType: "application/octet-stream", expectedContentLength: -1, textEncodingName: nil)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var headers: [String: String] = ["Content-Type": "application/json"]
        // A huge declared length lets the stub simulate a server announcing a giant body while the
        // actual delivered bytes stay small (so the test is fast and deterministic).
        if let declared { headers["Content-Length"] = String(declared) }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
