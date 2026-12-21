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
    static let shared = AppModel()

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
    var isPanelVisible = false

    // Update checking (GitHub Releases).
    var updateState: UpdateState = .idle
    var updateInstallPhase: UpdateInstallPhase = .idle
    var updateCommandCopiedAt: Date?

    /// Invoked by the app delegate to show the standalone "Now Playing" window.
    @ObservationIgnored var onShowMainWindow: (() -> Void)?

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
                startExtensionListener: settings.presence.extensionListenerEnabled
            )
            : nil
        let resolvedMusic: any MusicControlling = music ?? resolvedCoordinator!
        let resolvedCatalog: any CatalogMatching = catalog ?? ITunesCatalog(storefronts: settings.presence.catalogRegion.storefronts)
        let controller = PresenceController(
            music: resolvedMusic,
            catalog: resolvedCatalog,
            uploader: uploader,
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
        self.artworkStore = ArtworkStore(music: resolvedMusic)
        if let resolvedCoordinator {
            self.accessRequester = { await resolvedCoordinator.appleMusic.requestAutomationAccess() }
        } else if let bridge = resolvedMusic as? MusicBridge {
            self.accessRequester = { await bridge.requestAutomationAccess() }
        } else {
            self.accessRequester = { false }
        }
        settings.onPresenceChange = { [weak self] options in
            preferencesBox.set(SourcePreferences(options: options))
            self?.controller.options = options
        }
        // Preload the UI artwork as soon as the controller has resolved it for a track.
        controller.onArtworkResolved = { [weak self] snapshot, remoteURL in
            self?.artworkStore.load(for: snapshot, remoteURL: remoteURL)
        }
    }

    func start() {
        controller.start()
        refreshAccessStatus()
    }

    var l10n: L10n { settings.l10n }

    // MARK: Menu bar icon

    /// Whether the menu bar status item should currently be inserted.
    var isMenuBarIconVisible: Bool {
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

    func refreshAccessStatus() {
        Task { [weak self] in
            guard let self else { return }
            if !self.controller.isMusicRunning {
                self.musicAccessGranted = nil
                return
            }
            if await self.music.fetchNowPlaying() != nil {
                self.musicAccessGranted = true
            }
        }
    }

    func requestMusicAccess() async {
        guard !isRequestingAccess else { return }
        isRequestingAccess = true
        let granted = await accessRequester()
        musicAccessGranted = granted
        isRequestingAccess = false
        if granted { controller.reconnect() }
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
        await catalogForCache.clearCache()
        artworkStore.clear()
        controller.invalidateArtworkCache()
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

    /// Marketing version of the running build ("dev" for bare debug binaries).
    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
    }

    /// Whether a newer release is known to be available.
    var updateAvailable: Bool {
        if case .available = updateState { return true }
        return false
    }

    /// Whether this copy is managed by Homebrew's cask.
    var isHomebrewInstall: Bool { UpdateInstaller.isHomebrewInstall }

    /// Starts the automatic update check (shortly after launch, then every few hours while enabled).
    func startUpdateChecks() {
        guard updateLoopTask == nil else { return }
        updateLoopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            while !Task.isCancelled {
                guard let self else { break }
                if self.settings.checkForUpdatesAutomatically {
                    await self.checkForUpdates(force: false)
                }
                try? await Task.sleep(for: .seconds(Self.updateCheckInterval))
            }
        }
    }

    /// Asks GitHub for the latest release. Automatic checks reuse a recent result; `force` always asks.
    func checkForUpdates(force: Bool) async {
        if case .checking = updateState { return }
        if !force, let last = lastUpdateCheckAt, Date().timeIntervalSince(last) < Self.updateCheckInterval {
            return
        }
        updateState = .checking
        lastUpdateCheckAt = Date()
        let result = await updateChecker.check(currentVersion: currentVersion)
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

    /// Copies a diagnostic report (state, options, recent log lines) to the pasteboard.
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
        if let np = controller.nowPlaying {
            lines.append("Now playing: \(np.title) — \(np.artist) [\(np.state.rawValue), source: \(np.source.rawValue)/\(np.sourceName ?? "-")]")
        } else {
            lines.append("Now playing: -")
        }
        lines.append("Artwork URL: \(controller.artworkURL ?? "-")")
        lines.append("AirPlay output: \(controller.airPlayOutput ?? "-")")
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
        if !redactedOptions.imgbbAPIKey.isEmpty { redactedOptions.imgbbAPIKey = "<redacted>" }
        if let data = try? encoder.encode(redactedOptions), let json = String(data: data, encoding: .utf8) {
            lines.append("Options: \(json)")
        }
        lines.append("--- log (last 10 minutes) ---")
        let logText = await Self.recentLogs()
        lines.append(logText.isEmpty ? "(no log entries)" : logText)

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
        case .connected(let user): return "connected as \(user?.displayName ?? "unknown")"
        case .waitingForDiscord: return "waiting for Discord"
        case .failed(let message): return "failed: \(message)"
        }
    }

    private static func recentLogs() async -> String {
        await Task.detached(priority: .utility) { () -> String in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            process.arguments = [
                "show", "--last", "10m", "--info", "--style", "compact",
                "--predicate", "subsystem == \"dev.tunepresence.app\"",
            ]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return ""
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            return text.split(separator: "\n").suffix(150).joined(separator: "\n")
        }.value
    }
}
