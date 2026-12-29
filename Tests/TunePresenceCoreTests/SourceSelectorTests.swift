import XCTest
@testable import TunePresenceCore

final class SourceSelectorTests: XCTestCase {
    private func snapshot(
        _ title: String,
        state: PlaybackState = .playing,
        source: MediaSourceKind = .appleMusic,
        sourceName: String? = nil
    ) -> NowPlaying {
        NowPlaying(title: title, artist: "Artist", album: "Album", duration: 200, position: 10, state: state, trackID: title, source: source, sourceName: sourceName)
    }

    private let all = SourcePreferences()

    func testPlayingBeatsPausedAndPriorityOrder() {
        let pausedExtension = snapshot("Ext Paused", state: .paused, source: .youtubeMusic, sourceName: "YouTube Music")
        let playingApple = snapshot("Apple Playing")
        let playingSpotify = snapshot("Spotify Playing", source: .spotify, sourceName: "Spotify")
        let choice = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: pausedExtension,
            appleMusicSnapshot: playingApple,
            spotifySnapshot: playingSpotify,
            systemSnapshot: nil,
            spotifyRunning: true
        )
        XCTAssertEqual(choice?.source, .appleMusic)
        XCTAssertEqual(choice?.snapshot.title, "Apple Playing")
    }

    func testPlayingExtensionBeatsPlayingAppleMusic() {
        let playingExtension = snapshot("YT Music", source: .youtubeMusic, sourceName: "YouTube Music")
        let choice = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: playingExtension,
            appleMusicSnapshot: snapshot("Apple"),
            spotifySnapshot: nil,
            systemSnapshot: nil,
            spotifyRunning: false
        )
        XCTAssertEqual(choice?.source, .extensionBridge)
        XCTAssertEqual(choice?.snapshot.source, .youtubeMusic)
    }

    func testSpotifyBeatsSystemAndPausedApple() {
        let choice = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: nil,
            appleMusicSnapshot: snapshot("Apple Paused", state: .paused),
            spotifySnapshot: snapshot("Spotify Playing", source: .spotify, sourceName: "Spotify"),
            systemSnapshot: snapshot("System Playing", source: .tidal, sourceName: "Tidal"),
            spotifyRunning: true
        )
        XCTAssertEqual(choice?.source, .spotify)
        XCTAssertEqual(choice?.snapshot.title, "Spotify Playing")
    }

    func testSystemSourceCoversTidalWhenNothingElsePlays() {
        let choice = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: nil,
            appleMusicSnapshot: nil,
            spotifySnapshot: nil,
            systemSnapshot: snapshot("Tidal Track", source: .tidal, sourceName: "Tidal"),
            spotifyRunning: false
        )
        XCTAssertEqual(choice?.source, .mediaRemote)
        XCTAssertEqual(choice?.snapshot.source, .tidal)
    }

    func testSystemSourceSkipsDuplicatesOfHigherPrioritySources() {
        // MediaRemote reports Apple Music while Apple Music is enabled → ignore it.
        let appleDuplicate = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: nil,
            appleMusicSnapshot: nil,
            spotifySnapshot: nil,
            systemSnapshot: snapshot("From MediaRemote", source: .appleMusic),
            spotifyRunning: false
        )
        XCTAssertNil(appleDuplicate)

        // MediaRemote reports Spotify while Spotify is enabled and running → ignore it.
        let spotifyDuplicate = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: nil,
            appleMusicSnapshot: nil,
            spotifySnapshot: nil,
            systemSnapshot: snapshot("From MediaRemote", source: .spotify),
            spotifyRunning: true
        )
        XCTAssertNil(spotifyDuplicate)

        // Spotify is not running as a desktop app (e.g. only reported by the system session) → allowed.
        let allowed = SourceSelector.choose(
            preferences: all,
            extensionSnapshot: nil,
            appleMusicSnapshot: nil,
            spotifySnapshot: nil,
            systemSnapshot: snapshot("From MediaRemote", source: .spotify),
            spotifyRunning: false
        )
        XCTAssertEqual(allowed?.source, .mediaRemote)

        // Disabling the Spotify source rejects Spotify snapshots from every bridge.
        var noSpotify = all
        noSpotify.spotify = false
        let rejected = SourceSelector.choose(
            preferences: noSpotify,
            extensionSnapshot: snapshot("Spotify Web", source: .spotify),
            appleMusicSnapshot: nil,
            spotifySnapshot: nil,
            systemSnapshot: snapshot("From MediaRemote", source: .spotify),
            spotifyRunning: false
        )
        XCTAssertNil(rejected)
    }

    func testDisabledSourcesAreIgnored() {
        var prefs = SourcePreferences()
        prefs.appleMusic = false
        prefs.youtubeMusic = false
        prefs.tidal = false
        prefs.otherApps = false
        prefs.spotify = true
        let choice = SourceSelector.choose(
            preferences: prefs,
            extensionSnapshot: snapshot("YT", source: .youtubeMusic),
            appleMusicSnapshot: snapshot("Apple"),
            spotifySnapshot: nil,
            systemSnapshot: snapshot("Tidal", source: .tidal),
            spotifyRunning: true
        )
        XCTAssertNil(choice)

        // The extension reporting a generic browser player counts as "other apps".
        let browser = SourceSelector.choose(
            preferences: prefs,
            extensionSnapshot: snapshot("SoundCloud", source: .browser, sourceName: "soundcloud.com"),
            appleMusicSnapshot: nil,
            spotifySnapshot: nil,
            systemSnapshot: nil,
            spotifyRunning: false
        )
        XCTAssertNil(browser, "Browser players require the Other apps toggle")
    }

    func testPausedFallbacksPreferExtensionThenAppleThenSpotifyThenSystem() {
        let extPaused = snapshot("Ext Paused", state: .paused, source: .youtubeMusic)
        let applePaused = snapshot("Apple Paused", state: .paused)
        let spotifyPaused = snapshot("Spotify Paused", state: .paused, source: .spotify)
        let tidalPaused = snapshot("Tidal Paused", state: .paused, source: .tidal)

        let first = SourceSelector.choose(preferences: all, extensionSnapshot: extPaused, appleMusicSnapshot: applePaused, spotifySnapshot: spotifyPaused, systemSnapshot: tidalPaused, spotifyRunning: true)
        XCTAssertEqual(first?.source, .extensionBridge)

        let second = SourceSelector.choose(preferences: all, extensionSnapshot: nil, appleMusicSnapshot: applePaused, spotifySnapshot: spotifyPaused, systemSnapshot: tidalPaused, spotifyRunning: true)
        XCTAssertEqual(second?.source, .appleMusic)

        let third = SourceSelector.choose(preferences: all, extensionSnapshot: nil, appleMusicSnapshot: nil, spotifySnapshot: spotifyPaused, systemSnapshot: tidalPaused, spotifyRunning: true)
        XCTAssertEqual(third?.source, .spotify)

        let fourth = SourceSelector.choose(preferences: all, extensionSnapshot: nil, appleMusicSnapshot: nil, spotifySnapshot: nil, systemSnapshot: tidalPaused, spotifyRunning: false)
        XCTAssertEqual(fourth?.source, .mediaRemote)
    }

    func testNothingPlayingReturnsNil() {
        let choice = SourceSelector.choose(preferences: all, extensionSnapshot: nil, appleMusicSnapshot: nil, spotifySnapshot: nil, systemSnapshot: nil, spotifyRunning: false)
        XCTAssertNil(choice)
    }

    func testSourcePreferencesFromOptions() {
        var options = PresenceOptions()
        options.sourceSpotify = false
        options.sourceOtherApps = false
        let prefs = SourcePreferences(options: options)
        XCTAssertTrue(prefs.appleMusic)
        XCTAssertFalse(prefs.spotify)
        XCTAssertFalse(prefs.otherApps)
        XCTAssertFalse(prefs.allows(.browser))
        XCTAssertFalse(prefs.allows(.system))
        XCTAssertTrue(prefs.allows(.tidal))
    }
}

extension SourceSelectorTests {
    func testDisabledExtensionAndStoppedSourcesDoNotWin() {
        var prefs = all
        prefs.browserExtension = false
        let choice = SourceSelector.choose(
            preferences: prefs,
            extensionSnapshot: snapshot("Ignored", source: .youtubeMusic),
            appleMusicSnapshot: snapshot("Stopped", state: .stopped),
            spotifySnapshot: snapshot("Paused", state: .paused, source: .spotify),
            systemSnapshot: nil, spotifyRunning: true
        )
        XCTAssertEqual(choice?.source, .spotify)
    }

    func testCandidatesStopAtFirstPlayingSource() {
        var candidates = SourceSelector.Candidates(all)
        candidates.consider(snapshot("Web", state: .paused, source: .youtubeMusic), from: .extensionBridge)
        XCTAssertTrue(candidates.needsMore)
        candidates.consider(snapshot("Music"), from: .appleMusic)
        XCTAssertFalse(candidates.needsMore)
        candidates.consider(snapshot("Spotify", source: .spotify), from: .spotify, spotifyRunning: true)
        XCTAssertEqual(candidates.best?.source, .appleMusic)
    }

    func testDesktopProbeThrottlesIdleAndRespectsInvalidations() {
        var probe = DesktopProbe()
        let now = Date()
        XCTAssertTrue(probe.needsRead(now: now))
        probe.record(nil, revision: probe.revision, now: now)
        XCTAssertFalse(probe.needsRead(now: now.addingTimeInterval(1)))
        XCTAssertTrue(probe.needsRead(now: now.addingTimeInterval(5)))
        let revision = probe.revision
        probe.invalidate()
        probe.record(snapshot("old", state: .paused), revision: revision, now: now)
        XCTAssertTrue(probe.needsRead(now: now))
        XCTAssertNil(probe.snapshot)
        probe.record(snapshot("paused", state: .paused), revision: probe.revision, now: now)
        XCTAssertFalse(probe.needsRead(now: now.addingTimeInterval(2)))
        XCTAssertEqual(probe.snapshot?.title, "paused")
        probe.record(snapshot("playing"), revision: probe.revision, now: now)
        XCTAssertTrue(probe.needsRead(now: now))
    }
}

extension SourceSelectorTests {
    func testLightweightSamplesCannotExtendTheMetadataDeadline() {
        var probe = DesktopProbe()
        let item = snapshot("Playing")
        let now = item.sampledAt
        probe.record(item, revision: probe.revision, now: now)
        XCTAssertEqual(probe.anchor(now: now.addingTimeInterval(4)), item)
        probe.record(item, revision: probe.revision, now: now.addingTimeInterval(18), full: false)
        XCTAssertNil(probe.anchor(now: now.addingTimeInterval(20)))
        probe.invalidate()
        XCTAssertNil(probe.anchor(now: now.addingTimeInterval(1)))
    }
}
