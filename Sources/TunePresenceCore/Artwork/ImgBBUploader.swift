import Foundation

/// Uploads local artwork to imgbb.com. Unlike litterbox, ImgBB uploads are not temporary,
/// so uploaded covers stay valid across long listening sessions. Requires a free API key.
public struct ImgBBUploader: ArtworkUploading {
    public static let endpoint = URL(string: "https://api.imgbb.com/1/upload")!

    public let apiKey: String
    private let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    public func upload(_ data: Data, fileExtension: String) async throws -> UploadedArtwork {
        guard !data.isEmpty else { throw ArtworkUploadError.emptyData }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ArtworkUploadError.serverError(401) }
        guard let format = Self.detectFormat(data) else { throw ArtworkUploadError.unsupportedFormat }
        _ = fileExtension // ImgBB detects the format from the image data itself.

        guard var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false) else {
            throw ArtworkUploadError.invalidResponse
        }
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        guard let url = components.url else { throw ArtworkUploadError.invalidResponse }

        let boundary = "TunePresence-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("TunePresence/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.httpBody = Self.multipartBody(boundary: boundary, imageBase64: data.base64EncodedString(), format: format)

        let payload: Data
        let http: HTTPURLResponse
        do {
            (payload, http) = try await HTTPBodyLimit.data(
                for: request,
                session: session,
                maxBytes: HTTPBodyLimit.uploadResponseBytes
            )
        } catch let error as CancellationError {
            throw error
        } catch HTTPBodyLimitError.tooLarge {
            throw ArtworkUploadError.invalidResponse
        } catch HTTPBodyLimitError.notHTTP {
            throw ArtworkUploadError.invalidResponse
        } catch {
            throw ArtworkUploadError.network(error.localizedDescription)
        }
        guard (200..<300).contains(http.statusCode) else { throw ArtworkUploadError.serverError(http.statusCode) }
        return try Self.parseResponse(payload)
    }

    // MARK: Pure helpers (unit-testable)

    struct ImageFormat: Equatable {
        let name: String
        let mimeType: String
    }

    static func detectFormat(_ data: Data) -> ImageFormat? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return ImageFormat(name: "png", mimeType: "image/png")
        }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) {
            return ImageFormat(name: "jpg", mimeType: "image/jpeg")
        }
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) {
            return ImageFormat(name: "gif", mimeType: "image/gif")
        }
        if bytes.count >= 12, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], bytes[8..<12] == [0x57, 0x45, 0x42, 0x50] {
            return ImageFormat(name: "webp", mimeType: "image/webp")
        }
        if bytes.starts(with: [0x42, 0x4D]) {
            return ImageFormat(name: "bmp", mimeType: "image/bmp")
        }
        return nil
    }

    static func multipartBody(boundary: String, imageBase64: String, format: ImageFormat) -> Data {
        var body = Data()
        func append(_ string: String) {
            body.append(Data(string.utf8))
        }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"image\"; filename=\"artwork.\(format.name)\"\r\n")
        append("Content-Type: \(format.mimeType)\r\n\r\n")
        append(imageBase64)
        append("\r\n--\(boundary)--\r\n")
        return body
    }

    private struct UploadResponse: Decodable {
        struct Payload: Decodable {
            let url: String?
            let displayURL: String?
            let expiration: Double?

            enum CodingKeys: String, CodingKey {
                case url
                case displayURL = "display_url"
                case expiration
            }
        }
        let data: Payload?
        let success: Bool?
        let status: Int?
    }

    static func parseResponse(_ data: Data) throws -> UploadedArtwork {
        guard let decoded = try? JSONDecoder().decode(UploadResponse.self, from: data) else {
            throw ArtworkUploadError.invalidResponse
        }
        if decoded.success == false {
            throw ArtworkUploadError.serverError(decoded.status ?? 500)
        }
        guard let payload = decoded.data,
              let raw = payload.url ?? payload.displayURL,
              let url = raw.trimmingCharacters(in: .whitespacesAndNewlines).removingPercentEncoding,
              url.lowercased().hasPrefix("https://"), URL(string: url) != nil else {
            throw ArtworkUploadError.invalidResponse
        }
        var expiresAt: Date?
        if let expiration = payload.expiration, expiration.isFinite, expiration > 0 {
            // ImgBB reports expiration as a Unix timestamp in seconds (when present).
            expiresAt = expiration > 1_000_000_000 ? Date(timeIntervalSince1970: expiration) : Date().addingTimeInterval(expiration)
        }
        return UploadedArtwork(url: url, expiresAt: expiresAt)
    }
}
