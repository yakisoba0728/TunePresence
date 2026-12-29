import Foundation

/// Playback transport commands for a controllable source.
public enum PlaybackCommand: Sendable, Equatable {
    case playPause
    case next
    case previous
}

/// A playback source or a coordinator that routes requests to the active source.
public protocol MusicControlling: Sendable {
    /// Returns the current snapshot, or `nil` when there is no current track.
    func fetchNowPlaying() async -> NowPlaying?

    /// Returns the raw artwork data of the current track (PNG/JPEG), if available.
    func fetchArtworkData() async -> Data?

    /// Returns artwork data only if it still belongs to `trackKey` (prevents a source switch from
    /// storing the new track's cover under the previous track's key).
    func fetchArtworkData(for trackKey: String) async -> Data?

    /// Local artwork only, for private listening. No network request may be started by this call.
    func fetchLocalArtworkData(for trackKey: String) async -> Data?

    /// Sends a transport command to the active source.
    func send(_ command: PlaybackCommand) async

    /// Names of the AirPlay output devices that are currently active (excluding the Mac itself).
    func fetchActiveAirPlayDevices() async -> [String]

    /// Every AirPlay output known to the source (including the Mac itself), for an output picker.
    func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice]

    /// Switches the AirPlay output to `name`, or back to the Mac when `nil`. Returns success.
    @discardableResult
    func selectAirPlayDevice(named name: String?) async -> Bool

    /// Moves the playback position of the current track to `time` seconds.
    func seek(to time: TimeInterval) async

    /// Whether the currently active source supports transport commands and seeking.
    func activeSourceSupportsControl() async -> Bool
}

public extension MusicControlling {
    /// Simple bridges ignore the expected key and just return their current artwork.
    func fetchArtworkData(for trackKey: String) async -> Data? {
        await fetchArtworkData()
    }

    /// A bridge must explicitly opt in to local-only reads.
    func fetchLocalArtworkData(for trackKey: String) async -> Data? { nil }

    /// Bridges that cannot query AirPlay return an empty array.
    func fetchActiveAirPlayDevices() async -> [String] { [] }

    /// Bridges that report only active outputs can still populate the combined query.
    func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice] {
        await fetchActiveAirPlayDevices().map {
            MusicBridge.AirPlayDevice(name: $0, kind: "unknown", isActive: true, isAvailable: true)
        }
    }

    @discardableResult
    func selectAirPlayDevice(named name: String?) async -> Bool { false }

    /// Bridges that cannot seek do nothing.
    func seek(to time: TimeInterval) async {}

    /// Simple bridges are always controllable.
    func activeSourceSupportsControl() async -> Bool { true }
}

public enum MusicNotification {
    /// Distributed notification posted by Music.app whenever playback state or track changes.
    /// User info keys include `Name`, `Artist`, `Album`, `Duration`, `Player State`, `Playback Rate`.
    public static let playerInfo = Notification.Name("com.apple.Music.playerInfo")
    /// A wake-up hint only. Polling remains the fallback on clients without notifications.
    static let spotifyPlayerInfo = Notification.Name("com.spotify.client.PlaybackStateChanged")
}

public enum MusicApp {
    public static let bundleIdentifier = "com.apple.Music"
    public static let name = "Music"
}
