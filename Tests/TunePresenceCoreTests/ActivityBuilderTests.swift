import XCTest
@testable import TunePresenceCore

final class ActivityBuilderTests: XCTestCase {
    private let sampled = Date(timeIntervalSince1970: 100_000)

    private func makeTrack(
        title: String = "Ticking Away",
        artist: String = "VALORANT Music, Grabbitz & bbno$",
        album: String = "Ticking Away - Single",
        duration: TimeInterval = 205,
        position: TimeInterval = 15,
        state: PlaybackState = .playing
    ) -> NowPlaying {
        NowPlaying(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            state: state,
            trackID: "TRACK-1",
            sampledAt: sampled
        )
    }

    private let artwork = ResolvedArtwork(
        imageURL: "https://is1-ssl.mzstatic.com/image/thumb/abc/600x600bb.jpg",
        trackViewURL: "https://music.apple.com/us/album/123?i=456",
        artistViewURL: "https://music.apple.com/us/artist/789",
        collectionViewURL: "https://music.apple.com/us/album/123"
    )

    func testPlayingActivityDefaults() {
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: PresenceOptions())
        XCTAssertNotNil(activity)
        XCTAssertEqual(activity?.type, 2, "Listening")
        XCTAssertEqual(activity?.statusDisplayType, 1, "Track title as status name")
        XCTAssertEqual(activity?.details, "Ticking Away")
        XCTAssertEqual(activity?.state, "VALORANT Music, Grabbitz & bbno$ • Ticking Away - Single")
        XCTAssertEqual(activity?.detailsURL, "https://music.apple.com/us/album/123?i=456")
        XCTAssertEqual(activity?.stateURL, "https://music.apple.com/us/artist/789")
        XCTAssertEqual(activity?.assets?.largeImage, artwork.imageURL)
        XCTAssertEqual(activity?.assets?.largeText, "Ticking Away - Single")
        XCTAssertEqual(activity?.assets?.largeURL, "https://music.apple.com/us/album/123")
        XCTAssertEqual(activity?.buttons?.count, 1)
        XCTAssertEqual(activity?.buttons?.first?.label, "Listen on Apple Music")
        XCTAssertEqual(activity?.buttons?.first?.url, "https://music.apple.com/us/album/123?i=456")
    }

    func testTimestampsAreAnchoredToSampleTime() {
        let track = makeTrack(duration: 205, position: 15)
        let activity = ActivityBuilder.activity(for: track, artwork: nil, options: PresenceOptions())
        let start = Int(((sampled.timeIntervalSince1970 - 15) * 1000).rounded())
        XCTAssertEqual(activity?.timestamps?.start, start)
        XCTAssertEqual(activity?.timestamps?.end, start + 205_000)
    }

    func testProgressCanBeDisabled() {
        var options = PresenceOptions()
        options.showProgress = false
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertNil(activity?.timestamps)
    }

    func testPausedIsHiddenByDefault() {
        let track = makeTrack(state: .paused)
        XCTAssertNil(ActivityBuilder.activity(for: track, artwork: artwork, options: PresenceOptions()))
    }

    func testPausedShownWithoutTimestamps() {
        var options = PresenceOptions()
        options.showWhenPaused = true
        let activity = ActivityBuilder.activity(for: makeTrack(state: .paused), artwork: artwork, options: options)
        XCTAssertNotNil(activity)
        XCTAssertNil(activity?.timestamps)
        XCTAssertEqual(activity?.details, "Ticking Away")
    }

    func testStoppedReturnsNil() {
        XCTAssertNil(ActivityBuilder.activity(for: makeTrack(state: .stopped), artwork: artwork, options: PresenceOptions()))
    }

    func testPlayingKindAndStatusDisplayMappings() {
        var options = PresenceOptions()
        options.activityKind = .playing
        options.statusDisplay = .name
        var activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(activity?.type, 0)
        XCTAssertEqual(activity?.statusDisplayType, 0)

        options.statusDisplay = .state
        activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(activity?.statusDisplayType, 2)
    }

    func testSecondLineStyles() {
        var options = PresenceOptions()
        options.secondLine = .artist
        XCTAssertEqual(ActivityBuilder.activity(for: makeTrack(), artwork: nil, options: options)?.state, "VALORANT Music, Grabbitz & bbno$")

        options.secondLine = .album
        XCTAssertEqual(ActivityBuilder.activity(for: makeTrack(), artwork: nil, options: options)?.state, "Ticking Away - Single")

        options.secondLine = .artistAndAlbum
        let noAlbum = ActivityBuilder.activity(for: makeTrack(album: ""), artwork: nil, options: options)
        XCTAssertEqual(noAlbum?.state, "VALORANT Music, Grabbitz & bbno$")
    }

    func testTextFitting() {
        XCTAssertEqual(ActivityBuilder.fit("A"), "A ")
        XCTAssertEqual(ActivityBuilder.fit("  "), "  ")
        let long = String(repeating: "x", count: 200)
        let fitted = ActivityBuilder.fit(long)
        XCTAssertEqual(fitted.count, 128)
        XCTAssertTrue(fitted.hasSuffix("…"))
        XCTAssertEqual(ActivityBuilder.fit("Line\nBreak"), "Line Break")
    }

    func testInvalidURLsAreDropped() {
        let broken = ResolvedArtwork(
            imageURL: "http://insecure.example.com/art.jpg",
            trackViewURL: "not a url",
            artistViewURL: "https://example.com/" + String(repeating: "a", count: 300),
            collectionViewURL: nil
        )
        var options = PresenceOptions()
        options.buttons = .both
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: broken, options: options)
        XCTAssertNil(activity?.detailsURL)
        XCTAssertNil(activity?.stateURL)
        XCTAssertNil(activity?.assets)
        // Apple Music button requires a valid track link; Spotify button is still available.
        XCTAssertEqual(activity?.buttons?.map(\.label), ["Search on Spotify"])
    }

    func testButtonsStyles() {
        var options = PresenceOptions()
        options.buttons = .none
        XCTAssertNil(ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)?.buttons)

        options.buttons = .spotify
        let spotifyOnly = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(spotifyOnly?.buttons?.map(\.label), ["Search on Spotify"])
        XCTAssertTrue(spotifyOnly?.buttons?.first?.url.hasPrefix("https://open.spotify.com/search/") ?? false)

        options.buttons = .both
        let both = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(both?.buttons?.map(\.label), ["Listen on Apple Music", "Search on Spotify"])
    }

    func testSpotifyURLEncodesQuery() {
        let url = ActivityBuilder.spotifySearchURL(title: "A & B", artist: "C+D")
        XCTAssertNotNil(url)
        XCTAssertFalse(url!.contains(" "))
        XCTAssertTrue(url!.hasPrefix("https://open.spotify.com/search/"))
        XCTAssertTrue(url!.contains("%20"))
    }

    func testJSONEncodingUsesSnakeCaseAndOmitsNil() throws {
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: PresenceOptions())!
        let data = try JSONEncoder().encode(activity)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["status_display_type"] as? Int, 1)
        XCTAssertNotNil(json["details_url"])
        XCTAssertNotNil(json["state_url"])
        XCTAssertNil(json["small_image"])
        let assets = try XCTUnwrap(json["assets"] as? [String: Any])
        XCTAssertNotNil(assets["large_image"])
        XCTAssertNotNil(assets["large_text"])
        XCTAssertNil(assets["small_image"])
        let buttons = try XCTUnwrap(json["buttons"] as? [[String: String]])
        XCTAssertEqual(buttons.first?["label"], "Listen on Apple Music")
        let timestamps = try XCTUnwrap(json["timestamps"] as? [String: Int])
        XCTAssertNotNil(timestamps["start"])
        XCTAssertNotNil(timestamps["end"])
    }

    func testArtworkLargeTextFallsBackToTitleWithoutAlbum() {
        let activity = ActivityBuilder.activity(for: makeTrack(album: ""), artwork: artwork, options: PresenceOptions())
        XCTAssertEqual(activity?.assets?.largeText, "Ticking Away")
    }
}
