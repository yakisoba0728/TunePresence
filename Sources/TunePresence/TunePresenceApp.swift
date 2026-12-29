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
            if model.settings.hasCompletedOnboarding {
                SettingsView()
                    .environment(model)
            }
        }
    }
}

/// Observe coarse playback state so progress samples never invalidate the status item.
private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    private static let record: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarTemplate@2x", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    var body: some View {
        let sharing = model.settings.sharingEnabled
        Group {
            if !sharing {
                Image(systemName: "eye.slash")
            } else if model.controller.isPlaying {
                if let record = Self.record { Image(nsImage: record) }
                else { Image(systemName: "music.note") }
            } else {
                Image(systemName: "music.note.list")
            }
        }
        .accessibilityLabel(sharing ? "TunePresence" : "TunePresence, " + model.l10n.t("sharing.private"))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var welcomeController: WelcomeWindowController?
    private var mainWindowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if SnapshotRenderer.runIfRequested() { return }
        #endif
        if let command = AutomationRequest.parse(Array(CommandLine.arguments.dropFirst())) {
            Self.runAutomation(command)
            return
        }
        let model = AppModel.shared
        model.onShowMainWindow = { [weak self] in self?.showMainWindow() }
        model.settings.onMenuBarModeChange = { [weak self] mode in self?.applyMenuBarMode(mode, initial: false) }

        guard model.settings.hasCompletedOnboarding else {
            presentWelcome(model)
            return
        }
        beginPlayback(model)
    }

    @MainActor
    private func beginPlayback(_ model: AppModel) {
        applyMenuBarMode(model.settings.menuBarMode, initial: true)
        model.start()
        #if DEBUG
        if CommandLine.arguments.contains("--show-window") { showMainWindow() }
        #endif
    }

    @MainActor
    private static func runAutomation(_ command: AutomationRequest) {
        switch command {
        case .invalidUsage:
            failAutomation("Usage: TunePresence --set-login-item on|off  OR  TunePresence --install-update", code: 64)
        case .setLoginItem(let enable):
            let loginItem = LaunchAtLogin()
            if let failure = loginItem.setEnabled(enable) {
                failAutomation("Login item change failed: \(failure)")
            }
            let state = loginItem.isEnabled ? "enabled" : "disabled"
            print("TunePresence login item: \(state) (\(loginItem.mechanism))")
            exit(0)
        case .installUpdate:
            guard !UpdateInstaller.isHomebrewInstall else {
                failAutomation(UpdateInstallError.homebrewManaged.localizedDescription)
            }
            guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  Bundle.main.bundleURL.pathExtension == "app" else {
                failAutomation("Run --install-update from an installed TunePresence.app bundle.")
            }
            Task { @MainActor in
                switch await UpdateChecker().check(currentVersion: current) {
                case .upToDate:
                    print("TunePresence is up to date (\(current)).")
                    exit(0)
                case .failed(let message):
                    failAutomation("Update check failed: \(message)")
                case .available(let release):
                    do {
                        try await UpdateInstaller.install(release: release)
                        print("TunePresence \(release.version) installed and relaunched.")
                        exit(0)
                    } catch {
                        failAutomation(error.localizedDescription)
                    }
                }
            }
        }
    }

    private static func failAutomation(_ message: String, code: Int32 = 1) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Reopening the app (Dock icon click, Spotlight, Finder) shows the now-playing window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if AppModel.shared.settings.hasCompletedOnboarding {
                showMainWindow()
            } else {
                welcomeController?.present()
            }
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
        let controller = WelcomeWindowController(model: model) { [weak self] in
            self?.beginPlayback(model)
            self?.welcomeController = nil
        }
        welcomeController = controller
        controller.present()
    }
}
