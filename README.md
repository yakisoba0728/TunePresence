<div align="center">
  <img src="docs/screenshots/icon.png" width="120" alt="TunePresence">
  <h1>TunePresence</h1>
  <p><strong>Now playing, on your Discord profile.</strong><br>
  A small native macOS menu bar app for Apple Music, Spotify, Tidal and YouTube Music.</p>
  <p>
    <a href="https://github.com/yakisoba0728/TunePresence/releases/latest"><img src="https://img.shields.io/github/v/release/yakisoba0728/TunePresence?style=flat-square" alt="Latest release"></a>
    <a href="https://github.com/yakisoba0728/TunePresence/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/yakisoba0728/TunePresence/ci.yml?branch=main&style=flat-square" alt="CI"></a>
    <a href="LICENSE"><img src="https://img.shields.io/github/license/yakisoba0728/TunePresence?style=flat-square" alt="MIT license"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B-1c1c1e?style=flat-square" alt="macOS 15+">
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/popover-playing-dark.png" width="270" alt="Apple Music playing">
  <img src="docs/screenshots/popover-spotify-dark.png" width="270" alt="Spotify desktop player">
  <img src="docs/screenshots/popover-youtube-dark.png" width="270" alt="YouTube Music with read-only progress">
</p>

---

Control playback from the menu bar and share the current track with Discord. The player picks up colours from the cover and shows elapsed and remaining time. It works without Apple Music running. You can also use it as a local player with sharing paused.

- **Pause sharing** from the player or **Settings → General**. TunePresence clears its Discord activity, keeps playback running and remembers the switch across restarts.
- **Use the keyboard** in the player. Space toggles playback, ⌘← and ⌘→ change tracks, and ⌘, opens Settings. The native slider supports seeking on controllable players. Browser reports show progress and a link back to the site.
- **Copy a song or link** from the ••• menu. Spotify desktop supplies a direct track link when the player provides its ID.
- **Preview your status** under **Settings → Presence**. Choose which details, buttons and progress information appear on Discord.

The macOS app uses Swift, SwiftUI and AppKit with no third-party runtime packages. It talks directly to the Discord desktop app over local IPC.

## Players it follows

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

## A closer look

| Sources | Presence | Artwork |
| :---: | :---: | :---: |
| <img src="docs/screenshots/settings-sources-dark.png" width="250" alt="Sources settings"> | <img src="docs/screenshots/settings-presence-dark.png" width="250" alt="Presence settings"> | <img src="docs/screenshots/settings-artwork-dark.png" width="250" alt="Artwork settings"> |

See the [first-run choices](docs/screenshots/sharing.png), [paused sharing](docs/screenshots/popover-private-dark.png), [AirPlay output](docs/screenshots/popover-airplay-dark.png) and [full gallery](docs/screenshots).

## Install

The release build requires Apple silicon and macOS 15 or later. Discord desktop is required to publish your status.

**Homebrew**

```sh
brew tap yakisoba0728/tap
brew trust yakisoba0728/tap
brew install --cask tunepresence
```

Homebrew may ask you to trust the tap before installing. Update with `brew upgrade --cask tunepresence`.

**Manual install** — Download `TunePresence-<version>.zip` from [Releases](https://github.com/yakisoba0728/TunePresence/releases/latest), extract it and move `TunePresence.app` to `/Applications`. Each release includes `SHA256SUMS` for the app and the optional connector.

> Releases are ad-hoc signed and are not notarized. macOS may ask you to approve the first launch in System Settings → Privacy & Security and request Automation access again after an update.

**Or build from source** (macOS 15+, Xcode 16 or newer):

```sh
git clone https://github.com/yakisoba0728/TunePresence.git
cd TunePresence
./scripts/build_app.sh --install --run
```

### First launch

Choose your players first. Enable Apple Music only if you use it. You can grant its Automation permission during setup. Then review Discord sharing, catalog matching, optional cover uploads, GitHub checks and launch at login. Playback detection, the browser listener and automatic checks start only after you choose **Get started**. Closing setup quits the app.

Existing installations keep saved preferences, including previously enabled uploads. Review **Settings → Artwork** to change them. Local artwork uploads, animated covers and detection of other system apps are off by default for new setups.

## Browser extension

Download the [optional connector](https://github.com/yakisoba0728/TunePresence/releases/latest/download/TunePresence-Connector.tar.gz) and extract the archive, or use the [`extension/`](extension/) folder from the repository.

1. Enable **Browser extension** and the matching player in **Settings → Sources**.
2. Open the extensions page in Chrome, Edge, Brave or Arc. Turn on **Developer mode**, choose **Load unpacked** and select the extracted `extension/` folder containing `manifest.json`.
3. Reload your music tab and play a track on YouTube Music, Spotify Web or Tidal Web. The Sources pane shows the local connection.

The app update does not update unpacked extensions. Replace the extension files, reload the extension and refresh any open music tabs. See the [connector guide](extension/README.md) for details.

## Privacy & network

**Pause sharing** to stop Discord publication, catalog searches and remote artwork work. TunePresence can still show the local player, accept local connector updates and check for new app versions if enabled. Pausing cannot retract an image that a host has already received. TunePresence has no telemetry, crash reporting or account system.

| Feature | What it uses |
| --- | --- |
| Discord sharing | The local Discord desktop client receives track details, image URLs, links and timestamps according to your settings. |
| Catalog artwork | The public iTunes Search API receives search terms derived from the track, artist and album. The app uses the results for cover and track links. |
| Cover display | TunePresence may request an image from the player's artwork host or a catalog CDN. The player loads images on demand while visible. |
| Upload local artwork | If enabled, a cover without a catalog match can go to Litterbox (one hour) or ImgBB (your API key in Keychain). In Settings this switch works independently of catalog matching. Turn it off to prevent fallback uploads even when catalog searches are off. |
| Animated artwork | A separate opt-in uses an Apple Music ambient video and uploads the converted GIF to ImgBB. It requires catalog matching and an ImgBB API key. |
| Browser connector | Metadata from the three supported sites goes to `127.0.0.1:47391`. Disable the listener under **Settings → Sources**. See [connector privacy](extension/PRIVACY.md). |
| Updates | GitHub receives a release metadata request with the app version in the user agent. Toggle automatic checks in **Settings → About**. |

Preferences and a bounded catalog cache stay on this Mac. **Copy diagnostics** includes connection state, settings and the most recent error. It omits song metadata fields, artwork overrides, personal templates, the ImgBB key and system logs. Review the text before sharing it.

## Resource usage

The player stops animating when hidden or covered. Apple Music and Spotify notifications and browser playback events trigger refreshes. The default fallback interval is one second during visible playback, at least three seconds during hidden playback and at least five seconds while hidden and idle. The selected player can skip checks of lower-priority sources. AirPlay checks run only when relevant to the player or the shared status.

Display covers are decoded at up to 512 pixels on the longest side. The UI keeps up to four covers while visible and at most one after both player windows close. Remote cover downloads stop at 8 MiB. The in-memory presence cache holds up to 64 resolved artwork entries or recent misses.

For a local comparison, run `python3 scripts/measure_usage.py --seconds 120` with a release copy already running. Compare runs with the same player, playback state and window visibility. CPU is a percentage of one core. RSS is resident memory, which differs from Activity Monitor's memory footprint. No track or account data is collected.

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
  - `AnimatedArtworkResolver` — opt-in animated covers: Apple Music ambient video → GIF (AVFoundation + ImageIO) → ImgBB
  - `UpdateChecker` — GitHub Releases check with semantic version comparison
  - `SafeURL` / `SafeImageDownloader` / `HTTPBodyLimit` — public-HTTPS-only validation, redirect-checked downloads and bounded response sizes
- `TunePresenceL10n` — 21 language tables, kept separate so tests can verify completeness
- `TunePresence` — the SwiftUI app: menu bar panel, sidebar Settings, standalone Now Playing window, welcome window, diagnostics, Keychain and launch-at-login helpers
- `extension/` — Manifest V3 browser extension

</details>

## Languages

English, 한국어, 日本語, 简体中文, 繁體中文, Español, Français, Deutsch, Português (Brasil), Italiano, Русский, Українська, Polski, Nederlands, Svenska, Türkçe, العربية (right-to-left), हिन्दी, Bahasa Indonesia, Tiếng Việt, ไทย.

Translations are plain Swift dictionaries and a test keeps every language in sync with English — adding or improving a language is a great first contribution.

## Updates

With automatic checks enabled, TunePresence checks [GitHub Releases](https://github.com/yakisoba0728/TunePresence/releases) shortly after launch and every six hours. **Settings → About** also has a manual check. A green dot on the gear indicates an available update.

- **Homebrew installs** show a copyable `brew upgrade --cask tunepresence` command. The app and its update command both leave replacement to Homebrew.
- **Manual installs** offer **Download & Install**. TunePresence downloads the app archive only when requested, checks the bundle and version, then replaces the installed copy and requests a relaunch.
- **Terminal installs** can run `/Applications/TunePresence.app/Contents/MacOS/TunePresence --install-update` with the app closed. Check the exit status for errors and relaunch failures.

## Good to know

- **Launch at login** uses `SMAppService` (it appears in System Settings → General → Login Items). If macOS refuses to register the app — for example when running an unsigned build from a non-standard location — TunePresence falls back to a per-user LaunchAgent. For scripted setups, `TunePresence --set-login-item on|off` toggles it from a terminal (quit TunePresence first, since macOS does not start a second instance of the same app).
- **Animated album artwork** is opt-in (*Settings → Artwork*). It needs an ImgBB API key; TunePresence fetches the album's ambient video from `music.apple.com`, converts the first few seconds to a GIF with AVFoundation/ImageIO and hosts it on ImgBB. Nothing external (no `ffmpeg`) is required, and any failure keeps the static cover.
- **AirPlay**: the AirPlay chip in the panel is an output picker for the Mac and every Apple TV / HomePod Music can see. Playback started on a HomePod or Apple TV on its own isn't visible to the Mac; the options for that are sketched in [`docs/design/remote-playback.md`](docs/design/remote-playback.md).
- **Browser extension listener** can be switched off in *Settings → Sources* if you never use web players.

## Contributing

Bug reports, translations, new sources and design tweaks are all welcome. Start with [`CONTRIBUTING.md`](CONTRIBUTING.md) — it covers the dev setup, how to add a language or a player, and what a good pull request looks like. Issues tagged [`good first issue`](https://github.com/yakisoba0728/TunePresence/labels/good%20first%20issue) are a good place to begin.

## License

[MIT](LICENSE)
