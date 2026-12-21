import AppKit
import Foundation

/// AppleScript-backed bridge to Apple Music (Music.app).
///
/// ## Threading model
/// No script ever runs on the main thread. `NSAppleScript` instances are not thread-safe, so every
/// execution creates a fresh `NSAppleScript(source:)`, uses it entirely on one worker thread and
/// discards it.
///
/// ## Serialization and timeouts
/// Executions are serialized by a gate that lives on a dedicated serial `DispatchQueue`
/// (`stateQueue`). The gate never waits synchronously for `NSAppleScript`: it races the script
/// against a timeout and moves on when either finishes. If Music.app hangs, or a macOS Automation
/// (TCC) prompt is left unanswered, the caller receives a timeout result and the next request is
/// still served on a fresh worker thread. A script that was abandoned this way is ignored when it
/// eventually returns (tracked through a generation token), so a stuck Music.app can never wedge
/// the bridge.
public final class MusicBridge: MusicControlling, @unchecked Sendable {
    // MARK: - Tunables

    /// Swift-side deadline for metadata queries. The AppleScript itself gives up after 4 seconds.
    static let metadataTimeout: TimeInterval = 5
    /// Swift-side deadline for artwork queries. The AppleScript itself gives up after 7 seconds.
    static let artworkTimeout: TimeInterval = 8
    /// Swift-side deadline for transport commands. The AppleScript itself gives up after 3 seconds.
    static let commandTimeout: TimeInterval = 4
    /// Swift-side deadline for AirPlay device queries. The AppleScript itself gives up after 3 seconds.
    static let airPlayTimeout: TimeInterval = 4
    /// Swift-side deadline for seek commands. The AppleScript itself gives up after 3 seconds.
    static let seekTimeout: TimeInterval = 4
    /// Swift-side deadline for the automation-access probe. Generous, because the user may need a
    /// moment to answer the macOS Automation permission prompt it triggers.
    static let accessRequestTimeout: TimeInterval = 32

    /// Artwork larger than this is treated as bogus and ignored.
    static let maxArtworkBytes = 20 * 1024 * 1024

    /// Four-character code of an Apple event descriptor carrying raw data (`'tdta'`).
    private static let typeDataFourCC: DescType = 0x7464_7461

    // MARK: - AppleScript sources

    /// One round trip that returns either `{state}` (stopped / nothing to report) or the 10-field
    /// list `{state, name, artist, album, album artist, duration, position, persistent ID,
    /// database ID, year}`. Every field is read inside its own `try` block with a sane default, so
    /// one missing property (for example `album artist` or `year`) cannot fail the whole query.
    /// Numeric IDs are coerced to text to avoid any 32/64-bit descriptor ambiguity.
    static let metadataScript = """
    with timeout of 4 seconds
        tell application "Music"
            set stateText to (player state as text)
            if stateText is not "playing" and stateText is not "paused" then return {stateText}
            try
                set t to current track
            on error
                return {stateText}
            end try
            set trackName to ""
            set artistName to ""
            set albumName to ""
            set albumArtistName to ""
            set durationValue to 0.0
            set positionValue to 0.0
            set persistentIDValue to ""
            set databaseIDText to "0"
            set yearText to "0"
            try
                set v to name of t
                if v is not missing value then set trackName to (v as text)
            end try
            try
                set v to artist of t
                if v is not missing value then set artistName to (v as text)
            end try
            try
                set v to album of t
                if v is not missing value then set albumName to (v as text)
            end try
            try
                set v to album artist of t
                if v is not missing value then set albumArtistName to (v as text)
            end try
            try
                set durationValue to (duration of t as real)
            end try
            try
                set positionValue to (player position as real)
            end try
            try
                set v to persistent ID of t
                if v is not missing value then set persistentIDValue to (v as text)
            end try
            try
                set databaseIDText to (database ID of t as text)
            end try
            try
                set yearText to (year of t as text)
            end try
            return {stateText, trackName, artistName, albumName, albumArtistName, durationValue, positionValue, persistentIDValue, databaseIDText, yearText}
        end tell
    end timeout
    """

    /// Returns the raw artwork bytes (`'tdta'` descriptor) or `missing value` when there is no
    /// artwork / nothing is loaded / anything goes wrong.
    static let artworkScript = """
    with timeout of 7 seconds
        tell application "Music"
            try
                set stateText to (player state as text)
                if stateText is not "playing" and stateText is not "paused" then return missing value
            on error
                return missing value
            end try
            try
                set t to current track
            on error
                return missing value
            end try
            try
                return raw data of artwork 1 of t
            on error
                return missing value
            end try
        end tell
    end timeout
    """

    static let playPauseScript = """
    with timeout of 3 seconds
        tell application "Music" to playpause
    end timeout
    """

    static let nextTrackScript = """
    with timeout of 3 seconds
        tell application "Music" to next track
    end timeout
    """

    static let previousTrackScript = """
    with timeout of 3 seconds
        tell application "Music" to previous track
    end timeout
    """

    /// Returns the names of AirPlay output devices that are active and are not the Mac itself
    /// (`kind` is not `"computer"`). Every device property is read inside its own `try`, so a
    /// device that disappears mid-query cannot fail the whole list. Returns `{}` when nothing is
    /// active or there are no AirPlay devices.
    static let airPlayDevicesScript = """
    with timeout of 3 seconds
        tell application "Music"
            set out to {}
            repeat with d in (every AirPlay device)
                try
                    if (active of d as boolean) and ((kind of d as text) is not "computer") then
                        set end of out to (name of d as text)
                    end if
                end try
            end repeat
            return out
        end tell
    end timeout
    """

    /// One AirPlay output as reported by Music.app.
    public struct AirPlayDevice: Equatable, Sendable {
        public var name: String
        public var kind: String
        public var isActive: Bool
        public var isAvailable: Bool

        public init(name: String, kind: String, isActive: Bool, isAvailable: Bool) {
            self.name = name
            self.kind = kind
            self.isActive = isActive
            self.isAvailable = isAvailable
        }

        /// The Mac itself is reported as kind "computer".
        public var isComputer: Bool { kind.lowercased() == "computer" }
    }

    /// Lists every AirPlay device Music knows about. Each entry is "name<TAB>kind<TAB>active<TAB>available".
    static let airPlayDeviceListScript = """
    with timeout of 3 seconds
        tell application "Music"
            set out to {}
            repeat with d in (every AirPlay device)
                try
                    set n to (name of d as text)
                    set k to (kind of d as text)
                    set a to "0"
                    if (active of d as boolean) then set a to "1"
                    set v to "0"
                    if (available of d as boolean) then set v to "1"
                    set end of out to (n & tab & k & tab & a & tab & v)
                end try
            end repeat
            return out
        end tell
    end timeout
    """

    /// AppleScript that switches the AirPlay output. `nil` (or an empty name) routes audio back to
    /// the Mac itself by clearing the active AirPlay device set.
    static func selectAirPlayDeviceScript(name: String?) -> String {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return """
            with timeout of 4 seconds
                tell application "Music" to set current AirPlay devices to {}
            end timeout
            """
        }
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return """
        with timeout of 4 seconds
            tell application "Music" to set current AirPlay devices to {AirPlay device "\(escaped)"}
        end timeout
        """
    }

    /// Builds the AppleScript that moves the playback position of the current track.
    ///
    /// `seconds` is clamped (negative and non-finite values become `0`) and formatted with three
    /// decimals using the POSIX locale, so the AppleScript number literal always uses a `.`
    /// decimal separator regardless of the user's locale.
    static func seekScript(seconds: TimeInterval) -> String {
        let formatted = String(
            format: "%.3f",
            locale: Locale(identifier: "en_US_POSIX"),
            arguments: [clampedSeekTime(seconds)]
        )
        return """
        with timeout of 3 seconds
            tell application "Music" to set player position to \(formatted)
        end timeout
        """
    }

    /// Normalizes a requested seek target: negative (including `-0.0`), NaN and infinite values
    /// become `0`. `max(0, -0.0)` would keep the negative zero and format as `-0.000`, hence the
    /// explicit `> 0` check.
    static func clampedSeekTime(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return seconds
    }

    /// Trivial query used only to provoke / verify the Automation permission grant.
    static let accessProbeScript = """
    with timeout of 30 seconds
        tell application "Music" to get player state
    end timeout
    """

    // MARK: - Init

    public init() {}

    // MARK: - Public API

    /// Whether Music.app is currently running. Never launches Music.
    public static var isMusicRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: MusicApp.bundleIdentifier).isEmpty
    }

    /// Reads the current snapshot in a single AppleScript round trip.
    ///
    /// Returns `nil` when Music is not running (checked first, so Music is never launched), when
    /// playback is stopped, when there is no current track, when Automation access is denied
    /// (`-1743`), when Music is unavailable (`-600`) or when the query times out.
    public func fetchNowPlaying() async -> NowPlaying? {
        guard Self.isMusicRunning else { return nil }
        let outcome = await runScript(Self.metadataScript, timeout: Self.metadataTimeout) { descriptor in
            Self.parseNowPlaying(from: descriptor, sampledAt: Date())
        }
        if case .value(let nowPlaying?) = outcome { return nowPlaying }
        return nil
    }

    /// Returns the raw PNG/JPEG bytes of the current track's first artwork, or `nil` when Music is
    /// not running, the track has no artwork, access is denied, the query times out, or the payload
    /// is empty / larger than 20 MB.
    public func fetchArtworkData() async -> Data? {
        guard Self.isMusicRunning else { return nil }
        let outcome = await runScript(Self.artworkScript, timeout: Self.artworkTimeout) { descriptor in
            Self.parseArtworkData(from: descriptor)
        }
        if case .value(let data?) = outcome { return data }
        return nil
    }

    /// Sends a transport command. Fire-and-forget: errors and timeouts are ignored. Does nothing
    /// when Music is not running so a stray command can never launch Music.
    public func send(_ command: PlaybackCommand) async {
        guard Self.isMusicRunning else { return }
        let source: String
        switch command {
        case .playPause: source = Self.playPauseScript
        case .next: source = Self.nextTrackScript
        case .previous: source = Self.previousTrackScript
        }
        _ = await runScript(source, timeout: Self.commandTimeout) { _ in () }
    }

    /// Returns the names of the AirPlay output devices that are currently active and are not the
    /// Mac itself (`kind != "computer"`).
    ///
    /// Returns `[]` when Music is not running (checked first, so Music is never launched), when no
    /// AirPlay device is active, when Automation access is denied (`-1743`), when Music is
    /// unavailable (`-600`), on any AppleScript error, or on timeout.
    public func fetchActiveAirPlayDevices() async -> [String] {
        guard Self.isMusicRunning else { return [] }
        let outcome = await runScript(Self.airPlayDevicesScript, timeout: Self.airPlayTimeout) { descriptor in
            Self.parseActiveAirPlayDevices(from: descriptor)
        }
        if case .value(let names) = outcome { return names }
        return []
    }

    /// Returns every AirPlay output Music reports (including the Mac itself), or `[]` when Music is
    /// not running, access is denied, or the query fails.
    public func fetchAirPlayDevices() async -> [AirPlayDevice] {
        guard Self.isMusicRunning else { return [] }
        let outcome = await runScript(Self.airPlayDeviceListScript, timeout: Self.airPlayTimeout) { descriptor in
            Self.parseAirPlayDevices(from: descriptor)
        }
        if case .value(let devices) = outcome { return devices }
        return []
    }

    /// Switches the AirPlay output to `name` (or back to the Mac when `name` is `nil`).
    /// Returns `true` when Music accepted the command.
    @discardableResult
    public func selectAirPlayDevice(named name: String?) async -> Bool {
        guard Self.isMusicRunning else { return false }
        let outcome = await runScript(Self.selectAirPlayDeviceScript(name: name), timeout: 4) { _ in () }
        if case .value = outcome { return true }
        return false
    }

    /// Parses the "name<TAB>kind<TAB>active<TAB>available" list. Malformed entries are skipped and
    /// duplicate names are collapsed (preferring the active, then an available entry).
    static func parseAirPlayDevices(from descriptor: NSAppleEventDescriptor) -> [AirPlayDevice] {
        guard descriptor.descriptorType == typeAEList else { return [] }
        var devices: [AirPlayDevice] = []
        var indexByName: [String: Int] = [:]
        for index in 1...max(1, descriptor.numberOfItems) where descriptor.numberOfItems > 0 {
            guard let item = descriptor.atIndex(index) else { continue }
            guard item.descriptorType == typeUnicodeText || item.descriptorType == typeUTF8Text else { continue }
            guard let text = item.stringValue else { continue }
            let parts = text.components(separatedBy: "\t")
            guard parts.count >= 4 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let device = AirPlayDevice(name: name, kind: parts[1], isActive: parts[2] == "1", isAvailable: parts[3] == "1")
            if let existingIndex = indexByName[name] {
                let existing = devices[existingIndex]
                if (device.isActive && !existing.isActive) || (device.isActive == existing.isActive && device.isAvailable && !existing.isAvailable) {
                    devices[existingIndex] = device
                }
            } else {
                indexByName[name] = devices.count
                devices.append(device)
            }
        }
        return devices
    }

    /// Moves the playback position of the current track to `time` seconds. Fire-and-forget: errors
    /// and timeouts are ignored. Does nothing when Music is not running so a stray seek can never
    /// launch Music. Negative and non-finite values are clamped to 0.
    public func seek(to time: TimeInterval) async {
        guard Self.isMusicRunning else { return }
        let source = Self.seekScript(seconds: time)
        _ = await runScript(source, timeout: Self.seekTimeout) { _ in () }
    }

    /// Runs a trivial AppleScript against Music to trigger (or verify) the macOS Automation
    /// permission prompt. Returns `true` when the event was allowed, `false` when the user denied
    /// access (`-1743`), Music is unavailable (`-600` / not installed), or the request times out.
    ///
    /// Note: this deliberately does **not** require Music to be running. `tell application "Music"`
    /// may launch Music in order to deliver the event; that is what makes the permission prompt
    /// appear during onboarding. Callers that want to avoid launching Music should check
    /// `isMusicRunning` first.
    public func requestAutomationAccess() async -> Bool {
        let outcome = await runScript(Self.accessProbeScript, timeout: Self.accessRequestTimeout) { _ in true }
        if case .value = outcome { return true }
        return false
    }

    // MARK: - Pure parsing helpers (unit-testable)

    /// The raw fields extracted from the AppleScript list result, before validation.
    struct MusicTrackFields: Equatable, Sendable {
        var state: String = ""
        var title: String = ""
        var artist: String = ""
        var album: String = ""
        var albumArtist: String = ""
        var duration: TimeInterval = 0
        var position: TimeInterval = 0
        var trackID: String = ""
        var databaseID: Int = 0
        var year: Int = 0
    }

    /// Maps Music's `player state` text to a `PlaybackState`.
    /// Returns `nil` for `"stopped"` and unknown values.
    static func playbackState(from rawState: String) -> PlaybackState? {
        switch rawState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "playing", "fast forwarding", "rewinding":
            return .playing
        case "paused":
            return .paused
        default:
            return nil
        }
    }

    /// Reads the AppleScript list result into `MusicTrackFields`.
    ///
    /// Expected shapes:
    /// - `{state}` (1 item) — stopped / no track; returns fields carrying only the state.
    /// - `{state, title, artist, album, albumArtist, duration, position, persistentID,
    ///   databaseID, year}` (10 items).
    ///
    /// Returns `nil` when the descriptor is not such a list.
    static func parseTrackFields(from descriptor: NSAppleEventDescriptor) -> MusicTrackFields? {
        let count = descriptor.numberOfItems
        guard count >= 1, let state = descriptor.atIndex(1)?.stringValue else { return nil }

        var fields = MusicTrackFields(state: state)
        guard count >= 10 else { return fields }

        fields.title = string(at: 2, in: descriptor)
        fields.artist = string(at: 3, in: descriptor)
        fields.album = string(at: 4, in: descriptor)
        fields.albumArtist = string(at: 5, in: descriptor)
        fields.duration = nonNegativeFinite(double(at: 6, in: descriptor))
        fields.position = nonNegativeFinite(double(at: 7, in: descriptor))
        fields.trackID = string(at: 8, in: descriptor)
        fields.databaseID = max(0, int(at: 9, in: descriptor))
        fields.year = max(0, int(at: 10, in: descriptor))
        return fields
    }

    /// Converts parsed fields into a `NowPlaying` snapshot.
    ///
    /// Returns `nil` when playback is stopped/unknown or when the title is empty. Negative or
    /// non-finite numbers are clamped to 0, `position` is clamped to `duration` when a duration is
    /// known, and `albumArtist` / `year` keep their defaults (`""` / `0`) when Music has none.
    static func makeNowPlaying(from fields: MusicTrackFields, sampledAt: Date) -> NowPlaying? {
        guard let state = playbackState(from: fields.state) else { return nil }
        guard !fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let duration = nonNegativeFinite(fields.duration)
        var position = nonNegativeFinite(fields.position)
        if duration > 0 { position = min(position, duration) }

        return NowPlaying(
            title: fields.title,
            artist: fields.artist,
            album: fields.album,
            albumArtist: fields.albumArtist,
            duration: duration,
            position: position,
            state: state,
            trackID: fields.trackID,
            databaseID: max(0, fields.databaseID),
            year: max(0, fields.year),
            sampledAt: sampledAt
        )
    }

    /// Parses the AppleScript metadata descriptor straight into a snapshot.
    static func parseNowPlaying(from descriptor: NSAppleEventDescriptor, sampledAt: Date) -> NowPlaying? {
        guard let fields = parseTrackFields(from: descriptor) else { return nil }
        return makeNowPlaying(from: fields, sampledAt: sampledAt)
    }

    /// Extracts raw artwork bytes from an AppleScript result.
    ///
    /// Only a `'tdta'` descriptor is accepted — `missing value`, strings and lists all yield `nil`.
    /// Empty payloads and payloads larger than `maxBytes` are rejected as well.
    static func parseArtworkData(from descriptor: NSAppleEventDescriptor, maxBytes: Int = MusicBridge.maxArtworkBytes) -> Data? {
        guard descriptor.descriptorType == typeDataFourCC else { return nil }
        let data = descriptor.data
        guard !data.isEmpty, data.count <= maxBytes else { return nil }
        return data
    }

    /// Parses the AirPlay device query result into the list of active device names.
    ///
    /// The AppleScript already filters to active, non-`computer` devices and coerces every name to
    /// text, so the expected shape is a list of strings. Everything else is handled defensively:
    /// non-list descriptors (a bare string, `missing value`, an integer…) and empty lists yield
    /// `[]`; non-string items (numbers, nested lists, `missing value`), blank names and duplicates
    /// are skipped while the original order is preserved.
    static func parseActiveAirPlayDevices(from descriptor: NSAppleEventDescriptor) -> [String] {
        guard descriptor.descriptorType == typeAEList else { return [] }
        let count = descriptor.numberOfItems
        guard count > 0 else { return [] }

        var names: [String] = []
        for index in 1...count {
            guard let item = descriptor.atIndex(index) else { continue }
            // Only genuine text descriptors count as names; numbers, nested lists and
            // `missing value` (typeNull) are malformed entries and are skipped.
            guard item.descriptorType == typeUnicodeText || item.descriptorType == typeUTF8Text else { continue }
            guard let name = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    // MARK: - Descriptor field readers

    private static func string(at index: Int, in list: NSAppleEventDescriptor) -> String {
        guard let item = list.atIndex(index) else { return "" }
        // `missing value` (typeNull) yields nil here and becomes the empty-string default.
        return item.stringValue ?? ""
    }

    private static func double(at index: Int, in list: NSAppleEventDescriptor) -> Double {
        guard let item = list.atIndex(index) else { return 0 }
        let value = item.doubleValue
        return value.isFinite ? value : 0
    }

    private static func int(at index: Int, in list: NSAppleEventDescriptor) -> Int {
        guard let item = list.atIndex(index) else { return 0 }
        if let text = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) {
            if let value = Int(text) { return value }
            if let value = Double(text), value.isFinite { return Int(value) }
        }
        let value = item.doubleValue
        return value.isFinite ? Int(value) : 0
    }

    private static func nonNegativeFinite(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }

    // MARK: - Script execution engine

    /// Result of one AppleScript execution attempt.
    enum ScriptOutcome<T: Sendable>: Sendable {
        case value(T)
        case failed(number: Int, message: String)
        case timedOut
    }

    /// Serial gate state. Only touched on `stateQueue`.
    private let stateQueue = DispatchQueue(label: "com.tunepresence.musicbridge.state")
    /// Runs `NSAppleScript` calls. Concurrent on purpose: a hung call that has already timed out
    /// must not prevent the next (fresh) call from running.
    private let workerQueue = DispatchQueue(
        label: "com.tunepresence.musicbridge.worker",
        qos: .userInitiated,
        attributes: .concurrent
    )
    /// Fires timeout timers.
    private let timerQueue = DispatchQueue(label: "com.tunepresence.musicbridge.timer", qos: .userInitiated)

    // The following three properties are confined to `stateQueue`.
    private var generation: UInt64 = 0
    private var isExecuting = false
    private var pendingStarters: [() -> Void] = []

    /// Runs `source` off the main thread, serialized with every other script of this bridge, and
    /// hands the raw result descriptor to `parse` on the worker thread.
    ///
    /// - Returns: `.value` with the parsed result, `.failed` with the AppleScript error number and
    ///   message, or `.timedOut` when `timeout` elapses first. Never throws, never blocks the caller
    ///   longer than roughly `timeout` plus any time spent queued behind earlier calls.
    func runScript<T: Sendable>(
        _ source: String,
        timeout: TimeInterval,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T
    ) async -> ScriptOutcome<T> {
        await withCheckedContinuation { (continuation: CheckedContinuation<ScriptOutcome<T>, Never>) in
            stateQueue.async {
                self.enqueue(source: source, timeout: timeout, parse: parse, continuation: continuation)
            }
        }
    }

    /// Convenience wrapper used by tests and diagnostics: runs an arbitrary AppleScript and returns
    /// its textual result.
    func runScriptReturningString(_ source: String, timeout: TimeInterval) async -> ScriptOutcome<String> {
        await runScript(source, timeout: timeout) { descriptor in
            descriptor.stringValue ?? ""
        }
    }

    // MARK: Gate (all called on `stateQueue`)

    private func enqueue<T: Sendable>(
        source: String,
        timeout: TimeInterval,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T,
        continuation: CheckedContinuation<ScriptOutcome<T>, Never>
    ) {
        guard isExecuting else {
            beginExecution(source: source, timeout: timeout, parse: parse, continuation: continuation)
            return
        }
        pendingStarters.append { [weak self] in
            guard let self else {
                continuation.resume(returning: .timedOut)
                return
            }
            self.beginExecution(source: source, timeout: timeout, parse: parse, continuation: continuation)
        }
    }

    private func beginExecution<T: Sendable>(
        source: String,
        timeout: TimeInterval,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T,
        continuation: CheckedContinuation<ScriptOutcome<T>, Never>
    ) {
        generation &+= 1
        let token = generation
        isExecuting = true

        // The worker deliberately captures `self` strongly. It keeps the bridge alive until the
        // script returns, so a late result is always routed through `finish`, which drops it when
        // this execution has already timed out (token/generation check). Capturing weakly and
        // resuming the continuation here when `self` was gone would resume a continuation that the
        // timeout timer had already resumed — a fatal "resumed more than once" crash whenever a
        // bridge was released while an abandoned script was still running.
        workerQueue.async {
            let outcome = Self.execute(source: source, parse: parse)
            self.stateQueue.async {
                self.finish(token: token, outcome: outcome, continuation: continuation)
            }
        }

        timerQueue.asyncAfter(deadline: .now() + max(0.01, timeout)) { [weak self] in
            guard let self else { return }
            self.stateQueue.async {
                self.finish(token: token, outcome: .timedOut, continuation: continuation)
            }
        }
    }

    private func finish<T: Sendable>(
        token: UInt64,
        outcome: ScriptOutcome<T>,
        continuation: CheckedContinuation<ScriptOutcome<T>, Never>
    ) {
        // A late result from an execution that already timed out is stale and ignored; the
        // continuation was resumed by the timeout and the gate has moved on (generation changed).
        guard isExecuting, token == generation else { return }
        isExecuting = false
        continuation.resume(returning: outcome)
        if !pendingStarters.isEmpty {
            let startNext = pendingStarters.removeFirst()
            startNext()
        }
    }

    /// Compiles and runs a fresh `NSAppleScript` on the calling worker thread. This is the only
    /// place an `NSAppleScript` is touched, and it never leaves that thread.
    private static func execute<T: Sendable>(
        source: String,
        parse: @Sendable (NSAppleEventDescriptor) -> T
    ) -> ScriptOutcome<T> {
        guard let script = NSAppleScript(source: source) else {
            return .failed(number: -1, message: "Unable to compile AppleScript source.")
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let rawNumber = errorInfo[NSAppleScript.errorNumber]
            let number = (rawNumber as? NSNumber)?.intValue
                ?? (rawNumber as? Int)
                ?? Int((rawNumber as? String) ?? "")
                ?? 0
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? ""
            return .failed(number: number, message: message)
        }
        return .value(parse(descriptor))
    }
}
