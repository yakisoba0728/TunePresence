# TunePresence

**Apple Music on your Discord profile — a tiny native macOS menu bar app.**

TunePresence shows what you're listening to in Apple Music as Discord Rich Presence: the real album artwork, track title, artist, album, a live progress bar, and an optional *Listen on Apple Music* button.

It's a 100% native SwiftUI app with no runtime dependencies — Discord IPC is spoken directly over the local Unix socket, and Apple Music is read through AppleScript.

<p align="center">
  <img src="docs/screenshots/popover-playing-dark.png" width="300" alt="Now playing popover">
  <img src="docs/screenshots/popover-empty-dark.png" width="300" alt="Nothing playing popover">
</p>
<p align="center">
  <img src="docs/screenshots/settings-dark.png" width="400" alt="Settings window">
  <img src="docs/screenshots/welcome.png" width="380" alt="Welcome window">
</p>

## Features

- 🎵 **Now Playing on Discord** — title, artist, album, and live playback progress.
- 🖼 **Real album artwork** — resolved from the public iTunes Search API with strict title/artist/album/duration matching, or uploaded from Music.app for local tracks that aren't in the catalog.
- 🎛 **Native menu bar UI** — a polished popover with blurred artwork backdrop, transport controls (previous / play-pause / next), and a live progress bar.
- ⚙️ **Configurable** — Listening/Playing activity type, which line is the status name, second line format, link buttons (Apple Music / Spotify), keep-visible-while-paused, polling interval, and your own Discord application ID.
- 🚀 **Launch at login** — via `SMAppService`.
- 🌐 **English & 한국어** — follows the system language, or pick one in Settings.
- 🔒 **Local-first** — track metadata goes only to your local Discord client. Network requests are limited to the iTunes Search API and (only when there is no catalog match) a temporary cover upload to litterbox.catbox.moe.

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

| Section | What you can change |
|---|---|
| **Discord Presence** | Activity type (Listening / Playing), which line is the bold status name, second line (Artist • Album / Artist / Album), playback progress, keep showing while paused, link buttons |
| **Artwork** | Catalog artwork matching, local artwork upload fallback |
| **General** | Launch at login, polling interval, language (System / English / 한국어) |
| **Advanced** | Discord Application ID, reconnect, clear caches |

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
  - `LitterboxUploader` — temporary artwork hosting for unmatched local tracks.
  - `ActivityBuilder` — pure translation from a track snapshot to a Discord activity payload.
  - `PresenceController` — the orchestrator: polls + reacts to `com.apple.Music.playerInfo`, dedupes updates, detects seeks, heartbeats, handles Discord lifecycle.
- `TunePresence` — the SwiftUI app: `MenuBarExtra` popover, Settings window, first-launch welcome window, and the app icon drawn in code.

## Development

```sh
swift build                 # debug build
swift test                  # unit tests (some live tests skip themselves when Music/Discord/network are unavailable)
./scripts/build_app.sh      # release .app bundle in dist/
swift scripts/draw_icon.swift Resources/icon-source.png
swift scripts/make_icon.swift Resources/icon-source.png Resources/AppIcon.icns
```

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
