# TunePresence

**Apple Music on your Discord profile — a tiny native macOS menu bar app.**

TunePresence shows what you're listening to in Apple Music as Discord Rich Presence: the real album artwork, track title, artist, album, a live progress bar, and an optional *Listen on Apple Music* button.

It's a 100% native SwiftUI app with no runtime dependencies — Discord IPC is spoken directly over the local Unix socket, and Apple Music is read through AppleScript.

<p align="center">
  <img src="docs/screenshots/popover-playing-dark.png" width="290" alt="Now playing popover">
  <img src="docs/screenshots/popover-paused-dark.png" width="290" alt="Paused popover">
  <img src="docs/screenshots/popover-empty-dark.png" width="290" alt="Nothing playing popover">
</p>
<p align="center">
  <img src="docs/screenshots/settings-general-dark.png" width="400" alt="General settings">
  <img src="docs/screenshots/welcome.png" width="360" alt="Welcome window">
</p>

## Features

- 🎵 **Now Playing on Discord** — title, artist, album, and live playback progress, with clickable title/artist/cover links.
- 🖼 **Real album artwork** — resolved from the public iTunes Search API with strict title/artist/album/duration matching (US · JP · KR storefronts, selectable region), or uploaded from Music.app for local tracks that aren't in the catalog (litterbox or ImgBB).
- 🎛 **Native menu bar panel** — blurred album-art backdrop, transport controls (previous / play-pause / next), and a progress bar you can **click or drag to seek**. When paused, the artwork dims with a frosted "Paused" badge.
- 📺 **AirPlay aware** — shows the active AirPlay output (HomePod, Apple TV, …) in the panel and can append it to your Discord status.
- 🎨 **Custom images & text templates** — override the large image (URL or Discord asset key), add a small badge image, or compose both text lines with `{title}`, `{artist}`, `{album}`, `{albumArtist}`, `{year}`, `{device}` placeholders.
- 🧭 **Menu bar icon modes** — *Always show*, *Only while playing*, or *Hidden* (the app then lives in the Dock and shows its panel in a regular window). Reopening the app from Finder/Spotlight always brings the panel back.
- ⚙️ **Configurable presence** — Listening/Playing activity type, which line is the bold status name, second-line format, link buttons (Apple Music / Spotify / both), keep-visible-while-paused, polling interval, and your own Discord application ID.
- 🚀 **Launch at login** via `SMAppService`.
- 🌐 **21 languages** — English, 한국어, 日本語, 简体中文, 繁體中文, Español, Français, Deutsch, Português (Brasil), Italiano, Русский, Українська, Polski, Nederlands, Svenska, Türkçe, العربية (with right-to-left layout), हिन्दी, Bahasa Indonesia, Tiếng Việt, ไทย. A unit test keeps every translation complete.
- 🩺 **Diagnostics** — one click copies connection state, options, and recent logs to the clipboard.
- 🔒 **Local-first** — track metadata goes only to your local Discord client. Network requests are limited to the iTunes Search API and (only when there is no catalog match) a cover upload to your chosen image host.

## Requirements

- macOS 15 Sequoia or later
- Apple Music (the built-in Music.app)
- Discord desktop app running

## Install

### Build from source

```sh
git clone <your-fork-url> TunePresence
cd TunePresence
./scripts/build_app.sh --install --run
```

`build_app.sh` compiles a release binary, assembles `dist/TunePresence.app`, ad-hoc signs it, and (with `--install`) copies it to `/Applications`.

Options: `--install`, `--run`, `--zip` (release archive).

### First launch

1. TunePresence appears in your menu bar (no Dock icon).
2. The welcome window asks for **Automation access to Apple Music** — click *Grant access* and accept the macOS prompt.
3. Play something in Apple Music. Your Discord profile updates within a second.

> If you rebuild the app after granting access, macOS may ask again because the ad-hoc signature changed.

## Settings

| Tab | What you can change |
|---|---|
| **General** | Menu bar icon mode, launch at login, polling interval, language (System + 20 languages), quit |
| **Presence** | Activity type (Listening / Playing), status name, second line, link buttons, progress bar, keep showing while paused, include AirPlay output, custom text templates |
| **Artwork** | Catalog artwork matching, local artwork upload, catalog region, artwork host (litterbox / ImgBB + API key), large-image override, small badge image URL |
| **Advanced** | Discord Application ID, reconnect, clear caches, copy diagnostics, live connection status |
| **About** | Version, credits, license |

### Using your own Discord application

The default application ID is a public Apple Music RPC app ID so the app works out of the box. For your own release, create an application at the [Discord Developer Portal](https://discord.com/developers/applications) and set its ID in **Settings → Advanced → Discord Application ID** (or change `PresenceOptions.defaultClientID`).

## How it works

```
Music.app ──AppleScript──▶ MusicBridge ──▶ PresenceController ──▶ DiscordIPCClient ──▶ Discord (local IPC socket)
                                              │
                         iTunes Search API ◀──┴──▶ ITunesCatalog (artwork + links, cached on disk)
```

- `TunePresenceCore` — platform logic with no UI:
  - `MusicBridge` — AppleScript bridge (metadata, artwork bytes, transport commands, automation permission probe) with timeouts.
  - `DiscordIPCClient` — Unix domain socket client for Discord IPC (handshake, `SET_ACTIVITY`, clear, ping/pong, reconnect).
  - `ITunesCatalog` — iTunes Search API matching with normalization, duration checks, storefront fallback (US/JP/KR), and a JSON cache.
  - `LitterboxUploader` / `ImgBBUploader` — artwork hosting for unmatched local tracks (temporary 1-hour uploads or permanent ImgBB uploads with your own key).
  - `ActivityBuilder` — pure translation from a track snapshot to a Discord activity payload (including custom text templates and image overrides).
  - `PresenceController` — the orchestrator: polls + reacts to `com.apple.Music.playerInfo`, dedupes updates, detects seeks, heartbeats, handles Discord lifecycle.
- `TunePresenceL10n` — the localization tables for 21 languages (kept in its own target so tests can verify completeness).
- `TunePresence` — the SwiftUI app: `MenuBarExtra` panel, tabbed Settings window, standalone "Now Playing" window, first-launch welcome window, diagnostics, and the app icon drawn in code.

## Development

```sh
swift build                 # debug build
swift test                  # unit tests (some live tests skip themselves when Music/Discord/network are unavailable)
./scripts/build_app.sh      # release .app bundle in dist/  (options: --install --run --zip)
swift scripts/draw_icon.swift Resources/icon-source.png      # icon artwork (SF Symbol glyph + gradient)
swift scripts/make_icon.swift Resources/icon-source.png Resources/AppIcon.icns
.build/debug/TunePresence --snapshot /tmp/shots playing      # render UI snapshots offscreen (debug builds)
.build/debug/TunePresence --show-window                      # open the standalone panel window (debug builds)
```

A source-level feature comparison against 12 other open-source Apple Music → Discord RPC apps lives in [`docs/feature-comparison.md`](docs/feature-comparison.md).

Tests that touch the live system (Discord IPC, Music.app, iTunes API) clean up after themselves; they never change your playback state. The live Discord IPC tests are opt-in because Discord throttles repeated handshakes:

```sh
TUNEPRESENCE_LIVE_DISCORD_TESTS=1 swift test --filter DiscordIPCClientTestsLiveIntegration
```

## Credits & prior art

TunePresence was inspired by these open-source projects:

- [NextFire/apple-music-discord-rpc](https://github.com/NextFire/apple-music-discord-rpc) (MIT) — the iTunes matching heuristics and the public Apple Music RPC application ID.
- [Skyline-23/Applepie-RPC](https://github.com/Skyline-23/Applepie-RPC) — ideas for a native menu bar presence app.

Not affiliated with, endorsed by, or connected to Apple Inc. or Discord Inc. Apple Music and Discord are trademarks of their respective owners.

## License

MIT — see [LICENSE](LICENSE).
