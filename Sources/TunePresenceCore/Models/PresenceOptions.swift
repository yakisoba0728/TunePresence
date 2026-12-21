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
    public var uploadLocalArtwork: Bool = true
    public var storefronts: [String] = ["US", "JP", "KR"]
    public var pollInterval: TimeInterval = 1.0
    public var discordClientID: String = PresenceOptions.defaultClientID

    public init() {}
}
