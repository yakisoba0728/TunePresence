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

    func testSetupCannotEnableUploadsFromHiddenChoices() async {
        withSuite { defaults in
            let settings = AppSettings(defaults: defaults)
            var draft = SetupChoices()
            draft.options.uploadLocalArtwork = true
            draft.options.useCatalogArtwork = false
            draft.apply(to: settings)
            XCTAssertFalse(settings.presence.uploadLocalArtwork)
            draft.options.useCatalogArtwork = true
            draft.sharing = false
            draft.apply(to: settings)
            XCTAssertFalse(settings.presence.useCatalogArtwork)
            XCTAssertFalse(settings.presence.uploadLocalArtwork)
            draft.sharing = true
            draft.apply(to: settings)
            XCTAssertTrue(settings.presence.uploadLocalArtwork)
        }
    }

    func testAutomaticChecksOnlyRescheduleWhenChanged() async {
        withSuite { defaults in
            let settings = AppSettings(defaults: defaults)
            var count = 0
            settings.onAutomaticCheckChange = { count += 1 }
            settings.checkForUpdatesAutomatically = false
            settings.checkForUpdatesAutomatically = false
            XCTAssertEqual(count, 1)
            XCTAssertFalse(AppSettings(defaults: defaults).checkForUpdatesAutomatically)
            settings.checkForUpdatesAutomatically = true
            XCTAssertEqual(count, 2)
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
