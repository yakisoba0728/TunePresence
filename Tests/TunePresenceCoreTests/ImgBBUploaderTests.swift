import XCTest
@testable import TunePresenceCore

final class ImgBBUploaderTests: XCTestCase {
    private let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02])
    private let jpegData = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])

    // MARK: Pure helpers

    func testDetectFormat() {
        XCTAssertEqual(ImgBBUploader.detectFormat(pngData)?.name, "png")
        XCTAssertEqual(ImgBBUploader.detectFormat(pngData)?.mimeType, "image/png")
        XCTAssertEqual(ImgBBUploader.detectFormat(jpegData)?.name, "jpg")
        XCTAssertEqual(ImgBBUploader.detectFormat(Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]))?.name, "gif")
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])
        XCTAssertEqual(ImgBBUploader.detectFormat(webp)?.name, "webp")
        XCTAssertEqual(ImgBBUploader.detectFormat(Data([0x42, 0x4D, 0x00]))?.name, "bmp")
        XCTAssertNil(ImgBBUploader.detectFormat(Data("not an image".utf8)))
        XCTAssertNil(ImgBBUploader.detectFormat(Data()))
    }

    func testMultipartBodyContainsImageField() {
        let format = ImgBBUploader.ImageFormat(name: "png", mimeType: "image/png")
        let body = ImgBBUploader.multipartBody(boundary: "BOUND", imageBase64: "QUJD", format: format)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--BOUND\r\n"))
        XCTAssertTrue(text.contains("Content-Disposition: form-data; name=\"image\"; filename=\"artwork.png\""))
        XCTAssertTrue(text.contains("Content-Type: image/png"))
        XCTAssertTrue(text.contains("\r\n\r\nQUJD\r\n"))
        XCTAssertTrue(text.hasSuffix("--BOUND--\r\n"))
    }

    func testParseResponseSuccess() throws {
        let json = """
        {"data":{"id":"1","url":"https:\\/\\/i.ibb.co\\/abc\\/art.png","display_url":"https:\\/\\/i.ibb.co\\/abc\\/art.png","expiration":null},"success":true,"status":200}
        """
        let result = try ImgBBUploader.parseResponse(Data(json.utf8))
        XCTAssertEqual(result.url, "https://i.ibb.co/abc/art.png")
        XCTAssertNil(result.expiresAt)
    }

    func testParseResponseWithExpiration() throws {
        let json = """
        {"data":{"url":"https://i.ibb.co/abc/art.png","expiration":1893456000},"success":true,"status":200}
        """
        let result = try ImgBBUploader.parseResponse(Data(json.utf8))
        XCTAssertEqual(result.expiresAt, Date(timeIntervalSince1970: 1_893_456_000))
    }

    func testParseResponseErrors() {
        XCTAssertThrowsError(try ImgBBUploader.parseResponse(Data("garbage".utf8))) { error in
            XCTAssertEqual(error as? ArtworkUploadError, .invalidResponse)
        }
        let failure = #"{"success":false,"status":400,"data":{"error":{"message":"Invalid API key"}}}"#
        XCTAssertThrowsError(try ImgBBUploader.parseResponse(Data(failure.utf8))) { error in
            XCTAssertEqual(error as? ArtworkUploadError, .serverError(400))
        }
        let insecure = #"{"data":{"url":"http://i.ibb.co/abc/art.png"},"success":true,"status":200}"#
        XCTAssertThrowsError(try ImgBBUploader.parseResponse(Data(insecure.utf8))) { error in
            XCTAssertEqual(error as? ArtworkUploadError, .invalidResponse)
        }
    }

    // MARK: Network (mocked with URLProtocol)

    func testUploadBuildsRequestAndParsesURL() async throws {
        ImgBBStubProtocol.reset()
        ImgBBStubProtocol.respond(status: 200, body: Data(#"{"data":{"url":"https://i.ibb.co/xyz/cover.png"},"success":true,"status":200}"#.utf8))

        let uploader = ImgBBUploader(apiKey: "secret-key", session: ImgBBStubProtocol.makeSession())
        let result = try await uploader.upload(pngData, fileExtension: "png")
        XCTAssertEqual(result.url, "https://i.ibb.co/xyz/cover.png")
        XCTAssertNil(result.expiresAt)

        let request = try XCTUnwrap(ImgBBStubProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.host, "api.imgbb.com")
        XCTAssertEqual(request.url?.path, "/1/upload")
        XCTAssertEqual(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "key" })?.value, "secret-key")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") ?? false)
        let body = String(decoding: try XCTUnwrap(ImgBBStubProtocol.lastBody), as: UTF8.self)
        XCTAssertTrue(body.contains(pngData.base64EncodedString()))
        XCTAssertTrue(body.contains("filename=\"artwork.png\""))
    }

    func testUploadMapsServerError() async {
        ImgBBStubProtocol.reset()
        ImgBBStubProtocol.respond(status: 500, body: Data("oops".utf8))
        let uploader = ImgBBUploader(apiKey: "k", session: ImgBBStubProtocol.makeSession())
        do {
            _ = try await uploader.upload(pngData, fileExtension: "png")
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? ArtworkUploadError, .serverError(500))
        }
    }

    func testUploadMapsNetworkError() async {
        ImgBBStubProtocol.reset()
        ImgBBStubProtocol.fail(with: URLError(.notConnectedToInternet))
        let uploader = ImgBBUploader(apiKey: "k", session: ImgBBStubProtocol.makeSession())
        do {
            _ = try await uploader.upload(pngData, fileExtension: "png")
            XCTFail("expected error")
        } catch {
            guard case .network = error as? ArtworkUploadError else {
                return XCTFail("expected network error, got \(error)")
            }
        }
    }

    func testUploadValidatesInput() async {
        let uploader = ImgBBUploader(apiKey: "k", session: ImgBBStubProtocol.makeSession())
        do {
            _ = try await uploader.upload(Data(), fileExtension: "png")
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? ArtworkUploadError, .emptyData)
        }
        do {
            _ = try await uploader.upload(Data("plain text".utf8), fileExtension: "txt")
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? ArtworkUploadError, .unsupportedFormat)
        }
        let keyless = ImgBBUploader(apiKey: "  ", session: ImgBBStubProtocol.makeSession())
        do {
            _ = try await keyless.upload(pngData, fileExtension: "png")
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? ArtworkUploadError, .serverError(401))
        }
    }
}

/// Stub URLProtocol for ImgBB requests.
final class ImgBBStubProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var status = 200
    private static var body = Data()
    private static var failure: Error?
    private(set) static var lastRequest: URLRequest?
    private(set) static var lastBody: Data?

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        status = 200
        body = Data()
        failure = nil
        lastRequest = nil
        lastBody = nil
    }

    static func respond(status: Int, body: Data) {
        lock.lock(); defer { lock.unlock() }
        self.status = status
        self.body = body
        self.failure = nil
    }

    static func fail(with error: Error) {
        lock.lock(); defer { lock.unlock() }
        self.failure = error
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImgBBStubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.lastRequest = request
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            let bufferSize = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: bufferSize)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            buffer.deallocate()
            stream.close()
            Self.lastBody = data
        } else {
            Self.lastBody = request.httpBody
        }
        let failure = Self.failure
        let status = Self.status
        let body = Self.body
        Self.lock.unlock()

        if let failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
