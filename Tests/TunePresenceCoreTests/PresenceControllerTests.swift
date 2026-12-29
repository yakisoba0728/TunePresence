import XCTest
@testable import TunePresenceCore

// MARK: - Fakes

private final class FakeMusic: MusicControlling, @unchecked Sendable {
    var snapshot: NowPlaying?
    var artworkData: Data?
    var airPlayDevices: [String] = []
    private(set) var commands: [PlaybackCommand] = []
    private(set) var airPlayFetchCount = 0
    private(set) var artworkFetchCount = 0
    private(set) var seekPositions: [TimeInterval] = []

    func fetchNowPlaying() async -> NowPlaying? { snapshot }
    func fetchActiveAirPlayDevices() async -> [String] {
        airPlayFetchCount += 1
        return airPlayDevices
    }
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
    private var hold = false
    private var heldMatch: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { heldMatch != nil }
    func holdNextMatch() { hold = true }
    func releaseMatch() {
        heldMatch?.resume()
        heldMatch = nil
    }

    init(result: ResolvedArtwork? = nil) { self.result = result }

    func setResult(_ result: ResolvedArtwork?) { self.result = result }
    func match(for nowPlaying: NowPlaying) async -> ResolvedArtwork? {
        matchCount += 1
        if hold {
            hold = false
            await withCheckedContinuation { heldMatch = $0 }
        }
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
    private var hold = false
    private var heldWrite: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { heldWrite != nil }
    func holdNextWrite() { hold = true }
    func releaseWrite() {
        heldWrite?.resume()
        heldWrite = nil
    }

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
        if hold {
            hold = false
            await withCheckedContinuation { heldWrite = $0 }
        }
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
        await eventually { h.controller.isPresenceActive }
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
        await eventually { h.controller.isPresenceActive }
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
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
        let h = makeHarness(options: options)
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
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
        let h = makeHarness(options: options)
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
        await eventually { await h.discord.sentActivities.last?.state == "Artist" }
        let sent = await h.discord.sentActivities
        XCTAssertEqual(sent.last?.state, "Artist")
    }

    func testStorefrontChangeUpdatesCatalog() async {
        let h = makeHarness()
        var options = h.controller.options
        options.catalogRegion = .southKorea
        h.controller.options = options
        await eventually { await h.catalog.storefronts == ["KR", "US"] }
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
        await eventually { await h.catalog.matchCount == 2 }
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
        await h.controller.refresh()
        XCTAssertEqual(h.controller.airPlayOutput, "Living Room")
        let sent = await h.discord.sentActivities
        XCTAssertTrue(sent.contains { $0.state?.contains("Living Room") == true })
        h.controller.stop()
    }

    func testAirPlayOutputIsHiddenFromPresenceWhenDisabled() async {
        let h = makeHarness()
        h.music.snapshot = track()
        h.music.airPlayDevices = ["Living Room"]
        h.controller.setPanelVisible(true)
        await h.controller.refresh()
        XCTAssertEqual(h.controller.airPlayOutput, "Living Room")
        let sent = await h.discord.sentActivities
        XCTAssertTrue(sent.allSatisfy { $0.state?.contains("Living Room") != true })
        h.controller.stop()
    }

    func testImgBBHostIsUsedWhenConfigured() async {
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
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

    func testImgBBWithoutKeySkipsUpload() async {
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
        options.artworkHost = .imgbb
        options.imgbbAPIKey = "   "
        let imgbb = FakeUploader()
        let h = makeHarness(options: options, imgbbUploader: imgbb)
        await h.catalog.setResult(nil)
        h.music.snapshot = track()
        h.music.artworkData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        await h.controller.refresh()
        XCTAssertEqual(imgbb.uploadCount, 0)
        XCTAssertEqual(h.uploader.uploadCount, 0)
        XCTAssertEqual(h.music.artworkFetchCount, 0)
        XCTAssertTrue(h.controller.isPresenceActive)
    }

    func testExpiredTemporaryArtworkIsUploadedAgain() async {
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
        let h = makeHarness(options: options)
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

    func testStoppingControllerReleasesListenerAndRestartReopensIt() async {
        // No desktop sources, workspace observers or real Discord in this lifecycle test.
        var options = PresenceOptions()
        options.sourceAppleMusic = false
        options.sourceTidal = false
        options.sourceYouTubeMusic = false
        options.sourceSpotify = false
        options.sourceOtherApps = false
        let prefs = SourcePreferences(options: options)
        let source = SourceCoordinator(preferencesProvider: { prefs }, extensionPort: 0, startExtensionListener: false)
        let controller = PresenceController(music: source, catalog: FakeCatalog(), options: options,
                                            discordClient: FakeDiscord(), musicRunning: { false }, discordRunning: { false })
        defer { controller.stop() }
        func awaitStatus(listening: Bool) async {
            for _ in 0..<100 {
                switch source.extensionStatus {
                case .listening where listening, .stopped where !listening: return
                default: try? await Task.sleep(for: .milliseconds(20))
                }
            }
            XCTFail("Unexpected status: \(source.extensionStatus)")
        }
        for _ in 0..<2 {
            controller.start()
            await awaitStatus(listening: true)
            controller.stop()
            await awaitStatus(listening: false)
        }
    }

    func testStartAndStopLifecycle() async {
        let h = makeHarness()
        h.music.snapshot = track()
        h.controller.start()
        XCTAssertTrue(h.controller.isStarted)
        await eventually { h.controller.isPresenceActive }
        XCTAssertTrue(h.controller.isPresenceActive)
        h.controller.stop()
        XCTAssertFalse(h.controller.isStarted)
        await eventually { await h.discord.disconnectCount > 0 }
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

    func testDisabledAppleMusicSkipsAirPlay() async {
        var options = PresenceOptions()
        options.sourceAppleMusic = false
        let h = makeHarness(options: options)
        h.music.airPlayDevices = ["Bedroom"]
        h.music.snapshot = track()
        await h.controller.refresh()
        XCTAssertNil(h.controller.airPlayOutput)
        XCTAssertEqual(h.music.airPlayFetchCount, 0)
    }
}

extension PresenceControllerTests {
    private func eventually(
        file: StaticString = #filePath, line: UInt = #line,
        _ condition: () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await condition()) {
            if ContinuousClock.now >= deadline {
                return XCTFail("Condition was not satisfied before timeout", file: file, line: line)
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testPrivateStartTracksLocallyWithoutMatchingOrPublishing() async {
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
        let h = makeHarness(options: options)
        h.controller.sharingEnabled = false
        var callbacks = 0
        h.controller.onArtworkResolved = { _, _ in callbacks += 1 }
        h.music.snapshot = track()
        await h.controller.refresh()
        await h.controller.refresh()
        let matches = await h.catalog.matchCount
        let connects = await h.discord.connectCount
        XCTAssertEqual(matches, 0)
        XCTAssertEqual(connects, 0)
        XCTAssertEqual(h.uploader.uploadCount, 0)
        XCTAssertFalse(h.controller.isPresenceActive)
        XCTAssertTrue(h.controller.isPlaying)
        XCTAssertEqual(h.controller.nowPlaying?.title, "Ticking Away")
        XCTAssertNil(h.controller.artworkURL)
        XCTAssertEqual(callbacks, 1)
    }

    func testSharingSwitchClearsAndResumesTheCurrentSong() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        h.controller.sharingEnabled = false
        XCTAssertFalse(h.controller.isPresenceActive)
        await eventually { await h.discord.activities.count == 2 }
        h.music.snapshot = self.track(title: "Private", trackID: "2")
        await h.controller.refresh()
        XCTAssertNil(h.controller.trackLink)
        XCTAssertEqual(h.controller.nowPlaying?.title, "Private")
        h.controller.sharingEnabled = true
        await eventually { await h.discord.sentActivities.count == 2 }
        let activities = await h.discord.activities
        XCTAssertEqual(activities.map { $0?.details }, ["Ticking Away", nil, "Private"])
    }

    func testDisablingSharingDuringMatchPreventsLateUploadAndPublication() async {
        var options = PresenceOptions()
        options.uploadLocalArtwork = true
        let h = makeHarness(options: options)
        await h.catalog.setResult(nil)
        await h.catalog.holdNextMatch()
        h.music.snapshot = track()
        h.music.artworkData = Data([1, 2, 3])
        let refresh = Task { await h.controller.refresh() }
        await eventually { await h.catalog.isWaiting }
        h.controller.sharingEnabled = false
        await h.catalog.releaseMatch()
        await refresh.value
        await h.controller.refresh()
        let count = await h.discord.connectCount
        XCTAssertEqual(count, 0)
        XCTAssertEqual(h.uploader.uploadCount, 0)
        XCTAssertNil(h.controller.artworkURL)
    }

    func testPrivateModeSerializesClearAfterInFlightDiscordWrite() async {
        let h = makeHarness()
        await h.discord.holdNextWrite()
        h.music.snapshot = track()
        let refresh = Task { await h.controller.refresh() }
        await eventually { await h.discord.isWaiting }
        h.controller.sharingEnabled = false
        h.controller.sharingEnabled = true
        h.music.snapshot = track(title: "Again", trackID: "3")
        await h.discord.releaseWrite()
        await refresh.value
        await eventually { await h.discord.activities.count == 3 }
        let updates = await h.discord.activities.map { $0?.details }
        XCTAssertEqual(updates, ["Ticking Away", nil, "Again"])
        await eventually { h.controller.isPresenceActive }
    }

    func testNoRemoteArtworkForHiddenPauseOrAbsentDiscord() async {
        let h = makeHarness()
        h.music.snapshot = track(state: .paused)
        await h.controller.refresh()
        h.running.discord = false
        h.music.snapshot = track()
        await h.controller.refresh()
        let matches = await h.catalog.matchCount
        XCTAssertEqual(matches, 0)
        XCTAssertEqual(h.controller.connection, .waitingForDiscord)
    }

    func testNormalSamplesKeepClockAndDoNotRepeatUICallback() async {
        let h = makeHarness()
        let initial = track()
        var callbacks = 0
        h.controller.onArtworkResolved = { _, _ in callbacks += 1 }
        h.music.snapshot = initial
        await h.controller.refresh()
        for index in 1...30 {
            var next = initial
            let step = Double(index) / 10
            next.position += step
            next.sampledAt = initial.sampledAt.addingTimeInterval(step)
            h.music.snapshot = next
            await h.controller.refresh()
        }
        XCTAssertEqual(h.controller.nowPlaying?.sampledAt, initial.sampledAt)
        XCTAssertEqual(callbacks, 1)
        XCTAssertEqual(h.music.airPlayFetchCount, 0, "Hidden controls with no device mention must never enumerate AirPlay")
        let posts = await h.discord.sentActivities.count
        XCTAssertEqual(posts, 1)
        h.music.snapshot = track(position: 70)
        await h.controller.refresh()
        XCTAssertEqual(h.controller.nowPlaying?.position, 70)
        XCTAssertEqual(callbacks, 1)
        h.music.snapshot = nil
        await h.controller.refresh()
        XCTAssertFalse(h.controller.isPlaying)
        h.music.snapshot = initial
        await h.controller.refresh()
        XCTAssertEqual(callbacks, 2)
    }
}

extension PresenceControllerTests {
    func testRegionChangeInvalidatesExistingTrackAndRefreshesInNewRegion() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        let newURL = "https://example.com/jp.jpg"
        await h.catalog.setResult(ResolvedArtwork(imageURL: newURL))
        h.controller.options.catalogRegion = .southKorea
        h.controller.options.catalogRegion = .japan
        await eventually { h.controller.artworkURL == newURL }
        let stores = await h.catalog.storefronts
        XCTAssertEqual(stores, ["JP", "US"])
        let matches = await h.catalog.matchCount
        XCTAssertEqual(matches, 2)
    }

    func testArtworkCacheHasCapacityLimit() async {
        let h = makeHarness()
        for index in 0...PresenceArtwork.capacity {
            h.music.snapshot = track(trackID: String(index))
            await h.controller.refresh()
        }
        h.music.snapshot = track(trackID: "0")
        await h.controller.refresh()
        let lookups = await h.catalog.matchCount
        XCTAssertEqual(lookups, PresenceArtwork.capacity + 2)
    }

    func testLateCoverSchedulesOneUpdateAndReusesCachedResult() async {
        let h = makeHarness()
        let resolver = PresenceArtwork(
            catalog: h.catalog, music: h.music, uploader: h.uploader, imgbbUploader: nil,
            animated: AnimatedArtworkResolver(), wait: .milliseconds(30)
        )
        await h.catalog.holdNextMatch()
        var updates = 0
        let initial = await resolver.resolve(track(), options: PresenceOptions()) { updates += 1 }
        XCTAssertNil(initial)
        await eventually { await h.catalog.isWaiting }
        let second = await resolver.resolve(track(), options: PresenceOptions()) { updates += 1 }
        XCTAssertNil(second)
        await h.catalog.releaseMatch()
        await eventually { updates == 1 }
        XCTAssertEqual(resolver.cachedArtwork(for: track().trackKey), catalogArtwork)
        let count = await h.catalog.matchCount
        XCTAssertEqual(count, 1)
    }

    func testPollPolicyRespectsForegroundPreferenceAndSlowsBackground() {
        var options = PresenceOptions()
        options.pollInterval = 0.5
        XCTAssertEqual(PresenceController.pollDelay(options: options, visible: true, state: .playing), 0.5)
        XCTAssertEqual(PresenceController.pollDelay(options: options, visible: false, state: .playing), 3)
        XCTAssertEqual(PresenceController.pollDelay(options: options, visible: false, state: nil), 5)
        options.pollInterval = 5
        XCTAssertEqual(PresenceController.pollDelay(options: options, visible: false, state: .playing), 5)
        options.sourceAppleMusic = false
        options.sourceSpotify = false
        options.sourceTidal = false
        options.sourceYouTubeMusic = false
        options.sourceOtherApps = false
        XCTAssertEqual(PresenceController.pollDelay(options: options, visible: true, state: nil), 30)
    }

    func testOtherPlayerNeverQueriesAirPlay() async {
        let h = makeHarness()
        var sample = track()
        sample.source = .spotify
        h.music.snapshot = sample
        await h.controller.refresh()
        XCTAssertEqual(h.music.airPlayFetchCount, 0)
        XCTAssertTrue(h.controller.airPlayDevices.isEmpty)
        XCTAssertNil(h.controller.airPlayOutput)
    }
}

extension PresenceControllerTests {
    func testTogglingProgressUpdatesDiscordWithoutWaitingForHeartbeat() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        h.controller.options.showProgress = false
        await h.controller.refresh()
        h.controller.options.showProgress = true
        await h.controller.refresh()
        let progress = await h.discord.sentActivities.map { $0.timestamps != nil }
        XCTAssertEqual(progress, [true, false, true])
    }

    func testPresentationChangesBeforeStartupDoNotStartPlaybackOrSharing() async {
        let h = makeHarness()
        h.music.snapshot = track()
        h.controller.options.sourceAppleMusic = false
        h.controller.options.showProgress = false
        h.controller.sharingEnabled = false
        h.controller.sharingEnabled = true
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertNil(h.controller.nowPlaying)
        let count = await h.discord.connectCount
        XCTAssertEqual(count, 0)
    }
}

extension PresenceControllerTests {
    func testOpeningThePanelQueriesAirPlayOnceAcrossRapidRefreshes() async {
        let h = makeHarness()
        h.music.snapshot = track()
        h.music.airPlayDevices = ["Office"]
        await h.controller.refresh()
        XCTAssertEqual(h.music.airPlayFetchCount, 0)
        h.controller.setPanelVisible(true)
        await eventually { h.controller.airPlayOutput == "Office" }
        for _ in 0..<30 { await h.controller.refresh() }
        XCTAssertEqual(h.music.airPlayFetchCount, 1)
        h.controller.options.sourceAppleMusic = false
        XCTAssertNil(h.controller.airPlayOutput)
        XCTAssertTrue(h.controller.airPlayDevices.isEmpty)
    }
}

// MARK: - Panel opening and out-of-order completion

/// Capture each value before blocking so a held request can deliver an old track after a newer
/// one. Neither real player permissions nor arbitrary timer delays are needed for these races.
private actor PanelPlayer: MusicControlling {
    enum Stage { case metadata, controls, airPlay }
    private var next: Set<Stage> = []
    private var held: [Stage: CheckedContinuation<Void, Never>] = [:]
    private var item: NowPlaying?
    private var controls = true
    private(set) var reads = 0

    func show(_ sample: NowPlaying?, controllable: Bool = true) {
        item = sample
        controls = controllable
    }

    func hold(_ stage: Stage) { next.insert(stage) }
    func waiting(_ stage: Stage) -> Bool { held[stage] != nil }
    func release(_ stage: Stage) { held.removeValue(forKey: stage)?.resume() }

    private func blockIfRequested(_ stage: Stage) async {
        if next.remove(stage) != nil {
            await withCheckedContinuation { held[stage] = $0 }
        }
    }

    func fetchNowPlaying() async -> NowPlaying? {
        reads += 1
        let captured = item
        await blockIfRequested(.metadata)
        return captured
    }

    func activeSourceSupportsControl() async -> Bool {
        let captured = controls
        await blockIfRequested(.controls)
        return captured
    }

    func fetchAirPlayDevices() async -> [MusicBridge.AirPlayDevice] {
        await blockIfRequested(.airPlay)
        return []
    }

    func fetchArtworkData() async -> Data? { nil }
    func send(_ command: PlaybackCommand) async {}
}

extension PresenceControllerTests {
    private func panelController(_ player: PanelPlayer, discord: FakeDiscord = FakeDiscord()) -> PresenceController {
        PresenceController(
            music: player, catalog: FakeCatalog(result: catalogArtwork), uploader: FakeUploader(),
            discordClient: discord, musicRunning: { true }, discordRunning: { true }
        )
    }

    func testPanelWaitsForFreshMetadataAndControlsButNotAirPlay() async {
        let player = PanelPlayer()
        let controller = panelController(player)
        await player.show(track(title: "Before", trackID: "1"))
        await controller.refresh()
        var titles: [String?] = []
        controller.onPanelSnapshotReady = { [weak controller] in
            XCTAssertEqual(controller?.isPanelSnapshotReady, true)
            XCTAssertEqual(controller?.isPlaying, true)
            XCTAssertEqual(controller?.canControlPlayback, false)
            titles.append(controller?.nowPlaying?.title)
        }
        await player.show(track(title: "After", trackID: "2"), controllable: false)
        await player.hold(.controls)
        await player.hold(.airPlay)
        controller.setPanelVisible(true)
        XCTAssertFalse(controller.isPanelSnapshotReady)
        await eventually { await player.waiting(.controls) }
        XCTAssertFalse(controller.isPanelSnapshotReady)
        XCTAssertTrue(titles.isEmpty)
        await player.release(.controls)
        await eventually { await player.waiting(.airPlay) }
        XCTAssertTrue(controller.isPanelSnapshotReady)
        XCTAssertEqual(titles, ["After"])
        controller.setPanelVisible(true)
        let reads = await player.reads
        XCTAssertEqual(reads, 2)
        await player.release(.airPlay)
        controller.setPanelVisible(false)
        XCTAssertFalse(controller.isPanelSnapshotReady)
    }

    func testCatalogCoverReachesPlayerWhileAirPlayIsStillWaiting() async {
        let player = PanelPlayer()
        let controller = panelController(player)
        defer { controller.stop() }
        await player.show(track())
        await player.hold(.airPlay)
        var received: String?
        controller.onArtworkResolved = { _, url in received = url }
        controller.setPanelVisible(true)
        let refresh = Task { await controller.refresh() }
        await eventually { await player.waiting(.airPlay) }
        await eventually { received == self.catalogArtwork.imageURL }
        XCTAssertEqual(controller.artworkURL, catalogArtwork.imageURL)
        await player.release(.airPlay)
        await refresh.value
    }

    func testPanelOldBackgroundReadCannotUnlockNewPresentation() async {
        let player = PanelPlayer()
        let controller = panelController(player)
        await player.show(track(title: "Stale", trackID: "1"))
        await player.hold(.metadata)
        let background = Task { await controller.refresh() }
        await eventually { await player.waiting(.metadata) }

        await player.show(track(title: "Fresh", trackID: "2"))
        await player.hold(.controls)
        controller.setPanelVisible(true)
        await eventually { await player.waiting(.controls) }
        await player.release(.metadata)
        await background.value
        XCTAssertFalse(controller.isPanelSnapshotReady)
        XCTAssertNil(controller.nowPlaying)
        await player.release(.controls)
        await eventually { controller.isPanelSnapshotReady }
        XCTAssertEqual(controller.nowPlaying?.title, "Fresh")
    }

    func testPanelReopenRejectsAnEarlierVisibilitySessionAndItsLateResult() async {
        let player = PanelPlayer()
        let discord = FakeDiscord()
        let controller = panelController(player, discord: discord)
        await player.show(track(title: "First", trackID: "1"))
        await controller.refresh()
        controller.setPanelVisible(true)
        await eventually { controller.isPanelSnapshotReady }

        await player.show(track(title: "Stale", trackID: "2"), controllable: false)
        await player.hold(.controls)
        let oldRead = Task { await controller.refresh() }
        await eventually { await player.waiting(.controls) }
        controller.setPanelVisible(false)
        XCTAssertFalse(controller.isPanelSnapshotReady)
        await player.show(track(title: "Last", trackID: "3"))
        controller.setPanelVisible(true)
        XCTAssertFalse(controller.isPanelSnapshotReady)
        await eventually { controller.isPanelSnapshotReady }
        await player.release(.controls)
        await oldRead.value
        XCTAssertEqual(controller.nowPlaying?.title, "Last")
        XCTAssertTrue(controller.canControlPlayback)
        await eventually { await discord.sentActivities.count == 2 }
        let names = await discord.activities.map { $0?.details }
        XCTAssertEqual(names, ["First", "Last"])
        controller.stop()
        XCTAssertFalse(controller.isPanelSnapshotReady)
    }

    func testPanelUnchangedTrackAndIdleEachUnlockExactlyOnce() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.controller.refresh()
        var callbacks: [String?] = []
        h.controller.onPanelSnapshotReady = { [weak controller = h.controller] in
            callbacks.append(controller?.nowPlaying?.title)
        }
        for _ in 0..<2 {
            h.controller.setPanelVisible(true)
            XCTAssertFalse(h.controller.isPanelSnapshotReady)
            await eventually { h.controller.isPanelSnapshotReady }
            await h.controller.refresh()
            h.controller.setPanelVisible(false)
        }
        XCTAssertEqual(callbacks, ["Ticking Away", "Ticking Away"])
        let activities = await h.discord.activities
        let matches = await h.catalog.matchCount
        XCTAssertEqual(activities.count, 1)
        XCTAssertEqual(matches, 1)
        h.music.snapshot = nil
        h.controller.setPanelVisible(true)
        XCTAssertFalse(h.controller.isPanelSnapshotReady)
        await eventually { h.controller.isPanelSnapshotReady }
        XCTAssertNil(h.controller.nowPlaying)
        XCTAssertEqual(callbacks, ["Ticking Away", "Ticking Away", nil])
        await eventually { await h.discord.activities.count == 2 }
        h.controller.setPanelVisible(false)
        h.controller.setPanelVisible(true)
        await eventually { h.controller.isPanelSnapshotReady }
        XCTAssertEqual(callbacks, ["Ticking Away", "Ticking Away", nil, nil])
    }
}

extension PresenceControllerTests {
    func testPanelKeepsInFlightCoverForUnchangedSongWithoutWaitingForIt() async {
        let h = makeHarness()
        h.music.snapshot = track()
        await h.catalog.holdNextMatch()
        let background = Task { await h.controller.refresh() }
        await eventually { await h.catalog.isWaiting }

        var covers: [String] = []
        h.controller.onArtworkResolved = { sample, _ in covers.append(sample.title) }
        h.controller.setPanelVisible(true)
        await eventually { h.controller.isPanelSnapshotReady }
        XCTAssertEqual(h.controller.nowPlaying?.title, "Ticking Away")
        XCTAssertTrue(covers.isEmpty)
        await h.catalog.releaseMatch()
        await background.value
        await eventually { h.controller.isPresenceActive }
        let matches = await h.catalog.matchCount
        XCTAssertEqual(matches, 1)
        XCTAssertEqual(covers, ["Ticking Away"])
        XCTAssertEqual(h.controller.artworkURL, catalogArtwork.imageURL)
    }

    func testPanelRetiresOldArtworkLookupAfterConfirmingAnotherSong() async {
        let h = makeHarness()
        h.music.snapshot = track(title: "Before", trackID: "1")
        await h.catalog.holdNextMatch()
        let background = Task { await h.controller.refresh() }
        await eventually { await h.catalog.isWaiting }

        var covers: [String] = []
        h.controller.onArtworkResolved = { sample, _ in covers.append(sample.title) }
        h.music.snapshot = track(title: "After", trackID: "2")
        h.controller.setPanelVisible(true)
        await eventually { h.controller.isPanelSnapshotReady }
        XCTAssertEqual(h.controller.nowPlaying?.title, "After")
        await eventually { h.controller.isPresenceActive }
        await h.catalog.releaseMatch()
        await background.value
        XCTAssertEqual(covers, ["After"])
        let names = await h.discord.activities.map { $0?.details }
        XCTAssertEqual(names, ["After"])
    }

    func testPanelOpensDuringDiscordWriteAndQueuesLatestActivityInOrder() async {
        let h = makeHarness()
        h.music.snapshot = track(title: "Before", trackID: "1")
        await h.discord.holdNextWrite()
        let background = Task { await h.controller.refresh() }
        await eventually { await h.discord.isWaiting }
        h.music.snapshot = track(title: "After", trackID: "2")
        h.controller.setPanelVisible(true)
        await eventually { h.controller.isPanelSnapshotReady }
        XCTAssertEqual(h.controller.nowPlaying?.title, "After")
        let beforeRelease = await h.discord.activities.count
        XCTAssertEqual(beforeRelease, 0)
        await h.discord.releaseWrite()
        await background.value
        let names = await h.discord.activities.map { $0?.details }
        let connects = await h.discord.connectCount
        XCTAssertEqual(names, ["Before", "After"])
        XCTAssertEqual(connects, 1)
    }

    func testRefreshDuringOpeningDropsSupersededSampleAndCoalescesEvents() async {
        let player = PanelPlayer()
        let controller = panelController(player)
        await controller.refresh()
        var titles: [String?] = []
        controller.onPanelSnapshotReady = { [weak controller] in titles.append(controller?.nowPlaying?.title) }
        await player.show(track(title: "Stale", trackID: "1"))
        await player.hold(.metadata)
        controller.setPanelVisible(true)
        await eventually { await player.waiting(.metadata) }
        await player.show(track(title: "Latest", trackID: "2"))
        for _ in 0..<8 { await controller.refresh() }
        await player.release(.metadata)
        await eventually { controller.isPanelSnapshotReady }
        XCTAssertEqual(titles, ["Latest"])
        let reads = await player.reads
        XCTAssertEqual(reads, 3)
    }

    func testCloseAndStopDoNotPublishLateOpeningSnapshot() async {
        let player = PanelPlayer()
        let controller = panelController(player)
        await controller.refresh()
        controller.onPanelSnapshotReady = { XCTFail("No visible presentation") }
        await player.show(track())
        await player.hold(.metadata)
        controller.setPanelVisible(true)
        await eventually { await player.waiting(.metadata) }
        controller.setPanelVisible(false)
        await player.release(.metadata)
        await eventually { controller.isPlaying }
        XCTAssertFalse(controller.isPanelSnapshotReady)

        // Retain the opening task so the final assertions run after its late result.
        controller.stop()
        await player.hold(.metadata)
        controller.setPanelVisible(true)
        let opening = Task { await controller.refresh() }
        await eventually { await player.waiting(.metadata) }
        controller.stop()
        await player.release(.metadata)
        await opening.value
        XCTAssertFalse(controller.isPanelSnapshotReady)
        XCTAssertNil(controller.nowPlaying)
    }
}
