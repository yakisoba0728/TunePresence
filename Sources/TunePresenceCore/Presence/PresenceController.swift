import AppKit
import Foundation
import Observation
import os

/// Orchestrates everything: watches Apple Music, resolves artwork, and keeps the
/// Discord Rich Presence in sync. Owns all user-visible state for the UI.
@MainActor
@Observable
public final class PresenceController {
    // MARK: Observable state

    /// Current Apple Music snapshot (nil when Music is closed or nothing is loaded).
    public private(set) var nowPlaying: NowPlaying?
    /// Current Discord IPC connection state.
    public private(set) var connection: DiscordConnectionState = .disconnected
    /// Resolved artwork URL for the current track (catalog artwork or uploaded local artwork).
    public private(set) var artworkURL: String?
    /// Apple Music link for the current track, when known.
    public private(set) var trackLink: URL?
    /// When the Discord activity was last pushed successfully.
    public private(set) var lastSyncedAt: Date?
    /// Most recent non-fatal error message, for diagnostics in the UI.
    public private(set) var lastError: String?
    /// Whether Music.app is currently running.
    public private(set) var isMusicRunning: Bool = false
    /// Whether a Discord client is currently running.
    public private(set) var isDiscordRunning: Bool = false
    /// Name of the active AirPlay output device (HomePod, Apple TV, …), when one is in use.
    public private(set) var airPlayOutput: String?
    /// Every AirPlay output the source reports (including the Mac itself), for the output picker.
    public private(set) var airPlayDevices: [MusicBridge.AirPlayDevice] = []
    /// True while an activity is currently published on Discord.
    public private(set) var isPresenceActive: Bool = false
    /// Whether the process has been started.
    public private(set) var isStarted: Bool = false
    /// Whether the active source supports transport commands and seeking.
    public private(set) var canControlPlayback: Bool = true

    /// User options. Changes take effect immediately.
    public var options: PresenceOptions {
        didSet { optionsDidChange(from: oldValue) }
    }

    /// Called whenever artwork resolution finishes for a track (with the remote artwork URL, if any).
    /// The app uses this to preload album art for the popover before it is opened.
    @ObservationIgnored public var onArtworkResolved: ((NowPlaying, String?) -> Void)?

    // MARK: Logging

    private let logger = Logger(subsystem: "dev.tunepresence.app", category: "presence")

    // MARK: Dependencies

    private let music: MusicControlling
    private let catalog: any CatalogMatching
    private let uploader: ArtworkUploading
    private let imgbbUploader: ArtworkUploading?
    private let animatedArtworkResolver: AnimatedArtworkResolver
    private let socketDirectory: URL?
    private let musicRunningProvider: @MainActor () -> Bool
    private let discordRunningProvider: @MainActor () -> Bool
    private var discord: any DiscordIPCServicing

    // MARK: Internal state

    private var started = false
    private var pollTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var isRefreshing = false
    private var needsAnotherPass = false
    private var lastConnectAttempt: Date = .distantPast
    private var connectionGeneration = 0
    private var sent: SentState?
    private var tickCount = 0

    private struct ArtworkOutcome: Sendable {
        var artwork: ResolvedArtwork
        var expiresAt: Date?
    }
    private enum ArtworkResolution {
        case resolved(ResolvedArtwork, expiresAt: Date?)
        case unavailable(until: Date)
    }
    private var artworkCache: [String: ArtworkResolution] = [:]
    private var artworkTasks: [String: Task<ArtworkOutcome?, Never>] = [:]
    /// Bumped whenever the artwork cache is invalidated so late results from old tasks are discarded.
    private var artworkEpoch = 0
    /// How long a failed artwork lookup is remembered before it is retried.
    static let negativeArtworkTTL: TimeInterval = 180

    private struct SentState {
        var fingerprint: String
        var trackKey: String
        var state: PlaybackState
        var positionAtSend: TimeInterval
        var sentAt: Date
        var generation: Int
    }

    /// Minimum interval between reconnect attempts when Discord is not reachable.
    private let reconnectCooldown: TimeInterval = 4.0
    /// How often the same activity is re-sent while a track keeps playing.
    private let heartbeatInterval: TimeInterval = 10.0
    /// How long a single sync pass waits for artwork before publishing without it.
    private let artworkWaitSeconds: Double = 1.1

    // MARK: Init

    public init(
        music: MusicControlling = MusicBridge(),
        catalog: (any CatalogMatching)? = nil,
        uploader: ArtworkUploading = LitterboxUploader(),
        imgbbUploader: ArtworkUploading? = nil,
        animatedArtworkResolver: AnimatedArtworkResolver = AnimatedArtworkResolver(),
        socketDirectory: URL? = nil,
        options: PresenceOptions = PresenceOptions(),
        discordClient: (any DiscordIPCServicing)? = nil,
        musicRunning: (@MainActor () -> Bool)? = nil,
        discordRunning: (@MainActor () -> Bool)? = nil
    ) {
        self.music = music
        self.options = options
        self.socketDirectory = socketDirectory
        let resolvedCatalog = catalog ?? ITunesCatalog(storefronts: options.catalogRegion.storefronts)
        self.catalog = resolvedCatalog
        self.uploader = uploader
        self.imgbbUploader = imgbbUploader
        self.animatedArtworkResolver = animatedArtworkResolver
        self.discord = discordClient ?? DiscordIPCClient(clientID: options.discordClientID, socketDirectory: socketDirectory)
        self.musicRunningProvider = musicRunning ?? {
            !NSRunningApplication.runningApplications(withBundleIdentifier: MusicApp.bundleIdentifier).isEmpty
        }
        self.discordRunningProvider = discordRunning ?? { DiscordProcess.isRunning() }
    }

    // MARK: Lifecycle

    /// Starts polling Apple Music and observing system notifications. Safe to call multiple times.
    public func start() {
        guard !started else { return }
        started = true
        isStarted = true

        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: MusicNotification.playerInfo,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleRefresh() }
        })

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard DiscordProcess.isDiscordApplication(app) || app?.bundleIdentifier == MusicApp.bundleIdentifier else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let app, DiscordProcess.isDiscordApplication(app), note.name == NSWorkspace.didTerminateApplicationNotification {
                        await self.handleDiscordTerminated()
                    } else {
                        self.scheduleRefresh(delay: .milliseconds(350))
                    }
                }
            })
        }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let base = min(max(self.options.pollInterval, 0.5), 10.0)
                // Adaptive polling: full rate while music is playing, slower when idle to save CPU and battery.
                let interval = self.nowPlaying?.state == .playing ? base : max(base, 2.0)
                await self.tick()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Stops polling, clears the presence, and disconnects from Discord.
    public func stop() {
        started = false
        isStarted = false
        pollTask?.cancel()
        pollTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        for observer in observers {
            DistributedNotificationCenter.default().removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        resetArtworkCache()
        let client = discord
        let hadPresence = sent != nil
        sent = nil
        Task { @MainActor [weak self] in
            if hadPresence { try? await client.setActivity(nil) }
            await client.disconnect()
            // If the controller was restarted while we were tearing down, keep the new state.
            guard let self, !self.isStarted else { return }
            self.connection = .disconnected
            self.isPresenceActive = false
        }
    }

    /// Tears down any existing connection and forces a fresh sync (used by "Reconnect" in settings).
    public func reconnect() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            guard let self else { return }
            await self.discord.disconnect()
            self.connection = .disconnected
            self.sent = nil
            self.isPresenceActive = false
            self.lastConnectAttempt = .distantPast
            self.lastError = nil
            self.connectionGeneration += 1
            await self.refresh()
        }
    }

    /// Forwards a transport command to Apple Music.
    public func sendPlaybackCommand(_ command: PlaybackCommand) async {
        await music.send(command)
        scheduleRefresh(delay: .milliseconds(250))
    }

    /// Switches the AirPlay output to `name` (or back to the Mac when `nil`).
    public func selectAirPlayDevice(named name: String?) async {
        _ = await music.selectAirPlayDevice(named: name)
        scheduleRefresh(delay: .milliseconds(500))
    }

    /// Moves playback to `time` seconds into the current track.
    public func seek(to time: TimeInterval) async {
        await music.seek(to: time)
        scheduleRefresh(delay: .milliseconds(200))
    }

    // MARK: Options

    private func optionsDidChange(from old: PresenceOptions) {
        if old.discordClientID != options.discordClientID {
            let clientID = options.discordClientID.trimmingCharacters(in: .whitespacesAndNewlines)
            let previous = discord
            discord = DiscordIPCClient(clientID: clientID, socketDirectory: socketDirectory)
            connection = .disconnected
            sent = nil
            isPresenceActive = false
            lastConnectAttempt = .distantPast
            connectionGeneration += 1
            Task { @MainActor in await previous.disconnect() }
        }
        if old.catalogRegion != options.catalogRegion {
            let storefronts = options.catalogRegion.storefronts
            Task { await catalog.updateStorefronts(storefronts) }
        }
        if old.useCatalogArtwork != options.useCatalogArtwork
            || old.uploadLocalArtwork != options.uploadLocalArtwork
            || old.artworkHost != options.artworkHost
            || old.imgbbAPIKey != options.imgbbAPIKey
            || old.animatedArtwork != options.animatedArtwork {
            resetArtworkCache()
        }
        // Presentation changes: re-evaluate immediately so the presence reflects them right away.
        if old.activityKind != options.activityKind
            || old.statusDisplay != options.statusDisplay
            || old.secondLine != options.secondLine
            || old.showWhenPaused != options.showWhenPaused
            || old.showProgress != options.showProgress
            || old.buttons != options.buttons
            || old.mentionAirPlayDevice != options.mentionAirPlayDevice
            || old.largeImageOverride != options.largeImageOverride
            || old.smallImageURL != options.smallImageURL
            || old.useCustomTemplate != options.useCustomTemplate
            || old.detailsTemplate != options.detailsTemplate
            || old.stateTemplate != options.stateTemplate
            || old.sourceAppleMusic != options.sourceAppleMusic
            || old.sourceSpotify != options.sourceSpotify
            || old.sourceTidal != options.sourceTidal
            || old.sourceYouTubeMusic != options.sourceYouTubeMusic
            || old.sourceOtherApps != options.sourceOtherApps
            || old.extensionListenerEnabled != options.extensionListenerEnabled
            || old.discordClientID != options.discordClientID {
            scheduleRefresh(delay: .milliseconds(50))
        }
    }

    // MARK: Refresh loop

    private func scheduleRefresh(delay: Duration = .milliseconds(120)) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private func tick() async {
        let musicRunning = musicRunningProvider()
        if isMusicRunning != musicRunning { isMusicRunning = musicRunning }
        let discordRunning = discordRunningProvider()
        if isDiscordRunning != discordRunning { isDiscordRunning = discordRunning }
        await refresh()

        // AirPlay device enumeration is comparatively slow, so poll it on the first tick and then every few ticks.
        tickCount += 1
        if tickCount == 1 || tickCount % 4 == 0 {
            let devices = (musicRunning && options.sourceAppleMusic) ? await music.fetchActiveAirPlayDevices() : []
            let output = devices.first
            if output != airPlayOutput {
                airPlayOutput = output
                await refresh()
            }
            let allDevices = (musicRunning && options.sourceAppleMusic) ? await music.fetchAirPlayDevices() : []
            if allDevices != airPlayDevices { airPlayDevices = allDevices }
        }
    }

    /// Fetches the current Apple Music snapshot and pushes the resulting presence.
    public func refresh() async {
        if isRefreshing {
            needsAnotherPass = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            needsAnotherPass = false
            await performRefreshPass()
        } while needsAnotherPass && started
    }

    private func performRefreshPass() async {
        let musicRunning = musicRunningProvider()
        if isMusicRunning != musicRunning { isMusicRunning = musicRunning }
        isDiscordRunning = discordRunningProvider()

        let snapshot = await music.fetchNowPlaying()
        if snapshot != nowPlaying {
            nowPlaying = snapshot
        }
        if !musicRunning || !options.sourceAppleMusic, airPlayOutput != nil {
            airPlayOutput = nil
        }
        let controllable = await music.activeSourceSupportsControl()
        if canControlPlayback != controllable { canControlPlayback = controllable }
        await syncPresence()
    }

    // MARK: Presence sync

    private func syncPresence() async {
        let now = Date()
        var desired: DiscordActivity?

        if let snapshot = nowPlaying, snapshot.state != .stopped {
            let art = await artwork(for: snapshot)
            if artworkURL != art?.imageURL { artworkURL = art?.imageURL }
            let link = art?.trackViewURL.flatMap { URL(string: $0) }
            if trackLink != link { trackLink = link }
            onArtworkResolved?(snapshot, art?.imageURL)
            desired = ActivityBuilder.activity(
                for: snapshot,
                artwork: art,
                options: options,
                now: now,
                airPlayDevice: snapshot.source == .appleMusic ? airPlayOutput : nil
            )
        } else {
            if artworkURL != nil { artworkURL = nil }
            if trackLink != nil { trackLink = nil }
        }

        guard let snapshot = nowPlaying, let desired else {
            await clearPresenceIfNeeded()
            return
        }

        let fingerprint = Self.fingerprint(of: desired)
        let shouldSend = shouldSendActivity(
            fingerprint: fingerprint,
            snapshot: snapshot,
            now: now
        )
        guard shouldSend else { return }

        // Make sure we have a live Discord connection before sending.
        if !(await discord.isConnected) {
            let connected = await ensureConnected(now: now)
            guard connected else { return }
        }

        do {
            try await discord.setActivity(desired)
            sent = SentState(
                fingerprint: fingerprint,
                trackKey: snapshot.trackKey,
                state: snapshot.state,
                positionAtSend: snapshot.position(at: now),
                sentAt: now,
                generation: connectionGeneration
            )
            if !isPresenceActive { isPresenceActive = true }
            lastSyncedAt = now
            if lastError != nil { lastError = nil }
            if !connection.isConnected { connection = .connected(currentUser) }
            logger.info("Presence updated: \(desired.details ?? "-", privacy: .private) — \(desired.state ?? "-", privacy: .private) [artwork: \(desired.assets?.largeImage != nil ? "yes" : "no", privacy: .public), progress: \(desired.timestamps != nil ? "yes" : "no", privacy: .public)]")
        } catch {
            await handleSendFailure(error)
        }
    }

    private var currentUser: DiscordUser?

    private func clearPresenceIfNeeded() async {
        guard sent != nil || isPresenceActive else { return }
        sent = nil
        let wasActive = isPresenceActive
        isPresenceActive = false
        guard wasActive, await discord.isConnected else { return }
        do {
            try await discord.setActivity(nil)
            logger.info("Presence cleared")
        } catch {
            await handleSendFailure(error)
        }
    }

    private func shouldSendActivity(fingerprint: String, snapshot: NowPlaying, now: Date) -> Bool {
        guard let sent else { return true }
        if sent.fingerprint != fingerprint { return true }
        if sent.generation != connectionGeneration { return true }
        if sent.state != snapshot.state { return true }
        if now.timeIntervalSince(sent.sentAt) >= heartbeatInterval { return true }
        // Detect seeks / repeat-one loops: the real position diverged from what we last published.
        let expected = sent.state == .playing
            ? sent.positionAtSend + now.timeIntervalSince(sent.sentAt)
            : sent.positionAtSend
        let actual = snapshot.position(at: now)
        if abs(actual - expected) > 2.5 { return true }
        return false
    }

    /// Connects to Discord if possible. Returns true when connected.
    private func ensureConnected(now: Date) async -> Bool {
        guard isDiscordRunning else {
            if connection != .waitingForDiscord { connection = .waitingForDiscord }
            return false
        }
        if now.timeIntervalSince(lastConnectAttempt) < reconnectCooldown {
            return false
        }
        lastConnectAttempt = now
        if connection != .connecting { connection = .connecting }
        do {
            let user = try await discord.connect()
            currentUser = user
            connectionGeneration += 1
            connection = .connected(user)
            logger.info("Connected to Discord as \(user?.displayName ?? "unknown", privacy: .private)")
            return true
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            lastError = message
            logger.error("Discord connection failed: \(message, privacy: .public)")
            if case DiscordIPCError.discordNotRunning = error {
                connection = .waitingForDiscord
            } else {
                connection = .failed(message)
            }
            return false
        }
    }

    private func handleSendFailure(_ error: Error) async {
        let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        lastError = message
        logger.error("Failed to update Discord presence: \(message, privacy: .public)")
        sent = nil
        isPresenceActive = false
        await discord.disconnect()
        connectionGeneration += 1
        lastConnectAttempt = Date()
        connection = isDiscordRunning ? .failed(message) : .waitingForDiscord
    }

    private func handleDiscordTerminated() async {
        sent = nil
        isPresenceActive = false
        currentUser = nil
        connectionGeneration += 1
        await discord.disconnect()
        isDiscordRunning = discordRunningProvider()
        connection = isDiscordRunning ? .disconnected : .waitingForDiscord
    }

    /// Drops cached artwork lookups and re-evaluates the current track (used by "Clear caches").
    public func invalidateArtworkCache() {
        resetArtworkCache()
        scheduleRefresh(delay: .milliseconds(50))
    }

    private func resetArtworkCache() {
        artworkEpoch &+= 1
        for task in artworkTasks.values { task.cancel() }
        artworkTasks.removeAll()
        artworkCache.removeAll()
    }

    // MARK: Artwork

    /// Returns artwork for the snapshot, waiting at most `artworkWaitSeconds` for a fresh lookup.
    private func artwork(for snapshot: NowPlaying) async -> ResolvedArtwork? {
        let key = snapshot.trackKey
        let now = Date()
        if let cached = artworkCache[key] {
            switch cached {
            case .resolved(let art, let expiresAt):
                if let expiresAt, expiresAt <= now {
                    // A temporary upload expired; resolve again.
                    artworkCache[key] = nil
                } else {
                    return art
                }
            case .unavailable(let until):
                if until > now { return nil }
                // Transient failures are only remembered briefly; retry now.
                artworkCache[key] = nil
            }
        }

        let epoch = artworkEpoch
        let task: Task<ArtworkOutcome?, Never>
        if let existing = artworkTasks[key] {
            task = existing
        } else {
            task = startArtworkTask(for: snapshot, key: key, epoch: epoch)
        }
        let resolved = await Self.firstValue(of: task, timeoutSeconds: artworkWaitSeconds)
        guard artworkEpoch == epoch else { return nil }
        if let resolved {
            artworkCache[key] = .resolved(resolved.artwork, expiresAt: resolved.expiresAt)
            return resolved.artwork
        }
        return nil
    }

    private func startArtworkTask(for snapshot: NowPlaying, key: String, epoch: Int) -> Task<ArtworkOutcome?, Never> {
        let catalog = self.catalog
        let uploader = self.uploader
        let injectedImgBB = self.imgbbUploader
        let animatedResolver = self.animatedArtworkResolver
        let music = self.music
        let options = self.options
        let snapshotCopy = snapshot

        let task = Task.detached(priority: .utility) { () -> ArtworkOutcome? in
            if options.useCatalogArtwork, let match = await catalog.match(for: snapshotCopy) {
                // Opt-in animated artwork: replace the static cover with a hosted GIF when the
                // album has an ambient video and an ImgBB key is configured.
                if options.animatedArtwork, !Task.isCancelled {
                    let key = options.imgbbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !key.isEmpty, let gif = await animatedResolver.gifURL(for: match, apiKey: key) {
                        return ArtworkOutcome(
                            artwork: ResolvedArtwork(
                                imageURL: gif.absoluteString,
                                trackViewURL: match.trackViewURL,
                                artistViewURL: match.artistViewURL,
                                collectionViewURL: match.collectionViewURL
                            ),
                            expiresAt: nil
                        )
                    }
                }
                return ArtworkOutcome(artwork: match, expiresAt: nil)
            }
            guard options.uploadLocalArtwork, !Task.isCancelled else { return nil }
            guard let data = await music.fetchArtworkData(for: snapshotCopy.trackKey), !data.isEmpty, !Task.isCancelled else { return nil }
            let ext = Self.imageFileExtension(for: data)
            let chosen: ArtworkUploading
            if options.artworkHost == .imgbb, !options.imgbbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                chosen = injectedImgBB ?? ImgBBUploader(apiKey: options.imgbbAPIKey)
            } else {
                chosen = uploader
            }
            do {
                let uploaded = try await chosen.upload(data, fileExtension: ext)
                return ArtworkOutcome(artwork: ResolvedArtwork(imageURL: uploaded.url), expiresAt: uploaded.expiresAt)
            } catch {
                return nil
            }
        }
        artworkTasks[key] = task
        Task { @MainActor [weak self] in
            let result = await task.value
            guard let self, self.artworkEpoch == epoch else { return }
            if self.artworkTasks[key] == task { self.artworkTasks[key] = nil }
            if let result {
                self.artworkCache[key] = .resolved(result.artwork, expiresAt: result.expiresAt)
            } else {
                self.artworkCache[key] = .unavailable(until: Date().addingTimeInterval(Self.negativeArtworkTTL))
            }
        }
        return task
    }

    // MARK: Helpers

    /// JSON fingerprint of an activity ignoring its timestamps (which drift every send).
    private static func fingerprint(of activity: DiscordActivity) -> String {
        var copy = activity
        copy.timestamps = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(copy) else { return UUID().uuidString }
        return String(decoding: data, as: UTF8.self)
    }

    nonisolated private static func imageFileExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if bytes.count >= 12, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], bytes[8..<12] == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        if bytes.starts(with: [0x42, 0x4D]) { return "bmp" }
        return "png"
    }

    /// Awaits `task` but gives up after `timeoutSeconds`, returning `nil` without cancelling the task.
    static func firstValue<T: Sendable>(of task: Task<T?, Never>, timeoutSeconds: Double) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let gate = ResumeGate(continuation)
            Task {
                let value = await task.value
                gate.resume(with: value)
            }
            Task {
                try? await Task.sleep(for: .milliseconds(Int(timeoutSeconds * 1000)))
                gate.resume(with: nil)
            }
        }
    }
}

/// Ensures a continuation is resumed exactly once even if two racing tasks finish.
private final class ResumeGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    func resume(with value: T?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
