import Foundation

/// A published GitHub release of TunePresence.
public struct UpdateRelease: Equatable, Sendable {
    /// Version without the leading "v" (for example "1.5.0").
    public let version: String
    public let tagName: String
    public let releaseURL: URL
    /// Direct download URL of the `.zip` asset, when the release has one.
    public let downloadURL: URL?
    public let notes: String?
    public let publishedAt: Date?

    public init(
        version: String,
        tagName: String,
        releaseURL: URL,
        downloadURL: URL? = nil,
        notes: String? = nil,
        publishedAt: Date? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.notes = notes
        self.publishedAt = publishedAt
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    /// The running version is the same or newer than the latest release.
    case upToDate(current: String, latest: String)
    /// A newer release is available.
    case available(UpdateRelease)
    /// The check failed (offline, rate limited, malformed response…). The message is user-presentable.
    case failed(String)
}

/// Checks GitHub Releases for a newer TunePresence build.
///
/// Uses the public `GET /repos/{owner}/{repo}/releases/latest` endpoint (no token, no account).
/// GitHub allows 60 unauthenticated requests per hour per IP address, which is plenty for a check
/// at launch and once every few hours afterwards.
public actor UpdateChecker {
    public static let defaultOwner = "yakisoba0728"
    public static let defaultRepo = "TunePresence"

    private let owner: String
    private let repo: String
    private let session: URLSession

    public init(
        owner: String = UpdateChecker.defaultOwner,
        repo: String = UpdateChecker.defaultRepo,
        session: URLSession = .shared
    ) {
        self.owner = owner
        self.repo = repo
        self.session = session
    }

    /// Fetches the latest published release and compares it with `currentVersion`.
    public func check(currentVersion: String) async -> UpdateCheckResult {
        let current = Self.normalizedVersion(currentVersion)
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else {
            return .failed("Invalid repository.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("TunePresence/\(current) (macOS)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await HTTPBodyLimit.data(for: request, session: session, maxBytes: 256 * 1024)
        } catch is CancellationError {
            return .failed("Cancelled")
        } catch {
            return .failed("The update server could not be reached.")
        }

        switch http.statusCode {
        case 200:
            break
        case 403, 429:
            return .failed("GitHub is rate limiting update checks. Try again later.")
        case 404:
            return .failed("No published release was found.")
        default:
            return .failed("The update server returned an error (\(http.statusCode)).")
        }

        guard let release = Self.parseRelease(from: data) else {
            return .failed("The update information could not be read.")
        }
        if Self.isNewer(release.version, than: current) {
            return .available(release)
        }
        return .upToDate(current: current, latest: release.version)
    }

    // MARK: Parsing (pure, unit-testable)

    struct ReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String?
            let browserDownloadURL: String?

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String?
        let htmlURL: String?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let publishedAt: String?
        let assets: [Asset]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case draft
            case prerelease
            case publishedAt = "published_at"
            case assets
        }
    }

    /// Parses the GitHub "latest release" JSON. Drafts, prereleases and malformed documents yield `nil`.
    static func parseRelease(from data: Data) -> UpdateRelease? {
        guard let payload = try? JSONDecoder().decode(ReleasePayload.self, from: data) else { return nil }
        if payload.draft == true || payload.prerelease == true { return nil }
        guard let tag = payload.tagName?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty,
              let releaseString = payload.htmlURL, let releaseURL = validGitHubURL(releaseString) else { return nil }
        // Keep "v1.5" and numeric build tags valid, but never advertise drafts accidentally
        // marked as stable (such as v1.6.0-beta.1) or partially parse malformed numbers as zero.
        let version = normalizedVersion(tag)
        guard tag.range(of: #"^[vV]?[0-9]+(\.[0-9]+)*(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$"#,
                        options: .regularExpression) != nil,
              version.split(separator: "+")[0].split(separator: ".").allSatisfy({ Int($0) != nil })
        else { return nil }

        // GitHub may also carry browser extensions, debug symbols or source archives. A release
        // with no matching app zip is still useful: users can open the release page manually.
        let names = ["tunepresence-\(version.lowercased()).zip", "tunepresence.zip"]
        let downloadURL = names.lazy.compactMap { name in
            (payload.assets ?? []).lazy.compactMap { asset -> URL? in
                guard asset.name?.lowercased() == name,
                      let raw = asset.browserDownloadURL,
                      let url = validGitHubURL(raw), url.lastPathComponent.lowercased() == name else { return nil }
                return url
            }.first
        }.first

        let publishedAt: Date?
        if let raw = payload.publishedAt {
            publishedAt = ISO8601DateFormatter().date(from: raw)
        } else {
            publishedAt = nil
        }
        let notes = payload.body?.trimmingCharacters(in: .whitespacesAndNewlines)

        return UpdateRelease(
            version: version,
            tagName: tag,
            releaseURL: releaseURL,
            downloadURL: downloadURL,
            notes: (notes?.isEmpty ?? true) ? nil : notes,
            publishedAt: publishedAt
        )
    }

    /// Only https URLs on GitHub's own domains are accepted for release and download links.
    static func validGitHubURL(_ raw: String) -> URL? {
        guard let url = SafeURL.validate(raw), let host = URL(string: url)?.host?.lowercased() else { return nil }
        let allowed = host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix(".githubusercontent.com")
        return allowed ? URL(string: url) : nil
    }

    // MARK: Version comparison (pure, unit-testable)

    /// "v1.5.0 " → "1.5.0"
    public static func normalizedVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
        return value
    }

    /// Whether `candidate` is a newer semantic-ish version than `current`.
    /// Numeric dotted parts are compared in order; a pre-release suffix ("-beta.1") sorts before the
    /// matching release, and anything after "+" (build metadata) is ignored.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let lhs = parse(candidate)
        let rhs = parse(current)
        let count = max(lhs.numbers.count, rhs.numbers.count)
        for index in 0..<count {
            let a = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let b = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if a != b { return a > b }
        }
        // Same numeric core: a release is newer than a pre-release of the same version.
        guard let a = lhs.prerelease else { return rhs.prerelease != nil }
        guard let b = rhs.prerelease else { return false }
        let left = a.split(separator: ".")
        let right = b.split(separator: ".")
        for (x, y) in zip(left, right) where x != y {
            switch (Int(x), Int(y)) {
            case let (i?, j?): if i != j { return i > j }
            case (nil, _?): return true
            case (_?, nil): return false
            case (nil, nil): return x > y
            }
        }
        return left.count > right.count
    }

    private static func parse(_ raw: String) -> (numbers: [Int], prerelease: String?) {
        var value = normalizedVersion(raw)
        if let plus = value.firstIndex(of: "+") { value = String(value[..<plus]) }
        var prerelease: String?
        if let dash = value.firstIndex(of: "-") {
            prerelease = String(value[value.index(after: dash)...]).lowercased()
            value = String(value[..<dash])
        }
        let numbers = value.split(separator: ".").map { Int($0) ?? 0 }
        return (numbers, prerelease)
    }
}
