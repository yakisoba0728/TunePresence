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

Useful while working on the UI:

```sh
.build/debug/TunePresence --snapshot /tmp/shots playing   # render the panel, settings and welcome window offscreen
.build/debug/TunePresence --show-window                   # open the standalone Now Playing window
```

`--snapshot` accepts `playing`, `blue`, `youtube`, `paused`, `empty`, `airplay`, `settings`, `welcome`, `locale-<code>` and `help`. It writes PNGs into the folder you pass, so you can check a design change without launching the app.

Some tests talk to the real Music app, the real Discord socket or the iTunes API. They skip themselves or degrade gracefully when those aren't available; the live Discord handshake test is opt-in:

```sh
TUNEPRESENCE_LIVE_DISCORD_TESTS=1 swift test --filter DiscordIPCClientTestsLiveIntegration
```

## Project layout

```
Sources/
  TunePresenceCore/      platform logic (bridges, Discord IPC, catalog, presence controller)
  TunePresenceL10n/      localization tables + lookup
  TunePresence/          SwiftUI app (views, app model, windows, debug snapshots)
Tests/
  TunePresenceCoreTests/ unit tests for the core
  TunePresenceL10nTests/ translation completeness tests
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

CI runs the test suite, validates the extension scripts and builds the app bundle on every push and pull request. A maintainer will review as soon as possible — friendly ping if a week goes by without an answer.

## Adding a language

See [docs/contributing/adding-a-language.md](docs/contributing/adding-a-language.md). It's mostly copying one file and translating a list of short UI strings; no Swift knowledge beyond that is needed.

## Adding a player

See [docs/contributing/adding-a-player.md](docs/contributing/adding-a-player.md).

## Releases

Maintainers tag releases (`vX.Y.Z`). Pushing a tag runs the Release workflow, which tests, builds `TunePresence-<version>.zip` and attaches it to a GitHub release. Update `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` in the same commit that bumps the version.
