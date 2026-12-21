# Feature comparison: Apple Music → Discord Rich Presence apps

A source-level comparison of the open-source apps cloned under `References/` against TunePresence.
Everything below was read from the code, not only from READMEs; file paths are given for claims that
are not obvious. Star counts are omitted because **none** of the READMEs carries a star badge.

## 1. The apps at a glance

| Short name | Repo / folder | Language & stack | Distribution | License | Notable characteristic |
|---|---|---|---|---|---|
| NextFire | `nextfire` (NextFire/apple-music-discord-rpc) | Deno + TypeScript, JXA (`osascript -l JavaScript`), vendored `discord_rpc` v0.3.2 | Homebrew tap + `brew services`, or `scripts/install.sh` (launchd) | MIT (`LICENSE`) | Headless daemon, no UI; iTunes Search matching with several fallbacks; Deno KV cache; default client ID `773825528921849856` |
| Applepie | `applepie` (Skyline-23/Applepie-RPC) | SwiftUI + embedded Python 3.12 via PylibKit xcframework (pyatv, pypresence), MusicKit | Notarized DMG (GitHub Actions), Homebrew cask, Sparkle stable/beta feeds | None specified (no LICENSE, no README in clone) | Monitors and pairs with Apple TV / HomePod over pyatv, independent of the Mac's own player; Sentry crash reporting |
| Sunsets | `sunsetsonwheels` (sunsetsonwheels/AppleMusicDiscordRPC) | SwiftUI `MenuBarExtra`, ScriptingBridge, SwordRPC | ZIP on GitHub Releases + Sparkle `appcast.xml` | GPL-3.0 (`LICENSE.txt`) | No AppleScript polling: reacts to `com.apple.Music.playerInfo` and reads state via ScriptingBridge |
| AMDRPC | `apple-music-drpc` (lockieluke/apple-music-drpc) | Rust (`apple-music` 0.11, `discord-presence` 1.6) | `eget` / build from source, manual LaunchAgent | MIT (`LICENSE`) | Tiny CLI daemon; MusicBrainz / Cover Art Archive artwork fallback |
| Rit3zh | `apple-music-discord-rpc` (rit3zh/apple-music-discord-rpc) | Bun + TypeScript, `media-control` CLI, `discord-rpc-new`, ffmpeg, cheerio | Homebrew tap (`rit3zh/tap`, service block) or `install.sh` | No LICENSE file (formula declares MIT) | **Animated album artwork**: scrapes the album page's HLS video, converts to GIF, hosts on ImgBB; templated activity strings via CLI |
| MacAMRP | `MacAMRP` (dcm2610/MacAMRP) | Swift 6 / SwiftUI (macOS 26+), own Discord IPC socket code, MediaRemote (dlopen) + AppleScript | Build in Xcode ("no notarisation required for personal use") | No LICENSE file (README says MIT) | Hybrid metadata path working around the macOS 26/27 AppleScript `current track` regression; artist-as-presence-name; onboarding |
| AM2D | `Apple-Music-to-Discord` (0xWDG) | SwiftUI + AppKit `NSStatusItem`, ScriptingBridge, SwordRPC | Xcode project only; user must paste own Discord app ID into `DISCORD_API_KEY.swift` | MIT (`LICENSE.md`) | State glyph (▶/Ⅱ/■) in the presence text and menu bar title; expects own `am`/`play`/`pause`/`stop` Discord assets |
| Zephra | `Apple-Music-RPC` (zephraOSS, archived) | Electron + TypeScript, `discord-rpc`, `apple-bridge` | electron-builder, Microsoft Store, GitHub Actions (mac + win), docs site | GPL-3.0 (`LICENSE`) | Cross-platform; Last.fm scrobbling, Sentry, Crowdin translations, template variables, radio-station scraping |
| amrpc | `amrpc` (hex2f) | Node + TypeScript, `discord-rpc`, `osascript` | Source only (`npm start` / `node out/index.js`) | MIT in `package.json` only | Uploads resized album art to the user's own Discord app assets via OAuth2 using a **personal user token** (self-bot risk), SHA-1 cache with 250-asset pruning |
| Celian | `celian-hamon` (celian-hamon/apple-music-rpc) | Go, `mack` (osascript), `rich-go` | `go build`, bundled launchd plist | None specified | Cloudinary-hosted artwork cache; volume shown in a button label; remote GIF as small image; Cloudinary credentials committed in `config.json` |
| Daniil | `daniilsys` (daniilsys/apple-music-rpc) | Rust, AppleScript, own Discord IPC socket code, Deezer API | `cargo build --release`, hand-written LaunchAgent | MIT (`LICENSE`) | Proxy support (`HTTPS_PROXY` + `scutil --proxy`), updates only on track/state change, `pause_icon` asset |
| **TunePresence (ours)** | repo root | Swift 6 / SwiftUI, SwiftPM, own Discord IPC socket code, AppleScript + distributed notifications, zero third-party deps | `scripts/build_app.sh` (ad-hoc signed `.app`/zip), GitHub Actions release on `v*` tags | MIT (`LICENSE`) | Native popover with transport controls + click-to-seek, 5-tab settings window, welcome onboarding, 21 languages, catalog matching with disk cache |

## 2. Feature matrix

Legend: ✅ yes · ◐ partial / limited · ❌ no. Columns use the short names above.

| Feature | NextFire | Applepie | Sunsets | AMDRPC | Rit3zh | MacAMRP | AM2D | Zephra | amrpc | Celian | Daniil | **TunePresence (ours)** |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Music.app metadata source** | JXA via `osascript -l JavaScript` (`jxa.ts`), poll | `osascript` for local Mac (`PlaybackPollingUseCase.swift`); pyatv push+poll for Apple TV/HomePod | ScriptingBridge + `com.apple.Music.playerInfo` | `apple-music` crate (AppleScript), poll 2 s | `media-control get --now`, poll 5 s, Music-only filter | `playerInfo` notifications + MediaRemote `dlopen` + AppleScript `player position` fallback | ScriptingBridge + `playerInfo` notifications | `apple-bridge` (JXA); optional WatchDog helper | `osascript now-playing.scpt`, poll 1 s | `osascript music.scpt`, poll 2 s | AppleScript, poll 3 s | `NSAppleScript` metadata script + `playerInfo` notifications + poll 0.5–10 s; timeouts, never launches Music |
| **Discord IPC** | vendored `discord_rpc` v0.3.2 | Python `pypresence` via embedded Python | SwordRPC (SPM) | `discord-presence` crate | `discord-rpc-new` npm | own socket code (`DiscordIPC.swift`) | SwordRPC | `discord-rpc` npm | `discord-rpc` npm | `rich-go` | own socket code (`src/discord.rs`) | own socket code (`DiscordIPCClient.swift`): handshake, `SET_ACTIVITY`, clear, ping/pong |
| **Activity type (Playing / Listening)** | Listening | Listening | ❌ default | Listening | Listening | toggle, default Playing | Listening | ❌ default | ❌ default | ❌ default | Listening | toggle, default Listening |
| **`status_display_type` / "Listening to …"** | `status_display_type = 1` | `statusDisplayType = .dETAILS`, name "Apple Music" | ❌ | ❌ (details = artist, state = "title by artist") | ◐ legacy `name` template | ◐ legacy `activity.name = artist` option | ❌ (glyph prefix in details) | ❌ | ❌ | ❌ | ❌ | `status_display_type` 0/1/2 picker + second-line style (Artist • Album / Artist / Album) |
| **Album artwork source** | iTunes Search US/JP, multi-mode matching, duration ±5 s | MusicKit library/catalog, iTunes lookup/search fallback, 512 px | iTunes Search first result, 128 px, asset fallback `applemusic_large` | `apple-music` artwork URL; MusicBrainz/Cover Art Archive fallback | iTunes Search first result, 512 px (+ animated, below) | iTunes lookup by album ID → album search → song search, relevance score, 600 px | iTunes Search first result, asset fallback `am` | `apple-bridge` iTunes search; local library upload; radio art scraped from music.apple.com | local artwork bytes → 512 px PNG → own Discord app assets | Cloudinary search/upload; AppleScript art extraction | Deezer API first result | iTunes Search strict match (title/artist/album/duration), storefronts US/JP/KR |
| **Local artwork upload** | litterbox, 1 h | ❌ | ❌ | ❌ | ImgBB (animated GIF) | ❌ | ❌ | zephra.cloud upload proxy | Discord app assets (user token) | Cloudinary | ❌ | litterbox, 1 h, toggle |
| **Animated artwork** | ❌ | ❌ | ❌ | ❌ | ✅ `amp-ambient-video` HLS → ffmpeg GIF → ImgBB | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Artwork cache** | Deno KV (SQLite) by persistent ID; TTL for uploads/misses | in-memory | last album only | ❌ | in-memory per album; deletes previous ImgBB upload | in-memory positive/negative | ❌ | electron-store (optional) | `cover-cache.json`, 250-asset cap | Cloudinary search | ❌ | disk JSON (hits 7 d, misses 1 h) + in-memory session cache with negative entries |
| **Progress bar / timestamps** | ✅ | ✅ | ◐ start = now, ignores elapsed | ✅ | ✅ | ✅ toggle, anchored to capture time | ◐ start = now, full duration | ◐ end only, toggle | ◐ start only, playing only | ✅ (start only when paused) | ✅ playing only | ✅ anchored to sample time, toggle, seek detection, 10 s heartbeat |
| **Link buttons** | "Search on Spotify" | "Play on Apple Music" or search fallback | ❌ | ❌ | "Listen on Apple Music" | ❌ | ❌ | "Play on Apple Music" | ❌ | "Volume : N" novelty link | ❌ | Apple Music / Spotify search / both / none |
| **Clickable `details_url` / `state_url` / `large_url`** | ✅ all three | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ✅ all three |
| **Pause behaviour** | clears | clears | keeps showing, `paused` small asset, no timestamps | clears | clears | toggle hide / keep (" · Paused" suffix) | keeps showing, Ⅱ prefix + pause asset | keeps showing | keeps showing, `paused` asset, no timestamp | keeps showing, giphy paused GIF | keeps showing, `pause_icon` | toggle "keep showing while paused" (default hide) |
| **AirPlay / HomePod / Apple TV** | ❌ | ✅ pyatv pairing + push updates + device picker | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ◐ active AirPlay output name from Music.app; shown in popover, optional in second line; no pyatv |
| **Transport controls (prev / play-pause / next)** | ❌ | ❌ (only pauses its own polling) | ❌ | ❌ | ❌ | ❌ | ✅ via AppleScript | ❌ | ❌ | ❌ | ❌ | ✅ |
| **Seek control** | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ (detects external seeks only) | ❌ | ❌ | ❌ | ❌ | ❌ | ✅ click or drag the progress bar (`set player position`) |
| **Volume / device switching** | ❌ | device switching (Bonjour + pyatv) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | volume read-only in button | ❌ | ❌ |
| **Menu bar UI** | ❌ | ✅ `.window` popover | ✅ `.window` popover | ❌ | ❌ (CLI config) | ✅ `.menu` dropdown | ✅ `NSStatusItem` popover | ✅ tray menu | ❌ | ❌ | ❌ | ✅ `.window` popover with artwork, controls, seek bar, link |
| **Settings window / UI** | ❌ | ◐ in-popover controls | ◐ in-popover toggles | ❌ | ◐ CLI `set`/`get` | ✅ separate window with tabs | ◐ in-popover | ✅ Electron window | ❌ | ❌ | ❌ | ✅ Settings scene, 5 tabs (General, Presence, Artwork, Advanced, About) |
| **Onboarding** | ❌ | ◐ permission alerts + pairing PIN window | ❌ | ❌ | ❌ | ✅ first-launch onboarding window | ❌ | ◐ dependency modals | ❌ | ❌ | ❌ | ✅ welcome window with Automation permission request |
| **Menu bar icon modes / Dock icon** | no icon | fixed template icon | fixed icon | — | — | fixed icon; Dock icon while Settings is open | title with state glyph | tray icon | — | — | — | always / only while playing / hidden (hidden shows Dock icon) |
| **Launch at login** | ✅ launchd | ❌ | ❌ | ◐ manual LaunchAgent | ✅ launchd | ✅ `SMAppService` | ✅ `SMAppService` | ✅ auto-launch | ❌ | ◐ bundled plist | ◐ manual LaunchAgent | ✅ `SMAppService` |
| **Localization** | ❌ English | ✅ en, ko | ❌ | ❌ | ❌ | ❌ | ❌ | ✅ 6 locales via Crowdin + OTA | ❌ | ❌ | ❌ | ✅ 21 languages, system detection, RTL for Arabic |
| **Custom Discord app ID** | ❌ fixed | ❌ fixed | ❌ fixed | ❌ fixed | ❌ fixed | ✅ in Settings | ◐ source constant + own assets | ❌ fixed | ◐ `config.json` + user token | ◐ `config.json` | ❌ fixed | ✅ in Settings, validated, reconnects on change |
| **Custom images / text** | ❌ | ❌ | show art toggle, indicator toggle | ❌ | templates for name / large text / small image / small text | large: art, `applemusic`, none; small: `applemusic`, none | requires own `am`/`play`/`pause`/`stop` assets | variables for details/state/largeImageText + artwork asset | — | — | `pause_icon` / `am_icon_001` assets | large image override (URL or asset key), small image URL; no text templates |
| **Auto-update** | ❌ | ✅ Sparkle stable/beta + Homebrew channel | ✅ Sparkle | ❌ | ❌ | ❌ | ❌ | ◐ electron-updater (auto only on Windows) | ❌ | ❌ | ❌ | ❌ |
| **Reconnect / rate-limit / offline handling** | reconnect loop 15 s; 3 search attempts; KV TTLs | backoff 2–60 s, min 3 s between updates, stale-snapshot heuristics, activity gate | manual connect/disconnect, no retry | none | poll only | reconnect timer, positive/negative caches, instant fallback icon | 1 s reconnect loop | paused-track heuristics, lookup cache | asset cache only | none | reconnect after 5 s, change-only updates | 4 s reconnect cooldown, 10 s heartbeat, fingerprint dedupe, 1.1 s artwork wait, 3 attempts with 200 ms backoff, "Clear caches" |
| **Packaging / signing / notarization** | Homebrew tap + launchd scripts | Developer ID, hardened runtime, notarized + stapled DMG, Homebrew cask, CI appcast | ZIP + Sparkle appcast | `eget` | Homebrew tap formula + `install.sh` | Xcode build only, not notarized | Xcode project, no release pipeline | electron-builder, Microsoft Store, GH Actions (mac/win), CodeQL, VirusTotal | none | GH Actions `go build`, bundled plist | `cargo build` only | `build_app.sh` (ad-hoc, zip/install/run) + GH Actions release workflow; no Developer ID, no notarization, no Homebrew |
| **Tests** | ❌ | ✅ 9 unit test files + UI tests | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ✅ 7 test files, ~170 tests incl. opt-in live integration |
| **Other notable** | iTunes (pre-Catalina) support | Sentry, MusicKit auth, Accessibility prompt, beta channel | generated ScriptingBridge headers, Sparkle delta updates | — | Apple Music-only filter | MediaRemote dlopen, macOS 26/27 workaround | debug mode (Option-click) | Last.fm scrobbling, Sentry, Crowdin OTA, supporter check, WatchDog helper | self-bot asset uploads | credentials committed in `config.json` | proxy support (`scutil --proxy`) | zero third-party deps, SwiftPM build without Xcode, `os.Logger`, DEBUG snapshot renderer, icon drawn in code |

### TunePresence snapshot notes

- Values in the last column reflect the current working tree (`Sources/TunePresenceCore`, `Sources/TunePresence`), which was being extended while this document was written. `MusicBridge` now implements `seek(to:)` and `fetchActiveAirPlayDevices()`, and `SettingsView` is tab-based (General, Presence, Artwork, Advanced, About).
- Localization: `Localization.swift` lists 21 languages (en, ko, ja, zh-Hans, zh-Hant, es, fr, de, pt-BR, it, ru, uk, pl, nl, sv, tr, ar, hi, id, vi, th). All 21 string tables under `Sources/TunePresence/Translations/` are populated (108 keys each, checked against `EnglishStrings`).
- AirPlay is display-only: `airPlayDevicesScript` in `MusicBridge.swift` asks Music.app for active devices whose `kind` is not `"computer"`. Nothing reads or controls an Apple TV / HomePod that is playing on its own.
- The iTunes matching logic and the default client ID are credited to NextFire (`README.md`, `PresenceOptions.defaultClientID`).

## 3. Per-app source notes

Short observations that did not fit into table cells, with the files they come from.

- **NextFire** — `music-rpc.ts` is the closest ancestor of TunePresence's catalog logic: three search modes (`artist-album`, `artist-track`, `track-only`) over US then JP, duration tolerance of 5 s, retry without a parenthetical album suffix, and "don't cache a miss forever" (1 h TTL). `discord.ts` and `jxa.ts` are vendored libraries, so the app itself has no dependencies to install. Presence is cleared whenever Music is paused or stopped.
- **Applepie** — the only project that treats an Apple TV / HomePod as a first-class source: `PyatvService.swift` pairs (PIN flow), persists credentials, prefers push updates, and filters AirPlay metadata for HomePod models; `DeviceSwitchService.swift` swaps hosts from the Bonjour list in `AirPlayBrowser.swift`. `DiscordService.swift` shows careful rate-limit handling (backoff 2–60 s, minimum intervals, `ActivityGate` for stale sends). It also pulls in Sentry (`SentryBootstrapService.swift`) and has the most complete release pipeline (notarization, cask, Sparkle stable/beta feeds).
- **Sunsets** — `Modals/DiscordRPCObservable.swift` subscribes to `com.apple.Music.playerInfo`, reads track/position through a generated ScriptingBridge protocol (`MusicScriptingBridge.swift`), and uses SwordRPC. Album art is the first iTunes result with no matching. Its timestamps start at "now", so the Discord elapsed time restarts at 0 rather than reflecting the real position. Sparkle auto-update is wired in `SparkleObservable.swift` with a checked-in `appcast.xml`.
- **AMDRPC** — `src/main.rs` is ~100 lines: poll every 2 s, clear when not playing, set activity only when the track ID changes. `src/musicbrainz.rs` adds a MusicBrainz → Cover Art Archive fallback, and there is no reconnect handling beyond the initial `block_until_event(Ready)`.
- **Rit3zh** — `covers.ts` + `client.ts` implement the animated-artwork pipeline (album page → `<amp-ambient-video src>` → ffmpeg GIF → ImgBB, previous upload deleted via its delete URL). `config.ts` stores per-user settings in `~/.config/apple-music-discord-rpc/config.json`. The CLI (`cli.ts`) covers `set-key`, `get-key`, `remove-key`, `set`, `get`, `config`.
- **MacAMRP** — `MusicObserver.swift` documents the macOS 26/27 `current track` AppleScript regression and works around it with `playerInfo` notifications + MediaRemote + an app-level `player position` query. `RichPresenceManager.swift` sends a fallback icon immediately and swaps in artwork when the scored iTunes lookup returns. `iTunesArtworkFetcher.swift` requires a positive relevance score, with positive and negative in-memory caches. No playback controls, no tests, no LICENSE file.
- **AM2D** — `AM2DApp.swift` is the whole brain: SwordRPC reconnect loop (1 s), `playerInfo` observer, iTunes first-result art, and a text prefix (▶ / Ⅱ / ■) in `details` plus `play` / `pause` / `stop` small assets. `ContentView.swift` adds transport buttons (AppleScript) and `LaunchAtLoginManager.swift` uses `SMAppService`. Building requires editing `DISCORD_API_KEY.swift`; the release download link in the README is commented out.
- **Zephra** — Electron main process with tray (`managers/tray.ts`), full settings UI in `src/browser/`, `discord-rpc` in `managers/discord.ts`, template variables in `utils/replaceVariables.ts`, Last.fm in `managers/lastFM.ts`, Sentry, Crowdin OTA translations (`managers/crowdin.ts`), and an optional external WatchDog helper (`managers/watchdog.ts`). Auto-update via electron-updater is enabled only on Windows (`src/index.ts`). No transport controls, no buttons on macOS beyond "Play on Apple Music".
- **amrpc** — `src/art-asset.ts` posts album covers to `discord.com/api/v9/oauth2/applications/{id}/assets` with a personal user token; `src/index.ts` keeps hashes in `cover-cache.json` and prunes the oldest asset past 250. Small images rely on uploaded `logo` / `paused` assets. Clever, but it requires a user token and is the riskiest design in the set.
- **Celian** — `player.go` builds the presence and uploads/extracts artwork to Cloudinary, matching cached assets by sanitized album name. The "button" is a link to the GitHub repo with the current volume in its label. `config.json` ships Cloudinary credentials and a Discord app ID; `main.go` only sleeps while Music is playing or paused.
- **Daniil** — `src/discord.rs` is a clean minimal IPC client; `src/artwork.rs` does the Deezer lookup with direct-then-proxy fallback and `scutil --proxy` parsing. `src/main.rs` updates only on track/state change and clears on stop. Small images use `pause_icon` and `am_icon_001` assets of its own Discord application.

## 4. Gaps & ideas

Features that at least one reference app has and TunePresence does not (or only partially). Priority is a suggestion: **P0** = ship-blocker for a public release, **P1** = high value, **P2** = nice to have, **P3** = optional / questionable.

| # | Gap | Who has it | TunePresence today | Priority | Implementation hint |
|---|---|---|---|---|---|
| 1 | Developer ID signing + notarization | Applepie (notarized DMG, hardened runtime) | Ad-hoc `codesign --sign -` only (`scripts/build_app.sh`); Gatekeeper blocks the zip on other Macs and Automation permission is re-requested after each rebuild | **P0** | Add Developer ID import, `xcodebuild`/`codesign --options runtime --timestamp`, `notarytool submit --wait`, `stapler staple` to `.github/workflows/release.yml`; Applepie's workflow is a working template |
| 2 | Sparkle auto-update | Applepie (stable + beta appcast, EdDSA), Sunsets (`appcast.xml`, auto-check toggle) | Not implemented; users must download and replace the app manually | **P1** | Add Sparkle 2 via SPM, `SUFeedURL` + `SUPublicEDKey` in `Resources/Info.plist`, a "Check for Updates" button in the About tab, and `generate_appcast` in the release workflow |
| 3 | Homebrew distribution | Applepie (cask), NextFire and Rit3zh (tap formulae with `service` blocks) | Not implemented; only a GitHub release zip | **P1** | Publish a cask (or tap formula) pointing at the notarized zip/DMG; a `brew services`-style formula only makes sense for a CLI, a cask fits the menu bar app |
| 4 | pyatv-based Apple TV / HomePod support (read + device picker + pairing) | Applepie | Partial: only the active AirPlay output name reported by Music.app, shown in the popover and optionally appended to the second line; no pairing, no remote now-playing, no switching | **P1** | Embed pyatv (PylibKit) or a helper process; browse `_airplay._tcp` with `NWBrowser`; reuse Applepie's pairing PIN window idea; keep Music.app as the default "localhost" source |
| 5 | Animated album artwork | Rit3zh (album page `amp-ambient-video` HLS → ffmpeg → GIF → ImgBB, old uploads deleted) | Not implemented; static artwork only | **P2** | Reuse `collectionViewUrl` from `ITunesCatalog`, scrape the m3u8, convert with ffmpeg (bundled or `/opt/homebrew/bin`), upload to ImgBB with an optional user key, cache per album, fall back silently to static art |
| 6 | Small badge asset (playing / paused / Apple Music glyph) | MacAMRP (`applemusic`), Sunsets (`playing`/`paused`/`stopped`), AM2D (`play`/`pause`/`stop`), Daniil (`pause_icon`), Rit3zh (`lossless-main`) | Only a free-form `smallImageURL`; no built-in badge when the field is empty | **P2** | Upload `play` / `pause` / `applemusic` assets to the default Discord application and pick one when `smallImageURL` is empty and `showWhenPaused` is on; keep the URL override |
| 7 | ScriptingBridge (or notification-first) metadata path | Sunsets and AM2D use ScriptingBridge; MacAMRP reads `playerInfo` userInfo first and only asks AppleScript for position | Polls AppleScript on every tick (guarded by timeouts), which is slow and vulnerable to the macOS 26/27 `current track` error -1728 documented in MacAMRP's README | **P2** | Generate ScriptingBridge headers for `playerState` / `playerPosition` / `currentTrack`; take title/artist/album/duration from `playerInfo` userInfo when present; keep AppleScript for artwork, seek, AirPlay |
| 8 | MediaRemote fast path | MacAMRP (`dlopen` of `MediaRemote.framework`, `MRMediaRemoteGetNowPlayingInfo`) | Not implemented | **P3** | Hide behind a `MusicControlling` implementation that falls back to AppleScript when the framework or entitlement is unavailable; private API, so keep it out of any Mac App Store plan |
| 9 | Persistent / user-owned artwork hosting | Rit3zh and Zephra (ImgBB), amrpc (own Discord app assets), Celian (Cloudinary) | litterbox 1 h uploads; URLs expire and the host is a third party | **P2** | Add an optional ImgBB key (or custom upload endpoint) in the Artwork tab; keep litterbox as the zero-config default. Do **not** copy amrpc's user-token asset upload (self-bot risk) |
| 10 | Custom text templates | Rit3zh (`{title}` / `{artist}` / `{album}` for activity name, large text, small text), Zephra (`replaceVariables`) | Fixed options only (status display picker, second-line picker) | **P2** | Accept a format string in `PresenceOptions`, expand placeholders in `ActivityBuilder`, validate the 2…128 character Discord limit |
| 11 | Last.fm scrobbling | Zephra (`lastfmapi`, auth callback, updateNowPlaying + scrobble) | Not implemented | **P3** | Out of core scope; if added, use the Last.fm auth flow, store the session key in Keychain, scrobble when position passes 50 % or 4 minutes |
| 12 | Crash reporting / diagnostics export | Applepie and Zephra (Sentry) | `os.Logger` plus `lastError` in the popover only; no way for a user to export logs | **P2** | Add a "Copy diagnostics" button (last error, connection state, recent log lines) before considering a Sentry dependency; keeps the zero-dependency promise |
| 13 | Larger localization with completeness checks | Applepie (en, ko), Zephra (6 locales via Crowdin) | 21 languages shipped, but no test guards against a missing key when strings change | **P1** | Add a unit test asserting every `TranslationProviders` table contains all `EnglishStrings` keys; run it in `release.yml` |
| 14 | Proxy handling | Daniil (`HTTPS_PROXY` env + `scutil --proxy` fallback) | `URLSession.shared` (honours system proxy) but no explicit env/proxy configuration | **P3** | Usually unnecessary; if needed, read `HTTPS_PROXY` and set `connectionProxyDictionary` on a dedicated `URLSessionConfiguration` used by `ITunesCatalog` and `LitterboxUploader` |
| 15 | UI tests | Applepie (`Applepie-RPCUITests`) | Unit tests only (`Tests/TunePresenceCoreTests`) | **P3** | Add an XCUITest target later; the existing DEBUG `SnapshotRenderer` already gives visual regression coverage cheaply |
| 16 | Live radio / stream handling | Zephra (scrapes music.apple.com search for Radio Station art, labels state "LIVE", button "Play on Apple Music") | Duration 0 already suppresses the progress bar, but a live stream usually falls through to a litterbox upload of the current artwork | **P3** | When `duration == 0` and catalog matching fails, try a music.apple.com search scrape for station art and link; otherwise keep the local-artwork fallback |

### Implemented after this comparison

The following gaps from the table above were closed in TunePresence after the comparison was written:

- **#9 Persistent artwork hosting** — ImgBB uploader with your own API key is now selectable in *Settings → Artwork → Artwork Hosting* (with expiry-aware re-upload for temporary litterbox URLs).
- **#10 Custom text templates** — *Settings → Presence → Custom text templates* with `{title}`, `{artist}`, `{album}`, `{albumArtist}`, `{year}` and `{device}` placeholders.
- **#12 Diagnostics export** — *Settings → Advanced → Copy diagnostics* copies connection state, options and the last 10 minutes of log output.
- **#13 Localization completeness tests** — `TunePresenceL10nTests` asserts every language table matches the English key set, has no empty strings, and preserves format/template placeholders.
- **#16 Live stream handling** — streams with no duration already hide the progress bar; they fall through to the artwork host like other unmatched tracks.

Still open by design (needs external accounts or infrastructure): Developer ID notarization, Sparkle auto-update, Homebrew cask, pyatv-based Apple TV/HomePod remote playback, animated artwork, built-in Discord badge assets, MediaRemote fast path, Last.fm.

### Where TunePresence already leads

- **Seek control** — the only app in the set that lets you click or drag the progress bar to seek, and it also detects external seeks (drift > 2.5 s) and re-sends.
- **`status_display_type` + clickable text/asset URLs** — only NextFire uses them too; none of the Swift apps do.
- **Configurable link buttons** — Apple Music, Spotify search, both or none (references offer at most one hard-coded button).
- **Strict catalog matching with selectable storefronts** — US/JP/KR presets plus a 7-day / 1-hour disk cache and a "Clear caches" button.
- **Custom images** — arbitrary large-image override (URL or Discord asset key) and small-image URL, which no reference exposes in its UI.
- **Menu bar icon modes** — always / while playing / hidden with a Dock icon fallback.
- **Localization breadth** — 21 in-app languages versus 2 (Applepie) and 6 (Zephra).
- **Zero third-party dependencies and a SwiftPM-only build** — no Xcode project, no Python runtime, no Node/Electron.
- **Unit tests** — only Applepie also has tests, and TunePresence's cover the catalog, IPC framing, payload builder, uploader and controller logic.

### Suggested roadmap from the gaps

1. **Before a public release (P0/P1):** Developer ID signing + notarization, Sparkle auto-update, Homebrew cask, a localization completeness test, then the pyatv / Apple TV–HomePod source if remote playback matters to users.
2. **Next (P2):** built-in small badge assets, ScriptingBridge or notification-first metadata reads (macOS 26/27 resilience), optional ImgBB hosting, custom text templates, diagnostics export, animated artwork as an opt-in.
3. **Later / optional (P3):** MediaRemote fast path, live-radio lookup, Last.fm, proxy configuration, UI tests.

### Things the references do that TunePresence should probably **not** copy

- Personal Discord user token usage for asset uploads (amrpc) — self-bot territory.
- Committing third-party upload credentials (celian-hamon `config.json`).
- Clearing presence on pause with no option (NextFire, AMDRPC, Rit3zh, Applepie) — TunePresence already offers the toggle.
- Unmatched first-result artwork lookup (Sunsets, AM2D, Rit3zh) — TunePresence's strict matching is deliberately better.

---

## Post-comparison update: multi-source support (v1.2.0)

After this comparison was written, TunePresence expanded from Apple Music-only to multiple sources:

- **Spotify desktop** — direct AppleScript bridge (metadata, artwork URL, transport, seek).
- **Tidal desktop and other players** — system-wide Now Playing via the private MediaRemote framework (read, transport, seek).
- **YouTube Music, Spotify Web, Tidal Web and other web players** — optional Manifest V3 browser extension (`extension/`) that posts now-playing updates to a hardened loopback endpoint (`127.0.0.1:47391`).
- **Source selection** — a pure, unit-tested selector follows whichever enabled source is playing (playing beats paused; extension > Apple Music > Spotify > system), with per-source toggles in *Settings → Sources*.

This goes beyond every app in the comparison table (none supports more than one ecosystem), apart from Zephra's archived cross-platform Windows/macOS build and generic browser presences via PreMiD.
