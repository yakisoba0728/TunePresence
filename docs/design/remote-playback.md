# Playback on Apple TV and HomePod

Status: partially implemented — see "What shipped" below. The remaining part is tracked in issue #6.

## What shipped

- **Active output display**: when Music.app is playing to an AirPlay device, the panel shows `Playing on <device>` and the status second line can include the device name (`Settings → Presence → Include AirPlay output in status`).
- **Output picker**: the AirPlay chip in the panel is now a menu listing every output Music.app reports — the Mac itself and each available Apple TV / HomePod on the network. Picking one runs `set current AirPlay devices to {AirPlay device "<name>"}`; picking the Mac clears the set. This covers the "switch AirPlay targets" half of the issue without any extra runtime.

## What is still missing

Playback that is started **on the device itself** (for example asking Siri on a HomePod to play something, or using the Apple TV Music app) never reaches the Mac. Music.app is not involved, so neither AppleScript nor the macOS Now Playing session knows about it.

## How it could be done: a `pyatv` helper

[`pyatv`](https://github.com/postlund/pyatv) speaks the AirPlay/RAOP and Media Remote protocols used by Apple TV and HomePod. It can list devices, pair with them, read what is playing and send transport commands.

A design that keeps the default install lean:

1. **Optional helper, not a dependency.** Ship a small Python helper (`helper/pyatv_bridge.py`) that uses `pyatv` and is installed only when the user opts in (`pipx install` or a bundled virtual environment in `~/Library/Application Support/TunePresence/helper/`). The app never embeds Python.
2. **Local protocol.** The helper talks to the app over the same loopback pattern as the browser extension (a small JSON endpoint on `127.0.0.1`, authenticated with a per-install token written to a user-only file).
3. **Pairing.** Pairing credentials (`pyatv` storage) live next to the helper with `0600` permissions. Pairing is started from a new row in `Settings → Sources`, which shows the PIN prompt.
4. **New source.** A `PyatvBridge` implementing `MusicControlling` reports snapshots with `source: .tidal`-style kinds extended with `.appleTV` / `.homePod`. `SourceSelector` gets one more candidate between the browser extension and Apple Music, with a setting to choose which device to follow.
5. **Fallback.** When the helper is missing, not paired, or crashes, everything keeps working exactly as it does today.

## Why it is not in the default build yet

- It adds a Python runtime to a zero-dependency Swift app; the packaging, update and notarization story needs to be right first.
- Testing needs real Apple TV / HomePod hardware on the same network.
- The AirPlay output picker already covers the common case of playing from the Mac to a HomePod or Apple TV.

If you have the hardware and want to build this, comment on issue #6 — a proof-of-concept helper plus a protocol sketch is the best first step.
