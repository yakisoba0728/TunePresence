import AppKit
import Foundation

/// AppleScript bridge to the Spotify desktop app (Spotify for Mac ships a scripting dictionary).
public final class SpotifyBridge: DesktopPlayer, @unchecked Sendable {
    public static let bundleIdentifier = "com.spotify.client"
    public static let displayName = "Spotify"
    static let metadataTimeout: TimeInterval = 4
    static let commandTimeout: TimeInterval = 3

    private let runner = AppleScriptRunner(label: "spotifybridge")
    private let lock = NSLock()
    private var lastTrack: NowPlaying?

    public init() {}

    /// Whether the Spotify desktop app is currently running. Never launches Spotify.
    public static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    // MARK: AppleScript sources

    static let metadataScript = """
    with timeout of 4 seconds
        tell application "Spotify"
            set stateText to (player state as text)
            if stateText is not "playing" and stateText is not "paused" then return {stateText}
            try
                set t to current track
            on error
                return {stateText}
            end try
            set trackName to ""
            set artistName to ""
            set albumName to ""
            set durationValue to 0.0
            set positionValue to 0.0
            set trackURL to ""
            set artworkURL to ""
            try
                set v to name of t
                if v is not missing value then set trackName to (v as text)
            end try
            try
                set v to artist of t
                if v is not missing value then set artistName to (v as text)
            end try
            try
                set v to album of t
                if v is not missing value then set albumName to (v as text)
            end try
            try
                set durationValue to (duration of t as real)
            end try
            try
                set positionValue to (player position as real)
            end try
            try
                set v to spotify url of t
                if v is not missing value then set trackURL to (v as text)
            end try
            try
                set v to artwork url of t
                if v is not missing value then set artworkURL to (v as text)
            end try
            return {stateText, trackName, artistName, albumName, durationValue, positionValue, trackURL, artworkURL}
        end tell
    end timeout
    """

    static let artworkURLScript = """
    with timeout of 3 seconds
        tell application "Spotify"
            try
                set v to artwork url of current track
                if v is missing value then return ""
                return (v as text)
            on error
                return ""
            end try
        end tell
    end timeout
    """

    static let positionScript = """
    with timeout of 3 seconds
        tell application "Spotify"
            set stateText to (player state as text)
            if stateText is not "playing" then return {stateText}
            set trackIdentity to (spotify url of current track as text)
            return {stateText, trackIdentity, (player position as real)}
        end tell
    end timeout
    """

    func samplePosition(for previous: NowPlaying) async -> DesktopSample {
        let identity = previous.sourceURL ?? ""
        guard !identity.isEmpty else { return .needsMetadata }
        guard Self.isRunning else { return .unavailable }
        let result = await runner.runScript(Self.positionScript, timeout: 4) {
            DesktopSample.parse($0, previous: previous, identity: identity, now: Date())
        }
        switch result {
        case .value(let sample): return sample
        case .failed: return .needsMetadata
        case .timedOut: return .unavailable
        }
    }

    static let playPauseScript = """
    with timeout of 3 seconds
        tell application "Spotify" to playpause
    end timeout
    """

    static let nextTrackScript = """
    with timeout of 3 seconds
        tell application "Spotify" to next track
    end timeout
    """

    static let previousTrackScript = """
    with timeout of 3 seconds
        tell application "Spotify" to previous track
    end timeout
    """

    static func seekScript(seconds: TimeInterval) -> String {
        let clamped = seconds.isFinite && seconds > 0 ? seconds : 0
        let value = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clamped)
        return """
        with timeout of 3 seconds
            tell application "Spotify" to set player position to \(value)
        end timeout
        """
    }

    // MARK: MusicControlling

    public func fetchNowPlaying() async -> NowPlaying? {
        var sample: NowPlaying?
        if Self.isRunning {
            let result = await runner.runScript(Self.metadataScript, timeout: Self.metadataTimeout) {
                Self.parseNowPlaying(from: $0, sampledAt: Date())
            }
            if case .value(let value) = result { sample = value }
        }
        lock.withLock { lastTrack = sample }
        return sample
    }

    public func fetchArtworkData() async -> Data? {
        guard Self.isRunning else { return nil }
        if let url = lock.withLock({ lastTrack?.artworkURL }) {
            return await SafeImageDownloader.data(from: url, maxBytes: 8 * 1024 * 1024)
        }
        let result = await runner.runScript(Self.artworkURLScript, timeout: 3) { SafeURL.validate($0.stringValue) }
        guard case .value(let url?) = result else { return nil }
        return await SafeImageDownloader.data(from: url, maxBytes: 8 * 1024 * 1024)
    }

    public func fetchArtworkData(for trackKey: String) async -> Data? {
        guard let track = lock.withLock({ lastTrack }), track.trackKey == trackKey, let url = track.artworkURL else { return nil }
        let data = await SafeImageDownloader.data(from: url, maxBytes: 8 * 1024 * 1024)
        guard lock.withLock({ lastTrack?.trackKey }) == trackKey else { return nil }
        return data
    }

    public func send(_ command: PlaybackCommand) async {
        guard Self.isRunning else { return }
        let source: String
        switch command {
        case .playPause: source = Self.playPauseScript
        case .next: source = Self.nextTrackScript
        case .previous: source = Self.previousTrackScript
        }
        _ = await runner.runScript(source, timeout: Self.commandTimeout) { _ in () }
    }

    public func seek(to time: TimeInterval) async {
        guard Self.isRunning else { return }
        _ = await runner.runScript(Self.seekScript(seconds: time), timeout: Self.commandTimeout) { _ in () }
    }

    // MARK: Parsing (pure, unit-testable)

    static func parseNowPlaying(from descriptor: NSAppleEventDescriptor, sampledAt: Date) -> NowPlaying? {
        let count = descriptor.numberOfItems
        guard count >= 1, let stateText = descriptor.atIndex(1)?.stringValue?.lowercased() else { return nil }
        let state: PlaybackState
        switch stateText {
        case "playing": state = .playing
        case "paused": state = .paused
        default: return nil
        }
        guard count >= 8 else { return nil }
        let title = descriptor.atIndex(2)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        let artist = descriptor.atIndex(3)?.stringValue ?? ""
        let album = descriptor.atIndex(4)?.stringValue ?? ""
        let rawDuration = finite(descriptor.atIndex(5)?.doubleValue ?? 0)
        // Spotify's AppleScript dictionary reports the track duration in milliseconds.
        let duration = rawDuration > 0 ? min(rawDuration / 1000, 86_400) : 0
        var position = max(0, finite(descriptor.atIndex(6)?.doubleValue ?? 0))
        if duration > 0 { position = min(position, duration) }
        let rawTrack = descriptor.atIndex(7)?.stringValue
        let trackURL = SpotifyLink.canonicalURL(rawTrack) ?? validHTTPS(rawTrack)
        let artworkURL = validHTTPS(descriptor.atIndex(8)?.stringValue)
        let trackID: String
        if let trackURL, let last = URL(string: trackURL)?.lastPathComponent, !last.isEmpty {
            trackID = last
        } else {
            trackID = "\(title)|\(artist)|\(album)"
        }
        return NowPlaying(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            state: state,
            trackID: trackID,
            sampledAt: sampledAt,
            source: .spotify,
            sourceName: Self.displayName,
            artworkURL: artworkURL,
            sourceURL: trackURL,
            isControllable: true
        )
    }

    private static func finite(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }

    private static func validHTTPS(_ value: String?) -> String? {
        SafeURL.validate(value)
    }
}

enum SpotifyLink {
    /// Keep an exact track/episode when available, discarding sharing query parameters.
    /// Playlist and album pages are not evidence of the current track, so use search for those.
    static func canonicalURL(_ value: String?) -> String? {
        guard let value else { return nil }
        let parts: [Substring]
        if value.hasPrefix("spotify:") {
            parts = Array(value.split(separator: ":").dropFirst())
        } else {
            guard let url = URL(string: value), url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == "open.spotify.com" else { return nil }
            let path = url.path.split(separator: "/")
            parts = Array(path.first?.hasPrefix("intl-") == true ? path.dropFirst() : path[...])
        }
        guard parts.count == 2, ["track", "episode"].contains(String(parts[0])),
              parts[1].utf8.count == 22, parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return "https://open.spotify.com/\(parts[0])/\(parts[1])"
    }
}
