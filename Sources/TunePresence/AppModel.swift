import AppKit
import Observation
import SwiftUI
import TunePresenceCore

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

    /// Result of the most recent automation-permission request (nil = not asked yet).
    var musicAccessGranted: Bool?
    var isRequestingAccess = false
    var isClearingCache = false
    var cacheClearedAt: Date?

    @ObservationIgnored private let catalogForCache: any CatalogMatching
    @ObservationIgnored private let accessRequester: () async -> Bool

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
        let resolvedMusic: any MusicControlling = music ?? MusicBridge()
        let resolvedCatalog: any CatalogMatching = catalog ?? ITunesCatalog(storefronts: settings.presence.storefronts)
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
        self.catalogForCache = resolvedCatalog
        self.controller = controller
        self.artworkStore = ArtworkStore(music: resolvedMusic)
        if let bridge = resolvedMusic as? MusicBridge {
            self.accessRequester = { await bridge.requestAutomationAccess() }
        } else {
            self.accessRequester = { false }
        }
        settings.onPresenceChange = { [weak self] options in
            self?.controller.options = options
        }
    }

    func start() {
        controller.start()
        refreshAccessStatus()
    }

    var l10n: L10n { settings.l10n }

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
        await catalogForCache.clearCache()
        artworkStore.clear()
        controller.invalidateArtworkCache()
        cacheClearedAt = Date()
        isClearingCache = false
    }

    func quit() {
        NSApp.terminate(nil)
    }
}
