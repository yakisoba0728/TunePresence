import Foundation

/// Abstraction over the artwork/link catalog so orchestration can be tested with fakes.
public protocol CatalogMatching: Sendable {
    /// Looks up artwork and links for the given track. Returns `nil` when no confident match exists.
    func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork?
    func clearCache() async
    func updateStorefronts(_ storefronts: [String]) async
}

extension ITunesCatalog: CatalogMatching {}
