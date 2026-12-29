import AppKit
import SwiftUI
import TunePresenceCore

/// Hosts `WelcomeView` in a standalone window for first launch.
@MainActor
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "TunePresence"
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(red: 0.06, green: 0.05, blue: 0.12, alpha: 1)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        // The root view needs `self` so its finish action can close the window.
        let finishAction: () -> Void = { [weak self] in self?.finish() }
        window.contentView = NSHostingView(rootView: WelcomeView(onFinish: finishAction).environment(model))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        model.settings.hasCompletedOnboarding = true
        close()
    }

    func windowWillClose(_ notification: Notification) {
        // Closing the welcome window manually also counts as completing onboarding.
        model.settings.hasCompletedOnboarding = true
    }
}

/// A regular window that shows the now-playing panel. Used when the menu bar icon is hidden
/// (Dock icon mode) or when the app is reopened from Finder / Spotlight.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        let root = PopoverView(topInset: 24)
            .environment(model)
            .fixedSize(horizontal: true, vertical: true)
        let hosting = NSHostingView(rootView: root)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        // The empty, browser-only and full transport panels have different heights.
        let size = NSSize(width: max(fitting.width, 364), height: max(fitting.height, 1))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "TunePresence"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor.windowBackgroundColor
        window.center()
        super.init(window: window)
        window.delegate = self
        window.contentView = hosting
        window.setContentSize(size)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
