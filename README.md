# TunePresence

**Your music on your Discord profile — a tiny native macOS menu bar app.**

TunePresence shows what you're listening to as Discord Rich Presence: real album artwork, track title, artist, album, a live progress bar you can click or drag to seek, and an optional *Listen on Apple Music* button. It started as an Apple Music companion and now follows **Apple Music, Spotify, Tidal, YouTube Music and other players** too.

[![CI](https://github.com/yakisoba0728/TunePresence/actions/workflows/ci.yml/badge.svg)](https://github.com/yakisoba0728/TunePresence/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/yakisoba0728/TunePresence)](https://github.com/yakisoba0728/TunePresence/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform: macOS 15+](https://img.shields.io/badge/Platform-macOS%2015%2B-lightgrey.svg)

<p align="center">
  <img src="docs/screenshots/popover-playing-dark.png" width="280" alt="Now playing popover">
  <img src="docs/screenshots/popover-youtube-dark.png" width="280" alt="YouTube Music source">
  <img src="docs/screenshots/popover-paused-dark.png" width="280" alt="Paused popover">
</p>
<p align="center">
  <img src="docs/screenshots/settings-sources-dark.png" width="380" alt="Sources settings">
  <img src="docs/screenshots/settings-presence-dark.png" width="380" alt="Presence settings">
</p>

It's a 100% native SwiftUI app with **zero third-party runtime dependencies** — Discord IPC is spoken directly over the local Unix socket, Apple Music and Spotify are read through AppleScript, Tidal and other players through the system Now Playing session, and web players through an optional tiny browser extension.

## Features

- 🎵 **Now Playing on Discord** — title, artist, album, live playback progress, and clickable title/artist/cover links.
- 🎧 **Multi-source** — follows whichever enabled source is playing:

  | Source | How it is detected | Transport controls & seek |
  |---|---|---|
  | **Apple Music** (Music.app) | AppleScript + `com.apple.Music.playerInfo` notifications | ✅ |
  | **Spotify** desktop app | AppleScript (Spotify's scripting dictionary) | ✅ |
  | **Tidal** desktop app | System Now Playing (MediaRemote) | ✅ |
  | **YouTube Music** (music.youtube.com) | Optional browser extension | progress only |
  | **Spotify Web / Tidal Web** (open.spotify.com, listen.tidal.com) | Optional browser extension | progress only |
  | **Other apps** (Deezer, browsers, …) | System Now Playing (MediaRemote) | ✅ |

- 🖼 **Real album artwork** — resolved from the public iTunes Search API with strict title/artist/album/duration matching (US · JP · KR storefronts, selectable region), or taken from the source itself (Spotify, extension, system) and uploaded when the catalog has no match (litterbox or ImgBB).
- 🎛 **Native menu bar panel** — blurred album-art backdrop, transport controls, click/drag-to-seek progress bar, source & AirPlay chips, frosted "Paused" badge.
- 📺 **AirPlay aware** — shows the active AirPlay output (HomePod, Apple TV, …) and can append it to your Discord status.
- 🎨 **Custom images & text templates** — override the large image (URL or Discord asset key), add a small badge image, or compose both lines with `{title}`, `{artist}`, `{album}`, `{albumArtist}`, `{year}`, `{device}`.
- 🧭 **Menu bar icon modes** — *Always*, *Only while playing* (stays while the panel is open), or *Hidden* (lives in the Dock and shows a regular Now Playing window). Reopening the app from Finder/Spotlight always brings the panel back.
- ⚙️ **Configurable presence** — Listening/Playing, status name, second line, link buttons, keep-visible-while-paused, polling interval, your own Discord application ID.
- 🚀 **Launch at login** via `SMAppService`.
- 🌐 **21 languages** — English, 한국어, 日本語, 简体中文, 繁體中文, Español, Français, Deutsch, Português (Brasil), Italiano, Русский, Українська, Polski, Nederlands, Svenska, Türkçe, العربية (right-to-left layout), हिन्दी, Bahasa Indonesia, Tiếng Việt, ไทย. A unit test keeps every translation complete.
- 🪶 **Lightweight** — ~0.5 % CPU / ~37 MB memory while idle, ~1–3 % while playing (adaptive polling: full rate only while music plays, AppleScript throttled when paused and woken instantly by notifications, no timers while the panel is closed).
- 🩺 **Diagnostics** — one click copies connection state, source status, redacted options and recent logs.

## Requirements

- macOS 15 Sequoia or later (Apple silicon or Intel)
- At least one supported player (Apple Music, Spotify desktop, Tidal desktop, or a Chromium-based browser for the extension)
- Discord desktop app running

## Install

### Download

Grab the latest `TunePresence-<version>.zip` from [Releases](https://github.com/yakisoba0728/TunePresence/releases/latest), unzip it and move `TunePresence.app` to `/Applications`.

> Builds are **ad-hoc signed** (no paid Apple Developer ID yet), so on first launch macOS Gatekeeper may block the app. Right-click the app → **Open**, or run `xattr -dr com.apple.quarantine /Applications/TunePresence.app`. Because the signature is ad-hoc, macOS may ask for Automation access again after an update.

### Build from source

```sh
git clone https://github.com/yakisoba0728/TunePresence.git
cd TunePresence
./scripts/build_app.sh --install --run
```

`build_app.sh` compiles a release binary, assembles `dist/TunePresence.app`, ad-hoc signs it, and (with `--install`) copies it to `/Applications`. Options: `--install`, `--run`, `--zip`.

### First launch

1. TunePresence appears in your menu bar (no Dock icon).
2. The welcome window asks for **Automation access to Apple Music** — click *Grant access* and accept the macOS prompt. (Skipping is fine if you only use Spotify/Tidal/YouTube Music.)
3. Play something. Your Discord profile updates within a second.

## Browser extension (YouTube Music, Spotify Web, Tidal Web)

The optional Manifest V3 extension in [`extension/`](extension/) reports what is playing on `music.youtube.com`, `open.spotify.com` and `listen.tidal.com` to the app over a loopback-only endpoint (`http://127.0.0.1:47391`).

1. Open `chrome://extensions` (Chrome, Edge, Brave or Arc) and enable **Developer mode**.
2. Click **Load unpacked** and select the `extension/` folder of this repository.
3. Open one of the supported sites and press play. *Settings → Sources → Browser extension* shows `Listening on 127.0.0.1:47391` and `Connected: YouTube Music` once updates arrive.

See [`extension/README.md`](extension/README.md) for details and troubleshooting.

## Settings

| Tab | What you can change |
|---|---|
| **General** | Menu bar icon mode, launch at login, polling interval, language (System + 20 languages), quit |
| **Sources** | Enable/disable Apple Music, Spotify, Tidal, YouTube Music and other apps; browser extension status |
| **Presence** | Activity type, status name, second line, link buttons, progress bar, keep showing while paused, include AirPlay output, custom text templates |
| **Artwork** | Catalog artwork matching, local artwork upload, catalog region, artwork host (litterbox / ImgBB + API key), large-image override, small badge image URL |
| **Advanced** | Discord Application ID, reconnect, clear caches, copy diagnostics, live connection status |
| **About** | Version, credits, license, GitHub link |

### Using your own Discord application

The default application ID is a public Apple Music RPC app ID so the app works out of the box. For your own release, create an application at the [Discord Developer Portal](https://discord.com/developers/applications) and set its ID in **Settings → Advanced → Discord Application ID** (or change `PresenceOptions.defaultClientID`).

## Privacy & network

TunePresence is local-first, but it is not offline-only. Here is exactly what leaves your Mac:

- **Discord (local IPC socket only)** — the current track title, artist, album, artwork URL and timestamps.
- **iTunes Search API** (`itunes.apple.com`) — track title, artist, album and duration, used to find the official cover and Apple Music links. Not used when catalog artwork matching is turned off.
- **Artwork hosts** — only when catalog matching finds nothing *and* "Upload local artwork" is enabled: the cover image is uploaded to `litterbox.catbox.moe` (expires after 1 hour) or `imgbb.com` (with your own API key, stored in app preferences; redacted from diagnostics).
- **Artwork CDNs** — the app downloads cover images from `mzstatic.com` (Apple), `scdn.co` (Spotify) or the URL reported by the browser extension. Only public HTTPS URLs are fetched; loopback and private-network addresses and redirects to them are rejected.
- **Browser extension** — reads the currently playing track on the three supported music sites and sends it **only** to `127.0.0.1:47391` on this Mac. No analytics, no remote servers. The local endpoint requires a custom header and a loopback `Host` header, so web pages cannot post to it.
- **Logs** — unified system logs contain connection/status events; track titles and artists are logged as private.

No account, telemetry or crash reporting is used.

## Resource usage

Measured on macOS 27 (Apple silicon) with the release build:

| State | CPU | Memory (phys footprint) |
|---|---|---|
| Idle (nothing playing, Music paused) | ~0.4–0.6 % | ~37 MB |
| Playing (heartbeat + progress) | ~1–3 % | ~37 MB |

The app bundle is ~3.5 MB. The only files it writes are a small catalog cache (`~/Library/Application Support/TunePresence/catalog-cache.json`, user-only permissions) and standard `UserDefaults`.

## How it works

```
Music.app ──AppleScript──▶ MusicBridge ─┐
Spotify.app ─AppleScript─▶ SpotifyBridge ─┤
MediaRemote (Tidal, others)▶ MediaRemoteBridge ─┼─▶ SourceCoordinator ─▶ PresenceController ─▶ DiscordIPCClient ─▶ Discord (local IPC)
Browser extension ──HTTP──▶ ExtensionBridge ─┘          │
                               iTunes Search API ◀──────┴─▶ ITunesCatalog (artwork + links, disk cache)
```

- `TunePresenceCore` — platform logic with no UI:
  - `MusicBridge` — Apple Music AppleScript bridge (metadata, artwork bytes, transport, seek, AirPlay outputs) with timeouts and a serialized gate.
  - `SpotifyBridge` — the same for the Spotify desktop app.
  - `MediaRemoteBridge` — system-wide Now Playing via `dlopen`-loaded MediaRemote (Tidal and other players; read, transport, seek).
  - `ExtensionBridge` — hardened loopback HTTP endpoint for the browser extension.
  - `SourceCoordinator` + `SourceSelector` — polls enabled sources, follows the playing one (playing beats paused; extension > Apple Music > Spotify > system), caches throttled paused snapshots, routes commands.
  - `DiscordIPCClient` — Unix socket Discord IPC (handshake, `SET_ACTIVITY`, clear, ping/pong, reconnect, same-user peer check).
  - `ITunesCatalog` — strict iTunes matching, source-prefixed cache keys, private disk cache.
  - `ActivityBuilder` — pure snapshot → Discord activity payload (templates, image overrides, AirPlay, clamped timestamps).
  - `PresenceController` — the orchestrator: adaptive polling, dedupe, seek detection, 10 s heartbeat, Discord lifecycle, artwork resolution with expiry and retry.
  - `SafeURL` / `SafeImageDownloader` — public-HTTPS-only validation and redirect-checked image downloads.
- `TunePresenceL10n` — 21 language tables (separate target so tests can verify completeness).
- `TunePresence` — the SwiftUI app: `MenuBarExtra` panel, tabbed Settings window, standalone Now Playing window, welcome window, diagnostics, icon drawn in code.
- `extension/` — Manifest V3 browser extension (content script + service worker).

## Development

```sh
swift build                 # debug build
swift test                  # 235 tests (live Music/Discord/network tests skip or adapt automatically)
./scripts/build_app.sh      # release .app bundle in dist/  (options: --install --run --zip)
swift scripts/draw_icon.swift Resources/icon-source.png      # icon artwork (SF Symbol glyph + gradient)
swift scripts/make_icon.swift Resources/icon-source.png Resources/AppIcon.icns
.build/debug/TunePresence --snapshot /tmp/shots playing      # render UI snapshots offscreen (debug builds)
.build/debug/TunePresence --show-window                      # open the standalone panel window (debug builds)
```

The live Discord IPC tests are opt-in because Discord throttles repeated handshakes:

```sh
TUNEPRESENCE_LIVE_DISCORD_TESTS=1 swift test --filter DiscordIPCClientTestsLiveIntegration
```

Docs:
- [`docs/feature-comparison.md`](docs/feature-comparison.md) — source-level feature comparison against 12 other open-source Apple Music → Discord RPC apps.
- [`docs/audits/bugs.md`](docs/audits/bugs.md) — independent bug-hunting code review.
- [`docs/audits/security.md`](docs/audits/security.md) — security audit (threat model, findings, remediation).

## Credits & prior art

TunePresence was inspired by these open-source projects:

- [NextFire/apple-music-discord-rpc](https://github.com/NextFire/apple-music-discord-rpc) (MIT) — the iTunes matching heuristics and the public Apple Music RPC application ID.
- [Skyline-23/Applepie-RPC](https://github.com/Skyline-23/Applepie-RPC) — ideas for a native menu bar presence app.

Not affiliated with, endorsed by, or connected to Apple Inc., Discord Inc., Spotify AB or TIDAL Music AS. All trademarks belong to their respective owners.

## License

MIT — see [LICENSE](LICENSE).
