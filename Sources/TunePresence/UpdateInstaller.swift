import AppKit
import Foundation
import TunePresenceCore

enum UpdateInstallError: LocalizedError, Equatable {
    case noDownloadURL
    case invalidDownloadURL
    case httpError(Int)
    case unzipFailed
    case appNotFoundInArchive
    case notWritable(String)
    case versionMismatch(expected: String, found: String?)

    var errorDescription: String? {
        switch self {
        case .noDownloadURL:
            return "This release has no downloadable archive."
        case .invalidDownloadURL:
            return "The download link is not a GitHub address."
        case .httpError(let code):
            return "The download failed (HTTP \(code))."
        case .unzipFailed:
            return "The downloaded archive could not be extracted."
        case .appNotFoundInArchive:
            return "The archive did not contain TunePresence.app."
        case .notWritable(let path):
            return "TunePresence cannot replace itself in \(path). Download the update from GitHub instead."
        case .versionMismatch(let expected, let found):
            return "The downloaded app is version \(found ?? "unknown"), expected \(expected)."
        }
    }
}

/// Downloads a GitHub release archive, verifies it and swaps it in for the running app.
@MainActor
enum UpdateInstaller {
    static let bundleName = "TunePresence.app"

    /// Whether this copy was installed with Homebrew's cask (in which case `brew upgrade` should be used).
    static var isHomebrewInstall: Bool {
        ["/opt/homebrew/Caskroom/tunepresence", "/usr/local/Caskroom/tunepresence"].contains {
            FileManager.default.fileExists(atPath: $0)
        }
    }

    /// Downloads `release`, replaces `targetApp` with the new build and (optionally) launches it.
    /// The caller should quit the running app afterwards so the new copy takes over.
    static func install(
        release: UpdateRelease,
        targetApp: URL = Bundle.main.bundleURL,
        relaunch: Bool = true
    ) async throws {
        guard let downloadURL = release.downloadURL else { throw UpdateInstallError.noDownloadURL }
        guard let host = downloadURL.host?.lowercased(),
              host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix(".githubusercontent.com") else {
            throw UpdateInstallError.invalidDownloadURL
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        let session = URLSession(configuration: configuration)
        let (tempURL, response) = try await session.download(from: downloadURL)
        guard let http = response as? HTTPURLResponse else { throw UpdateInstallError.httpError(-1) }
        guard (200..<300).contains(http.statusCode) else { throw UpdateInstallError.httpError(http.statusCode) }

        let zipURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TunePresence-update-\(UUID().uuidString).zip")
        try? FileManager.default.removeItem(at: zipURL)
        try FileManager.default.moveItem(at: tempURL, to: zipURL)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        try await Task.detached(priority: .userInitiated) {
            try replaceApp(withZipAt: zipURL, expectedVersion: release.version, targetApp: targetApp)
        }.value

        if relaunch {
            launchReplacement(at: targetApp)
        }
    }

    /// Launches the freshly installed app as a new instance.
    private static func launchReplacement(at targetApp: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: targetApp, configuration: configuration) { _, _ in
            // Give the new process a moment to come up before the old one quits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                NSApp.terminate(nil)
            }
        }
    }

    /// Runs off the main thread: extracts the archive, verifies the bundle and swaps it in.
    nonisolated private static func replaceApp(withZipAt zipURL: URL, expectedVersion: String, targetApp: URL) throws {
        let fileManager = FileManager.default
        let workDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("TunePresence-update-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDirectory) }

        let extractDirectory = workDirectory.appendingPathComponent("extracted", isDirectory: true)
        try fileManager.createDirectory(at: extractDirectory, withIntermediateDirectories: true)

        // `ditto` preserves permissions, symlinks and code signatures inside the archive.
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipURL.path, extractDirectory.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateInstallError.unzipFailed }

        let newApp = extractDirectory.appendingPathComponent(bundleName, isDirectory: true)
        guard fileManager.fileExists(atPath: newApp.appendingPathComponent("Contents/MacOS/TunePresence").path) else {
            throw UpdateInstallError.appNotFoundInArchive
        }

        // Sanity check: the archive must contain the version the release promised.
        let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        let foundVersion = info?["CFBundleShortVersionString"] as? String
        guard foundVersion == expectedVersion else {
            throw UpdateInstallError.versionMismatch(expected: expectedVersion, found: foundVersion)
        }

        let parent = targetApp.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: parent.path) else {
            throw UpdateInstallError.notWritable(parent.path)
        }

        // Swap: move the old bundle aside, move the new one in, restore on failure, then clean up.
        let backup = parent.appendingPathComponent(".\(bundleName).old-\(UUID().uuidString)")
        try fileManager.moveItem(at: targetApp, to: backup)
        do {
            try fileManager.moveItem(at: newApp, to: targetApp)
        } catch {
            try? fileManager.moveItem(at: backup, to: targetApp)
            throw error
        }
        try? fileManager.removeItem(at: backup)
    }
}
