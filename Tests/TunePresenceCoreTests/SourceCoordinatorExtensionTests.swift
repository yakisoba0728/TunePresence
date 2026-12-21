import XCTest
@testable import TunePresenceCore

/// Tests for the browser-extension listener toggle in `SourceCoordinator` (issue #2).
final class SourceCoordinatorExtensionTests: XCTestCase {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: SourcePreferences
        init(_ value: SourcePreferences) { self.value = value }
        func get() -> SourcePreferences { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ newValue: SourcePreferences) { lock.lock(); value = newValue; lock.unlock() }
    }

    private func waitForStatus(_ bridge: ExtensionBridge, listening: Bool, timeout: TimeInterval = 4) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            switch bridge.currentStatus {
            case .listening where listening: return true
            case .stopped where !listening: return true
            default: break
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    func testListenerStopsAndRestartsWithTheSetting() async throws {
        let port: UInt16 = 47431
        // Only the browser extension is enabled, so no AppleScript or MediaRemote calls are made.
        let preferences = SourcePreferences(appleMusic: false, spotify: false, tidal: false, youtubeMusic: true, otherApps: false, browserExtension: true)
        let box = Box(preferences)
        let coordinator = SourceCoordinator(preferencesProvider: { box.get() }, extensionPort: port)
        defer { coordinator.extensionBridge.stop() }

        let started = await waitForStatus(coordinator.extensionBridge, listening: true)
        XCTAssertTrue(started, "listener should start with the coordinator")

        // Deliver an update while the listener is on.
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/now-playing")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-TunePresence")
        request.httpBody = Data(#"{"source":"youtube-music","title":"Ditto","artist":"NewJeans","duration":214,"position":10,"state":"playing"}"#.utf8)
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)

        let playing = await coordinator.fetchNowPlaying()
        XCTAssertEqual(playing?.title, "Ditto")
        XCTAssertEqual(playing?.source, .youtubeMusic)

        // Turn the listener off: the next poll closes the port and ignores the cached snapshot.
        var disabled = preferences
        disabled.browserExtension = false
        box.set(disabled)
        let whileDisabled = await coordinator.fetchNowPlaying()
        XCTAssertNil(whileDisabled, "Snapshots from the extension must be ignored while the listener is off")
        let stopped = await waitForStatus(coordinator.extensionBridge, listening: false)
        XCTAssertTrue(stopped, "listener should stop when disabled")

        // Turn it back on: the port reopens and new updates are accepted again.
        box.set(preferences)
        _ = await coordinator.fetchNowPlaying()
        let restarted = await waitForStatus(coordinator.extensionBridge, listening: true)
        XCTAssertTrue(restarted, "listener should restart when re-enabled")
    }

    func testCoordinatorDoesNotStartListenerWhenDisabledAtInit() async {
        let preferences = SourcePreferences(appleMusic: false, spotify: false, tidal: false, youtubeMusic: true, otherApps: false, browserExtension: false)
        let coordinator = SourceCoordinator(preferencesProvider: { preferences }, extensionPort: 47432, startExtensionListener: false)
        defer { coordinator.extensionBridge.stop() }
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(coordinator.extensionBridge.currentStatus, .stopped)
        let snapshot = await coordinator.fetchNowPlaying()
        XCTAssertNil(snapshot)
        XCTAssertEqual(coordinator.extensionBridge.currentStatus, .stopped)
    }
}
