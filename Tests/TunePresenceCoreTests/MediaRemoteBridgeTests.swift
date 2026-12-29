import XCTest
@testable import TunePresenceCore

final class MediaRemoteBridgeTests: XCTestCase {
    private func info(
        title: String? = "Flowers",
        artist: String? = "Miley Cyrus",
        album: String? = "Endless Summer Vacation",
        duration: Double? = 200,
        elapsed: Double? = 30,
        rate: Double? = 1,
        timestamp: Date? = Date(timeIntervalSince1970: 1000),
        artwork: String? = "https://is1-ssl.mzstatic.com/image/thumb/abc.jpg/600x600bb.jpg",
        unique: Any? = "TRACK-42"
    ) -> [String: Any] {
        var dict: [String: Any] = [:]
        if let title { dict[MediaRemoteBridge.keyTitle] = title }
        if let artist { dict[MediaRemoteBridge.keyArtist] = artist }
        if let album { dict[MediaRemoteBridge.keyAlbum] = album }
        if let duration { dict[MediaRemoteBridge.keyDuration] = NSNumber(value: duration) }
        if let elapsed { dict[MediaRemoteBridge.keyElapsed] = NSNumber(value: elapsed) }
        if let rate { dict[MediaRemoteBridge.keyRate] = NSNumber(value: rate) }
        if let timestamp { dict[MediaRemoteBridge.keyTimestamp] = timestamp }
        if let artwork { dict[MediaRemoteBridge.keyArtworkIdentifier] = artwork }
        if let unique { dict[MediaRemoteBridge.keyUniqueIdentifier] = unique }
        return dict
    }

    func testParsePlayingInfoAdvancesElapsedTime() {
        let now = Date(timeIntervalSince1970: 1005)
        let np = MediaRemoteBridge.parse(info: info(), pid: nil, now: now)
        XCTAssertEqual(np?.title, "Flowers")
        XCTAssertEqual(np?.artist, "Miley Cyrus")
        XCTAssertEqual(np?.album, "Endless Summer Vacation")
        XCTAssertEqual(np?.duration, 200)
        XCTAssertEqual(np?.position ?? 0, 35, accuracy: 0.001, "elapsed + (now - timestamp) * rate")
        XCTAssertEqual(np?.state, .playing)
        XCTAssertEqual(np?.trackID, "TRACK-42")
        XCTAssertEqual(np?.artworkURL, "https://is1-ssl.mzstatic.com/image/thumb/abc.jpg/600x600bb.jpg")
        XCTAssertEqual(np?.source, .system)
    }

    func testParsePausedInfoDoesNotAdvance() {
        let now = Date(timeIntervalSince1970: 1100)
        let np = MediaRemoteBridge.parse(info: info(elapsed: 70, rate: 0), pid: nil, now: now)
        XCTAssertEqual(np?.state, .paused)
        XCTAssertEqual(np?.position ?? 0, 70, accuracy: 0.001)
    }

    func testParseClampsPositionToDuration() {
        let now = Date(timeIntervalSince1970: 5000)
        let np = MediaRemoteBridge.parse(info: info(duration: 200, elapsed: 30, timestamp: Date(timeIntervalSince1970: 1000)), pid: nil, now: now)
        XCTAssertEqual(np?.position ?? 0, 200, accuracy: 0.001)
    }

    func testParseRejectsMissingOrBlankTitle() {
        XCTAssertNil(MediaRemoteBridge.parse(info: info(title: nil), pid: nil, now: Date()))
        XCTAssertNil(MediaRemoteBridge.parse(info: info(title: "   "), pid: nil, now: Date()))
    }

    func testParseRejectsInsecureArtworkAndHandlesMissingFields() {
        let np = MediaRemoteBridge.parse(
            info: ["kMRMediaRemoteNowPlayingInfoTitle": "Only Title", "kMRMediaRemoteNowPlayingInfoArtworkIdentifier": "http://insecure.example.com/a.jpg"],
            pid: nil,
            now: Date()
        )
        XCTAssertEqual(np?.title, "Only Title")
        XCTAssertEqual(np?.artist, "")
        XCTAssertEqual(np?.duration, 0)
        XCTAssertNil(np?.artworkURL)
        XCTAssertEqual(np?.trackID, "Only Title||")
        XCTAssertEqual(np?.state, .paused, "Playback rate missing means not playing")
    }

    func testSourceKindMapping() {
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "com.apple.Music", appName: nil), .appleMusic)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "com.spotify.client", appName: nil), .spotify)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "com.tidal.desktop", appName: nil), .tidal)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: nil, appName: "TIDAL"), .tidal)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "com.google.Chrome", appName: nil), .browser)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "com.brave.Browser", appName: nil), .browser)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "company.thebrowser.Browser", appName: nil), .browser)
        XCTAssertEqual(MediaSourceKind.from(bundleIdentifier: "com.example.player", appName: "Deezer"), .system)
    }

    func testLocalCoverBoundToLatestTrackEvenWithoutNetwork() async throws {
        let bridge = MediaRemoteBridge()
        var first = info(title: "First", artwork: nil)
        first[MediaRemoteBridge.keyArtworkData] = Data([1, 2, 3])
        let track = try XCTUnwrap(bridge.process(info: first, pid: nil, now: Date()))
        let local = await bridge.fetchLocalArtworkData(for: track.trackKey)
        XCTAssertEqual(local, Data([1, 2, 3]))

        var second = info(title: "Second", artwork: nil)
        second[MediaRemoteBridge.keyUniqueIdentifier] = "other"
        second[MediaRemoteBridge.keyArtworkData] = Data([4, 5])
        let changed = try XCTUnwrap(bridge.process(info: second, pid: nil, now: Date()))
        let wrong = await bridge.fetchArtworkData(for: track.trackKey)
        let correct = await bridge.fetchLocalArtworkData(for: changed.trackKey)
        XCTAssertNil(wrong)
        XCTAssertEqual(correct, Data([4, 5]))

        _ = bridge.process(info: [:], pid: nil, now: Date())
        let stopped = await bridge.fetchLocalArtworkData(for: changed.trackKey)
        XCTAssertNil(stopped)
    }

    func testLiveSystemQueryDoesNotHang() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_MUSIC_TESTS"] == "1",
                          "Set TUNEPRESENCE_LIVE_MUSIC_TESTS=1 for read-only player integration tests")
        let bridge = MediaRemoteBridge()
        try XCTSkipUnless(bridge.isAvailable, "MediaRemote is unavailable")
        let start = Date()
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertLessThan(Date().timeIntervalSince(start), 3.0)
        if let snapshot { XCTAssertFalse(snapshot.title.isEmpty) }
    }
}
