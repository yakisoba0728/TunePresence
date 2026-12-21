import Foundation

/// The player a `NowPlaying` snapshot came from.
public enum MediaSourceKind: String, Codable, Sendable, CaseIterable {
    case appleMusic
    case spotify
    case tidal
    case youtubeMusic
    case browser
    case system

    /// English fallback name; the UI prefers the localized `source.<rawValue>` key.
    public var defaultName: String {
        switch self {
        case .appleMusic: return "Apple Music"
        case .spotify: return "Spotify"
        case .tidal: return "Tidal"
        case .youtubeMusic: return "YouTube Music"
        case .browser: return "Browser"
        case .system: return "Now Playing"
        }
    }

    /// SF Symbol shown next to the source name in the UI.
    public var symbolName: String {
        switch self {
        case .appleMusic: return "music.note"
        case .spotify: return "waveform"
        case .tidal: return "drop.fill"
        case .youtubeMusic: return "play.rectangle.fill"
        case .browser: return "globe"
        case .system: return "speaker.wave.2.fill"
        }
    }

    /// Maps a running application's bundle identifier to a source kind.
    public static func from(bundleIdentifier: String?, appName: String?) -> MediaSourceKind {
        let bundle = bundleIdentifier?.lowercased() ?? ""
        let name = appName?.lowercased() ?? ""
        if bundle == "com.apple.music" || name == "music" { return .appleMusic }
        if bundle == "com.spotify.client" || name == "spotify" { return .spotify }
        if bundle.hasPrefix("com.tidal") || name.contains("tidal") { return .tidal }
        if bundle.contains("youtube-music") || bundle.contains("youtubemusic") || name.contains("youtube music") { return .youtubeMusic }
        if bundle == "com.google.chrome" || bundle == "com.brave.browser" || bundle == "com.microsoft.edgemac"
            || bundle == "company.thebrowser.browser" || bundle == "com.apple.safari" || bundle == "org.mozilla.firefox"
            || bundle == "com.vivaldi.vivaldi" || bundle == "com.operasoftware.opera" || bundle == "ai.perplexity.comet"
            || name.contains("chrome") || name.contains("safari") || name.contains("firefox") || name.contains("edge") || name.contains("brave") || name.contains("arc") {
            return .browser
        }
        return .system
    }
}

/// Which sources the user wants TunePresence to follow.
public struct SourcePreferences: Equatable, Sendable {
    public var appleMusic: Bool
    public var spotify: Bool
    public var tidal: Bool
    public var youtubeMusic: Bool
    public var otherApps: Bool
    /// Whether the loopback listener for the browser extension should run.
    public var browserExtension: Bool

    public init(
        appleMusic: Bool = true,
        spotify: Bool = true,
        tidal: Bool = true,
        youtubeMusic: Bool = true,
        otherApps: Bool = true,
        browserExtension: Bool = true
    ) {
        self.appleMusic = appleMusic
        self.spotify = spotify
        self.tidal = tidal
        self.youtubeMusic = youtubeMusic
        self.otherApps = otherApps
        self.browserExtension = browserExtension
    }

    public init(options: PresenceOptions) {
        self.appleMusic = options.sourceAppleMusic
        self.spotify = options.sourceSpotify
        self.tidal = options.sourceTidal
        self.youtubeMusic = options.sourceYouTubeMusic
        self.otherApps = options.sourceOtherApps
        self.browserExtension = options.extensionListenerEnabled
    }

    /// Whether a snapshot from `kind` is allowed by these preferences.
    public func allows(_ kind: MediaSourceKind) -> Bool {
        switch kind {
        case .appleMusic: return appleMusic
        case .spotify: return spotify
        case .tidal: return tidal
        case .youtubeMusic: return youtubeMusic
        case .browser, .system: return otherApps
        }
    }
}
