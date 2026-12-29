import AppKit
import XCTest
@testable import TunePresence
import TunePresenceCore
import TunePresenceL10n

private actor TestSource: MusicControlling {
    var cover: Data?
    private(set) var requests = 0
    private(set) var localRequests = 0
    private(set) var polls = 0
    private(set) var localKeys = [String]()
    private var trackID = "demo"

    init(cover: Data? = nil) { self.cover = cover }
    func changeTrack(to id: String) { trackID = id }
    func fetchNowPlaying() async -> NowPlaying? {
        polls += 1
        return NowPlaying(title: "Example", artist: "Demo", trackID: trackID, source: .spotify)
    }
    func fetchArtworkData() async -> Data? {
        requests += 1
        return cover
    }
    func fetchLocalArtworkData(for trackKey: String) async -> Data? {
        localRequests += 1
        localKeys.append(trackKey)
        return cover
    }
    func send(_ command: PlaybackCommand) async {}
}

private actor TestClient: DiscordIPCServicing {
    var isConnected = false
    private(set) var updates = 0
    func connect() async throws -> DiscordUser? {
        isConnected = true
        return nil
    }
    func setActivity(_ activity: DiscordActivity?) async throws {
        if activity != nil { updates += 1 }
    }
    func disconnect() async { isConnected = false }
}

@MainActor
final class AppModelTests: XCTestCase {
    private func model(_ settings: AppSettings, source: TestSource, client: TestClient) -> AppModel {
        AppModel(settings: settings, music: source, discordClient: client,
                 musicRunning: { false }, discordRunning: { true })
    }

    private func waitFor(_ condition: () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let end = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < end {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("State did not settle", file: file, line: line)
    }

    func testSetupBlocksPlaybackAndPrivateStartStaysLocal() async {
        let name = "dev.tunepresence.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        let source = TestSource()
        let client = TestClient()
        let app = model(settings, source: source, client: client)
        defer { app.controller.stop() }
        app.start()
        XCTAssertFalse(app.controller.isStarted)
        XCTAssertFalse(app.isMenuBarIconVisible)
        var draft = SetupChoices()
        draft.options.sourceAppleMusic = false
        draft.options.sourceSpotify = true
        draft.sharing = false
        draft.updates = false
        draft.apply(to: settings)
        let polls = await source.polls
        XCTAssertEqual(polls, 0)
        XCTAssertFalse(app.controller.isStarted)
        settings.hasCompletedOnboarding = true
        app.start()
        await waitFor { app.controller.nowPlaying?.source == .spotify }
        XCTAssertTrue(app.isMenuBarIconVisible)
        XCTAssertNil(app.musicAccessGranted)
        XCTAssertFalse(app.controller.sharingEnabled)
        XCTAssertFalse(app.artworkStore.allowNetwork)
        XCTAssertFalse(settings.presence.useCatalogArtwork)
        let count = await client.updates
        XCTAssertEqual(count, 0)
        settings.sharingEnabled = true
        await waitFor { await client.updates > 0 }
        XCTAssertTrue(app.artworkStore.allowNetwork)
    }

    func testPlayerWindowsShareVisibilityAndOnlyLoadArtWhenOpen() async throws {
        let name = "dev.tunepresence.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.hasCompletedOnboarding = true
        settings.presence.useCatalogArtwork = false
        settings.sharingEnabled = false
        settings.checkForUpdatesAutomatically = false
        let source = TestSource(cover: try fixture())
        let app = model(settings, source: source, client: TestClient())
        defer { app.controller.stop() }
        app.start()
        await waitFor { app.controller.nowPlaying != nil }
        let initial = await source.localRequests
        XCTAssertEqual(initial, 0)
        let a = UUID(), b = UUID()
        app.setPanelVisible(true, id: a)
        app.setPanelVisible(true, id: b)
        app.setPanelVisible(false, id: a)
        XCTAssertTrue(app.isPanelVisible)
        await waitFor { app.artworkStore.image(for: app.controller.nowPlaying) != nil }
        let local = await source.localRequests
        let regular = await source.requests
        XCTAssertEqual(local, 1)
        XCTAssertEqual(regular, 0)
        app.setPanelVisible(false, id: b)
        XCTAssertFalse(app.isPanelVisible)
        XCTAssertFalse(app.controller.isPanelSnapshotReady)
    }

    func testOpeningAfterHiddenSongChangeOnlyLoadsCoverForNewSample() async throws {
        let name = "dev.tunepresence.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.hasCompletedOnboarding = true
        settings.sharingEnabled = false
        settings.checkForUpdatesAutomatically = false
        let source = TestSource(cover: try fixture())
        let app = model(settings, source: source, client: TestClient())
        app.start()
        defer { app.controller.stop() }
        await waitFor { app.controller.nowPlaying?.trackID == "demo" }
        await source.changeTrack(to: "next")
        let id = UUID()
        app.setPanelVisible(true, id: id)
        XCTAssertFalse(app.controller.isPanelSnapshotReady)
        await waitFor { app.controller.isPanelSnapshotReady && app.controller.nowPlaying?.trackID == "next" }
        let fresh = try XCTUnwrap(app.controller.nowPlaying)
        await waitFor { app.artworkStore.image(for: fresh) != nil }
        let requests = await source.localKeys
        XCTAssertEqual(requests, [fresh.trackKey])

        // Opening the menu while the standalone player is already on screen
        // must not reuse its current song or blank its controls.
        let menu = UUID()
        await source.changeTrack(to: "third")
        app.setPanelVisible(true, id: menu)
        XCTAssertTrue(app.isPanelReady(id))
        XCTAssertFalse(app.isPanelReady(menu))
        await waitFor { app.isPanelReady(menu) }
        XCTAssertEqual(app.controller.nowPlaying?.trackID, "third")
        app.setPanelVisible(false, id: menu)
        XCTAssertFalse(app.isPanelReady(menu))
        XCTAssertTrue(app.isPanelReady(id))
        app.setPanelVisible(false, id: id)
        XCTAssertFalse(app.isPanelReady(id))
    }

    private func fixture() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 700,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    func testCoverDecodingIsBoundedAndRetriesAMiss() async throws {
        actor Responses {
            let data: Data
            var attempts = 0
            init(_ data: Data) { self.data = data }
            func next() -> Data? {
                attempts += 1
                return attempts > 1 ? data : nil
            }
        }
        let responses = try Responses(fixture())
        let store = ArtworkStore(music: TestSource(), retryDelay: .milliseconds(20), download: { _ in
            await responses.next()
        })
        for i in 0...ArtworkStore.capacity {
            let sample = NowPlaying(title: "Title", artist: "Artist", trackID: String(i))
            store.load(for: sample, remoteURL: "https://example.com/fixture")
            await waitFor { store.image(for: sample) != nil }
            let image = try XCTUnwrap(store.image(for: sample))
            XCTAssertEqual(image.width, ArtworkStore.pixelLimit)
            XCTAssertEqual(Double(image.height) / Double(image.width), 0.7, accuracy: 0.003)
            XCTAssertLessThanOrEqual(store.covers.count, ArtworkStore.capacity)
        }
        let attempts = await responses.attempts
        XCTAssertEqual(attempts, ArtworkStore.capacity + 2)
        let first = NowPlaying(title: "Title", artist: "Artist", trackID: "0")
        let last = NowPlaying(title: "Title", artist: "Artist", trackID: String(ArtworkStore.capacity))
        XCTAssertNil(store.image(for: first))
        XCTAssertEqual(store.covers.count, ArtworkStore.capacity)
        store.hidePlayer(keeping: last)
        XCTAssertEqual(store.covers.count, 1)
        XCTAssertNotNil(store.image(for: last))
        store.hidePlayer(keeping: nil)
        XCTAssertTrue(store.covers.isEmpty)
        store.clear()
        XCTAssertTrue(store.covers.isEmpty)
    }

    func testLateCoverDoesNotRepopulateAfterClear() async throws {
        actor Gate {
            var waiter: CheckedContinuation<Data?, Never>?
            func suspend() async -> Data? {
                await withCheckedContinuation { waiter = $0 }
            }
            func complete(_ value: Data) { waiter?.resume(returning: value); waiter = nil }
            var waiting: Bool { waiter != nil }
        }
        let cover = try fixture()
        let gate = Gate()
        let store = ArtworkStore(music: TestSource(), download: { _ in await gate.suspend() })
        let sample = NowPlaying(title: "Title", artist: "Artist", trackID: "clear")
        store.load(for: sample, remoteURL: "https://example.com/fixture")
        await waitFor { await gate.waiting }
        store.clear()
        await gate.complete(cover)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertNil(store.image(for: sample))
    }

    func testSetupCopyIsAvailableForAllLanguages() async {
        for language in AppLanguage.allCases {
            let text = SetupCopy.localized(language)
            XCTAssertFalse(text.next.isEmpty)
            XCTAssertFalse(text.back.isEmpty)
            XCTAssertTrue(text.share.contains("Discord"))
            XCTAssertTrue(text.catalog.contains("Apple"))
            XCTAssertTrue(text.upload.contains("Litterbox"))
        }
    }
}
