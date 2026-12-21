import AppKit
import Foundation
import os

/// Reads (and controls) the system-wide "Now Playing" session through the private MediaRemote
/// framework. This is what powers Control Center's now-playing widget, so it covers Tidal, other
/// desktop players and browsers without per-app scripting.
///
/// MediaRemote is loaded dynamically with `dlopen`; when the framework or a symbol is unavailable
/// the bridge simply reports `isAvailable == false` and returns `nil` everywhere.
public final class MediaRemoteBridge: MusicControlling, @unchecked Sendable {
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    private typealias GetPIDFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void
    private typealias SendCommandFn = @convention(c) (UInt32, CFDictionary?) -> Bool
    private typealias SetElapsedFn = @convention(c) (Double) -> Bool

    /// MediaRemote command codes (from MediaRemote.h).
    enum Command: UInt32 {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    // Keys used in the now-playing info dictionary.
    static let keyTitle = "kMRMediaRemoteNowPlayingInfoTitle"
    static let keyArtist = "kMRMediaRemoteNowPlayingInfoArtist"
    static let keyAlbum = "kMRMediaRemoteNowPlayingInfoAlbum"
    static let keyDuration = "kMRMediaRemoteNowPlayingInfoDuration"
    static let keyElapsed = "kMRMediaRemoteNowPlayingInfoElapsedTime"
    static let keyRate = "kMRMediaRemoteNowPlayingInfoPlaybackRate"
    static let keyTimestamp = "kMRMediaRemoteNowPlayingInfoTimestamp"
    static let keyArtworkData = "kMRMediaRemoteNowPlayingInfoArtworkData"
    static let keyArtworkIdentifier = "kMRMediaRemoteNowPlayingInfoArtworkIdentifier"
    static let keyUniqueIdentifier = "kMRMediaRemoteNowPlayingInfoUniqueIdentifier"

    private static let frameworkPath = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"

    private let queue = DispatchQueue(label: "com.tunepresence.mediaremote", qos: .userInitiated)
    private let lock = NSLock()
    private let getInfo: GetInfoFn?
    private let getPID: GetPIDFn?
    private let sendCommand: SendCommandFn?
    private let setElapsed: SetElapsedFn?
    private var lastInfo: [String: Any]?
    private let logger = Logger(subsystem: "dev.tunepresence.app", category: "mediaremote")

    /// Whether the MediaRemote framework could be loaded with the required symbols.
    public let isAvailable: Bool

    public init() {
        let handle = dlopen(Self.frameworkPath, RTLD_NOW)
        if let handle, let infoSymbol = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") {
            self.getInfo = unsafeBitCast(infoSymbol, to: GetInfoFn.self)
            if let pidSymbol = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID") {
                self.getPID = unsafeBitCast(pidSymbol, to: GetPIDFn.self)
            } else {
                self.getPID = nil
            }
            if let sendSymbol = dlsym(handle, "MRMediaRemoteSendCommand") {
                self.sendCommand = unsafeBitCast(sendSymbol, to: SendCommandFn.self)
            } else {
                self.sendCommand = nil
            }
            if let elapsedSymbol = dlsym(handle, "MRMediaRemoteSetElapsedTime") {
                self.setElapsed = unsafeBitCast(elapsedSymbol, to: SetElapsedFn.self)
            } else {
                self.setElapsed = nil
            }
            self.isAvailable = true
        } else {
            self.getInfo = nil
            self.getPID = nil
            self.sendCommand = nil
            self.setElapsed = nil
            self.isAvailable = false
        }
    }

    // MARK: MusicControlling

    public func fetchNowPlaying() async -> NowPlaying? {
        guard isAvailable else { return nil }
        guard let info = await fetchInfo() else { return nil }
        let pid = await fetchPID()
        let now = Date()
        guard let snapshot = Self.parse(info: info, pid: pid, now: now) else { return nil }
        lock.lock()
        lastInfo = info
        lock.unlock()
        return snapshot
    }

    public func fetchArtworkData() async -> Data? {
        guard isAvailable else { return nil }
        if lastInfo == nil { _ = await fetchNowPlaying() }
        lock.lock()
        let info = lastInfo
        lock.unlock()
        guard let info else { return nil }
        if let data = info[Self.keyArtworkData] as? Data, !data.isEmpty, data.count <= 8 * 1024 * 1024 {
            return data
        }
        guard let raw = info[Self.keyArtworkIdentifier] as? String else { return nil }
        return await SafeImageDownloader.data(from: raw, maxBytes: 8 * 1024 * 1024)
    }

    public func send(_ command: PlaybackCommand) async {
        guard let sendCommand else { return }
        let mapped: Command
        switch command {
        case .playPause: mapped = .togglePlayPause
        case .next: mapped = .nextTrack
        case .previous: mapped = .previousTrack
        }
        _ = sendCommand(mapped.rawValue, nil)
    }

    public func seek(to time: TimeInterval) async {
        guard let setElapsed else { return }
        let clamped = time.isFinite && time > 0 ? time : 0
        _ = setElapsed(clamped)
    }

    // MARK: MediaRemote calls

    private func fetchInfo() async -> [String: Any]? {
        guard let getInfo else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<[String: Any]?, Never>) in
            let gate = OnceGate<[String: Any]?>(continuation)
            getInfo(queue) { dictionary in
                gate.resume(dictionary as? [String: Any])
            }
            queue.asyncAfter(deadline: .now() + 1.5) { gate.resume(nil) }
        }
    }

    private func fetchPID() async -> Int32? {
        guard let getPID else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Int32?, Never>) in
            let gate = OnceGate<Int32?>(continuation)
            getPID(queue) { pid in
                gate.resume(pid > 0 ? pid : nil)
            }
            queue.asyncAfter(deadline: .now() + 0.8) { gate.resume(nil) }
        }
    }

    // MARK: Parsing (pure, unit-testable)

    static func parse(info: [String: Any], pid: Int32?, now: Date) -> NowPlaying? {
        let title = (info[keyTitle] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        let artist = info[keyArtist] as? String ?? ""
        let album = info[keyAlbum] as? String ?? ""
        let duration = max(0, (info[keyDuration] as? NSNumber)?.doubleValue ?? 0)
        let elapsed = max(0, (info[keyElapsed] as? NSNumber)?.doubleValue ?? 0)
        let rate = (info[keyRate] as? NSNumber)?.doubleValue ?? 0
        let isPlaying = rate > 0
        var position = elapsed
        if isPlaying, let timestamp = info[keyTimestamp] as? Date {
            position = elapsed + max(0, now.timeIntervalSince(timestamp)) * rate
        }
        if duration > 0 { position = min(position, duration) }

        let artworkURL = SafeURL.validate(info[keyArtworkIdentifier] as? String)
        let unique = (info[keyUniqueIdentifier] as? NSNumber)?.stringValue ?? (info[keyUniqueIdentifier] as? String)
        let trackID = unique.flatMap { $0.isEmpty ? nil : $0 } ?? "\(title)|\(artist)|\(album)"

        var sourceKind = MediaSourceKind.system
        var sourceName: String?
        if let pid {
            let app = NSRunningApplication(processIdentifier: pid)
            sourceKind = MediaSourceKind.from(bundleIdentifier: app?.bundleIdentifier, appName: app?.localizedName)
            sourceName = displayName(for: app, kind: sourceKind)
        }

        return NowPlaying(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            position: position,
            state: isPlaying ? .playing : .paused,
            trackID: trackID,
            sampledAt: now,
            source: sourceKind,
            sourceName: sourceName,
            artworkURL: artworkURL,
            sourceURL: nil,
            isControllable: true
        )
    }

    /// Stable English display names for well-known players, falling back to the localized app name.
    static func displayName(for app: NSRunningApplication?, kind: MediaSourceKind) -> String? {
        guard let app else { return nil }
        switch app.bundleIdentifier?.lowercased() ?? "" {
        case "com.apple.music": return "Apple Music"
        case "com.spotify.client": return "Spotify"
        case let bundle where bundle.hasPrefix("com.tidal"): return "Tidal"
        case "com.google.chrome": return "Google Chrome"
        case "com.brave.browser": return "Brave"
        case "com.microsoft.edgemac": return "Microsoft Edge"
        case "company.thebrowser.browser": return "Arc"
        case "com.apple.safari": return "Safari"
        case "org.mozilla.firefox": return "Firefox"
        default: return app.localizedName
        }
    }
}
