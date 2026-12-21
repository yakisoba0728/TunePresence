import Foundation

/// Playback state reported by Apple Music.
public enum PlaybackState: String, Codable, Sendable, Equatable {
    case playing
    case paused
    case stopped
}

/// A snapshot of what Apple Music is currently playing.
public struct NowPlaying: Equatable, Sendable, Codable {
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var duration: TimeInterval
    /// Playback position at the moment the snapshot was taken.
    public var position: TimeInterval
    public var state: PlaybackState
    /// Apple Music persistent track ID (stable across launches for the same library item).
    public var trackID: String
    public var databaseID: Int
    public var year: Int
    /// When the snapshot was taken. Used to interpolate the live playback position.
    public var sampledAt: Date

    public init(
        title: String,
        artist: String,
        album: String = "",
        albumArtist: String = "",
        duration: TimeInterval = 0,
        position: TimeInterval = 0,
        state: PlaybackState = .playing,
        trackID: String = "",
        databaseID: Int = 0,
        year: Int = 0,
        sampledAt: Date = Date()
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.duration = duration
        self.position = position
        self.state = state
        self.trackID = trackID
        self.databaseID = databaseID
        self.year = year
        self.sampledAt = sampledAt
    }

    /// Interpolated playback position at `date`.
    public func position(at date: Date = Date()) -> TimeInterval {
        guard state == .playing else { return max(0, position) }
        let raw = max(0, position) + date.timeIntervalSince(sampledAt)
        if duration > 0 { return min(raw, duration) }
        return max(0, raw)
    }

    /// Remaining playback time at `date`.
    public func remaining(at date: Date = Date()) -> TimeInterval {
        guard duration > 0 else { return 0 }
        return max(0, duration - position(at: date))
    }

    /// A stable identity for the currently loaded track (ignores playback position/state).
    public var trackKey: String {
        if !trackID.isEmpty { return trackID }
        return "\(title)|\(artist)|\(album)"
    }
}
