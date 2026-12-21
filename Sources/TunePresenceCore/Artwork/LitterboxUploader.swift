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

/// STUB — to be replaced by the real litterbox.catbox.moe uploader (temporary, 1 hour).
public struct LitterboxUploader: ArtworkUploading {
    public init() {}

    public func upload(_ data: Data, fileExtension: String) async throws -> UploadedArtwork {
        throw ArtworkUploadError.network("not implemented")
    }
}
