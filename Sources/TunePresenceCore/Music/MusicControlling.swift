import Foundation

/// Playback transport commands that can be forwarded to Apple Music.
public enum PlaybackCommand: Sendable, Equatable {
    case playPause
    case next
    case previous
}

/// Abstraction over Apple Music (Music.app) so the presence logic can be tested with fakes.
public protocol MusicControlling: Sendable {
    /// Returns the current snapshot, or `nil` when Music is not running or has no current track.
    func fetchNowPlaying() async -> NowPlaying?

    /// Returns the raw artwork data of the current track (PNG/JPEG), if available.
    func fetchArtworkData() async -> Data?

    /// Sends a transport command to Music.
    func send(_ command: PlaybackCommand) async

    /// Names of the AirPlay output devices that are currently active (excluding the Mac itself).
    func fetchActiveAirPlayDevices() async -> [String]

    /// Moves the playback position of the current track to `time` seconds.
    func seek(to time: TimeInterval) async
}

public extension MusicControlling {
    /// Bridges that cannot query AirPlay return an empty array.
    func fetchActiveAirPlayDevices() async -> [String] { [] }

    /// Bridges that cannot seek do nothing.
    func seek(to time: TimeInterval) async {}
}

public enum MusicNotification {
    /// Distributed notification posted by Music.app whenever playback state or track changes.
    /// User info keys include `Name`, `Artist`, `Album`, `Duration`, `Player State`, `Playback Rate`.
    public static let playerInfo = Notification.Name("com.apple.Music.playerInfo")
}

public enum MusicApp {
    public static let bundleIdentifier = "com.apple.Music"
    public static let name = "Music"
}
