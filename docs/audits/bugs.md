# TunePresence — Bug-Hunting Code Review

| | |
|---|---|
| **Date** | 2026-12-21 |
| **Reviewer** | Senior Swift/macOS engineering review (read-only; no source files modified) |
| **Target** | Working tree at `HEAD e00740d` plus uncommitted multi-source work (SourceCoordinator, Spotify/Tidal/MediaRemote/Extension bridges, browser extension, menu-bar icon modes) |
| **Scope** | `Sources/TunePresenceCore/` (all files), `Sources/TunePresence/` (all files), `Sources/TunePresenceL10n/` (spot-check + automated placeholder scan), `extension/` (`manifest.json`, `content.js`, `background.js`), `Tests/` |
| **Method** | Full read of every in-scope file; `swift test` run once; standalone Swift probe for `[weak self]` in `deinit`; Python scan of all 21 localization tables against English for `%@`/template-token mismatches; review of test names/bodies for coverage. No dynamic instrumentation of the running app, no browser run of the extension. |
| **Baseline** | `swift test`: **227 tests, 2 skipped** (opt-in live Discord tests, `TUNEPRESENCE_LIVE_DISCORD_TESTS=1`), **0 failures**, 137.9 s |

> Overlap note: `docs/audits/security.md` (SEC-01) independently found the `Int(Double)` trap described in BUG-01. It is repeated here because it is a crash, not only a hardening item. Everything else below is distinct from that report.

---

## Summary

| ID | Severity | Area | Title |
|---|---|---|---|
| BUG-01 | **High** | ExtensionBridge / ActivityBuilder | Unvalidated `duration`/`timestamp` from loopback POST traps in `Int(Double)` → app crash |
| BUG-02 | **High** | SourceCoordinator | Paused-source poll throttling yields `nil` snapshots → presence and UI flicker every few ticks |
| BUG-03 | **High** | PresenceController | Transient artwork failures cached forever as `.unavailable`; in-flight task writes stale results back after cache clear / option change |
| BUG-04 | **High** | AppModel / TunePresenceApp | "Only while playing" mode removes the menu bar icon on pause, closing the popover mid-interaction (no Dock fallback) |
| BUG-05 | **Medium** | SettingsView | "Upload local artwork when there is no match" toggle is disabled exactly when catalog artwork is turned off |
| BUG-06 | **Medium** | SpotifyBridge | Timeout starts at enqueue on a serial queue → commands can expire before running and still execute later |
| BUG-07 | **Medium** | ExtensionBridge / SourceCoordinator | `stop()` from `deinit` is a no-op (`[weak self]` is nil in `deinit`); listener handler strongly captures listener |
| BUG-08 | **Medium** | ExtensionBridge / content.js | Paused browser track disappears after 45 s on a hidden tab because Chromium throttles the 2 s heartbeat to 1/min |
| BUG-09 | **Medium** | content.js | `trackID` derived from `/track/<id>` URL goes stale when playback moves on without a URL change → wrong artwork/links |
| BUG-10 | **Low** | ActivityBuilder | "Include AirPlay output in status" silently has no effect when a custom template is enabled without `{device}` |
| BUG-11 | **Low** | ActivityBuilder | Template replacement is sequential → `{artist}`/`{album}` text inside a track title gets expanded |
| BUG-12 | **Low** | ITunesCatalog | Catalog cache key omits source (and storefronts) → cross-source collisions possible, misses shared |
| BUG-13 | **Low** | ITunesCatalog | One cancelled waiter cancels the shared in-flight lookup for every other waiter |
| BUG-14 | **Low** | SpotifyBridge | Cached artwork URL survives a track change; duration heuristic misreads tracks shorter than 3 s |
| BUG-15 | **Low** | ArtworkStore / SourceCoordinator | Artwork is fetched from whatever source is active *now* and stored under the previous track's key |
| BUG-16 | **Low** | ExtensionBridge | Listener never retries after a bind failure (port occupied); `listener` touched unsynchronized in `deinit` |
| BUG-17 | **Low** | SettingsView / AppModel | "Cache cleared" / "Diagnostics copied" confirmations never reset; diagnostics can spawn concurrent `log show` processes |
| BUG-18 | **Low** | PresenceController | `stop()` teardown task can clobber a subsequent `start()`; in-flight artwork tasks are not cancelled |

---

## Findings

### BUG-01 — Unvalidated `duration`/`timestamp` from the loopback endpoint crash the app

- **Severity:** High (crash; any local process, or a web page that passes the header check via DNS rebinding, can trigger it)
- **Files:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:213-220`, `Sources/TunePresenceCore/Discord/ActivityBuilder.swift:109-115`

**What's wrong.** `ingest(_:)` accepts any finite JSON number for `duration`, `position` and `timestamp`:

```swift
let duration = max(0, payload.duration ?? 0)              // 1e308 is a valid JSON number
let position = min(max(0, payload.position ?? 0), duration > 0 ? duration : .greatestFiniteMagnitude)
...
sampledAt = Date(timeIntervalSince1970: timestamp / 1000) // 1e300 → Date far in the future
```

`ActivityBuilder` then converts to `Int` without a range check:

```swift
let startSeconds = nowPlaying.sampledAt.timeIntervalSince1970 - max(0, nowPlaying.position)
let start = Int((startSeconds * 1000).rounded())
let end = start + Int((nowPlaying.duration * 1000).rounded())   // Int(inf) → trap
```

**Reproduction.** `curl -X POST http://127.0.0.1:47391/v1/now-playing -H 'X-TunePresence: 1' -H 'Content-Type: application/json' -d '{"title":"x","state":"playing","duration":1e308}'` → `duration * 1000` overflows to `+inf` → `Int(inf)` traps (`Double value cannot be converted to Int because it is either infinite or NaN`). Same with `"timestamp":1e300` (negative overflow) or a huge `position` combined with a future timestamp. Even without a crash, a far-future `timestamp` makes `position(at:)` saturate at `duration` and a far-past one pins it at 0.

**Suggested fix.** Clamp at the boundary and make the builder total:

```swift
// ExtensionBridge.ingest
let duration = (payload.duration ?? 0).isFinite ? min(max(0, payload.duration ?? 0), 86_400) : 0
let rawPosition = (payload.position ?? 0).isFinite ? max(0, payload.position ?? 0) : 0
let ts = payload.timestamp ?? 0
let sampledAt = ts.isFinite && ts > 0 && abs(receivedAt.timeIntervalSince1970 - ts / 1000) < 3600
    ? Date(timeIntervalSince1970: ts / 1000) : receivedAt

// ActivityBuilder
private static func safeMilliseconds(_ seconds: Double) -> Int {
    guard seconds.isFinite else { return 0 }
    return Int(min(max((seconds * 1000).rounded(), -9e15), 9e15))
}
```

(Related: the security report's SEC-02 notes the same endpoint has no read timeout; fixing both together is sensible.)

---

### BUG-02 — Paused-source throttling returns `nil`, so paused playback flickers

- **Severity:** High (user-visible: Discord presence and popover blink; controls vanish)
- **Files:** `Sources/TunePresenceCore/Music/SourceCoordinator.swift:143-161`, `:169-179`, `:233-253`

**What's wrong.** To save AppleScript calls, paused Apple Music is re-polled only every 5th tick and paused Spotify every 3rd tick. On the skipped ticks the local snapshot variables stay `nil`, and `nil` is fed to `SourceSelector.choose` as "this source is not playing anything":

```swift
var appleMusicSnapshot: NowPlaying?
if preferences.appleMusic, shouldPollAppleMusic() {          // false on 4 of 5 ticks while paused
    appleMusicSnapshot = await appleMusic.fetchNowPlaying()
    ...
}
...
guard let choice = SourceSelector.choose(..., appleMusicSnapshot: appleMusicSnapshot, ...) else {
    setActive(nil, supportsControl: true)                    // ← active source cleared
    return nil                                               // ← PresenceController sets nowPlaying = nil
}
```

`PresenceController.performRefreshPass()` unconditionally assigns `nowPlaying = snapshot` and clears the presence when the snapshot is `nil` (`PresenceController.swift:323-326, 359-362`).

**Why it matters / reproduction.**
1. Apple Music paused with "Show when paused" on (the default for `showWhenPaused` is off, so this is the opt-in case): tick 1 publishes "Paused — still showing"; ticks 2-4 return `nil` → Discord presence is cleared, popover shows "Not playing" + "Open Apple Music", playback controls disappear; tick 5 shows paused again. Repeats forever. Spotify paused: 2 of every 3 ticks blank.
2. Worse with two paused players: paused Apple Music plus a paused Chrome tab → on Apple Music poll ticks the paused Apple Music wins (priority order), on skipped ticks the system snapshot (Chrome) wins → the presence alternates between the two tracks every other second.
3. `canControlPlayback` flips to `true` on the skipped ticks, so `ProgressSection`/`transportControls` unmount and remount.

Nothing in `SourceSelectorTests` covers this because the throttle lives in `SourceCoordinator`, not in the pure selector.

**Suggested fix.** Cache the last snapshot and reuse it while throttled, and only clear when a real poll says nothing is playing:

```swift
private var appleMusicSnapshot: NowPlaying?   // last observed
private var spotifySnapshot: NowPlaying?

if preferences.appleMusic {
    if shouldPollAppleMusic() { appleMusicSnapshot = await appleMusic.fetchNowPlaying() }
} else {
    appleMusicSnapshot = nil
}
// same for Spotify (cleared when !spotifyRunning)
```

---

### BUG-03 — Artwork negative-cache is permanent, and stale in-flight tasks re-populate the cache after invalidation

- **Severity:** High (wrong/absent artwork and links for the rest of a track, sometimes for the whole session)
- **Files:** `Sources/TunePresenceCore/Presence/PresenceController.swift:492-520`, `:530-556`, `:244-250`, `:483-487`

**What's wrong (two related defects).**

1. *Permanent negative cache.* `artwork(for:)` treats every `nil` task result as `.unavailable` and caches it with no expiry:

   ```swift
   self.artworkCache[key] = result.map { .resolved($0.artwork, expiresAt: $0.expiresAt) } ?? .unavailable   // line 555
   ...
   case .unavailable: return nil                                                                           // line 503
   ```

   The detached task returns `nil` for *transient* failures too: catalog unreachable (`.aborted` is deliberately not cached in `ITunesCatalog`, line 155-158), upload host down / offline, or a 6 s `URLSession` timeout. Once that happens, `PresenceController` never asks again for that `trackKey`, so `ITunesCatalog`'s 1-hour negative TTL and its "don't cache transient failures" logic are bypassed. Pause/resume, seek, heartbeats — nothing retries until the track changes or the user clears caches.

2. *Stale write-back.* `optionsDidChange` (artwork-related options) and `invalidateArtworkCache()` ("Clear caches") do `artworkCache.removeAll(); artworkTasks.removeAll()`, but they do not cancel the detached tasks. When an old task finishes, its completion handler unconditionally writes its result:

   ```swift
   if self.artworkTasks[key] == task { self.artworkTasks[key] = nil }
   self.artworkCache[key] = result.map { ... } ?? .unavailable   // runs even if the task was discarded
   ```

   So after "Clear caches" or after switching catalog artwork off, the pre-change result (e.g. an old-options upload URL, or the catalog hit the user just disabled) lands back in the cache and can even overwrite the result of the newer task if it finishes later.

**Reproduction.** Launch with Wi‑Fi off, play a local file → catalog `.aborted` → task returns `nil` → `.unavailable` cached. Turn Wi‑Fi on → artwork never appears for that track (and `onArtworkResolved` keeps reporting `nil`, so the popover stays on the placeholder too). Separately: play a track, open Settings → Advanced → "Clear caches" while a catalog lookup/upload is in flight → the cleared artwork reappears.

**Suggested fix.**

```swift
private var artworkEpoch = 0   // bumped whenever the cache is invalidated

// on invalidation (optionsDidChange / invalidateArtworkCache):
artworkEpoch += 1
for task in artworkTasks.values { task.cancel() }
artworkCache.removeAll(); artworkTasks.removeAll()

// in the completion handler (epoch captured when the task is created):
Task { @MainActor [weak self] in
    let result = await task.value
    guard let self, epoch == self.artworkEpoch else { return }   // cache was invalidated meanwhile
    if self.artworkTasks[key] == task { self.artworkTasks[key] = nil }
    if let result {
        self.artworkCache[key] = .resolved(result.artwork, expiresAt: result.expiresAt)
    } else {
        self.artworkCache[key] = .unavailable(until: Date().addingTimeInterval(300))   // retry later
    }
}
```

and change the cache enum to `case unavailable(until: Date)` so negative entries expire (the `artwork(for:)` lookup treats an expired negative entry like an expired upload). Have the detached task report *why* it returned `nil` (cancelled / transient failure / genuinely no artwork) if you want to cache true "no artwork" results longer than transient failures. Propagate cancellation into `catalog.match` / the uploader (both already handle cancellation).

---

### BUG-04 — "Only while playing" mode removes the menu bar icon on pause and closes the popover

- **Severity:** High (UI becomes unreachable / interaction is cut off)
- **Files:** `Sources/TunePresence/AppModel.swift:114-120`, `Sources/TunePresence/TunePresenceApp.swift:12`, `:86-96`

**What's wrong.**

```swift
var isMenuBarIconVisible: Bool {
    switch settings.menuBarMode {
    case .always: return true
    case .whilePlaying: return controller.nowPlaying?.state == .playing   // paused → false
    case .hidden: return false
    }
}
```

`MenuBarExtra(isInserted:)` removes the status item as soon as the binding becomes `false`. In `.whilePlaying` mode the activation policy stays `.accessory` (no Dock icon; only `.hidden` gets `.regular`).

**Why it matters / reproduction.**
- User clicks **Pause** in the popover in "Only while playing" mode → on the next poll `state == .paused` → the status item is removed → the popover window is dismissed under the cursor, and the play button the user was about to press again is gone. There is no menu bar icon and no Dock icon to bring it back; the only way back is relaunching from Finder/Spotlight (which reaches `applicationShouldHandleReopen` → `showMainWindow()`).
- With "Show when paused" enabled the paused activity is still on Discord, but the icon still disappears, so the mode name and the visible behavior disagree.
- Launching at login in this mode with nothing playing leaves no icon until playback starts — arguably intended, but combined with the above it means the app has no persistent affordance.

**Suggested fix.** Keep the icon while the popover is open or while paused-with-presence, e.g. treat `.paused` as visible when `options.showWhenPaused` is true, and never remove the status item while its window is key. If the mode is meant to be strictly "playing only", at least switch the activation policy to `.regular` while the icon is hidden, or keep the icon for a short grace period after pause.

---

### BUG-05 — Local-artwork toggle is disabled exactly when catalog artwork is off

- **Severity:** Medium (user cannot configure the only remaining artwork source)
- **File:** `Sources/TunePresence/Views/SettingsView.swift:554-556` (and `:582`)

**What's wrong.**

```swift
SettingsRow(label: l10n.t("settings.localArtwork")) {
    SettingsToggle(isOn: $settings.presence.uploadLocalArtwork, disabled: !settings.presence.useCatalogArtwork)
}
```

The label/footnote say "Upload local artwork when there is no match" / "Useful for local files that are not in the Apple Music catalog". When the user turns **off** "Match artwork from Apple Music catalog", this toggle is greyed out — but that is precisely the configuration where local upload is the only way to get artwork at all (`PresenceController.startArtworkTask`, lines 531-535: catalog match is skipped when `useCatalogArtwork == false`, then local upload is used if enabled). A user with catalog artwork off who previously disabled local upload cannot re-enable it without first turning catalog artwork back on; a user with catalog artwork off cannot turn local upload off either. The artwork host picker at line 582 has the correct condition (`disabled: !uploadLocalArtwork`).

**Suggested fix.** Remove the `disabled:` argument from the local-artwork toggle (or gate it on nothing but its own state). If the intent was to grey it out while catalog matching handles everything, the condition is inverted.

---

### BUG-06 — SpotifyBridge timeouts start at enqueue, not at execution; late scripts still run

- **Severity:** Medium (dropped/duplicated transport commands, delayed seeks, queue growth when Spotify is slow)
- **File:** `Sources/TunePresenceCore/Music/SpotifyBridge.swift:224-243`

**What's wrong.** `run(_:timeout:)` puts both the AppleScript and the timeout on the same private serial `queue`:

```swift
queue.async {
    let result = script.executeAndReturnError(&error)   // blocks the serial queue up to the script's own timeout
    ...
}
queue.asyncAfter(deadline: .now() + timeout) { gate.resume(nil) }   // fires even if the work item never started
```

`MusicBridge` deliberately avoids this with a separate concurrent worker queue and a generation token ("a hung call that has already timed out must not prevent the next call"). `SpotifyBridge` does not.

**Why it matters / reproduction.** Suppose Spotify is hung or slow (beachballing, licence dialog, automation prompt unanswered): `fetchNowPlaying` blocks the queue for ~4 s. The user presses Next → `send(.next)` is enqueued behind it; its 3 s timer starts immediately and fires at t=3 s → the caller gets `nil` and `PresenceController.sendPlaybackCommand` schedules a refresh, while the script has not started. At t≈4 s the queued `next track` executes anyway (seconds after the press). Pressing Next three times quickly queues three scripts that all run later, in a burst, and each can "time out" before it runs. `seek(to:)` behaves the same way: a seek can be reported as failed to the caller while still moving playback later. Timed-out `queue.asyncAfter` blocks also accumulate while the queue is blocked.

**Suggested fix.** Mirror `MusicBridge`: a dedicated concurrent worker queue for `NSAppleScript`, a serial state queue for the gate with a generation token, and start the timeout when the script actually starts. A simpler stopgap is to start the timeout timer inside the work item once it begins executing, and to drop queued items whose gate has already fired (`if gate.isResolved { return }`).

---

### BUG-07 — `ExtensionBridge.stop()` is a no-op when called from `SourceCoordinator.deinit`; listener handler retains the listener

- **Severity:** Medium (listener and connections leak whenever a coordinator is released without an explicit stop)
- **Files:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:107-130`, `:290-308`, `Sources/TunePresenceCore/Music/SourceCoordinator.swift:108-113`

**What's wrong.**

```swift
// SourceCoordinator.deinit
extensionBridge.stop()

// ExtensionBridge.stop
public func stop() {
    queue.async { [weak self] in            // weak self is already nil during deinit
        guard let self else { return }
        self.listener?.cancel()
        ...
    }
}
```

A `[weak self]` capture created inside `deinit` always reads `nil` by the time the block runs (verified with a standalone Swift probe: the block prints `nil`). So the listener cancel, `connections` teardown and `.stopped` status never happen on that path. On top of that, `startListener()` installs a handler that captures the listener strongly:

```swift
listener.stateUpdateHandler = { [weak self] state in
    guard let self else { return }
    switch state {
    case .ready:
        let actual = listener.port?.rawValue ?? self.preferredPort   // strong capture of `listener`
```

so `listener → stateUpdateHandler → listener` is a retain cycle; without an effective `cancel()` the `NWListener` (and the socket on 127.0.0.1:47391) is never released, and active `NWConnection`s in `connections` are dropped without `cancel()`. `deinit` also touches `listener` directly off `queue` (`listener?.cancel()`), racing with `queue`-confined mutations in the state handler.

In the shipped app `SourceCoordinator` lives for the process lifetime, so impact today is limited to tests, snapshot runs and any future embedding; the failure mode is a leaked port/bound socket.

**Suggested fix.** Make `stop()` safe to call synchronously and from `deinit`:

```swift
public func stop() {
    queue.async { [self] in          // strong capture keeps the bridge alive until cleanup finishes
        listener?.cancel(); listener = nil
        connections.values.forEach { $0.cancel() }; connections.removeAll()
        setStatus(.stopped)
    }
}
deinit { stop() }                     // strong capture in the queued block is fine here

// in startListener's handler, use [weak self, weak listener] and `guard let self, let listener`
```

---

### BUG-08 — Paused browser track disappears after 45 s on a hidden tab

- **Severity:** Medium (paused presence for Spotify Web / YouTube Music / Tidal Web is unreliable)
- **Files:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:19-20`, `:152-159`; `extension/content.js:20-22`, `:504-506`, `:583-585`

**What's wrong.** The app expires a paused snapshot after `pausedStaleAfter = 45` s without an update. The content script's only liveness signal is `setInterval(..., 1000)` with a heartbeat every ~2 s. Chromium applies *intensive timer throttling* to hidden tabs after ~5 minutes: chained timers are coalesced to one wake-up per minute unless the tab is exempt (e.g. audible audio playback). A **paused** tab is not audible, so after the tab has been hidden for 5 minutes the heartbeat interval becomes ~60 s > 45 s. The app then considers the paused track stale and `ExtensionBridge.fetchNowPlaying()` returns `nil`, clearing the presence (and the popover shows "Not playing") even though the tab is still paused on that track. Tabs with audio playing are exempt, so the playing case is unaffected; a visible paused tab is unaffected.

**Suggested fix.** Pick one or more:
- Raise `pausedStaleAfter` (e.g. 10 minutes) and/or make `content.js` treat the paused heartbeat as optional liveness;
- In `background.js`, keep the worker from being throttled by the tab: send the heartbeat from the service worker (e.g. `chrome.alarms` at 1/min as a minimum liveness signal while an owner exists) rather than relying solely on the page's timer;
- Have `content.js` also listen for `visibilitychange` and send an immediate heartbeat when the tab becomes visible/hidden.

---

### BUG-09 — `trackID` from `/track/<id>` goes stale when playback moves on without a URL change

- **Severity:** Medium (wrong artwork and wrong links while the title/artist are correct)
- **Files:** `extension/content.js:363-378` (esp. `:371-376`), `Sources/TunePresenceCore/Presence/PresenceController.swift:493`, `Sources/TunePresenceCore/Catalog/ITunesCatalog.swift:171-177`, `Sources/TunePresence/ArtworkStore.swift:43`

**What's wrong.**

```js
} else if (source === 'spotify' || source === 'tidal') {
  // Only a /track/<id> page names the playing track. ...
  const match = /^\/track\/([A-Za-z0-9_-]+)\/?$/.exec(path);
  if (match) return source + ':track:' + match[1];
}
return source + ':' + [metadata.title, metadata.artist, metadata.album].join('|').toLowerCase();
```

The comment correctly notes that album/playlist/artist pages keep the same pathname for every song. The inverse assumption — that on `/track/<id>` the pathname always names the *currently playing* track — is not guaranteed: autoplay, radio/station continuation, a queued track, or an SPA that updates playback before (or without) updating history leaves the original `/track/A` URL in place while B plays. The payload then has B's title/artist but A's `trackID`.

**Why it matters.** `NowPlaying.trackKey` becomes `spotify:spotify:track:A` for B, so:
- `PresenceController.artworkCache[key]` returns A's catalog artwork and links (and `ITunesCatalog` returns A's cached entry because its cache key is the same `trackID`) → Discord shows track B's title with track A's cover and "Listen on Apple Music" link to A;
- `ArtworkStore` keys by `trackKey` → the popover shows A's cover for B;
- nothing ever invalidates, because the key never changes while B plays.

**Suggested fix.** Include the metadata in the ID or validate the URL against it, e.g. only use the path-based ID when the page is a track page *and* the document's own track title matches the Media Session title, otherwise fall back to the metadata hash. Simplest robust option: always use `source + ':' + lowercased(title|artist|album)` for the app's identity and keep the URL-based ID only as an extra field. (The YouTube Music `?v=` branch is fine because YouTube Music keeps `v` in sync with the playing video.)

---

### BUG-10 — "Include AirPlay output in status" is ignored when a custom template is active

- **Severity:** Low
- **File:** `Sources/TunePresenceCore/Discord/ActivityBuilder.swift:48-63`, `:74-77`

**What's wrong.** The device name is appended to the *default* second line at lines 48-55, but when `useCustomTemplate` is on and `detailsTemplate` renders to non-empty text, `secondLine` is overwritten by the rendered `stateTemplate` (lines 57-63). Unless the user has put `{device}` into the template, toggling "Include AirPlay output in status" does nothing. The setting footnote ("Adds the active AirPlay device … to the second line") does not mention this.

**Suggested fix.** Either append the device to the rendered state line as well when `mentionAirPlayDevice` is on and the rendered template does not already contain `{device}`, or disable the toggle while `useCustomTemplate` is on and say so in the footnote.

---

### BUG-11 — Sequential template replacement expands placeholders found inside metadata

- **Severity:** Low
- **File:** `Sources/TunePresenceCore/Discord/ActivityBuilder.swift:124-141`

**What's wrong.**

```swift
var result = template
for (token, value) in replacements {
    result = result.replacingOccurrences(of: token, with: value)
}
```

`{title}` is replaced first, so a track literally titled `{album}` (or an artist named `{device}`) has its *value* re-scanned and substituted by later iterations: template `{title} • {album}` with title `{album}` and album `X` renders `X • X`.

**Suggested fix.** Single-pass replacement over the template's own tokens (scan `{...}` occurrences in `template` and look each up in a dictionary) rather than repeated `replacingOccurrences` on the growing result.

---

### BUG-12 — Catalog cache key ignores the source (and storefronts)

- **Severity:** Low
- **Files:** `Sources/TunePresenceCore/Catalog/ITunesCatalog.swift:171-177`, `:111-115`

**What's wrong.**

```swift
static func cacheKey(for nowPlaying: NowPlaying) -> String {
    let trackID = nowPlaying.trackID.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trackID.isEmpty { return trackID }
    return [nowPlaying.title, nowPlaying.artist, nowPlaying.album].map(normalize).joined(separator: "|")
}
```

`ITunesCatalog` is now shared by all sources, but the key carries no `source` prefix. Apple Music persistent IDs, Spotify track IDs, extension IDs (`youtube-music:<videoID>`, `spotify:track:<id>`, `spotify:title|artist|album`) and MediaRemote unique identifiers all live in one namespace, in memory and in the shared `catalog-cache.json`. A collision between, say, a Spotify ID and an extension-generated `title|artist|album` string (or a numeric MediaRemote UID and a short Spotify ID) returns another track's artwork and links. Also `updateStorefronts` keeps existing hits/misses (intentional per the comment), so switching region from US to JP keeps serving US misses for an hour.

**Suggested fix.** Prefix the key with `nowPlaying.source.rawValue + ":"` (and invalidate the on-disk cache when the key format changes). Optionally include the storefront list in the key or clear the cache on region change.

---

### BUG-13 — One cancelled waiter cancels the shared in-flight catalog lookup for everyone

- **Severity:** Low
- **Files:** `Sources/TunePresenceCore/Catalog/ITunesCatalog.swift:75-97`

**What's wrong.** Concurrent `match(for:)` calls for the same track share one `InFlightLookup.task`. The first caller installs an `onCancel` handler that calls `task.cancel()` on the shared task. If that first caller is cancelled (e.g. its artwork task is cancelled when the track changes), every other waiter awaiting `existing.task.value` receives `nil` (`.cancelled` → not cached), even though their own tasks are still alive.

**Suggested fix.** Reference-count the in-flight entry (increment on join, decrement in a `defer`; cancel only when the count reaches zero), or don't propagate individual cancellation to the shared task and let it finish and populate the cache.

---

### BUG-14 — SpotifyBridge: stale cached artwork URL; duration heuristic misreads very short tracks

- **Severity:** Low
- **File:** `Sources/TunePresenceCore/Music/SpotifyBridge.swift:122-126`, `:181-183`

**What's wrong.**
1. `cachedArtworkURL` is only overwritten when the new snapshot has a non-nil `artworkURL`:

   ```swift
   if let artworkURL = snapshot?.artworkURL { cachedArtworkURL = artworkURL }
   ```

   If track B has no artwork URL (local file, missing metadata) `fetchArtworkData()` keeps downloading track A's cover and the presence publishes it for B.

2. `let duration = max(0, rawDuration > 3000 ? rawDuration / 1000 : rawDuration)` — Spotify's AppleScript `duration` is in milliseconds, so a real track shorter than 3 s (an interlude, or a 2.5 s clip: `2500`) is treated as 2500 **seconds**. `NowPlaying` then reports `2:41:40` of remaining time, `durationMatches` in the catalog never matches (tolerance 5 s), and Discord progress is wrong. The existing test `testShortDurationsAreNotDivided` encodes the current behavior, so it would need updating with the fix.

**Suggested fix.** Set `cachedArtworkURL = snapshot?.artworkURL` unconditionally (including `nil`) on every successful fetch; treat `duration` as milliseconds whenever the value is `> 0` and looks like ms (Spotify always reports ms), or at least lower the threshold below the shortest plausible track (e.g. `>= 1000` is ambiguous only for <1 s tracks; prefer always dividing by 1000).

---

### BUG-15 — UI artwork can be fetched from the new source and stored under the previous track's key

- **Severity:** Low (narrow race; wrong cover shown/cached)
- **Files:** `Sources/TunePresence/ArtworkStore.swift:41-63`, `:69-79`; `Sources/TunePresenceCore/Music/SourceCoordinator.swift:193-196`; `Sources/TunePresenceCore/Presence/PresenceController.swift:535`

**What's wrong.** `ArtworkStore.load(for: snapshot)` creates a task for `key = snapshot.trackKey`, then calls `music.fetchArtworkData()`, which on the coordinator resolves to *whatever source is active at the moment of the call* (`currentActive()`). If playback moved from track A to track B (same or different source) between the `load(for: A)` call and the bridge executing, B's artwork bytes are stored under A's key (`self.store(image, for: key)`). The same pattern exists in `PresenceController.startArtworkTask` (detached task calls `music.fetchArtworkData()` after the catalog step, which can take seconds). The window is small for local AppleScript fetches but seconds wide for the extension/MediaRemote path or when the catalog step runs first.

**Suggested fix.** Have the coordinator's artwork fetch take the expected track identity and reject a mismatch (`fetchArtworkData(for trackKey: String)` returning `nil` if `currentActive()`'s snapshot key no longer matches), or capture the source alongside the snapshot and call that bridge directly.

---

### BUG-16 — Extension listener never retries after a bind failure; unsynchronized access in `deinit`

- **Severity:** Low
- **File:** `Sources/TunePresenceCore/Music/ExtensionBridge.swift:107-109`, `:290-314`

**What's wrong.**
1. If 127.0.0.1:47391 is occupied at launch (another app, or a stale instance), `NWListener` transitions to `.failed`; the handler sets `.failed(...)`, cancels, nils `self.listener`, and nothing ever tries again. The Settings → Sources card shows "Could not open the local port" for the rest of the session with no Retry button; the only recovery is quitting and relaunching the app after freeing the port. If the listener is `.waiting` (e.g. transient state) nothing surfaces it either.
2. `deinit { listener?.cancel() }` reads `listener` (queue-confined) from the deallocating thread while `queue` may be inside `stateUpdateHandler` writing `self.listener = nil` — a data race. Because of BUG-07 the deinit path is the one that actually runs when the bridge is released without `stop()`.

**Suggested fix.** Add a bounded retry (e.g. 3 attempts with a few seconds' backoff) or a "Retry" action in Settings wired to a new `restart()` method; move all `listener` mutation onto `queue` (including deinit cleanup, see BUG-07).

---

### BUG-17 — Status confirmations never reset; diagnostics can run concurrently

- **Severity:** Low
- **Files:** `Sources/TunePresence/Views/SettingsView.swift:676-692`, `Sources/TunePresence/AppModel.swift:48-49`, `:205-241`

**What's wrong.** `cacheClearedAt` and `diagnosticsCopiedAt` are only ever set, never cleared. After the first "Clear caches", the green "Cache cleared" label stays in the Advanced tab for the rest of the process lifetime (and "Diagnostics copied" stays too, regardless of later actions). There is also no in-progress guard on "Copy diagnostics": each click spawns `/usr/bin/log show --last 10m` (which can take several seconds and several MB of output) in a detached task, and the button remains enabled. (The pipe itself is read before `waitUntilExit`, so there is no pipe-buffer deadlock; the final clipboard write replaces the previous report.)

**Suggested fix.** Clear each timestamp when another action starts and auto-hide after ~3 s (e.g. a small `Task.sleep` that resets it if unchanged), and add an `isCopyingDiagnostics` flag that disables the button while running.

---

### BUG-18 — `stop()` teardown task can clobber a following `start()`; artwork tasks outlive `stop()`

- **Severity:** Low (restart path only; not hit by the shipping app, which only stops at terminate)
- **File:** `Sources/TunePresenceCore/Presence/PresenceController.swift:175-196`, `:522-558`

**What's wrong.** `stop()` does not cancel `artworkTasks`, does not clear `artworkTasks`/`artworkCache`, and performs its Discord teardown in a detached `Task { @MainActor in ... }` that mutates `self.connection` and `self.isPresenceActive` after awaiting `client.setActivity(nil)` / `client.disconnect()`. If `start()` is called again before that task finishes (restart, tests), the new poll loop can connect and publish while the stop task then disconnects the *same* `discord` actor instance and overwrites `connection = .disconnected`, `isPresenceActive = false`. The existing `testStartAndStopLifecycle` only exercises stop at the end.

**Suggested fix.** In `stop()`, cancel and clear `artworkTasks` and bump the epoch from BUG-03; capture a stop token/generation and have the teardown task skip state mutation if the controller was restarted (or `await` the teardown inline in an async `stop()`).

---

## Test coverage gaps

| Area | Gap | Would have caught |
|---|---|---|
| `SourceCoordinator` | **No tests at all.** `init` hard-codes real `MusicBridge`/`SpotifyBridge`/`MediaRemoteBridge`/`ExtensionBridge` (no injection seam), so only the pure `SourceSelector` is tested. Throttle counters, snapshot retention, `activeSupportsControl` updates, command routing and `deinit`/`stop` are unverified. | BUG-02, BUG-07 |
| `PresenceController` | Artwork path tests cover success/fallback/expiry but not: timeout → later completion, transient `nil` → retry, invalidation while a task is in flight, restart after `stop()`. | BUG-03, BUG-18 |
| `SpotifyBridge` | Only parsing, script text and the "not running" path are tested. `run()`'s timeout/gate interaction is untested (the live queue path needs a fake executor seam). | BUG-06 |
| `ExtensionBridge` | Ingest, request parsing and one loopback round-trip are covered; `stop()`/`deinit` cleanup, bind failure/port-in-use, oversized request handling and stale-while-paused are not. | BUG-07, BUG-08, BUG-16 |
| `content.js` / `background.js` | No automated tests (no DOM harness, no worker harness). Ownership hand-off between tabs, `makeTrackID` across page types and unload reporting are unverified. | BUG-09 |
| App layer (`AppModel`, `AppSettings`, `ArtworkStore`, views) | Zero tests. No coverage of menu-bar visibility rules, settings bindings' enabled/disabled logic, language migration, `clearCaches`, or `refreshAccessStatus`. | BUG-04, BUG-05, BUG-15 |
| Localization | Good: key parity, `%@` counts and template tokens are asserted; a separate scan of all 21 tables found no placeholder mismatches. `%@` *order* (positional `%1$@`) is not checked, but no translated string reorders arguments today. | — |

---

## Suggested fix order (top 5)

1. **BUG-01** — clamp `duration`/`position`/`timestamp` in `ExtensionBridge.ingest` and make `ActivityBuilder` integer conversion total. It is a deterministic crash from a single local HTTP request and the cheapest fix in the list.
2. **BUG-02** — keep the last paused snapshot in `SourceCoordinator` while throttling. This is the most visible everyday defect (Discord card and popover blinking whenever playback is paused) and the fix is a few lines plus a test seam.
3. **BUG-03** — expire negative artwork entries and make cache invalidation cancel/ignore in-flight tasks. Fixes "no artwork until the track changes" and the "Clear caches doesn't stick" behavior.
4. **BUG-04** — stop removing the menu bar icon while paused in "Only while playing" mode (or while the popover is open). Currently the primary pause control dismisses the window it lives in.
5. **BUG-05** — remove the inverted `disabled:` on the local-artwork toggle. One-line change; without it users who disable catalog artwork cannot configure the remaining artwork path.

Close behind: BUG-06 (Spotify timeout/queue semantics) and BUG-07/08 (extension lifecycle and paused liveness) should land in the same release if the multi-source and extension features are shipping together.

**Release hygiene note (not a numbered bug):** `dist/TunePresence-1.0.0.zip` and `dist/TunePresence.app` were built at 16:52, before the multi-source/extension sources appeared in the working tree (17:06-17:10), and `Resources/Info.plist` still declares `CFBundleShortVersionString` `1.0.0` although `HEAD` is labelled "v1.1". Rebuild and re-version before publishing.

---

## Verified non-issues

Checked and found sound (so they are not listed above):

- **Discord IPC framing and handshake** (`DiscordIPCClient.swift`): little-endian header encode/decode, negative/oversized length rejection, 16 MB cap, nonce matching (dispatch frames without the matching nonce skipped), `ERROR` replies keep the socket open, `CLOSE`/transport failures reset state, `SO_NOSIGPIPE` set, `MSG_PEEK` liveness probe does not consume data. Covered by 32 tests including an in-process fake server.
- **Continuation double-resume protection**: `ResumeGate` (`PresenceController.firstValue`), `OnceGate` (`SpotifyBridge`, `MediaRemoteBridge`) nil the continuation under a lock before resuming; `MusicBridge.finish` resumes only for the current generation token, and the worker intentionally retains `self` so late results cannot resume a timed-out continuation.
- **`MusicBridge` serialization**: generation token + concurrent worker queue correctly ignore late results after timeout; pending starters resume `.timedOut` if the bridge is gone; `seekScript` clamps negative/`-0.0`/non-finite and formats with POSIX locale.
- **`ActivityBuilder` timestamps**: anchored to `sampledAt` (not send time) and converted to Unix **milliseconds**; paused/stopped activities carry no timestamps; duration 0 disables progress.
- **`PresenceOptions` decoding**: every field falls back to its default when missing or of the wrong type; empty `discordClientID` and non-positive `pollInterval` fall back to defaults.
- **`ITunesCatalog`**: strict matching (title, album, artist, ±5 s duration), ambiguous multi-collection album hits rejected, `+` escaped in search terms, retry/backoff, transient failures not cached, cancellation not cached, concurrent lookups coalesced, cache file written atomically and expired entries pruned.
- **`LitterboxUploader` / `ImgBBUploader`**: magic-byte format detection, extension sanitization against CRLF/quote injection in multipart headers, response URL validation (https + host, no whitespace/control characters), non-2xx and malformed bodies rejected.
- **`ExtensionBridge` HTTP handling**: binds to 127.0.0.1 only, 24 KB request / 16 KB body caps, `X-TunePresence: 1` and `application/json` required for POST, query stripped from path, connections cancelled after the response (BUG-07/16 are about lifecycle, not request handling).
- **`background.js` sender**: `submit`/`drainQueue` is a correct latest-wins serial queue in single-threaded JS (no lost wakeup between the `while` check and `finally`); `sanitizeNowPlaying` drops non-finite/non-positive numbers; `tp-stopped` from a non-owner idle tab is ignored.
- **Diagnostics process I/O**: `readDataToEndOfFile()` is called before `waitUntilExit()`, so a large `log show` output cannot deadlock on a full pipe.
- **Localization tables**: 21 languages × 139 keys, key sets identical to English, no empty values, `%@` counts and `{title}/{artist}/{album}/{albumArtist}/{year}/{device}` tokens preserved everywhere (verified by `LocalizationTests` and an independent scan). All literal `l10n.t("…")` keys used in the app exist in the English table.
- **App lifecycle**: `AppDelegate` retains the welcome/main window controllers; closing the welcome window marks onboarding complete; `applicationShouldHandleReopen` reopens the main window; `stop()` removes observers from both notification centers (removing a token from the center that did not issue it is a harmless no-op).
- **`AppSettings`**: tolerant presence decoding; legacy language values (`korean`, `english`, `system`) migrate; `launchAtLogin` mirrors `SMAppService.mainApp.status`.
- **Test baseline**: `swift test` is green — 227 tests, 2 skipped (opt-in live Discord), 0 failures.

---

## Remediation status (after this review)

All findings were addressed before the v1.2.0 public release:

| ID | Status | Fix |
|---|---|---|
| BUG-01 | ✅ Fixed | `ExtensionBridge.ingest` clamps duration (≤ 86 400 s), position, timestamp (within 1 h) and text (≤ 512 chars); `ActivityBuilder.safeMilliseconds` clamps all timestamp math. Tests: `testHostileNumbersAreClamped`, `testHostileNumbersNeverTrap`. |
| BUG-02 | ✅ Fixed | `SourceCoordinator` caches the last Apple Music / Spotify snapshot and reuses it on throttled ticks (cleared when disabled or not running). |
| BUG-03 | ✅ Fixed | Negative artwork cache now expires after 180 s; an `artworkEpoch` discards results from tasks started before an invalidation and cancels them. |
| BUG-04 | ✅ Fixed | "Only while playing" keeps the icon while the panel is visible (`isPanelVisible`) and while paused-with-presence is active. |
| BUG-05 | ✅ Fixed | Local-artwork toggle is no longer disabled when catalog matching is off. |
| BUG-06 | ✅ Fixed | `SpotifyBridge` now uses a concurrent worker queue + serial state gate + generation token; the timeout starts when the script actually begins. |
| BUG-07 | ✅ Fixed | `ExtensionBridge` split into a thread-safe `StateBox` and a queue-confined `Runtime`; `deinit` queues `Runtime.stop()` (no `self` capture); listener handlers use `[weak self, weak listener]`. |
| BUG-08 | ✅ Fixed | `pausedStaleAfter` raised to 180 s; extension README updated. |
| BUG-09 | ✅ Fixed | `content.js` derives `trackID` from metadata (YouTube keeps the video id). |
| BUG-10 | ✅ Fixed | AirPlay device is appended to custom templates that do not already use `{device}`. |
| BUG-11 | ✅ Fixed | `renderTemplate` performs a single-pass regex replacement. |
| BUG-12 | ✅ Fixed | Catalog cache keys are prefixed with the source and bounded with a stable FNV-1a hash. |
| BUG-13 | ✅ Fixed | In-flight catalog lookups are reference-counted; cancellation only cancels the shared task when the last waiter leaves. |
| BUG-14 | ✅ Fixed | Cached Spotify artwork URL is overwritten unconditionally; duration is always treated as milliseconds and clamped. |
| BUG-15 | ✅ Fixed | `fetchArtworkData(for trackKey:)` added to `MusicControlling`; the coordinator returns `nil` when the active track changed. |
| BUG-16 | ✅ Fixed | Listener retries every 5 s while the bridge should run; all listener state is queue-confined. |
| BUG-17 | ✅ Fixed | "Cache cleared" / "Diagnostics copied" confirmations auto-clear after 3 s; diagnostics cannot run concurrently. |
| BUG-18 | ✅ Fixed | `stop()` teardown no longer overwrites state of a restarted controller; artwork tasks are cancelled on stop. |

Also: `Info.plist` version bumped to **1.2.0** and the release zip rebuilt.
