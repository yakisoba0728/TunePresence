#if DEBUG
import AppKit
import SwiftUI
import TunePresenceCore

/// Offline AppKit regression check: .build/debug/TunePresence --snapshot <dir> player-checks
/// Exercise the SwiftUI controls through their native host, never through global input.
@MainActor
enum DebugPlayerChecks {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    @MainActor
    private final class Player: MusicControlling {
        var item: NowPlaying?
        var commands: [PlaybackCommand] = []
        var seeks: [TimeInterval] = []
        var holdNextRead = false
        var localCover: Data?
        var coverReads = 0
        private(set) var pending: CheckedContinuation<Void, Never>?

        func fetchNowPlaying() async -> NowPlaying? {
            if holdNextRead {
                holdNextRead = false
                await withCheckedContinuation { pending = $0 }
            }
            return item
        }
        func releaseRead() {
            pending?.resume()
            pending = nil
        }
        func fetchArtworkData() async -> Data? { nil }
        func fetchLocalArtworkData(for trackKey: String) async -> Data? {
            guard item?.trackKey == trackKey, let localCover else { return nil }
            coverReads += 1
            return localCover
        }
        func send(_ command: PlaybackCommand) async { commands.append(command) }
        func seek(to time: TimeInterval) async { seeks.append(time) }
    }

    static func run(defaults: UserDefaults, track: NowPlaying, cover: Data) async throws {
        guard let screen = NSScreen.main else { throw Failure("A macOS window session is required") }
        guard defaults !== UserDefaults.standard else { throw Failure("Expected isolated snapshot preferences") }
        let settings = AppSettings(defaults: defaults)
        settings.hasCompletedOnboarding = true
        settings.sharingEnabled = true
        let player = Player()
        player.item = track
        let model = AppModel(
            settings: settings, music: player, catalog: DemoCatalog(result: nil),
            uploader: DemoUploader(), discordClient: DemoDiscord(),
            musicRunning: { true }, discordRunning: { true }
        )
        model.start()
        defer {
            player.releaseRead()
            model.controller.stop()
        }

        // A tiny overlap with the screen exercises real occlusion changes. No
        // activation, key-window changes, mouse capture or physical key presses.
        let hosting = NSHostingView(rootView: PopoverView().environment(model))
        hosting.layoutSubtreeIfNeeded()
        let edge = NSPoint(x: screen.visibleFrame.maxX - 6, y: screen.visibleFrame.minY)
        let panel = NSPanel(
            contentRect: NSRect(origin: edge, size: hosting.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.01
        panel.contentView = hosting
        panel.orderFrontRegardless()
        defer { panel.close() }
        try await wait("Player did not become visible with a native seek slider") {
            model.isPanelVisible && find(NSSlider.self, in: hosting) != nil
        }

        let shortcuts: [(String, UInt16, NSEvent.ModifierFlags, PlaybackCommand)] = [
            (" ", 49, [], .playPause), ("\u{F702}", 123, .command, .previous), ("\u{F703}", 124, .command, .next),
        ]
        func sendKey(_ text: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags) throws -> Bool {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
            ) else { throw Failure("Could not create a local key event") }
            return panel.performKeyEquivalent(with: event)
        }

        for (text, code, modifiers, command) in shortcuts {
            // SwiftUI registers key equivalents after attaching the native controls.
            try await wait("Unhandled shortcut for \(command)") { try sendKey(text, code, modifiers) }
            try await wait("Expected \(command)") { player.commands.last == command }
        }
        guard let slider = find(NSSlider.self, in: hosting) else { throw Failure("Missing native seek slider") }
        slider.doubleValue = slider.minValue + (slider.maxValue - slider.minValue) * 0.8
        guard slider.sendAction(slider.action, to: slider.target) else { throw Failure("Slider action failed") }
        try await wait("No seek command") { !player.seeks.isEmpty }
        guard abs(player.seeks[0] - track.duration * 0.8) < 0.01 else { throw Failure("Incorrect seek position") }

        // Change the track with the window closed, without sending a notification.
        // Hold the returning sample so even a single stale interactive frame is observable.
        panel.orderOut(nil)
        try await wait("Hidden player stayed active") { !model.isPanelVisible }
        var next = track
        next.trackID = "changed-while-hidden"
        next.title = "Fresh track"
        player.item = next
        player.holdNextRead = true
        panel.orderFrontRegardless()
        try await wait("Opening did not initiate a fresh read") {
            model.isPanelVisible && player.pending != nil
        }
        hosting.layoutSubtreeIfNeeded()
        guard !model.controller.isPanelSnapshotReady, model.controller.nowPlaying?.trackKey == track.trackKey,
              find(NSSlider.self, in: hosting) == nil else { throw Failure("Exposed stale player during reopen") }
        for (text, code, modifiers, command) in shortcuts {
            if try sendKey(text, code, modifiers) { throw Failure("Stale player accepted \(command)") }
        }
        player.releaseRead()
        try await wait("Fresh track did not restore controls") {
            model.controller.isPanelSnapshotReady && model.controller.nowPlaying?.trackKey == next.trackKey
                && find(NSSlider.self, in: hosting) != nil
        }

        var web = track
        web.trackID = "read-only"
        web.source = .youtubeMusic
        web.isControllable = false
        player.item = web
        await model.controller.refresh()
        try await wait("Read-only player still has a seek slider") {
            model.isPanelVisible && model.controller.nowPlaying?.trackKey == web.trackKey
                && find(NSSlider.self, in: hosting) == nil
        }
        for (text, code, modifiers, command) in shortcuts {
            if try sendKey(text, code, modifiers) { throw Failure("Read-only player accepted \(command)") }
        }

        panel.orderOut(nil)
        try await wait("Hidden player stayed active") { !model.isPanelVisible }
        player.item = track
        player.localCover = cover
        await model.controller.refresh()
        try await wait("Missing local cover for a track reported while hidden") {
            model.artworkStore.image(for: track) != nil
        }
        let prepared = model.artworkStore.image(for: track)
        panel.orderFrontRegardless()
        try await wait("Reopened player did not restore controls") {
            model.isPanelVisible && find(NSSlider.self, in: hosting) != nil
        }
        guard player.coverReads == 1, prepared === model.artworkStore.image(for: model.controller.nowPlaying)
        else { throw Failure("Reopening discarded or reloaded the prepared cover") }
        guard player.commands == shortcuts.map({ $0.3 }), player.seeks.count == 1 else {
            throw Failure("Unexpected duplicate transport or seek command")
        }
        print("Player checks passed: shortcuts, seek, read-only controls, fresh track and prepared cover after reopen")
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }

    private static func wait(_ message: String, until condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while try !condition() {
            guard ContinuousClock.now < deadline else { throw Failure(message) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
#endif
