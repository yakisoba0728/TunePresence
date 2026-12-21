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

    /// Returns artwork data only if it still belongs to `trackKey` (prevents a source switch from
    /// storing the new track's cover under the previous track's key).
    func fetchArtworkData(for trackKey: String) async -> Data?

    /// Sends a transport command to Music.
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

    /// Bridges that cannot query AirPlay return an empty array.
    func fetchActiveAirPlayDevices() async -> [String] { [] }

    /// Bridges without AirPlay output control report no devices and refuse switching.
    func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice] { [] }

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
}

public enum MusicApp {
    public static let bundleIdentifier = "com.apple.Music"
    public static let name = "Music"
}
