# Adding a player

TunePresence follows multiple music sources through one small protocol. If you want it to support another player, here is the whole path.

## How sources work

```
MusicBridge ───────┐
SpotifyBridge ─────┤
MediaRemoteBridge ─┼─▶ SourceCoordinator ─▶ PresenceController ─▶ Discord
ExtensionBridge ───┘        ▲
                       SourceSelector (which source is playing?)
```

- Every bridge conforms to `MusicControlling` (`Sources/TunePresenceCore/Music/MusicControlling.swift`):
  - `fetchNowPlaying() async -> NowPlaying?`
  - `fetchArtworkData() async -> Data?` (and `fetchArtworkData(for trackKey:)` if the source can change between calls)
  - `send(_ command: PlaybackCommand)` and `seek(to:)`
  - `fetchActiveAirPlayDevices()` (only Apple Music needs this)
  - `activeSourceSupportsControl()`
- A `NowPlaying` snapshot carries the track metadata, playback position and `sampledAt` (the controller interpolates the live position), plus `source: MediaSourceKind`, an optional `sourceName`, `artworkURL` and `sourceURL`.
- `SourceSelector.choose(...)` is a pure function that decides which snapshot wins: playing beats paused; among playing sources the order is browser extension → Apple Music → Spotify → system Now Playing. It has thorough unit tests in `Tests/TunePresenceCoreTests/SourceSelectorTests.swift`.

## The easy case: the player shows up in System Now Playing

If the player integrates with macOS Now Playing (Control Centre shows its track), **it already works** through `MediaRemoteBridge` — nothing to code. The "Other apps" toggle in *Settings → Sources* covers it, and the source is labelled with the app's name. If you want a nicer source label or icon, add a case to `MediaSourceKind` and map its bundle identifier in `MediaSourceKind.from(bundleIdentifier:appName:)`.

## A dedicated bridge

Do this when the player has a scripting interface or its own API and you want reliable metadata, artwork and controls.

1. **Create the bridge** in `Sources/TunePresenceCore/Music/`, for example `DeezerBridge.swift`.
   - Check `NSRunningApplication.runningApplications(withBundleIdentifier:)` before doing any work, and never launch the app from a read.
   - Follow the pattern in `MusicBridge.swift` / `SpotifyBridge.swift`: run scripts on a worker queue behind a serial gate with a timeout that starts when the script begins, and keep parsing in pure `static` functions so they can be unit-tested without the app installed.
   - Fill in `source` / `sourceName` on the returned `NowPlaying` and set `isControllable` honestly.
2. **Add a `MediaSourceKind` case** (for example `.deezer`) with a default name and an SF Symbol, and a toggle in `SourcePreferences` + `PresenceOptions` (`sourceDeezer`) including `CodingKeys` and the tolerant `init(from:)`.
3. **Wire it into `SourceCoordinator`**: instantiate the bridge, poll it when enabled (throttle paused polls like the existing ones), pass its snapshot to `SourceSelector.choose`, and route `fetchArtworkData`, `send` and `seek` to it when it is the active source. Extend `SelectedSource` and `SourceSelector.choose` — and add cases to `SourceSelectorTests`.
4. **Expose the toggle** in `SourcesSettingsTab` (`Sources/TunePresence/Views/SettingsView.swift`) and add the matching localization keys to every language (the parity test will list the missing ones).
5. **Tests**: parser/script tests in `Tests/TunePresenceCoreTests/`, plus selector tests for the new source's priority.
6. **Docs**: add a row to the "Players it follows" table in `README.md`.

## Browser players

Web players don't need a native bridge. Add the site to `extension/manifest.json` (`content_scripts.matches`), map its hostname to a `source` value in `extension/content.js`, and allow that `source` in `ExtensionBridge.sourceKind(from:url:)`. The content script already prefers the Media Session API, which most modern web players implement, so a new site often works with a one-line change. Remember to add the origin to `TRUSTED_SENDER_PREFIXES` in `extension/background.js` and to `ExtensionBridge`'s host checks if needed.

## Checklist before opening a pull request

- [ ] `swift build` and `swift test` pass
- [ ] New logic has unit tests (no test depends on the player being installed)
- [ ] The source can be disabled in Settings → Sources
- [ ] Localization keys exist in English and Korean, and the parity test is green
- [ ] `README.md` and this guide are updated if user-visible behaviour changed
