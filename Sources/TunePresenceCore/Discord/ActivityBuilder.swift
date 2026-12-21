import Foundation

/// Artwork and links resolved for a track (from the iTunes catalog or an uploaded local artwork).
public struct ResolvedArtwork: Equatable, Sendable, Codable {
    public var imageURL: String
    public var trackViewURL: String?
    public var artistViewURL: String?
    public var collectionViewURL: String?

    public init(
        imageURL: String,
        trackViewURL: String? = nil,
        artistViewURL: String? = nil,
        collectionViewURL: String? = nil
    ) {
        self.imageURL = imageURL
        self.trackViewURL = trackViewURL
        self.artistViewURL = artistViewURL
        self.collectionViewURL = collectionViewURL
    }
}

/// Pure translation from a `NowPlaying` snapshot + resolved artwork into a Discord activity payload.
public enum ActivityBuilder {
    public static let maxTextLength = 128
    public static let maxURLTextLength = 256
    public static let maxButtonURLLength = 512

    /// Returns `nil` when nothing should be shown on Discord (stopped, or paused while hidden).
    public static func activity(
        for nowPlaying: NowPlaying,
        artwork: ResolvedArtwork?,
        options: PresenceOptions,
        now: Date = Date()
    ) -> DiscordActivity? {
        switch nowPlaying.state {
        case .stopped:
            return nil
        case .paused where !options.showWhenPaused:
            return nil
        case .playing, .paused:
            break
        }

        let title = fit(nowPlaying.title, min: 2, max: maxTextLength)
        let secondLine = self.secondLine(for: nowPlaying, style: options.secondLine)
            .map { fit($0, min: 2, max: maxTextLength) }

        var activity = DiscordActivity()
        activity.type = options.activityKind == .listening ? 2 : 0
        activity.statusDisplayType = switch options.statusDisplay {
        case .name: 0
        case .details: 1
        case .state: 2
        }
        activity.details = title
        activity.state = secondLine
        activity.detailsURL = validURL(artwork?.trackViewURL, maxLength: maxURLTextLength)
        activity.stateURL = validURL(artwork?.artistViewURL, maxLength: maxURLTextLength)

        if let artwork, let imageURL = validURL(artwork.imageURL, maxLength: maxButtonURLLength, httpsOnly: true) {
            let albumText = nowPlaying.album.isEmpty ? nowPlaying.title : nowPlaying.album
            activity.assets = DiscordActivity.Assets(
                largeImage: imageURL,
                largeText: fit(albumText, min: 2, max: maxTextLength),
                largeURL: validURL(artwork.collectionViewURL, maxLength: maxURLTextLength)
            )
        }

        if options.showProgress, nowPlaying.state == .playing, nowPlaying.duration > 0 {
            // Anchor the timestamps to the moment the snapshot was taken so that the
            // progress Discord renders stays accurate regardless of when we send it.
            let startSeconds = nowPlaying.sampledAt.timeIntervalSince1970 - max(0, nowPlaying.position)
            let start = Int((startSeconds * 1000).rounded())
            let end = start + Int((nowPlaying.duration * 1000).rounded())
            activity.timestamps = DiscordActivity.Timestamps(start: start, end: end)
        }

        activity.buttons = buttons(for: nowPlaying, artwork: artwork, style: options.buttons)

        return activity
    }

    public static func secondLine(for nowPlaying: NowPlaying, style: SecondLineStyle) -> String? {
        let artist = nowPlaying.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = nowPlaying.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let line: String
        switch style {
        case .artist:
            line = artist
        case .artistAndAlbum:
            if !artist.isEmpty && !album.isEmpty {
                line = "\(artist) • \(album)"
            } else {
                line = artist.isEmpty ? album : artist
            }
        case .album:
            line = album.isEmpty ? artist : album
        }
        return line.isEmpty ? nil : line
    }

    public static func buttons(
        for nowPlaying: NowPlaying,
        artwork: ResolvedArtwork?,
        style: LinkButtonStyle
    ) -> [DiscordActivity.Button]? {
        guard style != .none else { return nil }
        var result: [DiscordActivity.Button] = []

        if style == .appleMusic || style == .both {
            if let url = validURL(artwork?.trackViewURL, maxLength: maxButtonURLLength) {
                result.append(.init(label: "Listen on Apple Music", url: url))
            }
        }
        if style == .spotify || style == .both {
            if let url = spotifySearchURL(title: nowPlaying.title, artist: nowPlaying.artist),
               url.count <= maxButtonURLLength {
                result.append(.init(label: "Search on Spotify", url: url))
            }
        }
        return result.isEmpty ? nil : Array(result.prefix(2))
    }

    public static func spotifySearchURL(title: String, artist: String) -> String? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }
        let query = "artist:\(artist) track:\(trimmedTitle)"
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return "https://open.spotify.com/search/\(encoded)"
    }

    /// Discord requires text fields to be 2...128 characters. Pad short values and ellipsize long ones.
    public static func fit(_ value: String, min minLength: Int = 2, max maxLength: Int = 128) -> String {
        let collapsed = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.isEmpty {
            return String(repeating: " ", count: minLength)
        }
        if collapsed.count < minLength {
            return collapsed.padding(toLength: minLength, withPad: " ", startingAt: 0)
        }
        if collapsed.count > maxLength {
            return String(collapsed.prefix(maxLength - 1)) + "…"
        }
        return collapsed
    }

    public static func validURL(_ value: String?, maxLength: Int, httpsOnly: Bool = false) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        if httpsOnly {
            guard scheme == "https" else { return nil }
        } else {
            guard scheme == "https" || scheme == "http" else { return nil }
        }
        return trimmed
    }
}
