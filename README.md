<h1 align="center">
  <img src="docs/screenshots/hero.jpg" alt="TunePresence — Now playing, on Discord." width="100%">
</h1>

<p align="center">
  <a href="https://github.com/yakisoba0728/TunePresence/releases/latest"><strong>Download</strong></a>
  &nbsp; · &nbsp; <a href="README.ko.md">한국어</a>
  &nbsp; · &nbsp; <a href="docs/screenshots/README.md">Gallery</a>
  &nbsp; · &nbsp; <a href="docs/guide.md">Guide</a>
</p>

**TunePresence** puts your music in the macOS menu bar. Change tracks, jump to a favorite part, or share the current song on your Discord profile. Turn sharing off and your music keeps playing.

## Install

For **Apple silicon** running **macOS 15 or later**. You only need the Discord desktop app if you want to share.

```sh
brew tap yakisoba0728/tap
brew trust --cask \
  yakisoba0728/tap/tunepresence
brew install --cask tunepresence
```

Already installed? Run `brew upgrade --cask tunepresence`. For a manual install, open [Releases](https://github.com/yakisoba0728/TunePresence/releases/latest), unzip the app and move it to Applications.

> Releases are ad-hoc signed and have no Apple notarization. macOS may ask you to approve the first launch in System Settings → Privacy & Security. An update may prompt for Automation permission again.

## In the menu bar

![Spotify in dark mode, Apple Music with sharing paused, and a read-only YouTube Music player](docs/screenshots/players.jpg)

**Pick your players.** On first launch, choose the music apps you use. Start a song and click the record in the menu bar. TunePresence checks the current track when you open the player and picks up colors from its cover.

**Get Apple Music covers sooner.** TunePresence prepares local artwork when the song changes. If Music doesn't provide a cover, turn on **Settings → Artwork → Preload Apple Music covers** to fetch an existing catalog match from Apple before you open the player. This option is off by default.

**Follow the song.** Five fine lines drift along the part you've heard. Drag the playhead to seek. The waves settle while you scrub or pause, and stay still in Low Power Mode or with Reduce Motion enabled. [Watch the progress bar](docs/screenshots/wave.png)

**Choose what to share.** Open **Settings → Presence** to preview your Discord status, edit the text and choose links. Switch off **Share on Discord** in the player to clear the status. Your choice persists across launches.

| Player | What you can do |
| --- | --- |
| Apple Music | Play, pause, skip, seek and choose an AirPlay output |
| Spotify desktop | Control playback and copy a track link when available |
| Tidal desktop and other system players | Use the controls available through macOS Now Playing |
| YouTube Music, Spotify Web and Tidal Web | See progress and open the music site with the [optional connector](extension/README.md) |

In the player, press <kbd>Space</kbd> to play or pause, <kbd>⌘ ←</kbd> or <kbd>⌘ →</kbd> to skip, and <kbd>⌘ ,</kbd> for Settings. Use **•••** to copy the song and artist or a link. Browser playback stays under the site's control.

## Privacy

Discord sharing uses the desktop client's local connection. Pausing sharing also stops catalog lookups and remote artwork requests. Local artwork uploads and animated covers are opt-in. The browser listener and GitHub update checks have their own switches. [See which data goes where](docs/guide.md#privacy--network).

## Build and contribute

TunePresence uses SwiftUI and AppKit with no third-party Swift packages. The interface is available in [21 languages](docs/guide.md#languages). See the [contributor guide](CONTRIBUTING.md) for a local build, tests and translations.

[Player setup](docs/guide.md#players) · [Resource usage](docs/guide.md#resource-usage) · [Report a bug](https://github.com/yakisoba0728/TunePresence/issues/new/choose) · [MIT license](LICENSE)
