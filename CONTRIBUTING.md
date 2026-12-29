# Contributing to TunePresence

Thanks for wanting to help. TunePresence is a small project and every contribution matters — a bug report with clear logs, a better Korean translation, a new player, or a nicer icon all count.

This guide explains how to get set up and the easiest ways to help. By taking part you agree to follow our [Code of Conduct](CODE_OF_CONDUCT.md).

## Ways to contribute

| I want to… | Start here |
| --- | --- |
| Report a bug | [Open a bug report](https://github.com/yakisoba0728/TunePresence/issues/new?template=bug_report.yml) |
| Suggest a feature or a new player | [Open a feature request](https://github.com/yakisoba0728/TunePresence/issues/new?template=feature_request.yml) |
| Fix or improve a translation | [Adding or improving a language](docs/contributing/adding-a-language.md) |
| Add support for another player | [Adding a player](docs/contributing/adding-a-player.md) |
| Pick up a small task | [Good first issues](https://github.com/yakisoba0728/TunePresence/labels/good%20first%20issue) |
| Report a security issue | Privately, via [SECURITY.md](SECURITY.md) — please don't open a public issue |

## Development setup

You need macOS 15 or later and Xcode 16 (or a matching Swift 6 toolchain). There are no third-party Swift packages to install.

```sh
git clone https://github.com/yakisoba0728/TunePresence.git
cd TunePresence
swift build                 # debug build
swift test                  # unit tests
./scripts/build_app.sh      # release app bundle in dist/ (options: --install --run --zip)
```

### Offline checks

```sh
node --test Tests/ExtensionTests/*.test.js
./scripts/render_snapshots.sh               # 81 PNGs and native player checks
./scripts/package_connector.sh              # dist/TunePresence-Connector.tar.gz
.build/debug/TunePresence --snapshot /tmp/shots locale-ko
.build/debug/TunePresence --snapshot /tmp/shots player-checks
.build/debug/TunePresence --show-window
```

The snapshot command uses isolated preferences, a synthetic track and fake services. Choose `playing`, `blue`, `spotify`, `youtube`, `paused`, `empty`, `private`, `airplay`, `settings`, `welcome` or `locale-<code>`. The `player-checks` variant needs a macOS window session and verifies shortcuts, seek, read-only playback and hide/reopen behaviour without pressing global keys. The separate `--show-window` command launches the real app.

To measure the running release build, use `python3 scripts/measure_usage.py --seconds 120`. Record the player, playback state and window visibility with each run. Include several comparable runs when changing timers, caching or transport logic.

### Icons and gallery

Run the following commands from the repository root on a Mac. Review both appearances, the Korean gallery and the Arabic layout before committing screenshots.

```sh
swift scripts/draw_icon.swift Resources/icon-source.png Resources/MenuBarTemplate@2x.png
swift scripts/make_icon.swift Resources/icon-source.png Resources/AppIcon.icns docs/screenshots/icon.png extension/icons
./scripts/render_snapshots.sh
swift scripts/render_gallery.swift
```

The artwork in `docs/artwork/` belongs to offline demo tracks. The gallery uses the app's actual controls. For a silent, isolated preview of the progress bar, run `.build/debug/TunePresence --snapshot snapshots wave`. This optional command steps the five layers through one cycle at 20 frames per second and saves the animated strip as `snapshots/wave.png`. The gallery's full-panel preview keeps the rest of the player still.

### Optional integrations

By default, Swift tests use fakes and local loopback fixtures. Only opt in on a development machine. The music tests read current playback, network tests contact external services, and the Discord tests can affect a real account's activity.

```sh
TUNEPRESENCE_LIVE_MUSIC_TESTS=1 swift test --filter 'MusicBridgeTests|MediaRemoteBridgeTests'
TUNEPRESENCE_LIVE_NETWORK_TESTS=1 swift test --filter testLiveGitHubReleaseCheck
TUNEPRESENCE_LIVE_DISCORD_TESTS=1 swift test --filter DiscordIPCClientTestsLiveIntegration
```

## Project layout

```
Sources/
  TunePresenceCore/      platform logic (bridges, Discord IPC, catalog, presence controller)
  TunePresenceL10n/      localization tables + lookup
  TunePresence/          SwiftUI app (views, app model, windows, debug snapshots)
Tests/
  TunePresenceAppTests/  setup, preferences, player visibility and cover cache tests
  TunePresenceCoreTests/ unit tests for the core
  TunePresenceL10nTests/ translation completeness tests
  ExtensionTests/        Node tests for browser events, heartbeats and tab ownership
extension/               Manifest V3 browser extension (vanilla JS, no build step)
docs/                    screenshots, audits, contributor guides
scripts/                 build_app.sh, icon drawing scripts
Resources/               Info.plist, AppIcon.icns
```

## Coding guidelines

- **Swift 5 language mode, Swift 6 toolchain.** Keep code warning-free and `Sendable`-clean where practical.
- **No third-party dependencies.** The app deliberately has none; please don't add a package for something that fits in a few dozen lines.
- **Keep `TunePresenceCore` UI-free.** Views belong in `Sources/TunePresence`.
- **Pure logic gets a test.** Matching rules, payload building, parsers, selectors and bridges all have unit tests — add yours next to them.
- **User-facing text goes through `L10n`.** Add the key to `EnglishStrings.swift` and `KoreanStrings.swift`, and add it to every other language (the parity test will remind you). Brand names like Apple Music or Spotify stay untranslated.
- **Small, focused commits.** A sentence in the imperative mood ("Fix artwork retry after going offline") is perfect.
- **Comments explain why, not what.** Especially around concurrency, timeouts and security checks.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Make your change, add or update tests, and run `swift test`.
3. For UI changes, include a `--snapshot` image in the pull request description.
4. Keep the pull request description short: what changed, why, and how you tested it.

CI runs Swift and Node tests, builds the app and connector, checks the hosted player and validates UI snapshots on pull requests and pushes to main. A maintainer will review as soon as possible — friendly ping if a week goes by without an answer.

## Adding a language

See [docs/contributing/adding-a-language.md](docs/contributing/adding-a-language.md). It's mostly copying one file and translating a list of short UI strings; no Swift knowledge beyond that is needed.

## Adding a player

See [docs/contributing/adding-a-player.md](docs/contributing/adding-a-player.md).

## Releases

Update both bundle version fields in `Resources/Info.plist`. After CI passes on the merged commit, push its matching `vX.Y.Z` tag. Release checks the tag against the bundle version and publishes `TunePresence-<version>.zip`, `TunePresence-Connector.tar.gz` and `SHA256SUMS`. Keep the connector in a separate tar archive because older app versions select the first ZIP. Confirm the tap's version and SHA-256 against the published app archive before upgrading the cask.
