import XCTest
@testable import TunePresenceCore

// MARK: - Fakes

private final class FakeMusic: MusicControlling, @unchecked Sendable {
    var snapshot: NowPlaying?
    var artworkData: Data?
    var airPlayDevices: [String] = []
    private(set) var commands: [PlaybackCommand] = []
    private(set) var artworkFetchCount = 0
    private(set) var seekPositions: [TimeInterval] = []

    func fetchNowPlaying() async -> NowPlaying? { snapshot }
    func fetchActiveAirPlayDevices() async -> [String] { airPlayDevices }
    func seek(to time: TimeInterval) async { seekPositions.append(time) }
    func fetchArtworkData() async -> Data? {
        artworkFetchCount += 1
        return artworkData
    }
    func send(_ command: PlaybackCommand) async { commands.append(command) }
}

private final class FakeUploader: ArtworkUploading, @unchecked Sendable {
    var result: Result<UploadedArtwork, Error> = .success(UploadedArtwork(url: "https://files.example.com/art.png"))
    private(set) var uploadCount = 0

    func upload(_ data: Data, fileExtension: String) async throws -> UploadedArtwork {
        uploadCount += 1
        return try result.get()
    }
}

private actor FakeCatalog: CatalogMatching {
    var result: ResolvedArtwork?
    private(set) var matchCount = 0
    private(set) var cleared = 0
    private(set) var storefronts: [String] = []

    init(result: ResolvedArtwork? = nil) { self.result = result }

    func setResult(_ result: ResolvedArtwork?) { self.result = result }
    func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork? {
        matchCount += 1
        return result
    }
    func clearCache() async { cleared += 1 }
    func updateStorefronts(_ storefronts: [String]) async { self.storefronts = storefronts }
}

private actor FakeDiscord: DiscordIPCServicing {
    private(set) var connected = false
    var connectError: Error?
    var setError: Error?
    private(set) var activities: [DiscordActivity?] = []
    private(set) var connectCount = 0
    private(set) var disconnectCount = 0

    func setConnectError(_ error: Error?) { connectError = error }
    func setSetError(_ error: Error?) { setError = error }

    var isConnected: Bool { connected }

    func connect() async throws -> DiscordUser? {
        connectCount += 1
        if let connectError { throw connectError }
        connected = true
        return DiscordUser(id: "1", username: "tester", globalName: "Tester")
    }

    func setActivity(_ activity: DiscordActivity?) async throws {
        if let setError { throw setError }
        activities.append(activity)
    }

    func disconnect() async {
        connected = false
        disconnectCount += 1
    }

    var sentActivities: [DiscordActivity] { activities.compactMap { $0 } }
}

// MARK: - Tests

@MainActor
final class PresenceControllerTests: XCTestCase {
    private let catalogArtwork = ResolvedArtwork(
        imageURL: "https://is1-ssl.mzstatic.com/image/thumb/abc/600x600bb.jpg",
        trackViewURL: "https://music.apple.com/us/album/1?i=2",
        artistViewURL: "https://music.apple.com/us/artist/3",
        collectionViewURL: "https://music.apple.com/us/album/1"
    )

    private struct Harness {
        let controller: PresenceController
        let music: FakeMusic
        let catalog: FakeCatalog
        let uploader: FakeUploader
        let discord: FakeDiscord
        let running: Box
    }

    /// Mutable flags shared with the controller's running-providers.
    private final class Box: @unchecked Sendable {
        var music = true
        var discord = true
    }

    private func makeHarness(options: PresenceOptions = PresenceOptions(), imgbbUploader: FakeUploader? = nil) -> Harness {
        let music = FakeMusic()
        let catalog = FakeCatalog(result: catalogArtwork)
        let uploader = FakeUploader()
        let discord = FakeDiscord()
        let box = Box()
        let controller = PresenceController(
            music: music,
            catalog: catalog,
            uploader: uploader,
            imgbbUploader: imgbbUploader,
            options: options,
            discordClient: discord,
            musicRunning: { box.music },
            discordRunning: { box.discord }
        )
        return Harness(controller: controller, music: music, catalog: catalog, uploader: uploader, discord: discord, running: box)
    }

    private func track(
        title: String = "Ticking Away",
        position: TimeInterval = 15,
        state: PlaybackState = .playing,
        trackID: String = "TRACK-1"
    ) -> NowPlaying {
        NowPlaying(
            title: title,
            artist: "Artist",
            album: "Album",
            duration: 200,
            position: position,
            state: state,
            trackID: trackID,
            sampledAt: Date()
        )
    }

    func testPlayingTrackConnectsAndPublishesActivity() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()

        let value0 = await h.discord.connectCount
        XCTAssertEqual(value0, 1)
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.details, "Ticking Away")
        XCTAssertEqual(sent.first?.state, "Artist • Album")
        XCTAssertEqual(sent.first?.assets?.largeImage, catalogArtwork.imageURL)
        XCTAssertNotNil(sent.first?.timestamps)
        XCTAssertEqual(h.controller.connection, .connected(DiscordUser(id: "1", username: "tester", globalName: "Tester")))
        XCTAssertTrue(h.controller.isPresenceActive)
        XCTAssertEqual(h.controller.artworkURL, catalogArtwork.imageURL)
        XCTAssertEqual(h.controller.trackLink?.absoluteString, catalogArtwork.trackViewURL)
        XCTAssertNotNil(h.controller.lastSyncedAt)
    }

    func testUnchangedTrackDoesNotResend() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        await h.controller.refresh()
        await h.controller.refresh()
        let count = await h.discord.activities.count
        XCTAssertEqual(count, 1)
        let matches = await h.catalog.matchCount
        XCTAssertEqual(matches, 1, "Artwork lookup must be cached per track")
    }

    func testTrackChangeSendsNewActivity() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        h.music.snapshot = track(title: "Second Song", position: 0, trackID: "TRACK-2")
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.map(\.details), ["Ticking Away", "Second Song"])
    }

    func testPauseClearsPresenceAndResumeRestoresIt() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        h.music.snapshot = track(state: .paused)
        await h.controller.refresh()
        let value1 = await h.discord.activities.last
        XCTAssertEqual(value1, .some(nil), "Clearing sends a nil activity")
        XCTAssertFalse(h.controller.isPresenceActive)
        XCTAssertEqual(h.controller.nowPlaying?.state, .paused)

        h.music.snapshot = track(position: 16)
        await h.controller.refresh()
        XCTAssertTrue(h.controller.isPresenceActive)
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.count, 2)
    }

    func testPausedWithShowWhenPausedKeepsActivityWithoutTimestamps() async {
        var options = PresenceOptions()
        options.showWhenPaused = true
        let h = makeHarness(options: options)
        h.music.snapshot = track(state: .paused)
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.count, 1)
        XCTAssertNil(sent.first?.timestamps)
        XCTAssertTrue(h.controller.isPresenceActive)
    }

    func testMusicStopsClearsPresence() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        h.music.snapshot = nil
        await h.controller.refresh()
        XCTAssertNil(h.controller.nowPlaying)
        XCTAssertFalse(h.controller.isPresenceActive)
        let value2 = await h.discord.activities.last
        XCTAssertEqual(value2, .some(nil))
    }

    func testDiscordNotRunningWaitsAndConnectsLater() async {
        let h = makeHarness()
        h.running.discord = false
        h.music.snapshot = track()
        await h.controller.refresh()
        XCTAssertEqual(h.controller.connection, .waitingForDiscord)
        let value3 = await h.discord.connectCount
        XCTAssertEqual(value3, 0)
        let value4 = await h.discord.activities.isEmpty
        XCTAssertTrue(value4)

        h.running.discord = true
        await h.controller.refresh()
        let value5 = await h.discord.connectCount
        XCTAssertEqual(value5, 1)
        XCTAssertTrue(h.controller.connection.isConnected)
        let value6 = await h.discord.sentActivities.count
        XCTAssertEqual(value6, 1)
    }

    func testConnectionFailureIsReportedAndRecoversAfterReconnect() async {
        let h = makeHarness()
        await h.discord.setConnectError(DiscordIPCError.handshakeFailed("boom"))
        h.music.snapshot = track()
        await h.controller.refresh()
        guard case .failed(let message) = h.controller.connection else {
            return XCTFail("Expected failed state, got \(h.controller.connection)")
        }
        XCTAssertTrue(message.contains("boom"))
        XCTAssertEqual(h.controller.lastError, message)

        await h.discord.setConnectError(nil)
        h.controller.reconnect()
        // reconnect() is asynchronous internally; wait briefly for it to finish.
        try? await Task.sleep(for: .milliseconds(400))
        await h.controller.refresh()
        XCTAssertTrue(h.controller.connection.isConnected)
        let value7 = await h.discord.sentActivities.count
        XCTAssertEqual(value7, 1)
    }

    func testSendFailureDisconnectsAndReconnectRestoresPresence() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        XCTAssertTrue(h.controller.isPresenceActive)

        await h.discord.setSetError(DiscordIPCError.closed(code: 1000, message: "gone"))
        h.music.snapshot = track(title: "Another", trackID: "TRACK-9")
        await h.controller.refresh()
        XCTAssertFalse(h.controller.isPresenceActive)
        XCTAssertNotNil(h.controller.lastError)
        XCTAssertFalse(h.controller.connection.isConnected)
        let value8 = await h.discord.disconnectCount
        XCTAssertGreaterThanOrEqual(value8, 1)

        await h.discord.setSetError(nil)
        h.controller.reconnect()
        try? await Task.sleep(for: .milliseconds(400))
        await h.controller.refresh()
        XCTAssertTrue(h.controller.isPresenceActive)
        let value9 = await h.discord.sentActivities.last?.details
        XCTAssertEqual(value9, "Another")
    }

    func testSeekTriggersResend() async {
        let h = makeHarness()
        h.music.snapshot = track(position: 15)
        await h.controller.refresh()
        // Same track, position jumps ahead by 40 seconds (user scrubbed).
        h.music.snapshot = track(position: 55)
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.count, 2)
        let start1 = sent[0].timestamps?.start ?? 0
        let start2 = sent[1].timestamps?.start ?? 0
        XCTAssertGreaterThan(abs(start2 - start1), 30_000)
    }

    func testSmallPositionJitterDoesNotResend() async {
        let h = makeHarness()
        h.music.snapshot = track(position: 15)
        await h.controller.refresh()
        h.music.snapshot = track(position: 16.2)
        await h.controller.refresh()
        let value10 = await h.discord.activities.count
        XCTAssertEqual(value10, 1)
    }

    func testArtworkFallsBackToLocalUpload() async {
        let h = makeHarness()
        await h.catalog.setResult(nil)
        h.music.snapshot = track()
        h.music.artworkData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.first?.assets?.largeImage, "https://files.example.com/art.png")
        XCTAssertEqual(h.uploader.uploadCount, 1)
        XCTAssertEqual(h.controller.artworkURL, "https://files.example.com/art.png")

        // Same track again: uploaded artwork is cached, no second upload.
        await h.controller.refresh()
        XCTAssertEqual(h.uploader.uploadCount, 1)
    }

    func testArtworkDisabledProducesTextOnlyActivity() async {
        var options = PresenceOptions()
        options.useCatalogArtwork = false
        options.uploadLocalArtwork = false
        let h = makeHarness(options: options)
        h.music.snapshot = track()
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.count, 1)
        XCTAssertNil(sent.first?.assets)
        let value11 = await h.catalog.matchCount
        XCTAssertEqual(value11, 0)
        XCTAssertEqual(h.music.artworkFetchCount, 0)
    }

    func testUploadFailureStillPublishesWithoutArtwork() async {
        let h = makeHarness()
        await h.catalog.setResult(nil)
        h.uploader.result = .failure(ArtworkUploadError.serverError(500))
        h.music.snapshot = track()
        h.music.artworkData = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.count, 1)
        XCTAssertNil(sent.first?.assets)
        XCTAssertTrue(h.controller.isPresenceActive)
    }

    func testOptionsChangeResendsImmediately() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        var options = h.controller.options
        options.secondLine = .artist
        h.controller.options = options
        try? await Task.sleep(for: .milliseconds(300))
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.last?.state, "Artist")
    }

    func testStorefrontChangeUpdatesCatalog() async {
        let h = makeHarness()
        var options = h.controller.options
        options.catalogRegion = .southKorea
        h.controller.options = options
        try? await Task.sleep(for: .milliseconds(200))
        let storefronts = await h.catalog.storefronts
        XCTAssertEqual(storefronts, ["KR", "US"])
    }

    func testPlaybackCommandsAreForwarded() async {
        let h = makeHarness()
        await h.controller.sendPlaybackCommand(.playPause)
        await h.controller.sendPlaybackCommand(.next)
        await h.controller.sendPlaybackCommand(.previous)
        XCTAssertEqual(h.music.commands, [.playPause, .next, .previous])
    }

    func testClearCachesInvalidatesCatalogAndArtwork() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        h.controller.invalidateArtworkCache()
        try? await Task.sleep(for: .milliseconds(200))
        await h.controller.refresh()
        let matches = await h.catalog.matchCount
        XCTAssertEqual(matches, 2, "Invalidating the artwork cache forces a fresh catalog lookup")
    }

    func testAirPlayOutputIsDetectedAndIncludedWhenEnabled() async {
        var options = PresenceOptions()
        options.mentionAirPlayDevice = true
        let h = makeHarness(options: options)
        h.music.snapshot = track()
        h.music.airPlayDevices = ["Living Room"]
        h.controller.start()
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(h.controller.airPlayOutput, "Living Room")
        let sent = await h.discord.sentActivities
        XCTAssertTrue(sent.contains { $0.state?.contains("Living Room") == true })
        h.controller.stop()
    }

    func testAirPlayOutputIsHiddenFromPresenceWhenDisabled() async {
        let h = makeHarness()
        h.music.snapshot = track()
        h.music.airPlayDevices = ["Living Room"]
        h.controller.start()
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(h.controller.airPlayOutput, "Living Room")
        let sent = await h.discord.sentActivities
        XCTAssertTrue(sent.allSatisfy { $0.state?.contains("Living Room") != true })
        h.controller.stop()
    }

    func testImgBBHostIsUsedWhenConfigured() async {
        var options = PresenceOptions()
        options.artworkHost = .imgbb
        options.imgbbAPIKey = "test-key"
        let imgbb = FakeUploader()
        imgbb.result = .success(UploadedArtwork(url: "https://i.ibb.co/abc/cover.png"))
        let h = makeHarness(options: options, imgbbUploader: imgbb)
        await h.catalog.setResult(nil)
        h.music.snapshot = track()
        h.music.artworkData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        await h.controller.refresh()
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.first?.assets?.largeImage, "https://i.ibb.co/abc/cover.png")
        XCTAssertEqual(imgbb.uploadCount, 1)
        XCTAssertEqual(h.uploader.uploadCount, 0, "litterbox must not be used when ImgBB is selected")
    }

    func testImgBBWithoutKeyFallsBackToLitterbox() async {
        var options = PresenceOptions()
        options.artworkHost = .imgbb
        options.imgbbAPIKey = "   "
        let imgbb = FakeUploader()
        let h = makeHarness(options: options, imgbbUploader: imgbb)
        await h.catalog.setResult(nil)
        h.music.snapshot = track()
        h.music.artworkData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        await h.controller.refresh()
        XCTAssertEqual(imgbb.uploadCount, 0)
        XCTAssertEqual(h.uploader.uploadCount, 1)
    }

    func testExpiredTemporaryArtworkIsUploadedAgain() async {
        let h = makeHarness()
        await h.catalog.setResult(nil)
        // An upload that expires immediately (like a litterbox URL after its hour is up).
        h.uploader.result = .success(UploadedArtwork(url: "https://files.example.com/art.png", expiresAt: Date().addingTimeInterval(-5)))
        h.music.snapshot = track()
        h.music.artworkData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        await h.controller.refresh()
        XCTAssertEqual(h.uploader.uploadCount, 1)
        await h.controller.refresh()
        XCTAssertEqual(h.uploader.uploadCount, 2, "Expired uploads must be re-resolved")

        // A permanent upload (no expiry) is cached and not uploaded again.
        h.uploader.result = .success(UploadedArtwork(url: "https://files.example.com/permanent.png", expiresAt: nil))
        await h.controller.refresh()
        await h.controller.refresh()
        XCTAssertEqual(h.uploader.uploadCount, 3)
    }

    func testSeekForwardsToMusic() async {
        let h = makeHarness()
        await h.controller.seek(to: 42.5)
        XCTAssertEqual(h.music.seekPositions, [42.5])
    }

    func testStartAndStopLifecycle() async {
        let h = makeHarness()
        h.music.snapshot = track()
        h.controller.start()
        XCTAssertTrue(h.controller.isStarted)
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(h.controller.isPresenceActive)
        h.controller.stop()
        XCTAssertFalse(h.controller.isStarted)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(h.controller.isPresenceActive)
        let value12 = await h.discord.activities.last
        XCTAssertEqual(value12, .some(nil))
        let value13 = await h.discord.isConnected
        XCTAssertFalse(value13)
    }
}

extension PresenceControllerTests {
    func testAuditSpotifyWithoutAppleMusic() async {
        let h = makeHarness()
        h.running.music = false
        var item = track()
        item.source = .spotify
        h.music.snapshot = item
        await h.controller.refresh()
        XCTAssertEqual(h.controller.nowPlaying?.source, .spotify)
    }

    func testAuditYouTubeWithoutAppleMusic() async {
        let h = makeHarness()
        h.running.music = false
        var item = track()
        item.source = .youtubeMusic
        item.isControllable = false
        h.music.snapshot = item
        await h.controller.refresh()
        XCTAssertEqual(h.controller.nowPlaying?.source, .youtubeMusic)
    }

    func testAuditDisabledAppleMusicStillPollsAirPlay() async {
        var options = PresenceOptions()
        options.sourceAppleMusic = false
        let h = makeHarness(options: options)
        h.music.airPlayDevices = ["Bedroom"]
        h.controller.start()
        defer { h.controller.stop() }
        try? await Task.sleep(for: .milliseconds(350))
        XCTAssertNil(h.controller.airPlayOutput)
    }
}
