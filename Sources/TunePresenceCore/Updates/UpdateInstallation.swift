import Foundation

public enum UpdateInstallError: LocalizedError, Equatable {
    case homebrewManaged
    case invalidTarget
    case noDownloadURL
    case invalidDownloadURL
    case httpError(Int)
    case unzipFailed
    case appNotFoundInArchive
    case notWritable(String)
    case versionMismatch(expected: String, found: String?)
    case launchFailed(String)
    case launchTimedOut

    public var errorDescription: String? {
        switch self {
        case .homebrewManaged:
            return "Homebrew manages this copy. Run brew upgrade --cask tunepresence."
        case .invalidTarget:
            return "Run the update from an installed TunePresence.app bundle."
        case .noDownloadURL:
            return "This release has no downloadable app archive. Open the release page instead."
        case .invalidDownloadURL:
            return "The download link is not a GitHub address."
        case .httpError(let code):
            return "The download failed (HTTP \(code))."
        case .unzipFailed:
            return "The downloaded archive could not be extracted."
        case .appNotFoundInArchive:
            return "The archive did not contain a valid TunePresence.app."
        case .notWritable(let path):
            return "TunePresence cannot replace itself in \(path). Download the update from GitHub instead."
        case .versionMismatch(let expected, let found):
            return "The downloaded app is version \(found ?? "unknown"), expected \(expected)."
        case .launchFailed(let detail):
            return "The update was installed but could not relaunch. Quit and reopen TunePresence. \(detail)"
        case .launchTimedOut:
            return "The update was installed. If the new copy has not opened, quit and reopen TunePresence."
        }
    }
}

/// File and network work for the updater. Neither downloading nor extracting blocks the UI.
public enum UpdateInstallation {
    private static let bundleName = "TunePresence.app"

    /// Caskroom links point at the installed bundle, including custom Homebrew --appdir locations.
    /// A separate, standalone copy must not be mistaken for the Homebrew install on the same Mac.
    public static func isHomebrewManaged(_ target: URL) -> Bool {
        var prefixes = ["/opt/homebrew", "/usr/local"]
        if let prefix = ProcessInfo.processInfo.environment["HOMEBREW_PREFIX"], !prefix.isEmpty {
            prefixes.append(prefix)
        }
        return isHomebrewManaged(target, caskRoots: prefixes.map {
            URL(fileURLWithPath: $0).appendingPathComponent("Caskroom/tunepresence", isDirectory: true)
        })
    }

    static func isHomebrewManaged(_ target: URL, caskRoots: [URL]) -> Bool {
        let path = target.resolvingSymlinksInPath().standardizedFileURL.path
        let manager = FileManager.default
        return caskRoots.contains { root in
            guard let versions = try? manager.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { return false }
            return versions.contains { version in
                let installed = version.appendingPathComponent(bundleName, isDirectory: true)
                return manager.fileExists(atPath: installed.path)
                    && installed.resolvingSymlinksInPath().standardizedFileURL.path == path
            }
        }
    }

    public static func install(release: UpdateRelease, at targetApp: URL) async throws {
        guard !isHomebrewManaged(targetApp) else { throw UpdateInstallError.homebrewManaged }
        guard targetApp.pathExtension == "app",
              Bundle(url: targetApp)?.bundleIdentifier == "dev.tunepresence.app" else {
            throw UpdateInstallError.invalidTarget
        }
        guard let downloadURL = release.downloadURL else { throw UpdateInstallError.noDownloadURL }
        guard UpdateChecker.validGitHubURL(downloadURL.absoluteString) != nil else {
            throw UpdateInstallError.invalidDownloadURL
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (zipURL, response) = try await session.download(from: downloadURL)
        defer { try? FileManager.default.removeItem(at: zipURL) }
        guard let http = response as? HTTPURLResponse else { throw UpdateInstallError.httpError(-1) }
        guard (200..<300).contains(http.statusCode) else { throw UpdateInstallError.httpError(http.statusCode) }
        try Task.checkCancellation()
        try replaceApp(withZipAt: zipURL, expectedVersion: release.version, targetApp: targetApp)
    }

    static func replaceApp(withZipAt zipURL: URL, expectedVersion: String, targetApp: URL) throws {
        let manager = FileManager.default
        let parent = targetApp.deletingLastPathComponent()
        guard manager.isWritableFile(atPath: parent.path) else {
            throw UpdateInstallError.notWritable(parent.path)
        }

        // Use a staging directory on the destination volume so replacement never has to copy a
        // partially installed bundle across volumes. Leave the running app in place until verified.
        let staging = try manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: targetApp, create: true
        )
        defer { try? manager.removeItem(at: staging) }

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipURL.path, staging.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateInstallError.unzipFailed }

        let newApp = staging.appendingPathComponent(bundleName, isDirectory: true)
        guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == "dev.tunepresence.app",
              info["CFBundleExecutable"] as? String == "TunePresence",
              manager.isExecutableFile(atPath: newApp.appendingPathComponent("Contents/MacOS/TunePresence").path)
        else { throw UpdateInstallError.appNotFoundInArchive }
        let foundVersion = info["CFBundleShortVersionString"] as? String
        guard foundVersion == expectedVersion else {
            throw UpdateInstallError.versionMismatch(expected: expectedVersion, found: foundVersion)
        }

        try Task.checkCancellation()
        _ = try manager.replaceItemAt(targetApp, withItemAt: newApp, options: [.usingNewMetadataOnly])
    }

    /// A single terminal result wins even if LaunchServices calls back after the deadline.
    /// Closing the stream also releases the waiter when the enclosing task is cancelled.
    @MainActor
    public static func awaitRelaunch(
        timeout: Duration = .seconds(10),
        start: (@escaping @Sendable (Result<Void, UpdateInstallError>) -> Void) -> Void
    ) async throws {
        let (events, continuation) = AsyncStream<Result<Void, UpdateInstallError>>.makeStream(
            bufferingPolicy: .bufferingOldest(1)
        )
        let deadline = Task {
            try await Task.sleep(for: timeout)
            continuation.yield(.failure(.launchTimedOut))
            continuation.finish()
        }
        defer {
            deadline.cancel()
            continuation.finish()
        }
        start { result in
            continuation.yield(result)
            continuation.finish()
        }
        for await result in events { return try result.get() }
        throw CancellationError()
    }
}
