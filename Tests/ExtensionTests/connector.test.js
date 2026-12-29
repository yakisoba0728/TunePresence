'use strict';

// Run the actual extension scripts in isolated contexts with a deterministic browser clock.
// No extension installation, network access, live account or third-party dependency is needed.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const vm = require('node:vm');

test('connector icons match the declared sizes', () => {
  const folder = join(__dirname, '../../extension');
  const manifest = JSON.parse(readFileSync(join(folder, 'manifest.json'), 'utf8'));
  for (const size of [16, 32, 48, 128]) {
    const png = readFileSync(join(folder, manifest.icons[size]));
    assert.equal(png.toString('ascii', 1, 4), 'PNG');
    assert.equal(png.readUInt32BE(16), size);
    assert.equal(png.readUInt32BE(20), size);
  }
});

function loadScript(name, globals) {
  const source = readFileSync(join(__dirname, '../../extension', name), 'utf8');
  vm.runInNewContext(source, { URL, URLSearchParams, ...globals }, { filename: name });
}

function clock() {
  let now = 0;
  let id = 0;
  const timers = new Map();
  return {
    Date: { now: () => 1_700_000_000_000 + now },
    performance: { now: () => now },
    setTimeout(fn, delay) {
      timers.set(++id, { fn, at: now + delay });
      return id;
    },
    clearTimeout(key) { timers.delete(key); },
    advance(ms) {
      const limit = now + ms;
      for (let count = 0; count < 1000; count += 1) {
        const next = [...timers.entries()].sort((a, b) => a[1].at - b[1].at)[0];
        if (!next || next[1].at > limit) {
          now = limit;
          return;
        }
        now = next[1].at;
        timers.delete(next[0]);
        next[1].fn();
      }
      throw new Error('Unexpected timer loop');
    },
    pending() { return timers.size; },
  };
}

function events() {
  const listeners = new Map();
  return {
    addEventListener(name, callback) { listeners.set(name, callback); },
    removeEventListener(name, callback) {
      if (listeners.get(name) === callback) listeners.delete(name);
    },
    dispatch(name) { listeners.get(name)?.({ type: name }); },
    count() { return listeners.size; },
  };
}

const track = {
  title: 'A test song',
  artist: 'Artist',
  album: 'Album',
  artwork: [{ src: 'https://example.org/art.jpg', sizes: '512x512' }],
};

function content({ state = 'playing', hidden = false, host = 'music.youtube.com' } = {}) {
  const time = clock();
  const messages = [];
  const session = { metadata: state === 'none' ? null : { ...track }, playbackState: state };
  const stats = { scans: 0, domReads: 0 };
  const media = [];
  const document = {
    ...events(),
    hidden,
    querySelectorAll(selector) {
      if (selector === 'video, audio') { stats.scans += 1; return media; }
      stats.domReads += 1;
      return [];
    },
    querySelector() { stats.domReads += 1; return null; },
  };
  const window = events();
  const runtime = {
    id: 'test',
    sendMessage(message, callback) {
      messages.push({ ...message, at: time.performance.now() });
      callback();
    },
  };
  loadScript('content.js', {
    ...time, document, window, location: new URL('https://' + host + '/watch?v=1234'),
    navigator: { mediaSession: session }, chrome: { runtime },
  });
  return { time, messages, session, stats, media, document, window, runtime };
}

test('a hidden idle tab performs six follow-up scans per 72 s and reports stopped only once', () => {
  const { time, stats, messages } = content({ state: 'none', hidden: true });
  time.advance(72_000);
  assert.equal(stats.scans, 7);
  assert.equal(messages.length, 1);
  assert.equal(messages[0].type, 'tp-stopped');
  assert.equal(messages[0].hadTrack, false);
  assert.equal(time.pending(), 1);
});

test('complete Media Session data skips all player-bar queries while sending 2 s heartbeats', () => {
  for (const host of ['music.youtube.com', 'open.spotify.com', 'listen.tidal.com']) {
    const { time, stats, messages } = content({ host });
    time.advance(60_000);
    assert.equal(stats.scans, 31);
    assert.equal(stats.domReads, 0);
    assert.equal(messages.length, 31);
    assert.equal(messages.at(-1).at, 60_000);
    assert.equal(messages[0].payload.title, track.title);
    assert.equal(messages[0].payload.artworkURL, track.artwork[0].src);
    assert.equal(time.pending(), 1);
  }
});

test('incomplete YouTube Music metadata keeps DOM fallbacks and Media Session precedence', () => {
  const { session, time, document, messages } = content();
  session.metadata = { title: 'Session title', artist: '', album: '' };
  const bar = {
    querySelector(selector) {
      if (selector === '.title') return { textContent: 'Stale title' };
      if (selector === '.byline') return { textContent: 'Performer • Album name • 2025' };
      return null;
    },
  };
  document.querySelector = selector => selector === 'ytmusic-player-bar' ? bar : null;
  document.dispatch('loadedmetadata');
  time.advance(0);
  const { payload } = messages.at(-1);
  assert.equal(payload.title, 'Session title');
  assert.equal(payload.artist, 'Performer');
  assert.equal(payload.album, 'Album name');
});

test('a suggested YouTube Music title on an idle page does not act like a paused song', () => {
  const { time, document, messages } = content({ state: 'none' });
  const bar = {
    querySelector(selector) {
      if (selector === '.title') return { textContent: 'Suggested song' };
      if (selector === '#play-pause-button') return { getAttribute: () => 'Play' };
      return null;
    },
  };
  document.querySelector = selector => selector === 'ytmusic-player-bar' ? bar : null;
  document.dispatch('loadedmetadata');
  time.advance(5000);
  assert.equal(messages.length, 1);
  assert.equal(messages[0].type, 'tp-stopped');
});

test('paused tabs send a heartbeat every 8 s and resume from a media event without waiting', () => {
  const { time, messages, session, document, stats } = content({ state: 'paused' });
  time.advance(60_000);
  assert.equal(stats.scans, 16);
  assert.equal(messages.length, 8);
  assert.equal(messages.at(-1).at, 56_000);
  session.playbackState = 'playing';
  document.dispatch('play');
  document.dispatch('loadedmetadata');
  time.advance(0);
  assert.equal(messages.length, 9);
  assert.equal(messages.at(-1).payload.state, 'playing');
  assert.equal(messages.at(-1).at, 60_000);
  assert.equal(stats.scans, 17);
  assert.equal(time.pending(), 1);
});

test('a new media element wakes a sleeping tab immediately and a seek updates its timing', () => {
  const { time, messages, session, document, media } = content({ state: 'none', hidden: true });
  time.advance(100);
  session.metadata = { ...track };
  media.push({ readyState: 4, paused: false, ended: false, currentTime: 1, duration: 180 });
  document.dispatch('play');
  time.advance(0);
  assert.equal(messages.at(-1).payload.state, 'playing');
  assert.equal(messages.at(-1).payload.position, 1);
  time.advance(100);
  media[0].currentTime = 30;
  document.dispatch('seeked');
  time.advance(0);
  assert.equal(messages.at(-1).payload.position, 30);
  time.advance(200);
  media[0].currentTime = 30.2;
  document.dispatch('durationchange');
  time.advance(0);
  assert.equal(messages.length, 3);
  time.advance(1800);
  assert.equal(messages.at(-1).at, 2200, 'non-semantic events cannot delay a heartbeat');
});

test('late metadata after a play event is picked up before hidden-tab backoff', () => {
  const { time, session, document, messages } = content({ state: 'none', hidden: true });
  document.dispatch('play');
  time.advance(100);
  session.playbackState = 'playing';
  session.metadata = { ...track };
  time.advance(400);
  assert.equal(messages.at(-1).payload.state, 'playing');
  assert.equal(messages.at(-1).at, 500);
});

test('paused metadata-only players can change tracks or stop without any DOM event', () => {
  const { time, messages, session } = content({ state: 'paused', host: 'open.spotify.com' });
  session.metadata.title = 'Next song';
  time.advance(4000);
  assert.equal(messages.at(-1).payload.title, 'Next song');
  assert.notEqual(messages[0].payload.trackID, messages.at(-1).payload.trackID);
  session.playbackState = 'none';
  time.advance(4000);
  assert.equal(messages.at(-1).type, 'tp-stopped');
  assert.equal(messages.at(-1).hadTrack, true);
  time.advance(32_000);
  assert.equal(messages.length, 3);
});

test('pagehide suspends timers and reports stopped once, pageshow restores immediately', () => {
  const { time, window, document, messages } = content();
  document.dispatch('pause');
  window.dispatch('pagehide');
  window.dispatch('pagehide');
  assert.equal(time.pending(), 0);
  assert.equal(messages.length, 2);
  assert.equal(messages.at(-1).type, 'tp-stopped');
  document.dispatch('play');
  time.advance(60_000);
  assert.equal(messages.length, 2);
  window.dispatch('pageshow');
  assert.equal(messages.length, 3);
  assert.equal(messages.at(-1).payload.state, 'playing');
  assert.equal(time.pending(), 1);
});

test('extension invalidation removes timers and listeners from the old context', () => {
  const { time, runtime, document, window } = content();
  runtime.id = undefined;
  time.advance(2000);
  assert.equal(time.pending(), 0);
  assert.equal(document.count(), 0);
  assert.equal(window.count(), 0);
});

function worker() {
  const time = clock();
  const posts = [];
  let receive;
  loadScript('background.js', {
    ...time,
    AbortController,
    chrome: { runtime: { id: 'test', onMessage: { addListener: fn => { receive = fn; } } } },
    console: { info() {} },
    async fetch(url, options) {
      assert.equal(url, 'http://127.0.0.1:47391/v1/now-playing');
      assert.equal(options.headers['X-TunePresence'], '1');
      posts.push(JSON.parse(options.body));
      return { ok: true, status: 204 };
    },
  });
  return {
    time, posts,
    async report(tabId, state) {
      const sender = { id: 'test', tab: { id: tabId }, url: 'https://open.spotify.com/track/song' };
      const message = state === 'stopped'
        ? { type: 'tp-stopped', source: 'spotify', hadTrack: true }
        : { type: 'tp-now-playing', payload: { source: 'spotify', title: 'Tab ' + tabId, state } };
      receive(message, sender, () => {});
      await new Promise(resolve => setImmediate(resolve));
    },
  };
}

test('a paused owner survives the longer heartbeat, but a newly playing tab takes over', async () => {
  const { report, posts, time } = worker();
  await report(1, 'paused');
  time.advance(7500);
  await report(2, 'paused');
  assert.equal(posts.length, 1);
  await report(2, 'playing');
  assert.equal(posts.at(-1).title, 'Tab 2');
  await report(1, 'stopped');
  assert.equal(posts.length, 2);
  await report(2, 'stopped');
  assert.equal(posts.at(-1).state, 'stopped');
  assert.equal(time.pending(), 0);
});

test('a silent playing owner still expires before the app staleness timeout', async () => {
  const { report, posts, time } = worker();
  await report(1, 'playing');
  time.advance(4900);
  await report(2, 'playing');
  assert.equal(posts.length, 1);
  time.advance(200);
  await report(2, 'playing');
  assert.equal(posts.at(-1).title, 'Tab 2');
});

test('a playing event burst gets one settling read for the next song on all three sites', () => {
  for (const host of ['music.youtube.com', 'open.spotify.com', 'listen.tidal.com']) {
    const { time, stats, messages, document, session } = content({ host });
    document.dispatch('loadedmetadata');
    document.dispatch('durationchange');
    document.dispatch('play');
    time.advance(100);
    assert.equal(stats.scans, 2);
    assert.equal(messages.length, 1);
    session.metadata = { ...track, title: 'Next song', artwork: [{ src: 'https://example.org/next.jpg' }] };
    time.advance(400);
    const next = messages.at(-1).payload;
    assert.equal(next.title, 'Next song');
    assert.equal(next.artworkURL, 'https://example.org/next.jpg');
    assert.notEqual(next.trackID, messages[0].payload.trackID, 'autoplay can leave the URL unchanged');
    assert.equal(messages.at(-1).at, 500);
    time.advance(6000);
    assert.equal(stats.scans, 6, 'normal polling resumes after a single extra scan');
    assert.equal(stats.domReads, 0);
    assert.deepEqual(messages.map(message => message.at), [0, 500, 2500, 4500, 6500]);
    assert.equal(time.pending(), 1);
  }
});

test('a heartbeat due during the settling window stays punctual and preserves the late read', () => {
  const { time, session, document, messages } = content();
  time.advance(1999);
  document.dispatch('loadedmetadata');
  time.advance(1);
  assert.equal(messages.at(-1).at, 2000);
  time.advance(200);
  session.metadata.title = 'Late title';
  time.advance(299);
  assert.equal(messages.at(-1).payload.title, 'Late title');
  assert.equal(messages.at(-1).at, 2499);
  assert.equal(time.pending(), 1);
});

test('YouTube Music watch links can lead or follow playback without changing the same song’s identity', () => {
  const time = clock();
  const location = new URL('https://music.youtube.com/watch?v=first&list=demo');
  const session = { metadata: { ...track }, playbackState: 'playing' };
  const payloads = [];
  loadScript('content.js', {
    ...time, location, window: events(), document: { ...events(), querySelectorAll: () => [] },
    navigator: { mediaSession: session },
    chrome: { runtime: { id: 'test', sendMessage: message => payloads.push(message.payload) } },
  });
  assert.equal(payloads[0].url, location.href);
  location.searchParams.set('v', 'second');
  time.advance(2000);
  assert.equal(payloads.at(-1).trackID, payloads[0].trackID);
  session.metadata.title = 'Second song';
  time.advance(2000);
  const second = payloads.at(-1);
  assert.notEqual(second.trackID, payloads[0].trackID);
  assert.equal(second.url, location.href);

  session.metadata.title = 'Third song';
  time.advance(2000);
  const third = payloads.at(-1);
  assert.notEqual(third.trackID, second.trackID);
  location.searchParams.set('v', 'third');
  time.advance(2000);
  assert.equal(payloads.at(-1).trackID, third.trackID);
  assert.equal(payloads.at(-1).url, location.href);
});
