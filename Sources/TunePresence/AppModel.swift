import AppKit
import Observation
import os
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

/// Result of the most recent GitHub update check.
enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(latest: String)
    case available(UpdateRelease)
    case failed(String)
}

/// Progress of an in-app update installation.
enum UpdateInstallPhase: Equatable {
    case idle
    case installing
    case failed(String)
}

/// Thread-safe box the source coordinator can read from any thread.
final class SourcePreferencesBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: SourcePreferences

    init(_ value: SourcePreferences) {
        self.value = value
    }

    func get() -> SourcePreferences {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: SourcePreferences) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

/// App-level coordinator that owns the settings, the presence controller and UI helpers.
@MainActor
@Observable
final class AppModel {
    /// Shared instance used by the SwiftUI app and the app delegate.
    static let shared: AppModel = {
        // Helper commands and debug renders must not use real preferences, login items or network listeners.
        let args = CommandLine.arguments
        let helper = AutomationRequest.parse(Array(args.dropFirst())) != nil
        #if DEBUG
        let rendering = args.contains("--snapshot")
        #else
        let rendering = false
        #endif
        if helper || rendering {
            let isolated = UserDefaults(suiteName: "dev.tunepresence.helper")!
            return AppModel(settings: AppSettings(defaults: isolated))
        }
        return AppModel()
    }()

    let settings: AppSettings
    let controller: PresenceController
    let artworkStore: ArtworkStore
    let music: any MusicControlling
    /// Multi-source coordinator (nil when a custom music bridge is injected, e.g. in snapshots).
    let coordinator: SourceCoordinator?

    /// Result of the most recent automation-permission request (nil = not asked yet).
    var musicAccessGranted: Bool?
    var isRequestingAccess = false
    var isClearingCache = false
    var cacheClearedAt: Date?
    var diagnosticsCopiedAt: Date?
    var isCopyingDiagnostics = false
    /// True while the popover panel (or the standalone window) is on screen.
    private(set) var isPanelVisible = false
    @ObservationIgnored private var visiblePanels: Set<UUID> = []
    private var readyPanels: Set<UUID> = []
    var requestedSettingsTab: SettingsTab?

    func isPanelReady(_ id: UUID) -> Bool { readyPanels.contains(id) }

    func setPanelVisible(_ visible: Bool, id: UUID) {
        if visible {
            guard visiblePanels.insert(id).inserted else { return }
            if isPanelVisible {
                // Leave the existing player in place while the new one waits.
                controller.refreshPanelSnapshot()
                return
            }
        } else {
            guard visiblePanels.remove(id) != nil else { return }
            readyPanels.remove(id)
            guard visiblePanels.isEmpty else { return }
        }
        isPanelVisible = visible
        controller.setPanelVisible(visible)
        if !visible { artworkStore.hidePlayer(keeping: controller.nowPlaying) }
    }

    private func loadCurrentCover() {
        guard isPanelVisible, controller.isPanelSnapshotReady else { return }
        artworkStore.load(for: controller.nowPlaying, remoteURL: controller.artworkURL)
    }

    private func updateCoverPreload() {
        guard !isPanelVisible else { return }
        let allowed = settings.preloadAppleMusicArtwork && settings.canPreloadAppleMusicArtwork
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
        artworkStore.setPreloadURL(allowed ? controller.artworkURL : nil, for: controller.nowPlaying)
    }

    // Update checking (GitHub Releases).
    var updateState: UpdateState = .idle
    var updateInstallPhase: UpdateInstallPhase = .idle
    var updateCommandCopiedAt: Date?

    /// Invoked by the app delegate to show the standalone "Now Playing" window.
    @ObservationIgnored var onShowMainWindow: (() -> Void)?

    @ObservationIgnored private let animations = AnimatedArtworkResolver()
    @ObservationIgnored private let catalogForCache: any CatalogMatching
    @ObservationIgnored private let accessRequester: () async -> Bool
    @ObservationIgnored private let updateChecker = UpdateChecker()
    @ObservationIgnored private var lastUpdateCheckAt: Date?
    @ObservationIgnored private var updateLoopTask: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "dev.tunepresence.app", category: "updates")
    /// How long a successful or failed automatic check is reused before asking GitHub again.
    static let updateCheckInterval: TimeInterval = 6 * 3600

    init(
        settings: AppSettings? = nil,
        music: (any MusicControlling)? = nil,
        artworkStore: ArtworkStore? = nil,
        catalog: (any CatalogMatching)? = nil,
        uploader: ArtworkUploading = LitterboxUploader(),
        discordClient: (any DiscordIPCServicing)? = nil,
        musicRunning: (@MainActor () -> Bool)? = nil,
        discordRunning: (@MainActor () -> Bool)? = nil
    ) {
        let settings = settings ?? AppSettings()
        let preferencesBox = SourcePreferencesBox(SourcePreferences(options: settings.presence))
        let resolvedCoordinator: SourceCoordinator? = music == nil
            ? SourceCoordinator(
                preferencesProvider: { preferencesBox.get() },
                startExtensionListener: false
            )
            : nil
        let resolvedMusic: any MusicControlling = music ?? resolvedCoordinator!
        let resolvedCatalog: any CatalogMatching = catalog ?? ITunesCatalog(storefronts: settings.presence.catalogRegion.storefronts)
        let controller = PresenceController(
            music: resolvedMusic,
            catalog: resolvedCatalog,
            uploader: uploader,
            animatedArtworkResolver: animations,
            options: settings.presence,
            discordClient: discordClient,
            musicRunning: musicRunning,
            discordRunning: discordRunning
        )
        self.settings = settings
        self.music = resolvedMusic
        self.coordinator = resolvedCoordinator
        self.catalogForCache = resolvedCatalog
        self.controller = controller
        self.artworkStore = artworkStore ?? ArtworkStore(music: resolvedMusic)
        self.artworkStore.allowNetwork = settings.sharingEnabled
        if let resolvedCoordinator {
            self.accessRequester = { await resolvedCoordinator.appleMusic.requestAutomationAccess() }
        } else if let bridge = resolvedMusic as? MusicBridge {
            self.accessRequester = { await bridge.requestAutomationAccess() }
        } else {
            self.accessRequester = { false }
        }
        settings.onPresenceChange = { [weak self] options in
            preferencesBox.set(SourcePreferences(options: options))
            guard let self, self.controller.isStarted else { return }
            self.controller.options = options
            if !options.sourceAppleMusic && self.controller.nowPlaying?.source == .appleMusic {
                self.artworkStore.clear()
            } else {
                self.updateCoverPreload()
            }
        }
        settings.onArtworkPreloadChange = { [weak self] in self?.updateCoverPreload() }
        settings.onAutomaticCheckChange = { [weak self] in self?.scheduleUpdateChecks() }
        settings.onSharingChange = { [weak self] enabled in
            guard let self else { return }
            self.artworkStore.allowNetwork = enabled
            if self.controller.isStarted {
                self.controller.sharingEnabled = enabled
                self.loadCurrentCover()
                if enabled && !self.isPanelVisible {
                    self.artworkStore.prepareWhileHidden(for: self.controller.nowPlaying)
                }
            }
        }
        controller.onPanelSnapshotReady = { [weak self] in
            guard let self else { return }
            self.readyPanels = self.visiblePanels
            self.loadCurrentCover()
        }
        controller.onPlaybackItemChanged = { [weak self] item in
            guard let self else { return }
            if item == nil {
                self.artworkStore.hidePlayer(keeping: nil)
            } else if self.isPanelVisible {
                self.loadCurrentCover()
            } else {
                self.artworkStore.prepareWhileHidden(for: item)
                self.updateCoverPreload()
            }
        }
        controller.onArtworkResolved = { [weak self] snapshot, _ in
            guard let self, self.controller.nowPlaying?.trackKey == snapshot.trackKey else { return }
            if self.isPanelVisible {
                self.loadCurrentCover()
            } else {
                self.updateCoverPreload()
            }
        }
    }

    /// Do not poll, open the browser listener, publish or check for updates during setup.
    func start() {
        guard settings.hasCompletedOnboarding, !controller.isStarted else { return }
        controller.sharingEnabled = settings.sharingEnabled
        if controller.options != settings.presence { controller.options = settings.presence }
        controller.start()
        scheduleUpdateChecks()
    }

    var l10n: L10n { settings.l10n }

    // MARK: Menu bar icon

    /// Whether the menu bar status item should currently be inserted.
    var isMenuBarIconVisible: Bool {
        guard settings.hasCompletedOnboarding else { return false }
        switch settings.menuBarMode {
        case .always:
            return true
        case .whilePlaying:
            // Keep the icon while paused-with-presence is active, and never yank it away while the
            // user is looking at the panel (removing the status item would dismiss the popover).
            let state = controller.nowPlaying?.state
            if state == .playing { return true }
            if state == .paused && controller.options.showWhenPaused { return true }
            return isPanelVisible
        case .hidden:
            return false
        }
    }

    /// Whether the app should appear in the Dock (only when the menu bar icon is hidden).
    var showsDockIcon: Bool { settings.menuBarMode == .hidden }

    // MARK: Music access

    // Only the explicit Music.app probe can confirm automation permission.
    // A Spotify or web snapshot does not say anything about Apple Music.
    func requestMusicAccess() async {
        guard !isRequestingAccess else { return }
        isRequestingAccess = true
        let granted = await accessRequester()
        musicAccessGranted = granted
        isRequestingAccess = false
        if granted, controller.isStarted { await controller.refresh() }
    }

    // MARK: Playback actions

    func togglePlayPause() async {
        await controller.sendPlaybackCommand(.playPause)
    }

    func nextTrack() async {
        await controller.sendPlaybackCommand(.next)
    }

    func previousTrack() async {
        await controller.sendPlaybackCommand(.previous)
    }

    /// Switches the AirPlay output to `name`, or back to the Mac when `nil`.
    func selectAirPlayDevice(named name: String?) async {
        await controller.selectAirPlayDevice(named: name)
    }

    /// Seeks to `fraction` (0...1) of the current track.
    func seek(toFraction fraction: Double) async {
        guard let snapshot = controller.nowPlaying, snapshot.duration > 0 else { return }
        let clamped = min(max(fraction, 0), 1)
        await controller.seek(to: clamped * snapshot.duration)
    }

    func openMusic() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MusicApp.bundleIdentifier) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    // MARK: Maintenance

    func reconnect() {
        controller.reconnect()
    }

    func clearCaches() async {
        guard !isClearingCache else { return }
        isClearingCache = true
        cacheClearedAt = nil
        await animations.clearCache()
        await catalogForCache.clearCache()
        artworkStore.clear()
        controller.invalidateArtworkCache()
        loadCurrentCover()
        let stamp = Date()
        cacheClearedAt = stamp
        isClearingCache = false
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.cacheClearedAt == stamp { self?.cacheClearedAt = nil }
        }
    }

    func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Updates (GitHub Releases)

    #if DEBUG
    @ObservationIgnored var snapshotVersion: String?
    #endif

    /// Marketing version of the running build ("dev" for bare debug binaries).
    var currentVersion: String {
        #if DEBUG
        if let snapshotVersion { return snapshotVersion }
        #endif
        return (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
    }

    /// Whether a newer release is known to be available.
    var updateAvailable: Bool {
        if case .available = updateState { return true }
        return false
    }

    /// Whether this copy is managed by Homebrew's cask.
    var isHomebrewInstall: Bool { UpdateInstaller.isHomebrewInstall }

    /// Starts the automatic update check (shortly after launch, then every few hours while enabled).
    private func scheduleUpdateChecks() {
        updateLoopTask?.cancel()
        updateLoopTask = nil
        guard controller.isStarted, coordinator != nil, settings.checkForUpdatesAutomatically else { return }
        updateLoopTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(4))
                while !Task.isCancelled, self != nil {
                    await self?.checkForUpdates(force: false)
                    try await Task.sleep(for: .seconds(Self.updateCheckInterval), tolerance: .seconds(60))
                }
            } catch { return }
        }
    }

    deinit { updateLoopTask?.cancel() }

    /// Asks GitHub for the latest release. Automatic checks reuse a recent result; `force` always asks.
    func checkForUpdates(force: Bool) async {
        guard settings.hasCompletedOnboarding, coordinator != nil, force || settings.checkForUpdatesAutomatically else { return }
        guard updateInstallPhase != .installing, updateState != .checking else { return }
        if !force, let last = lastUpdateCheckAt, Date().timeIntervalSince(last) < Self.updateCheckInterval {
            return
        }
        updateState = .checking
        updateInstallPhase = .idle
        lastUpdateCheckAt = Date()
        let result = await updateChecker.check(currentVersion: currentVersion)
        guard !Task.isCancelled else {
            lastUpdateCheckAt = nil
            updateState = .idle
            return
        }
        switch result {
        case .upToDate(let current, let latest):
            updateState = .upToDate(latest: latest)
            logger.info("Update check: up to date (current \(current, privacy: .public), latest \(latest, privacy: .public))")
        case .available(let release):
            updateState = .available(release)
            logger.info("Update check: \(release.version, privacy: .public) is available")
        case .failed(let message):
            updateState = .failed(message)
            logger.error("Update check failed: \(message, privacy: .public)")
        }
    }

    /// Downloads and installs the available update, then relaunches into it.
    func installAvailableUpdate() async {
        guard case .available(let release) = updateState, !isHomebrewInstall else { return }
        guard updateInstallPhase != .installing else { return }
        updateInstallPhase = .installing
        do {
            try await UpdateInstaller.install(release: release, terminateCurrentInstance: true)
            // `UpdateInstaller` relaunches the new copy and terminates this process shortly after.
            updateInstallPhase = .idle
        } catch {
            updateInstallPhase = .failed(error.localizedDescription)
            logger.error("Update install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Copies the Homebrew upgrade command for cask-managed installs.
    func copyHomebrewUpdateCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("brew upgrade --cask tunepresence", forType: .string)
        let stamp = Date()
        updateCommandCopiedAt = stamp
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.updateCommandCopiedAt == stamp { self?.updateCommandCopiedAt = nil }
        }
    }

    // MARK: Diagnostics

    /// Copy state and settings without exporting titles, personal templates or system logs.
    func copyDiagnostics() async {
        guard !isCopyingDiagnostics else { return }
        isCopyingDiagnostics = true
        defer { isCopyingDiagnostics = false }
        diagnosticsCopiedAt = nil
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "dev"
        let build = (info?["CFBundleVersion"] as? String) ?? "-"
        var lines: [String] = []
        lines.append("TunePresence \(version) (\(build))")
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Connection: \(connectionDescription)")
        lines.append("Discord running: \(controller.isDiscordRunning) | Music running: \(controller.isMusicRunning) | Presence active: \(controller.isPresenceActive)")
        lines.append("Sharing: \(settings.sharingEnabled) | Player: \(controller.nowPlaying?.source.rawValue ?? "-") | State: \(controller.nowPlaying?.state.rawValue ?? "-")")
        lines.append("Artwork resolved: \(controller.artworkURL != nil) | AirPlay active: \(controller.airPlayOutput != nil)")
        lines.append("Last error: \(controller.lastError ?? "-")")
        lines.append("Last synced: \(controller.lastSyncedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "-")")
        if let coordinator {
            lines.append("Active source: \(coordinator.activeSourceName ?? "-") | MediaRemote available: \(coordinator.isMediaRemoteAvailable)")
            let status = coordinator.extensionStatus
            let connection = coordinator.extensionConnectionInfo
            lines.append("Extension listener: \(status) | last source: \(connection.lastSourceName ?? "-") | last update: \(connection.lastUpdate.map { ISO8601DateFormatter().string(from: $0) } ?? "-")")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var redactedOptions = settings.presence
        redactedOptions.imgbbAPIKey = ""
        redactedOptions.largeImageOverride = ""
        redactedOptions.smallImageURL = ""
        redactedOptions.detailsTemplate = ""
        redactedOptions.stateTemplate = ""
        if let data = try? encoder.encode(redactedOptions), let json = String(data: data, encoding: .utf8) {
            lines.append("Options: \(json)")
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        let stamp = Date()
        diagnosticsCopiedAt = stamp
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.diagnosticsCopiedAt == stamp { self?.diagnosticsCopiedAt = nil }
        }
    }

    private var connectionDescription: String {
        switch controller.connection {
        case .disconnected: return "disconnected"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .waitingForDiscord: return "waiting for Discord"
        case .failed(let message): return "failed: \(message)"
        }
    }

}
