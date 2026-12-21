# TunePresence — Pre-Publication Security Audit

| | |
|---|---|
| **Date** | 2026-12-21 |
| **Auditor** | Security engineering review (read-only; no source files modified) |
| **Target** | TunePresence working tree at `HEAD e00740d` + uncommitted changes (extension bridge, multi-source coordinator, browser extension, Spotify/Tidal/MediaRemote support) |
| **Scope** | `Sources/TunePresenceCore/` (network/IO, bridges, IPC), `Sources/TunePresence/` (settings, diagnostics, URL opening, process invocation), `Resources/Info.plist`, `scripts/build_app.sh`, `extension/`, `.github/workflows/`, `README.md`/`docs/`, dependency and ignore surface |
| **Method** | Manual source review of every in-scope file, data-flow tracing from untrusted inputs to sinks, targeted runtime probes (Swift one-liners in a temp directory) to confirm parsing and crash behaviour, and inspection of the built bundle's code signature. No dynamic instrumentation of the running app, no fuzzing. |
| **Out of scope** | Localization strings, icon scripts, `References/` (third-party prior art, gitignored), the Discord/iTunes/ImgBB/catbox services themselves, Chrome Web Store review policy. |

> **Note on timing:** `extension/` was still being written while this audit ran (`manifest.json` and `content.js` existed first; `background.js` appeared during the review). The extension findings cover `background.js` as of the end of the audit; re-check if it changes further.

---

## Summary

| ID | Severity | Area | Title |
|---|---|---|---|
| SEC-01 | **Medium** | ExtensionBridge / ActivityBuilder | Crafted `duration`/`timestamp` values crash the app (`Int(Double)` trap) |
| SEC-02 | **Medium** | ExtensionBridge | No read timeout, no connection cap; oversized `Content-Length` stalls forever (slowloris / FD exhaustion) |
| SEC-03 | **Medium** | ExtensionBridge | `Host` header not validated → DNS rebinding bypasses the `X-TunePresence: 1` CSRF guard |
| SEC-04 | **Medium** | DiscordIPCClient | World-writable `/tmp/discord-ipc-N` fallback accepted without peer-credential check |
| SEC-05 | **Medium** | ExtensionBridge | Artwork URL fetch is an arbitrary-HTTPS blind SSRF (and fetched bytes can be re-uploaded publicly) |
| SEC-06 | **Medium** | AppModel (diagnostics) | "Copy diagnostics" includes the ImgBB API key in plaintext |
| SEC-07 | **Low** | AppSettings / SettingsView | ImgBB API key stored in plaintext `UserDefaults` and shown in a non-secure `TextField` |
| SEC-08 | **Low** | ITunesCatalog | Catalog cache file/dir use default permissions; cache key is extension-controlled and unbounded |
| SEC-09 | **Low** | Logging | Track titles/artists logged with `privacy: .public` into the unified log |
| SEC-10 | **Low** | README / docs | Privacy claims contradict actual behaviour; extension and loopback listener are undocumented |
| SEC-11 | **Low** | `.github/workflows/release.yml` | Workflow-wide `contents: write`, actions pinned to mutable tags, checkout credentials persisted |
| SEC-12 | **Low** | `scripts/build_app.sh` / release | Ad-hoc signing, no hardened runtime, no notarization; Gatekeeper behaviour undocumented |
| SEC-13 | **Low** | `extension/background.js` | No sender verification in `onMessage` (defence in depth); null-tab pass-through |
| SEC-14 | **Low** | ExtensionBridge | Listener is always on (no opt-out); port can be squatted; `GET /v1/ping` is unauthenticated |
| SEC-15 | **Low** | ITunesCatalog / uploaders | Response bodies from iTunes, ImgBB and Litterbox are read without a size cap |
| SEC-16 | Info | `extension/manifest.json` | Permissions, host permissions and content-script scope are minimal and appropriate |
| SEC-17 | Info | AppleScript bridges | No user/remote-controlled strings reach AppleScript source; seek formatting is safe |
| SEC-18 | Info | MediaRemoteBridge | `dlopen` uses an absolute SIP-protected path; private-API fragility is not a security issue |
| SEC-19 | Info | Uploaders | Endpoints hardcoded HTTPS, response parsing strict; ImgBB key travels as a query parameter |
| SEC-20 | Info | Repo hygiene | Zero third-party Swift packages; `References/`, `dist/`, `.build/` gitignored; debug-only personal handle |

**Headline:** there is no remote-code-execution or credential-exfiltration bug in the current code. The riskiest surface is the new loopback HTTP listener: its CSRF guard is sound against ordinary web pages, but it has no timeout/cap (SEC-02), no `Host` check (SEC-03), an unchecked numeric-to-`Int` conversion that crashes the app (SEC-01, confirmed), and an unconstrained outbound fetch (SEC-05). All four are small, local fixes and should land before the repository is published, because the listener ships enabled by default.

---

## Threat model & trust boundaries

TunePresence is a local menu bar app running as the logged-in user, **not sandboxed**, ad-hoc signed, with the Automation (Apple Events) permission for Music and Spotify. Assets it holds: Discord Rich Presence content (what you listen to), the user's ImgBB API key, the Apple Events entitlement (play/pause/seek Music and Spotify), and the ability to open URLs / fetch URLs on the user's behalf.

| Boundary | Trusted? | What crosses it | Notes |
|---|---|---|---|
| **Browser extension → app** (`POST http://127.0.0.1:47391/v1/now-playing`) | Semi-trusted | `title`, `artist`, `album`, `duration`, `position`, `state`, `artworkURL`, `url`, `trackID`, `timestamp`, `source` | Any local process can send the same request; any web page that rebinds its origin to 127.0.0.1 can too (SEC-03). The header `X-TunePresence: 1` is a CSRF guard, **not** authentication. |
| **Web pages on YouTube Music / Spotify Web / Tidal Web → content script** | Untrusted | DOM text, Media Session metadata, media element timing | Page-controlled strings flow to the app. `content.js` truncates to 256 chars and normalizes URLs to `https`, but the app must not rely on that. |
| **Other extensions / web pages → extension background worker** | Untrusted | `chrome.runtime` messages | Web pages cannot reach `onMessage` without `externally_connectable`; other extensions are routed to `onMessageExternal`, which is not registered. Sender checks are still missing (SEC-13). |
| **Local processes (same user)** | Untrusted in principle, effectively same privilege | `UserDefaults`, cache files, unified log, the loopback port, the Discord socket | Same-user processes can read `~/Library/Preferences/dev.tunepresence.app.plist` and `~/Library/Application Support/TunePresence/catalog-cache.json` unless hardened; they can squat `127.0.0.1:47391` before the app starts. |
| **Local processes (other users on a multi-user Mac)** | Untrusted | `/tmp/discord-ipc-N` (world-writable), world-readable cache/log files, loopback port (not reachable cross-user) | This is where SEC-04 and SEC-08 actually matter. |
| **Outbound: `itunes.apple.com`** | Trusted (TLS, ATS) | Search terms: title, artist, album | Sent for every matched track from **any** source, including extension-sourced YouTube/Spotify/Tidal tracks. |
| **Outbound: `litterbox.catbox.moe` / `api.imgbb.com`** | Trusted (TLS) | Artwork image bytes (local artwork, or **remote artwork fetched from the extension's `artworkURL`**, see SEC-05); ImgBB key in the query string | Litterbox uploads are public for 1 h; ImgBB uploads are permanent and public. |
| **Outbound: arbitrary `https://` from payload** (`ExtensionBridge.fetchArtworkData`, also `SpotifyBridge`/`MediaRemoteBridge` artwork URLs) | Untrusted | GET request, up to 8 MB response | Blind SSRF; redirects followed by default (SEC-05). |
| **Discord IPC socket** (`$TMPDIR`, `/tmp`, `~/Library/Application Support/discord`) | Trusted without verification | Handshake with client ID, `SET_ACTIVITY` payloads (track metadata, artwork URL, links) | No peer-UID check; `/tmp` fallback is squattable by another local user (SEC-04). |
| **AppleScript → Music.app / Spotify.app** | Trusted | Static scripts only | Seek time is the only interpolated value, formatted POSIX `%.3f` from a clamped finite `Double`. |
| **MediaRemote (private framework)** | System | Now Playing info dictionary, transport commands | `dlopen` absolute path, `dlsym` nil-checked. Another local app can publish arbitrary now-playing info through MediaRemote; it is treated as untrusted metadata and truncated by `ActivityBuilder`. |

**Realistic attacker profiles**

1. **A malicious or compromised web page** in the user's normal browser. Blocked from the app by the custom-header requirement, *except* via DNS rebinding (SEC-03) → then spoofed presence, SSRF, crash (SEC-01).
2. **A local unprivileged process of the same user.** Can already read the user's files and defaults; the app should still not make things easier (crash, FD exhaustion, plaintext key in clipboard diagnostics). Not a privilege boundary.
3. **Another user on a shared Mac.** Cannot reach the loopback port, but can squat `/tmp/discord-ipc-0` (SEC-04) and read world-readable cache files (SEC-08).
4. **Someone reading a public issue where the user pasted diagnostics** (SEC-06) or the README (SEC-10).
5. **A supply-chain attacker on GitHub Actions** (SEC-11).

---

## Findings

### SEC-01 — Crafted `duration`/`timestamp` values crash the app (`Int(Double)` trap)

- **Severity:** Medium
- **Location:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:213-220` (ingest), `Sources/TunePresenceCore/Discord/ActivityBuilder.swift:109-116` (sink)
- **Status suggestion:** **Fix before release**

**Description.** `ingest` clamps `duration` only with `max(0, payload.duration ?? 0)` and accepts any `Double` JSON number. `JSONDecoder` happily decodes `1e300` into a `Double`. `ActivityBuilder.activity` then converts back to `Int` without a range check:

```swift
// ActivityBuilder.swift:112-114
let startSeconds = nowPlaying.sampledAt.timeIntervalSince1970 - max(0, nowPlaying.position)
let start = Int((startSeconds * 1000).rounded())
let end = start + Int((nowPlaying.duration * 1000).rounded())   // traps for duration ≥ ~9.2e15
```

Swift's `Int(_: Double)` traps on overflow. Confirmed with a standalone probe on this machine: decoding `{"title":"x","duration":1e300,"timestamp":1e300}` succeeds, and `Int((1e300 * 1000).rounded())` aborts with `Fatal error: Double value cannot be converted to Int because the result would be greater than Int.max`. `timestamp` takes the same path at line 113 (`sampledAt = Date(timeIntervalSince1970: 1e300 / 1000)` → `startSeconds` ≈ 1e297).

**Attack scenario.** Any local process — or a web page that wins DNS rebinding (SEC-03) — sends:

```http
POST /v1/now-playing HTTP/1.1
Host: 127.0.0.1:47391
X-TunePresence: 1
Content-Type: application/json
Content-Length: 43

{"title":"x","duration":1e300,"state":"playing"}
```

The app accepts it (204), the next refresh pass resolves artwork (≤ 1.1 s), `ActivityBuilder` runs with default options (`showProgress == true`), and the menu bar app crashes. If "launch at login" is on, it restarts and can be crashed again in a loop. No memory corruption or code execution — pure denial of service of the app itself.

**Remediation.** Validate numerics at the trust boundary and make the sink total.

```swift
// ExtensionBridge.ingest
let maxDuration: TimeInterval = 7 * 24 * 3600
let duration = min(max(0, payload.duration ?? 0), maxDuration)
let position = min(max(0, payload.position ?? 0), duration > 0 ? duration : maxDuration)
let now = receivedAt.timeIntervalSince1970
let sampledAt: Date
if let timestamp = payload.timestamp, timestamp.isFinite,
   timestamp / 1000 > now - maxDuration, timestamp / 1000 < now + 3600 {
    sampledAt = Date(timeIntervalSince1970: timestamp / 1000)
} else {
    sampledAt = receivedAt
}
```

```swift
// ActivityBuilder.activity — never let a Double reach Int(...) unclamped
private static func milliseconds(_ seconds: TimeInterval) -> Int {
    guard seconds.isFinite else { return 0 }
    let clamped = min(max(seconds, -9.0e15), 9.0e15)
    return Int((clamped * 1000).rounded())
}
let start = Self.milliseconds(startSeconds)
let end = start + Self.milliseconds(nowPlaying.duration)
```

Add unit tests with `duration = 1e300`, `timestamp = 1e300`, `position = 1e308`, and `duration = .infinity` (via direct `ingest` calls).

---

### SEC-02 — No read timeout, no connection cap; oversized `Content-Length` stalls forever

- **Severity:** Medium
- **Location:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:323-360` (`accept`, `receive`, `finish`), `:411-415` (`parseRequest`)
- **Status suggestion:** **Fix before release**

**Description.**
- `accept(_:)` inserts every incoming `NWConnection` into `connections` with **no limit** and calls `receive` with **no deadline**. `receive` only resolves when `parseRequest` succeeds, the buffer exceeds `maxRequestBytes` (24 KB), or the peer closes/errors.
- A client that connects and sends nothing — or one byte per second (slowloris) — holds an FD and a buffer (up to 24 KB) indefinitely.
- `parseRequest` returns `nil` when `contentLength > maxBodyBytes` (line 412), which `receive` interprets as "need more data". A request declaring `Content-Length: 17000` and sending exactly 17 000 bytes never exceeds the 24 KB request cap, never parses, and never gets a 413 — it just hangs.
- `finish` relies on `connection.send`'s `contentProcessed` callback to remove the connection from the map; a peer that never reads can keep that callback pending.

**Attack scenario.** A local unprivileged process opens a few thousand connections to `127.0.0.1:47391`, sends `"POST /v1/now"` on each, and holds them. The app's process FD limit (`launchctl limit maxfiles`, often 256–1024 soft) is reached, at which point the listener stops accepting, and other app subsystems that open sockets/files (`URLSession`, the Discord IPC socket, log reads, cache writes) can start failing. Memory grows ~24 KB per connection plus `NWConnection` overhead. When the process exits, the kernel reclaims everything, so this is availability-only, but it is trivially scriptable and the app exposes the port permanently (SEC-14).

**Remediation.**
1. Explicitly reject oversized bodies with 413 instead of returning `nil`:
   ```swift
   guard contentLength <= maxBodyBytes else { throw HTTPParseError.payloadTooLarge }
   ```
2. Cap concurrent connections in `accept` (and optionally `listener.newConnectionLimit = 64`):
   ```swift
   private static let maxConnections = 64
   private func accept(_ connection: NWConnection) {
       guard connections.count < Self.maxConnections else {
           connection.cancel()
           return
       }
       ...
   }
   ```
3. Add a per-connection deadline (e.g. 5 s) that cancels the connection and removes it from the map:
   ```swift
   private var deadlines: [ObjectIdentifier: DispatchWorkItem] = [:]
   // in accept():
   let id = ObjectIdentifier(connection)
   let work = DispatchWorkItem { [weak self] in
       guard let self, self.connections[id] != nil else { return }
       connection.cancel()
       self.connections.removeValue(forKey: id)
   }
   deadlines[id] = work
   queue.asyncAfter(deadline: .now() + 5, execute: work)
   // in finish(): deadlines[id]?.cancel(); deadlines.removeValue(forKey: id)
   ```
4. Add a test that opens a socket, sends a partial request, and asserts it is closed within ~6 s.

---

### SEC-03 — `Host` header not validated → DNS rebinding bypasses the CSRF guard

- **Severity:** Medium
- **Location:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:372` (header check), `:283-286` (listener), `:404-410` (header parsing)
- **Status suggestion:** **Fix before release**

**Description.** The only gate on `POST /v1/now-playing` is `X-TunePresence: 1`. That defeats ordinary cross-site requests because a browser will not attach a custom header to a cross-origin request without a CORS preflight, and the server never answers `OPTIONS` with `Access-Control-Allow-*`. It does **not** defeat DNS rebinding: a page served from `http://attacker.example:47391` (TTL 0, re-resolved to `127.0.0.1`) is *same-origin* with the listener, so the browser sends custom headers and lets the page read the response. The server does not check the `Host` header, which would still read `attacker.example:47391`.

**Attack scenario.** Victim visits `attacker.example` (any site, no extension or install needed). The page rebinds to 127.0.0.1 and:
- reads `GET /v1/ping` to confirm TunePresence is running;
- `POST`s a crafted now-playing payload → the victim's Discord shows attacker-chosen "Listening to …" text, links and artwork (presence spoofing / social engineering);
- supplies an arbitrary `artworkURL` → the app makes an HTTPS request to any host (SEC-05);
- sends `duration: 1e300` → the app crashes (SEC-01).

Browsers that implement Private Network Access / local network access restrictions (Chrome's LNA) mitigate this over time, but Safari and Firefox behaviour varies; the server must not rely on it.

**Remediation.** Require a loopback `Host` header (RFC 7230 §5.4 says servers should reject unexpected Host values anyway):

```swift
guard let host = request.headers["host"]?.lowercased(),
      host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else {
    return Self.httpResponse(status: 421, reason: "Misdirected Request")
}
```

Apply it to `/v1/ping` as well. Optionally also reject any `Origin` that is present and does not start with `chrome-extension://`. Add tests for `Host: evil.example:47391` → 421. (A per-session bearer token would be stronger but cannot be shared with a static extension without shipping it in the extension, so the `Host` check is the right mitigation here.)

---

### SEC-04 — World-writable `/tmp/discord-ipc-N` fallback accepted without peer-credential check

- **Severity:** Medium
- **Location:** `Sources/TunePresenceCore/Discord/DiscordIPCClient.swift:313-343` (search order, `/tmp` at line 325), `:453-482` (`openSocket`, `connect` at 473)
- **Status suggestion:** **Fix before release** (peer-cred check is ~15 lines)

**Description.** The client tries, in order: injected directory → `$TMPDIR` → `/tmp` → `~/Library/Application Support/discord`, for `discord-ipc-0…9`, and connects to the first path that accepts. Nothing verifies *who* is on the other end. `$TMPDIR` is per-user (`/var/folders/...`, mode 0700) and is where the real Discord client creates its socket, so normally the first hit is genuine. But `/tmp` is world-writable with the sticky bit, which prevents deletion of others' files, **not creation of new names** — any local user can create `/tmp/discord-ipc-0`. `~/Library/Application Support/discord` is also tried (user-owned, safe).

**Attack scenario.** On a shared Mac, user B creates a listening Unix socket at `/tmp/discord-ipc-0`. User A runs TunePresence while a process that looks like Discord is running (`DiscordProcess.isRunning()` must be true — e.g. Discord is starting up or hasn't created its socket yet, or a third-party client such as Equibop/Vesktop that doesn't use `$TMPDIR` is running). `connect()` falls through to `/tmp/discord-ipc-0`, completes a handshake with B's fake server, and streams every `SET_ACTIVITY` payload to it: track title, artist, album, artwork URLs, Apple Music link, plus timing (a precise listening history). B can also reply with a forged `READY` user so the app's UI shows "Connected as *B's chosen name*". Because handshake/activity reads are deadline-bounded and frame payloads capped at 16 MB, the fake server cannot hang or OOM the client beyond ~10 s / 16 MB per attempt, but it can keep accepting and resetting.

**Remediation.** Verify the peer UID after `connect()` succeeds (and drop the world-writable directory):

```swift
// after Darwin.connect(...) returns 0
var cred = xucred()
var len = socklen_t(MemoryLayout<xucred>.size)
if getsockopt(newFD, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len) != 0 || cred.cr_uid != getuid() {
    close(newFD)
    throw DiscordIPCError.connectionFailed("Socket peer is not owned by the current user.")
}
```

and either remove `/tmp` from `socketPaths` (Discord on macOS uses `$TMPDIR`; keep it only as a last resort *with* the peer check), or keep it with the check. Optionally `lstat` the path before connecting and skip if `st_uid != getuid() || !S_ISSOCK`. Extend `DiscordIPCClientTests` with a socket created in a test directory owned by the same user (still passes) and document that cross-user sockets are rejected.

---

### SEC-05 — Artwork URL fetch is an arbitrary-HTTPS blind SSRF (and fetched bytes can be re-uploaded)

- **Severity:** Medium
- **Location:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:161-181` (`fetchArtworkData`), `:268-273` (`validHTTPSURL`); chained via `Sources/TunePresenceCore/Presence/PresenceController.swift:530-545`
- **Status suggestion:** **Fix before release** (host allowlist or private-address rejection); otherwise document

**Description.** `validHTTPSURL` only checks `scheme == "https"` and length ≤ 1024. It accepts `https://127.0.0.1:8443/…`, `https://localhost/…`, `https://[::1]/…`, `https://user:pass@host/…`, and even host-less forms like `https:///x`. `fetchArtworkData` then issues `URLSession.shared.data(for:)` with a 6 s timeout, up to 8 MB, following redirects with default policy (which can redirect from an attacker's HTTPS server to `http://169.254.169.254/…` or any internal HTTP service). The response is not returned to the caller, so this is **blind** SSRF.

It is not purely blind in one path: `PresenceController.startArtworkTask` tries the iTunes catalog first; on a miss, with `uploadLocalArtwork` on (default), it calls `music.fetchArtworkData()` and uploads the bytes to Litterbox (1 h, public) or ImgBB (permanent, public), and the resulting URL becomes the Discord `large_image`. So an internal HTTPS resource that fails the catalog match can be published to a public image host and shown on the user's Discord profile (anyone who can see the presence — friends via Gateway presence updates, or the user's own clients — can read that URL).

**Attack scenario.**
- Local process or rebound web page (SEC-03) sets `artworkURL` to `https://127.0.0.1:<port>/…` or an intranet host to probe internal services, trigger GET side effects, or measure timing.
- Combined with the upload path: internal HTTPS content is exfiltrated to a public host; if the attacker can observe the victim's Discord presence (e.g. is a friend), they learn the Litterbox/ImgBB URL and can fetch the content.
- Note the same "https URL from another app" fetch exists in `SpotifyBridge.fetchArtworkData` (`SpotifyBridge.swift:140-146`) and `MediaRemoteBridge.fetchArtworkData` (`MediaRemoteBridge.swift:105-112`); there the URL comes from another local app's now-playing info, which is a weaker vector, but the same hardening applies.

**Remediation.** Treat the artwork URL as untrusted and constrain the fetch:

```swift
static let allowedArtworkSuffixes = [
    ".googleusercontent.com", ".ggpht.com", ".ytimg.com",     // YouTube Music
    ".scdn.co", ".spotifycdn.com",                              // Spotify
    ".tidal.com",                                               // Tidal
    ".mzstatic.com",                                            // Apple catalog (if ever needed)
]

static func isAllowedArtworkURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty else { return false }
    if host == "localhost" || IPAddress.isLiteral(host) { return false }   // reject 127.0.0.1, ::1, 10/8, 192.168/16, 169.254/16, fc00::/7 …
    return allowedArtworkSuffixes.contains { host == String($0.dropFirst()) || host.hasSuffix($0) }
}
```

- Use a `URLSession` with a delegate that refuses redirects leaving the allowlist (`URLSessionTaskDelegate.urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)` → `completionHandler(nil)`).
- Simpler alternative for the extension path: do not call `fetchArtworkData`/upload for `source == .browser/.youtubeMusic/.spotify/.tidal` snapshots at all — the extension already gives a real artwork URL; rely on the catalog or the URL itself.
- Reject URLs with `user`/`password` components in `validHTTPSURL` and require a non-empty `host`.

---

### SEC-06 — "Copy diagnostics" includes the ImgBB API key in plaintext

- **Severity:** Medium
- **Location:** `Sources/TunePresence/AppModel.swift:229-233` (options JSON), `:205-241` (`copyDiagnostics`); `Sources/TunePresenceCore/Models/PresenceOptions.swift:78`
- **Status suggestion:** **Fix before release** (3 lines)

**Description.** `copyDiagnostics()` encodes `settings.presence` with `JSONEncoder` and appends it verbatim. `PresenceOptions` contains `imgbbAPIKey` (and the user's `discordClientID`, which is not secret). The report also includes the current track title/artist, artwork URL, and the last 10 minutes of log lines (which include titles/artists, SEC-09). The feature exists precisely so users paste the result into bug reports.

**Attack scenario.** User enables ImgBB, later pastes diagnostics into a public GitHub issue / Discord support thread. The ImgBB API key is published; anyone can upload images to the user's ImgBB account (and see/delete their uploads, depending on ImgBB's key scope). The key was also sitting in the clipboard until overwritten, readable by clipboard managers and other local processes.

**Remediation.** Redact before encoding:

```swift
var redacted = settings.presence
redacted.imgbbAPIKey = redacted.imgbbAPIKey.isEmpty ? "" : "<redacted>"
// optionally: redacted.detailsTemplate/stateTemplate are user text, fine to keep
```

Also label the options block as "Options (secrets redacted)" and consider not including `Now playing` title/artist unless the user opts in. Add a unit test asserting the copied string never contains the key.

---

### SEC-07 — ImgBB API key stored in plaintext `UserDefaults` and shown in a plain `TextField`

- **Severity:** Low
- **Location:** `Sources/TunePresence/AppSettings.swift:20-25, 96-100`; `Sources/TunePresenceCore/Models/PresenceOptions.swift:78, 120`; `Sources/TunePresence/Views/SettingsView.swift:588`
- **Status suggestion:** Fix soon (before a 1.1); document in the meantime

**Description.** `imgbbAPIKey` is part of `PresenceOptions`, persisted as JSON under `presenceOptions.v1` in `~/Library/Preferences/dev.tunepresence.app.plist`. The app is not sandboxed, so any process running as the user (and, with default home permissions, any process that can read the plist) can read it with `defaults read dev.tunepresence.app`. It is shown in a plain `TextField` (not `SecureField`), so it is visible on screen, in screenshots, and to screen-recording/shoulder-surfing. `discordClientID` is a public application ID and is fine in `UserDefaults`.

**Impact.** Low: an ImgBB key only grants image uploads to the user's ImgBB account (free tier), not account login. Still a credential, and users reuse strings.

**Remediation.**
- Store the key in the Keychain: `SecItemAdd`/`SecItemCopyMatching`/`SecItemUpdate` with `kSecClassGenericPassword`, `kSecAttrService = "dev.tunepresence.app"`, `kSecAttrAccount = "imgbb-api-key"`, `kSecAttrAccessible = kSecAttrAccessibleAfterFirstUnlock`. Migrate any existing value out of `PresenceOptions` on first launch and stop encoding `imgbbAPIKey` (make `CodingKeys` skip it or encode `""`).
- Use `SecureField("API key", text: …)` in `SettingsView` and add a "Reveal" toggle if desired.

---

### SEC-08 — Catalog cache uses default permissions; cache key is extension-controlled and unbounded

- **Severity:** Low
- **Location:** `Sources/TunePresenceCore/Catalog/ITunesCatalog.swift:179-189` (`cacheFileURL`), `:202-216` (`saveCache`), `:171-177` (`cacheKey`); `Sources/TunePresenceCore/Music/ExtensionBridge.swift:221-222` (`trackID`)
- **Status suggestion:** Fix soon

**Description.**
- `saveCache()` calls `createDirectory(withIntermediateDirectories: true)` and `data.write(to:options: .atomic)` with no attributes. Under the default umask (022) this yields a `0755` directory and `0644` file in `~/Library/Application Support/TunePresence/catalog-cache.json`, readable by other local users. Contents: cache keys (for extension tracks, the extension-supplied `trackID`, e.g. `youtube-music:dQw4w9WgXcQ`; otherwise `title|artist|album` normalised) and the resolved artwork/Apple Music URLs, with 7-day TTLs. That is a persistent listening-history file readable across users.
- `cacheKey(for:)` returns `nowPlaying.trackID` verbatim with no length limit. The extension path sets `trackID` straight from the payload (up to ~16 KB). Each distinct `trackID` creates a 7-day cache entry persisted to disk; a local sender can grow the file with a few hundred requests (bounded only by disk). Also, a spoofed `trackID` equal to a legitimate one (e.g. `youtube-music:<videoID>`) will hit/poison that track's cached artwork and links (local-only, cosmetic).

**Remediation.**
- Create the directory with `0700` and the file with `0600`:
  ```swift
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                          attributes: [.posixPermissions: 0o700])
  try data.write(to: cacheFileURL, options: .atomic)
  try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheFileURL.path)
  ```
- Cap `trackID` in `ExtensionBridge.ingest` (e.g. `String(trackID.prefix(128))`), and in `ITunesCatalog.cacheKey` bound the key length / hash long keys.
- Optional: cap the number of persisted cache entries (e.g. keep the 2 000 most recent).

---

### SEC-09 — Track titles/artists logged with `privacy: .public` into the unified log

- **Severity:** Low
- **Location:** `Sources/TunePresenceCore/Presence/PresenceController.swift:392` (details = title, state = "artist • album"), `Sources/TunePresence/ArtworkStore.swift:53-77` (track key = `trackID` or `title|artist|album`), `Sources/TunePresenceCore/Music/ExtensionBridge.swift:299-313` (port only)
- **Status suggestion:** Fix soon

**Description.** `os.Logger` interpolations marked `privacy: .public` are stored unredacted in the unified log and are visible to any process that can run `log show` (and collected in sysdiagnose). Today every presence update writes the track title and the "artist • album" line, and artwork lookups write the track key, so the user's listening history accumulates on disk in the system log. The app itself surfaces this via "Copy diagnostics" (`/usr/bin/log show --last 10m`). The README's "Local-first" claim (SEC-10) does not mention it.

**Remediation.** Mark track-derived values `privacy: .private` (or `%{public}@` only for non-identifying flags):

```swift
logger.info("Presence updated [artwork: \(desired.assets?.largeImage != nil ? "yes" : "no", privacy: .public), progress: \(desired.timestamps != nil ? "yes" : "no", privacy: .public)]")
logger.debug("Presence text: \(desired.details ?? "-", privacy: .private) — \(desired.state ?? "-", privacy: .private)")
```

Same for `ArtworkStore` (log `source` and byte count publicly; keep `key` private). Diagnostics will then show redacted lines, which is the right default.

---

### SEC-10 — Privacy claims contradict behaviour; extension and loopback listener undocumented

- **Severity:** Low
- **Location:** `README.md:31` ("Local-first — track metadata goes only to your local Discord client…"), `README.md:75-85` ("How it works" diagram and module list), `README.md` (no mention of `extension/`, `127.0.0.1:47391`, YouTube Music / Tidal web / Spotify web, MediaRemote); `docs/feature-comparison.md` (no extension mention)
- **Status suggestion:** **Fix before release**

**Description.** The README is written for the Apple Music-only v1.0 app. Since then:
1. The app starts a loopback HTTP listener on `127.0.0.1:47391` unconditionally at launch (`SourceCoordinator.swift:105`) and accepts now-playing data from the browser extension.
2. `extension/` ships content scripts for `music.youtube.com`, `open.spotify.com` and `listen.tidal.com` that read Media Session metadata, DOM nodes and media elements, and send title, artist, album, timing, artwork URL and the page URL to the local app every ~2 s.
3. "track metadata goes only to your local Discord client" is inaccurate: title/artist/album are sent to `itunes.apple.com` for catalog matching (for every source, including extension tracks), and artwork bytes (local **or fetched from the payload's `artworkURL`**) are uploaded to `litterbox.catbox.moe` (public, 1 h) or `api.imgbb.com` (public, permanent).
4. Logging (SEC-09) and diagnostics (SEC-06) keep track metadata outside the Discord client.
5. The README says "Apple Music on your Discord profile" and lists Apple Music as a requirement, while the app now also reads Spotify desktop via AppleScript, MediaRemote (Tidal desktop, other players, browsers), and the browser extension. Automation permission for Spotify is not mentioned.

**Impact.** Users and reviewers (including the Chrome Web Store reviewer, if the extension is published) are given an incomplete picture of what data leaves the machine and where. This is a trust/reputation issue for an open-source privacy-sensitive tool.

**Remediation.** Add a "Privacy" and a "Browser extension" section:
- exactly what is sent where: Discord (local socket), `itunes.apple.com` (title/artist/album as search terms), Litterbox/ImgBB (artwork bytes only on catalog miss), and that the local listener is `127.0.0.1`-only.
- what the extension reads (the three sites, Media Session + DOM + media element), what it sends (fields listed above, heartbeat ~2 s, page URL), what it does not do (no remote code, no `tabs`, no browsing history, storage is `chrome.storage.session` only).
- the listener, the `X-TunePresence: 1` header and its limits (a local process can still talk to it).
- logging/diagnostics retention.
- correct the "Local-first" bullet and the architecture diagram (add `ExtensionBridge`, `SourceCoordinator`, `SpotifyBridge`, `MediaRemoteBridge`, `extension/`).

---

### SEC-11 — Release workflow: workflow-wide `contents: write`, mutable action tags, persisted checkout credentials

- **Severity:** Low
- **Location:** `.github/workflows/release.yml:8-9` (`permissions: contents: write`), `:15` (`actions/checkout@v4`), `:27` (`actions/upload-artifact@v4`), `:34` (`softprops/action-gh-release@v2`)
- **Status suggestion:** **Fix before release** (cheap)

**Description.**
- `permissions: contents: write` is set at workflow level, so the `swift test` and `build_app.sh` steps (and every action) run with a token that can write to the repository, create releases, and push. Only the release step needs it.
- All three actions are referenced by mutable tags. `softprops/action-gh-release` is third-party and receives the write token; a compromised or retagged release of it could publish arbitrary release assets or modify the repo. `actions/checkout` persists the token in `.git/config` by default (`persist-credentials: true`), so build scripts and tests can read it.
- Good news: no `pull_request_target`, no secrets in the workflow, no `${{ github.* }}` interpolation inside `run:` blocks (no script injection via tag names or commit messages), and the release step is gated on `refs/tags/v*` so `workflow_dispatch` on `main` cannot publish.

**Attack scenario.** Supply-chain compromise of `softprops/action-gh-release@v2` (or a hijacked `actions/*` tag) → attacker publishes a backdoored `TunePresence-1.0.0.zip` to the GitHub release, which users then download and ad-hoc-run. Tag-based triggers mean only maintainers can start the workflow, so this is the main exposure.

**Remediation.**

```yaml
permissions:
  contents: read

jobs:
  build:
    runs-on: macos-15
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683 # v4.2.2
        with:
          persist-credentials: false
      - run: swift --version
      - run: swift test
      - run: ./scripts/build_app.sh --zip
      - uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02 # v4.6.2
        with:
          name: TunePresence
          path: dist/*.zip
  release:
    needs: build
    if: startsWith(github.ref, 'refs/tags/v')
    runs-on: macos-15
    permissions:
      contents: write
    steps:
      - uses: actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093 # v4.3.0
        with:
          name: TunePresence
          path: dist
      - uses: softprops/action-gh-release@<full-commit-sha> # v2.x.y
        with:
          files: dist/*.zip
          generate_release_notes: true
```

(Pin each SHA to the actual release commit at the time of the fix and keep the version in a comment; enable Dependabot for `github-actions` to keep them current.)

---

### SEC-12 — Ad-hoc signing, no hardened runtime, no notarization; Gatekeeper behaviour undocumented

- **Severity:** Low
- **Location:** `scripts/build_app.sh:41-44`; `.github/workflows/release.yml:23-37`; `README.md` "Install" section
- **Status suggestion:** Accept & document for 1.0; fix soon with Developer ID

**Description.** The release pipeline builds the app and signs it ad-hoc (`codesign --force --sign -`), with no hardened runtime (`--options runtime`), no Team ID, no notarization and no stapling (confirmed with `codesign -dvvv dist/TunePresence.app`: `flags=0x2(adhoc)`, `TeamIdentifier=not set`). The GitHub release publishes that zip. Anyone who downloads it gets Gatekeeper's "Apple cannot check it for malicious software" block (or "damaged" if the quarantine flag is set in some browsers); the README does not say what to expect, so users will search for how to bypass Gatekeeper, and there is no cryptographic link between the published binary and the source. Ad-hoc signing also means the Automation (TCC) grant resets on every rebuild (README already notes this).

**Impact.** Not a code vulnerability, but a distribution-integrity and user-safety gap: a release asset could be swapped or tampered with and users have no signature to check; "how do I open this unsigned app" advice is exactly what malware authors rely on.

**Remediation.**
- Short term: in README "Install", state that the build is ad-hoc signed and not notarized, give the exact first-launch steps (System Settings → Privacy & Security → Open Anyway, or right-click → Open), and publish SHA-256 checksums alongside the zip (a `shasum -a 256 dist/*.zip > dist/SHA256SUMS.txt` step and upload it). Add `--options runtime --timestamp` to `codesign` only once a Developer ID identity exists.
- Medium term: enroll in the Apple Developer Program, sign with a Developer ID Application certificate, enable the hardened runtime, notarize with `notarytool`, and staple (`xcrun stapler staple`). Keep `com.apple.security.automation.apple-events` and any JIT exceptions in an entitlements file. Then remove the ad-hoc instructions.

---

### SEC-13 — Extension `onMessage` does not verify the sender; null-tab pass-through

- **Severity:** Low
- **Location:** `extension/background.js:280-296` (listener), `:216-225` (`handleNowPlaying` null-tab branch), `:239-247` (`handleStopped` null-tab branch)
- **Status suggestion:** Fix soon (defence in depth)

**Description.** The worker accepts `tp-now-playing`, `tp-stopped` and `tp-ping` from any message that reaches `onMessage`. In Chrome, messages from web pages never reach `onMessage` unless `externally_connectable` is declared (it is not), and messages from *other extensions* go to `onMessageExternal`, which is not registered — so this is not directly exploitable today. However:
- there is no `sender.id === chrome.runtime.id` check and no check that `sender.url` is one of the three content-script origins;
- the `tabId === null` branch deliberately forwards any payload that has no tab (a "manual test from the worker console" path) and lets it claim or clear ownership, bypassing the tab-ownership rules;
- the payload is validated (`sanitizeNowPlaying`: title required, strings sliced, https-only URLs ≤ 1024, finite positive numbers, state coerced to `playing`/`paused`) — this part is good and should be kept, but it is the only gate.

**Remediation.**

```js
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!sender || sender.id !== chrome.runtime.id) return false;
  if (typeof sender.url !== 'string' || !/^https:\/\/(music\.youtube\.com|open\.spotify\.com|listen\.tidal\.com)\//.test(sender.url)) {
    return false; // extension pages (console tests) have chrome-extension:// URLs; allow only if you want that
  }
  ...
});
```

and drop or gate the `tabId === null` pass-through (or require `sender.url.startsWith('chrome-extension://' + chrome.runtime.id)`). Add a comment in the manifest/README that the extension is MV3 with the default CSP and loads no remote code.

---

### SEC-14 — Loopback listener is always on; port can be squatted; `/v1/ping` is unauthenticated

- **Severity:** Low
- **Location:** `Sources/TunePresenceCore/Music/SourceCoordinator.swift:105` (`extensionBridge.start()` in `init`), `Sources/TunePresenceCore/Music/ExtensionBridge.swift:277-315` (listener), `:362-365` (`GET /v1/ping`), `:372` (static header)
- **Status suggestion:** Accept & document; add an opt-out toggle soon

**Description.**
- The listener starts for every user on every launch, even if they never install the extension. That is permanent local attack surface (SEC-01/02/03/05) for an optional feature.
- `X-TunePresence: 1` is a CSRF guard, not authentication. Any local process can send the same header, so it can (a) spoof what the user's Discord shows, (b) trigger outbound fetches, (c) crash the app (SEC-01). This is inherent to a static, open-source protocol with no pairing; a same-user process can already do most things, so it is acceptable if documented.
- First-bind-wins: if another process binds `127.0.0.1:47391` before TunePresence, the app's listener fails (`status == .failed`, visible in diagnostics) and the extension will happily POST the user's now-playing data to the squatter. `allowLocalEndpointReuse = true` maps to `SO_REUSEADDR`, not `SO_REUSEPORT`, so it does not let a second process share the port on macOS.
- `GET /v1/ping` requires no header and returns `200 ok`, so any local process or web page can use it as a "is TunePresence running?" oracle (no CORS headers, so a web page cannot read the body cross-origin, but the timing/status is still usable with `no-cors`).

**Remediation.**
- Add a setting "Browser extension bridge" (default on only if desired; at minimum let users turn it off) and show the listener state in Settings → Advanced. Do not start it in `SourceCoordinator.init` when disabled.
- Require `X-TunePresence: 1` on `/v1/ping` too (the extension already sends it, `background.js:266`), and validate `Host` (SEC-03).
- In the UI, surface "Port 47391 is in use by another app" clearly when the listener fails, so a squatter does not go unnoticed.
- Document in the README that the endpoint is not authenticated against local processes and what that means.

---

### SEC-15 — Response bodies from iTunes, ImgBB and Litterbox are read without a size cap

- **Severity:** Low
- **Location:** `Sources/TunePresenceCore/Catalog/ITunesCatalog.swift:584` (`session.data(for:)` then decode), `Sources/TunePresenceCore/Artwork/ImgBBUploader.swift:40` + `:108-127`, `Sources/TunePresenceCore/Artwork/LitterboxUploader.swift:86` + `:109-124`
- **Status suggestion:** Fix soon (low effort)

**Description.** `URLSession.data(for:)` buffers the entire response body in memory before the code looks at it. iTunes search results, ImgBB JSON, and Litterbox's plain-text URL are all read this way with no limit. TLS + ATS protect against network attackers, so this is only reachable via a compromised or buggy upstream (or a misdirected captive portal for iTunes, which is explicitly mentioned in the code comment). A multi-hundred-MB response would spike memory; the decoded iTunes `results` array is also unbounded in count.

**Remediation.** Use `session.bytes(for:)`, count bytes while iterating, and abort past a cap (e.g. 2 MB for iTunes, 64 KB for upload responses):

```swift
let (bytes, response) = try await session.bytes(for: request)
var data = Data(); data.reserveCapacity(16 * 1024)
for try await byte in bytes {
    data.append(byte)
    if data.count > 2 * 1024 * 1024 { throw URLError(.dataLengthExceedsMaximum) }
}
```

(Or check `response.expectedContentLength` first and still enforce the cap while reading.)

---

### SEC-16 — `extension/manifest.json`: permissions and scope are minimal (Info)

- **Severity:** Info
- **Location:** `extension/manifest.json:1-24`
- **Status suggestion:** Accept; add icons and a minimum Chrome version before publishing to the Web Store

**Observations (positive).**
- `permissions: ["storage"]` only; `host_permissions: ["http://127.0.0.1:47391/*"]` only. No `tabs`, `activeTab`, `scripting`, `webRequest`, `cookies`, or `<all_urls>`.
- Content script is scoped to exactly `https://music.youtube.com/*`, `https://open.spotify.com/*`, `https://listen.tidal.com/*`, `run_at: document_idle`, `all_frames: false`, no `world: "MAIN"`.
- Manifest V3: default extension CSP (no `unsafe-eval`, no remote scripts); no `web_accessible_resources`; no remote code, no `eval`, no `new Function`, no inline event handlers in `content.js`/`background.js`.
- `content.js` runs in the isolated world, never calls page functions, never writes to the DOM, wraps everything in try/catch, truncates text to 256 chars, and normalizes URLs to `https` ≤ 1024 chars. `background.js` re-validates and truncates (`sanitizeNowPlaying`) before `fetch`.
- Storage: only `chrome.storage.session` (memory, cleared on browser restart) for a small debug status; no persistent browsing data.

**Gaps / nits.** No `icons` (Chrome Web Store requires them), no `minimum_chrome_version`, no `extension/README.md` explaining install (Load unpacked) and permissions. The manifest declares no `action` popup; `tp-ping` is only reachable from the service-worker console (`await chrome.runtime.sendMessage({type:'tp-ping'})`) — fine, but document it. When publishing, the Chrome Web Store listing's privacy disclosure must mention that the extension reads playback metadata on the three listed sites and sends it to `127.0.0.1`.

---

### SEC-17 — AppleScript bridges: no injection surface (Info)

- **Severity:** Info
- **Location:** `Sources/TunePresenceCore/Music/MusicBridge.swift:49-199, 173-192`; `Sources/TunePresenceCore/Music/SpotifyBridge.swift:26-114`
- **Status suggestion:** Accept

**Observations.** Every script is a compile-time constant. The only interpolated value anywhere is the seek target: `String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clamped)` where `clamped` is `guard seconds.isFinite, seconds > 0 else { return 0 }`. A `Double` formatted with `%.3f` in the POSIX locale cannot contain quotes, backslashes, newlines, or `&`/`run script`, and the `>`/`isFinite` guard excludes `nan`/`inf`/`-0.0`. Track titles, artists and extension payloads are only ever *returned* from AppleScript as descriptors, never embedded into script source. `NSAppleScript` errors are swallowed; `MusicBridge` checks `isMusicRunning` before sending commands so a stray command cannot launch Music. No issue.

---

### SEC-18 — MediaRemoteBridge `dlopen` and private API use (Info)

- **Severity:** Info
- **Location:** `Sources/TunePresenceCore/Music/MediaRemoteBridge.swift:38, 52-79, 95-113`
- **Status suggestion:** Accept; document the private-API dependency

**Observations.** `dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)` uses an absolute path under SIP-protected `/System`, so there is no dyld search-path hijack; the handle is intentionally never closed (the framework stays loaded for process lifetime, which is fine). Each `dlsym` result is nil-checked before `unsafeBitCast`, and the declared signatures match the well-known MediaRemote C API. `fetchArtworkData` only fetches `https://` artwork identifiers with a 6 s timeout and an 8 MB cap (same allowlist advice as SEC-05 applies). The real risk is non-security: private frameworks can change in any macOS update, and App Store review would reject it. Note it in the README ("uses the private MediaRemote framework; may break in a future macOS").

---

### SEC-19 — Uploaders: endpoints and response parsing (Info)

- **Severity:** Info
- **Location:** `Sources/TunePresenceCore/Artwork/LitterboxUploader.swift:41, 109-124, 170-176`; `Sources/TunePresenceCore/Artwork/ImgBBUploader.swift:6, 23-27, 108-127`
- **Status suggestion:** Accept

**Observations.** Both endpoints are hardcoded `https` URLs; no user-supplied host is ever contacted for uploads. Multipart bodies are built from fixed field names, a sanitized ASCII filename extension, and magic-byte-sniffed MIME types, so no CRLF/header injection. Litterbox responses are validated as a single whitespace/control-free `https` URL ≤ 2048 chars. ImgBB's response check is slightly weak (`hasPrefix("https://")` + `URL(string:)`), but it comes over TLS from `api.imgbb.com`; tightening to `url.host == "i.ibb.co"` (or `*.ibb.co`) is a one-line improvement. Per ImgBB's API, the key is sent as `?key=…` on a POST over TLS; it can therefore appear in URL-level logs or crash reports (the app itself doesn't log URLs). Acceptable, but a reason not to treat the key as high-value (SEC-07). The uploaders send whatever bytes they are given, including bytes fetched from the extension's `artworkURL` — see SEC-05.

---

### SEC-20 — Repository hygiene, dependencies, debug identifiers (Info)

- **Severity:** Info
- **Location:** `Package.swift`, `.gitignore`, `Sources/TunePresence/DebugSnapshot.swift:44`, `git log`
- **Status suggestion:** Accept

**Observations.**
- **Zero third-party Swift packages:** `Package.swift` declares only local targets (`TunePresenceCore`, `TunePresenceL10n`, `TunePresence`, two test targets), no `dependencies:`. Network/IO code uses only Foundation, Network, Darwin, os and AppKit. That is a genuinely small supply chain.
- **`.gitignore`** covers `.build/`, `dist/`, `.swiftpm/`, `References/`, `*.xcodeproj`, `.DS_Store`. `References/` (cloned prior-art repos) and the built `dist/` zip are ignored and untracked — confirmed with `git check-ignore`. `docs/`, `extension/`, `.github/` are intended to be tracked. No `.env`, keys, or credentials are tracked; a grep for key/token/secret patterns found none.
- **Git history** — before publishing, all commits were rewritten to the repository owner's GitHub identity (`yakisoba0728 <yakihyuk0728@gmail.com>`), replacing the placeholder local author used during development.
- **Personal handle in a DEBUG-only block:** `DebugSnapshot.swift:44` hardcodes `username: "yakihyuk0728"` in the demo `DiscordUser` (compiled only under `#if DEBUG`). It is not a secret, and the GitHub handle already appears in `SettingsView.swift:763` / `DesignSystem.swift:7`, but if you'd rather not ship it, change it to a neutral demo name.
- `DebugSnapshot.runIfRequested()` only exists in `#if DEBUG`; release builds ignore `--snapshot`/`--show-window`.
- **`Resources/Info.plist`:** `LSUIElement` true (no Dock icon by default), no `NSAppTransportSecurity` exception (ATS defaults apply — everything outbound is HTTPS), `NSAppleEventsUsageDescription` present and accurate for Apple Music; if Spotify automation is now a user-facing feature, the string mentions only Apple Music — consider mentioning Spotify too. No `com.apple.security.app-sandbox` or entitlements file (not sandboxed), which is why the Keychain/UserDefaults/cache-permission findings matter.

---

## Hardening checklist

**Before publishing the repository**
- [ ] **SEC-01** Clamp `duration`, `position`, `timestamp` in `ExtensionBridge.ingest`; make `ActivityBuilder`'s ms conversion overflow-safe; add tests with `1e300`.
- [ ] **SEC-02** Per-connection deadline (~5 s), connection cap (64, `listener.newConnectionLimit` + `accept` guard), explicit 413 for `Content-Length > 16 KB`; test a stalled client.
- [ ] **SEC-03** Validate `Host` (`127.0.0.1:<port>` / `localhost:<port>`) on every route, including `/v1/ping`; reject others with 421. Optionally reject non-`chrome-extension://` `Origin` if present.
- [ ] **SEC-04** `getsockopt(SOL_LOCAL, LOCAL_PEERCRED)` → `cr_uid == getuid()` after `connect()`; drop `/tmp` from the socket search order (or keep it only with the check).
- [ ] **SEC-05** Allowlist artwork hosts for the extension path, reject IP literals/localhost/userinfo, refuse cross-host redirects, or skip upload for extension-sourced remote artwork.
- [ ] **SEC-06** Redact `imgbbAPIKey` in `copyDiagnostics()`; add a test.
- [ ] **SEC-10** Update README: privacy section, browser extension section, loopback listener, data flows (iTunes, Litterbox, ImgBB, Discord, logs), correct "Local-first" bullet, add the new modules to "How it works".
- [ ] **SEC-11** Workflow-level `permissions: contents: read`; `contents: write` only on a release job/step; pin all actions to full commit SHAs; `persist-credentials: false`.
- [ ] **SEC-12** README: explain ad-hoc signing / Gatekeeper first-launch steps; publish SHA-256 checksums with the release zip.
- [ ] **SEC-13** Add `sender.id === chrome.runtime.id` (+ URL allowlist) check in `background.js`; gate the `tabId === null` pass-through.

**Soon after (1.0.x / 1.1)**
- [ ] **SEC-07** Move `imgbbAPIKey` to the Keychain (with migration) and use `SecureField`.
- [ ] **SEC-08** `0700` cache directory / `0600` cache file; cap `trackID` length and cache key length.
- [ ] **SEC-09** `privacy: .private` for titles/artists/track keys in all `Logger` calls.
- [ ] **SEC-14** Settings toggle to disable the extension listener (and don't start it when off); require the header on `/v1/ping`; surface listener failure (port in use) in the UI.
- [ ] **SEC-15** Stream/cap response bodies from iTunes, ImgBB and Litterbox.
- [ ] **SEC-19** Tighten ImgBB response host check to `*.ibb.co`.
- [ ] **SEC-16** Add extension icons, `minimum_chrome_version`, and `extension/README.md` (install steps, permissions rationale, ping test via the service-worker console).
- [ ] **SEC-12** Developer ID signing, hardened runtime (`--options runtime`), notarization + stapling, entitlements file; remove ad-hoc instructions from README.
- [ ] **SEC-18** Document the private MediaRemote dependency and its OS-update fragility in README.
- [ ] **SEC-20** Optionally replace the DEBUG demo handle; update `NSAppleEventsUsageDescription` to mention Spotify if it remains a first-class source.

**Keep as-is (verified good)**
- Loopback binding is explicit (`NWEndpoint.hostPort(host: .ipv4(.loopback), port:)`); no `0.0.0.0`/`::` listener.
- No CORS headers are emitted; `OPTIONS` is not handled; `Connection: close` and one request per connection (no keep-alive, so no request smuggling between pipelined requests); body capped at 16 KB, whole request at 24 KB.
- Header check + JSON content-type check + `JSONDecoder` into a typed struct with a required `title`.
- `ActivityBuilder` truncates all Discord text to 128 chars and validates link schemes; `https`-only for images.
- Extension manifest is minimal; no `eval`/remote code; content scripts are read-only and isolated; payload re-validated in the worker.
- AppleScript is entirely static apart from a clamped POSIX-formatted seek time.
- `MediaRemoteBridge` uses an absolute SIP-protected `dlopen` path with nil-checked `dlsym`.
- Uploaders use hardcoded HTTPS endpoints, magic-byte format detection and sanitized multipart fields.
- Zero third-party Swift packages; `References/`, `dist/`, `.build/` gitignored; no secrets in the tree or workflow; no `pull_request_target`; no `${{ }}` interpolation into `run:` steps.

---

## What I would fix before publishing the repo

**Code (small, localised changes):** SEC-01 (crash), SEC-02 (timeouts/cap/413), SEC-03 (`Host` check), SEC-04 (peer-UID check), SEC-05 (artwork host allowlist / no upload of remote-fetched artwork), SEC-06 (redact ImgBB key in diagnostics), SEC-13 (extension sender check).

**Docs/config:** SEC-10 (README privacy + extension + listener), SEC-11 (workflow permissions + SHA pins), SEC-12 (Gatekeeper/ad-hoc note + checksums).

Everything else (Keychain storage, cache permissions, log privacy, listener toggle, response caps, notarization) can follow in 1.0.x/1.1 without blocking publication, as long as it is tracked and, where relevant, documented.

---

## Remediation status (after this audit)

| ID | Status | Fix / decision |
|---|---|---|
| SEC-01 | ✅ Fixed | Numeric clamps in `ExtensionBridge.ingest` and `ActivityBuilder.safeMilliseconds`; covered by tests. |
| SEC-02 | ✅ Fixed | 5 s per-connection deadline (408), max 16 concurrent connections, oversized declared `Content-Length` rejected immediately with 413. |
| SEC-03 | ✅ Fixed | `Host` header must be `127.0.0.1:<port>` or `localhost:<port>`; otherwise 403. Verified by a raw-socket test. |
| SEC-04 | ✅ Fixed | `DiscordIPCClient` verifies the peer UID with `getpeereid()` and refuses sockets owned by another user. |
| SEC-05 | ✅ Fixed | New `SafeURL` (public HTTPS only: no loopback/private/link-local/reserved IPs, no credentials, port 443 only) and `SafeImageDownloader` (re-validates every redirect). Used by ExtensionBridge, SpotifyBridge, MediaRemoteBridge and ArtworkStore. |
| SEC-06 | ✅ Fixed | ImgBB API key is replaced with `<redacted>` in copied diagnostics. |
| SEC-07 | ◐ Accepted (low) | Input field is now a `SecureField`. Storage stays in `UserDefaults` for now: the key is a free, low-sensitivity ImgBB key and Keychain ACL prompts would be triggered by ad-hoc signed rebuilds. Keychain storage is planned with Developer ID signing. |
| SEC-08 | ✅ Fixed | Cache directory 0700 / file 0600; cache keys bounded to 200 chars via stable hash. |
| SEC-09 | ✅ Fixed | Track titles/artists/account name are logged with `privacy: .private`. |
| SEC-10 | ✅ Fixed | README "Privacy & network" section rewritten; extension and loopback endpoint documented. |
| SEC-11 | ✅ Fixed | Workflows use least-privilege permissions, pin actions by commit SHA, disable persisted credentials; CI workflow added. |
| SEC-12 | ◐ Documented | Ad-hoc signing and Gatekeeper first-launch workaround documented in README; Developer ID notarization + hardened runtime planned. |
| SEC-13 | ✅ Fixed | `background.js` rejects messages whose `sender.id` is not this extension or whose URL is not an extension page / one of the three supported origins. |
| SEC-14 | ◐ Accepted (low) | Listener runs while the app runs, retries on port conflicts and only accepts hardened loopback requests. A settings toggle is planned. |
| SEC-15 | ◐ Accepted (low) | Catalog/upload endpoints are fixed HTTPS hosts; response handling already bounds artwork downloads (8 MB). Explicit response caps for catalog JSON / upload responses are planned. |
| SEC-16 – SEC-20 | ℹ️ Verified | No change needed. |
