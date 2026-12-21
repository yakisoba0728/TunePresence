# Privacy

TunePresence Connector is a local bridge between your browser and the TunePresence macOS app. It has no server component and no third-party services.

## What it reads

- Only on `music.youtube.com`, `open.spotify.com` and `listen.tidal.com`: the currently playing track's title, artist, album, artwork URL, duration, playback position and playback state, plus the page URL and a track identifier.
- Nothing else: no browsing history, no cookies, no page content, no form data, no keystrokes, no other sites.

## Where it goes

- Only to `http://127.0.0.1:47391` on the same Mac — the TunePresence app's loopback listener. The extension makes no other network requests.
- The app uses the metadata to update your local Discord client, just as it does for Apple Music. Its own privacy practices apply (see the main [README](../README.md)).

## What is stored

- The background service worker keeps the result of the last request (`ok`, `error`, HTTP status, source, state, title) in `chrome.storage.session` for troubleshooting. Session storage is memory-only and cleared when the browser quits.
- No analytics, telemetry, tracking or remote code. No data leaves your computer through this extension.

## Permissions

- `host_permissions: http://127.0.0.1:47391/*` — talk to the TunePresence app on the local machine.
- Content script matches for the three music sites — read what is playing there.
- `storage` — the session-only status described above.
