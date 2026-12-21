import AppKit
import Foundation
import os

/// AppleScript bridge to the Spotify desktop app (Spotify for Mac ships a scripting dictionary).
public final class SpotifyBridge: MusicControlling, @unchecked Sendable {
    public static let bundleIdentifier = "com.spotify.client"
    public static let displayName = "Spotify"
    static let metadataTimeout: TimeInterval = 4
    static let commandTimeout: TimeInterval = 3

    // Same gate design as MusicBridge: scripts run on a concurrent worker queue (so a hung script
    // that already timed out never blocks the next call), serialized by a state queue, with the
    // timeout starting when the script actually begins executing.
    private let stateQueue = DispatchQueue(label: "com.tunepresence.spotifybridge.state")
    private let workerQueue = DispatchQueue(label: "com.tunepresence.spotifybridge.worker", qos: .userInitiated, attributes: .concurrent)
    private let timerQueue = DispatchQueue(label: "com.tunepresence.spotifybridge.timer", qos: .userInitiated)
    private let lock = NSLock()
    private var cachedArtworkURL: String?
    // Confined to `stateQueue`:
    private var generation: UInt64 = 0
    private var isExecuting = false
    private var pendingStarters: [() -> Void] = []
    private let logger = Logger(subsystem: "dev.tunepresence.app", category: "spotify")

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
        guard Self.isRunning else { return nil }
        guard let descriptor = await run(Self.metadataScript, timeout: Self.metadataTimeout) else { return nil }
        let snapshot = Self.parseNowPlaying(from: descriptor, sampledAt: Date())
        if let snapshot {
            // Always overwrite (including with nil) so a previous track's cover never leaks through.
            lock.lock()
            cachedArtworkURL = snapshot.artworkURL
            lock.unlock()
        }
        return snapshot
    }

    public func fetchArtworkData() async -> Data? {
        guard Self.isRunning else { return nil }
        var urlString: String?
        lock.lock()
        urlString = cachedArtworkURL
        lock.unlock()
        if urlString == nil, let descriptor = await run(Self.artworkURLScript, timeout: 3) {
            urlString = SafeURL.validate(descriptor.stringValue)
        }
        return await SafeImageDownloader.data(from: urlString, maxBytes: 8 * 1024 * 1024)
    }

    public func send(_ command: PlaybackCommand) async {
        guard Self.isRunning else { return }
        let source: String
        switch command {
        case .playPause: source = Self.playPauseScript
        case .next: source = Self.nextTrackScript
        case .previous: source = Self.previousTrackScript
        }
        _ = await run(source, timeout: Self.commandTimeout)
    }

    public func seek(to time: TimeInterval) async {
        guard Self.isRunning else { return }
        _ = await run(Self.seekScript(seconds: time), timeout: Self.commandTimeout)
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
        let trackURL = validHTTPS(descriptor.atIndex(7)?.stringValue)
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

    // MARK: Execution

    /// Runs an AppleScript off the main thread, serialized with other Spotify scripts, returning
    /// nil on error or when `timeout` elapses after the script started executing.
    private func run(_ source: String, timeout: TimeInterval) async -> NSAppleEventDescriptor? {
        await withCheckedContinuation { (continuation: CheckedContinuation<NSAppleEventDescriptor?, Never>) in
            let gate = OnceGate<NSAppleEventDescriptor?>(continuation)
            stateQueue.async {
                self.enqueue(source: source, timeout: timeout, gate: gate)
            }
        }
    }

    // MARK: Gate (stateQueue only)

    private func enqueue(source: String, timeout: TimeInterval, gate: OnceGate<NSAppleEventDescriptor?>) {
        guard isExecuting else {
            beginExecution(source: source, timeout: timeout, gate: gate)
            return
        }
        pendingStarters.append { [weak self] in
            guard let self else {
                gate.resume(nil)
                return
            }
            self.beginExecution(source: source, timeout: timeout, gate: gate)
        }
    }

    private func beginExecution(source: String, timeout: TimeInterval, gate: OnceGate<NSAppleEventDescriptor?>) {
        generation &+= 1
        let token = generation
        isExecuting = true

        workerQueue.async { [weak self] in
            let result = Self.execute(source)
            guard let self else {
                gate.resume(result)
                return
            }
            self.stateQueue.async {
                self.finish(token: token, result: result, gate: gate)
            }
        }
        timerQueue.asyncAfter(deadline: .now() + max(0.01, timeout)) { [weak self] in
            guard let self else { return }
            self.stateQueue.async {
                self.finish(token: token, result: nil, gate: gate)
            }
        }
    }

    private func finish(token: UInt64, result: NSAppleEventDescriptor?, gate: OnceGate<NSAppleEventDescriptor?>) {
        // A late result from an execution that already timed out is stale and ignored.
        guard isExecuting, token == generation else { return }
        isExecuting = false
        gate.resume(result)
        if !pendingStarters.isEmpty {
            let startNext = pendingStarters.removeFirst()
            startNext()
        }
    }

    private static func execute(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        guard error == nil, result.descriptorType != 0 else { return nil }
        return result
    }
}

/// Resumes a continuation exactly once even when both the work item and the timeout fire.
final class OnceGate<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
