import Foundation
import XCTest
@testable import TunePresenceCore

final class MusicBridgeTests: XCTestCase {

    // MARK: - State mapping

    func testPlaybackStateMapping() {
        XCTAssertEqual(MusicBridge.playbackState(from: "playing"), .playing)
        XCTAssertEqual(MusicBridge.playbackState(from: "paused"), .paused)
        XCTAssertEqual(MusicBridge.playbackState(from: "  Paused \n"), .paused)
        XCTAssertEqual(MusicBridge.playbackState(from: "fast forwarding"), .playing)
        XCTAssertEqual(MusicBridge.playbackState(from: "rewinding"), .playing)

        XCTAssertNil(MusicBridge.playbackState(from: "stopped"))
        XCTAssertNil(MusicBridge.playbackState(from: ""))
        XCTAssertNil(MusicBridge.playbackState(from: "   "))
        XCTAssertNil(MusicBridge.playbackState(from: "something else"))
    }

    // MARK: - Field -> NowPlaying

    func testMakeNowPlayingPlaying() {
        let sampledAt = Date(timeIntervalSince1970: 1_000)
        let fields = MusicBridge.MusicTrackFields(
            state: "playing",
            title: "Ticking Away",
            artist: "VALORANT Music",
            album: "Ticking Away - Single",
            albumArtist: "Grabbitz & bbno$",
            duration: 205.27,
            position: 114.763,
            trackID: "BCB3B67BC2B9EA70",
            databaseID: 601,
            year: 2024
        )

        let nowPlaying = MusicBridge.makeNowPlaying(from: fields, sampledAt: sampledAt)

        XCTAssertEqual(
            nowPlaying,
            NowPlaying(
                title: "Ticking Away",
                artist: "VALORANT Music",
                album: "Ticking Away - Single",
                albumArtist: "Grabbitz & bbno$",
                duration: 205.27,
                position: 114.763,
                state: .playing,
                trackID: "BCB3B67BC2B9EA70",
                databaseID: 601,
                year: 2024,
                sampledAt: sampledAt
            )
        )
    }

    func testMakeNowPlayingPausedWithEmptyAlbumArtistAndZeroYear() {
        let sampledAt = Date(timeIntervalSince1970: 2_000)
        let fields = MusicBridge.MusicTrackFields(
            state: "paused",
            title: "Ticking Away",
            artist: "VALORANT Music",
            album: "Ticking Away - Single",
            albumArtist: "",
            duration: 205.27,
            position: 114.763,
            trackID: "BCB3B67BC2B9EA70",
            databaseID: 601,
            year: 0
        )

        let nowPlaying = MusicBridge.makeNowPlaying(from: fields, sampledAt: sampledAt)

        XCTAssertEqual(nowPlaying?.state, .paused)
        XCTAssertEqual(nowPlaying?.albumArtist, "")
        XCTAssertEqual(nowPlaying?.year, 0)
        XCTAssertEqual(nowPlaying?.sampledAt, sampledAt)
        XCTAssertEqual(nowPlaying?.position, 114.763)
        XCTAssertEqual(nowPlaying?.duration, 205.27)
    }

    func testMakeNowPlayingRejectsStoppedAndEmptyTitles() {
        let sampledAt = Date(timeIntervalSince1970: 0)

        let stopped = MusicBridge.MusicTrackFields(state: "stopped", title: "Ticking Away", artist: "X")
        XCTAssertNil(MusicBridge.makeNowPlaying(from: stopped, sampledAt: sampledAt))

        let emptyTitle = MusicBridge.MusicTrackFields(state: "playing", title: "", artist: "X")
        XCTAssertNil(MusicBridge.makeNowPlaying(from: emptyTitle, sampledAt: sampledAt))

        let whitespaceTitle = MusicBridge.MusicTrackFields(state: "playing", title: "  \n\t ", artist: "X")
        XCTAssertNil(MusicBridge.makeNowPlaying(from: whitespaceTitle, sampledAt: sampledAt))

        let unknownState = MusicBridge.MusicTrackFields(state: "buffering", title: "Song", artist: "X")
        XCTAssertNil(MusicBridge.makeNowPlaying(from: unknownState, sampledAt: sampledAt))
    }

    func testMakeNowPlayingSanitizesInvalidNumbersAndClampsPosition() {
        let sampledAt = Date(timeIntervalSince1970: 0)

        let negative = MusicBridge.MusicTrackFields(
            state: "playing",
            title: "Song",
            artist: "Artist",
            duration: -10,
            position: -3,
            databaseID: -5,
            year: -1
        )
        let sanitized = MusicBridge.makeNowPlaying(from: negative, sampledAt: sampledAt)
        XCTAssertEqual(sanitized?.duration, 0)
        XCTAssertEqual(sanitized?.position, 0)
        XCTAssertEqual(sanitized?.databaseID, 0)
        XCTAssertEqual(sanitized?.year, 0)

        let nonFinite = MusicBridge.MusicTrackFields(
            state: "playing",
            title: "Song",
            artist: "Artist",
            duration: .nan,
            position: .infinity
        )
        let sanitizedNonFinite = MusicBridge.makeNowPlaying(from: nonFinite, sampledAt: sampledAt)
        XCTAssertEqual(sanitizedNonFinite?.duration, 0)
        XCTAssertEqual(sanitizedNonFinite?.position, 0)

        // Position beyond the track duration is clamped to the duration.
        let overshoot = MusicBridge.MusicTrackFields(
            state: "playing",
            title: "Song",
            artist: "Artist",
            duration: 200,
            position: 250
        )
        let clamped = MusicBridge.makeNowPlaying(from: overshoot, sampledAt: sampledAt)
        XCTAssertEqual(clamped?.duration, 200)
        XCTAssertEqual(clamped?.position, 200)

        // Without a known duration the position is kept as-is.
        let unknownDuration = MusicBridge.MusicTrackFields(
            state: "playing",
            title: "Song",
            artist: "Artist",
            duration: 0,
            position: 12.5
        )
        let kept = MusicBridge.makeNowPlaying(from: unknownDuration, sampledAt: sampledAt)
        XCTAssertEqual(kept?.position, 12.5)
    }

    func testMakeNowPlayingPreservesUnicodeText() {
        let sampledAt = Date(timeIntervalSince1970: 0)
        let fields = MusicBridge.MusicTrackFields(
            state: "playing",
            title: "봄날의 햇살 🌸 (feat. 박지훈)",
            artist: "김하늘",
            album: "Café au lait — 日本語",
            albumArtist: "김하늘",
            duration: 180,
            position: 1,
            trackID: "한글-ID-🎵"
        )

        let nowPlaying = MusicBridge.makeNowPlaying(from: fields, sampledAt: sampledAt)
        XCTAssertEqual(nowPlaying?.title, "봄날의 햇살 🌸 (feat. 박지훈)")
        XCTAssertEqual(nowPlaying?.artist, "김하늘")
        XCTAssertEqual(nowPlaying?.album, "Café au lait — 日本語")
        XCTAssertEqual(nowPlaying?.albumArtist, "김하늘")
        XCTAssertEqual(nowPlaying?.trackID, "한글-ID-🎵")
    }

    // MARK: - Descriptor parsing

    private func makeList(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (offset, item) in items.enumerated() {
            list.insert(item, at: offset + 1)
        }
        return list
    }

    func testParseTrackFieldsFromTenItemList() {
        let list = makeList([
            .init(string: "paused"),
            .init(string: "한글 제목 🎵"),
            .init(string: "아티스트"),
            .init(string: "앨범"),
            .init(string: ""),
            .init(double: 205.27),
            .init(double: 114.763),
            .init(string: "BCB3B67BC2B9EA70"),
            .init(string: "601"),
            .init(string: "0"),
        ])

        let fields = MusicBridge.parseTrackFields(from: list)

        XCTAssertEqual(
            fields,
            MusicBridge.MusicTrackFields(
                state: "paused",
                title: "한글 제목 🎵",
                artist: "아티스트",
                album: "앨범",
                albumArtist: "",
                duration: 205.27,
                position: 114.763,
                trackID: "BCB3B67BC2B9EA70",
                databaseID: 601,
                year: 0
            )
        )
    }

    func testParseTrackFieldsDefaultsMissingValues() {
        // `missing value` comes back as a null descriptor: string fields default to "", numbers to 0.
        let list = makeList([
            .init(string: "playing"),
            .init(string: "Song"),
            NSAppleEventDescriptor.null(),          // artist missing
            NSAppleEventDescriptor.null(),          // album missing
            NSAppleEventDescriptor.null(),          // album artist missing
            .init(double: 100),                     // duration
            NSAppleEventDescriptor.null(),          // position missing
            NSAppleEventDescriptor.null(),          // persistent ID missing
            .init(string: "not-a-number"),          // database ID malformed
            NSAppleEventDescriptor.null(),          // year missing
        ])

        let fields = MusicBridge.parseTrackFields(from: list)

        XCTAssertEqual(fields?.state, "playing")
        XCTAssertEqual(fields?.title, "Song")
        XCTAssertEqual(fields?.artist, "")
        XCTAssertEqual(fields?.album, "")
        XCTAssertEqual(fields?.albumArtist, "")
        XCTAssertEqual(fields?.duration, 100)
        XCTAssertEqual(fields?.position, 0)
        XCTAssertEqual(fields?.trackID, "")
        XCTAssertEqual(fields?.databaseID, 0)
        XCTAssertEqual(fields?.year, 0)

        let nowPlaying = MusicBridge.makeNowPlaying(from: fields!, sampledAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(nowPlaying?.title, "Song")
        XCTAssertEqual(nowPlaying?.artist, "")
        XCTAssertEqual(nowPlaying?.albumArtist, "")
        XCTAssertEqual(nowPlaying?.state, .playing)
    }

    func testParseTrackFieldsAcceptsNumericDescriptorsForIDs() {
        // Defensive: if AppleScript ever hands back numbers instead of coerced text, they still parse.
        let list = makeList([
            .init(string: "playing"),
            .init(string: "Song"),
            .init(string: "Artist"),
            .init(string: "Album"),
            .init(string: "Album Artist"),
            .init(double: 200),
            .init(double: 10),
            .init(string: "ABC"),
            .init(int32: 601),
            .init(int32: 1999),
        ])

        let fields = MusicBridge.parseTrackFields(from: list)
        XCTAssertEqual(fields?.databaseID, 601)
        XCTAssertEqual(fields?.year, 1999)
    }

    func testParseTrackFieldsSingleItemStoppedList() {
        let list = makeList([.init(string: "stopped")])
        let fields = MusicBridge.parseTrackFields(from: list)
        XCTAssertEqual(fields?.state, "stopped")
        XCTAssertEqual(fields?.title, "")
        XCTAssertNil(MusicBridge.makeNowPlaying(from: fields!, sampledAt: Date(timeIntervalSince1970: 0)))
    }

    func testParseTrackFieldsRejectsNonListDescriptors() {
        XCTAssertNil(MusicBridge.parseTrackFields(from: NSAppleEventDescriptor.null()))
        XCTAssertNil(MusicBridge.parseTrackFields(from: NSAppleEventDescriptor(string: "playing")))
        XCTAssertNil(MusicBridge.parseTrackFields(from: NSAppleEventDescriptor.list()))
    }

    func testParseNowPlayingFromDescriptor() {
        let sampledAt = Date(timeIntervalSince1970: 1_234)
        let list = makeList([
            .init(string: "playing"),
            .init(string: "Ticking Away"),
            .init(string: "VALORANT Music"),
            .init(string: "Ticking Away - Single"),
            .init(string: ""),
            .init(double: 205.270004272461),
            .init(double: 114.763000488281),
            .init(string: "BCB3B67BC2B9EA70"),
            .init(string: "601"),
            .init(string: "0"),
        ])

        let nowPlaying = MusicBridge.parseNowPlaying(from: list, sampledAt: sampledAt)
        XCTAssertEqual(nowPlaying?.title, "Ticking Away")
        XCTAssertEqual(nowPlaying?.artist, "VALORANT Music")
        XCTAssertEqual(nowPlaying?.album, "Ticking Away - Single")
        XCTAssertEqual(nowPlaying?.albumArtist, "")
        XCTAssertEqual(nowPlaying?.duration ?? 0, 205.27, accuracy: 0.0001)
        XCTAssertEqual(nowPlaying?.position ?? 0, 114.763, accuracy: 0.0001)
        XCTAssertEqual(nowPlaying?.state, .playing)
        XCTAssertEqual(nowPlaying?.trackID, "BCB3B67BC2B9EA70")
        XCTAssertEqual(nowPlaying?.databaseID, 601)
        XCTAssertEqual(nowPlaying?.year, 0)
        XCTAssertEqual(nowPlaying?.sampledAt, sampledAt)
    }

    // MARK: - Artwork parsing

    private static let pngHeader: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private func makeDataDescriptor(_ bytes: [UInt8]) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(descriptorType: 0x7464_7461, data: Data(bytes))!
    }

    func testParseArtworkDataAcceptsRawDataDescriptor() {
        let bytes = Self.pngHeader + [0x00, 0x01, 0x02, 0x03]
        let descriptor = makeDataDescriptor(bytes)

        let parsed = MusicBridge.parseArtworkData(from: descriptor)

        XCTAssertEqual(parsed, Data(bytes))
    }

    func testParseArtworkDataRejectsEmptyOversizedAndNonDataDescriptors() {
        XCTAssertNil(MusicBridge.parseArtworkData(from: makeDataDescriptor([])))
        XCTAssertNil(MusicBridge.parseArtworkData(from: makeDataDescriptor([0x01, 0x02, 0x03]), maxBytes: 2))
        XCTAssertEqual(MusicBridge.parseArtworkData(from: makeDataDescriptor([0x01, 0x02, 0x03]), maxBytes: 3), Data([0x01, 0x02, 0x03]))

        // `missing value`, strings and lists are not artwork payloads.
        XCTAssertNil(MusicBridge.parseArtworkData(from: NSAppleEventDescriptor.null()))
        XCTAssertNil(MusicBridge.parseArtworkData(from: NSAppleEventDescriptor(string: "not data")))
        XCTAssertNil(MusicBridge.parseArtworkData(from: makeList([.init(string: "x")])))
    }

    func testKeyedArtworkRejectsAChangedTrackAndSupportsLocalMetadata() {
        let image = makeDataDescriptor(Self.pngHeader)
        let direct = makeList([.init(string: "123"), .init(string: ""), .init(string: ""), .init(string: ""), image])
        XCTAssertEqual(MusicBridge.parseKeyedArtwork(from: direct, for: "appleMusic:123"), Data(Self.pngHeader))
        XCTAssertNil(MusicBridge.parseKeyedArtwork(from: direct, for: "appleMusic:456"))
        let local = makeList([.init(string: ""), .init(string: "A"), .init(string: "B"), .init(string: "C"), image])
        XCTAssertEqual(MusicBridge.parseKeyedArtwork(from: local, for: "appleMusic|A|B|C"), Data(Self.pngHeader))
        XCTAssertNil(MusicBridge.parseKeyedArtwork(from: local, for: "appleMusic|B|A|C"))
        XCTAssertNil(MusicBridge.parseKeyedArtwork(from: .null(), for: "appleMusic:123"))
    }

    func testMaxArtworkBytesIsTwentyMegabytes() {
        XCTAssertEqual(MusicBridge.maxArtworkBytes, 20 * 1024 * 1024)
    }

    // MARK: - Command script inspection (never executed against Music in tests)

    func testTransportCommandScriptsUseExpectedMusicCommands() {
        XCTAssertTrue(MusicBridge.playPauseScript.contains("tell application \"Music\" to playpause"))
        XCTAssertTrue(MusicBridge.nextTrackScript.contains("tell application \"Music\" to next track"))
        XCTAssertTrue(MusicBridge.previousTrackScript.contains("tell application \"Music\" to previous track"))
        XCTAssertFalse(MusicBridge.playPauseScript.contains("next track"))
        XCTAssertFalse(MusicBridge.playPauseScript.contains("previous track"))
        XCTAssertFalse(MusicBridge.nextTrackScript.contains("playpause"))
    }

    func testMetadataScriptReadsAllRequiredFields() {
        let script = MusicBridge.metadataScript
        for fragment in [
            "player state",
            "current track",
            "name of t",
            "artist of t",
            "album of t",
            "album artist of t",
            "duration of t",
            "player position",
            "persistent ID of t",
            "database ID of t",
            "year of t",
        ] {
            XCTAssertTrue(script.contains(fragment), "metadata script should read \(fragment)")
        }
        // Ten values in the returned list.
        XCTAssertTrue(script.contains("{stateText, trackName, artistName, albumName, albumArtistName, durationValue, positionValue, persistentIDValue, databaseIDText, yearText}"))
    }

    // MARK: - Execution engine (no Music involved)

    func testRunScriptReturnsStringResult() async {
        let bridge = MusicBridge()
        let outcome = await bridge.runScriptReturningString("return \"hello\"", timeout: 3)
        guard case .value(let text) = outcome else {
            return XCTFail("Expected .value, got \(outcome)")
        }
        XCTAssertEqual(text, "hello")
    }

    func testRunScriptPreservesUnicodeAcrossAppleScriptBoundary() async {
        let bridge = MusicBridge()
        let outcome = await bridge.runScriptReturningString("return \"한글 🎵 café — 日本語\"", timeout: 3)
        guard case .value(let text) = outcome else {
            return XCTFail("Expected .value, got \(outcome)")
        }
        XCTAssertEqual(text, "한글 🎵 café — 日本語")
    }

    func testRunScriptReportsAppleScriptErrors() async {
        let bridge = MusicBridge()
        let outcome = await bridge.runScriptReturningString("error \"boom\" number -1728", timeout: 3)
        guard case .failed(let number, let message) = outcome else {
            return XCTFail("Expected .failed, got \(outcome)")
        }
        XCTAssertEqual(number, -1728)
        XCTAssertTrue(message.contains("boom"), "unexpected message: \(message)")
    }

    func testTimeoutReturnsPromptlyAndGateKeepsWorking() async {
        let runner = AppleScriptRunner(label: "test")

        let started = Date()
        let first = await runner.readString("return \"too late\"", timeout: 0.25, parseDelay: 3)
        let firstElapsed = Date().timeIntervalSince(started)
        guard case .timedOut = first else {
            return XCTFail("Expected .timedOut, got \(first)")
        }
        XCTAssertLessThan(firstElapsed, 2.0, "timeout should return promptly, took \(firstElapsed)s")

        // The next caller must make progress while the timed-out worker is still asleep.
        let secondStarted = Date()
        let second = await runner.readString("return \"still alive\"", timeout: 3)
        let secondElapsed = Date().timeIntervalSince(secondStarted)
        guard case .value(let text) = second else {
            return XCTFail("Expected .value after a timeout, got \(second)")
        }
        XCTAssertEqual(text, "still alive")
        XCTAssertLessThan(secondElapsed, 2.0, "next script should not wait for the abandoned one, took \(secondElapsed)s")
    }

    func testLateResultFromTimedOutScriptIsIgnored() async {
        let runner = AppleScriptRunner(label: "test")

        // Times out at 0.2s, but the worker finishes at ~0.5s while a second script is running.
        let first = await runner.readString("return \"late\"", timeout: 0.2, parseDelay: 0.5)
        guard case .timedOut = first else {
            return XCTFail("Expected .timedOut, got \(first)")
        }

        let second = await runner.readString("return \"second\"", timeout: 3, parseDelay: 0.6)
        guard case .value(let text) = second else {
            return XCTFail("Expected .value, got \(second)")
        }
        XCTAssertEqual(text, "second")

        // Let the late completion of the first script drain, then make sure the runner still works.
        try? await Task.sleep(nanoseconds: 300_000_000)
        let third = await runner.readString("return \"third\"", timeout: 3)
        guard case .value(let thirdText) = third else {
            return XCTFail("Expected .value, got \(third)")
        }
        XCTAssertEqual(thirdText, "third")
    }

    func testAbandonedWorkerFinishingAfterRunnerIsReleasedDoesNotCrash() async {
        // Regression: the worker used to capture the runner weakly and resume the continuation
        // with `.timedOut` when `self` was already gone — even though the timeout timer had
        // already resumed it, which is a fatal "resumed more than once" trap. Releasing the
        // runner while an abandoned script is still running must be harmless.
        var runner: AppleScriptRunner? = AppleScriptRunner(label: "test")
        let outcome = await runner!.readString("return \"late\"", timeout: 0.1, parseDelay: 0.4)
        guard case .timedOut = outcome else {
            return XCTFail("Expected .timedOut, got \(outcome)")
        }
        runner = nil

        // Let the abandoned worker finish and deliver its stale result to the gate.
        try? await Task.sleep(nanoseconds: 800_000_000)

        // The runner must still be usable afterwards (and the process must still be alive).
        let fresh = AppleScriptRunner(label: "test")
        let recovered = await fresh.readString("return \"ok\"", timeout: 3)
        guard case .value(let text) = recovered else {
            return XCTFail("Expected .value, got \(recovered)")
        }
        XCTAssertEqual(text, "ok")
    }

    func testConcurrentCallersAreSerializedAndAllComplete() async {
        let runner = AppleScriptRunner(label: "test")

        let started = Date()
        async let slow = runner.readString("return \"slow\"", timeout: 5, parseDelay: 0.5)
        try? await Task.sleep(nanoseconds: 100_000_000)
        async let fast = runner.readString("return \"fast\"", timeout: 5)
        let (slowOutcome, fastOutcome) = await (slow, fast)
        let elapsed = Date().timeIntervalSince(started)

        guard case .value(let slowText) = slowOutcome else {
            return XCTFail("Expected .value for slow script, got \(slowOutcome)")
        }
        guard case .value(let fastText) = fastOutcome else {
            return XCTFail("Expected .value for fast script, got \(fastOutcome)")
        }
        XCTAssertEqual(slowText, "slow")
        XCTAssertEqual(fastText, "fast")
        // The fast script was queued behind the slow one, so the pair cannot finish before ~0.5s.
        XCTAssertGreaterThanOrEqual(elapsed, 0.45)
    }

    func testRunnerStillUsableAfterRepeatedTimeouts() async {
        let runner = AppleScriptRunner(label: "test")
        for _ in 0..<3 {
            let outcome = await runner.readString("return 1", timeout: 0.1, parseDelay: 2)
            guard case .timedOut = outcome else {
                return XCTFail("Expected .timedOut, got \(outcome)")
            }
        }
        let outcome = await runner.readString("return \"recovered\"", timeout: 3)
        guard case .value(let text) = outcome else {
            return XCTFail("Expected .value, got \(outcome)")
        }
        XCTAssertEqual(text, "recovered")
    }

    // MARK: - AirPlay device parsing

    func testParseActiveAirPlayDevicesReturnsNamesInOrder() {
        let list = makeList([
            .init(string: "Living Room Apple TV"),
            .init(string: "HomePod mini — 거실"),
            .init(string: "Bedroom Apple TV 4K"),
        ])

        XCTAssertEqual(
            MusicBridge.parseActiveAirPlayDevices(from: list),
            ["Living Room Apple TV", "HomePod mini — 거실", "Bedroom Apple TV 4K"]
        )
    }

    func testParseActiveAirPlayDevicesHandlesEmptyList() {
        XCTAssertEqual(MusicBridge.parseActiveAirPlayDevices(from: NSAppleEventDescriptor.list()), [])
        XCTAssertEqual(MusicBridge.parseActiveAirPlayDevices(from: makeList([])), [])
    }

    func testParseActiveAirPlayDevicesRejectsNonListDescriptors() {
        // A bare string, `missing value`, an integer and a boolean are not device lists.
        XCTAssertEqual(MusicBridge.parseActiveAirPlayDevices(from: NSAppleEventDescriptor(string: "HomePod")), [])
        XCTAssertEqual(MusicBridge.parseActiveAirPlayDevices(from: NSAppleEventDescriptor.null()), [])
        XCTAssertEqual(MusicBridge.parseActiveAirPlayDevices(from: NSAppleEventDescriptor(int32: 1)), [])
        XCTAssertEqual(MusicBridge.parseActiveAirPlayDevices(from: NSAppleEventDescriptor(boolean: true)), [])
    }

    func testParseActiveAirPlayDevicesSkipsMalformedAndBlankItems() {
        let list = makeList([
            .init(string: "HomePod"),
            .init(int32: 42),                         // number, not text
            NSAppleEventDescriptor.null(),            // `missing value`
            makeList([.init(string: "Nested")]),      // nested list
            .init(string: ""),                        // empty
            .init(string: "   \n\t "),                // whitespace only
            .init(string: "  Office Apple TV  "),     // padded: trimmed
            .init(string: "HomePod"),                 // duplicate: dropped
            .init(boolean: true),                     // boolean, not text
            .init(string: "Bedroom Apple TV"),
        ])

        XCTAssertEqual(
            MusicBridge.parseActiveAirPlayDevices(from: list),
            ["HomePod", "Office Apple TV", "Bedroom Apple TV"]
        )
    }

    // MARK: - AirPlay / seek script inspection (never executed against Music in tests)

    func testAirPlayDevicesScriptFiltersActiveNonComputerDevices() {
        let script = MusicBridge.airPlayDevicesScript
        for fragment in [
            "with timeout of 3 seconds",
            "tell application \"Music\"",
            "every AirPlay device",
            "active of d as boolean",
            "kind of d as text",
            "\"computer\"",
            "name of d as text",
            "return out",
        ] {
            XCTAssertTrue(script.contains(fragment), "AirPlay script should contain \(fragment)")
        }
        // Only reads device properties; must never switch outputs or touch playback.
        for forbidden in ["set current AirPlay", "set airplay", "player position", "playpause", "next track"] {
            XCTAssertFalse(script.lowercased().contains(forbidden.lowercased()), "AirPlay script must not contain \(forbidden)")
        }
    }

    func testParseAirPlayDevicesList() throws {
        func entry(_ name: String, _ kind: String, active: Bool, available: Bool) -> NSAppleEventDescriptor {
            NSAppleEventDescriptor(string: "\(name)\t\(kind)\t\(active ? "1" : "0")\t\(available ? "1" : "0")")
        }
        let list = NSAppleEventDescriptor.list()
        let items = [
            entry("Yakisoba’s MacBook Pro", "computer", active: true, available: true),
            entry("Living Room", "Apple TV", active: false, available: true),
            entry("Living Room", "Apple TV", active: false, available: false),   // duplicate: keep the available one
            entry("Bedroom", "HomePod", active: true, available: true),
            entry("Bedroom", "HomePod", active: false, available: true),          // duplicate: keep the active one
            NSAppleEventDescriptor(string: "malformed-entry"),
            NSAppleEventDescriptor(string: "   \tApple TV\t0\t1"),             // blank name skipped
            NSAppleEventDescriptor(int32: 7),
        ]
        for (index, item) in items.enumerated() { list.insert(item, at: index + 1) }

        let devices = MusicBridge.parseAirPlayDevices(from: list)
        XCTAssertEqual(devices.map(\.name), ["Yakisoba’s MacBook Pro", "Living Room", "Bedroom"])
        XCTAssertTrue(devices[0].isComputer)
        XCTAssertTrue(devices[0].isActive)
        XCTAssertEqual(devices[1].kind, "Apple TV")
        XCTAssertTrue(devices[1].isAvailable)
        XCTAssertFalse(devices[1].isActive)
        XCTAssertEqual(devices[2].kind, "HomePod")
        XCTAssertTrue(devices[2].isActive)

        XCTAssertTrue(MusicBridge.parseAirPlayDevices(from: NSAppleEventDescriptor(string: "nope")).isEmpty)
        XCTAssertTrue(MusicBridge.parseAirPlayDevices(from: NSAppleEventDescriptor.list()).isEmpty)
    }

    func testSelectAirPlayDeviceScript() throws {
        let toDevice = MusicBridge.selectAirPlayDeviceScript(name: "Living Room")
        XCTAssertTrue(toDevice.contains("set current AirPlay devices to {AirPlay device \"Living Room\"}"))
        XCTAssertTrue(toDevice.contains("with timeout of 4 seconds"))

        let toMac = MusicBridge.selectAirPlayDeviceScript(name: nil)
        XCTAssertTrue(toMac.contains("set current AirPlay devices to {}"))
        XCTAssertTrue(MusicBridge.selectAirPlayDeviceScript(name: "   ").contains("set current AirPlay devices to {}"))

        // Quotes and backslashes in a device name cannot break out of the AppleScript string literal.
        let tricky = MusicBridge.selectAirPlayDeviceScript(name: "Evil\" & (do shell script \"id\") & \"")
        XCTAssertTrue(tricky.contains("\\\" & (do shell script \\\"id\\\") & \\\""))
        XCTAssertFalse(tricky.contains("\"Evil\" &"))
        let backslash = MusicBridge.selectAirPlayDeviceScript(name: "a\\b")
        XCTAssertTrue(backslash.contains("a\\\\b"))
    }

    func testSeekScriptFormatsSecondsWithPOSIXDecimalPoint() {
        let script = MusicBridge.seekScript(seconds: 42.5)
        XCTAssertTrue(script.contains("set player position to 42.500"), "unexpected seek script: \(script)")
        XCTAssertTrue(script.contains("tell application \"Music\""))
        XCTAssertTrue(script.contains("with timeout of 3 seconds"))
        XCTAssertTrue(script.contains("end timeout"))
        XCTAssertFalse(script.contains("42,500"), "decimal separator must not depend on locale")

        XCTAssertTrue(MusicBridge.seekScript(seconds: 0).contains("set player position to 0.000"))
        XCTAssertTrue(MusicBridge.seekScript(seconds: 0.0015).contains("set player position to 0.002"))
        XCTAssertTrue(MusicBridge.seekScript(seconds: 123.4567).contains("set player position to 123.457"))
        XCTAssertTrue(MusicBridge.seekScript(seconds: 3600.125).contains("set player position to 3600.125"))
    }

    func testSeekScriptClampsNegativeZeroAndNonFiniteValues() {
        for bad in [-5.0, -0.001, -0.0, Double.nan, Double.infinity, -Double.infinity] {
            let script = MusicBridge.seekScript(seconds: bad)
            XCTAssertTrue(script.contains("set player position to 0.000"), "\(bad) should clamp to 0.000, got: \(script)")
            XCTAssertFalse(script.contains("-0.000"), "\(bad) must not produce negative zero")
            XCTAssertFalse(script.lowercased().contains("nan"), "\(bad) must not leak NaN into the script")
            XCTAssertFalse(script.lowercased().contains("inf"), "\(bad) must not leak infinity into the script")
        }

        XCTAssertEqual(MusicBridge.clampedSeekTime(-5), 0)
        XCTAssertEqual(MusicBridge.clampedSeekTime(.nan), 0)
        XCTAssertEqual(MusicBridge.clampedSeekTime(.infinity), 0)
        XCTAssertEqual(MusicBridge.clampedSeekTime(-.infinity), 0)
        XCTAssertEqual(MusicBridge.clampedSeekTime(42.5), 42.5)
        XCTAssertEqual(MusicBridge.clampedSeekTime(0), 0)
    }

    func testSeekTimeoutIsBounded() {
        // Swift-side deadline sits just above the AppleScript's own 3 second timeout.
        XCTAssertGreaterThan(MusicBridge.seekTimeout, 3)
        XCTAssertLessThanOrEqual(MusicBridge.seekTimeout, 5)
        XCTAssertGreaterThan(MusicBridge.airPlayTimeout, 3)
        XCTAssertLessThanOrEqual(MusicBridge.airPlayTimeout, 5)
    }

    // MARK: - Live AirPlay query (read-only, never switches devices)

    func testLiveActiveAirPlayDevices() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_MUSIC_TESTS"] == "1",
                          "Set TUNEPRESENCE_LIVE_MUSIC_TESTS=1 for read-only player integration tests")
        try XCTSkipUnless(MusicBridge.isMusicRunning, "Music is not running")
        let bridge = MusicBridge()
        let started = Date()
        let devices = await bridge.fetchActiveAirPlayDevices()
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertTrue(devices.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, "device names must be non-empty")
        XCTAssertFalse(devices.contains("Mac"), "the Mac itself must not be reported as an AirPlay device")
        XCTAssertLessThan(elapsed, 5.0, "fetchActiveAirPlayDevices must respect its timeout")
    }

    // MARK: - Live smoke test (read-only, never sends transport commands)

    func testLiveMusicSmoke() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_MUSIC_TESTS"] == "1",
                          "Set TUNEPRESENCE_LIVE_MUSIC_TESTS=1 for read-only player integration tests")
        try XCTSkipUnless(MusicBridge.isMusicRunning, "Music is not running")
        let bridge = MusicBridge()

        let metadataStarted = Date()
        let nowPlaying = await bridge.fetchNowPlaying()
        let metadataElapsed = Date().timeIntervalSince(metadataStarted)
        if let nowPlaying {
            XCTAssertFalse(nowPlaying.title.isEmpty, "title must be non-empty when a snapshot is returned")
            XCTAssertGreaterThanOrEqual(nowPlaying.duration, 0)
            XCTAssertGreaterThanOrEqual(nowPlaying.position, 0)
            XCTAssertNotEqual(nowPlaying.state, .stopped, "stopped playback must map to nil, not a snapshot")
        } else {
            print("[MusicBridgeTests] live fetchNowPlaying returned nil after \(String(format: "%.3f", metadataElapsed))s (Music may be stopped, have no current track, or Automation access may not be granted).")
        }
        XCTAssertLessThan(metadataElapsed, 10.0, "fetchNowPlaying must respect its timeout")

        let artworkStarted = Date()
        let artwork = await bridge.fetchArtworkData()
        let artworkElapsed = Date().timeIntervalSince(artworkStarted)
        if let artwork {
            let prefix = [UInt8](artwork.prefix(8))
            let isPNG = prefix.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            let isJPEG = prefix.starts(with: [0xFF, 0xD8, 0xFF])
            print("[MusicBridgeTests] live artwork: \(artwork.count) bytes | PNG=\(isPNG) JPEG=\(isJPEG) | prefix=\(prefix.map { String(format: "%02X", $0) }.joined(separator: " ")) | elapsed=\(String(format: "%.3f", artworkElapsed))s")
            XCTAssertTrue(isPNG || isJPEG, "artwork must start with PNG or JPEG magic bytes, got \(prefix)")
        } else {
            print("[MusicBridgeTests] live fetchArtworkData returned nil after \(String(format: "%.3f", artworkElapsed))s (no artwork, stopped, or Automation access not granted).")
        }
        XCTAssertLessThan(artworkElapsed, 12.0, "fetchArtworkData must respect its timeout")
    }
}

/// AppleScript's delay command can stall later main-actor tests and throw on headless Macs.
/// Pausing the parser exercises the same worker and timeout gate without running an event loop.
private extension AppleScriptRunner {
    func readString(
        _ source: String, timeout: TimeInterval, parseDelay: TimeInterval = 0
    ) async -> ScriptOutcome<String> {
        await runScript(source, timeout: timeout) { descriptor in
            if parseDelay > 0 { Thread.sleep(forTimeInterval: parseDelay) }
            return descriptor.stringValue ?? ""
        }
    }
}

// MARK: - Independent cover queue

/// Exercise the real bridge, queue and descriptor parsing without consulting running apps or
/// executing any scripts. Only the first requested script waits for an explicit release.
private final class HeldMusicScript: @unchecked Sendable {
    static let pixels = Data([0x89, 0x50, 0x4e, 0x47])
    let entered = XCTestExpectation(description: "Worker entered the held script")
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private let held: String
    private var calls: [String] = []

    init(_ held: String) { self.held = held }

    var scripts: [String] { lock.withLock { calls } }

    func bridge() -> MusicBridge {
        MusicBridge(isRunning: { true }, evaluator: { self.evaluate($0) })
    }

    func release() { gate.signal() }

    func evaluate(_ script: String) -> NSAppleEventDescriptor {
        let shouldHold = lock.withLock {
            defer { calls.append(script) }
            return calls.isEmpty && script == held
        }
        if shouldHold {
            entered.fulfill()
            if gate.wait(timeout: .now() + 4) == .timedOut { XCTFail("Independent work was blocked") }
        }
        func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
            let values = NSAppleEventDescriptor.list()
            for (index, item) in items.enumerated() { values.insert(item, at: index + 1) }
            return values
        }
        let image = NSAppleEventDescriptor(descriptorType: 0x7464_7461, data: Self.pixels)!
        switch script {
        case MusicBridge.artworkScript: return image
        case MusicBridge.keyedArtworkScript:
            return list([.init(string: "123"), .init(string: ""), .init(string: ""), .init(string: ""), image])
        case MusicBridge.metadataScript:
            return list([.init(string: "playing"), .init(string: "Example"), .init(string: "Artist"),
                         .init(string: ""), .init(string: ""), .init(double: 180), .init(double: 12),
                         .init(string: "123"), .init(int32: 1), .init(int32: 2020)])
        case MusicBridge.airPlayDeviceListScript:
            return list([.init(string: "Office\tSpeaker\t1\t1")])
        case MusicBridge.nextTrackScript: return .null()
        default: XCTFail("Unexpected script"); return .null()
        }
    }
}

extension MusicBridgeTests {
    func testHeldCoverDoesNotDelayMetadataCommandsOrAirPlay() async {
        let scripts = HeldMusicScript(MusicBridge.keyedArtworkScript)
        let bridge = scripts.bridge()
        let cover = Task { await bridge.fetchLocalArtworkData(for: "appleMusic:123") }
        await fulfillment(of: [scripts.entered], timeout: 2)
        let item = await bridge.fetchNowPlaying()
        XCTAssertEqual(item?.trackID, "123")
        await bridge.send(.next)
        let devices = await bridge.fetchAirPlayDevices()
        XCTAssertEqual(devices.map(\.name), ["Office"])
        XCTAssertEqual(scripts.scripts, [MusicBridge.keyedArtworkScript, MusicBridge.metadataScript,
                                         MusicBridge.nextTrackScript, MusicBridge.airPlayDeviceListScript])
        scripts.release()
        let bytes = await cover.value
        XCTAssertEqual(bytes, HeldMusicScript.pixels)
    }

    func testCoversDoNotWaitBehindAirPlayOrMetadata() async {
        for held in [MusicBridge.airPlayDeviceListScript, MusicBridge.metadataScript] {
            let scripts = HeldMusicScript(held)
            let bridge = scripts.bridge()
            let initial = Task {
                if held == MusicBridge.metadataScript { _ = await bridge.fetchNowPlaying() }
                else { _ = await bridge.fetchAirPlayDevices() }
            }
            await fulfillment(of: [scripts.entered], timeout: 2)
            let raw = await bridge.fetchArtworkData()
            let keyed = await bridge.fetchArtworkData(for: "appleMusic:123")
            let stale = await bridge.fetchArtworkData(for: "appleMusic:456")
            XCTAssertEqual(raw, HeldMusicScript.pixels)
            XCTAssertEqual(keyed, HeldMusicScript.pixels)
            XCTAssertNil(stale)
            scripts.release()
            await initial.value
        }
    }

    func testCoverCancelledBeforeRegistrationDoesNotStartAWorker() async {
        let scripts = HeldMusicScript("unused")
        let runner = AppleScriptRunner(label: "test.cover", evaluator: { scripts.evaluate($0) })
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await runner.runCancellableRead(MusicBridge.artworkScript, timeout: 1) {
                MusicBridge.parseArtworkData(from: $0)
            }
        }
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertTrue(scripts.scripts.isEmpty)
        XCTAssertEqual(runner.pendingCount, 0)
    }

    func testTimedOutCoverAllowsAnotherReadBeforeAbandonedWorkerReturns() async {
        let scripts = HeldMusicScript(MusicBridge.keyedArtworkScript)
        let runner = AppleScriptRunner(label: "test.cover", evaluator: { scripts.evaluate($0) })
        let first = Task {
            await runner.runCancellableRead(MusicBridge.keyedArtworkScript, timeout: 0.1) {
                MusicBridge.parseKeyedArtwork(from: $0, for: "appleMusic:123")
            }
        }
        await fulfillment(of: [scripts.entered], timeout: 2)
        let next = await runner.runCancellableRead(MusicBridge.artworkScript, timeout: 1) {
            MusicBridge.parseArtworkData(from: $0)
        }
        let expired = await first.value
        scripts.release()
        XCTAssertNil(expired)
        XCTAssertEqual(next, HeldMusicScript.pixels)
    }

    private func waitForQueuedCovers(_ expected: Int, on bridge: MusicBridge) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while bridge.queuedArtworkReads != expected {
            if ContinuousClock.now >= deadline { return XCTFail("Cover queue did not reach \(expected)") }
            await Task.yield()
        }
    }

    func testCancelledQueuedCoversAreRemovedWithoutExecutingOrReleasingActiveScript() async {
        let scripts = HeldMusicScript(MusicBridge.artworkScript)
        let bridge = scripts.bridge()
        let first = Task { await bridge.fetchArtworkData() }
        await fulfillment(of: [scripts.entered], timeout: 2)
        first.cancel()
        let kept = Task { await bridge.fetchLocalArtworkData(for: "appleMusic:123") }
        await waitForQueuedCovers(1, on: bridge)
        for index in 0..<12 {
            let superseded = Task {
                if index.isMultiple(of: 2) { return await bridge.fetchArtworkData() }
                return await bridge.fetchArtworkData(for: "appleMusic:123")
            }
            await waitForQueuedCovers(2, on: bridge)
            superseded.cancel()
            let dropped = await superseded.value
            XCTAssertNil(dropped)
            XCTAssertEqual(bridge.queuedArtworkReads, 1)
        }
        XCTAssertEqual(scripts.scripts, [MusicBridge.artworkScript])
        scripts.release()
        let abandoned = await first.value
        let completed = await kept.value
        XCTAssertNil(abandoned)
        XCTAssertEqual(completed, HeldMusicScript.pixels)
        XCTAssertEqual(bridge.queuedArtworkReads, 0)
        XCTAssertEqual(scripts.scripts, [MusicBridge.artworkScript, MusicBridge.keyedArtworkScript])
    }
}
