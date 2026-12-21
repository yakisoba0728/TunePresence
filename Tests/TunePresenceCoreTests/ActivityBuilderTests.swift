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

    func testLargeImageOverrideReplacesArtwork() {
        var options = PresenceOptions()
        options.largeImageOverride = "https://cdn.example.com/cover.png"
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(activity?.assets?.largeImage, "https://cdn.example.com/cover.png")
        XCTAssertEqual(activity?.assets?.largeText, "Ticking Away - Single")

        // A non-URL token is treated as a Discord application asset key.
        options.largeImageOverride = "my_cover_asset"
        let assetKey = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(assetKey?.assets?.largeImage, "my_cover_asset")

        // Invalid override values are ignored and the artwork is used instead.
        options.largeImageOverride = "http://insecure.example.com/x.png"
        let invalid = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(invalid?.assets?.largeImage, artwork.imageURL)

        options.largeImageOverride = "   "
        let blank = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(blank?.assets?.largeImage, artwork.imageURL)
    }

    func testOverrideWorksWithoutCatalogArtwork() {
        var options = PresenceOptions()
        options.largeImageOverride = "my_cover_asset"
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: nil, options: options)
        XCTAssertEqual(activity?.assets?.largeImage, "my_cover_asset")
    }

    func testSmallImageURLIsAdded() {
        var options = PresenceOptions()
        options.smallImageURL = "https://cdn.example.com/badge.png"
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(activity?.assets?.smallImage, "https://cdn.example.com/badge.png")
        XCTAssertEqual(activity?.assets?.largeImage, artwork.imageURL)

        // Only https URLs are accepted for the small badge.
        options.smallImageURL = "http://cdn.example.com/badge.png"
        let rejected = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertNil(rejected?.assets?.smallImage)

        // A small badge alone still produces assets even when there is no large image.
        options.smallImageURL = "https://cdn.example.com/badge.png"
        options.largeImageOverride = "my_cover_asset"
        let both = ActivityBuilder.activity(for: makeTrack(), artwork: nil, options: options)
        XCTAssertEqual(both?.assets?.smallImage, "https://cdn.example.com/badge.png")
        XCTAssertEqual(both?.assets?.largeImage, "my_cover_asset")
    }

    func testCustomTextTemplates() {
        var options = PresenceOptions()
        options.useCustomTemplate = true
        options.detailsTemplate = "{title} ({year})"
        options.stateTemplate = "{artist} — {album} · {device}"
        var track = makeTrack()
        track.year = 2024
        let activity = ActivityBuilder.activity(for: track, artwork: artwork, options: options, airPlayDevice: "HomePod")
        XCTAssertEqual(activity?.details, "Ticking Away (2024)")
        XCTAssertEqual(activity?.state, "VALORANT Music, Grabbitz & bbno$ — Ticking Away - Single · HomePod")

        // Without a device the placeholder collapses and the line is trimmed.
        let noDevice = ActivityBuilder.activity(for: track, artwork: artwork, options: options)
        XCTAssertEqual(noDevice?.state, "VALORANT Music, Grabbitz & bbno$ — Ticking Away - Single ·")

        // {albumArtist} falls back to the artist when no album artist is set.
        options.detailsTemplate = "{albumArtist}"
        options.stateTemplate = "{album}"
        let fallback = ActivityBuilder.activity(for: track, artwork: artwork, options: options)
        XCTAssertEqual(fallback?.details, "VALORANT Music, Grabbitz & bbno$")
        XCTAssertEqual(fallback?.state, "Ticking Away - Single")

        // An empty second-line template hides the state line.
        options.stateTemplate = ""
        let noState = ActivityBuilder.activity(for: track, artwork: artwork, options: options)
        XCTAssertNil(noState?.state)

        // An empty status template falls back to the track title.
        options.detailsTemplate = "  "
        options.stateTemplate = "{artist}"
        let fallbackTitle = ActivityBuilder.activity(for: track, artwork: artwork, options: options)
        XCTAssertEqual(fallbackTitle?.details, "Ticking Away")
    }

    func testTemplatesAreIgnoredWhenDisabled() {
        var options = PresenceOptions()
        options.useCustomTemplate = false
        options.detailsTemplate = "IGNORED"
        options.stateTemplate = "IGNORED TOO"
        let activity = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options)
        XCTAssertEqual(activity?.details, "Ticking Away")
        XCTAssertEqual(activity?.state, "VALORANT Music, Grabbitz & bbno$ • Ticking Away - Single")
    }

    func testRenderTemplateHelper() {
        var track = makeTrack()
        track.albumArtist = "Album Artist"
        track.year = 2020
        let rendered = ActivityBuilder.renderTemplate(
            "{albumArtist}|{artist}|{album}|{title}|{year}|{device}",
            nowPlaying: track,
            airPlayDevice: "Apple TV"
        )
        XCTAssertEqual(rendered, "Album Artist|VALORANT Music, Grabbitz & bbno$|Ticking Away - Single|Ticking Away|2020|Apple TV")
    }

    func testHostileNumbersNeverTrap() {
        var track = makeTrack()
        track.duration = 1e308
        track.position = 1e308
        track.sampledAt = Date(timeIntervalSince1970: 1e300)
        let activity = ActivityBuilder.activity(for: track, artwork: nil, options: PresenceOptions())
        XCTAssertNotNil(activity)
        let start = activity?.timestamps?.start ?? 0
        let end = activity?.timestamps?.end ?? 0
        XCTAssertGreaterThanOrEqual(end, start)
        XCTAssertLessThanOrEqual(end, 9_000_000_000_000_000)

        track.duration = .nan
        track.position = .infinity
        track.sampledAt = Date(timeIntervalSince1970: 1000)
        let nanActivity = ActivityBuilder.activity(for: track, artwork: nil, options: PresenceOptions())
        XCTAssertNil(nanActivity?.timestamps, "Non-finite durations must not produce timestamps")
        XCTAssertEqual(ActivityBuilder.safeMilliseconds(.infinity), 0)
        XCTAssertEqual(ActivityBuilder.safeMilliseconds(.nan), 0)
        XCTAssertEqual(ActivityBuilder.safeMilliseconds(1e300), 9_000_000_000_000_000)
    }

    func testTemplatePlaceholdersInsideMetadataAreNotReExpanded() {
        var options = PresenceOptions()
        options.useCustomTemplate = true
        options.detailsTemplate = "{title} • {album}"
        options.stateTemplate = "{artist}"
        let tricky = makeTrack(title: "{album}", artist: "{device}", album: "Real Album")
        let activity = ActivityBuilder.activity(for: tricky, artwork: nil, options: options, airPlayDevice: "HomePod")
        XCTAssertEqual(activity?.details, "{album} • Real Album")
        XCTAssertEqual(activity?.state, "{device}")
    }

    func testAirPlayMentionStillAppliesToCustomTemplatesWithoutDeviceToken() {
        var options = PresenceOptions()
        options.useCustomTemplate = true
        options.mentionAirPlayDevice = true
        options.detailsTemplate = "{title}"
        options.stateTemplate = "{artist}"
        let appended = ActivityBuilder.activity(for: makeTrack(), artwork: nil, options: options, airPlayDevice: "HomePod")
        XCTAssertEqual(appended?.state, "VALORANT Music, Grabbitz & bbno$ · HomePod")

        // When the template already uses {device}, it must not be appended twice.
        options.stateTemplate = "{artist} on {device}"
        let explicit = ActivityBuilder.activity(for: makeTrack(), artwork: nil, options: options, airPlayDevice: "HomePod")
        XCTAssertEqual(explicit?.state, "VALORANT Music, Grabbitz & bbno$ on HomePod")
    }

    func testAirPlayDeviceIsAppendedWhenEnabled() {
        var options = PresenceOptions()
        options.mentionAirPlayDevice = true
        let withDevice = ActivityBuilder.activity(
            for: makeTrack(),
            artwork: artwork,
            options: options,
            airPlayDevice: "Living Room"
        )
        XCTAssertEqual(withDevice?.state, "VALORANT Music, Grabbitz & bbno$ • Ticking Away - Single · Living Room")

        // Disabled: the device is ignored.
        options.mentionAirPlayDevice = false
        let hidden = ActivityBuilder.activity(for: makeTrack(), artwork: artwork, options: options, airPlayDevice: "Living Room")
        XCTAssertEqual(hidden?.state, "VALORANT Music, Grabbitz & bbno$ • Ticking Away - Single")

        // Long combined lines are still capped at 128 characters.
        options.mentionAirPlayDevice = true
        let long = ActivityBuilder.activity(
            for: makeTrack(artist: String(repeating: "A", count: 120)),
            artwork: artwork,
            options: options,
            airPlayDevice: "Living Room"
        )
        XCTAssertEqual(long?.state?.count, 128)
    }
}
