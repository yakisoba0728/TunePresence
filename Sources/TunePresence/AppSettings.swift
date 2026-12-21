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
    }

    private let defaults: UserDefaults

    /// Called whenever the presence-related options change.
    @ObservationIgnored var onPresenceChange: ((PresenceOptions) -> Void)?
    /// Called whenever the menu bar icon mode changes.
    @ObservationIgnored var onMenuBarModeChange: ((MenuBarIconMode) -> Void)?

    /// Discord presence options. Persisted as JSON on every change.
    var presence: PresenceOptions {
        didSet {
            guard presence != oldValue else { return }
            persistPresence()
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

    /// Mirrors `SMAppService.mainApp.status == .enabled`.
    private(set) var launchAtLogin: Bool
    private(set) var launchAtLoginError: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.presence),
           let decoded = try? JSONDecoder().decode(PresenceOptions.self, from: data) {
            self.presence = decoded
        } else {
            self.presence = PresenceOptions()
        }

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
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func persistPresence() {
        if let data = try? JSONEncoder().encode(presence) {
            defaults.set(data, forKey: Keys.presence)
        }
    }

    /// Registers or unregisters the main app as a login item.
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var l10n: L10n { L10n(language: language) }
}
