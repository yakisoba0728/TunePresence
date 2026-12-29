import AppKit
import Foundation
import Observation
import os

/// Follows the selected player and keeps the local presentation and Discord in sync.
@MainActor
@Observable
public final class PresenceController {
    // MARK: Observable state

    /// Current playback snapshot for any supported source.
    public private(set) var nowPlaying: NowPlaying?
    /// True only after the player and transport capabilities have been sampled for this
    /// presentation. A ready nil snapshot is a confirmed idle state.
    public private(set) var isPanelSnapshotReady = false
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

    /// Update the menu bar without making it observe every song or seek.
    public private(set) var isPlaying = false

    /// Private listening keeps transport controls and the local clock alive.
    public var sharingEnabled = true {
        didSet {
            guard sharingEnabled != oldValue else { return }
            invalidatePendingWork()
            artwork.clear()
            clearArtworkPresentation()
            if !sharingEnabled { disconnect(clear: true) }
            scheduleRefresh(delay: .zero)
        }
    }

    public var options: PresenceOptions {
        didSet { optionsDidChange(from: oldValue) }
    }

    /// Called once per presentation, including an unchanged track or a confirmed idle player.
    @ObservationIgnored public var onPanelSnapshotReady: (() -> Void)?

    /// Fired as soon as a track or playback state changes, before AirPlay or a
    /// catalog lookup can delay preparing its local cover. Clock ticks don't fire it.
    @ObservationIgnored public var onPlaybackItemChanged: ((NowPlaying?) -> Void)?

    /// Fired once per track or artwork change, never on an ordinary progress sample.
    @ObservationIgnored public var onArtworkResolved: ((NowPlaying, String?) -> Void)?

    private let logger = Logger(subsystem: "dev.tunepresence.app", category: "presence")
    private let music: any MusicControlling
    private let catalog: any CatalogMatching
    private let artwork: PresenceArtwork
    private let socketDirectory: URL?
    private let musicRunningProvider: (@MainActor () -> Bool)?
    private let discordRunningProvider: (@MainActor () -> Bool)?
    @ObservationIgnored private var discord: any DiscordIPCServicing
    private var coordinator: SourceCoordinator? { music as? SourceCoordinator }

    // Only public state is observable. Scheduling, cache and connection bookkeeping should
    // never trigger a SwiftUI update.
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var disconnectTask: Task<Void, Never>?
    @ObservationIgnored private var pendingWrite: Task<Void, Error>?
    @ObservationIgnored private var storefrontTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var acceptsEvents = false
    @ObservationIgnored private var panelVisible = false
    @ObservationIgnored private var readGeneration: UInt64 = 0
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var needsAnotherRead = false
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnotherSync = false
    @ObservationIgnored private var connectionSerial: UInt64 = 0
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var lastProcessCheck = Date.distantPast
    @ObservationIgnored private var lastAirPlayCheck = Date.distantPast
    @ObservationIgnored private var lastConnectAttempt = Date.distantPast
    @ObservationIgnored private var presentedTrack: String?
    @ObservationIgnored private var presentedCover: String?
    @ObservationIgnored private var sent: SentState?
    @ObservationIgnored private var presentationRevision: UInt64 = 0

    private struct SentState {
        var payload: DiscordActivity
        var sample: NowPlaying
        var artwork: ResolvedArtwork?
        var device: String?
        var presentationRevision: UInt64
        var hasProgress: Bool
        var sentAt: Date
    }

    private let reconnectCooldown: TimeInterval = 4
    private let heartbeatInterval: TimeInterval = 10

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
        self.artwork = PresenceArtwork(
            catalog: resolvedCatalog, music: music, uploader: uploader, imgbbUploader: imgbbUploader,
            animated: animatedArtworkResolver
        )
        self.discord = discordClient ?? DiscordIPCClient(clientID: options.discordClientID, socketDirectory: socketDirectory)
        self.musicRunningProvider = musicRunning
        self.discordRunningProvider = discordRunning
    }

    // MARK: Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        acceptsEvents = true
        lastProcessCheck = .distantPast
        lastAirPlayCheck = .distantPast
        coordinator?.invalidateDesktop()
        coordinator?.extensionBridge.setPlaybackHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.isStarted, self.options.extensionListenerEnabled else { return }
                self.scheduleRefresh(delay: .milliseconds(60))
            }
        }
        // Fully injected clients (unit tests and previews) must not watch the real workspace.
        if musicRunningProvider == nil || discordRunningProvider == nil { observePlayers() }
        scheduleRefresh(delay: .zero)
    }

    public func stop() {
        acceptsEvents = false
        panelVisible = false
        isPanelSnapshotReady = false
        supersedeRead()
        isStarted = false
        isPlaying = false
        nowPlaying = nil
        onPlaybackItemChanged?(nil)
        canControlPlayback = false
        clearAirPlay()
        debounceTask?.cancel()
        debounceTask = nil
        coordinator?.extensionBridge.setPlaybackHandler(nil)
        coordinator?.updateExtensionListener(false)
        if !observers.isEmpty {
            for observer in observers {
                DistributedNotificationCenter.default().removeObserver(observer)
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            observers.removeAll()
        }
        invalidatePendingWork()
        artwork.clear()
        clearArtworkPresentation()
        disconnect(clear: true)
    }

    /// The foreground player follows the configured cadence. Hidden controls use slower
    /// fallback polls and wake from media notifications, user commands and browser events.
    public func setPanelVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        if visible { refreshPanelSnapshot() }
        else { isPanelSnapshotReady = false }
    }

    /// A second window can open while the first is still visible. The new
    /// presentation needs an up-to-date sample even if foreground polling is active.
    public func refreshPanelSnapshot() {
        guard panelVisible else { return }
        isPanelSnapshotReady = false

        // A pre-open read may have captured the previous song. Let it finish harmlessly,
        // retaining the existing activity and any useful artwork until we know what changed.
        supersedeRead()
        revision &+= 1
        scheduleRefresh(delay: .zero)
    }

    private func supersedeRead() {
        coordinator?.invalidateDesktop(supersedeSelection: true)
        readGeneration &+= 1
        isReading = false
        needsAnotherRead = false
        needsAnotherSync = false
        pollTask?.cancel()
        pollTask = nil
    }

    public func reconnect() {
        invalidatePendingWork()
        coordinator?.invalidateDesktop()
        lastProcessCheck = .distantPast
        disconnect(clear: true)
        scheduleRefresh(delay: .zero)
    }

    public func sendPlaybackCommand(_ command: PlaybackCommand) async {
        await music.send(command)
        scheduleRefresh(delay: .milliseconds(250))
    }

    public func selectAirPlayDevice(named name: String?) async {
        guard options.sourceAppleMusic, nowPlaying?.source == .appleMusic else { return }
        _ = await music.selectAirPlayDevice(named: name)
        lastAirPlayCheck = .distantPast
        scheduleRefresh(delay: .milliseconds(500))
    }

    public func seek(to time: TimeInterval) async {
        await music.seek(to: time)
        scheduleRefresh(delay: .milliseconds(200))
    }

    // MARK: Notifications and scheduling

    private func observePlayers() {
        let distributed = DistributedNotificationCenter.default()
        for name in [MusicNotification.playerInfo, MusicNotification.spotifyPlayerInfo] {
            observers.append(distributed.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isStarted else { return }
                    let apple = name == MusicNotification.playerInfo
                    guard apple ? self.options.sourceAppleMusic : self.options.sourceSpotify else { return }
                    self.coordinator?.invalidateDesktop(apple ? .appleMusic : .spotify)
                    self.scheduleRefresh()
                }
            })
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let isDiscord = DiscordProcess.isDiscordApplication(app)
                guard isDiscord || app.bundleIdentifier == MusicApp.bundleIdentifier
                        || app.bundleIdentifier == SpotifyBridge.bundleIdentifier else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.isStarted else { return }
                    self.lastProcessCheck = .distantPast
                    self.coordinator?.invalidateDesktop()
                    if isDiscord, name == NSWorkspace.didTerminateApplicationNotification {
                        self.invalidatePendingWork()
                        self.disconnect(clear: false)
                    }
                    self.scheduleRefresh(delay: .milliseconds(350))
                }
            })
        }
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                self.lastProcessCheck = .distantPast
                self.lastAirPlayCheck = .distantPast
                self.coordinator?.invalidateDesktop()
                self.scheduleRefresh()
            }
        })
    }

    private func optionsDidChange(from old: PresenceOptions) {
        guard old != options else { return }
        presentationRevision &+= 1
        let sourceChanged = SourcePreferences(options: old) != SourcePreferences(options: options)
        let artworkChanged = old.catalogRegion != options.catalogRegion
            || old.useCatalogArtwork != options.useCatalogArtwork
            || old.uploadLocalArtwork != options.uploadLocalArtwork
            || old.artworkHost != options.artworkHost
            || old.imgbbAPIKey != options.imgbbAPIKey
            || old.animatedArtwork != options.animatedArtwork
        if old.discordClientID != options.discordClientID {
            invalidatePendingWork()
            disconnect(clear: true)
            let id = options.discordClientID.trimmingCharacters(in: .whitespacesAndNewlines)
            discord = DiscordIPCClient(clientID: id, socketDirectory: socketDirectory)
        }
        if sourceChanged {
            invalidatePendingWork()
            coordinator?.invalidateDesktop()
            if acceptsEvents { coordinator?.updateExtensionListener(options.extensionListenerEnabled) }
            if !options.sourceAppleMusic { clearAirPlay() }
        }
        if old.catalogRegion != options.catalogRegion {
            let stores = options.catalogRegion.storefronts
            // Do not let a slower, earlier region update overwrite the most recent choice.
            storefrontTask = Task { [previous = storefrontTask, catalog] in
                await previous?.value
                await catalog.updateStorefronts(stores)
            }
        }
        if artworkChanged {
            invalidatePendingWork()
            artwork.clear()
            clearArtworkPresentation()
        }
        if old.showWhenPaused != options.showWhenPaused { invalidatePendingWork() }
        if old.mentionAirPlayDevice != options.mentionAirPlayDevice { lastAirPlayCheck = .distantPast }
        scheduleRefresh(delay: .milliseconds(60))
    }

    private func invalidatePendingWork() {
        revision &+= 1
        artwork.cancelPending()
    }

    public func invalidateArtworkCache() {
        invalidatePendingWork()
        artwork.clear()
        clearArtworkPresentation()
        scheduleRefresh(delay: .milliseconds(50))
    }

    private func scheduleRefresh(delay: Duration = .milliseconds(120)) {
        guard acceptsEvents else { return }
        debounceTask?.cancel()
        debounceTask = nil
        // A notification arriving during the opening read supersedes its result. An event
        // arriving before that read starts must not reinstate a debounce delay.
        let opening = panelVisible && !isPanelSnapshotReady
        if opening && isReading {
            needsAnotherRead = true
            return
        }
        debounceTask = Task { [weak self] in
            if !opening && delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self, !Task.isCancelled, self.acceptsEvents else { return }
            self.debounceTask = nil
            await self.refresh()
        }
    }

    static func pollDelay(options: PresenceOptions, visible: Bool, state: PlaybackState?) -> TimeInterval {
        let base = min(max(options.pollInterval, 0.5), 10)
        if !options.sourceAppleMusic && !options.sourceSpotify && !options.sourceTidal
            && !options.sourceYouTubeMusic && !options.sourceOtherApps { return 30 }
        if state == .playing { return visible ? base : max(base, 3) }
        return max(base, visible ? 2 : 5)
    }

    private func scheduleNextPoll() {
        guard isStarted, !isReading, !isSyncing, debounceTask == nil else { return }
        pollTask?.cancel()
        let delay = Self.pollDelay(options: options, visible: panelVisible, state: nowPlaying?.state)
        pollTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(120)) } catch { return }
            guard let self, self.isStarted, !Task.isCancelled else { return }
            self.pollTask = nil
            await self.refresh()
        }
    }

    /// Coalesce samples, independently of slow artwork, AirPlay and Discord work. Opening
    /// a panel retires the prior read generation, so even a late completion cannot mark the
    /// new presentation ready or overwrite a newer track.
    public func refresh() async {
        acceptsEvents = true
        debounceTask?.cancel()
        debounceTask = nil
        if isReading {
            needsAnotherRead = true
            return
        }
        pollTask?.cancel()
        pollTask = nil
        isReading = true
        let generation = readGeneration
        while true {
            needsAnotherRead = false
            let current = revision
            refreshProcesses()
            let sample = await music.fetchNowPlaying()
            guard generation == readGeneration else { return }
            if needsAnotherRead { continue }
            let controllable = await music.activeSourceSupportsControl()
            guard generation == readGeneration else { return }
            if needsAnotherRead { continue }
            isReading = false
            guard current == revision else {
                scheduleNextPoll()
                return
            }
            applySample(sample, controllable: controllable)
            await syncLatestSample()
            return
        }
    }

    private func refreshProcesses() {
        // Workspace launch/termination events invalidate these values. Reconcile occasionally
        // for missed events instead of walking every process and its executable URL every tick.
        let now = Date()
        let reconcile = now.timeIntervalSince(lastProcessCheck) >= 30 || now < lastProcessCheck
        if reconcile { lastProcessCheck = now }
        if reconcile || musicRunningProvider != nil {
            let running = musicRunningProvider?() ?? MusicBridge.isMusicRunning
            if isMusicRunning != running { isMusicRunning = running }
        }
        if reconcile || discordRunningProvider != nil {
            let running = discordRunningProvider?() ?? DiscordProcess.isRunning()
            if isDiscordRunning != running { isDiscordRunning = running }
        }
    }

    private func applySample(_ sample: NowPlaying?, controllable: Bool) {
        let trackChanged = nowPlaying?.trackKey != sample?.trackKey
        let stateChanged = nowPlaying?.state != sample?.state
        if trackChanged {
            invalidatePendingWork()
            clearArtworkPresentation()
        } else if stateChanged {
            revision &+= 1
            if sample?.state == .paused && !options.showWhenPaused { artwork.cancelPending() }
        }
        if sample?.source != .appleMusic { clearAirPlay() }
        if let sample, let last = nowPlaying {
            if !sample.continuesPlayback(of: last) { nowPlaying = sample }
        } else if nowPlaying != sample {
            nowPlaying = sample
        }
        let playing = sample?.state == .playing
        if isPlaying != playing { isPlaying = playing }
        if canControlPlayback != controllable { canControlPlayback = controllable }

        if panelVisible && !isPanelSnapshotReady {
            isPanelSnapshotReady = true
            onPanelSnapshotReady?()
        }
        if trackChanged || stateChanged { onPlaybackItemChanged?(nowPlaying) }
    }

    /// Keep writes serialized even if new metadata arrives during a pending lookup or IPC
    /// write. Only the latest sample needs to be synced once the previous operation settles.
    private func syncLatestSample() async {
        if isSyncing {
            needsAnotherSync = true
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            scheduleNextPoll()
        }
        repeat {
            needsAnotherSync = false
            let current = revision
            let devices = updateAirPlayIfNeeded(revision: current)
            await syncPresence(revision: current, devices: devices)
            await devices?.value
        } while needsAnotherSync && acceptsEvents
    }

    private func clearAirPlay() {
        if airPlayOutput != nil { airPlayOutput = nil }
        if !airPlayDevices.isEmpty { airPlayDevices = [] }
        lastAirPlayCheck = .distantPast
    }

    /// The device list can take a second. Start it alongside the artwork lookup,
    /// then join it before formatting any activity that may mention the output.
    private func updateAirPlayIfNeeded(revision current: UInt64) -> Task<Void, Never>? {
        guard options.sourceAppleMusic, isMusicRunning, nowPlaying?.source == .appleMusic else {
            clearAirPlay()
            return nil
        }
        let usesDevice = options.mentionAirPlayDevice || (options.useCustomTemplate
            && (options.detailsTemplate.contains("{device}") || options.stateTemplate.contains("{device}")))
        let now = Date()
        // One listing provides both active flags and names. Hidden controls never poll
        // AirPlay unless the output name can appear on a visible Discord activity.
        let publishable = nowPlaying?.state == .playing || options.showWhenPaused
        guard panelVisible || (sharingEnabled && isDiscordRunning && publishable && usesDevice) else { return nil }
        guard now.timeIntervalSince(lastAirPlayCheck) >= 10 || now < lastAirPlayCheck else { return nil }
        return Task { [weak self, music] in
            let devices = await music.fetchAirPlayDevices()
            guard let self, self.revision == current else { return }
            self.lastAirPlayCheck = now
            let output = devices.first { $0.isActive && !$0.isComputer }?.name
            if self.airPlayOutput != output { self.airPlayOutput = output }
            if self.airPlayDevices != devices { self.airPlayDevices = devices }
        }
    }

    private func clearArtworkPresentation() {
        presentedTrack = nil
        presentedCover = nil
        if artworkURL != nil { artworkURL = nil }
        if trackLink != nil { trackLink = nil }
    }

    private func present(_ snapshot: NowPlaying, artwork resolved: ResolvedArtwork?) {
        let changed = snapshot.trackKey != presentedTrack || snapshot.artworkURL != presentedCover
            || artworkURL != resolved?.imageURL
        if artworkURL != resolved?.imageURL { artworkURL = resolved?.imageURL }
        let link = resolved?.trackViewURL.flatMap { URL(string: $0) }
        if trackLink != link { trackLink = link }
        if changed {
            presentedTrack = snapshot.trackKey
            presentedCover = snapshot.artworkURL
            onArtworkResolved?(snapshot, resolved?.imageURL)
        }
    }

    // MARK: Presence sync

    private func syncPresence(revision current: UInt64, devices: Task<Void, Never>?) async {
        guard let sample = nowPlaying, sample.state != .stopped else {
            artwork.cancelPending()
            clearArtworkPresentation()
            await clearPresenceIfNeeded()
            return
        }
        let publishable = sample.state == .playing || options.showWhenPaused
        guard sharingEnabled, isDiscordRunning, publishable else {
            artwork.cancelPending()
            present(sample, artwork: sharingEnabled ? artwork.cachedArtwork(for: sample.trackKey) : nil)
            await clearPresenceIfNeeded()
            if sharingEnabled && !isDiscordRunning && publishable && connection != .waitingForDiscord {
                connection = .waitingForDiscord
            }
            return
        }
        await storefrontTask?.value
        guard current == revision else { return }
        let resolved = await artwork.resolve(sample, options: options) { [weak self] in
            guard let self, self.sharingEnabled, self.nowPlaying?.trackKey == sample.trackKey,
                  !self.panelVisible || self.isPanelSnapshotReady else { return }
            self.scheduleRefresh(delay: .milliseconds(50))
        }
        guard current == revision else { return }
        present(sample, artwork: resolved)
        await devices?.value
        guard current == revision else { return }
        let now = Date()
        let device = sample.source == .appleMusic ? airPlayOutput : nil
        let settings = presentationRevision
        // Skip even formatting the activity for a normal clock tick.
        if let sent, sent.sample == sample, sent.artwork == resolved, sent.device == device,
           sent.presentationRevision == settings, (0..<heartbeatInterval).contains(now.timeIntervalSince(sent.sentAt)) {
            return
        }
        guard let desired = ActivityBuilder.activity(
            for: sample, artwork: resolved, options: options, now: now,
            airPlayDevice: device
        ) else {
            await clearPresenceIfNeeded()
            return
        }

        // Equatable payload comparison avoids encoding and sorting JSON on every sample.
        var payload = desired
        payload.timestamps = nil
        let hasProgress = desired.timestamps != nil
        guard shouldSend(payload, sample: sample, hasProgress: hasProgress, now: now) else { return }

        await disconnectTask?.value
        guard current == revision else { return }
        let connected = await discord.isConnected
        guard current == revision else { return }
        if !connected {
            guard await ensureConnected(now: now, revision: current), current == revision else { return }
        }
        let session = connectionSerial
        let write = Task { [discord] in try await discord.setActivity(desired) }
        pendingWrite = write
        defer { pendingWrite = nil }
        do {
            try await write.value
            guard connectionSerial == session else { return }
            sent = SentState(
                payload: payload, sample: sample, artwork: resolved, device: device,
                presentationRevision: settings, hasProgress: hasProgress, sentAt: now
            )
            if !isPresenceActive { isPresenceActive = true }
            lastSyncedAt = now
            if lastError != nil { lastError = nil }
            if !connection.isConnected { connection = .connected(nil) }
            logger.info("Presence updated for \(sample.title, privacy: .private)")
        } catch {
            if connectionSerial == session { await handleSendFailure(error) }
        }
    }

    private func shouldSend(_ payload: DiscordActivity, sample: NowPlaying, hasProgress: Bool, now: Date) -> Bool {
        guard let sent else { return true }
        if sent.payload != payload || sent.sample.trackKey != sample.trackKey || sent.sample.state != sample.state
            || sent.sample.duration != sample.duration || sent.hasProgress != hasProgress { return true }
        let elapsed = now.timeIntervalSince(sent.sentAt)
        if elapsed >= heartbeatInterval || elapsed < 0 { return true }
        return abs(sample.position(at: now) - sent.sample.position(at: now)) > 2.5
    }

    private func clearPresenceIfNeeded() async {
        guard sent != nil || isPresenceActive else { return }
        sent = nil
        isPresenceActive = false
        let session = connectionSerial
        let write = Task { [discord] in try await discord.setActivity(nil) }
        pendingWrite = write
        defer { pendingWrite = nil }
        do {
            try await write.value
        } catch {
            if connectionSerial == session { await handleSendFailure(error) }
        }
    }

    private func ensureConnected(now: Date, revision current: UInt64) async -> Bool {
        let elapsed = now.timeIntervalSince(lastConnectAttempt)
        guard elapsed < 0 || elapsed >= reconnectCooldown else { return false }
        lastConnectAttempt = now
        connection = .connecting
        let session = connectionSerial
        do {
            let user = try await discord.connect()
            guard connectionSerial == session else { return false }
            connection = .connected(user)
            return current == revision
        } catch {
            guard connectionSerial == session else { return false }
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
        logger.error("Failed to update Discord presence: \(message, privacy: .public)")
        disconnect(clear: false)
        lastError = message
        lastConnectAttempt = Date()
        connection = isDiscordRunning ? .failed(message) : .waitingForDiscord
        await disconnectTask?.value
    }

    /// Serialize teardown after any in-flight write. A fast private → public toggle cannot
    /// publish the new track until the old activity has actually been cleared.
    private func disconnect(clear: Bool) {
        connectionSerial &+= 1
        let hadActivity = isPresenceActive || sent != nil || pendingWrite != nil
        let oldClient = discord
        let previous = disconnectTask
        let write = pendingWrite
        disconnectTask = Task {
            await previous?.value
            try? await write?.value
            if clear && hadActivity { try? await oldClient.setActivity(nil) }
            await oldClient.disconnect()
        }
        sent = nil
        isPresenceActive = false
        connection = .disconnected
        lastConnectAttempt = .distantPast
        lastError = nil
    }
}
