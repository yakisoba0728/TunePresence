import AppKit
import SwiftUI
import TunePresenceCore
import TunePresenceL10n

@main
struct TunePresenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra(isInserted: Binding(get: { model.isMenuBarIconVisible }, set: { _ in })) {
            PopoverView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// Menu bar icon. Filled while music is playing.
private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let playing = model.controller.nowPlaying?.state == .playing
        Image(systemName: "music.note")
            .symbolVariant(playing ? .fill : .none)
            .accessibilityLabel("TunePresence")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var welcomeController: WelcomeWindowController?
    private var mainWindowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if SnapshotRenderer.runIfRequested() { return }
        #endif
        // Automation helper: `TunePresence --set-login-item on|off` updates the login item and exits.
        // Handy for dotfiles and scripted setups.
        if let index = CommandLine.arguments.firstIndex(of: "--set-login-item"),
           index + 1 < CommandLine.arguments.count {
            let requested = CommandLine.arguments[index + 1].lowercased()
            let enable = ["on", "enable", "enabled", "true", "1", "yes"].contains(requested)
            let loginItem = LaunchAtLogin()
            let failure = loginItem.setEnabled(enable)
            let state = loginItem.isEnabled ? "enabled" : "disabled"
            print("TunePresence login item: \(state) (\(loginItem.mechanism))" + (failure.map { " — \($0)" } ?? ""))
            exit(failure == nil ? 0 : 1)
        }
        // Automation helper: `TunePresence --install-update` downloads and installs the latest GitHub
        // release into this bundle and relaunches it (meant to be run while the app is closed).
        if CommandLine.arguments.contains("--install-update") {
            Task { @MainActor in
                let info = Bundle.main.infoDictionary
                let current = (info?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
                let result = await UpdateChecker().check(currentVersion: current)
                guard case .available(let release) = result else {
                    print("TunePresence is up to date (\(current)).")
                    exit(0)
                }
                do {
                    try await UpdateInstaller.install(release: release)
                    print("TunePresence \(release.version) installed; relaunching.")
                    exit(0)
                } catch {
                    print("Update failed: \(error.localizedDescription)")
                    exit(1)
                }
            }
            return
        }
        let model = AppModel.shared
        model.onShowMainWindow = { [weak self] in self?.showMainWindow() }
        model.settings.onMenuBarModeChange = { [weak self] mode in self?.applyMenuBarMode(mode, initial: false) }

        applyMenuBarMode(model.settings.menuBarMode, initial: true)
        model.start()
        model.startUpdateChecks()

        #if DEBUG
        if CommandLine.arguments.contains("--show-window") {
            showMainWindow()
        }
        #endif

        if !model.settings.hasCompletedOnboarding {
            presentWelcome(model)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Reopening the app (Dock icon click, Spotlight, Finder) shows the now-playing window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            showMainWindow()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.controller.stop()
        }
    }

    /// Shows or hides the Dock icon depending on the menu bar icon mode.
    @MainActor
    private func applyMenuBarMode(_ mode: MenuBarIconMode, initial: Bool) {
        if mode == .hidden {
            NSApp.setActivationPolicy(.regular)
            if !initial {
                showMainWindow()
            }
        } else {
            mainWindowController?.close()
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @MainActor
    private func showMainWindow() {
        let model = AppModel.shared
        if mainWindowController == nil {
            mainWindowController = MainWindowController(model: model)
        }
        mainWindowController?.present()
    }

    @MainActor
    private func presentWelcome(_ model: AppModel) {
        let controller = WelcomeWindowController(model: model)
        welcomeController = controller
        controller.present()
    }
}
