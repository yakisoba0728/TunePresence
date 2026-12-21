import Foundation
import Observation
import ServiceManagement
import TunePresenceCore

/// User-selectable UI language.
enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case system
    case english
    case korean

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
    }

    private let defaults: UserDefaults

    /// Called whenever the presence-related options change.
    @ObservationIgnored var onPresenceChange: ((PresenceOptions) -> Void)?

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

    /// Mirrors `SMAppService.mainApp.status == .enabled`.
    private(set) var launchAtLogin: Bool
    private(set) var launchAtLoginError: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.presence),
           let decoded = try? JSONDecoder().decode(PresenceOptions.self, from: data) {
            var options = decoded
            // Fill in anything missing from older stored versions.
            if options.storefronts.isEmpty { options.storefronts = PresenceOptions().storefronts }
            if options.pollInterval <= 0 { options.pollInterval = 1.0 }
            if options.discordClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                options.discordClientID = PresenceOptions.defaultClientID
            }
            self.presence = options
        } else {
            self.presence = PresenceOptions()
        }
        self.language = AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .system
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.onboarding)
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
