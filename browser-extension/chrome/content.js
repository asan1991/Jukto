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

  // ---------- the Jukto tag above the video and its menu ----------
  // A small rounded rectangle (icon + "Jukto") sits just ABOVE the video's top-right corner, so it never covers the
  // picture; only when there is no room above (video at the top of the window) does it sit inside the corner.
  // Pointing at it opens the menu. Three looks, chosen in the toolbar popup: glass (dark), light, tab.
  let host = null, root, wrap, tag, menu, current = null, panelOpen = false, hideTimer = 0, raf = 0, shown = false;
  let openTimer = 0, closeTimer = 0, look = 'tab';
  const TAG_H = 22, GAP = 5;

  chrome.storage.sync.get({ buttonStyle: 'tab' }).then((v) => { setLook(v.buttonStyle); }).catch(() => {});
  chrome.storage.onChanged.addListener((c) => { if (c.buttonStyle) setLook(c.buttonStyle.newValue); });
  function setLook(v) {
    look = ['glass', 'light', 'tab'].includes(v) ? v : 'tab';
    if (wrap) wrap.className = 'wrap ' + look;
  }

  const ICONS = {
    best: '<svg viewBox="0 0 16 16"><path d="M8 2v8m0 0L4.5 6.5M8 10l3.5-3.5M3 13h10" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    mp3: '<svg viewBox="0 0 16 16"><path d="M6 12.2V3.5l7-1.5v8.7" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/><circle cx="4.3" cy="12.3" r="1.9" fill="currentColor"/><circle cx="11.3" cy="10.8" r="1.9" fill="currentColor"/></svg>',
    open: '<svg viewBox="0 0 16 16"><path d="M9.5 2.5h4v4M13.5 2.5 7.5 8.5M12 9.5V13H3V4h3.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>'
  };

  const CSS = `
    :host { all: initial; }
    .wrap { position: fixed; top: 0; left: 0; pointer-events: none;
            font: 12px/1 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", "Segoe UI", sans-serif;
            -webkit-font-smoothing: antialiased; }
    .tag { pointer-events: auto; position: absolute; right: 0; top: 0; height: ${TAG_H}px; box-sizing: border-box;
           display: flex; align-items: center; gap: 5px; padding: 0 9px 0 4px; border-radius: 7px; cursor: default;
           white-space: nowrap; opacity: .62; transition: opacity .16s ease, background-color .16s ease;
           backdrop-filter: blur(20px) saturate(180%); -webkit-backdrop-filter: blur(20px) saturate(180%); }
    .tag img { width: 16px; height: 16px; pointer-events: none; }
    .tag span { font-weight: 600; letter-spacing: -.01em; pointer-events: none; }
    .wrap.on .tag, .tag:hover { opacity: 1; }
    .menu { pointer-events: auto; position: absolute; right: 0; top: ${TAG_H}px; padding-top: 4px; display: none; }
    .wrap.on .menu { display: block; animation: pop .12s ease-out; }
    @keyframes pop { from { opacity: 0; transform: translateY(-3px); } }
    .list { min-width: 220px; padding: 5px; border-radius: 10px; box-sizing: border-box;
            backdrop-filter: blur(28px) saturate(190%); -webkit-backdrop-filter: blur(28px) saturate(190%); }
    .item { all: unset; box-sizing: border-box; display: flex; align-items: center; gap: 8px; width: 100%;
            padding: 6px 9px; border-radius: 6px; font-size: 13px; cursor: default; white-space: nowrap; }
    .item svg { width: 15px; height: 15px; flex: none; }
    .item:hover { background: #0A84FF; color: #fff; }
    .head { font-size: 11px; font-weight: 600; padding: 4px 9px 5px; max-width: 260px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; opacity: .55; }
    .sep { height: 1px; margin: 3px 6px; }
    .note { font-size: 12px; padding: 6px 9px; max-width: 240px; white-space: normal; line-height: 1.35; }
    .ok { font-size: 12.5px; font-weight: 600; padding: 7px 10px; color: #30D158; white-space: nowrap; }

    /* 1 — glass: dark frosted, like macOS menus in dark mode */
    .glass .tag { background: rgba(30,30,34,.58); color: #fff; box-shadow: inset 0 0 0 .5px rgba(255,255,255,.22), 0 2px 8px rgba(0,0,0,.25); }
    .glass .list { background: rgba(34,34,38,.78); color: #f5f5f7; box-shadow: inset 0 0 0 .5px rgba(255,255,255,.18), 0 10px 30px rgba(0,0,0,.4); }
    .glass .sep { background: rgba(255,255,255,.12); }

    /* 2 — light: light vibrancy, like macOS menus in light mode */
    .light .tag { background: rgba(250,250,252,.66); color: #1d1d1f; box-shadow: inset 0 0 0 .5px rgba(0,0,0,.14), 0 2px 8px rgba(0,0,0,.14); }
    .light .list { background: rgba(246,246,248,.82); color: #1d1d1f; box-shadow: inset 0 0 0 .5px rgba(0,0,0,.12), 0 10px 30px rgba(0,0,0,.22); }
    .light .sep { background: rgba(0,0,0,.1); }
    .light .ok { color: #1f9e44; }

    /* 3 — tab: a blue tab standing on the video's top edge; the choices open beside it, also above the video */
    .tab .tag { border-radius: 7px 7px 0 0; background: rgba(10,132,255,.72); color: #fff; padding: 0 10px 0 5px;
                box-shadow: inset 0 .5px 0 rgba(255,255,255,.35); }
    .tab .menu { top: 0; right: var(--tw, 80px); padding: 0 5px 0 0; }
    .tab.on .menu { animation: none; }
    .tab .list { display: flex; gap: 4px; padding: 0; min-width: 0; background: none; backdrop-filter: none; -webkit-backdrop-filter: none; }
    .tab .item { height: ${TAG_H}px; padding: 0 10px; border-radius: 7px 7px 0 0; font-size: 12px; font-weight: 600;
                 background: rgba(24,24,28,.62); color: #fff; backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px);
                 box-shadow: inset 0 .5px 0 rgba(255,255,255,.25); }
    .tab .item:hover { background: rgba(10,132,255,.95); }
    .tab .item svg { width: 13px; height: 13px; }
    .tab .head, .tab .sep { display: none; }
    .tab .note, .tab .ok { height: ${TAG_H}px; display: flex; align-items: center; padding: 0 10px; border-radius: 7px 7px 0 0;
                           background: rgba(24,24,28,.72); color: #fff; white-space: nowrap; max-width: none; }
    .tab .ok { color: #30D158; }
    .wrap.inside.tab .tag, .wrap.inside.tab .item, .wrap.inside.tab .note, .wrap.inside.tab .ok { border-radius: 7px; }
  `;

  function ui() {
    if (host) return;
    host = document.createElement('jukto-button');
    host.style.cssText = 'all: initial; position: fixed; top: 0; left: 0; width: 0; height: 0; z-index: 2147483647;';
    root = host.attachShadow({ mode: 'closed' });
    root.innerHTML = `<style>${CSS}</style><div class="wrap ${look}"><div class="tag" title="Jukto"><img alt=""><span>Jukto</span></div><div class="menu"><div class="list"></div></div></div>`;
    root.querySelector('img').src = chrome.runtime.getURL('icons/32.png');
    wrap = root.querySelector('.wrap');
    tag = root.querySelector('.tag');
    menu = root.querySelector('.list');
    // Pointing at the tag opens the menu; leaving the tag and the menu closes it. A click works as well.
    tag.addEventListener('pointerenter', () => { clearTimeout(closeTimer); clearTimeout(openTimer); openTimer = setTimeout(openPanel, 90); });
    wrap.addEventListener('pointerleave', () => { clearTimeout(openTimer); closeTimer = setTimeout(() => { closePanel(); hideSoon(900); }, 260); });
    wrap.addEventListener('pointerenter', () => { clearTimeout(closeTimer); clearTimeout(hideTimer); });
    tag.addEventListener('click', (e) => { e.preventDefault(); e.stopPropagation(); panelOpen ? closePanel() : openPanel(); });
    // The page and its player never see clicks made on Jukto's tag or menu.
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
    const x = Math.min(innerWidth - 4, r.right - (look === 'tab' ? 12 : 0));
    // Above the video's top edge when there is room, so the picture stays clear; otherwise just inside the corner.
    const lift = look === 'tab' ? TAG_H : TAG_H + GAP;
    const inside = r.top - lift < 2;
    const y = inside ? Math.max(2, r.top + 6) : r.top - lift;
    wrap.style.transform = `translate(${Math.round(x)}px, ${Math.round(y)}px)`;
    wrap.classList.toggle('inside', inside);
    raf = requestAnimationFrame(place);                 // follows the video while the tag is on screen
  }

  function show() {
    if (!enabled || !alive() || !current) return;
    ui(); mount();
    clearTimeout(hideTimer);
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

  function el(tagName, cls, text) {
    const e = document.createElement(tagName);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }

  function action(label, mode) {
    const b = el('button', 'item');
    b.innerHTML = ICONS[mode];
    b.append(el('span', null, label));
    b.addEventListener('click', (e) => {
      e.stopPropagation();
      if (!alive() || !current) return;
      chrome.runtime.sendMessage({ type: 'action', mode, item: describe(current) }).catch(() => {});
      menu.replaceChildren(el('div', 'ok', '✓ ' + T('sent')));
      setTimeout(() => { closePanel(); hideSoon(800); }, 1000);
    });
    return b;
  }

  function openPanel() {
    if (!current || !wrap) return;
    report(current, true);
    const d = describe(current);
    const items = [el('div', 'head', d.title), el('div', 'sep')];
    const short = look === 'tab';                     // the tab's choices sit in one line above the video
    const L = { best: T(short ? 'bestShort' : 'best'), mp3: T(short ? 'mp3Short' : 'mp3'), open: T(short ? 'openShort' : 'openApp') };
    if (d.drm) items.push(el('div', 'note', '🔒 ' + T('drm')));
    else if (d.kind === 'audio') items.push(action(L.mp3, 'mp3'), action(L.open, 'open'));
    else items.push(action(L.best, 'best'), action(L.mp3, 'mp3'), action(L.open, 'open'));
    menu.replaceChildren(...items);
    wrap.style.setProperty('--tw', tag.offsetWidth + 'px');
    wrap.classList.add('on');
    panelOpen = true;
    clearTimeout(hideTimer);
  }
  function closePanel() { if (wrap) wrap.classList.remove('on'); panelOpen = false; }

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
