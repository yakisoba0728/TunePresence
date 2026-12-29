import AppKit
import SwiftUI

/// MenuBarExtra and closed AppKit windows may keep their hosting views alive.
/// SwiftUI's onDisappear alone cannot tell us when the window stops drawing.
struct WindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        Probe(frame: .zero)
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.changed = changed
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.stop()
    }

    final class Probe: NSView {
        var changed: ((Bool) -> Void)?
        private var scheduled = false
        private var last: Bool?

        private static let events: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
        ]

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            if let window {
                for event in Self.events {
                    NotificationCenter.default.addObserver(
                        self, selector: #selector(windowChanged(_:)), name: event, object: window
                    )
                }
            }
            refresh()
        }

        @objc private func windowChanged(_ notification: Notification) {
            refresh()
        }

        override func viewDidHide() {
            super.viewDidHide()
            refresh()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            refresh()
        }

        private func refresh() {
            // Defer state changes until the host and its window have finished layout.
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self, let changed else { return }
                scheduled = false
                let visible = window?.isVisible == true
                    && window?.occlusionState.contains(.visible) == true
                    && !isHiddenOrHasHiddenAncestor
                if last != visible {
                    last = visible
                    changed(visible)
                }
            }
        }

        private func stopObserving() {
            for event in Self.events {
                NotificationCenter.default.removeObserver(self, name: event, object: nil)
            }
        }

        func stop() {
            stopObserving()
            changed = nil
        }
    }
}
