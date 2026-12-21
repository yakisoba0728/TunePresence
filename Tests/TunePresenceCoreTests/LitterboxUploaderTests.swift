import XCTest
@testable import TunePresenceCore

// MARK: - URLProtocol stub

/// Intercepts URLSession traffic for `LitterboxUploaderTests`; nothing is ever sent to the real
/// host. Named uniquely so it cannot collide with stubs declared in other test files.
final class LitterboxStubURLProtocol: URLProtocol {
    struct Stub {
        var statusCode: Int = 200
        var headers: [String: String] = ["Content-Type": "text/plain"]
        var body: Data = Data()
        var error: Error?

        static func text(_ text: String, status: Int = 200) -> Stub {
            Stub(statusCode: status, body: Data(text.utf8))
        }

        static func failure(_ error: Error) -> Stub {
            Stub(error: error)
        }
    }

    typealias Handler = (URLRequest) throws -> Stub

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?
    nonisolated(unsafe) private static var recorded: [URLRequest] = []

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

    private static func record(_ request: URLRequest) -> Handler? {
        var copy = request
        if copy.httpBody == nil, let stream = request.httpBodyStream {
            copy.httpBody = readAll(stream)
        }
        lock.lock()
        defer { lock.unlock() }
        recorded.append(copy)
        return handler
    }

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 16 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: bufferSize)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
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

    override func stopLoading() {}
}

// MARK: - Tests

final class LitterboxUploaderTests: XCTestCase {
    private typealias Stub = LitterboxStubURLProtocol.Stub

    private static let pngData = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0xDE, 0xAD, 0xBE, 0xEF,
    ])
    private static let jpegData = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0xFF, 0xD9])
    private static let gifData = Data("GIF89a".utf8) + Data([0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x3B])
    private static let webpData = Data("RIFF".utf8) + Data([0x24, 0x00, 0x00, 0x00]) + Data("WEBPVP8 ".utf8) + Data([0x00, 0x01, 0x02, 0x03])
    private static let bmpData = Data([0x42, 0x4D, 0x3A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x36, 0x00, 0x00, 0x00])

    private var session: URLSession!

    override func setUpWithError() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LitterboxStubURLProtocol.self]
        configuration.timeoutIntervalForRequest = 10
        session = URLSession(configuration: configuration)
    }

    override func tearDownWithError() throws {
        LitterboxStubURLProtocol.uninstall()
        session.invalidateAndCancel()
        session = nil
    }

    private func makeUploader() -> LitterboxUploader {
        LitterboxUploader(session: session)
    }

    private func assertUploadError(
        _ expected: ArtworkUploadError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> UploadedArtwork
    ) async {
        do {
            let result = try await operation()
            XCTFail("Expected \(expected) but upload succeeded with \(result)", file: file, line: line)
        } catch let error as ArtworkUploadError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Expected \(expected) but got \(error)", file: file, line: line)
        }
    }

    // MARK: Multipart encoding

    func testMultipartBodyStructure() {
        let boundary = "TestBoundary123"
        let fileData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0xDE, 0xAD, 0xBE, 0xEF])
        let body = LitterboxUploader.multipartBody(
            boundary: boundary,
            fields: [("reqtype", "fileupload"), ("time", "1h")],
            file: LitterboxUploader.MultipartFile(
                fieldName: "fileToUpload",
                filename: "artwork.png",
                mimeType: "image/png",
                data: fileData
            )
        )

        var expected = Data()
        expected.append(Data("--TestBoundary123\r\nContent-Disposition: form-data; name=\"reqtype\"\r\n\r\nfileupload\r\n".utf8))
        expected.append(Data("--TestBoundary123\r\nContent-Disposition: form-data; name=\"time\"\r\n\r\n1h\r\n".utf8))
        expected.append(Data(
            "--TestBoundary123\r\nContent-Disposition: form-data; name=\"fileToUpload\"; filename=\"artwork.png\"\r\nContent-Type: image/png\r\n\r\n".utf8
        ))
        expected.append(fileData)
        expected.append(Data("\r\n--TestBoundary123--\r\n".utf8))
        XCTAssertEqual(body, expected)

        let text = String(decoding: body, as: UTF8.self)
        // Three part openings plus the closing boundary.
        XCTAssertEqual(text.components(separatedBy: "--TestBoundary123").count - 1, 4)
        XCTAssertTrue(text.contains("name=\"reqtype\"\r\n\r\nfileupload\r\n"))
        XCTAssertTrue(text.contains("name=\"time\"\r\n\r\n1h\r\n"))
        XCTAssertTrue(text.contains("name=\"fileToUpload\"; filename=\"artwork.png\"\r\nContent-Type: image/png\r\n\r\n"))
        XCTAssertTrue(text.hasPrefix("--TestBoundary123\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n--TestBoundary123--\r\n"))
    }

    func testMakeBoundaryIsUniqueAndHeaderSafe() {
        let first = LitterboxUploader.makeBoundary()
        let second = LitterboxUploader.makeBoundary()
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasPrefix("TunePresence-"), first)
        XCTAssertTrue(first.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }, first)
    }

    // MARK: Magic-byte detection

    func testDetectImageFormatFromMagicBytes() {
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Self.pngData), .png)
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Self.jpegData), .jpeg)
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Self.gifData), .gif)
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Data("GIF87a".utf8)), .gif)
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Self.webpData), .webp)
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Self.bmpData), .bmp)

        XCTAssertNil(LitterboxUploader.detectImageFormat(Data()))
        XCTAssertNil(LitterboxUploader.detectImageFormat(Data("not an image at all".utf8)))
        // RIFF container, but not WebP.
        XCTAssertNil(LitterboxUploader.detectImageFormat(Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WAVE".utf8)))
        // Truncated signatures must not be accepted.
        XCTAssertNil(LitterboxUploader.detectImageFormat(Data([0x89, 0x50, 0x4E, 0x47])))
        XCTAssertNil(LitterboxUploader.detectImageFormat(Data([0xFF, 0xD8])))
        XCTAssertNil(LitterboxUploader.detectImageFormat(Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WEB".utf8)))

        // Signatures are read from the start of the data, even for slices with a non-zero start index.
        XCTAssertEqual(LitterboxUploader.detectImageFormat(Self.pngData + Data(repeating: 0xAA, count: 64)), .png)
        let padded = Data([0x00, 0x00]) + Self.pngData
        XCTAssertEqual(LitterboxUploader.detectImageFormat(padded.dropFirst(2)), .png)
    }

    func testImageFormatMetadata() {
        XCTAssertEqual(LitterboxUploader.ImageFormat.png.mimeType, "image/png")
        XCTAssertEqual(LitterboxUploader.ImageFormat.png.fileExtension, "png")
        XCTAssertEqual(LitterboxUploader.ImageFormat.jpeg.mimeType, "image/jpeg")
        XCTAssertEqual(LitterboxUploader.ImageFormat.jpeg.fileExtension, "jpg")
        XCTAssertEqual(LitterboxUploader.ImageFormat.gif.mimeType, "image/gif")
        XCTAssertEqual(LitterboxUploader.ImageFormat.gif.fileExtension, "gif")
        XCTAssertEqual(LitterboxUploader.ImageFormat.webp.mimeType, "image/webp")
        XCTAssertEqual(LitterboxUploader.ImageFormat.webp.fileExtension, "webp")
        XCTAssertEqual(LitterboxUploader.ImageFormat.bmp.mimeType, "image/bmp")
        XCTAssertEqual(LitterboxUploader.ImageFormat.bmp.fileExtension, "bmp")
    }

    func testSanitizedExtension() {
        XCTAssertEqual(LitterboxUploader.sanitizedExtension("png"), "png")
        XCTAssertEqual(LitterboxUploader.sanitizedExtension(" .JPG "), "jpg")
        XCTAssertEqual(LitterboxUploader.sanitizedExtension("..jpeg"), "jpeg")
        // Quotes, CRLF and other header-breaking characters are dropped.
        XCTAssertEqual(LitterboxUploader.sanitizedExtension("png\"\r\n"), "png")
        XCTAssertEqual(LitterboxUploader.sanitizedExtension("png\"\r\nX-Evil: 1"), "pngxevil1")
        XCTAssertNil(LitterboxUploader.sanitizedExtension(""))
        XCTAssertNil(LitterboxUploader.sanitizedExtension("   "))
        XCTAssertNil(LitterboxUploader.sanitizedExtension("../"))
    }

    // MARK: Input validation

    func testUploadRejectsEmptyDataWithoutNetwork() async {
        LitterboxStubURLProtocol.install { _ in
            XCTFail("Network must not be used for empty data")
            return Stub.text("", status: 500)
        }
        let uploader = makeUploader()
        await assertUploadError(.emptyData) {
            try await uploader.upload(Data(), fileExtension: "png")
        }
        XCTAssertEqual(LitterboxStubURLProtocol.requests.count, 0)
    }

    func testUploadRejectsNonImageDataWithoutNetwork() async {
        LitterboxStubURLProtocol.install { _ in
            XCTFail("Network must not be used for unsupported data")
            return Stub.text("", status: 500)
        }
        let uploader = makeUploader()
        await assertUploadError(.unsupportedFormat) {
            try await uploader.upload(Data("hello, this is not an image".utf8), fileExtension: "png")
        }
        // An image extension cannot make non-image bytes acceptable.
        await assertUploadError(.unsupportedFormat) {
            try await uploader.upload(Data([0x00, 0x01, 0x02, 0x03, 0x04]), fileExtension: "jpg")
        }
        XCTAssertEqual(LitterboxStubURLProtocol.requests.count, 0)
    }

    func testDefaultInitializerValidatesBeforeTouchingTheNetwork() async {
        // Exercises the no-argument initializer; invalid input fails before any request is made.
        let uploader = LitterboxUploader()
        await assertUploadError(.emptyData) {
            try await uploader.upload(Data(), fileExtension: "")
        }
        await assertUploadError(.unsupportedFormat) {
            try await uploader.upload(Data("plain text".utf8), fileExtension: "")
        }
    }

    // MARK: Request / response handling (mock URLProtocol)

    func testUploadSendsMultipartRequestAndParsesURL() async throws {
        LitterboxStubURLProtocol.install { _ in
            Stub.text("https://litter.catbox.moe/abc123.png\n")
        }
        let uploader = makeUploader()
        let before = Date()
        let uploaded = try await uploader.upload(Self.pngData, fileExtension: "png")
        let after = Date()

        XCTAssertEqual(uploaded.url, "https://litter.catbox.moe/abc123.png")
        let expiresAt = try XCTUnwrap(uploaded.expiresAt)
        XCTAssertEqual(expiresAt.timeIntervalSince(before), 3600, accuracy: 2)
        XCTAssertLessThanOrEqual(expiresAt, after.addingTimeInterval(3600))

        let requests = LitterboxStubURLProtocol.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://litterbox.catbox.moe/resources/internals/api.php")

        let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary="), contentType)
        let boundary = String(contentType.dropFirst("multipart/form-data; boundary=".count))
        XCTAssertTrue(boundary.hasPrefix("TunePresence-"), boundary)

        let body = try XCTUnwrap(request.httpBody)
        let bodyText = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(bodyText.hasPrefix("--\(boundary)\r\n"))
        XCTAssertTrue(bodyText.hasSuffix("\r\n--\(boundary)--\r\n"))
        XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"reqtype\"\r\n\r\nfileupload\r\n"))
        XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"time\"\r\n\r\n1h\r\n"))
        XCTAssertTrue(bodyText.contains(
            "Content-Disposition: form-data; name=\"fileToUpload\"; filename=\"artwork.png\"\r\nContent-Type: image/png\r\n\r\n"
        ))
        XCTAssertNotNil(body.range(of: Self.pngData), "PNG payload must be embedded verbatim")
    }

    func testUploadDerivesExtensionAndContentTypeFromMagicBytes() async throws {
        let uploader = makeUploader()
        let cases: [(data: Data, ext: String, filename: String, mime: String)] = [
            (Self.pngData, "", "artwork.png", "image/png"),
            (Self.pngData, "   ", "artwork.png", "image/png"),
            (Self.jpegData, "", "artwork.jpg", "image/jpeg"),
            (Self.gifData, "", "artwork.gif", "image/gif"),
            (Self.webpData, "", "artwork.webp", "image/webp"),
            (Self.bmpData, "", "artwork.bmp", "image/bmp"),
            (Self.jpegData, " .JPEG ", "artwork.jpeg", "image/jpeg"),
            (Self.pngData, "png\"\r\n", "artwork.png", "image/png"),
        ]

        for testCase in cases {
            LitterboxStubURLProtocol.install { _ in Stub.text("https://litter.catbox.moe/xyz\n") }
            let uploaded = try await uploader.upload(testCase.data, fileExtension: testCase.ext)
            XCTAssertEqual(uploaded.url, "https://litter.catbox.moe/xyz")

            let request = try XCTUnwrap(LitterboxStubURLProtocol.requests.first)
            let body = try XCTUnwrap(request.httpBody)
            let text = String(decoding: body, as: UTF8.self)
            XCTAssertTrue(
                text.contains("name=\"fileToUpload\"; filename=\"\(testCase.filename)\"\r\nContent-Type: \(testCase.mime)\r\n\r\n"),
                "Unexpected file part for \(testCase.filename)"
            )
            XCTAssertNotNil(body.range(of: testCase.data), "Payload for \(testCase.filename) must be embedded verbatim")
        }
    }

    func testUploadMapsNon2xxToServerError() async {
        let uploader = makeUploader()
        for status in [400, 413, 429, 500, 503] {
            LitterboxStubURLProtocol.install { _ in Stub.text("error", status: status) }
            await assertUploadError(.serverError(status)) {
                try await uploader.upload(Self.pngData, fileExtension: "png")
            }
        }
    }

    func testUploadMapsNonURLBodyToInvalidResponse() async {
        let uploader = makeUploader()
        let bodies = [
            "",
            "   \n",
            "Invalid upload",
            "<html><body>error</body></html>",
            "http://litter.catbox.moe/abc.png",
            "litter.catbox.moe/abc.png",
            "ftp://litter.catbox.moe/abc.png",
            "https://",
            "https://litter.catbox.moe/abc.png\nextra line",
        ]
        for body in bodies {
            LitterboxStubURLProtocol.install { _ in Stub.text(body) }
            await assertUploadError(.invalidResponse) {
                try await uploader.upload(Self.pngData, fileExtension: "png")
            }
        }
    }

    func testUploadMapsTransportErrorsToNetwork() async {
        LitterboxStubURLProtocol.install { _ in Stub.failure(URLError(.notConnectedToInternet)) }
        let uploader = makeUploader()
        do {
            _ = try await uploader.upload(Self.pngData, fileExtension: "png")
            XCTFail("Expected a network error")
        } catch let error as ArtworkUploadError {
            guard case .network(let description) = error else {
                XCTFail("Expected .network, got \(error)")
                return
            }
            XCTAssertFalse(description.isEmpty)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testParseUploadedURL() {
        XCTAssertEqual(
            LitterboxUploader.parseUploadedURL(from: "https://litter.catbox.moe/abc.png"),
            "https://litter.catbox.moe/abc.png"
        )
        XCTAssertEqual(
            LitterboxUploader.parseUploadedURL(from: "  https://litter.catbox.moe/abc.png\r\n"),
            "https://litter.catbox.moe/abc.png"
        )
        XCTAssertNil(LitterboxUploader.parseUploadedURL(from: ""))
        XCTAssertNil(LitterboxUploader.parseUploadedURL(from: " \n\t "))
        XCTAssertNil(LitterboxUploader.parseUploadedURL(from: "http://litter.catbox.moe/abc.png"))
        XCTAssertNil(LitterboxUploader.parseUploadedURL(from: "https://litter.catbox.moe/a\nb.png"))
        XCTAssertNil(LitterboxUploader.parseUploadedURL(from: "https://litter.catbox.moe/a b.png"))
        XCTAssertNil(LitterboxUploader.parseUploadedURL(from: "not a url"))
    }

    func testErrorDescriptions() {
        let errors: [ArtworkUploadError] = [
            .emptyData,
            .unsupportedFormat,
            .serverError(503),
            .invalidResponse,
            .network("offline"),
        ]
        for error in errors {
            XCTAssertFalse(error.errorDescription?.isEmpty ?? true, "Missing description for \(error)")
        }
        XCTAssertTrue(ArtworkUploadError.serverError(503).errorDescription?.contains("503") ?? false)
    }
}
