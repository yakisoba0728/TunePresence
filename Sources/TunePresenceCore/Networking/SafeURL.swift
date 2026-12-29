import Foundation
import Network

/// Validation helpers for remote URLs that come from other apps or the browser extension.
/// Only public HTTPS endpoints are accepted, which blocks loopback/private-network SSRF and
/// insecure plaintext fetches.
public enum SafeURL {
    public static let maxLength = 1024

    /// Returns the trimmed URL string when it is a public HTTPS URL, otherwise `nil`.
    public static func validate(_ value: String?, maxLength: Int = SafeURL.maxLength) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength, let url = URL(string: trimmed) else { return nil }
        return isPublicHTTPS(url) ? trimmed : nil
    }

    /// Whether `url` is an https URL on a public host (no credentials, standard port, not a private IP).
    public static func isPublicHTTPS(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https" else { return false }
        guard url.user == nil, url.password == nil else { return false }
        if let port = url.port, port != 443 { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal") {
            return false
        }
        // IP literals: only globally routable unicast addresses are allowed.
        if let address = IPv4Address(host) {
            return isPublicIPv4(address)
        }
        if IPv6Address(host) != nil {
            // Reject IPv6 literals entirely: music CDNs use hostnames, and literal IPv6 hosts are a
            // common SSRF bypass (loopback, link-local, unique-local, IPv4-mapped).
            return false
        }
        // Hostnames without a dot cannot be public internet hosts.
        return host.contains(".")
    }

    private static func isPublicIPv4(_ address: IPv4Address) -> Bool {
        let bytes = Array(address.rawValue)
        guard bytes.count == 4 else { return false }
        let a = bytes[0], b = bytes[1]
        if a == 0 || a == 10 || a == 127 { return false }          // unspecified, private, loopback
        if a == 169 && b == 254 { return false }                   // link-local
        if a == 172 && (16...31).contains(b) { return false }      // private
        if a == 192 && b == 168 { return false }                   // private
        if a == 100 && (64...127).contains(b) { return false }     // carrier-grade NAT
        if a >= 224 { return false }                               // multicast, reserved, broadcast
        return true
    }
}

/// Downloads images only from public HTTPS URLs and re-validates every redirect target.
public enum SafeImageDownloader {
    /// Background preparation is limited to Apple catalog artwork, including on redirects.
    public static func isAppleArtwork(_ url: URL?) -> Bool {
        guard SafeURL.isPublicHTTPS(url), let host = url?.host?.lowercased() else { return false }
        return host.hasSuffix(".mzstatic.com")
    }

    public static func data(
        from urlString: String?,
        maxBytes: Int = 8 * 1024 * 1024,
        timeout: TimeInterval = 6,
        appleArtworkOnly: Bool = false
    ) async -> Data? {
        guard let valid = SafeURL.validate(urlString), let url = URL(string: valid) else { return nil }
        guard !appleArtworkOnly || isAppleArtwork(url) else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        if appleArtworkOnly {
            configuration.allowsConstrainedNetworkAccess = false
            configuration.allowsExpensiveNetworkAccess = false
        }
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 2
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("TunePresence/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        return await download(request, configuration: configuration, maxBytes: maxBytes, appleArtworkOnly: appleArtworkOnly)
    }

    /// Apply the byte limit while the body arrives, including when the size is unknown.
    static func download(
        _ request: URLRequest, configuration: URLSessionConfiguration, maxBytes: Int, appleArtworkOnly: Bool = false
    ) async -> Data? {
        guard let (data, http) = try? await HTTPBodyLimit.data(
            for: request,
            configuration: configuration,
            maxBytes: maxBytes,
            allowRedirect: { appleArtworkOnly ? isAppleArtwork($0) : SafeURL.isPublicHTTPS($0) }
        ), (200..<300).contains(http.statusCode), !data.isEmpty else { return nil }
        return data
    }
}
