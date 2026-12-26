// Jukto for Chrome — background service worker.
//
// Two sources tell it what a tab is playing:
//   1. content.js reports every <video>/<audio> that loads or plays (its page/frame address, its src, DRM state);
//   2. webRequest sees the media the page downloads (mp4, webm, mp3, m4a, HLS .m3u8, DASH .mpd), which is the
//      only way to know the real stream when a player feeds the <video> from a blob: (MediaSource).
// A click (on the button over the video, in the popup or in the context menu) goes straight to the running Jukto
// through its local bridge (http://127.0.0.1:47130, with the secret token Jukto wrote into jukto-settings.json):
// no "Open Jukto?" question, no window coming up. When Jukto isn't running, it becomes a jukto:// link instead,
// which starts it: jukto://download?url=<page>&mode=best|mp3&media=<stream>&title=…  or  jukto://open?url=…

const MAX_STREAMS = 30;
const MIN_VIDEO_BYTES = 300 * 1024;        // smaller responses are player segments, previews or sounds of the page
const MIN_AUDIO_BYTES = 64 * 1024;
const SKIP_HOSTS = /(^|\.)(googlevideo\.com|doubleclick\.net|googlesyndication\.com|googleadservices\.com)$/i;
// video ads played before the real video (Google IMA / DoubleClick): never the stream to download
const ADS = /dclk_video_ads|\/pagead\/|imasdk\.googleapis\.com|(^|[/.])doubleclick\.net\//i;
const SEGMENT = /(\.ts|\.m4s|\.aac|\.vtt|\.webvtt|\.key)(\?|$)|[/_-](seg|segment|chunk|frag|fragment)[-_]?\d+|init\.mp4/i;
const MANIFEST_TYPES = {
  'application/vnd.apple.mpegurl': 'hls', 'application/x-mpegurl': 'hls', 'audio/mpegurl': 'hls',
  'audio/x-mpegurl': 'hls', 'application/dash+xml': 'dash'
};

// ---- per-tab state (kept in storage.session so it survives the worker being stopped) ----
const mem = new Map();
const key = (tabId) => `tab:${tabId}`;

async function getTab(tabId) {
  if (mem.has(tabId)) return mem.get(tabId);
  const got = (await chrome.storage.session.get(key(tabId)))[key(tabId)];
  const s = got || { media: [], streams: [] };
  mem.set(tabId, s);
  return s;
}
let saveTimer = null;
function save(tabId) {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    const s = mem.get(tabId);
    if (s) chrome.storage.session.set({ [key(tabId)]: s }).catch(() => {});
  }, 150);
}
async function reset(tabId) {
  mem.set(tabId, { media: [], streams: [] });
  await chrome.storage.session.remove(key(tabId)).catch(() => {});
  badge(tabId);
}
function badge(tabId) {
  const s = mem.get(tabId);
  const n = s ? s.media.filter((m) => !m.drm).length || (s.streams.length ? 1 : 0) : 0;
  chrome.action.setBadgeBackgroundColor({ tabId, color: '#2F7BFF' }).catch(() => {});
  chrome.action.setBadgeText({ tabId, text: n ? String(n) : '' }).catch(() => {});
}

// ---- network: find the real streams ----
function header(headers, name) {
  const h = headers?.find((x) => x.name.toLowerCase() === name);
  return h ? h.value : '';
}
function classify(url, type) {
  const t = (type || '').split(';')[0].trim().toLowerCase();
  if (MANIFEST_TYPES[t]) return { kind: MANIFEST_TYPES[t] };
  const path = url.split(/[?#]/)[0].toLowerCase();
  if (path.endsWith('.m3u8')) return { kind: 'hls' };
  if (path.endsWith('.mpd')) return { kind: 'dash' };
  if (t === 'video/mp2t') return null;
  if (t.startsWith('video/')) return { kind: 'video' };
  if (t.startsWith('audio/')) return { kind: 'audio' };
  if (/\.(mp4|m4v|webm|mov|mkv)$/.test(path)) return { kind: 'video' };
  if (/\.(mp3|m4a|ogg|opus|flac|wav)$/.test(path)) return { kind: 'audio' };
  return null;
}

chrome.webRequest.onHeadersReceived.addListener(
  (d) => {
    if (d.tabId < 0 || !/^https?:/.test(d.url)) return;
    let host = '';
    try { host = new URL(d.url).hostname; } catch { return; }
    if (SKIP_HOSTS.test(host) || SEGMENT.test(d.url) || ADS.test(d.url)) return;
    const c = classify(d.url, header(d.responseHeaders, 'content-type'));
    if (!c) return;
    if (c.kind === 'video' || c.kind === 'audio') {
      const range = header(d.responseHeaders, 'content-range');           // bytes 0-1023/123456789
      const total = Number(range.split('/')[1]) || Number(header(d.responseHeaders, 'content-length')) || 0;
      if (total && total < (c.kind === 'audio' ? MIN_AUDIO_BYTES : MIN_VIDEO_BYTES)) return;
    }
    // HLS: later .m3u8 requests are usually the variant playlists of the first (master) one; keep the first.
    getTab(d.tabId).then((s) => {
      const base = stripRange(d.url.split('#')[0]);
      if (s.streams.some((x) => x.url === base)) return;
      s.streams.push({ url: base, kind: c.kind, frameId: d.frameId, t: Date.now() });
      if (s.streams.length > MAX_STREAMS) s.streams.shift();
      save(d.tabId); badge(d.tabId);
    });
  },
  { urls: ['<all_urls>'], types: ['media', 'xmlhttprequest', 'other', 'object'] },
  ['responseHeaders']
);

chrome.tabs.onUpdated.addListener((tabId, info) => {
  if (info.url) reset(tabId);        // a new page (or a new video in a single-page site such as YouTube)
});
chrome.tabs.onRemoved.addListener((tabId) => { mem.delete(tabId); chrome.storage.session.remove(key(tabId)).catch(() => {}); });

/// Instagram/Facebook players fetch one file in byte ranges (?bytestart=…&byteend=…): keep the whole file's address.
function stripRange(u) {
  try {
    const x = new URL(u);
    for (const k of ['bytestart', 'byteend', 'range']) x.searchParams.delete(k);
    return x.toString();
  } catch { return u; }
}

// ---- building the link for Jukto ----
// On these sites the page itself is what Jukto reads (with its sign-in if needed); a stream the player fetched there
// is only one part (video without sound, or a slice), so it is never sent as a fallback.
const READS_PAGE = /(^|\.)(youtube\.com|youtu\.be|instagram\.com|facebook\.com|fb\.watch|tiktok\.com|twitter\.com|x\.com|reddit\.com|vimeo\.com|vk\.com|twitch\.tv)$/i;

const isWeb = (u) => typeof u === 'string' && /^https?:\/\//i.test(u);

/// The stream to fall back on for a media element whose src is a blob: (or nothing).
function bestStream(s, frameId, wantAudio) {
  const rank = (x) => (x.kind === 'hls' || x.kind === 'dash' ? 3 : x.kind === (wantAudio ? 'audio' : 'video') ? 2 : 1);
  const pool = s.streams.filter((x) => x.frameId === frameId);
  const list = (pool.length ? pool : s.streams).slice().sort((a, b) => rank(b) - rank(a) || a.t - b.t);
  return list[0]?.url;
}

function juktoLink(mode, { page, media, title }) {
  const q = new URLSearchParams();
  q.set('url', page || media);
  if (mode !== 'open') q.set('mode', mode);
  if (media && media !== page) q.set('media', media);
  if (title) q.set('title', title.slice(0, 200));
  return `jukto://${mode === 'open' ? 'open' : 'download'}?${q.toString()}`;
}

async function target(tab, item) {
  const s = await getTab(tab.id);
  const frameUrl = item?.frameUrl;
  // In a feed, the post the video belongs to (found by content.js); an embedded player (YouTube/Vimeo embed…)
  // is best read from its own address; otherwise the tab's page.
  const page = isWeb(item?.link) ? item.link
    : isWeb(frameUrl) && (item.frameId || item.ownPage) ? frameUrl : (isWeb(tab.url) ? tab.url : frameUrl);
  let host = '';
  try { host = new URL(page).hostname; } catch {}
  const media = READS_PAGE.test(host) ? undefined
    : isWeb(item?.src) ? item.src
    : item?.ownPage ? undefined : bestStream(s, item?.frameId ?? 0, item?.kind === 'audio');
  return { page, media, title: item?.title || tab.title };
}

async function send(tab, mode, item) {
  const t = await target(tab, item);
  if (!t.page && !t.media) return false;
  if (await bridge('download', { mode, url: t.page || t.media, media: t.media !== t.page ? t.media : undefined, title: t.title?.slice(0, 200) })) return true;
  // Jukto isn't running: the jukto:// link starts it (Chrome asks once, "Open Jukto?"); the page stays as it is.
  await chrome.tabs.update(tab.id, { url: juktoLink(mode, t) });
  return true;
}

// ---- the running Jukto's local bridge ----
const BRIDGE_PORTS = [47130, 47131, 47132];
async function bridge(path, body, timeout = 900) {
  const cfg = await appSettings();
  if (!cfg.token) return false;                       // an older Jukto: links only
  const ports = cfg.port ? [cfg.port, ...BRIDGE_PORTS.filter((p) => p !== cfg.port)] : BRIDGE_PORTS;
  for (const port of ports) {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), timeout);
    try {
      const r = await fetch(`http://127.0.0.1:${port}/v1/${path}`, {
        method: 'POST', headers: { 'content-type': 'application/json' }, cache: 'no-store',
        body: JSON.stringify({ ...body, token: cfg.token }), signal: ctl.signal
      });
      if (r.ok) return (await r.json()).ok === true;
      if (r.status === 403) continue;                  // another program (or another Jukto) on this port
    } catch { /* nothing listening */ } finally { clearTimeout(timer); }
  }
  return false;
}

/// A video plays on the page: the running Jukto gets its downloader ready (at most every two minutes).
let wokeAt = 0;
function wake() {
  if (Date.now() - wokeAt < 120000) return;
  wokeAt = Date.now();
  bridge('ping', {}, 400).catch(() => {});
}

/// The pointer is on the Jukto tag: the running Jukto starts reading the page now (never starts Jukto by itself).
async function prepare(tab, item) {
  const t = await target(tab, item);
  if (t.page) await bridge('prepare', { url: t.page, media: t.media }, 600);
}

// ---- settings chosen in the Jukto app (it writes jukto-settings.json into this extension's folder) ----
let settingsCache = null, settingsAt = 0;
async function appSettings() {
  if (settingsCache && Date.now() - settingsAt < 3000) return settingsCache;
  try {
    const r = await fetch(chrome.runtime.getURL('jukto-settings.json'), { cache: 'no-store' });
    settingsCache = await r.json();
  } catch { settingsCache = settingsCache || { buttonStyle: 'glass' }; }
  settingsAt = Date.now();
  return settingsCache;
}

// ---- messages from content.js and the popup ----
chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  (async () => {
    if (msg.type === 'media' && sender.tab) {
      const s = await getTab(sender.tab.id);
      const m = { ...msg.item, frameId: sender.frameId, frameUrl: sender.url || msg.item.frameUrl };
      const i = s.media.findIndex((x) => x.frameId === m.frameId && x.uid === m.uid);
      if (i >= 0) s.media[i] = { ...s.media[i], ...m }; else s.media.push(m);
      if (s.media.length > 20) s.media.shift();
      save(sender.tab.id); badge(sender.tab.id);
      wake();
      reply({ ok: true });
    } else if (msg.type === 'action' && sender.tab) {
      const item = { ...msg.item, frameId: sender.frameId, frameUrl: sender.url || msg.item.frameUrl };
      reply({ ok: await send(sender.tab, msg.mode, item) });
    } else if (msg.type === 'prepare' && sender.tab) {
      const item = { ...msg.item, frameId: sender.frameId, frameUrl: sender.url || msg.item.frameUrl };
      prepare(sender.tab, item).catch(() => {});
      reply({ ok: true });
    } else if (msg.type === 'settings') {
      reply(await appSettings());
    } else if (msg.type === 'github') {
      await chrome.tabs.create({ url: 'https://github.com/asan1991/Jukto', index: sender.tab ? sender.tab.index + 1 : undefined });
      reply({ ok: true });
    } else if (msg.type === 'state') {
      const s = await getTab(msg.tabId);
      reply({ media: s.media, streams: s.streams });
    } else if (msg.type === 'popupAction') {
      const tab = await chrome.tabs.get(msg.tabId);
      reply({ ok: await send(tab, msg.mode, msg.item) });
    } else {
      reply({ ok: false });
    }
  })();
  return true;   // answers asynchronously
});

// ---- right-click menu on any video / audio, and on the page ----
chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    const media = ['video', 'audio'];
    chrome.contextMenus.create({ id: 'best', title: chrome.i18n.getMessage('ctxBest'), contexts: media });
    chrome.contextMenus.create({ id: 'mp3', title: chrome.i18n.getMessage('ctxMp3'), contexts: media });
    chrome.contextMenus.create({ id: 'open', title: chrome.i18n.getMessage('ctxOpen'), contexts: [...media, 'page', 'link'] });
  });
});
chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (!tab) return;
  const page = info.linkUrl && !info.srcUrl ? info.linkUrl : undefined;
  const item = {
    src: info.srcUrl, frameId: info.frameId, frameUrl: page || info.frameUrl || info.pageUrl,
    kind: info.mediaType === 'audio' ? 'audio' : 'video'
  };
  if (page) item.ownPage = true;        // a link: the link itself is the page to read
  send(tab, info.menuItemId, item);
});
