import AppKit
import SwiftUI
import TunePresenceCore

@main
struct TunePresenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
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

/// Menu bar icon. Shows a filled note while music is playing.
private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let playing = model.controller.nowPlaying?.state == .playing
        Image(systemName: playing ? "music.note" : "music.note")
            .symbolVariant(playing ? .fill : .none)
            .accessibilityLabel("TunePresence")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var welcomeController: WelcomeWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if SnapshotRenderer.runIfRequested() { return }
        #endif
        let model = AppModel.shared
        model.start()
        if !model.settings.hasCompletedOnboarding {
            presentWelcome(model)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.controller.stop()
        }
    }

    @MainActor
    private func presentWelcome(_ model: AppModel) {
        let controller = WelcomeWindowController(model: model)
        welcomeController = controller
        controller.present()
    }
}
