# Security Policy

## Supported versions

Security fixes are released for the latest version on `main` and the most recent tagged release.

## Reporting a vulnerability

Please **do not open a public issue** for security problems. Instead, use GitHub's private vulnerability reporting:

1. Go to the [Security tab](https://github.com/yakisoba0728/TunePresence/security) of this repository.
2. Click **Report a vulnerability** and describe the problem, how to reproduce it, and its impact.

You can expect an initial response within a few days. Once a fix is released, the report is disclosed in the advisory and credited unless you prefer otherwise.

## Scope

TunePresence runs as a local menu bar app with a few deliberate network and IPC touch points. Reports about any of these are in scope:

- The browser-extension endpoint (`ExtensionBridge`): loopback HTTP listener on `127.0.0.1:47391`. It is meant to accept only well-formed, small JSON requests from the extension. Request smuggling, DNS-rebinding bypasses, resource exhaustion, crashes or memory growth caused by crafted requests are all interesting.
- URL handling: artwork and page URLs coming from the extension, Spotify, MediaRemote or the iTunes catalog. Fetching loopback/private addresses, following unsafe redirects or uploading unexpected data would be a bug.
- AppleScript construction in the Apple Music and Spotify bridges (script injection through metadata or settings).
- Discord IPC handling (socket discovery, peer verification, payload parsing).
- The browser extension: sender validation, permissions, data it sends, anything that could leak browsing data beyond the currently playing track on the supported sites.
- Release artifacts and CI workflows (signing, secrets, workflow permissions).

The following are known and documented, not vulnerabilities:

- Builds are ad-hoc signed and not notarized yet; Gatekeeper behaviour is described in the README.
- The ImgBB API key is stored in app preferences (`UserDefaults`), not the Keychain. It is redacted from copied diagnostics.
- The extension endpoint is always on while the app runs; there is no toggle yet.
- Metadata (title, artist, album, duration) is sent to the public iTunes Search API to look up artwork and links, and cover images may be uploaded to litterbox or ImgBB when no catalog match exists and the user keeps that option enabled.

## Hardening already in place

The `docs/audits/security.md` report lists the threat model and the remediation status of every finding. In short: numeric input is clamped, requests are capped in size, count and lifetime, the `Host` header is validated, artwork URLs must be public HTTPS (including redirects), Discord sockets are checked with `getpeereid()`, logs keep track metadata private, and CI actions are pinned by commit SHA with least-privilege permissions.
