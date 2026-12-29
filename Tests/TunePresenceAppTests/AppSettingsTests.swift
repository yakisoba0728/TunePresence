import XCTest
@testable import TunePresence
import TunePresenceCore

@MainActor
final class AppSettingsTests: XCTestCase {
    private func withSuite(_ check: (UserDefaults) throws -> Void) rethrows {
        let name = "dev.tunepresence.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try check(defaults)
    }

    func testNewInstallDoesNotUploadCovers() async {
        withSuite { defaults in
            let settings = AppSettings(defaults: defaults)
            XCTAssertFalse(settings.hasCompletedOnboarding)
            XCTAssertFalse(settings.presence.uploadLocalArtwork)
            XCTAssertTrue(settings.sharingEnabled)
        }
    }

    func testPrivateModePersistsWithoutChangingPlayerSettings() async {
        withSuite { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.presence.sourceAppleMusic = false
            var events = [Bool]()
            settings.onSharingChange = { events.append($0) }
            settings.sharingEnabled = false
            settings.sharingEnabled = false
            let restored = AppSettings(defaults: defaults)
            XCTAssertEqual(events, [false])
            XCTAssertEqual(restored.presence, settings.presence)
            XCTAssertFalse(restored.sharingEnabled)
            restored.sharingEnabled = true
            XCTAssertTrue(AppSettings(defaults: defaults).sharingEnabled)
        }
    }

    func testExistingUploadPreferenceSurvivesUpgrade() async throws {
        try withSuite { defaults in
            var legacy = PresenceOptions()
            legacy.uploadLocalArtwork = true
            legacy.pollInterval = 2.0
            defaults.set(try JSONEncoder().encode(legacy), forKey: "presenceOptions.v1")
            defaults.set(true, forKey: "hasCompletedOnboarding")
            let settings = AppSettings(defaults: defaults)
            XCTAssertEqual(settings.presence, legacy)
            XCTAssertTrue(settings.hasCompletedOnboarding)
        }
    }
}
