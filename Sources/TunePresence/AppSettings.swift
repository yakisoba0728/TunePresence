import Foundation
import Observation
import ServiceManagement
import TunePresenceCore
import TunePresenceL10n

/// How the menu bar icon behaves.
enum MenuBarIconMode: String, CaseIterable, Codable, Identifiable {
    case always
    case whilePlaying
    case hidden

    var id: String { rawValue }
}

/// Persistent app preferences backed by `UserDefaults`.
@MainActor
@Observable
final class AppSettings {
    private enum Keys {
        static let presence = "presenceOptions.v1"
        static let language = "language"
        static let onboarding = "hasCompletedOnboarding"
        static let menuBarMode = "menuBarIconMode"
        static let sharing = "sharingEnabled"
        static let autoUpdateCheck = "checkForUpdatesAutomatically"
        static let preloadAppleMusicArtwork = "preloadAppleMusicArtwork"
    }

    private let defaults: UserDefaults
    private let usesSystemServices: Bool
    private static let imgbbAccount = "imgbb-api-key"
    @ObservationIgnored private let loginItem = LaunchAtLogin()

    /// Called whenever the presence-related options change.
    @ObservationIgnored var onPresenceChange: ((PresenceOptions) -> Void)?
    /// Called whenever the menu bar icon mode changes.
    @ObservationIgnored var onMenuBarModeChange: ((MenuBarIconMode) -> Void)?

    @ObservationIgnored var onAutomaticCheckChange: (() -> Void)?
    @ObservationIgnored var onSharingChange: ((Bool) -> Void)?
    @ObservationIgnored var onArtworkPreloadChange: (() -> Void)?

    /// Independent of playback. A paused session stays paused across quits and updates.
    var sharingEnabled: Bool {
        didSet {
            guard sharingEnabled != oldValue else { return }
            defaults.set(sharingEnabled, forKey: Keys.sharing)
            onSharingChange?(sharingEnabled)
        }
    }

    /// Discord presence options. Persisted as JSON on every change.
    var presence: PresenceOptions {
        didSet {
            guard presence != oldValue else { return }
            persistPresence(keyChanged: oldValue.imgbbAPIKey != presence.imgbbAPIKey)
            onPresenceChange?(presence)
        }
    }

    var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            defaults.set(language.rawValue, forKey: Keys.language)
        }
    }

    var hasCompletedOnboarding: Bool {
        didSet {
            guard hasCompletedOnboarding != oldValue else { return }
            defaults.set(hasCompletedOnboarding, forKey: Keys.onboarding)
        }
    }

    /// Controls whether the menu bar icon is shown (always, only while playing, or hidden).
    var menuBarMode: MenuBarIconMode {
        didSet {
            guard menuBarMode != oldValue else { return }
            defaults.set(menuBarMode.rawValue, forKey: Keys.menuBarMode)
            onMenuBarModeChange?(menuBarMode)
        }
    }

    /// Whether TunePresence checks GitHub Releases for a newer version at launch and periodically.
    var checkForUpdatesAutomatically: Bool {
        didSet {
            guard checkForUpdatesAutomatically != oldValue else { return }
            defaults.set(checkForUpdatesAutomatically, forKey: Keys.autoUpdateCheck)
            onAutomaticCheckChange?()
        }
    }

    /// Download a catalog match from Apple while the player is hidden. Local covers are independent.
    var preloadAppleMusicArtwork: Bool {
        didSet {
            guard preloadAppleMusicArtwork != oldValue else { return }
            defaults.set(preloadAppleMusicArtwork, forKey: Keys.preloadAppleMusicArtwork)
            onArtworkPreloadChange?()
        }
    }

    var canPreloadAppleMusicArtwork: Bool {
        sharingEnabled && presence.sourceAppleMusic && presence.useCatalogArtwork
    }

    /// Mirrors `SMAppService.mainApp.status == .enabled`.
    private(set) var launchAtLogin: Bool
    private(set) var launchAtLoginError: String?

    /// Explicit suites are isolated from the real Keychain and login items (tests and snapshots).
    init(defaults suite: UserDefaults? = nil) {
        let defaults = suite ?? .standard
        self.usesSystemServices = suite == nil
        self.defaults = defaults
        self.sharingEnabled = (defaults.object(forKey: Keys.sharing) as? Bool) ?? true
        self.preloadAppleMusicArtwork = defaults.bool(forKey: Keys.preloadAppleMusicArtwork)
        var loaded: PresenceOptions
        if let data = defaults.data(forKey: Keys.presence),
           let decoded = try? JSONDecoder().decode(PresenceOptions.self, from: data) {
            loaded = decoded
        } else {
            loaded = PresenceOptions()
        }
        if usesSystemServices, !loaded.imgbbAPIKey.isEmpty {
            // Migrate a key that older versions stored inside the UserDefaults JSON blob.
            Keychain.set(loaded.imgbbAPIKey, account: Self.imgbbAccount)
            loaded.imgbbAPIKey = ""
            if let data = try? JSONEncoder().encode(loaded) {
                defaults.set(data, forKey: Keys.presence)
            }
        }
        loaded.imgbbAPIKey = usesSystemServices ? (Keychain.get(account: Self.imgbbAccount) ?? "") : ""
        self.presence = loaded

        let storedLanguage = defaults.string(forKey: Keys.language) ?? ""
        if let language = AppLanguage(rawValue: storedLanguage) {
            self.language = language
        } else {
            // Migrate values stored by versions that used case names ("korean", "english", "system").
            switch storedLanguage {
            case "korean": self.language = .korean
            case "english": self.language = .english
            default: self.language = .system
            }
        }

        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.onboarding)
        self.menuBarMode = MenuBarIconMode(rawValue: defaults.string(forKey: Keys.menuBarMode) ?? "") ?? .always
        if defaults.object(forKey: Keys.autoUpdateCheck) == nil {
            self.checkForUpdatesAutomatically = true
        } else {
            self.checkForUpdatesAutomatically = defaults.bool(forKey: Keys.autoUpdateCheck)
        }
        self.launchAtLogin = usesSystemServices && loginItem.isEnabled
    }

    private func persistPresence(keyChanged: Bool) {
        // The ImgBB key lives in the Keychain, never in the preferences JSON.
        var storable = presence
        let key = storable.imgbbAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if usesSystemServices && keyChanged {
            if key.isEmpty {
                Keychain.delete(account: Self.imgbbAccount)
            } else {
                Keychain.set(key, account: Self.imgbbAccount)
            }
        }
        storable.imgbbAPIKey = ""
        if let data = try? JSONEncoder().encode(storable) {
            defaults.set(data, forKey: Keys.presence)
        }
    }

    /// Registers or unregisters TunePresence as a login item.
    func setLaunchAtLogin(_ enabled: Bool) {
        guard usesSystemServices else { launchAtLogin = enabled; return }
        launchAtLoginError = loginItem.setEnabled(enabled)
        launchAtLogin = loginItem.isEnabled
    }

    func refreshLaunchAtLoginStatus() {
        guard usesSystemServices else { return }
        launchAtLogin = loginItem.isEnabled
    }

    /// How the login item is implemented ("SMAppService", "LaunchAgent" or "none").
    var launchAtLoginMechanism: String { usesSystemServices ? loginItem.mechanism : "none" }

    var l10n: L10n { L10n(language: language) }
}
