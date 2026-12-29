#if DEBUG
import AppKit
import ImageIO
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

// MARK: - Demo doubles (DEBUG only)

/// Offline source for the fictional tracks in the documentation gallery.
final class DemoMusic: MusicControlling, @unchecked Sendable {
    var snapshot: NowPlaying?
    var artworkData: Data?
    var airPlayDevices: [String] = []

    init(snapshot: NowPlaying?, artworkData: Data?) {
        self.snapshot = snapshot
        self.artworkData = artworkData
    }

    var airPlayDeviceList: [MusicBridge.AirPlayDevice] = []

    func fetchNowPlaying() async -> NowPlaying? { snapshot }
    func fetchArtworkData() async -> Data? { artworkData }
    func fetchLocalArtworkData(for trackKey: String) async -> Data? { artworkData }
    func send(_ command: PlaybackCommand) async {}
    func fetchActiveAirPlayDevices() async -> [String] { airPlayDevices }
    func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice] { airPlayDeviceList }
}

struct DemoCatalog: CatalogMatching {
    var result: ResolvedArtwork?
    func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork? { result }
    func clearCache() async {}
    func updateStorefronts(_ storefronts: [String]) async {}
}

struct DemoUploader: ArtworkUploading {
    func upload(_ data: Data, fileExtension: String) async throws -> UploadedArtwork {
        UploadedArtwork(url: "https://files.example.com/art.png")
    }
}

actor DemoDiscord: DiscordIPCServicing {
    private(set) var connected = false
    func connect() async throws -> DiscordUser? {
        connected = true
        return DiscordUser(id: "1", username: "demo", globalName: "Demo")
    }
    var isConnected: Bool { connected }
    func setActivity(_ activity: DiscordActivity?) async throws {}
    func disconnect() async { connected = false }
}

// MARK: - Renderer

@MainActor
enum SnapshotRenderer {
    /// Handles `TunePresence --snapshot <dir> [playing|paused|empty]` in debug builds.
    /// Returns true when snapshot mode was started.
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--snapshot") else { return false }
        let directory = index + 1 < args.count ? args[index + 1] : NSTemporaryDirectory()
        let variant = index + 2 < args.count ? args[index + 2] : "playing"
        Task { @MainActor in
            await render(variant: variant, to: URL(fileURLWithPath: directory, isDirectory: true))
            exit(0)
        }
        return true
    }

    private static func render(variant: String, to directory: URL, in languageOverride: AppLanguage? = nil) async {
        if variant == "locales" {
            for language in [AppLanguage.japanese, .german, .arabic, .french] {
                await render(variant: "locale-" + language.rawValue, to: directory)
            }
            return
        }

        let locale = variant.hasPrefix("locale-")
        let language = locale ? AppLanguage(rawValue: String(variant.dropFirst(7))) : (languageOverride ?? .english)
        guard let language, locale
                || ["playing", "paused", "blue", "airplay", "empty", "settings", "welcome", "youtube", "private", "spotify", "wave", "player-checks"].contains(variant)
        else { fail("Unknown snapshot variant " + variant) }
        if locale {
            for player in ["spotify", "youtube", "private"] {
                await render(variant: player, to: directory, in: language)
            }
        }
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { fail(error.localizedDescription) }

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if let icon = NSImage(contentsOf: root.appendingPathComponent("Resources/AppIcon.icns")) {
            NSApp.applicationIconImage = icon
        }

        let suiteName = "dev.tunepresence.snapshot." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else { fail("Cannot isolate snapshot preferences") }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.language = language
        settings.sharingEnabled = variant != "private"
        settings.presence.mentionAirPlayDevice = variant == "airplay"

        let ocean = variant == "blue" || variant == "spotify"
        let flowers = variant == "youtube"
        var track = NowPlaying(
            title: ocean ? "Tidal Glass" : "Afterglow",
            artist: ocean ? "Kai Arden" : "Eira Sol",
            album: ocean ? "Blue Hour" : "Light Leaks",
            duration: ocean ? 247 : 205,
            position: ocean ? 152 : (variant == "paused" ? 114 : 83),
            state: variant == "paused" ? .paused : .playing,
            trackID: "DEMO-1"
        )
        let coverName = ocean ? "tidal-glass" : (flowers ? "in-bloom" : "afterglow")
        let asset = root.appendingPathComponent("docs/artwork/\(coverName).jpg")
        guard let cover = try? Data(contentsOf: asset) else { fail("Missing fixture at " + asset.path) }
        if variant == "player-checks" {
            do { try await DebugPlayerChecks.run(defaults: defaults, track: track, cover: cover) }
            catch { fail("Player checks failed: \(error)") }
            return
        }
        if flowers {
            track.title = "In Bloom"
            track.artist = "The Aprils"
            track.album = "Field Notes"
            track.position = 126
            track.source = .youtubeMusic
            track.sourceURL = "https://music.youtube.com/"
            track.isControllable = false
        } else if variant == "spotify" {
            track.source = .spotify
            track.sourceURL = "https://open.spotify.com/"
        }

        let artwork = ResolvedArtwork(
            imageURL: "https://example.com/demo.jpg",
            trackViewURL: "https://music.apple.com/"
        )
        let music = DemoMusic(snapshot: variant == "empty" ? nil : track, artworkData: cover)
        if variant == "airplay" {
            music.airPlayDevices = ["Bedroom"]
            music.airPlayDeviceList = [
                .init(name: "Mac", kind: "computer", isActive: false, isAvailable: true),
                .init(name: "Living Room", kind: "Apple TV", isActive: false, isAvailable: true),
                .init(name: "Bedroom", kind: "HomePod", isActive: true, isAvailable: true),
            ]
        }
        let model = AppModel(
            settings: settings, music: music,
            catalog: DemoCatalog(result: artwork), uploader: DemoUploader(),
            discordClient: DemoDiscord(), musicRunning: { track.source == .appleMusic },
            discordRunning: { variant != "empty" }
        )
        if let data = try? Data(contentsOf: root.appendingPathComponent("Resources/Info.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            model.snapshotVersion = plist["CFBundleShortVersionString"] as? String
        }
        let suffix = locale || languageOverride != nil ? "-" + language.rawValue : ""
        if variant == "welcome" || locale {
            snapshot(WelcomeView(onFinish: {}).environment(model), name: "welcome\(suffix).png", in: directory, appearance: .darkAqua)
            snapshot(WelcomeView(showSharing: true, onFinish: {}).environment(model), name: "sharing\(suffix).png", in: directory, appearance: .darkAqua)
            if !locale { return }
        }

        settings.hasCompletedOnboarding = true
        model.controller.sharingEnabled = settings.sharingEnabled
        // Drive the same visibility and fresh-cover callbacks as a real window.
        // Keep update checks and other launch work out of offline fixtures.
        model.setPanelVisible(true, id: UUID())
        model.controller.start()
        defer { model.controller.stop() }
        if variant != "empty" {
            // Wait for the fixture rather than sleeping a fixed number of seconds on each runner.
            for _ in 0..<150 {
                let ready = model.controller.nowPlaying != nil && model.artworkStore.image(for: track) != nil
                let published = !settings.sharingEnabled || track.state == .paused || model.controller.isPresenceActive
                if ready && published && (variant != "airplay" || model.controller.airPlayOutput != nil) { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard model.controller.nowPlaying != nil, model.artworkStore.image(for: track) != nil,
                  !settings.sharingEnabled || track.state == .paused || model.controller.isPresenceActive,
                  variant != "airplay" || model.controller.airPlayOutput != nil
            else { fail("Snapshot fixture not ready for " + variant) }
        }

        if variant == "settings" || locale {
            for tab in [SettingsTab.general, .sources, .presence, .artwork, .advanced, .about] {
                let view = SettingsView(initialTab: tab).environment(model)
                snapshot(view, name: "settings-\(tab.rawValue)\(suffix)-dark.png", in: directory, appearance: .darkAqua)
                if tab == .general || tab == .presence {
                    snapshot(view, name: "settings-\(tab.rawValue)\(suffix)-light.png", in: directory, appearance: .aqua)
                }
            }
            if !locale { return }
        }
        let name = locale ? language.rawValue : variant + suffix
        let panel = PopoverView(rendersFixture: true).environment(model)
        if variant == "wave" {
            snapshot(panel, name: "wave.png", in: directory, appearance: .darkAqua, animateWave: true)
            return
        }
        snapshot(panel, name: "popover-\(name)-dark.png", in: directory, appearance: .darkAqua)
        snapshot(panel, name: "popover-\(name)-light.png", in: directory, appearance: .aqua)
        if variant == "playing" {
            snapshot(PopoverView(topInset: 24, rendersFixture: true).environment(model), name: "window-playing-dark.png", in: directory, appearance: .darkAqua)
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    private static func snapshot<V: View>(
        _ view: V,
        name: String,
        in directory: URL,
        appearance: NSAppearance.Name,
        animateWave: Bool = false
    ) {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let size = CGSize(width: max(fitting.width, 1), height: max(fitting.height, 1))
        hosting.frame = CGRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        defer { window.close() }
        let url = directory.appendingPathComponent(name)
        if animateWave {
            exportWave(in: hosting, to: url)
            return
        }
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { fail("No display surface for " + name) }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { fail("Could not encode " + name) }
        do { try data.write(to: url) } catch { fail(error.localizedDescription) }
        print("snapshot: \(name) \(Int(size.width))x\(Int(size.height))")
    }

    /// Capture one cycle of the real player with a fixed playhead. No desktop pixels or audio.
    private static func exportWave(in host: NSView, to url: URL) {
        func findTrack(_ view: NSView) -> WaveTrackView? {
            if let track = view as? WaveTrackView { return track }
            for child in view.subviews {
                if let track = findTrack(child) { return track }
            }
            return nil
        }
        let count = Int(PlaybackWave.period * 20)
        guard let track = findTrack(host),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, count, nil)
        else { fail("Cannot capture the wave") }
        let loop = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]]
        let frame = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: PlaybackWave.period / Double(count)]]
        CGImageDestinationSetProperties(destination, loop as CFDictionary)
        let box = track.convert(track.bounds, to: host).insetBy(dx: -8, dy: -2)
        for index in 0..<count {
            autoreleasepool {
                track.drawSnapshotPhase(CGFloat(index) / CGFloat(count))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: box) else { fail("No display surface") }
                host.cacheDisplay(in: box, to: rep)
                guard let image = rep.cgImage else { fail("Missing animation frame") }
                CGImageDestinationAddImage(destination, image, frame as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(destination) else { fail("Cannot write animated PNG") }
        print("snapshot: \(url.lastPathComponent) \(count) frames")
    }
}
#endif
