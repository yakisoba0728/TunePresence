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

    private static func render(variant: String, to directory: URL) async {
        if variant == "locales" {
            for language in [AppLanguage.japanese, .german, .arabic, .french] {
                await render(variant: "locale-" + language.rawValue, to: directory)
            }
            return
        }

        let language = variant.hasPrefix("locale-") ? AppLanguage(rawValue: String(variant.dropFirst(7))) : .english
        guard let language, variant.hasPrefix("locale-")
                || ["playing", "paused", "blue", "airplay", "empty", "settings", "welcome", "youtube", "private", "spotify", "player-checks"].contains(variant)
        else { fail("Unknown snapshot variant " + variant) }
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
        let cover = DemoArtwork.makeCoverPNG(style: ocean ? .ocean : .sunset)
        var track = NowPlaying(
            title: ocean ? "Hype Boy" : "Ticking Away",
            artist: ocean ? "NewJeans" : "VALORANT Music, Grabbitz & bbno$",
            album: ocean ? "NewJeans 1st EP 'New Jeans'" : "Ticking Away - Single",
            duration: ocean ? 179 : 205,
            position: variant == "paused" ? 114 : 42,
            state: variant == "paused" ? .paused : .playing,
            trackID: "DEMO-1"
        )
        if variant == "player-checks" {
            do { try await DebugPlayerChecks.run(defaults: defaults, track: track) }
            catch { fail("Player checks failed: \(error)") }
            return
        }
        if variant == "youtube" {
            track.title = "Ditto"
            track.artist = "NewJeans"
            track.album = "OMG"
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
        let locale = variant.hasPrefix("locale-")
        let suffix = locale ? "-" + language.rawValue : ""
        if variant == "welcome" || locale {
            snapshot(WelcomeView(onFinish: {}).environment(model), name: "welcome\(suffix).png", in: directory, appearance: .darkAqua)
            snapshot(WelcomeView(showSharing: true, onFinish: {}).environment(model), name: "sharing\(suffix).png", in: directory, appearance: .darkAqua)
            if !locale { return }
        }

        settings.hasCompletedOnboarding = true
        model.controller.sharingEnabled = settings.sharingEnabled
        model.controller.setPanelVisible(true)
        model.controller.start()
        defer { model.controller.stop() }
        if variant != "empty" {
            model.artworkStore.load(for: track)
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
        let name = locale ? language.rawValue : variant
        let panel = PopoverView().environment(model)
        snapshot(panel, name: "popover-\(name)-dark.png", in: directory, appearance: .darkAqua)
        snapshot(panel, name: "popover-\(name)-light.png", in: directory, appearance: .aqua)
        if variant == "playing" {
            snapshot(PopoverView(topInset: 24).environment(model), name: "window-playing-dark.png", in: directory, appearance: .darkAqua)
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
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { fail("No display surface for " + name) }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { fail("Could not encode " + name) }
        let url = directory.appendingPathComponent(name)
        do { try data.write(to: url) } catch { fail(error.localizedDescription) }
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
