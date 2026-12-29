# TunePresence guide

[Install](../README.md#install) · [Gallery](screenshots/README.md) · [한국어](../README.ko.md)

## First launch

Choose your players first. Enable Apple Music only if you use it. You can grant its Automation permission during setup. Then review Discord sharing, catalog matching, optional cover uploads, GitHub checks and launch at login. Playback detection, the browser listener and automatic checks start only after you choose **Get started**. Closing setup quits the app.

Existing installations keep saved preferences, including previously enabled uploads. Review **Settings → Artwork** to change them. Local artwork uploads, animated covers and detection of other system apps are off by default for new setups.

## Players

Enable any combination in **Settings → Sources**. TunePresence follows whichever enabled source is playing. Playing takes precedence over paused. If several sources play at once, the browser connector takes priority, followed by Apple Music, Spotify and the system session.

| Player | How it's detected | Transport & seek |
| --- | --- | --- |
| **Apple Music** | AppleScript + `com.apple.Music.playerInfo` notifications | Yes |
| **Spotify** desktop app | AppleScript + Spotify playback notifications | Yes |
| **Tidal** desktop app | System Now Playing (MediaRemote) | Yes |
| **YouTube Music** (music.youtube.com) | Browser extension | Progress only |
| **AirPlay outputs** (HomePod, Apple TV) | Choose an output from the Apple Music AirPlay menu | — |
| **Spotify Web**, **Tidal Web** | Browser extension | Progress only |
| Any other player in Now Playing | System Now Playing (MediaRemote) | Yes |

## The player

When the last player window closes, TunePresence keeps your Discord activity up to date using notifications and slower fallback polls. When you reopen the player, it reads the enabled sources immediately. Track details, controls and the cover appear for the newly confirmed song. A slow response shows a progress indicator after a short delay. If you see the wrong title in a browser, reload the music tab and check that you are using the latest connector.

Use **•••** to copy track details or a link. Spotify desktop provides a direct link when a track ID is available. The **AirPlay** menu routes Music.app to the Mac, a HomePod or an Apple TV. Playback started independently on a remote speaker is outside the Mac's session. See [remote playback](design/remote-playback.md).

The player can stay in the menu bar, appear only during playback or open as a standalone window. When you hide the menu item, use the Dock icon to get back to the player.

## Browser extension

Download the [optional connector](https://github.com/yakisoba0728/TunePresence/releases/latest/download/TunePresence-Connector.tar.gz) and extract the archive, or use the [`extension/`](../extension/) folder from the repository.

1. Enable **Browser extension** and the matching player in **Settings → Sources**.
2. Open the extensions page in Chrome, Edge, Brave or Arc. Turn on **Developer mode**, choose **Load unpacked** and select the extracted `extension/` folder containing `manifest.json`.
3. Reload your music tab and play a track on YouTube Music, Spotify Web or Tidal Web. The Sources pane shows the local connection.

The app update does not update unpacked extensions. Replace the extension files, reload the extension and refresh any open music tabs. See the [connector guide](../extension/README.md) for details.

## Privacy & network

**Pause sharing** to stop Discord publication, catalog searches and remote artwork work. TunePresence can still show the local player, accept local connector updates and check for new app versions if enabled. Pausing cannot retract an image that a host has already received. TunePresence has no telemetry, crash reporting or account system.

| Feature | What it uses |
| --- | --- |
| Discord sharing | The local Discord desktop client receives track details, image URLs, links and timestamps according to your settings. |
| Catalog artwork | The public iTunes Search API receives search terms derived from the track, artist and album. The app uses the results for cover and track links. |
| Cover display | TunePresence prepares the local cover when Apple Music starts a track. By default, the player requests remote images from an artwork host or catalog CDN only while visible. |
| Preload Apple Music covers | Off by default under **Settings → Artwork**. With Apple Music, Discord sharing and catalog matching enabled, TunePresence can fetch a missing cover from Apple's image servers while the player is hidden. It uses an existing match without another search or upload. |
| Upload local artwork | If enabled, a cover without a catalog match can go to Litterbox (one hour) or ImgBB (your API key in Keychain). In Settings this switch works independently of catalog matching. Turn it off to prevent fallback uploads even when catalog searches are off. |
| Animated artwork | A separate opt-in uses an Apple Music ambient video and uploads the converted GIF to ImgBB. It requires catalog matching and an ImgBB API key. |
| Browser connector | Metadata from the three supported sites goes to `127.0.0.1:47391`. Disable the listener under **Settings → Sources**. See [connector privacy](../extension/PRIVACY.md). |
| Updates | GitHub receives a release metadata request with the app version in the user agent. Toggle automatic checks in **Settings → About**. |

Preferences and a bounded catalog cache stay on this Mac. **Copy diagnostics** includes connection state, settings and the most recent error. It omits song metadata fields, artwork overrides, personal templates, the ImgBB key and system logs. Review the text before sharing it.

## Resource usage

The panel reuses five paths for its progress animation. Core Animation moves them independently while the elapsed and remaining times refresh once a second. Hiding or covering the player stops the animation. Low Power Mode and Reduce Motion keep the curves still. Apple Music and Spotify notifications and browser playback events trigger refreshes. The default fallback interval is one second during visible playback, at least three seconds during hidden playback and at least five seconds while hidden and idle. The selected player can skip checks of lower-priority sources. AirPlay checks run only when relevant to the player or the shared status.

Display covers are decoded at up to 512 pixels on the longest side. The UI keeps up to four covers while visible and at most one after both player windows close. Foreground downloads stop at 8 MiB. Optional Apple Music preloads stop at 2 MiB, skip Low Power Mode and avoid expensive or constrained networks. Hidden players never schedule cover retries. The in-memory presence cache holds up to 64 resolved artwork entries or recent misses.

For a local comparison, run `python3 scripts/measure_usage.py --seconds 120` with a release copy already running. Compare runs with the same player, playback state and window visibility. CPU is a percentage of one core. RSS is resident memory, which differs from Activity Monitor's memory footprint. No track or account data is collected.

## Updates

With automatic checks enabled, TunePresence checks [GitHub Releases](https://github.com/yakisoba0728/TunePresence/releases) shortly after launch and every six hours. **Settings → About** also has a manual check. A green dot on the gear indicates an available update.

- **Homebrew installs** show a copyable `brew upgrade --cask tunepresence` command. The app and its update command both leave replacement to Homebrew.
- **Manual installs** offer **Download & Install**. TunePresence downloads the app archive only when requested, checks the bundle and version, then replaces the installed copy and requests a relaunch.
- **Terminal installs** can run `/Applications/TunePresence.app/Contents/MacOS/TunePresence --install-update` with the app closed. Check the exit status for errors and relaunch failures.

## Launch at login

TunePresence uses `SMAppService`. Review it in System Settings → General → Login Items. If macOS declines registration, TunePresence can use a per-user LaunchAgent. For a scripted setup, quit the app and run `/Applications/TunePresence.app/Contents/MacOS/TunePresence --set-login-item on` or pass `off` to disable it.

## Under the hood

```
Music.app ──AppleScript──▶ MusicBridge ─────┐
Spotify.app ─AppleScript─▶ SpotifyBridge ───┤
Tidal & others ─▶ MediaRemoteBridge ────────┼─▶ SourceCoordinator ─▶ PresenceController ─▶ DiscordIPCClient ─▶ Discord
Browser extension ──HTTP─▶ ExtensionBridge ─┘                              │
                          iTunes Search API ◀┴─▶ ITunesCatalog (artwork + links, disk cache)
```

<details>
<summary><strong>Modules</strong></summary>

- `TunePresenceCore` — platform logic, no UI
  - `MusicBridge`, `SpotifyBridge`, `MediaRemoteBridge`, `ExtensionBridge` — one bridge per player family
  - `SourceCoordinator` + `SourceSelector` — picks the active source, throttles paused polls, routes transport commands
  - `DiscordIPCClient` — Unix-socket Discord IPC (handshake, `SET_ACTIVITY`, ping/pong, reconnect, same-user peer check)
  - `ITunesCatalog` — strict iTunes matching, source-prefixed cache keys, private disk cache
  - `ActivityBuilder` — pure snapshot → Discord activity payload
  - `PresenceController` — event handling, adaptive polling, deduplication, seek detection and Discord heartbeat
  - `PresenceArtwork` — track-bound artwork resolution with cancellation, expiry and retry
  - `AnimatedArtworkResolver` — optional Apple Music ambient video conversion to GIF with AVFoundation and ImageIO, followed by an ImgBB upload
  - `UpdateChecker` — GitHub Releases check with semantic version comparison
  - `SafeURL` / `SafeImageDownloader` / `HTTPBodyLimit` — public-HTTPS-only validation, redirect-checked downloads and bounded response sizes
- `TunePresenceL10n` — 21 language tables, kept separate so tests can verify completeness
- `TunePresence` — SwiftUI views, settings, diagnostics, Keychain and launch-at-login helpers
- `extension/` — Manifest V3 browser extension

</details>

## Languages

English, 한국어, 日本語, 简体中文, 繁體中文, Español, Français, Deutsch, Português (Brasil), Italiano, Русский, Українська, Polski, Nederlands, Svenska, Türkçe, العربية (right-to-left), हिन्दी, Bahasa Indonesia, Tiếng Việt, ไทย.

Translations live in Swift dictionaries. The test suite checks every language against English. [How to add or improve a language](contributing/adding-a-language.md).
