import XCTest
@testable import TunePresenceCore

final class SpotifyBridgeTests: XCTestCase {
    private func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, item) in items.enumerated() {
            list.insert(item, at: index + 1)
        }
        return list
    }

    private func string(_ value: String) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: value) }
    private func double(_ value: Double) -> NSAppleEventDescriptor { NSAppleEventDescriptor(double: value) }

    private func playingDescriptor(
        title: String = "Hype Boy",
        artist: String = "NewJeans",
        album: String = "NewJeans 1st EP",
        duration: Double = 179_000,
        position: Double = 42.5,
        trackURL: String = "https://open.spotify.com/track/4mNRl2h6k1H3kQ1yQ0qL5Y",
        artworkURL: String = "https://i.scdn.co/image/ab67616d0000b273abc"
    ) -> NSAppleEventDescriptor {
        list([
            string("playing"), string(title), string(artist), string(album),
            double(duration), double(position), string(trackURL), string(artworkURL),
        ])
    }

    func testParsePlayingTrack() {
        let sampled = Date(timeIntervalSince1970: 5000)
        let np = SpotifyBridge.parseNowPlaying(from: playingDescriptor(), sampledAt: sampled)
        XCTAssertEqual(np?.title, "Hype Boy")
        XCTAssertEqual(np?.artist, "NewJeans")
        XCTAssertEqual(np?.album, "NewJeans 1st EP")
        XCTAssertEqual(np?.duration ?? 0, 179, accuracy: 0.001, "Spotify reports milliseconds; convert to seconds")
        XCTAssertEqual(np?.position ?? 0, 42.5, accuracy: 0.001)
        XCTAssertEqual(np?.state, .playing)
        XCTAssertEqual(np?.source, .spotify)
        XCTAssertEqual(np?.sourceName, "Spotify")
        XCTAssertEqual(np?.trackID, "4mNRl2h6k1H3kQ1yQ0qL5Y")
        XCTAssertEqual(np?.sourceURL, "https://open.spotify.com/track/4mNRl2h6k1H3kQ1yQ0qL5Y")
        XCTAssertEqual(np?.artworkURL, "https://i.scdn.co/image/ab67616d0000b273abc")
        XCTAssertEqual(np?.sampledAt, sampled)
        XCTAssertTrue(np?.isControllable ?? false)
    }

    func testParsePausedAndClampsPosition() {
        let paused = list([
            string("paused"), string("Song"), string("Artist"), string("Album"),
            double(200_000), double(250), string(""), string(""),
        ])
        let np = SpotifyBridge.parseNowPlaying(from: paused, sampledAt: Date())
        XCTAssertEqual(np?.state, .paused)
        XCTAssertEqual(np?.position, 200, "Position must be clamped to the duration")
        XCTAssertNil(np?.sourceURL)
        XCTAssertNil(np?.artworkURL)
        XCTAssertEqual(np?.trackID, "Song|Artist|Album")
    }

    func testParseRejectsStoppedOrEmptyTitle() {
        XCTAssertNil(SpotifyBridge.parseNowPlaying(from: list([string("stopped")]), sampledAt: Date()))
        let empty = list([
            string("playing"), string("   "), string("Artist"), string("Album"),
            double(1000), double(0), string(""), string(""),
        ])
        XCTAssertNil(SpotifyBridge.parseNowPlaying(from: empty, sampledAt: Date()))
        XCTAssertNil(SpotifyBridge.parseNowPlaying(from: list([string("playing")]), sampledAt: Date()))
    }

    func testDurationIsAlwaysMilliseconds() {
        // Spotify's AppleScript dictionary always reports milliseconds, even for very short tracks.
        let short = list([
            string("playing"), string("Intro"), string("Artist"), string("Album"),
            double(2500), double(1), string(""), string(""),
        ])
        XCTAssertEqual(SpotifyBridge.parseNowPlaying(from: short, sampledAt: Date())?.duration ?? 0, 2.5, accuracy: 0.001)
        let tiny = list([
            string("playing"), string("Blip"), string("Artist"), string("Album"),
            double(2.5), double(0), string(""), string(""),
        ])
        XCTAssertEqual(SpotifyBridge.parseNowPlaying(from: tiny, sampledAt: Date())?.duration ?? 0, 0.0025, accuracy: 0.0001)
        // Absurd durations are clamped to one day.
        let huge = list([
            string("playing"), string("Long"), string("Artist"), string("Album"),
            double(1e308), double(0), string(""), string(""),
        ])
        XCTAssertEqual(SpotifyBridge.parseNowPlaying(from: huge, sampledAt: Date())?.duration ?? 0, 86_400, accuracy: 0.001)
    }

    func testNonHTTPSLinksAreDropped() {
        let np = SpotifyBridge.parseNowPlaying(
            from: playingDescriptor(trackURL: "http://open.spotify.com/track/x", artworkURL: "javascript:alert(1)"),
            sampledAt: Date()
        )
        XCTAssertNil(np?.sourceURL)
        XCTAssertNil(np?.artworkURL)
    }

    func testSeekScriptFormattingAndClamping() {
        XCTAssertTrue(SpotifyBridge.seekScript(seconds: 42.5).contains("set player position to 42.500"))
        XCTAssertTrue(SpotifyBridge.seekScript(seconds: -5).contains("set player position to 0.000"))
        XCTAssertTrue(SpotifyBridge.seekScript(seconds: .nan).contains("set player position to 0.000"))
        XCTAssertTrue(SpotifyBridge.seekScript(seconds: .infinity).contains("set player position to 0.000"))
        XCTAssertTrue(SpotifyBridge.seekScript(seconds: 3600.125).contains("set player position to 3600.125"))
    }

    func testScriptsUseExpectedCommands() {
        XCTAssertTrue(SpotifyBridge.metadataScript.contains("tell application \"Spotify\""))
        XCTAssertTrue(SpotifyBridge.metadataScript.contains("current track"))
        XCTAssertTrue(SpotifyBridge.playPauseScript.contains("playpause"))
        XCTAssertTrue(SpotifyBridge.nextTrackScript.contains("next track"))
        XCTAssertTrue(SpotifyBridge.previousTrackScript.contains("previous track"))
        XCTAssertTrue(SpotifyBridge.metadataScript.contains("with timeout of 4 seconds"))
        XCTAssertTrue(SpotifyBridge.artworkURLScript.contains("artwork url of current track"))
    }

    func testFetchNowPlayingReturnsNilWhenSpotifyIsNotRunning() async throws {
        guard !SpotifyBridge.isRunning else { throw XCTSkip("Spotify is running on this machine") }
        let bridge = SpotifyBridge()
        let snapshot = await bridge.fetchNowPlaying()
        XCTAssertNil(snapshot)
        let artwork = await bridge.fetchArtworkData()
        XCTAssertNil(artwork)
    }
}

extension SpotifyBridgeTests {
    func testNativeURIProvidesAnExactButtonWithoutSharingParameters() throws {
        let id = "4mNRl2h6k1H3kQ1yQ0qL5Y"
        let uri = "spotify:track:\(id)"
        let expected = "https://open.spotify.com/track/\(id)"
        let item = try XCTUnwrap(SpotifyBridge.parseNowPlaying(from: playingDescriptor(trackURL: uri), sampledAt: Date()))
        XCTAssertEqual(item.sourceURL, expected)
        XCTAssertEqual(item.trackID, id)
        let button = ActivityBuilder.buttons(for: item, artwork: nil, style: .spotify)?.first
        XCTAssertEqual(button?.label, "Listen on Spotify")
        XCTAssertEqual(button?.url, expected)
        XCTAssertEqual(SpotifyLink.canonicalURL("https://open.spotify.com/intl-ko/track/\(id)?si=example"), expected)
        XCTAssertEqual(SpotifyLink.canonicalURL("spotify:episode:\(id)"), "https://open.spotify.com/episode/\(id)")
        XCTAssertNil(SpotifyLink.canonicalURL("https://open.spotify.com/playlist/\(id)"))
        XCTAssertNil(SpotifyLink.canonicalURL("https://open.spotify.com/track/short"))
    }

    func testPositionOnlySampleUpdatesSameTrackAndRequestsMetadataOnChange() throws {
        let id = "4mNRl2h6k1H3kQ1yQ0qL5Y"
        let sample = try XCTUnwrap(SpotifyBridge.parseNowPlaying(from: playingDescriptor(), sampledAt: Date()))
        let identity = try XCTUnwrap(sample.sourceURL)
        let now = sample.sampledAt.addingTimeInterval(4)
        let descriptor = list([string("playing"), string("spotify:track:\(id)"), double(161)])
        guard case .updated(let result) = DesktopSample.parse(descriptor, previous: sample, identity: identity, now: now)
        else { return XCTFail("Expected position update") }
        XCTAssertEqual(result.position, 161)
        XCTAssertEqual(result.sampledAt, now)
        XCTAssertEqual(result.trackKey, sample.trackKey)
        let changed = list([string("playing"), string("different"), double(3)])
        XCTAssertEqual(DesktopSample.parse(changed, previous: sample, identity: identity, now: now), .needsMetadata)
        let paused = list([string("paused")])
        XCTAssertEqual(DesktopSample.parse(paused, previous: sample, identity: identity, now: now), .needsMetadata)
    }
}
