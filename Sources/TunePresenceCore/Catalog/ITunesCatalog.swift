import Foundation

/// STUB — to be replaced by the real iTunes Search API catalog matcher.
public actor ITunesCatalog {
    private var storefronts: [String]
    private let cacheDirectory: URL?

    public init(storefronts: [String] = ["US", "JP", "KR"], cacheDirectory: URL? = nil) {
        self.storefronts = storefronts
        self.cacheDirectory = cacheDirectory
    }

    /// Looks up artwork and links for the given track. Returns `nil` when no confident match exists.
    public func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork? { nil }

    public func clearCache() {}

    public func updateStorefronts(_ storefronts: [String]) {
        self.storefronts = storefronts
    }
}
