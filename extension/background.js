'use strict';

/**
 * TunePresence Connector — background service worker.
 *
 * Receives now-playing updates from content.js (via chrome.runtime.sendMessage) and POSTs them to
 * the TunePresence app's loopback listener:
 *
 *   POST http://127.0.0.1:47391/v1/now-playing
 *   Content-Type: application/json
 *   X-TunePresence: 1
 *
 * The request is made here rather than in the content script so page CORS never applies and the
 * custom header can be set. Nothing is ever sent anywhere else.
 *
 * Message protocol (content script → worker):
 *   { type: 'tp-now-playing', payload }   a track is playing or paused
 *   { type: 'tp-stopped', source, hadTrack }  this tab's track is gone (or it was idle/closed)
 *   { type: 'tp-ping' }                    asks the worker to GET /v1/ping; responds { ok, status, ... }
 *
 * The worker keeps everything it needs in memory and can be terminated at any time: every message
 * carries its own data, and the content script's heartbeats wake the worker again. The only state
 * kept across restarts is a small debug status in chrome.storage.session.
 */

const ENDPOINT = 'http://127.0.0.1:47391/v1/now-playing';
const PING_ENDPOINT = 'http://127.0.0.1:47391/v1/ping';
const REQUEST_TIMEOUT_MS = 2000;

// A tab that owns the presence and has then been silent for longer than this is considered gone
// (closed, crashed, or frozen). Leave headroom for the 2 s playing and 8 s paused heartbeats.
// A playing tab can take over from a paused tab immediately, regardless of these timeouts.
const PLAYING_OWNER_STALE_MS = 5000;
const PAUSED_OWNER_STALE_MS = 15000;

const STATUS_KEY = 'tpStatus';
const MAX_URL_LENGTH = 1024;

// ---------------------------------------------------------------------------------------------
// Ownership between tabs
// ---------------------------------------------------------------------------------------------

/**
 * Which tab currently owns the presence. Lives in memory only: while a track is loaded the
 * content script's heartbeats keep this worker alive, and after a cold start the next heartbeat
 * simply claims ownership again. `hadTrack` on tp-stopped covers the one case where a tab has to
 * clear a track the freshly started worker does not remember.
 *
 * @type {{ tabId: number | null, state: 'playing' | 'paused' | null, at: number }}
 */
let owner = { tabId: null, state: null, at: 0 };

// ---------------------------------------------------------------------------------------------
// Serial, latest-wins sender
// ---------------------------------------------------------------------------------------------

let inFlight = false;
let queuedPayload = null;

/** Queues a payload; if a POST is already in flight, intermediate payloads are dropped for the newest. */
function submit(payload) {
  queuedPayload = payload;
  if (!inFlight) drainQueue();
}

async function drainQueue() {
  inFlight = true;
  try {
    while (queuedPayload) {
      const payload = queuedPayload;
      queuedPayload = null;
      await postPayload(payload); // never throws
    }
  } catch {
    // Should not happen; make sure the queue keeps moving on the next message.
  } finally {
    inFlight = false;
  }
}

async function postPayload(payload) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(ENDPOINT, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-TunePresence': '1',
      },
      body: JSON.stringify(payload),
      cache: 'no-store',
      credentials: 'omit',
      signal: controller.signal,
    });
    if (response.ok) {
      await recordStatus({ ok: true, error: null, httpStatus: response.status, payload });
    } else {
      await recordStatus({ ok: false, error: 'HTTP ' + response.status, httpStatus: response.status, payload });
    }
  } catch (error) {
    // The app may simply not be running; that is expected and handled silently (see recordStatus).
    await recordStatus({ ok: false, error: describeError(error), httpStatus: null, payload });
  } finally {
    clearTimeout(timeout);
  }
}

// ---------------------------------------------------------------------------------------------
// Debug status (chrome.storage.session)
// ---------------------------------------------------------------------------------------------

let lastPersistedKey = '';
let lastPersistedAt = 0;
let lastLoggedOk = null;

function sessionArea() {
  try {
    return typeof chrome !== 'undefined' && chrome.storage && chrome.storage.session ? chrome.storage.session : null;
  } catch {
    return null;
  }
}

/**
 * Remembers the outcome of the last POST in chrome.storage.session (memory-only, cleared when the
 * browser quits) so the README's troubleshooting steps can inspect it from the worker console:
 *   await chrome.storage.session.get('tpStatus')
 */
async function recordStatus(result) {
  const payload = result.payload || {};
  const status = {
    ok: result.ok,
    error: result.error,
    httpStatus: result.httpStatus,
    at: Date.now(),
    source: payload.source || null,
    state: payload.state || null,
    title: payload.title || '',
  };

  // Log only when the connection state flips, so an app that is not running does not flood the
  // console with one failed request every couple of seconds.
  if (lastLoggedOk !== status.ok) {
    lastLoggedOk = status.ok;
    if (status.ok) {
      console.info('[TunePresence] connected to the app on 127.0.0.1:47391');
    } else if (status.httpStatus !== null) {
      console.info('[TunePresence] the app rejected an update (' + status.error + ')');
    } else {
      console.info('[TunePresence] app not reachable on 127.0.0.1:47391 (' + status.error + '); will keep retrying quietly');
    }
  }

  const area = sessionArea();
  if (!area) return;
  const key = [status.ok, status.error, status.httpStatus, status.source, status.state, status.title].join('|');
  const now = Date.now();
  if (key === lastPersistedKey && now - lastPersistedAt < 5000) return;
  lastPersistedKey = key;
  lastPersistedAt = now;
  try {
    await area.set({ [STATUS_KEY]: status });
  } catch { /* storage is optional; never let a status write affect forwarding */ }
}

// ---------------------------------------------------------------------------------------------
// Message handling
// ---------------------------------------------------------------------------------------------

function describeError(error) {
  if (!error) return 'unknown error';
  if (error.name === 'AbortError') return 'timeout';
  const message = error.message ? String(error.message) : String(error);
  return 'unreachable (' + message.slice(0, 120) + ')';
}

function isHTTPSURL(value) {
  if (typeof value !== 'string') return false;
  const trimmed = value.trim();
  if (!trimmed || trimmed.length > MAX_URL_LENGTH) return false;
  try {
    return new URL(trimmed).protocol === 'https:';
  } catch {
    return false;
  }
}

/** Validates and normalizes a now-playing payload coming from a content script. */
function sanitizeNowPlaying(raw) {
  if (!raw || typeof raw !== 'object') return null;
  if (raw.state === 'stopped') return null; // "stopped" travels as tp-stopped, never as a track

  const title = typeof raw.title === 'string' ? raw.title.trim().slice(0, 512) : '';
  if (!title) return null; // the app needs a non-empty title to show anything

  const payload = {
    source: typeof raw.source === 'string' && raw.source ? raw.source.slice(0, 64) : 'browser',
    title,
    state: raw.state === 'paused' ? 'paused' : 'playing',
  };
  if (typeof raw.artist === 'string' && raw.artist.trim()) payload.artist = raw.artist.trim().slice(0, 512);
  if (typeof raw.album === 'string' && raw.album.trim()) payload.album = raw.album.trim().slice(0, 512);
  if (typeof raw.duration === 'number' && Number.isFinite(raw.duration) && raw.duration > 0) payload.duration = raw.duration;
  if (typeof raw.position === 'number' && Number.isFinite(raw.position) && raw.position >= 0) payload.position = raw.position;
  if (isHTTPSURL(raw.artworkURL)) payload.artworkURL = raw.artworkURL.trim();
  if (isHTTPSURL(raw.url)) payload.url = raw.url.trim();
  if (typeof raw.trackID === 'string' && raw.trackID) payload.trackID = raw.trackID.slice(0, 256);
  if (typeof raw.timestamp === 'number' && Number.isFinite(raw.timestamp) && raw.timestamp > 0) payload.timestamp = raw.timestamp;
  return payload;
}

function stoppedPayload(source) {
  // The app clears its state for state "stopped" (or an empty title); title is still required by
  // its JSON decoder, so it is sent as "".
  return { source, title: '', state: 'stopped' };
}

function handleNowPlaying(rawPayload, sender) {
  const payload = sanitizeNowPlaying(rawPayload);
  if (!payload) return;

  const tabId = sender && sender.tab && typeof sender.tab.id === 'number' ? sender.tab.id : null;
  if (tabId === null) {
    // Not from a content script (for example a manual test from the worker console): pass through.
    submit(payload);
    return;
  }

  const now = Date.now();
  if (owner.tabId !== null && owner.tabId !== tabId) {
    const staleAfter = owner.state === 'playing' ? PLAYING_OWNER_STALE_MS : PAUSED_OWNER_STALE_MS;
    const ownerIsStale = now - owner.at > staleAfter;
    const takingOverFromPaused = payload.state === 'playing' && owner.state !== 'playing';
    // Another tab owns the presence: ignore this one until the owner pauses, goes silent, or closes.
    if (!ownerIsStale && !takingOverFromPaused) return;
  }

  owner = { tabId, state: payload.state, at: now };
  submit(payload);
}

function handleStopped(message, sender) {
  const source = typeof message.source === 'string' && message.source ? message.source.slice(0, 64) : 'browser';
  const tabId = sender && sender.tab && typeof sender.tab.id === 'number' ? sender.tab.id : null;

  if (tabId === null) {
    submit(stoppedPayload(source));
    return;
  }

  const isOwner = owner.tabId === tabId;
  // A tab that reported a track but is unknown to this worker instance was the owner before a
  // service-worker restart; it is allowed to clear its own track.
  const ownedBeforeRestart = owner.tabId === null && message.hadTrack === true;
  // Idle tabs report "stopped" once when they load. Those must never clear a
  // track that another tab is playing, so they are dropped here.
  if (!isOwner && !ownedBeforeRestart) return;

  owner = { tabId: null, state: null, at: 0 };
  submit(stoppedPayload(source));
}

async function ping() {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(PING_ENDPOINT, {
      method: 'GET',
      headers: { 'X-TunePresence': '1' },
      cache: 'no-store',
      credentials: 'omit',
      signal: controller.signal,
    });
    const body = (await response.text()).trim();
    return { ok: response.ok && body === 'ok', status: response.status, body: body.slice(0, 64) };
  } catch (error) {
    return { ok: false, status: 0, error: describeError(error) };
  } finally {
    clearTimeout(timeout);
  }
}

// Defence in depth: only accept messages from this extension's own contexts (the service worker
// itself) or its content scripts running on the three supported music origins.
const TRUSTED_SENDER_PREFIXES = [
  'https://music.youtube.com/',
  'https://open.spotify.com/',
  'https://listen.tidal.com/',
];

function isTrustedSender(sender) {
  if (!sender || sender.id !== chrome.runtime.id) return false;
  const url = typeof sender.url === 'string' ? sender.url : '';
  if (url.startsWith('chrome-extension://' + chrome.runtime.id + '/')) return true;
  return TRUSTED_SENDER_PREFIXES.some((prefix) => url.startsWith(prefix));
}

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message.type !== 'string') return false;
  if (!isTrustedSender(sender)) return false;

  switch (message.type) {
    case 'tp-now-playing':
      try { handleNowPlaying(message.payload, sender); } catch { /* ignore malformed message */ }
      return false;
    case 'tp-stopped':
      try { handleStopped(message, sender); } catch { /* ignore malformed message */ }
      return false;
    case 'tp-ping':
      ping().then(sendResponse, (error) => sendResponse({ ok: false, status: 0, error: describeError(error) }));
      return true; // keep the message channel open for the async response
    default:
      return false;
  }
});
