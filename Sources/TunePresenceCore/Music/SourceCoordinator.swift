import AppKit
import Foundation
import os

/// Which bridge a selection refers to.
public enum SelectedSource: Equatable, Sendable {
    case none
    case extensionBridge
    case appleMusic
    case spotify
    case mediaRemote
}

/// Pure source-selection policy (unit-testable): playing beats paused; the extension is the most
/// specific source, then Apple Music, Spotify, and finally the system Now Playing session.
public enum SourceSelector {
    public static func choose(
        preferences: SourcePreferences,
        extensionSnapshot: NowPlaying?,
        appleMusicSnapshot: NowPlaying?,
        spotifySnapshot: NowPlaying?,
        systemSnapshot: NowPlaying?,
        spotifyRunning: Bool
    ) -> (source: SelectedSource, snapshot: NowPlaying)? {
        var paused: (SelectedSource, NowPlaying)?

        // 1. Browser extension (YouTube Music, Spotify Web, Tidal Web, other web players).
        if let snapshot = extensionSnapshot, preferences.allows(snapshot.source) {
            if snapshot.state == .playing { return (.extensionBridge, snapshot) }
            paused = (.extensionBridge, snapshot)
        }

        // 2. Apple Music.
        if preferences.appleMusic, let snapshot = appleMusicSnapshot {
            if snapshot.state == .playing { return (.appleMusic, snapshot) }
            if paused == nil { paused = (.appleMusic, snapshot) }
        }

        // 3. Spotify desktop.
        if preferences.spotify, spotifyRunning, let snapshot = spotifySnapshot {
            if snapshot.state == .playing { return (.spotify, snapshot) }
            if paused == nil { paused = (.spotify, snapshot) }
        }

        // 4. System Now Playing (Tidal desktop, other players, browsers).
        if let snapshot = systemSnapshot, preferences.allows(snapshot.source) {
            let handledByAppleMusic = snapshot.source == .appleMusic && preferences.appleMusic
            let handledBySpotify = snapshot.source == .spotify && preferences.spotify && spotifyRunning
            if !handledByAppleMusic && !handledBySpotify {
                if snapshot.state == .playing { return (.mediaRemote, snapshot) }
                if paused == nil { paused = (.mediaRemote, snapshot) }
            }
        }

        if let paused { return paused }
        return nil
    }
}

/// Polls every enabled music source, follows whichever one is playing, and routes transport
/// commands to it. Apple Music and Spotify are read directly; Tidal and other desktop players come
/// from the system Now Playing session; YouTube Music and web players arrive from the optional
/// browser extension.
public final class SourceCoordinator: MusicControlling, @unchecked Sendable {
    public let appleMusic: MusicBridge
    public let spotify: SpotifyBridge
    public let mediaRemote: MediaRemoteBridge
    public let extensionBridge: ExtensionBridge

    private let preferencesProvider: @Sendable () -> SourcePreferences
    private let lock = NSLock()
    private let logger = Logger(subsystem: "dev.tunepresence.app", category: "sources")

    // Protected by `lock`.
    private var active: (any MusicControlling)?
    private var activeSupportsControl = true
    private var appleMusicLastState: PlaybackState?
    private var appleMusicNeedsPoll = true
    private var appleMusicCached: NowPlaying?
    private var spotifyLastState: PlaybackState?
    private var spotifyCached: NowPlaying?
    private var activeTrackKey: String?
    private var appleMusicPollCounter = 0
    private var spotifyPollCounter = 0
    private var extensionListenerWanted = true
    private var observers: [NSObjectProtocol] = []

    /// How often a paused Apple Music is re-checked (change notifications still refresh instantly).
    static let pausedAppleMusicPollEvery = 5
    static let pausedSpotifyPollEvery = 3

    public init(
        preferencesProvider: @escaping @Sendable () -> SourcePreferences = { SourcePreferences() },
        extensionPort: UInt16 = ExtensionBridge.defaultPort,
        startExtensionListener: Bool = true
    ) {
        self.preferencesProvider = preferencesProvider
        self.extensionListenerWanted = startExtensionListener
        self.appleMusic = MusicBridge()
        self.spotify = SpotifyBridge()
        self.mediaRemote = MediaRemoteBridge()
        self.extensionBridge = ExtensionBridge(port: extensionPort)

        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: MusicNotification.playerInfo, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self.appleMusicNeedsPoll = true
            self.lock.unlock()
        })
        if startExtensionListener {
            extensionBridge.start()
        }
    }

    deinit {
        for observer in observers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        extensionBridge.stop()
    }

    // MARK: Status (for the UI)

    public var extensionStatus: ExtensionBridge.Status { extensionBridge.currentStatus }
    public var extensionConnectionInfo: ExtensionBridge.ConnectionInfo { extensionBridge.connectionInfo }
    public var extensionPort: UInt16 { extensionBridge.port }
    public var isMediaRemoteAvailable: Bool { mediaRemote.isAvailable }

    /// The bridge that produced the most recent snapshot (nil when nothing is playing).
    public var activeSourceName: String? {
        lock.lock()
        defer { lock.unlock() }
        switch active {
        case is MusicBridge: return "Apple Music"
        case is SpotifyBridge: return "Spotify"
        case is MediaRemoteBridge: return "System"
        case is ExtensionBridge: return "Extension"
        default: return nil
        }
    }

    // MARK: MusicControlling

    public func fetchNowPlaying() async -> NowPlaying? {
        let preferences = preferencesProvider()
        updateExtensionListener(preferences.browserExtension)

        // Extension (in-memory; effectively free). Ignored entirely while the listener is off.
        let extensionSnapshot: NowPlaying? = preferences.browserExtension ? await extensionBridge.fetchNowPlaying() : nil

        // Apple Music (AppleScript, throttled while paused; change notifications wake it instantly).
        // While throttled, the last real snapshot is reused so paused playback never flickers.
        var appleMusicSnapshot: NowPlaying?
        if preferences.appleMusic {
            if shouldPollAppleMusic() {
                appleMusicSnapshot = await appleMusic.fetchNowPlaying()
                lock.lock()
                appleMusicCached = appleMusicSnapshot
                appleMusicLastState = appleMusicSnapshot?.state
                appleMusicNeedsPoll = false
                lock.unlock()
            } else {
                lock.lock()
                appleMusicSnapshot = appleMusicCached
                lock.unlock()
            }
        } else {
            lock.lock()
            appleMusicCached = nil
            appleMusicLastState = nil
            lock.unlock()
        }

        // Spotify desktop app (AppleScript; skipped entirely when the app is not running).
        let spotifyRunning = preferences.spotify && SpotifyBridge.isRunning
        var spotifySnapshot: NowPlaying?
        if spotifyRunning {
            if shouldPollSpotify() {
                spotifySnapshot = await spotify.fetchNowPlaying()
                lock.lock()
                spotifyCached = spotifySnapshot
                spotifyLastState = spotifySnapshot?.state
                lock.unlock()
            } else {
                lock.lock()
                spotifySnapshot = spotifyCached
                lock.unlock()
            }
        } else {
            lock.lock()
            spotifyCached = nil
            spotifyLastState = nil
            lock.unlock()
        }

        // System Now Playing (Tidal, other desktop players, browsers).
        var systemSnapshot: NowPlaying?
        if preferences.tidal || preferences.otherApps || preferences.youtubeMusic || preferences.spotify {
            systemSnapshot = await mediaRemote.fetchNowPlaying()
        }

        guard let choice = SourceSelector.choose(
            preferences: preferences,
            extensionSnapshot: extensionSnapshot,
            appleMusicSnapshot: appleMusicSnapshot,
            spotifySnapshot: spotifySnapshot,
            systemSnapshot: systemSnapshot,
            spotifyRunning: spotifyRunning
        ) else {
            setActive(nil, supportsControl: true, trackKey: nil)
            return nil
        }

        let source: any MusicControlling
        switch choice.source {
        case .extensionBridge: source = extensionBridge
        case .appleMusic: source = appleMusic
        case .spotify: source = spotify
        case .mediaRemote: source = mediaRemote
        case .none: source = appleMusic
        }
        setActive(source, supportsControl: choice.source != .extensionBridge, trackKey: choice.snapshot.trackKey)
        return choice.snapshot
    }

    public func fetchArtworkData() async -> Data? {
        lock.lock()
        let source = active
        let key = activeTrackKey
        lock.unlock()
        guard let source else { return nil }
        if let key { return await source.fetchArtworkData(for: key) }
        return await source.fetchArtworkData()
    }

    public func fetchArtworkData(for trackKey: String) async -> Data? {
        lock.lock()
        let source = active
        let key = activeTrackKey
        lock.unlock()
        guard let source, key == trackKey else { return nil }
        return await source.fetchArtworkData(for: trackKey)
    }

    public func send(_ command: PlaybackCommand) async {
        guard let source = currentActive() else { return }
        await source.send(command)
    }

    public func seek(to time: TimeInterval) async {
        guard let source = currentActive() else { return }
        await source.seek(to: time)
    }

    public func activeSourceSupportsControl() async -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeSupportsControl
    }

    public func fetchActiveAirPlayDevices() async -> [String] {
        await appleMusic.fetchActiveAirPlayDevices()
    }

    public func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice] {
        await appleMusic.fetchAirPlayDevices()
    }

    @discardableResult
    public func selectAirPlayDevice(named name: String?) async -> Bool {
        await appleMusic.selectAirPlayDevice(named: name)
    }

    // MARK: Internals

    /// Starts or stops the loopback listener when the user turns the browser-extension option on/off.
    private func updateExtensionListener(_ wanted: Bool) {
        lock.lock()
        let changed = extensionListenerWanted != wanted
        extensionListenerWanted = wanted
        lock.unlock()
        guard changed else { return }
        if wanted {
            extensionBridge.start()
        } else {
            extensionBridge.stop()
        }
    }

    private func setActive(_ source: (any MusicControlling)?, supportsControl: Bool, trackKey: String?) {
        lock.lock()
        active = source
        activeSupportsControl = supportsControl
        activeTrackKey = trackKey
        lock.unlock()
    }

    private func currentActive() -> (any MusicControlling)? {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    private func shouldPollAppleMusic() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        appleMusicPollCounter &+= 1
        if appleMusicNeedsPoll { return true }
        switch appleMusicLastState {
        case .playing?: return true
        case .paused?: return appleMusicPollCounter % Self.pausedAppleMusicPollEvery == 0
        case .stopped?, nil: return true // Music may not be running at all; the bridge checks that cheaply.
        }
    }

    private func shouldPollSpotify() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        spotifyPollCounter &+= 1
        switch spotifyLastState {
        case .paused?: return spotifyPollCounter % Self.pausedSpotifyPollEvery == 0
        default: return true
        }
    }
}
