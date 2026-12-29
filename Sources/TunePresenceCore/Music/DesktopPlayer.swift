import Foundation

/// A stable track usually needs only its state, identity and playback clock. Re-read complete
/// metadata on a change, a player notification or a periodic reconciliation.
protocol DesktopPlayer: MusicControlling {
    func samplePosition(for previous: NowPlaying) async -> DesktopSample
}

enum DesktopSample: Equatable, Sendable {
    case unavailable
    case needsMetadata
    case updated(NowPlaying)

    static func parse(
        _ descriptor: NSAppleEventDescriptor, previous: NowPlaying, identity: String, now: Date
    ) -> DesktopSample {
        guard descriptor.descriptorType == typeAEList, descriptor.numberOfItems == 3,
              descriptor.atIndex(1)?.stringValue?.lowercased() == "playing",
              !identity.isEmpty, let sampledID = descriptor.atIndex(2)?.stringValue,
              sampledID == identity || (previous.source == .spotify && SpotifyLink.canonicalURL(sampledID) == identity),
              let elapsed = descriptor.atIndex(3)?.doubleValue, elapsed.isFinite, elapsed >= 0,
              previous.state == .playing else { return .needsMetadata }
        var updated = previous
        updated.position = previous.duration > 0 ? min(previous.duration, elapsed) : elapsed
        updated.sampledAt = now
        return .updated(updated)
    }
}

/// Cache only paused/empty AppleScript results. Invalidate on notifications, commands or
/// preference changes and use a deadline in case the player misses a notification.
struct DesktopProbe {
    private(set) var snapshot: NowPlaying?
    private var nextRead = Date.distantPast
    private var nextMetadataRead = Date.distantPast
    private(set) var revision = 0

    func needsRead(now: Date) -> Bool { now >= nextRead || now.timeIntervalSince(nextRead) < -5 }

    func anchor(now: Date) -> NowPlaying? {
        guard let snapshot, snapshot.state == .playing, snapshot.duration > 0,
              now >= snapshot.sampledAt, now < nextMetadataRead else { return nil }
        return snapshot
    }

    mutating func invalidate() {
        revision &+= 1
        nextRead = .distantPast
        snapshot = nil
    }

    mutating func record(_ result: NowPlaying?, revision expected: Int, now: Date, full: Bool = true) {
        // An event that arrived during the script must still force a read on the next pass.
        guard revision == expected else { return }
        snapshot = result
        if full { nextMetadataRead = now.addingTimeInterval(20) }
        nextRead = result?.state == .playing ? .distantPast : now.addingTimeInterval(5)
    }
}
