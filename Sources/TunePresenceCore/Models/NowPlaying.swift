import Foundation

/// Playback state reported by a player.
public enum PlaybackState: String, Codable, Sendable, Equatable {
    case playing
    case paused
    case stopped
}

/// A track and a time anchor for projecting its playback position.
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
    /// Which player this snapshot came from.
    public var source: MediaSourceKind = .appleMusic
    /// Optional app name for generic sources (for example "Google Chrome" or "Tidal").
    public var sourceName: String?
    /// Optional remote artwork URL provided by the source (Spotify, browser extension, system Now Playing).
    public var artworkURL: String?
    /// Optional track/page URL provided by the source (Spotify track URL, browser tab URL, …).
    public var sourceURL: String?
    /// Whether transport commands and seeking can control this source.
    public var isControllable: Bool = true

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
        sampledAt: Date = Date(),
        source: MediaSourceKind = .appleMusic,
        sourceName: String? = nil,
        artworkURL: String? = nil,
        sourceURL: String? = nil,
        isControllable: Bool = true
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
        self.source = source
        self.sourceName = sourceName
        self.artworkURL = artworkURL
        self.sourceURL = sourceURL
        self.isControllable = isControllable
    }

    /// Interpolated playback position at `date`.
    public func position(at date: Date = Date()) -> TimeInterval {
        guard state == .playing else { return max(0, position) }
        let raw = max(0, position) + date.timeIntervalSince(sampledAt)
        if duration > 0 { return min(max(0, raw), duration) }
        return max(0, raw)
    }

    /// Remaining playback time at `date`.
    public func remaining(at date: Date = Date()) -> TimeInterval {
        guard duration > 0 else { return 0 }
        return max(0, duration - position(at: date))
    }

    /// An unchanged player sample only advances the existing clock. Keep one anchor so the
    /// entire popover and menu bar do not redraw for every normal position update.
    func continuesPlayback(of previous: NowPlaying, tolerance: TimeInterval = 0.35) -> Bool {
        guard abs(position - previous.position(at: sampledAt)) <= tolerance else { return false }
        var aligned = previous
        aligned.position = position
        aligned.sampledAt = sampledAt
        return aligned == self
    }

    /// A stable identity for the currently loaded track (ignores playback position/state).
    public var trackKey: String {
        if !trackID.isEmpty { return "\(source.rawValue):\(trackID)" }
        return "\(source.rawValue)|\(title)|\(artist)|\(album)"
    }
}
