import XCTest
@testable import TunePresenceCore

final class UpdateInstallationTests: XCTestCase {
    private let manager = FileManager.default

    private func temporaryDirectory() throws -> URL {
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testLoginItemCommandsRejectMissingUnexpectedAndConflictingArguments() {
        XCTAssertNil(AutomationRequest.parse([]))
        XCTAssertNil(AutomationRequest.parse(["-psn_0_123"]))
        XCTAssertEqual(AutomationRequest.parse(["--set-login-item", "ON"]), .setLoginItem(true))
        XCTAssertEqual(AutomationRequest.parse(["--set-login-item", "off"]), .setLoginItem(false))
        XCTAssertEqual(AutomationRequest.parse(["--set-login-item", "enabled"]), .setLoginItem(true))
        XCTAssertEqual(AutomationRequest.parse(["--set-login-item", "0"]), .setLoginItem(false))
        XCTAssertEqual(AutomationRequest.parse(["--install-update"]), .installUpdate)
        for args in [["--set-login-item"], ["--set-login-item", "maybe"], ["--install-update", "now"],
                     ["--set-login-item", "off", "--install-update"]] {
            XCTAssertEqual(AutomationRequest.parse(args), .invalidUsage)
        }
    }

    func testHomebrewDetectionFollowsTheInstalledCopyOnly() throws {
        let root = try temporaryDirectory()
        let app = root.appendingPathComponent("Custom App Directory/TunePresence.app", isDirectory: true)
        let other = root.appendingPathComponent("Downloads/TunePresence.app", isDirectory: true)
        let cask = root.appendingPathComponent("Caskroom/tunepresence", isDirectory: true)
        let version = cask.appendingPathComponent("1.5.0", isDirectory: true)
        for path in [app, other, version] { try manager.createDirectory(at: path, withIntermediateDirectories: true) }
        XCTAssertFalse(UpdateInstallation.isHomebrewManaged(app, caskRoots: [cask]))
        try manager.createSymbolicLink(at: version.appendingPathComponent("TunePresence.app"), withDestinationURL: app)
        XCTAssertTrue(UpdateInstallation.isHomebrewManaged(app, caskRoots: [cask]))
        XCTAssertFalse(UpdateInstallation.isHomebrewManaged(other, caskRoots: [cask]))
    }

    @MainActor
    func testLaunchConfirmationAcceptsOnlyTheFirstResult() async throws {
        try await UpdateInstallation.awaitRelaunch { complete in
            complete(.success(()))
            complete(.failure(.launchFailed("late callback")))
        }
        do {
            try await UpdateInstallation.awaitRelaunch { complete in
                complete(.failure(.launchFailed("failed to open")))
                complete(.success(()))
            }
            XCTFail("A failed launch must keep the existing process alive")
        } catch {
            XCTAssertEqual(error as? UpdateInstallError, .launchFailed("failed to open"))
        }
    }

    @MainActor
    func testLaunchDeadlineReportsFailureAndIgnoresLateCallback() async {
        var callback: (@Sendable (Result<Void, UpdateInstallError>) -> Void)?
        do {
            try await UpdateInstallation.awaitRelaunch(timeout: .milliseconds(10)) { callback = $0 }
            XCTFail("Missing LaunchServices confirmation must not count as success")
        } catch {
            XCTAssertEqual(error as? UpdateInstallError, .launchTimedOut)
        }
        callback?(.success(()))
    }

    // Build inert fixtures in a temporary folder. No app is opened or installed on this Mac.
    private func makeArchive(in directory: URL, identifier: String = "dev.tunepresence.app") throws -> URL {
        let app = directory.appendingPathComponent("Fixtures/TunePresence.app", isDirectory: true)
        let executable = app.appendingPathComponent("Contents/MacOS/TunePresence")
        try manager.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("placeholder".utf8).write(to: executable)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": "1.6.0", "CFBundleExecutable": "TunePresence"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let archive = directory.appendingPathComponent("fixture.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", app.path, archive.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        return archive
    }

    func testArchiveReplacesOnlyTheRequestedBundleAndVersion() throws {
        let root = try temporaryDirectory()
        let archive = try makeArchive(in: root)
        let target = root.appendingPathComponent("Existing.app", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let old = target.appendingPathComponent("old")
        try Data().write(to: old)
        XCTAssertThrowsError(try UpdateInstallation.replaceApp(withZipAt: archive, expectedVersion: "1.7.0", targetApp: target)) {
            XCTAssertEqual($0 as? UpdateInstallError, .versionMismatch(expected: "1.7.0", found: "1.6.0"))
        }
        XCTAssertTrue(manager.fileExists(atPath: old.path))

        try UpdateInstallation.replaceApp(withZipAt: archive, expectedVersion: "1.6.0", targetApp: target)
        XCTAssertFalse(manager.fileExists(atPath: old.path))
        XCTAssertTrue(manager.isExecutableFile(atPath: target.appendingPathComponent("Contents/MacOS/TunePresence").path))
    }

    func testUnrelatedArchiveLeavesCurrentBundleAlone() throws {
        let root = try temporaryDirectory()
        let archive = try makeArchive(in: root, identifier: "com.example.other")
        let target = root.appendingPathComponent("Existing.app", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let old = target.appendingPathComponent("old")
        try Data().write(to: old)
        XCTAssertThrowsError(try UpdateInstallation.replaceApp(withZipAt: archive, expectedVersion: "1.6.0", targetApp: target)) {
            XCTAssertEqual($0 as? UpdateInstallError, .appNotFoundInArchive)
        }
        XCTAssertTrue(manager.fileExists(atPath: old.path))
    }
}
