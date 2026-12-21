import Foundation
import ServiceManagement

/// Starts TunePresence automatically when the user logs in.
///
/// `SMAppService.mainApp` is the preferred mechanism (the item appears in System Settings →
/// General → Login Items). Ad-hoc signed builds or apps launched from unusual locations can be
/// refused by the system, so a per-user LaunchAgent is written as a fallback. `isEnabled` is true
/// when either mechanism is in place, and disabling removes both.
@MainActor
final class LaunchAtLogin {
    static let agentLabel = "dev.tunepresence.app.login-item"

    private var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.agentLabel).plist")
    }

    private var executablePath: String {
        Bundle.main.executablePath ?? "/Applications/TunePresence.app/Contents/MacOS/TunePresence"
    }

    /// Whether TunePresence will start at login (via either mechanism).
    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled || FileManager.default.fileExists(atPath: agentURL.path)
    }

    /// A short description of the active mechanism, for diagnostics.
    var mechanism: String {
        if SMAppService.mainApp.status == .enabled { return "SMAppService" }
        if FileManager.default.fileExists(atPath: agentURL.path) { return "LaunchAgent" }
        return "none"
    }

    /// Enables or disables launch at login. Returns an error message on failure, `nil` on success.
    @discardableResult
    func setEnabled(_ enabled: Bool) -> String? {
        if enabled {
            do {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
                removeAgent()
                return isEnabled ? nil : "The login item could not be registered."
            } catch {
                // Fall back to a per-user LaunchAgent, which works for any signed or unsigned app.
                if writeAgent() {
                    return nil
                }
                return error.localizedDescription
            }
        } else {
            var firstError: String?
            if SMAppService.mainApp.status != .notRegistered {
                do {
                    try SMAppService.mainApp.unregister()
                } catch {
                    firstError = error.localizedDescription
                }
            }
            removeAgent()
            return isEnabled ? (firstError ?? "Could not disable launch at login.") : nil
        }
    }

    private func writeAgent() -> Bool {
        let directory = agentURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": Self.agentLabel,
                "ProgramArguments": [executablePath],
                "RunAtLoad": true,
                "ProcessType": "Interactive",
                "LimitLoadToSessionType": "Aqua",
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agentURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func removeAgent() {
        try? FileManager.default.removeItem(at: agentURL)
    }
}
