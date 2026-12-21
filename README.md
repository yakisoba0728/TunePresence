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
  <img src="docs/screenshots/popover-blue-dark.png" width="270" alt="Panel tinted by the album cover">
  <img src="docs/screenshots/popover-empty-dark.png" width="270" alt="Nothing playing">
</p>

---

TunePresence lives in your menu bar and shows what you're listening to as Discord Rich Presence: the real album artwork, title, artist, album and a live progress bar you can click or drag to seek. The panel quietly takes its accent colours from the current cover, so every album feels a little different.

It's written entirely in Swift and SwiftUI with no third-party runtime dependencies. Discord IPC is spoken directly over the local Unix socket, Apple Music and Spotify are read through AppleScript, Tidal and other desktop players come from the system Now Playing session, and web players report through a tiny optional browser extension.

## Players it follows

Enable any combination in **Settings → Sources**. TunePresence follows whichever enabled source is playing; playing always wins over paused.

| Player | How it's detected | Transport & seek |
| --- | --- | --- |
| **Apple Music** | AppleScript + `com.apple.Music.playerInfo` notifications | Yes |
| **Spotify** desktop app | AppleScript | Yes |
| **Tidal** desktop app | System Now Playing (MediaRemote) | Yes |
| **YouTube Music** (music.youtube.com) | Browser extension | Progress only |
| **AirPlay outputs** (HomePod, Apple TV) | Shown in the panel; pick the output from the AirPlay menu | — |
| **Spotify Web**, **Tidal Web** | Browser extension | Progress only |
| Any other player in Now Playing | System Now Playing (MediaRemote) | Yes |

## A closer look

| Sources | Presence | Artwork |
| :---: | :---: | :---: |
| <img src="docs/screenshots/settings-sources-dark.png" width="250" alt="Sources settings"> | <img src="docs/screenshots/settings-presence-dark.png" width="250" alt="Presence settings"> | <img src="docs/screenshots/settings-artwork-dark.png" width="250" alt="Artwork settings"> |

More screenshots — paused state, AirPlay output, the welcome window and the About tab — are in [`docs/screenshots`](docs/screenshots).

## Install

**Homebrew**

```sh
brew tap yakisoba0728/tap
brew trust yakisoba0728/tap
brew install --cask tunepresence
```

Recent Homebrew versions ask you to trust third-party taps before installing their casks; `brew trust` records that once.

**Download** the latest `TunePresence-<version>.zip` from [Releases](https://github.com/yakisoba0728/TunePresence/releases/latest), unzip it, and move `TunePresence.app` to `/Applications`.

> Releases are ad-hoc signed (there is no paid Apple Developer ID yet), so Gatekeeper may block the first launch. Right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine /Applications/TunePresence.app`. macOS may ask for Automation access again after an update.

**Or build from source** (macOS 15+, Xcode 16 or newer):

```sh
git clone https://github.com/yakisoba0728/TunePresence.git
cd TunePresence
./scripts/build_app.sh --install --run
```

On first launch a welcome window asks for Automation access to Apple Music (only needed for the Apple Music source — skip it if you use Spotify, Tidal or the browser extension) and offers to start TunePresence automatically when you log in. Launch at login can be changed later in **Settings → General**.

## Browser extension

The optional Manifest V3 extension in [`extension/`](extension/) sends what's playing on `music.youtube.com`, `open.spotify.com` and `listen.tidal.com` to the app over `http://127.0.0.1:47391`.

1. Open `chrome://extensions` in Chrome, Edge, Brave or Arc and turn on **Developer mode**.
2. Choose **Load unpacked** and select the `extension/` folder.
3. Play something on one of the supported sites. **Settings → Sources** shows `Listening on 127.0.0.1:47391` and `Connected: YouTube Music` once updates arrive.

Details and troubleshooting: [`extension/README.md`](extension/README.md).

## Privacy & network

TunePresence is local-first, but it isn't offline-only. This is everything that leaves your Mac:

- **Discord** (local IPC socket) — the current track's title, artist, album, artwork URL and timestamps.
- **iTunes Search API** — title, artist, album and duration, used to find the official cover and Apple Music links. Not called when catalog artwork matching is off.
- **Artwork hosts** — only when catalog matching finds nothing *and* "Upload local artwork" is on: the cover is uploaded to `litterbox.catbox.moe` (expires after an hour) or `imgbb.com` (your own API key, stored in the macOS Keychain and redacted from diagnostics). With *Animated album artwork* enabled, the album's ambient cover video from `music.apple.com` is converted to a GIF and uploaded to `imgbb.com` the same way.
- **Artwork CDNs** — cover images are downloaded from `mzstatic.com`, `scdn.co` or the URL reported by the browser extension. Only public HTTPS URLs are fetched; loopback, private-network addresses and redirects to them are rejected.
- **Browser extension** — reads the current track on the three supported sites and sends it only to `127.0.0.1:47391` on this Mac. The local endpoint requires a custom header and a loopback `Host` header, so web pages can't post to it.
- **GitHub Releases API** — when update checks are enabled (the default), the app asks `api.github.com` for the latest release tag and compares it with its own version. No identifiers are sent; the request is a plain unauthenticated GET. Turn it off in *Settings → About → Updates*.
- **Logs** — connection and status events go to the unified log; track titles and artists are logged as private.

No account, telemetry or crash reporting.

## Resource usage

Measured on macOS 27 with the release build on Apple silicon:

| State | CPU | Memory (phys footprint) |
| --- | --- | --- |
| Idle, nothing playing | ~0.4–0.6 % | ~37 MB |
| Playing | ~1–3 % | ~37 MB |

The app bundle is about 3.5 MB. The only files it writes are a small catalog cache in `~/Library/Application Support/TunePresence/` (owner-only permissions) and standard `UserDefaults`.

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
  - `PresenceController` — adaptive polling, dedupe, seek detection, heartbeat, artwork resolution with expiry and retry
  - `AnimatedArtworkResolver` — opt-in animated covers: Apple Music ambient video → GIF (AVFoundation + ImageIO) → ImgBB
  - `UpdateChecker` — GitHub Releases check with semantic version comparison
  - `SafeURL` / `SafeImageDownloader` / `HTTPBodyLimit` — public-HTTPS-only validation, redirect-checked downloads and bounded response sizes
- `TunePresenceL10n` — 21 language tables, kept separate so tests can verify completeness
- `TunePresence` — the SwiftUI app: menu bar panel, tabbed Settings, standalone Now Playing window, welcome window, diagnostics, Keychain and launch-at-login helpers
- `extension/` — Manifest V3 browser extension

</details>

## Languages

English, 한국어, 日本語, 简体中文, 繁體中文, Español, Français, Deutsch, Português (Brasil), Italiano, Русский, Українська, Polski, Nederlands, Svenska, Türkçe, العربية (right-to-left), हिन्दी, Bahasa Indonesia, Tiếng Việt, ไทย.

Translations are plain Swift dictionaries and a test keeps every language in sync with English — adding or improving a language is a great first contribution.

## Updates

TunePresence checks [GitHub Releases](https://github.com/yakisoba0728/TunePresence/releases) shortly after launch and every few hours (toggle under *Settings → About → Updates*).

- **Available update**: the About tab shows the new version with a **Download & Install** button. It downloads the release zip from GitHub, checks that it contains the promised version, swaps it in for the running copy and relaunches — no browser needed. When a newer release exists, a small green dot appears on the settings gear in the panel.
- **Installed with Homebrew**: the About tab shows `brew upgrade --cask tunepresence` with a copy button instead, so Homebrew stays in charge of the installed version.
- **Scripted setups**: `TunePresence --install-update` performs the same download-and-replace from a terminal (with TunePresence closed).

The check only reads the public release metadata; it never downloads anything unless you press the install button.

## Good to know

- **Launch at login** uses `SMAppService` (it appears in System Settings → General → Login Items). If macOS refuses to register the app — for example when running an unsigned build from a non-standard location — TunePresence falls back to a per-user LaunchAgent. For scripted setups, `TunePresence --set-login-item on|off` toggles it from a terminal (quit TunePresence first, since macOS does not start a second instance of the same app).
- **Animated album artwork** is opt-in (*Settings → Artwork*). It needs an ImgBB API key; TunePresence fetches the album's ambient video from `music.apple.com`, converts the first few seconds to a GIF with AVFoundation/ImageIO and hosts it on ImgBB. Nothing external (no `ffmpeg`) is required, and any failure keeps the static cover.
- **AirPlay**: the AirPlay chip in the panel is an output picker for the Mac and every Apple TV / HomePod Music can see. Playback started on a HomePod or Apple TV on its own isn't visible to the Mac; the options for that are sketched in [`docs/design/remote-playback.md`](docs/design/remote-playback.md).
- **Browser extension listener** can be switched off in *Settings → Sources* if you never use web players.

## Contributing

Bug reports, translations, new sources and design tweaks are all welcome. Start with [`CONTRIBUTING.md`](CONTRIBUTING.md) — it covers the dev setup, how to add a language or a player, and what a good pull request looks like. Issues tagged [`good first issue`](https://github.com/yakisoba0728/TunePresence/labels/good%20first%20issue) are a good place to begin.

## License

[MIT](LICENSE)
