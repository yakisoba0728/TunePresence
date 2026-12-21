import Foundation

/// STUB — to be replaced by the real AppleScript-backed implementation.
public final class MusicBridge: MusicControlling, @unchecked Sendable {
    public init() {}

    public func fetchNowPlaying() async -> NowPlaying? { nil }

    public func fetchArtworkData() async -> Data? { nil }

    public func send(_ command: PlaybackCommand) async {}

    /// Whether Music.app is currently running.
    public static var isMusicRunning: Bool { false }
}
