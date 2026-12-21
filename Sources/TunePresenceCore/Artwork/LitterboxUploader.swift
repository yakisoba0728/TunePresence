import Foundation

/// Uploads image data to a temporary public host so Discord can render it as external artwork.
public protocol ArtworkUploading: Sendable {
    /// Uploads `data` and returns a publicly reachable HTTPS URL plus its expiry (if temporary).
    func upload(_ data: Data, fileExtension: String) async throws -> UploadedArtwork
}

public struct UploadedArtwork: Equatable, Sendable {
    public var url: String
    public var expiresAt: Date?

    public init(url: String, expiresAt: Date? = nil) {
        self.url = url
        self.expiresAt = expiresAt
    }
}

public enum ArtworkUploadError: Error, LocalizedError, Equatable {
    case emptyData
    case unsupportedFormat
    case serverError(Int)
    case invalidResponse
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .emptyData: return "Artwork data is empty."
        case .unsupportedFormat: return "Unsupported artwork image format."
        case .serverError(let code): return "Artwork host returned HTTP \(code)."
        case .invalidResponse: return "Artwork host returned an unexpected response."
        case .network(let reason): return "Artwork upload failed: \(reason)"
        }
    }
}

/// Uploads artwork to litterbox.catbox.moe, a temporary file host, so Discord can display
/// artwork that is not available in the Apple Music catalog (local files, unmatched tracks).
/// Files are requested with the shortest retention (`1h`) and the response is the plain-text URL.
public struct LitterboxUploader: ArtworkUploading {
    public static let endpointURL = URL(string: "https://litterbox.catbox.moe/resources/internals/api.php")!
    /// Litterbox retention for uploaded files. The returned `expiresAt` matches this value.
    public static let retention = "1h"
    static let retentionSeconds: TimeInterval = 3600
    static let fileFieldName = "fileToUpload"
    static let requestTimeout: TimeInterval = 30
    static let maxURLLength = 2048

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: Upload

    public func upload(_ data: Data, fileExtension: String) async throws -> UploadedArtwork {
        guard !data.isEmpty else { throw ArtworkUploadError.emptyData }
        guard let format = Self.detectImageFormat(data) else { throw ArtworkUploadError.unsupportedFormat }

        // Magic bytes decide the Content-Type; the caller's extension is used for the filename
        // when it is usable, otherwise it is derived from the detected format.
        let ext = Self.sanitizedExtension(fileExtension) ?? format.fileExtension
        let boundary = Self.makeBoundary()
        let body = Self.multipartBody(
            boundary: boundary,
            fields: [("reqtype", "fileupload"), ("time", Self.retention)],
            file: MultipartFile(
                fieldName: Self.fileFieldName,
                filename: "artwork.\(ext)",
                mimeType: format.mimeType,
                data: data
            )
        )

        var request = URLRequest(url: Self.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        request.httpBody = body

        let responseData: Data
        let http: HTTPURLResponse
        do {
            (responseData, http) = try await HTTPBodyLimit.data(
                for: request,
                session: session,
                maxBytes: HTTPBodyLimit.uploadResponseBytes
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch HTTPBodyLimitError.tooLarge {
            throw ArtworkUploadError.invalidResponse
        } catch HTTPBodyLimitError.notHTTP {
            throw ArtworkUploadError.invalidResponse
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw ArtworkUploadError.network(error.localizedDescription)
        }

        guard (200...299).contains(http.statusCode) else { throw ArtworkUploadError.serverError(http.statusCode) }

        guard let text = String(data: responseData, encoding: .utf8),
              let url = Self.parseUploadedURL(from: text) else {
            throw ArtworkUploadError.invalidResponse
        }
        return UploadedArtwork(url: url, expiresAt: Date().addingTimeInterval(Self.retentionSeconds))
    }

    // MARK: Response parsing

    /// Litterbox answers with the bare URL as plain text (sometimes with a trailing newline).
    /// Returns the trimmed URL when it is a well-formed `https` URL, otherwise `nil`.
    static func parseUploadedURL(from body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxURLLength else { return nil }
        // Foundation's parser percent-encodes embedded newlines, so reject whitespace and control
        // characters explicitly instead of letting a multi-line body slip through.
        let hasWhitespaceOrControl = trimmed.unicodeScalars.contains {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }
        guard !hasWhitespaceOrControl else { return nil }
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return trimmed
    }

    // MARK: Image format detection

    enum ImageFormat: String, Sendable, Equatable {
        case png, jpeg, gif, webp, bmp

        var mimeType: String {
            switch self {
            case .png: return "image/png"
            case .jpeg: return "image/jpeg"
            case .gif: return "image/gif"
            case .webp: return "image/webp"
            case .bmp: return "image/bmp"
            }
        }

        var fileExtension: String {
            switch self {
            case .png: return "png"
            case .jpeg: return "jpg"
            case .gif: return "gif"
            case .webp: return "webp"
            case .bmp: return "bmp"
            }
        }
    }

    /// Identifies PNG, JPEG, GIF, WebP and BMP data from its magic bytes.
    static func detectImageFormat(_ data: Data) -> ImageFormat? {
        let bytes = [UInt8](data.prefix(12))
        func hasPrefix(_ signature: [UInt8], at offset: Int = 0) -> Bool {
            guard bytes.count >= offset + signature.count else { return false }
            return Array(bytes[offset..<(offset + signature.count)]) == signature
        }

        if hasPrefix([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if hasPrefix([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if hasPrefix(Array("GIF8".utf8)) { return .gif }
        if hasPrefix(Array("RIFF".utf8)), hasPrefix(Array("WEBP".utf8), at: 8) { return .webp }
        if hasPrefix(Array("BM".utf8)) { return .bmp }
        return nil
    }

    /// Lowercases an extension and keeps only ASCII letters and digits, so caller input can never
    /// inject quotes or CRLF sequences into the multipart headers. Returns `nil` when nothing usable remains.
    static func sanitizedExtension(_ raw: String) -> String? {
        var ext = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while ext.hasPrefix(".") { ext.removeFirst() }
        ext = String(ext.filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        guard !ext.isEmpty else { return nil }
        return String(ext.prefix(10))
    }

    // MARK: Multipart encoding

    struct MultipartFile: Sendable, Equatable {
        var fieldName: String
        var filename: String
        var mimeType: String
        var data: Data
    }

    static func makeBoundary() -> String {
        "TunePresence-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    }

    /// Builds a `multipart/form-data` body: each text field first, then the binary file part,
    /// with CRLF line endings throughout and the closing boundary at the end.
    static func multipartBody(
        boundary: String,
        fields: [(name: String, value: String)],
        file: MultipartFile
    ) -> Data {
        var body = Data()
        func append(_ string: String) {
            body.append(Data(string.utf8))
        }

        for field in fields {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(field.name)\"\r\n")
            append("\r\n")
            append(field.value)
            append("\r\n")
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.filename)\"\r\n")
        append("Content-Type: \(file.mimeType)\r\n")
        append("\r\n")
        body.append(file.data)
        append("\r\n")
        append("--\(boundary)--\r\n")
        return body
    }
}
