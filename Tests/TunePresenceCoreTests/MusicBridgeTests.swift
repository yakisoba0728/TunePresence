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
        let bridge = MusicBridge()

        let started = Date()
        let first = await bridge.runScriptReturningString("delay 3\nreturn \"too late\"", timeout: 0.25)
        let firstElapsed = Date().timeIntervalSince(started)
        guard case .timedOut = first else {
            return XCTFail("Expected .timedOut, got \(first)")
        }
        XCTAssertLessThan(firstElapsed, 2.0, "timeout should return promptly, took \(firstElapsed)s")

        // The abandoned `delay 3` script is still sleeping on a worker thread; the gate must
        // already be free for the next caller.
        let secondStarted = Date()
        let second = await bridge.runScriptReturningString("return \"still alive\"", timeout: 3)
        let secondElapsed = Date().timeIntervalSince(secondStarted)
        guard case .value(let text) = second else {
            return XCTFail("Expected .value after a timeout, got \(second)")
        }
        XCTAssertEqual(text, "still alive")
        XCTAssertLessThan(secondElapsed, 2.0, "next script should not wait for the abandoned one, took \(secondElapsed)s")
    }

    func testLateResultFromTimedOutScriptIsIgnored() async {
        let bridge = MusicBridge()

        // Times out at 0.2s, but the script finishes at ~0.5s while a second script is running.
        let first = await bridge.runScriptReturningString("delay 0.5\nreturn \"late\"", timeout: 0.2)
        guard case .timedOut = first else {
            return XCTFail("Expected .timedOut, got \(first)")
        }

        let second = await bridge.runScriptReturningString("delay 0.6\nreturn \"second\"", timeout: 3)
        guard case .value(let text) = second else {
            return XCTFail("Expected .value, got \(second)")
        }
        XCTAssertEqual(text, "second")

        // Let the late completion of the first script drain, then make sure the bridge still works.
        try? await Task.sleep(nanoseconds: 300_000_000)
        let third = await bridge.runScriptReturningString("return \"third\"", timeout: 3)
        guard case .value(let thirdText) = third else {
            return XCTFail("Expected .value, got \(third)")
        }
        XCTAssertEqual(thirdText, "third")
    }

    func testConcurrentCallersAreSerializedAndAllComplete() async {
        let bridge = MusicBridge()

        let started = Date()
        async let slow = bridge.runScriptReturningString("delay 0.5\nreturn \"slow\"", timeout: 5)
        try? await Task.sleep(nanoseconds: 100_000_000)
        async let fast = bridge.runScriptReturningString("return \"fast\"", timeout: 5)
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

    func testBridgeStillUsableAfterRepeatedTimeouts() async {
        let bridge = MusicBridge()
        for _ in 0..<3 {
            let outcome = await bridge.runScriptReturningString("delay 2", timeout: 0.1)
            guard case .timedOut = outcome else {
                return XCTFail("Expected .timedOut, got \(outcome)")
            }
        }
        let outcome = await bridge.runScriptReturningString("return \"recovered\"", timeout: 3)
        guard case .value(let text) = outcome else {
            return XCTFail("Expected .value, got \(outcome)")
        }
        XCTAssertEqual(text, "recovered")
    }

    // MARK: - Live smoke test (read-only, never sends transport commands)

    func testLiveMusicSmoke() async {
        guard MusicBridge.isMusicRunning else {
            print("[MusicBridgeTests] Music is not running — skipping live smoke test.")
            return
        }

        let bridge = MusicBridge()

        let metadataStarted = Date()
        let nowPlaying = await bridge.fetchNowPlaying()
        let metadataElapsed = Date().timeIntervalSince(metadataStarted)
        if let nowPlaying {
            print("[MusicBridgeTests] live nowPlaying: title=\(nowPlaying.title) | artist=\(nowPlaying.artist) | album=\(nowPlaying.album) | albumArtist=\(nowPlaying.albumArtist) | state=\(nowPlaying.state.rawValue) | duration=\(nowPlaying.duration) | position=\(nowPlaying.position) | trackID=\(nowPlaying.trackID) | databaseID=\(nowPlaying.databaseID) | year=\(nowPlaying.year) | elapsed=\(String(format: "%.3f", metadataElapsed))s")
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
