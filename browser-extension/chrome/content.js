// Jukto for Chrome — runs in every page and frame.
// Finds the <video>/<audio> that plays, tells the background which one it is, and puts a small Jukto button on the
// video. The button opens a little window: download in max quality, MP3, or open Jukto with every option.
// Kept light: a handful of capture-phase listeners, no polling; the position is only tracked while the button shows.
(() => {
  if (window.__juktoContent) return;
  window.__juktoContent = true;

  const T = (k) => chrome.i18n.getMessage(k) || k;
  const MIN_W = 200, MIN_H = 112;         // smaller videos (previews, avatars, ads) get no button
  const alive = () => !!chrome.runtime?.id;   // false once the extension was reloaded or removed

  let enabled = true;
  chrome.storage.sync.get({ showButton: true }).then((v) => { enabled = v.showButton; }).catch(() => {});
  chrome.storage.onChanged.addListener((c) => { if (c.showButton) { enabled = c.showButton.newValue; if (!enabled) hide(true); } });

  // ---------- media on the page ----------
  const videos = document.getElementsByTagName('video');      // live lists: always current, no scanning needed
  const audios = document.getElementsByTagName('audio');
  const seen = new Set();                                       // also players inside shadow DOM, found by their events
  const uids = new WeakMap();
  const protectedMedia = new WeakSet();
  let nextUid = 1;

  const uid = (el) => { if (!uids.has(el)) uids.set(el, nextUid++); return uids.get(el); };
  const isDrm = (el) => protectedMedia.has(el) || !!el.mediaKeys;
  const isAudio = (el) => el.tagName === 'AUDIO' || (el.readyState >= 1 && !el.videoWidth && !el.videoHeight);

  function title() {
    const og = document.querySelector('meta[property="og:title"]')?.content;
    return (og || document.title || location.hostname || '').trim().slice(0, 200);
  }

  function describe(el) {
    return {
      uid: uid(el),
      kind: isAudio(el) ? 'audio' : 'video',
      src: el.currentSrc || el.src || '',
      frameUrl: location.href,
      title: title(),
      drm: isDrm(el),
      w: el.videoWidth || 0,
      h: el.videoHeight || 0,
      duration: Number.isFinite(el.duration) ? Math.round(el.duration) : 0
    };
  }

  const lastReport = new WeakMap();
  function report(el, force) {
    if (!alive()) return;
    const now = Date.now();
    if (!force && now - (lastReport.get(el) || 0) < 1000) return;
    lastReport.set(el, now);
    chrome.runtime.sendMessage({ type: 'media', item: describe(el) }).catch(() => {});
  }

  function bigEnough(el) {
    const r = el.getBoundingClientRect();
    return r.width >= MIN_W && r.height >= MIN_H && r.bottom > 0 && r.right > 0 &&
           r.top < innerHeight && r.left < innerWidth && getComputedStyle(el).visibility !== 'hidden';
  }

  document.addEventListener('encrypted', (e) => { protectedMedia.add(e.target); report(e.target, true); }, true);
  for (const type of ['loadedmetadata', 'play', 'playing']) {
    document.addEventListener(type, (e) => {
      const el = e.target;
      if (!(el instanceof HTMLMediaElement)) return;
      seen.add(el);
      report(el, type === 'loadedmetadata');
      if (type === 'playing' && el.tagName === 'VIDEO' && bigEnough(el) && !panelOpen) {
        current = el; show(); hideSoon(3000);     // a video starts: the button shows for a moment
      }
    }, true);
  }

  // ---------- the button and the little window ----------
  let host = null, root, btn, panel, current = null, panelOpen = false, hideTimer = 0, raf = 0, shown = false;

  const CSS = `
    :host { all: initial; }
    .wrap { position: fixed; top: 0; left: 0; font: 13px/1.3 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
            color: #f4f6fb; pointer-events: none; }
    .b { pointer-events: auto; position: absolute; right: 0; top: 0; width: 38px; height: 38px; border-radius: 50%;
         border: 1px solid rgba(255,255,255,.16); background: rgba(16,17,22,.72); padding: 0; cursor: pointer;
         backdrop-filter: blur(14px) saturate(160%); -webkit-backdrop-filter: blur(14px) saturate(160%);
         box-shadow: 0 4px 18px rgba(0,0,0,.35); display: grid; place-items: center;
         transition: opacity .18s ease, transform .18s ease; }
    .b:hover { transform: scale(1.07); border-color: rgba(84,150,255,.7); }
    .b img { width: 26px; height: 26px; pointer-events: none; }
    .p { pointer-events: auto; position: absolute; right: 0; top: 46px; width: 248px; padding: 8px; box-sizing: border-box;
         border-radius: 16px; border: 1px solid rgba(255,255,255,.12); background: rgba(14,15,20,.86);
         backdrop-filter: blur(22px) saturate(170%); -webkit-backdrop-filter: blur(22px) saturate(170%);
         box-shadow: 0 12px 40px rgba(0,0,0,.45); display: flex; flex-direction: column; gap: 6px;
         animation: pop .14s ease-out; }
    .p[hidden] { display: none; }
    .p.up { top: auto; bottom: 46px; }
    @keyframes pop { from { opacity: 0; transform: translateY(-4px) scale(.98); } }
    .t { font-weight: 600; font-size: 12px; opacity: .65; padding: 2px 6px 4px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .a { all: unset; box-sizing: border-box; cursor: pointer; padding: 9px 14px; border-radius: 999px; font-weight: 600;
         font-size: 13px; text-align: center; background: rgba(255,255,255,.08); color: #f4f6fb; }
    .a:hover { background: rgba(255,255,255,.14); }
    .a.main { background: #2F7BFF; color: #fff; }
    .a.main:hover { background: #4b8dff; }
    .note { font-size: 12px; padding: 6px 8px; opacity: .85; }
    .ok { color: #7fd99a; font-weight: 600; text-align: center; padding: 8px; }
  `;

  function ui() {
    if (host) return;
    host = document.createElement('jukto-button');
    host.style.cssText = 'all: initial; position: fixed; top: 0; left: 0; width: 0; height: 0; z-index: 2147483647;';
    root = host.attachShadow({ mode: 'closed' });
    root.innerHTML = `<style>${CSS}</style><div class="wrap"><button class="b" title="Jukto"><img alt="Jukto"></button><div class="p" hidden></div></div>`;
    root.querySelector('img').src = chrome.runtime.getURL('icons/48.png');
    btn = root.querySelector('.b');
    panel = root.querySelector('.p');
    btn.addEventListener('click', (e) => { e.preventDefault(); e.stopPropagation(); panelOpen ? closePanel() : openPanel(); });
    // The page and its player never see clicks made on Jukto's button.
    for (const t of ['click', 'mousedown', 'mouseup', 'pointerdown', 'pointerup', 'dblclick', 'contextmenu', 'touchstart'])
      host.addEventListener(t, (e) => e.stopPropagation());
  }

  function mount() {
    const fs = document.fullscreenElement;
    const parent = fs && !(fs instanceof HTMLMediaElement) ? fs : document.documentElement;
    if (host.parentNode !== parent) parent.appendChild(host);
  }

  function place() {
    raf = 0;
    if (!shown || !current) return;
    if (!current.isConnected) { hide(true); return; }
    const r = current.getBoundingClientRect();
    if ((r.width < MIN_W || r.height < MIN_H || r.bottom < 0 || r.top > innerHeight) && !panelOpen) { hide(true); return; }
    const wrap = root.querySelector('.wrap');
    const x = Math.min(innerWidth - 8, r.right - 10);
    const y = Math.max(8, Math.min(innerHeight - 46, r.top + 10));
    wrap.style.transform = `translate(${Math.round(x)}px, ${Math.round(y)}px)`;
    panel.classList.toggle('up', y + 46 + 190 > innerHeight);
    raf = requestAnimationFrame(place);                 // follows the video while the button is on screen
  }

  function show() {
    if (!enabled || !alive() || !current) return;
    ui(); mount();
    clearTimeout(hideTimer);
    btn.style.opacity = '1';
    if (!shown) { shown = true; host.style.display = ''; }
    if (!raf) raf = requestAnimationFrame(place);
  }

  function hide(now) {
    if (!host || !shown) return;
    if (panelOpen && !now) return;
    closePanel();
    shown = false;
    host.style.display = 'none';
    cancelAnimationFrame(raf); raf = 0;
  }
  function hideSoon(ms = 1200) { clearTimeout(hideTimer); hideTimer = setTimeout(() => hide(false), ms); }

  function action(label, mode, main) {
    const b = document.createElement('button');
    b.className = 'a' + (main ? ' main' : '');
    b.textContent = label;
    b.addEventListener('click', (e) => {
      e.stopPropagation();
      if (!alive() || !current) return;
      chrome.runtime.sendMessage({ type: 'action', mode, item: describe(current) }).catch(() => {});
      panel.replaceChildren(Object.assign(document.createElement('div'), { className: 'ok', textContent: '✓ ' + T('sent') }));
      setTimeout(() => { closePanel(); hideSoon(800); }, 1100);
    });
    return b;
  }

  function openPanel() {
    if (!current) return;
    report(current, true);
    const d = describe(current);
    const head = Object.assign(document.createElement('div'), { className: 't', textContent: d.title });
    const items = [head];
    if (d.drm) {
      items.push(Object.assign(document.createElement('div'), { className: 'note', textContent: '🔒 ' + T('drm') }));
    } else if (d.kind === 'audio') {
      items.push(action(T('mp3'), 'mp3', true), action(T('openApp'), 'open'));
    } else {
      items.push(action(T('best'), 'best', true), action(T('mp3'), 'mp3'), action(T('openApp'), 'open'));
    }
    panel.replaceChildren(...items);
    panel.hidden = false;
    panelOpen = true;
    clearTimeout(hideTimer);
  }
  function closePanel() { if (panel) panel.hidden = true; panelOpen = false; }

  // ---------- which video is under the pointer ----------
  function videoAt(x, y) {
    let best = null, area = 0;
    const check = (el) => {
      if (el.tagName !== 'VIDEO') return;
      const r = el.getBoundingClientRect();
      if (x < r.left || x > r.right || y < r.top || y > r.bottom || r.width < MIN_W || r.height < MIN_H) return;
      if (r.width * r.height > area) { area = r.width * r.height; best = el; }
    };
    for (const v of videos) check(v);
    for (const v of seen) if (v.isConnected) check(v); else seen.delete(v);
    return best;
  }

  let px = 0, py = 0, pending = false;
  document.addEventListener('pointermove', (e) => {
    if (!enabled || (!videos.length && !seen.size)) return;    // pages without video cost nothing
    px = e.clientX; py = e.clientY;
    if (host && e.composedPath().includes(host)) { clearTimeout(hideTimer); return; }
    if (pending) return;
    pending = true;
    requestAnimationFrame(() => {
      pending = false;
      const v = videoAt(px, py);
      if (v) { if (v !== current && panelOpen) closePanel(); current = v; show(); }
      else if (shown && !panelOpen) hideSoon(700);
    });
  }, { capture: true, passive: true });

  document.addEventListener('pointerdown', (e) => {
    if (panelOpen && host && !e.composedPath().includes(host)) { closePanel(); hideSoon(400); }
  }, true);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && panelOpen) closePanel(); }, true);
  document.addEventListener('fullscreenchange', () => { if (host) mount(); }, true);

  // The popup can ask this frame which media it has right now (e.g. after the worker was restarted).
  chrome.runtime.onMessage.addListener((msg, _s, reply) => {
    if (msg.type !== 'collect') return;
    for (const el of [...videos, ...audios, ...seen]) if (el.readyState >= 1 || el.currentSrc) report(el, true);
    reply({ ok: true });
  });
})();
