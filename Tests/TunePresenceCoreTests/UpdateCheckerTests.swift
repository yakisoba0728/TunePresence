import XCTest
@testable import TunePresenceCore

final class UpdateCheckerTests: XCTestCase {
    // MARK: Version comparison

    func testNormalizedVersion() {
        XCTAssertEqual(UpdateChecker.normalizedVersion("v1.5.0"), "1.5.0")
        XCTAssertEqual(UpdateChecker.normalizedVersion("  V2.0 "), "2.0")
        XCTAssertEqual(UpdateChecker.normalizedVersion("1.0.0"), "1.0.0")
    }

    func testIsNewer() {
        XCTAssertTrue(UpdateChecker.isNewer("1.5.0", than: "1.4.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.4.0", than: "1.5.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.5.0", than: "1.5.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.10.0", than: "1.9.9"), "numeric, not lexical, comparison")
        XCTAssertTrue(UpdateChecker.isNewer("2.0", than: "1.99.99"))
        XCTAssertTrue(UpdateChecker.isNewer("v1.5.0", than: "1.4.9"))
        XCTAssertFalse(UpdateChecker.isNewer("1.5.0", than: "1.5"), "missing parts count as zero")
        XCTAssertTrue(UpdateChecker.isNewer("1.5.1", than: "1.5"))
        XCTAssertFalse(UpdateChecker.isNewer("1.5.0", than: "1.5.0.1"))

        // Pre-release suffix sorts before the matching release; build metadata is ignored.
        XCTAssertFalse(UpdateChecker.isNewer("1.5.0-beta.1", than: "1.5.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.5.0", than: "1.5.0-beta.1"))
        XCTAssertFalse(UpdateChecker.isNewer("1.5.0+build5", than: "1.5.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.5.1", than: "1.5.0-beta.1"))
        // A dev build ("dev" → 0) never beats a real release, and any release beats it.
        XCTAssertTrue(UpdateChecker.isNewer("1.5.0", than: "dev"))
        XCTAssertTrue(UpdateChecker.isNewer("1.5.0-beta.10", than: "1.5.0-beta.2"))
        XCTAssertFalse(UpdateChecker.isNewer("1.5.0-beta.2", than: "1.5.0-beta.10"))
        XCTAssertTrue(UpdateChecker.isNewer("1.5.0-beta.1", than: "1.5.0-beta"))
        XCTAssertTrue(UpdateChecker.isNewer("1.5.0-beta", than: "1.5.0-9"))
    }

    // MARK: Parsing

    private func releaseJSON(
        tag: String = "v1.5.0",
        htmlURL: String = "https://github.com/yakisoba0728/TunePresence/releases/tag/v1.5.0",
        assetURL: String = "https://github.com/yakisoba0728/TunePresence/releases/download/v1.5.0/TunePresence-1.5.0.zip",
        draft: Bool = false,
        prerelease: Bool = false,
        body: String = "## What's new\n- Update checker"
    ) -> Data {
        let json = """
        {
          "tag_name": "\(tag)",
          "html_url": "\(htmlURL)",
          "body": "\(body.replacingOccurrences(of: "\n", with: "\\n"))",
          "draft": \(draft),
          "prerelease": \(prerelease),
          "published_at": "2026-12-22T09:00:00Z",
          "assets": [
            {"name": "TunePresence-1.5.0.zip", "browser_download_url": "\(assetURL)"},
            {"name": "Source code (zip)", "browser_download_url": "https://github.com/yakisoba0728/TunePresence/archive/refs/tags/v1.5.0.zip"}
          ]
        }
        """
        return Data(json.utf8)
    }

    func testParseRelease() throws {
        let release = try XCTUnwrap(UpdateChecker.parseRelease(from: releaseJSON()))
        XCTAssertEqual(release.version, "1.5.0")
        XCTAssertEqual(release.tagName, "v1.5.0")
        XCTAssertEqual(release.releaseURL.absoluteString, "https://github.com/yakisoba0728/TunePresence/releases/tag/v1.5.0")
        XCTAssertEqual(release.downloadURL?.absoluteString, "https://github.com/yakisoba0728/TunePresence/releases/download/v1.5.0/TunePresence-1.5.0.zip", "the source-code zip must be ignored")
        XCTAssertEqual(release.notes, "## What's new\n- Update checker")
        XCTAssertNotNil(release.publishedAt)
    }

    func testParseRejectsDraftsPrereleasesAndMalformedDocuments() {
        XCTAssertNil(UpdateChecker.parseRelease(from: releaseJSON(draft: true)))
        XCTAssertNil(UpdateChecker.parseRelease(from: releaseJSON(prerelease: true)))
        XCTAssertNil(UpdateChecker.parseRelease(from: releaseJSON(htmlURL: "https://evil.example.com/release")))
        XCTAssertNil(UpdateChecker.parseRelease(from: releaseJSON(tag: "")))
        XCTAssertNil(UpdateChecker.parseRelease(from: Data("not json".utf8)))
    }

    func testReleaseRequiresValidStableVersion() throws {
        for malformed in ["vv2", "1.2x", "1.2.", "1..2", "1.0-beta.1", "1.0+", "1.0.123456789012345678901"] {
            XCTAssertNil(UpdateChecker.parseRelease(from: releaseJSON(tag: malformed)), malformed)
        }
        let otherVersion = try XCTUnwrap(UpdateChecker.parseRelease(from: releaseJSON(tag: "v1.6.0")))
        XCTAssertNil(otherVersion.downloadURL, "A zip from a different release must not be offered for install")
    }

    func testPicksAppArchiveWhenExtensionAndDebugZipsAreAlsoPublished() throws {
        let data = Data("""
        {
          "tag_name": "v1.6.0",
          "html_url": "https://github.com/yakisoba0728/TunePresence/releases/tag/v1.6.0",
          "assets": [
            {"name": "extension.zip", "browser_download_url": "https://github.com/demo/extension.zip"},
            {"name": "TunePresence-1.6.0.dSYM.zip", "browser_download_url": "https://github.com/demo/TunePresence-1.6.0.dSYM.zip"},
            {"name": "TunePresence.zip", "browser_download_url": "https://github.com/demo/TunePresence.zip"},
            {"name": "TunePresence-1.6.0.zip", "browser_download_url": "https://github.com/demo/TunePresence-1.6.0.zip"}
          ]
        }
        """.utf8)
        XCTAssertEqual(UpdateChecker.parseRelease(from: data)?.downloadURL?.lastPathComponent, "TunePresence-1.6.0.zip")
    }

    func testDownloadURLMustBeOnGitHub() throws {
        let insecure = try XCTUnwrap(UpdateChecker.parseRelease(from: releaseJSON(assetURL: "http://github.com/file.zip")))
        XCTAssertNil(insecure.downloadURL)
        let foreign = try XCTUnwrap(UpdateChecker.parseRelease(from: releaseJSON(assetURL: "https://evil.example.com/TunePresence-1.5.0.zip")))
        XCTAssertNil(foreign.downloadURL, "downloads are only followed to GitHub hosts")
        XCTAssertNotNil(foreign.releaseURL, "the release is still reported so the user can open the release page")
    }

    func testValidGitHubURL() {
        XCTAssertNotNil(UpdateChecker.validGitHubURL("https://github.com/a/b/releases/tag/v1"))
        XCTAssertNotNil(UpdateChecker.validGitHubURL("https://objects.githubusercontent.com/abc"))
        XCTAssertNil(UpdateChecker.validGitHubURL("https://github.com.evil.example/a"))
        XCTAssertNil(UpdateChecker.validGitHubURL("http://github.com/a"))
        XCTAssertNil(UpdateChecker.validGitHubURL("https://127.0.0.1/a"))
    }

    // MARK: check() with a stubbed GitHub API

    private func makeChecker() -> UpdateChecker {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UpdateStubURLProtocol.self]
        return UpdateChecker(session: URLSession(configuration: configuration))
    }

    func testCheckReportsAvailableUpdate() async {
        UpdateStubURLProtocol.configure(status: 200, body: releaseJSON())
        let result = await makeChecker().check(currentVersion: "1.4.0")
        guard case .available(let release) = result else {
            return XCTFail("expected available, got \(result)")
        }
        XCTAssertEqual(release.version, "1.5.0")
        let request = UpdateStubURLProtocol.lastRequest
        XCTAssertEqual(request?.url?.host, "api.github.com")
        XCTAssertEqual(request?.url?.path, "/repos/yakisoba0728/TunePresence/releases/latest")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertTrue(request?.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("TunePresence/1.4.0") ?? false)
    }

    func testCheckReportsUpToDate() async {
        UpdateStubURLProtocol.configure(status: 200, body: releaseJSON())
        let same = await makeChecker().check(currentVersion: "1.5.0")
        XCTAssertEqual(same, .upToDate(current: "1.5.0", latest: "1.5.0"))
        let newer = await makeChecker().check(currentVersion: "v1.6.0")
        XCTAssertEqual(newer, .upToDate(current: "1.6.0", latest: "1.5.0"))
    }

    func testCheckReportsFailures() async {
        UpdateStubURLProtocol.configure(status: 403, body: Data("rate limited".utf8))
        guard case .failed(let rateMessage) = await makeChecker().check(currentVersion: "1.4.0") else {
            return XCTFail("expected failure for 403")
        }
        XCTAssertTrue(rateMessage.contains("rate limiting"))

        UpdateStubURLProtocol.configure(status: 500, body: Data())
        guard case .failed = await makeChecker().check(currentVersion: "1.4.0") else {
            return XCTFail("expected failure for 500")
        }

        UpdateStubURLProtocol.configure(status: 200, body: Data("garbage".utf8))
        guard case .failed = await makeChecker().check(currentVersion: "1.4.0") else {
            return XCTFail("expected failure for malformed JSON")
        }
    }

    // MARK: Live GitHub API (network)

    func testLiveGitHubReleaseCheck() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_NETWORK_TESTS"] == "1",
                          "Live update checks are opt-in")
        let checker = UpdateChecker()
        let old = await checker.check(currentVersion: "0.0.1")
        guard case .available(let release) = old else {
            if case .failed(let message) = old {
                throw XCTSkip("GitHub not reachable from this environment: \(message)")
            }
            return XCTFail("expected an available update for version 0.0.1, got \(old)")
        }
        print("[UpdateCheckerTests] live latest release: \(release.tagName) (\(release.downloadURL?.lastPathComponent ?? "no asset"))")
        XCTAssertFalse(release.version.isEmpty)
        XCTAssertEqual(release.releaseURL.host, "github.com")
        XCTAssertNotNil(release.downloadURL, "the latest release should ship a zip asset")
        XCTAssertEqual(release.downloadURL?.host, "github.com")

        let future = await checker.check(currentVersion: "999.0.0")
        XCTAssertEqual(future, .upToDate(current: "999.0.0", latest: release.version))
    }
}

/// Serves canned responses for `UpdateChecker` requests.
final class UpdateStubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var body = Data()
    nonisolated(unsafe) private(set) static var lastRequest: URLRequest?

    static func configure(status: Int, body: Data) {
        lock.lock()
        self.status = status
        self.body = body
        self.lastRequest = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.lastRequest = request
        let status = Self.status
        let body = Self.body
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
