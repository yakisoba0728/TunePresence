import Foundation

public enum SelectedSource: Equatable, Sendable {
    case none
    case extensionBridge
    case appleMusic
    case spotify
    case mediaRemote
}

/// Playing beats paused. Within a group prefer a browser playback report, then direct
/// desktop integrations, then the system session. Polling can stop at the first winner.
public enum SourceSelector {
    typealias Choice = (source: SelectedSource, snapshot: NowPlaying)

    struct Candidates {
        let preferences: SourcePreferences
        private(set) var best: Choice?

        init(_ preferences: SourcePreferences) {
            self.preferences = preferences
        }

        var needsMore: Bool { best?.snapshot.state != .playing }

        mutating func consider(_ snapshot: NowPlaying?, from source: SelectedSource, spotifyRunning: Bool = false) {
            guard needsMore, let snapshot, snapshot.state != .stopped, preferences.allows(snapshot.source) else { return }
            switch source {
            case .extensionBridge: guard preferences.browserExtension else { return }
            case .appleMusic: guard preferences.appleMusic else { return }
            case .spotify: guard preferences.spotify, spotifyRunning else { return }
            case .mediaRemote:
                guard snapshot.source != .appleMusic, !(snapshot.source == .spotify && spotifyRunning) else { return }
            case .none: return
            }
            if snapshot.state == .playing || best == nil { best = (source, snapshot) }
        }
    }

    public static func choose(
        preferences: SourcePreferences,
        extensionSnapshot: NowPlaying?,
        appleMusicSnapshot: NowPlaying?,
        spotifySnapshot: NowPlaying?,
        systemSnapshot: NowPlaying?,
        spotifyRunning: Bool
    ) -> (source: SelectedSource, snapshot: NowPlaying)? {
        var candidates = Candidates(preferences)
        candidates.consider(extensionSnapshot, from: .extensionBridge)
        candidates.consider(appleMusicSnapshot, from: .appleMusic)
        candidates.consider(spotifySnapshot, from: .spotify, spotifyRunning: spotifyRunning)
        candidates.consider(systemSnapshot, from: .mediaRemote, spotifyRunning: spotifyRunning)
        return candidates.best
    }
}

/// Follows whichever enabled source is playing and routes transport commands to it.
public final class SourceCoordinator: MusicControlling, @unchecked Sendable {
    public let appleMusic: MusicBridge
    public let spotify: SpotifyBridge
    public let mediaRemote: MediaRemoteBridge
    public let extensionBridge: ExtensionBridge

    private let preferencesProvider: @Sendable () -> SourcePreferences
    private let lock = NSLock()

    private struct Route {
        let source: any MusicControlling
        let bridge: SelectedSource
        let kind: MediaSourceKind
        let key: String
        let canControl: Bool
    }

    // All mutable state is accessed under lock. No lock is held across an await.
    private var active: Route?
    private var selectionGeneration: UInt64 = 0
    private var appleProbe = DesktopProbe()
    private var spotifyProbe = DesktopProbe()
    private var extensionListenerWanted: Bool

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
        if startExtensionListener { extensionBridge.start() }
    }

    deinit { extensionBridge.stop() }

    public var extensionStatus: ExtensionBridge.Status { extensionBridge.currentStatus }
    public var extensionConnectionInfo: ExtensionBridge.ConnectionInfo { extensionBridge.connectionInfo }
    public var extensionPort: UInt16 { extensionBridge.port }
    public var isMediaRemoteAvailable: Bool { mediaRemote.isAvailable }

    public var activeSourceName: String? {
        switch lock.withLock({ active?.bridge }) {
        case .appleMusic?: return "Apple Music"
        case .spotify?: return "Spotify"
        case .mediaRemote?: return "System"
        case .extensionBridge?: return "Extension"
        default: return nil
        }
    }

    /// Allocate the sequence number in the same order the controller starts its reads,
    /// before hopping off the main actor to probe players. A slower earlier read must not
    /// change the route for transport or artwork after a new presentation has opened.
    @MainActor public func fetchNowPlaying() async -> NowPlaying? {
        let generation = lock.withLock {
            selectionGeneration &+= 1
            return selectionGeneration
        }
        return await selectSource(generation: generation)
    }

    private func selectSource(generation: UInt64) async -> NowPlaying? {
        let prefs = preferencesProvider()
        guard lock.withLock({ generation == selectionGeneration }) else { return nil }
        updateExtensionListener(prefs.browserExtension)
        var candidates = SourceSelector.Candidates(prefs)
        if prefs.browserExtension {
            candidates.consider(await extensionBridge.fetchNowPlaying(), from: .extensionBridge)
            guard lock.withLock({ generation == selectionGeneration }) else { return nil }
        }
        if candidates.needsMore, prefs.appleMusic {
            let sample = await desktopSnapshot(appleMusic, probe: \.appleProbe, generation: generation)
            guard lock.withLock({ generation == selectionGeneration }) else { return nil }
            candidates.consider(sample, from: .appleMusic)
        }

        // A playing extension or Music.app wins unconditionally. Skip even the process check
        // for Spotify, and skip the system framework while any higher-priority source plays.
        let spotifyRunning = candidates.needsMore && prefs.spotify && SpotifyBridge.isRunning
        if spotifyRunning {
            let sample = await desktopSnapshot(spotify, probe: \.spotifyProbe, generation: generation)
            guard lock.withLock({ generation == selectionGeneration }) else { return nil }
            candidates.consider(sample, from: .spotify, spotifyRunning: true)
        }
        if candidates.needsMore, prefs.tidal || prefs.otherApps || prefs.youtubeMusic || (prefs.spotify && !spotifyRunning) {
            let sample = await mediaRemote.fetchNowPlaying()
            candidates.consider(sample, from: .mediaRemote, spotifyRunning: spotifyRunning)
        }

        guard let choice = candidates.best, prefs == preferencesProvider() else {
            lock.withLock { if generation == selectionGeneration { active = nil } }
            return nil
        }
        let source: any MusicControlling
        switch choice.source {
        case .extensionBridge: source = extensionBridge
        case .appleMusic: source = appleMusic
        case .spotify: source = spotify
        case .mediaRemote: source = mediaRemote
        case .none: return nil
        }
        let route = Route(
            source: source, bridge: choice.source, kind: choice.snapshot.source, key: choice.snapshot.trackKey,
            canControl: choice.source != .extensionBridge && choice.snapshot.isControllable
        )
        return lock.withLock {
            guard generation == selectionGeneration else { return nil }
            active = route
            return choice.snapshot
        }
    }

    private func desktopSnapshot(
        _ source: any DesktopPlayer,
        probe: ReferenceWritableKeyPath<SourceCoordinator, DesktopProbe>, generation: UInt64
    ) async -> NowPlaying? {
        guard let cached = lock.withLock({ generation == selectionGeneration ? self[keyPath: probe] : nil }) else {
            return nil
        }
        let now = Date()
        guard cached.needsRead(now: now) else { return cached.snapshot }
        if let anchor = cached.anchor(now: now) {
            switch await source.samplePosition(for: anchor) {
            case .updated(let sample):
                lock.withLock {
                    self[keyPath: probe].record(sample, revision: cached.revision, now: Date(), full: false)
                }
                return sample
            case .unavailable:
                lock.withLock {
                    if self[keyPath: probe].revision == cached.revision { self[keyPath: probe].invalidate() }
                }
                return nil
            case .needsMetadata:
                guard lock.withLock({ generation == selectionGeneration }) else { return nil }
            }
        }
        let sample = await source.fetchNowPlaying()
        lock.withLock { self[keyPath: probe].record(sample, revision: cached.revision, now: Date()) }
        return sample
    }

    func invalidateDesktop(_ source: SelectedSource? = nil, supersedeSelection: Bool = false) {
        lock.withLock {
            if supersedeSelection { selectionGeneration &+= 1 }
            if source == nil || source == .appleMusic { appleProbe.invalidate() }
            if source == nil || source == .spotify { spotifyProbe.invalidate() }
        }
    }

    private func currentRoute() -> Route? {
        let preferences = preferencesProvider()
        guard let route = lock.withLock({ active }), preferences.allows(route.kind),
              route.bridge != .extensionBridge || preferences.browserExtension else { return nil }
        return route
    }

    public func fetchArtworkData() async -> Data? {
        guard let route = currentRoute() else { return nil }
        return await fetchArtworkData(for: route.key)
    }

    public func fetchArtworkData(for trackKey: String) async -> Data? {
        guard let route = currentRoute(), route.key == trackKey else { return nil }
        let data = await route.source.fetchArtworkData(for: trackKey)
        guard currentRoute()?.key == trackKey else { return nil }
        return data
    }

    public func fetchLocalArtworkData(for trackKey: String) async -> Data? {
        guard let route = currentRoute(), route.key == trackKey else { return nil }
        let data = await route.source.fetchLocalArtworkData(for: trackKey)
        guard currentRoute()?.key == trackKey else { return nil }
        return data
    }

    public func send(_ command: PlaybackCommand) async {
        guard let route = currentRoute(), route.canControl else { return }
        await route.source.send(command)
        invalidateDesktop(route.bridge)
    }

    public func seek(to time: TimeInterval) async {
        guard let route = currentRoute(), route.canControl else { return }
        await route.source.seek(to: time)
        invalidateDesktop(route.bridge)
    }

    public func activeSourceSupportsControl() async -> Bool { currentRoute()?.canControl ?? false }

    public func fetchActiveAirPlayDevices() async -> [String] {
        guard preferencesProvider().appleMusic else { return [] }
        return await appleMusic.fetchActiveAirPlayDevices()
    }

    public func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice] {
        guard preferencesProvider().appleMusic else { return [] }
        return await appleMusic.fetchAirPlayDevices()
    }

    @discardableResult
    public func selectAirPlayDevice(named name: String?) async -> Bool {
        guard preferencesProvider().appleMusic else { return false }
        return await appleMusic.selectAirPlayDevice(named: name)
    }

    func updateExtensionListener(_ wanted: Bool) {
        lock.withLock {
            guard extensionListenerWanted != wanted else { return }
            extensionListenerWanted = wanted
            if wanted {
                extensionBridge.start()
            } else {
                extensionBridge.stop()
            }
        }
    }
}
