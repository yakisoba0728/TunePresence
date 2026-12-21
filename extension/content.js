'use strict';

/**
 * TunePresence Connector — content script.
 *
 * Runs on YouTube Music, Spotify Web and Tidal Web. It reads what is playing (the Media Session
 * API first, a few site-specific DOM nodes as a fallback, plus the active <video>/<audio> element
 * for position and duration) and hands a small payload to the background service worker, which is
 * the only part that talks to the TunePresence app on http://127.0.0.1:47391.
 *
 * Rules of the road:
 *  - Read-only: never installs Media Session action handlers, never touches playback, never calls
 *    into page scripts.
 *  - Never lets an exception escape into the page.
 *  - Sends immediately when something changes and a heartbeat at least every 2 s while a track is
 *    loaded, so the app's 6 s staleness window never expires mid-track.
 *  - Reports "stopped" once when nothing is loaded, and again on pagehide / beforeunload.
 */
(() => {
  const TICK_MS = 1000;                                  // how often the player is inspected
  const HEARTBEAT_MS = 2000;                             // the app treats playing updates as stale after 6 s
  const HEARTBEAT_AFTER_MS = HEARTBEAT_MS - TICK_MS / 2; // 1.5 s: heartbeats land 1.5–2.0 s apart
  const DEDUPE_MS = 1500;                                // identical payloads are never repeated faster
  const SEEK_JUMP_SECONDS = 1.5;                         // position jump from the expected value that counts as a seek
  const MAX_TEXT = 256;                                  // the app rejects bodies over 16 KB; keep fields compact
  const MAX_URL = 1024;                                  // the app drops URLs longer than this
  const MEDIA_EVENTS = ['play', 'pause', 'ended', 'emptied', 'seeked', 'loadedmetadata', 'durationchange'];

  const source = sourceForHost(location.hostname);

  // ---------------------------------------------------------------------------------------------
  // Small helpers
  // ---------------------------------------------------------------------------------------------

  function sourceForHost(hostname) {
    switch (hostname) {
      case 'music.youtube.com': return 'youtube-music';
      case 'open.spotify.com': return 'spotify';
      case 'listen.tidal.com': return 'tidal';
      default: return 'browser';
    }
  }

  function cleanText(value) {
    return typeof value === 'string' ? value.replace(/\s+/g, ' ').trim() : '';
  }

  /** Returns a normalized https URL, or '' for anything else (the app only accepts https artwork/page URLs). */
  function toHTTPSURL(value) {
    if (typeof value !== 'string') return '';
    const trimmed = value.trim();
    if (!trimmed || trimmed.length > MAX_URL) return '';
    try {
      const url = new URL(trimmed, location.href);
      return url.protocol === 'https:' ? url.href : '';
    } catch {
      return '';
    }
  }

  /** First element matching any of the selectors, or null. Selector errors are swallowed. */
  function pick(selectors, root) {
    const scope = root || document;
    for (const selector of selectors) {
      try {
        const element = scope.querySelector(selector);
        if (element) return element;
      } catch { /* invalid selector: try the next one */ }
    }
    return null;
  }

  /** First https image URL found among elements matching the selectors (the element may be an <img> or contain one). */
  function imageURLFromSelectors(selectors) {
    for (const selector of selectors) {
      let nodes;
      try { nodes = document.querySelectorAll(selector); } catch { continue; }
      for (const node of Array.from(nodes)) {
        const image = node.tagName === 'IMG' ? node : pick(['img'], node);
        const url = imageURL(image);
        if (url) return url;
      }
    }
    return '';
  }

  function imageURL(image) {
    if (!image) return '';
    return toHTTPSURL(image.currentSrc || image.src || image.getAttribute('src') || '');
  }

  // ---------------------------------------------------------------------------------------------
  // Media Session API (primary source)
  // ---------------------------------------------------------------------------------------------

  /** Largest https entry of MediaMetadata.artwork, or ''. */
  function pickArtwork(artwork) {
    if (!artwork || typeof artwork.length !== 'number') return '';
    let best = '';
    let bestArea = -1;
    for (let index = 0; index < artwork.length; index += 1) {
      const image = artwork[index];
      if (!image) continue;
      const src = toHTTPSURL(image.src);
      if (!src) continue;
      let area = 0;
      const sizes = typeof image.sizes === 'string' ? image.sizes.trim().split(/\s+/) : [];
      for (const size of sizes) {
        const match = /^(\d+)x(\d+)$/i.exec(size);
        if (match) area = Math.max(area, Number(match[1]) * Number(match[2]));
      }
      if (area > bestArea) {
        bestArea = area;
        best = src;
      }
    }
    return best;
  }

  function readMediaSessionMetadata() {
    try {
      const metadata = navigator.mediaSession && navigator.mediaSession.metadata;
      if (!metadata) return null;
      const title = cleanText(metadata.title);
      if (!title) return null;
      return {
        title,
        artist: cleanText(metadata.artist),
        album: cleanText(metadata.album),
        artworkURL: pickArtwork(metadata.artwork),
      };
    } catch {
      return null;
    }
  }

  /** "playing" | "paused", or null when playbackState is "none" or unavailable. */
  function readMediaSessionState() {
    try {
      const state = navigator.mediaSession && navigator.mediaSession.playbackState;
      return state === 'playing' || state === 'paused' ? state : null;
    } catch {
      return null;
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Media element (position and duration)
  // ---------------------------------------------------------------------------------------------

  /**
   * Picks the element that is actually driving playback:
   *  1. the first one that is not paused and not ended,
   *  2. otherwise the first one with a real track loaded (readyState > 0, finite non-zero duration),
   *  3. otherwise the first media element that exists (so callers can tell nothing is loaded).
   */
  function findMediaElement() {
    let elements;
    try {
      elements = Array.from(document.querySelectorAll('video, audio'));
    } catch {
      return null;
    }
    if (elements.length === 0) return null;
    for (const element of elements) {
      if (!element.paused && !element.ended) return element;
    }
    for (const element of elements) {
      if (element.readyState > 0 && Number.isFinite(element.duration) && element.duration > 0) return element;
    }
    return elements[0];
  }

  /** True when the element is sitting mid-track: a finite, non-zero duration and playback has moved past 0. */
  function isMidTrack(media) {
    return !!(media
      && media.readyState > 0
      && Number.isFinite(media.duration) && media.duration > 0
      && Number.isFinite(media.currentTime) && media.currentTime > 0);
  }

  function readTiming(media) {
    const timing = { position: null, duration: null, timestamp: null };
    if (!media) return timing;
    try {
      const duration = Number(media.duration);
      const position = Number(media.currentTime);
      if (Number.isFinite(duration) && duration > 0) {
        timing.duration = Math.round(duration * 1000) / 1000;
      }
      if (Number.isFinite(position) && position >= 0) {
        timing.position = Math.round(position * 1000) / 1000;
        timing.timestamp = Date.now(); // when the position was sampled; the app extrapolates from here
      }
    } catch { /* ignore a misbehaving element */ }
    return timing;
  }

  // ---------------------------------------------------------------------------------------------
  // Site-specific DOM fallbacks (used only when the Media Session metadata is missing or incomplete)
  // ---------------------------------------------------------------------------------------------

  /**
   * YouTube Music. The player bar always shows a title (even before anything has played), so its
   * "paused" hint is only trusted when the <video> element actually holds a track.
   */
  function readYouTubeMusic() {
    const bar = pick(['ytmusic-player-bar']);
    if (!bar) return null;

    const titleElement = pick(['.title'], bar);
    const title = cleanText(titleElement ? titleElement.textContent : '');
    if (!title) return null;

    // The byline reads "Artist • Album • Year" (the second segment can also be "Single"/"EP" or a
    // year for releases without an album).
    let artist = '';
    let album = '';
    const bylineElement = pick(['.byline'], bar);
    const parts = cleanText(bylineElement ? bylineElement.textContent : '')
      .split(/\s*[•·]\s*/)
      .filter(Boolean);
    if (parts.length > 0) artist = parts[0];
    if (parts.length > 1 && !/^\d{4}$/.test(parts[1])) album = parts[1];

    const artworkURL = imageURLFromSelectors(['ytmusic-player-bar img.image', 'ytmusic-player-bar img']);

    // The button label names the action it would perform: "Pause" means audio is playing.
    let state = null;
    const button = pick(['#play-pause-button', '[play-pause-button]'], bar);
    if (button) {
      const label = (button.getAttribute('title') || button.getAttribute('aria-label') || '').toLowerCase();
      if (label.includes('pause')) state = 'playing';
      else if (label.includes('play') && isMidTrack(pick(['video, audio']))) state = 'paused';
    }

    return { title, artist, album, artworkURL, state };
  }

  /** Spotify Web: the now-playing bar at the bottom of the player. */
  function readSpotify() {
    const titleElement = pick([
      '[data-testid="now-playing-widget"] [data-testid="context-item-info-title"]',
      '[data-testid="context-item-info-title"]',
    ]);
    const title = cleanText(titleElement ? titleElement.textContent : '');
    if (!title) return null;

    const subtitles = pick([
      '[data-testid="now-playing-widget"] [data-testid="context-item-info-subtitles"]',
      '[data-testid="context-item-info-subtitles"]',
      '[data-testid="context-item-info-artist"]',
    ]);
    let artist = '';
    if (subtitles) {
      const links = subtitles.querySelectorAll('a');
      artist = links.length > 0
        ? Array.from(links).map((link) => cleanText(link.textContent)).filter(Boolean).join(', ')
        : cleanText(subtitles.textContent);
    }

    const artworkURL = imageURLFromSelectors([
      '[data-testid="now-playing-widget"] [data-testid="cover-art-image"]',
      '[data-testid="cover-art-image"]',
      '[data-testid="now-playing-widget"] img',
    ]);

    // The play/pause button's label names the action it would perform: "Pause" means audio is playing.
    let state = null;
    const button = pick(['[data-testid="control-button-playpause"]']);
    if (button) {
      const label = (button.getAttribute('aria-label') || button.getAttribute('title') || '').toLowerCase();
      if (label.includes('pause')) state = 'playing';
      else if (label.includes('play')) state = 'paused';
    }

    return { title, artist, album: '', artworkURL, state };
  }

  /**
   * Tidal Web publishes everything through the Media Session API. This fallback is deliberately
   * small: it only fills in when the Media Session metadata is missing.
   */
  function readTidal() {
    const titleElement = pick(['[data-testid="footer-track-title"]']);
    const title = cleanText(titleElement ? titleElement.textContent : '');
    if (!title) return null;

    const artistElement = pick(['[data-testid="footer-artist-name"]']);
    const artist = cleanText(artistElement ? artistElement.textContent : '');

    const artworkURL = imageURLFromSelectors([
      '[data-testid="footer-cover-image"] img',
      '[data-testid="current-media-artwork"] img',
    ]);

    return { title, artist, album: '', artworkURL, state: null };
  }

  function readSiteFallback() {
    try {
      if (source === 'youtube-music') return readYouTubeMusic();
      if (source === 'spotify') return readSpotify();
      if (source === 'tidal') return readTidal();
    } catch { /* the SPA is mid-render; treat as "no fallback" this tick */ }
    return null;
  }

  // ---------------------------------------------------------------------------------------------
  // Payload assembly
  // ---------------------------------------------------------------------------------------------

  /** Media Session fields win; anything missing there is filled in from the site's DOM. */
  function mergeMetadata(primary, fallback) {
    const a = primary || {};
    const b = fallback || {};
    const title = cleanText(a.title) || cleanText(b.title);
    if (!title) return null;
    return {
      title: title.slice(0, MAX_TEXT),
      artist: (cleanText(a.artist) || cleanText(b.artist)).slice(0, MAX_TEXT),
      album: (cleanText(a.album) || cleanText(b.album)).slice(0, MAX_TEXT),
      artworkURL: toHTTPSURL(a.artworkURL) || toHTTPSURL(b.artworkURL),
    };
  }

  /**
   * Decides between "playing", "paused" and "nothing loaded" (null).
   *  - An actively playing element is the strongest signal; it also covers the short moment after
   *    "play" before the site updates mediaSession.playbackState.
   *  - Media Session playbackState is the primary source for playing/paused.
   *  - When playbackState is "none": if the site has already used playbackState on this page, the
   *    site is saying nothing is loaded, and that is respected. Otherwise (playbackState never
   *    reported) the player only counts as paused if the media element still holds a track
   *    mid-play — an idle page with a title in its player bar is not a paused song — or if the
   *    site's own play/pause button says so (Spotify).
   */
  function resolveState(sessionState, media, domState, siteUsesPlaybackState) {
    if (media && !media.paused && !media.ended) return 'playing';
    if (sessionState) return sessionState;
    if (siteUsesPlaybackState) return null;
    if (isMidTrack(media)) return 'paused';
    if (domState) return domState;
    return null;
  }

  /** The page URL reported to the app. Spotify/Tidal drop query and hash so the URL stays stable per page. */
  function pageURL() {
    try {
      const current = new URL(location.href);
      if (source === 'spotify' || source === 'tidal') {
        return toHTTPSURL(current.origin + current.pathname);
      }
      // YouTube Music keeps the video id in the query string, so the full URL is the track URL.
      if (current.href.length <= MAX_URL) return toHTTPSURL(current.href);
      const compact = new URL(current.origin + current.pathname);
      const videoID = current.searchParams.get('v');
      if (videoID) compact.searchParams.set('v', videoID);
      return toHTTPSURL(compact.href);
    } catch {
      return '';
    }
  }

  /** A stable per-track identifier (used by the app to detect track changes and cache artwork). */
  function makeTrackID(metadata) {
    if (source === 'youtube-music') {
      let videoID = '';
      try { videoID = new URLSearchParams(location.search).get('v') || ''; } catch { videoID = ''; }
      if (videoID) return 'youtube-music:' + videoID;
    }
    // Always derive the id from the playing track's metadata. A /track/<id> pathname is not a
    // reliable identity either: autoplay or radio can move playback on without changing the URL,
    // which would leave artwork and links pointing at the previous song.
    return source + ':' + [metadata.title, metadata.artist, metadata.album].join('|').toLowerCase();
  }

  // True once the site has reported playbackState "playing" or "paused" on this page, i.e. it uses
  // the Media Session playback state for real (all three supported sites do).
  let sessionStateSeen = false;

  /** Current now-playing payload, or null when nothing is loaded. */
  function collect() {
    const media = findMediaElement();
    const sessionMetadata = readMediaSessionMetadata();
    const sessionState = readMediaSessionState();
    if (sessionState) sessionStateSeen = true;
    const dom = readSiteFallback();

    const metadata = mergeMetadata(sessionMetadata, dom);
    if (!metadata) return null;

    const state = resolveState(sessionState, media, dom ? dom.state : null, sessionStateSeen);
    if (!state) return null;

    const timing = readTiming(media);
    const url = pageURL();
    const trackID = makeTrackID(metadata);

    const payload = {
      source,
      title: metadata.title,
      state,
    };
    if (metadata.artist) payload.artist = metadata.artist;
    if (metadata.album) payload.album = metadata.album;
    if (timing.duration !== null) payload.duration = timing.duration;
    if (timing.position !== null) {
      payload.position = timing.position;
      payload.timestamp = timing.timestamp;
    }
    if (metadata.artworkURL) payload.artworkURL = metadata.artworkURL;
    if (url) payload.url = url;
    if (trackID) payload.trackID = trackID;
    return payload;
  }

  /** Everything that makes a payload a different update; position/timestamp are deliberately excluded. */
  function signatureOf(payload) {
    return JSON.stringify([
      payload.source,
      payload.state,
      payload.title,
      payload.artist || '',
      payload.album || '',
      payload.artworkURL || '',
      payload.url || '',
      payload.trackID || '',
      payload.duration !== undefined ? Math.round(payload.duration) : null,
    ]);
  }

  // ---------------------------------------------------------------------------------------------
  // Talking to the background service worker
  // ---------------------------------------------------------------------------------------------

  function isContextAlive() {
    try {
      return typeof chrome !== 'undefined' && !!(chrome.runtime && chrome.runtime.id);
    } catch {
      return false;
    }
  }

  function sendMessage(message) {
    try {
      if (!isContextAlive()) return;
      chrome.runtime.sendMessage(message, () => {
        // Reading lastError silences "Unchecked runtime.lastError" when the service worker is
        // restarting or the extension was reloaded while this tab stayed open.
        void chrome.runtime.lastError;
      });
    } catch { /* extension context went away mid-call; the next tick shuts down */ }
  }

  // ---------------------------------------------------------------------------------------------
  // Change detection, heartbeats and lifecycle
  // ---------------------------------------------------------------------------------------------

  let timerId = null;
  let started = false;
  let observedMedia = null;
  let lastSignature = '';        // signature of the last now-playing payload sent ('' = none)
  let lastSentAt = 0;            // performance.now() of the last now-playing send
  let lastSentPosition = null;   // media position (s) included in the last send
  let stopReported = false;      // true once "stopped" has been reported for the current idle period
  let unloadStopped = false;     // guards against pagehide + beforeunload both firing

  function didSeek(payload, sinceLastMs) {
    if (lastSentPosition === null || typeof payload.position !== 'number') return false;
    const expected = lastSentPosition + (payload.state === 'playing' ? sinceLastMs / 1000 : 0);
    return Math.abs(payload.position - expected) > SEEK_JUMP_SECONDS;
  }

  function tick() {
    if (!isContextAlive()) {
      shutdown();
      return;
    }
    syncMediaListeners();

    let payload = null;
    try { payload = collect(); } catch { payload = null; }

    if (!payload) {
      // Nothing is loaded. Clear a previously reported track; a tab that has been idle since it
      // loaded reports "stopped" exactly once.
      const hadTrack = lastSignature !== '';
      if (hadTrack || !stopReported) {
        lastSignature = '';
        lastSentAt = 0;
        lastSentPosition = null;
        stopReported = true;
        sendMessage({ type: 'tp-stopped', source, hadTrack });
      }
      return;
    }

    const now = performance.now();
    const signature = signatureOf(payload);
    const changed = signature !== lastSignature;
    const sinceLast = now - lastSentAt;

    if (!changed) {
      // Identical payload: re-send it as a heartbeat once it is due, never sooner than DEDUPE_MS.
      // A position jump (the user seeked) is also sent right away so the progress bar catches up.
      const heartbeatDue = sinceLast >= HEARTBEAT_AFTER_MS && sinceLast >= DEDUPE_MS;
      const seeked = sinceLast >= DEDUPE_MS && didSeek(payload, sinceLast);
      if (!heartbeatDue && !seeked) return;
    }

    lastSignature = signature;
    lastSentAt = now;
    lastSentPosition = typeof payload.position === 'number' ? payload.position : null;
    stopReported = false;
    sendMessage({ type: 'tp-now-playing', payload });
  }

  function onMediaEvent() {
    try { tick(); } catch { /* never let a listener error escape into the page */ }
  }

  /** Keeps play/pause/ended/seek listeners attached to whichever media element is currently active. */
  function syncMediaListeners() {
    let media = null;
    try { media = findMediaElement(); } catch { media = null; }
    if (media === observedMedia) return;

    if (observedMedia) {
      for (const type of MEDIA_EVENTS) {
        try { observedMedia.removeEventListener(type, onMediaEvent, true); } catch { /* ignore */ }
      }
    }
    observedMedia = media;
    if (observedMedia) {
      for (const type of MEDIA_EVENTS) {
        try { observedMedia.addEventListener(type, onMediaEvent, true); } catch { /* ignore */ }
      }
    }
  }

  /** Best effort while the page is going away: tell the worker this tab's track is gone. */
  function onUnload() {
    try {
      if (unloadStopped) return;
      unloadStopped = true;
      const hadTrack = lastSignature !== '';
      lastSignature = '';
      lastSentAt = 0;
      lastSentPosition = null;
      sendMessage({ type: 'tp-stopped', source, hadTrack });
    } catch { /* ignore */ }
  }

  /** The page came back from the back/forward cache: allow unload reporting again and refresh. */
  function onPageShow() {
    unloadStopped = false;
    try { tick(); } catch { /* ignore */ }
  }

  function shutdown() {
    if (timerId !== null) {
      clearInterval(timerId);
      timerId = null;
    }
    if (observedMedia) {
      for (const type of MEDIA_EVENTS) {
        try { observedMedia.removeEventListener(type, onMediaEvent, true); } catch { /* ignore */ }
      }
      observedMedia = null;
    }
    try {
      window.removeEventListener('pagehide', onUnload, true);
      window.removeEventListener('beforeunload', onUnload, true);
      window.removeEventListener('pageshow', onPageShow, true);
    } catch { /* ignore */ }
  }

  function start() {
    if (started) return;
    started = true;
    window.addEventListener('pagehide', onUnload, true);
    window.addEventListener('beforeunload', onUnload, true);
    window.addEventListener('pageshow', onPageShow, true);
    try { tick(); } catch { /* ignore */ }
    timerId = setInterval(() => {
      try { tick(); } catch { /* never throw into the page */ }
    }, TICK_MS);
  }

  start();
})();
