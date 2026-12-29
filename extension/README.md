# TunePresence Connector

Optional browser extension for [TunePresence](../README.md). It reports what is playing in **YouTube Music**, **Spotify Web** and **Tidal Web** to the TunePresence macOS app, so those players can appear in your Discord Rich Presence next to Apple Music.

- Manifest V3, works in Chrome, Edge, Brave and Arc.
- Vanilla JavaScript: no build step, no dependencies, no remote code.
- Talks only to the TunePresence app on this Mac: `http://127.0.0.1:47391`.

## Install

Download [TunePresence-Connector.tar.gz](https://github.com/yakisoba0728/TunePresence/releases/latest/download/TunePresence-Connector.tar.gz) from the latest release and extract its `extension/` folder to a permanent location. You can also use this folder from a local checkout. To update, replace the files in that location, reload the extension and refresh the music tabs. Homebrew updates the Mac app separately.

1. Start TunePresence and open **Settings → Sources**. The **Browser extension** card should read *Listening on 127.0.0.1:47391*. Make sure the matching toggles under **Music Sources** are on: **YouTube Music**, **Spotify**, **Tidal**.
2. Open your browser's extensions page: `chrome://extensions`, `edge://extensions`, `brave://extensions` or `arc://extensions`.
3. Turn on **Developer mode**.
4. Click **Load unpacked** and select this `extension/` folder (the one that contains `manifest.json`).
5. Open <https://music.youtube.com>, <https://open.spotify.com> or <https://listen.tidal.com> and press play. Tabs that were already open before the extension was loaded must be reloaded once. (After reloading or updating the extension, reload the music tab as well.)
6. Back in TunePresence, **Settings → Sources → Browser extension** switches to *Connected: YouTube Music* (or *Spotify* / *Tidal*) as soon as the first update arrives.

The app listens for local player updates automatically. Updates stop being sent as soon as the tab is closed, the track ends, or playback is cleared.

## Supported sites

| Site | `source` | Primary | Fallback when Media Session metadata is missing or incomplete |
|---|---|---|---|
| `music.youtube.com` | `youtube-music` | Media Session API | player bar: `.title`, `.byline` (`Artist • Album • Year`), `img.image`, `#play-pause-button` |
| `open.spotify.com` | `spotify` | Media Session API | now-playing bar: `context-item-info-title`, `context-item-info-subtitles`, `cover-art-image`, `control-button-playpause` |
| `listen.tidal.com` | `tidal` | Media Session API | footer: `footer-track-title`, `footer-artist-name`, footer cover image |

- **Title, artist, album, artwork:** `navigator.mediaSession.metadata` (largest `https` artwork). Missing fields are filled in from the site's DOM.
- **State:** an actively playing `<video>`/`<audio>` element means `playing`; otherwise `navigator.mediaSession.playbackState` (`playing` / `paused`). If `playbackState` is `none` or was never set, a media element that still sits mid-track or the site's own play/pause button can indicate `paused`; when nothing indicates a loaded track, the tab reports nothing. Once a site has reported `playing` or `paused` through `playbackState`, a later `none` is taken at its word: playback stopped.
- **Position and duration:** `currentTime` and `duration` of the active media element (`duration` is omitted for live streams). `timestamp` is the millisecond time at which the position was read, so the app can extrapolate the progress bar.
- **Page URL and track ID.** YouTube Music sends the full watch URL. Spotify and Tidal send `origin + pathname` without the query or hash. All three players use the source and normalized `title|artist|album` for track identity. This lets the app update artwork when autoplay advances before the page URL changes.
- **Heartbeat and resource use.** Media events trigger an immediate read and one follow-up about 500 ms later to catch late song details. Events arriving together share that check. An unchanged track sends a heartbeat every 2 seconds during playback and every 8 seconds when paused. The app expires playing updates after 6 seconds and paused updates after 3 minutes. A fallback check runs every 4 seconds for paused or idle players, slowing to every 12 seconds in hidden idle tabs. Complete Media Session metadata skips the player-bar DOM queries.
- **Clearing.** When playback clears or the tab fires `pagehide`, the extension reports `{ "source": …, "title": "", "state": "stopped" }` once. Polling stops on `pagehide` and resumes immediately if the browser restores the tab.
- **Several tabs.** The playing tab owns the presence. A new playing tab can replace a paused owner immediately. A silent owner expires after 5 seconds if playing or 15 seconds if paused. Closing another tab leaves the owner alone.

The content script never touches playback and never installs Media Session action handlers, so the site's own controls and media keys keep working normally.

## Permissions

| Permission | Why it is needed |
|---|---|
| `host_permissions: http://127.0.0.1:47391/*` | Lets the background service worker POST updates to, and ping, the local TunePresence app. No other host is requested. |
| Content script on `music.youtube.com`, `open.spotify.com`, `listen.tidal.com` | The only pages on which the extension reads the current track. |
| `storage` | Keeps the last request result in `chrome.storage.session` for troubleshooting. Session storage is memory-only and cleared when the browser quits. |

No `tabs`, no `<all_urls>`, no `webRequest`, no remote scripts, no inline scripts.

## How it works

```
music.youtube.com / open.spotify.com / listen.tidal.com
        │  content.js: reads Media Session + DOM + active media element
        │  chrome.runtime.sendMessage  (tp-now-playing / tp-stopped)
        ▼
background.js (MV3 service worker)
        │  POST http://127.0.0.1:47391/v1/now-playing
        │  Content-Type: application/json
        │  X-TunePresence: 1
        ▼
TunePresence app (ExtensionBridge, loopback only)
```

The request is made from the service worker because content scripts are subject to the page's CORS rules and cannot send the custom `X-TunePresence` header cross-origin. The service worker can be stopped by the browser at any time; the content script's heartbeats wake it again, and every message carries everything the worker needs.

## Troubleshooting

**Discord does not change**
- Is TunePresence running? **Settings → Sources → Browser extension** must read *Listening on 127.0.0.1:47391*. If it reads *Could not open the local port*, another process is using port 47391.
- Are the matching **Music Sources** toggles on? A YouTube Music update is ignored while **YouTube Music** is off, Spotify Web while **Spotify** is off, Tidal Web while **Tidal** is off.
- Reload the music tab after installing or reloading the extension, then press play. Pause and play once: the app should react within 2 seconds.
- If another tab was playing and was closed uncleanly (browser crash, tab discarded), the app drops its update after 6 seconds at the latest.

**Inspect the service worker**
1. Open `chrome://extensions`, find **TunePresence Connector** and click **service worker** (Chrome/Edge) or **Inspect views: service worker** (Brave/Arc).
2. In the console, test the connection to the app:
   ```js
   await fetch('http://127.0.0.1:47391/v1/ping').then((r) => r.text())
   // → "ok" when the app is listening
   await chrome.runtime.sendMessage({ type: 'tp-ping' })
   // → { ok: true, status: 200, body: "ok" }
   ```
   `ok: false` means the app is not running, not listening, or something blocks port 47391 (firewall, VPN, security software).
3. Look at the last update the worker sent:
   ```js
   await chrome.storage.session.get('tpStatus')
   // → { tpStatus: { ok: true, error: null, httpStatus: 204, at: …, source: "youtube-music", state: "playing", title: "…" } }
   ```
   `httpStatus: 204` means the app accepted the POST. `error: "unreachable (Failed to fetch)"` means nothing is listening on 127.0.0.1:47391. `error: "HTTP 403"` or `"HTTP 415"` would mean the request headers were wrong.
4. The worker only logs when the connection state changes (`[TunePresence] connected …` / `[TunePresence] app not reachable …`), so a closed app does not flood the console.
5. Send updates by hand to check the app side:
   ```js
   await chrome.runtime.sendMessage({ type: 'tp-now-playing', payload: { source: 'browser', title: 'Test', artist: 'TunePresence', state: 'playing' } })
   await chrome.runtime.sendMessage({ type: 'tp-stopped', source: 'browser' })
   ```

**Still nothing**
- The content script keeps its own errors to itself by design; its console stays quiet. Make sure `content.js` is actually injected by reloading the music tab, and check that the tab's URL matches one of the three supported hosts exactly.
- Spotify and Tidal occasionally change their markup. The DOM fallbacks are best-effort and may need updating; the Media Session path is unaffected by markup changes.
- Chromium throttles timers in hidden tabs after about five minutes. Tabs that are playing audio are exempt, but a *paused* tab left in the background can send its heartbeat as rarely as once a minute, which the app's 3-minute paused timeout tolerates.

## Limitations

- **One-way only.** TunePresence displays what the browser plays; play/pause/skip/seek from the app or Discord is not forwarded to the browser (the app marks extension updates as not controllable).
- **Three sites only.** Other web players are not scraped and the manifest does not request access to them.
- **One playing tab at a time.** When two tabs are playing, the one that started first (or took over while the other was paused) owns the presence until it pauses, closes or goes silent.
- **No album on some pages.** Spotify's and Tidal's DOM fallbacks do not expose an album; the album is only reported when the site publishes it through the Media Session API.
- **YouTube Music idle player.** The YouTube Music player bar shows a suggested song before anything has played. That state is treated as "nothing loaded", not as a paused track.
- **Ads and non-music items** are reported as whatever the site exposes in its Media Session metadata.
- **Not tested against every future player update.** Selectors can change without notice; if a site stops using the Media Session API and changes its DOM, the fallback may need a small update.
- Not available for Firefox or Safari. Not affiliated with Google, Spotify or Tidal.

## Privacy

The extension reads the currently playing track on the three supported music sites and sends it only to `http://127.0.0.1:47391` on your Mac. No analytics, no tracking, no remote servers. See [PRIVACY.md](PRIVACY.md).

## Files

| File | Purpose |
|---|---|
| `manifest.json` | Extension manifest (MV3, permissions, content script matches) |
| `content.js` | Reads the player on the three music sites and messages the worker |
| `background.js` | Service worker; forwards updates to `127.0.0.1:47391`, answers `tp-ping`, stores debug status |
| `README.md` | This file |
| `PRIVACY.md` | Short privacy statement |

## Development

Run `node --test Tests/ExtensionTests/*.test.js` from the repository root. The tests use a simulated clock, isolated scripts and mock player events. They do not require a browser, TunePresence or a network connection.

## License

MIT — see the repository's [LICENSE](../LICENSE).
