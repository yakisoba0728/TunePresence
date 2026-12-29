#if DEBUG
import AppKit
import CoreGraphics
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

// MARK: - Demo doubles (DEBUG only)

/// Fake Apple Music source that reports a fixed playing track with procedurally drawn cover art.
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
        return DiscordUser(id: "1", username: "yakihyuk0728", globalName: "! Yakisoba")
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

    private static func render(variant: String, to directory: URL) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Use the real app icon for snapshot renders when running the bare debug binary.
        let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let iconURL = packageRoot.appendingPathComponent("Resources/AppIcon.icns")
        if let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }

        let suiteName = "dev.tunepresence.snapshot.\(variant)"
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard

        let cover = DemoArtwork.makeCoverPNG()
        let sampled = Date()
        let playing = NowPlaying(
            title: "Ticking Away",
            artist: "VALORANT Music, Grabbitz & bbno$",
            album: "Ticking Away - Single",
            duration: 205,
            position: 42,
            state: .playing,
            trackID: "DEMO-1",
            sampledAt: sampled
        )
        let artwork = ResolvedArtwork(
            imageURL: "https://is1-ssl.mzstatic.com/image/thumb/demo/600x600bb.jpg",
            trackViewURL: "https://music.apple.com/us/album/ticking-away-single/1697933604?i=1697933607",
            artistViewURL: "https://music.apple.com/us/artist/valorant-music/1697933605",
            collectionViewURL: "https://music.apple.com/us/album/ticking-away-single/1697933604"
        )

        switch variant {
        case "player-checks":
            do {
                try await DebugPlayerChecks.run(defaults: defaults, track: playing)
            } catch {
                FileHandle.standardError.write(Data("Player checks failed: \(error)\n".utf8))
                exit(1)
            }
        case "paused":
            var paused = playing
            paused.state = .paused
            paused.position = 114
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: paused, artworkData: cover),
                catalog: DemoCatalog(result: artwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(900))
            model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
            try? await Task.sleep(for: .milliseconds(500))
            snapshot(PopoverView().environment(model), name: "popover-paused-dark.png", in: directory, appearance: .darkAqua)
            snapshot(PopoverView().environment(model), name: "popover-paused-light.png", in: directory, appearance: .aqua)
        case "empty":
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: nil, artworkData: nil),
                catalog: DemoCatalog(result: nil),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { false }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(500))
            snapshot(PopoverView().environment(model), name: "popover-empty-dark.png", in: directory, appearance: .darkAqua)
            snapshot(PopoverView().environment(model), name: "popover-empty-light.png", in: directory, appearance: .aqua)
        case "settings":
            let settings = AppSettings(defaults: defaults)
            settings.hasCompletedOnboarding = true
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: playing, artworkData: cover),
                catalog: DemoCatalog(result: artwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(900))
            model.updateState = .available(UpdateRelease(
                version: "1.5.0",
                tagName: "v1.5.0",
                releaseURL: URL(string: "https://github.com/yakisoba0728/TunePresence/releases/tag/v1.5.0")!,
                downloadURL: URL(string: "https://github.com/yakisoba0728/TunePresence/releases/download/v1.5.0/TunePresence-1.5.0.zip")!,
                notes: nil,
                publishedAt: Date()
            ))
            for tab in [SettingsTab.general, .sources, .presence, .artwork, .advanced, .about] {
                snapshot(SettingsView(initialTab: tab).environment(model), name: "settings-\(tab.rawValue)-dark.png", in: directory, appearance: .darkAqua)
            }
            snapshot(SettingsView(initialTab: .general).environment(model), name: "settings-general-light.png", in: directory, appearance: .aqua)
            snapshot(SettingsView(initialTab: .presence).environment(model), name: "settings-presence-light.png", in: directory, appearance: .aqua)
        case "welcome":
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: playing, artworkData: cover),
                catalog: DemoCatalog(result: artwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            snapshot(WelcomeView(onFinish: {}).environment(model), name: "welcome.png", in: directory, appearance: .darkAqua)
        case "blue":
            let oceanCover = DemoArtwork.makeCoverPNG(style: .ocean)
            let blue = NowPlaying(
                title: "Hype Boy",
                artist: "NewJeans",
                album: "NewJeans 1st EP 'New Jeans'",
                duration: 179,
                position: 52,
                state: .playing,
                trackID: "DEMO-BLUE",
                sampledAt: Date()
            )
            let blueArtwork = ResolvedArtwork(
                imageURL: "https://is1-ssl.mzstatic.com/image/thumb/demo-blue/600x600bb.jpg",
                trackViewURL: "https://music.apple.com/us/album/hype-boy/1700386425?i=1700386432",
                artistViewURL: "https://music.apple.com/us/artist/newjeans/1601051694",
                collectionViewURL: "https://music.apple.com/us/album/newjeans-1st-ep-new-jeans/1700386425"
            )
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: blue, artworkData: oceanCover),
                catalog: DemoCatalog(result: blueArtwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(900))
            model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
            try? await Task.sleep(for: .milliseconds(500))
            snapshot(PopoverView().environment(model), name: "popover-blue-dark.png", in: directory, appearance: .darkAqua)
            snapshot(PopoverView().environment(model), name: "popover-blue-light.png", in: directory, appearance: .aqua)
        case "youtube":
            var yt = playing
            yt.title = "Ditto"
            yt.artist = "NewJeans"
            yt.album = "OMG"
            yt.trackID = "yt-demo"
            yt.source = .youtubeMusic
            yt.sourceName = "YouTube Music"
            yt.sourceURL = "https://music.youtube.com/watch?v=abc123"
            yt.isControllable = false
            let settings = AppSettings(defaults: defaults)
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: yt, artworkData: cover),
                catalog: DemoCatalog(result: artwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(900))
            model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
            try? await Task.sleep(for: .milliseconds(500))
            snapshot(PopoverView().environment(model), name: "popover-youtube-dark.png", in: directory, appearance: .darkAqua)
        case _ where variant.hasPrefix("locale-"):
            let code = String(variant.dropFirst("locale-".count))
            if let language = AppLanguage(rawValue: code) {
                let settings = AppSettings(defaults: UserDefaults(suiteName: "dev.tunepresence.snapshot.\(language.rawValue)") ?? defaults)
                settings.language = language
                settings.hasCompletedOnboarding = true
                let model = AppModel(
                    settings: settings,
                    music: DemoMusic(snapshot: playing, artworkData: cover),
                    catalog: DemoCatalog(result: artwork),
                    uploader: DemoUploader(),
                    discordClient: DemoDiscord(),
                    musicRunning: { true },
                    discordRunning: { true }
                )
                model.controller.start()
                try? await Task.sleep(for: .milliseconds(900))
                model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
                try? await Task.sleep(for: .milliseconds(400))
                snapshot(PopoverView().environment(model), name: "popover-\(language.rawValue)-dark.png", in: directory, appearance: .darkAqua)
                snapshot(SettingsView(initialTab: .general).environment(model), name: "settings-general-\(language.rawValue)-dark.png", in: directory, appearance: .darkAqua)
            }
        case "locales":
            for language in [AppLanguage.japanese, .german, .arabic, .french] {
                let settings = AppSettings(defaults: UserDefaults(suiteName: "dev.tunepresence.snapshot.\(language.rawValue)") ?? defaults)
                settings.language = language
                settings.hasCompletedOnboarding = true
                let model = AppModel(
                    settings: settings,
                    music: DemoMusic(snapshot: playing, artworkData: cover),
                    catalog: DemoCatalog(result: artwork),
                    uploader: DemoUploader(),
                    discordClient: DemoDiscord(),
                    musicRunning: { true },
                    discordRunning: { true }
                )
                model.controller.start()
                try? await Task.sleep(for: .milliseconds(900))
                model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
                try? await Task.sleep(for: .milliseconds(400))
                snapshot(PopoverView().environment(model), name: "popover-\(language.rawValue)-dark.png", in: directory, appearance: .darkAqua)
            }
        case "airplay":
            let settings = AppSettings(defaults: defaults)
            settings.presence.mentionAirPlayDevice = true
            let music = DemoMusic(snapshot: playing, artworkData: cover)
            music.airPlayDevices = ["Bedroom"]
            music.airPlayDeviceList = [
                MusicBridge.AirPlayDevice(name: "Yakisoba’s MacBook Pro", kind: "computer", isActive: false, isAvailable: true),
                MusicBridge.AirPlayDevice(name: "Living Room", kind: "Apple TV", isActive: false, isAvailable: true),
                MusicBridge.AirPlayDevice(name: "Bedroom", kind: "HomePod", isActive: true, isAvailable: true),
                MusicBridge.AirPlayDevice(name: "Office", kind: "HomePod mini", isActive: false, isAvailable: false),
            ]
            let model = AppModel(
                settings: settings,
                music: music,
                catalog: DemoCatalog(result: artwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(4400))
            model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
            try? await Task.sleep(for: .milliseconds(400))
            snapshot(PopoverView().environment(model), name: "popover-airplay-dark.png", in: directory, appearance: .darkAqua)
        default:
            let settings = AppSettings(defaults: defaults)
            settings.hasCompletedOnboarding = true
            let model = AppModel(
                settings: settings,
                music: DemoMusic(snapshot: playing, artworkData: cover),
                catalog: DemoCatalog(result: artwork),
                uploader: DemoUploader(),
                discordClient: DemoDiscord(),
                musicRunning: { true },
                discordRunning: { true }
            )
            model.controller.start()
            try? await Task.sleep(for: .milliseconds(900))
            model.artworkStore.load(for: model.controller.nowPlaying, remoteURL: model.controller.artworkURL)
            try? await Task.sleep(for: .milliseconds(500))
            snapshot(PopoverView().environment(model), name: "popover-playing-dark.png", in: directory, appearance: .darkAqua)
            snapshot(PopoverView().environment(model), name: "popover-playing-light.png", in: directory, appearance: .aqua)
            snapshot(PopoverView(topInset: 24).environment(model), name: "window-playing-dark.png", in: directory, appearance: .darkAqua)
        }
    }

    private static func snapshot<V: View>(
        _ view: V,
        name: String,
        in directory: URL,
        appearance: NSAppearance.Name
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
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let url = directory.appendingPathComponent(name)
        try? data.write(to: url)
        print("snapshot: \(name) \(Int(size.width))x\(Int(size.height))")
        window.close()
    }
}

/// Draws a demo album cover so snapshot renders don't depend on network access.
enum DemoArtwork {
    enum Style { case sunset, ocean }

    static func makeCoverPNG(style: Style = .sunset) -> Data? {
        let ocean = style == .ocean
        let size: CGFloat = 600
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: Int(size),
            height: Int(size),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha
            )
        }

        // Deep navy to violet sky (sunset) or deep teal to sea blue (ocean).
        let sky = CGGradient(
            colorsSpace: colorSpace,
            colors: (ocean ? [color(0x05131F), color(0x0B3142), color(0x11606E)] : [color(0x0B1026), color(0x1B1B4B), color(0x4A1D6B)]) as CFArray,
            locations: [0, 0.55, 1]
        )!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])

        // Neon sun.
        let sunCenter = CGPoint(x: 300, y: 340)
        let sunGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: (ocean ? [color(0xD9FBFF), color(0x5FD4E8), color(0x1F8FB0)] : [color(0xFFD166), color(0xFF5E8A), color(0xE0247F)]) as CFArray,
            locations: [0, 0.5, 1]
        )!
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: sunCenter.x - 150, y: sunCenter.y - 150, width: 300, height: 300))
        ctx.clip()
        ctx.drawLinearGradient(sunGradient, start: CGPoint(x: 0, y: 490), end: CGPoint(x: 0, y: 190), options: [])
        ctx.setFillColor(ocean ? color(0x0B3142) : color(0x1B1B4B))
        for index in 0..<6 {
            let y = 240 - CGFloat(index) * 18
            ctx.fill(CGRect(x: 140, y: y, width: 320, height: CGFloat(4 + index * 2)))
        }
        ctx.restoreGState()

        // Sun glow.
        let glow = CGGradient(
            colorsSpace: colorSpace,
            colors: (ocean ? [color(0x5FD4E8, 0.5), color(0x5FD4E8, 0.0)] : [color(0xFF5E8A, 0.5), color(0xFF5E8A, 0.0)]) as CFArray,
            locations: [0, 1]
        )!
        ctx.drawRadialGradient(glow, startCenter: sunCenter, startRadius: 120, endCenter: sunCenter, endRadius: 320, options: [])

        // Horizon grid.
        ctx.setStrokeColor(ocean ? color(0x5EEAD4, 0.8) : color(0xFF4FA3, 0.85))
        ctx.setLineWidth(2.5)
        for index in 0..<9 {
            let y = CGFloat(index) * 22 + 10
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: size, y: y))
        }
        for index in -6...6 {
            ctx.move(to: CGPoint(x: 300 + CGFloat(index) * 24, y: 0))
            ctx.addLine(to: CGPoint(x: 300 + CGFloat(index) * 90, y: 200))
        }
        ctx.strokePath()

        // Horizon glow line.
        ctx.setStrokeColor(ocean ? color(0x99F6E4, 0.9) : color(0xFF7AB8, 0.9))
        ctx.setLineWidth(4)
        ctx.move(to: CGPoint(x: 0, y: 200))
        ctx.addLine(to: CGPoint(x: size, y: 200))
        ctx.strokePath()

        guard let image = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
