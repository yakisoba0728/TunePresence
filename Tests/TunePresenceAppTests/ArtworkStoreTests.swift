import AppKit
import XCTest
@testable import TunePresence
import TunePresenceCore

private let appleCover = "https://is1-ssl.mzstatic.com/image/thumb/Music/cover/600x600bb.jpg"

private struct CoverCatalog: CatalogMatching {
    func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork? { .init(imageURL: appleCover) }
    func clearCache() async {}
    func updateStorefronts(_ storefronts: [String]) async {}
}

private actor CoverDiscord: DiscordIPCServicing {
    var isConnected = false
    func connect() async throws -> DiscordUser? { isConnected = true; return nil }
    func setActivity(_ activity: DiscordActivity?) async throws {}
    func disconnect() async { isConnected = false }
}

/// A deliberately non-cancellable player. A stale read can still return after
/// the current request has been cleared, closed, or superseded by another song.
@MainActor private final class CoverPlayer: MusicControlling {
    var item = NowPlaying(title: "Demo", artist: "Artist", state: .playing, trackID: "a")
    var bytes: Data?
    var holdLocal = false
    var held: [String: CheckedContinuation<Data?, Never>] = [:]
    var localReads: [String] = []
    var remoteReads = 0

    func fetchNowPlaying() async -> NowPlaying? { item }
    func fetchArtworkData() async -> Data? { remoteReads += 1; return nil }
    func fetchLocalArtworkData(for key: String) async -> Data? {
        localReads.append(key)
        guard holdLocal else { return bytes }
        return await withCheckedContinuation { held[key] = $0 }
    }
    func release(_ key: String, _ data: Data?) {
        held.removeValue(forKey: key)?.resume(returning: data)
    }
    func send(_ command: PlaybackCommand) async {}
}

@MainActor private final class CoverNetwork {
    var hits: [String] = []
    var bytes: Data?
    var hold = false
    var held: CheckedContinuation<Data?, Never>?
    func fetch(_ url: String) async -> Data? {
        hits.append(url)
        guard hold else { return bytes }
        return await withCheckedContinuation { held = $0 }
    }
    func release() { held?.resume(returning: bytes); held = nil }
}

@MainActor final class ArtworkStoreTests: XCTestCase {
    private func image(width: Int = 50) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 50, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func waitFor(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            if ContinuousClock.now >= deadline { XCTFail(message); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testHiddenTrackChangePrimesOneLocalCoverBeforeOpening() async throws {
        let name = "dev.tunepresence.artwork.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.hasCompletedOnboarding = true
        settings.sharingEnabled = false
        let player = CoverPlayer()
        player.bytes = try image()
        let store = ArtworkStore(music: player, allowNetwork: false, preparationDelay: .milliseconds(10))
        let model = AppModel(settings: settings, music: player, artworkStore: store, catalog: CoverCatalog(),
                             discordClient: CoverDiscord(), musicRunning: { true }, discordRunning: { false })
        model.start()
        defer { model.controller.stop() }
        try await waitFor("Initial local cover") { store.image(for: player.item) != nil }
        let a = player.item
        for _ in 0..<12 { await model.controller.refresh() }
        XCTAssertEqual(player.localReads, [a.trackKey])
        player.item.trackID = "b"
        await model.controller.refresh()
        let b = player.item
        try await waitFor("Second local cover") { store.image(for: b) != nil }
        XCTAssertEqual(store.covers.count, 1)
        XCTAssertNil(store.image(for: a))
        XCTAssertNotNil(store.backdrop(for: b))
        let id = UUID()
        for _ in 0..<3 {
            model.setPanelVisible(true, id: id)
            try await waitFor("Fresh metadata on reopen") { model.isPanelReady(id) }
            XCTAssertNotNil(store.image(for: model.controller.nowPlaying))
            model.setPanelVisible(false, id: id)
        }
        XCTAssertEqual(player.localReads, [a.trackKey, b.trackKey])
        XCTAssertEqual(player.remoteReads, 0)
    }

    func testQuickSkipsAndReopenReuseOnlyTheCurrentLocalRead() async throws {
        let player = CoverPlayer()
        player.holdLocal = true
        let store = ArtworkStore(music: player, preparationDelay: .seconds(10))
        let item = player.item
        var skipped = item
        skipped.trackID = "skip"
        store.prepareWhileHidden(for: skipped)
        store.prepareWhileHidden(for: item)
        store.load(for: item)
        defer { player.release(item.trackKey, nil) }
        try await waitFor("Opening bypasses the preparation delay") { player.held[item.trackKey] != nil }
        store.hidePlayer(keeping: item)
        store.load(for: item)
        player.release(item.trackKey, try image())
        try await waitFor("The same request was adopted") { store.image(for: item) != nil }
        XCTAssertEqual(player.localReads, [item.trackKey])
        XCTAssertNil(store.image(for: skipped))
    }

    func testFastLocalReadSuppressesAllNetworkWork() async throws {
        let player = CoverPlayer()
        player.bytes = try image()
        let net = CoverNetwork()
        let store = ArtworkStore(music: player, localHeadStart: .seconds(10),
                                 download: { url in await net.fetch(url) })
        store.load(for: player.item, remoteURL: appleCover)
        try await waitFor("Local cover") { store.image(for: player.item) != nil }
        XCTAssertTrue(net.hits.isEmpty)
        XCTAssertEqual(player.localReads.count, 1)
    }

    func testDefiniteMissSkipsRemainingLocalHeadStart() async throws {
        let player = CoverPlayer()
        let net = CoverNetwork()
        net.bytes = try image()
        let store = ArtworkStore(music: player, localHeadStart: .seconds(10),
                                 download: { url in await net.fetch(url) })
        store.load(for: player.item, remoteURL: appleCover)
        try await waitFor("No local cover, so the catalog can start immediately") {
            store.image(for: player.item) != nil
        }
        XCTAssertEqual(net.hits, [appleCover])
        XCTAssertEqual(player.localReads.count, 1)
    }

    func testKnownAndLateCatalogURLsBothBeatABlockedMusicRead() async throws {
        for late in [false, true] {
            let player = CoverPlayer()
            player.holdLocal = true
            let net = CoverNetwork()
            net.bytes = try image()
            let store = ArtworkStore(music: player, localHeadStart: .milliseconds(25),
                                     download: { url in await net.fetch(url) })
            let item = player.item
            defer { player.release(item.trackKey, nil) }
            store.load(for: item, remoteURL: late ? nil : appleCover)
            try await waitFor("Source read") { player.held[item.trackKey] != nil }
            if late { store.load(for: item, remoteURL: appleCover) }
            try await waitFor("Catalog must not wait for Music") { store.image(for: item) != nil }
            let first = try XCTUnwrap(store.image(for: item))
            player.release(item.trackKey, try image(width: 80))
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertTrue(first === store.image(for: item))
            XCTAssertEqual(net.hits, [appleCover])
            XCTAssertEqual(player.localReads.count, 1)
        }
    }

    func testLateAddressAfterMissDoesNotRepeatSourceRead() async throws {
        let player = CoverPlayer()
        let net = CoverNetwork()
        net.bytes = try image()
        let store = ArtworkStore(music: player, download: { url in await net.fetch(url) })
        store.load(for: player.item)
        try await waitFor("Source miss") { !player.localReads.isEmpty }
        try await Task.sleep(for: .milliseconds(30))
        store.load(for: player.item, remoteURL: appleCover)
        try await waitFor("Missing local art should use the late URL") { store.image(for: player.item) != nil }
        XCTAssertEqual(net.hits, [appleCover])
        XCTAssertEqual(player.localReads.count, 1)
    }

    func testBackgroundUsesOneMatchedAppleImageAndAdoptsItOnOpen() async throws {
        let player = CoverPlayer()
        let net = CoverNetwork()
        net.bytes = try image()
        net.hold = true
        let store = ArtworkStore(music: player, preparationDelay: .milliseconds(5),
                                 preload: { url in await net.fetch(url) },
                                 download: { _ in XCTFail("Duplicated the background request"); return nil })
        let item = player.item
        defer { net.release() }
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        try await waitFor("Background request on local miss") { net.held != nil }
        store.setPreloadURL(appleCover, for: item)
        store.load(for: item, remoteURL: appleCover)
        net.release()
        try await waitFor("Visible player adopted the background download") { store.image(for: item) != nil }
        XCTAssertEqual(net.hits, [appleCover])
        XCTAssertEqual(player.localReads.count, 1)
    }

    func testAdoptedPreloadFailureUsesNormalForegroundLimitsImmediately() async throws {
        let player = CoverPlayer()
        let background = CoverNetwork()
        background.hold = true
        let visible = CoverNetwork()
        visible.bytes = try image()
        let store = ArtworkStore(music: player, preparationDelay: .milliseconds(5),
                                 preload: { url in await background.fetch(url) },
                                 download: { url in await visible.fetch(url) })
        let item = player.item
        defer { background.release() }
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        try await waitFor("Preload in progress") { background.held != nil }
        store.load(for: item, remoteURL: appleCover)
        background.release()
        try await waitFor("Player recovered from stricter background limits") { store.image(for: item) != nil }
        XCTAssertEqual(background.hits, [appleCover])
        XCTAssertEqual(visible.hits, [appleCover])
        XCTAssertEqual(player.localReads.count, 1)
    }

    func testBackgroundSkipsExternalHostsLocalHitsPrivateAndInactivePlayers() async throws {
        let player = CoverPlayer()
        let net = CoverNetwork()
        let store = ArtworkStore(music: player, preparationDelay: .milliseconds(5),
                                 preload: { url in await net.fetch(url) })
        var item = player.item
        item.state = .paused
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        item.state = .playing
        item.source = .spotify
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        item.source = .appleMusic
        store.prepareWhileHidden(for: item)
        store.setPreloadURL("https://example.org/cover.jpg", for: item)
        try await waitFor("Local check completed") { player.localReads.count == 1 }
        try await Task.sleep(for: .milliseconds(35))
        store.allowNetwork = false
        item.trackID = "private"
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        try await waitFor("Private local check") { player.localReads.count == 2 }
        try await Task.sleep(for: .milliseconds(30))
        store.allowNetwork = true
        player.bytes = try image()
        item.trackID = "local"
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        try await waitFor("Local art wins") { store.image(for: item) != nil }
        XCTAssertTrue(net.hits.isEmpty)
        XCTAssertEqual(player.localReads.count, 3)
        XCTAssertEqual(player.remoteReads, 0)
    }

    func testBackgroundOptInIsRequiredAndDisablingDiscardsLateImage() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.isLowPowerModeEnabled, "Preloading is disabled in Low Power Mode")
        let name = "dev.tunepresence.preload.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.hasCompletedOnboarding = true
        let player = CoverPlayer()
        let net = CoverNetwork()
        net.hold = true
        net.bytes = try image()
        let store = ArtworkStore(music: player, preparationDelay: .milliseconds(5),
                                 preload: { url in await net.fetch(url) })
        let model = AppModel(settings: settings, music: player, artworkStore: store, catalog: CoverCatalog(),
                             discordClient: CoverDiscord(), musicRunning: { true }, discordRunning: { true })
        model.start()
        defer { model.controller.stop(); net.release() }
        try await waitFor("First local miss and match") {
            model.controller.artworkURL == appleCover && player.localReads.count == 1
        }
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(net.hits.isEmpty)
        settings.preloadAppleMusicArtwork = true
        try await waitFor("Opt-in starts the download") { net.held != nil }
        for _ in 0..<5 { await model.controller.refresh() }
        settings.preloadAppleMusicArtwork = false
        net.release()
        try await Task.sleep(for: .milliseconds(35))
        XCTAssertEqual(net.hits, [appleCover])
        XCTAssertNil(store.image(for: player.item))
    }

    func testBackgroundMissNeverLoopsAndForegroundCanRecover() async throws {
        let player = CoverPlayer()
        let net = CoverNetwork()
        let store = ArtworkStore(music: player, retryDelay: .milliseconds(10), preparationDelay: .milliseconds(5),
                                 preload: { url in await net.fetch(url) }, download: { url in await net.fetch(url) })
        let item = player.item
        store.prepareWhileHidden(for: item)
        store.setPreloadURL(appleCover, for: item)
        try await waitFor("First background request") { net.hits.count == 1 }
        try await Task.sleep(for: .milliseconds(75))
        XCTAssertEqual(net.hits.count, 1)
        XCTAssertEqual(player.localReads.count, 1)
        net.bytes = try image()
        store.load(for: item, remoteURL: appleCover)
        try await waitFor("Foreground should retry a background miss") { store.image(for: item) != nil }
        XCTAssertEqual(net.hits.count, 2)
    }

    func testNewTrackInvalidatesEvenAnUncancellableLocalRead() async throws {
        let player = CoverPlayer()
        player.holdLocal = true
        let store = ArtworkStore(music: player, preparationDelay: .milliseconds(5))
        let first = player.item
        var next = first
        next.trackID = "next"
        defer { player.release(first.trackKey, nil) }
        store.prepareWhileHidden(for: first)
        try await waitFor("First read is pending") { player.held[first.trackKey] != nil }
        player.bytes = try image(width: 75)
        player.holdLocal = false
        store.prepareWhileHidden(for: next)
        try await waitFor("New track should win") { store.image(for: next) != nil }
        player.release(first.trackKey, try image())
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertNil(store.image(for: first))
        XCTAssertNotNil(store.image(for: next))
        XCTAssertEqual(store.covers.count, 1)
        store.clear()
        XCTAssertTrue(store.covers.isEmpty)
    }
}
