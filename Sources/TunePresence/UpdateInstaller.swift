import AppKit
import TunePresenceCore

/// LaunchServices hand-off for standalone builds. Homebrew maintains its own installed copy.
@MainActor
enum UpdateInstaller {
    static let isHomebrewInstall = UpdateInstallation.isHomebrewManaged(Bundle.main.bundleURL)

    static func install(
        release: UpdateRelease,
        targetApp: URL = Bundle.main.bundleURL,
        relaunch: Bool = true,
        terminateCurrentInstance: Bool = false
    ) async throws {
        try await UpdateInstallation.install(release: release, at: targetApp)
        guard relaunch else { return }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let currentPID = ProcessInfo.processInfo.processIdentifier
        try await UpdateInstallation.awaitRelaunch { complete in
            NSWorkspace.shared.openApplication(at: targetApp, configuration: configuration) { app, error in
                if let error {
                    complete(.failure(.launchFailed(error.localizedDescription)))
                } else if let app, app.processIdentifier != currentPID, !app.isTerminated {
                    complete(.success(()))
                } else {
                    complete(.failure(.launchFailed("LaunchServices did not start a new instance.")))
                }
            }
        }

        // A failed or timed-out launch leaves the existing process running so it can show the error.
        if terminateCurrentInstance { NSApp.terminate(nil) }
    }
}
