import Foundation

/// How the activity is presented on Discord ("Listening to …" vs "Playing …").
public enum ActivityKind: String, Codable, CaseIterable, Sendable {
    case listening
    case playing
}

/// Which part of the track is shown as the bold activity name.
public enum StatusDisplay: String, Codable, CaseIterable, Sendable {
    case name
    case details
    case state
}

/// What the second text line of the Discord activity contains.
public enum SecondLineStyle: String, Codable, CaseIterable, Sendable {
    case artist
    case artistAndAlbum
    case album
}

/// Buttons shown on the Discord activity card.
public enum LinkButtonStyle: String, Codable, CaseIterable, Sendable {
    case none
    case appleMusic
    case spotify
    case both
}

/// Where local (non-catalog) artwork is uploaded so Discord can display it.
public enum ArtworkHost: String, Codable, CaseIterable, Sendable {
    case litterbox
    case imgbb
}

/// Which iTunes storefronts are searched for artwork and links.
public enum CatalogRegion: String, Codable, CaseIterable, Sendable {
    case automatic
    case unitedStates
    case japan
    case southKorea

    /// Storefront codes in the order they are tried.
    public var storefronts: [String] {
        switch self {
        case .automatic: return ["US", "JP", "KR"]
        case .unitedStates: return ["US"]
        case .japan: return ["JP", "US"]
        case .southKorea: return ["KR", "US"]
        }
    }
}

/// User-tunable options that influence the Discord activity payload.
public struct PresenceOptions: Equatable, Sendable, Codable {
    /// Public Discord application ID used for the Rich Presence.
    public static let defaultClientID = "773825528921849856"

    public var activityKind: ActivityKind = .listening
    public var statusDisplay: StatusDisplay = .details
    public var secondLine: SecondLineStyle = .artistAndAlbum
    public var showWhenPaused: Bool = false
    public var showProgress: Bool = true
    public var buttons: LinkButtonStyle = .appleMusic
    public var useCatalogArtwork: Bool = true
    /// Local covers are only uploaded when the user enables this option.
    public var uploadLocalArtwork: Bool = false
    public var catalogRegion: CatalogRegion = .automatic
    /// Append the active AirPlay output device (e.g. "HomePod") to the second line.
    public var mentionAirPlayDevice: Bool = false
    /// Optional fixed image URL (or Discord asset key) used instead of the album artwork.
    public var largeImageOverride: String = ""
    /// Optional public image URL shown as the small badge on the Discord card.
    public var smallImageURL: String = ""
    /// Host used for uploading local artwork when the catalog has no match.
    public var artworkHost: ArtworkHost = .litterbox
    /// API key for imgbb.com (required when `artworkHost == .imgbb`).
    public var imgbbAPIKey: String = ""
    /// When enabled, the two text lines are rendered from `detailsTemplate` / `stateTemplate`.
    public var useCustomTemplate: Bool = false
    public var detailsTemplate: String = "{title}"
    public var stateTemplate: String = "{artist} • {album}"
    /// Accept now-playing updates from the browser extension (loopback listener on 127.0.0.1:47391).
    public var extensionListenerEnabled: Bool = true
    /// Opt-in: use the album's animated cover (GIF via ImgBB) instead of the static artwork.
    public var animatedArtwork: Bool = false
    // Enabled music sources.
    public var sourceAppleMusic: Bool = true
    public var sourceSpotify: Bool = true
    public var sourceTidal: Bool = true
    public var sourceYouTubeMusic: Bool = true
    public var sourceOtherApps: Bool = true
    public var pollInterval: TimeInterval = 1.0
    public var discordClientID: String = PresenceOptions.defaultClientID

    public init() {}

    enum CodingKeys: String, CodingKey {
        case activityKind, statusDisplay, secondLine, showWhenPaused, showProgress, buttons
        case useCatalogArtwork, uploadLocalArtwork, catalogRegion, mentionAirPlayDevice
        case largeImageOverride, smallImageURL, artworkHost, imgbbAPIKey
        case useCustomTemplate, detailsTemplate, stateTemplate
        case sourceAppleMusic, sourceSpotify, sourceTidal, sourceYouTubeMusic, sourceOtherApps
        case extensionListenerEnabled, animatedArtwork
        case pollInterval, discordClientID
    }

    /// Tolerant decoding: every field falls back to its default when missing (forward/backward compatible).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PresenceOptions()
        self.activityKind = (try? container.decodeIfPresent(ActivityKind.self, forKey: .activityKind)) ?? defaults.activityKind
        self.statusDisplay = (try? container.decodeIfPresent(StatusDisplay.self, forKey: .statusDisplay)) ?? defaults.statusDisplay
        self.secondLine = (try? container.decodeIfPresent(SecondLineStyle.self, forKey: .secondLine)) ?? defaults.secondLine
        self.showWhenPaused = (try? container.decodeIfPresent(Bool.self, forKey: .showWhenPaused)) ?? defaults.showWhenPaused
        self.showProgress = (try? container.decodeIfPresent(Bool.self, forKey: .showProgress)) ?? defaults.showProgress
        self.buttons = (try? container.decodeIfPresent(LinkButtonStyle.self, forKey: .buttons)) ?? defaults.buttons
        self.useCatalogArtwork = (try? container.decodeIfPresent(Bool.self, forKey: .useCatalogArtwork)) ?? defaults.useCatalogArtwork
        self.uploadLocalArtwork = (try? container.decodeIfPresent(Bool.self, forKey: .uploadLocalArtwork)) ?? defaults.uploadLocalArtwork
        self.catalogRegion = (try? container.decodeIfPresent(CatalogRegion.self, forKey: .catalogRegion)) ?? defaults.catalogRegion
        self.mentionAirPlayDevice = (try? container.decodeIfPresent(Bool.self, forKey: .mentionAirPlayDevice)) ?? defaults.mentionAirPlayDevice
        self.largeImageOverride = (try? container.decodeIfPresent(String.self, forKey: .largeImageOverride)) ?? defaults.largeImageOverride
        self.smallImageURL = (try? container.decodeIfPresent(String.self, forKey: .smallImageURL)) ?? defaults.smallImageURL
        self.artworkHost = (try? container.decodeIfPresent(ArtworkHost.self, forKey: .artworkHost)) ?? defaults.artworkHost
        self.imgbbAPIKey = (try? container.decodeIfPresent(String.self, forKey: .imgbbAPIKey)) ?? defaults.imgbbAPIKey
        self.useCustomTemplate = (try? container.decodeIfPresent(Bool.self, forKey: .useCustomTemplate)) ?? defaults.useCustomTemplate
        self.detailsTemplate = (try? container.decodeIfPresent(String.self, forKey: .detailsTemplate)) ?? defaults.detailsTemplate
        self.stateTemplate = (try? container.decodeIfPresent(String.self, forKey: .stateTemplate)) ?? defaults.stateTemplate
        self.sourceAppleMusic = (try? container.decodeIfPresent(Bool.self, forKey: .sourceAppleMusic)) ?? defaults.sourceAppleMusic
        self.sourceSpotify = (try? container.decodeIfPresent(Bool.self, forKey: .sourceSpotify)) ?? defaults.sourceSpotify
        self.sourceTidal = (try? container.decodeIfPresent(Bool.self, forKey: .sourceTidal)) ?? defaults.sourceTidal
        self.sourceYouTubeMusic = (try? container.decodeIfPresent(Bool.self, forKey: .sourceYouTubeMusic)) ?? defaults.sourceYouTubeMusic
        self.sourceOtherApps = (try? container.decodeIfPresent(Bool.self, forKey: .sourceOtherApps)) ?? defaults.sourceOtherApps
        self.extensionListenerEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .extensionListenerEnabled)) ?? defaults.extensionListenerEnabled
        self.animatedArtwork = (try? container.decodeIfPresent(Bool.self, forKey: .animatedArtwork)) ?? defaults.animatedArtwork
        let interval = (try? container.decodeIfPresent(TimeInterval.self, forKey: .pollInterval)) ?? defaults.pollInterval
        self.pollInterval = interval > 0 ? interval : defaults.pollInterval
        let clientID = (try? container.decodeIfPresent(String.self, forKey: .discordClientID)) ?? defaults.discordClientID
        self.discordClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaults.discordClientID : clientID
    }
}
