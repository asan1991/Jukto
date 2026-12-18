// Jukto for Chrome — runs in every page and frame.
// Finds the <video>/<audio> that plays, tells the background which one it is, and puts a small Jukto button on the
// video. The button opens a little window: download in max quality, MP3, or open Jukto with every option.
// Players hidden inside web components (shadow DOM, e.g. BBC, Reddit) are found too, and in a feed (Instagram, X,
// Facebook, TikTok, Reddit, YouTube) the post's own address is sent, since the feed's address isn't a video.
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

  // ---------- the address of the post a video belongs to (feeds) ----------
  // In a feed the tab's address (instagram.com, x.com/home…) isn't a video, so Jukto couldn't read it. Walking up
  // from the video, the nearest container that links to exactly ONE post of this site is the video's post.
  const POSTS = [
    [/(^|\.)instagram\.com$/i, /^\/(?:[\w.]+\/)?(?:p|reels?|tv)\/[\w-]+/],
    [/(^|\.)(facebook\.com|fb\.watch)$/i, /^\/(?:watch\/?\?v=\d+|reel\/\d+|[^/]+\/videos\/[^/?#]+|videos\/\d+|share\/[rv]\/\w+|[^/]+\/posts\/[\w]+)/],
    [/(^|\.)(twitter\.com|x\.com)$/i, /^\/\w+\/status\/\d+/],
    [/(^|\.)tiktok\.com$/i, /^\/@[\w.-]+\/(?:video|photo)\/\d+/],
    [/(^|\.)reddit\.com$/i, /^\/r\/\w+\/comments\/\w+/],
    [/(^|\.)youtube\.com$/i, /^\/(?:watch\?(?:[^#]*&)?v=[\w-]{11}|shorts\/[\w-]{11})/],
    [/(^|\.)vk\.(com|ru)$/i, /^\/(?:video|clip)-?\d+_\d+/],
    [/(^|\.)twitch\.tv$/i, /^\/(?:videos\/\d+|\w+\/clip\/[\w-]+)/],
    [/(^|\.)bbc\.(com|co\.uk)$/i, /^\/(?:(?:[\w-]+\/)*(?:videos|av)\/[\w-]+|reel\/video\/[\w-]+)/]
  ];
  const postRule = POSTS.find(([h]) => h.test(location.hostname));

  function postKey(href, rule) {
    try {
      const u = new URL(href, location.href);
      if (!rule[0].test(u.hostname)) return null;
      const m = (u.pathname + u.search).match(rule[1]);
      if (!m) return null;
      // keep only what names the post (watch?v=… keeps just v)
      const path = m[0].startsWith('/watch') ? '/watch?v=' + u.searchParams.get('v') : m[0];
      return u.origin + path;
    } catch { return null; }
  }

  function parentOf(n) {
    return n.parentElement || (n.parentNode instanceof ShadowRoot ? n.parentNode.host : null);   // through shadow roots
  }

  function permalink(el) {
    if (!postRule) return '';
    // The main player of a video page is that page (YouTube's own player has links to other videos inside).
    if (/youtube\.com$/i.test(location.hostname) && /^\/(watch|shorts\/)/.test(location.pathname) &&
        el.closest('#movie_player, ytd-player, #shorts-player')) return '';
    let n = parentOf(el);
    for (let depth = 0; n && n !== document.body && n !== document.documentElement && depth < 25; depth++, n = parentOf(n)) {
      const found = new Set();
      const own = n.getAttribute && (n.getAttribute('permalink') || n.getAttribute('content-href'));   // reddit's <shreddit-post>
      if (own) { const k = postKey(own, postRule); if (k) found.add(k); }
      const links = n.querySelectorAll ? n.querySelectorAll('a[href]') : [];
      for (let i = 0; i < links.length && i < 400 && found.size < 2; i++) {
        const k = postKey(links[i].getAttribute('href'), postRule);
        if (k) found.add(k);
      }
      if (found.size === 1) return [...found][0];
      if (found.size > 1) return '';                     // several posts: we've gone past this video's own
    }
    return '';
  }

  function describe(el) {
    return {
      uid: uid(el),
      link: permalink(el),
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

  // Media events don't leave a shadow root, so every shadow root found gets the same listeners as the document.
  const listened = new WeakSet();
  function listen(target) {
    if (listened.has(target)) return;
    listened.add(target);
    target.addEventListener('encrypted', (e) => { protectedMedia.add(e.target); report(e.target, true); }, true);
    for (const type of ['loadedmetadata', 'play', 'playing']) {
      target.addEventListener(type, (e) => {
        const el = e.composedPath()[0] || e.target;
        if (!(el instanceof HTMLMediaElement)) return;
        seen.add(el);
        report(el, type === 'loadedmetadata');
        if (type === 'playing' && el.tagName === 'VIDEO' && bigEnough(el) && !panelOpen) {
          current = el; show(); hideSoon(3000);     // a video starts: the button shows for a moment
        }
      }, true);
    }
  }
  listen(document);

  const shadowOf = (n) => { try { return chrome.dom?.openOrClosedShadowRoot?.(n) || n.shadowRoot || null; } catch { return null; } };

  /// Media inside a shadow root (and shadow roots inside it): remembered, and its root listened to.
  function scanShadow(rootNode, budget = { n: 4000 }) {
    const walker = document.createTreeWalker(rootNode, NodeFilter.SHOW_ELEMENT);
    for (let n = walker.currentNode; n && budget.n-- > 0; n = walker.nextNode()) {
      if (n instanceof HTMLMediaElement && rootNode instanceof ShadowRoot) seen.add(n);
      const sr = n.nodeType === 1 ? shadowOf(n) : null;
      if (sr) { listen(sr); scanShadow(sr, budget); }
    }
  }
  // once the page has settled, and again a little later (players are often built after load)
  const settle = () => { setTimeout(() => scanShadow(document.documentElement), 1500); setTimeout(() => scanShadow(document.documentElement), 6000); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', settle, { once: true }); else settle();

  /// The <video> under the pointer when it lives in a shadow root (light-DOM videos are known already).
  function shadowVideoAt(x, y, rootNode = document, depth = 0) {
    if (depth > 6) return null;
    for (const n of rootNode.elementsFromPoint(x, y)) {
      if (n.tagName === 'VIDEO' && depth > 0) return n;
      const sr = shadowOf(n);
      if (sr && sr !== rootNode) {
        listen(sr);
        const v = shadowVideoAt(x, y, sr, depth + 1);
        if (v) { seen.add(v); return v; }
      }
    }
    return null;
  }

  // ---------- the Jukto tag above the video and its menu ----------
  // A small rounded rectangle (icon + "Jukto") sits just ABOVE the video's top-right corner, so it never covers the
  // picture; only when there is no room above (video at the top of the window) does it sit inside the corner.
  // Pointing at it opens the menu. Three looks, chosen in the toolbar popup: glass (dark), light, tab.
  let host = null, root, wrap, tag, menu, current = null, panelOpen = false, hideTimer = 0, raf = 0, shown = false;
  let openTimer = 0, closeTimer = 0, look = 'glass';
  const GAP = 5;
  let fs = 13;                     // the page's own text size: the tag and menu match it (see pageFontSize)

  // The look is chosen in the Jukto app (Settings → Chrome extension), which writes it into the extension's folder.
  if (alive()) chrome.runtime.sendMessage({ type: 'settings' }).then((v) => { if (v) setLook(v.buttonStyle); }).catch(() => {});
  function setLook(v) {
    look = ['glass', 'light', 'tab'].includes(v) ? v : 'glass';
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
            font: 400 var(--fs, 13px)/1 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", "Segoe UI", sans-serif;
            -webkit-font-smoothing: antialiased; }
    .tag { pointer-events: auto; position: absolute; right: 0; top: 0; height: 1.75em; box-sizing: border-box;
           display: flex; align-items: center; gap: .4em; padding: 0 .7em 0 .32em; border-radius: .55em; cursor: default;
           white-space: nowrap; opacity: .62; transition: opacity .16s ease, background-color .16s ease;
           backdrop-filter: blur(20px) saturate(180%); -webkit-backdrop-filter: blur(20px) saturate(180%); }
    .tag img { width: 1.25em; height: 1.25em; pointer-events: none; }
    .tag span { font-weight: 600; letter-spacing: -.01em; pointer-events: none; }
    .wrap.on .tag, .tag:hover { opacity: 1; }
    .menu { pointer-events: auto; position: absolute; right: 0; top: 1.75em; padding-top: .3em; display: none; }
    .wrap.on .menu { display: block; animation: pop .12s ease-out; }
    @keyframes pop { from { opacity: 0; transform: translateY(-3px); } }
    .list { min-width: 17em; padding: .4em; border-radius: .8em; box-sizing: border-box;
            backdrop-filter: blur(28px) saturate(190%); -webkit-backdrop-filter: blur(28px) saturate(190%); }
    .item { all: unset; box-sizing: border-box; display: flex; align-items: center; gap: .6em; width: 100%;
            padding: .45em .7em; border-radius: .45em; font-size: 1em; cursor: default; white-space: nowrap; }
    .item svg { width: 1.15em; height: 1.15em; flex: none; }
    .item:hover { background: #0A84FF; color: #fff; }
    .head { font-size: .85em; font-weight: 600; padding: .35em .8em .45em; max-width: 22em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; opacity: .55; }
    .sep { height: 1px; margin: .25em .5em; }
    .note { font-size: .92em; padding: .5em .7em; max-width: 19em; white-space: normal; line-height: 1.35; }
    .ok { font-size: .95em; font-weight: 600; padding: .55em .8em; color: #30D158; white-space: nowrap; }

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
    .tab .tag { border-radius: .55em .55em 0 0; background: rgba(10,132,255,.72); color: #fff; padding: 0 .75em 0 .38em;
                box-shadow: inset 0 .5px 0 rgba(255,255,255,.35); }
    .tab .menu { top: 0; right: var(--tw, 80px); padding: 0 .4em 0 0; }
    .tab.on .menu { animation: none; }
    .tab .list { display: flex; gap: .3em; padding: 0; min-width: 0; background: none; backdrop-filter: none; -webkit-backdrop-filter: none; }
    .tab .item { height: 1.75em; padding: 0 .75em; border-radius: .55em .55em 0 0; font-size: .95em; font-weight: 600;
                 background: rgba(24,24,28,.62); color: #fff; backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px);
                 box-shadow: inset 0 .5px 0 rgba(255,255,255,.25); }
    .tab .item:hover { background: rgba(10,132,255,.95); }
    .tab .item svg { width: 1em; height: 1em; }
    .tab .head, .tab .sep { display: none; }
    .tab .note, .tab .ok { height: 1.75em; display: flex; align-items: center; padding: 0 .75em; border-radius: .55em .55em 0 0;
                           background: rgba(24,24,28,.72); color: #fff; white-space: nowrap; max-width: none; }
    .tab .ok { color: #30D158; }
    .wrap.inside.tab .tag, .wrap.inside.tab .item, .wrap.inside.tab .note, .wrap.inside.tab .ok { border-radius: .55em; }
  `;

  /// The size of the page's ordinary text (median of a sample of visible text), so Jukto's tag and menu look like
  /// part of the page. Kept between 11 and 16 px; Chrome's page zoom scales it like the rest of the page.
  let fsMeasured = false;
  function pageFontSize() {
    if (fsMeasured) return fs;
    fsMeasured = true;
    const sizes = [];
    const nodes = document.querySelectorAll('p, li, a, span, td, h1, h2, h3, button, yt-formatted-string');
    for (let i = 0; i < nodes.length && sizes.length < 60; i += Math.max(1, Math.floor(nodes.length / 120))) {
      const n = nodes[i];
      if (!n.firstChild || n.firstChild.nodeType !== 3 || !n.textContent.trim()) continue;
      const v = parseFloat(getComputedStyle(n).fontSize);
      if (v > 0) sizes.push(v);
    }
    if (!sizes.length) sizes.push(parseFloat(getComputedStyle(document.body || document.documentElement).fontSize) || 13);
    sizes.sort((a, b) => a - b);
    fs = Math.min(16, Math.max(11, Math.round(sizes[Math.floor(sizes.length / 2)] * 2) / 2));
    return fs;
  }

  function ui() {
    if (host) return;
    host = document.createElement('jukto-button');
    host.style.cssText = 'all: initial; position: fixed; top: 0; left: 0; width: 0; height: 0; z-index: 2147483647;';
    root = host.attachShadow({ mode: 'closed' });
    root.innerHTML = `<style>${CSS}</style><div class="wrap ${look}" style="--fs:${pageFontSize()}px"><div class="tag" title="Jukto — GitHub"><img alt=""><span>Jukto</span></div><div class="menu"><div class="list"></div></div></div>`;
    root.querySelector('img').src = chrome.runtime.getURL('icons/32.png');
    wrap = root.querySelector('.wrap');
    tag = root.querySelector('.tag');
    menu = root.querySelector('.list');
    // Pointing at the tag opens the menu; leaving the tag and the menu closes it. A click works as well.
    tag.addEventListener('pointerenter', () => { clearTimeout(closeTimer); clearTimeout(openTimer); openTimer = setTimeout(openPanel, 90); });
    wrap.addEventListener('pointerleave', () => { clearTimeout(openTimer); closeTimer = setTimeout(() => { closePanel(); hideSoon(900); }, 260); });
    wrap.addEventListener('pointerenter', () => { clearTimeout(closeTimer); clearTimeout(hideTimer); });
    // A click on the tag opens Jukto's page on GitHub (the choices already open by pointing at it).
    tag.addEventListener('click', (e) => {
      e.preventDefault(); e.stopPropagation();
      if (alive()) chrome.runtime.sendMessage({ type: 'github' }).catch(() => {});
    });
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
    const h = tag.offsetHeight || Math.round(fs * 1.75);
    const lift = look === 'tab' ? h : h + GAP;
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
      menu.replaceChildren(el('div', 'ok', '✓ ' + T(mode === 'open' ? 'sentOpen' : 'sent')));
      setTimeout(() => { closePanel(); hideSoon(800); }, 1200);
    });
    return b;
  }

  function openPanel() {
    if (!current || !wrap) return;
    report(current, true);
    const d = describe(current);
    // Jukto starts reading the page now, so a click on Download starts the download at once.
    if (!d.drm) chrome.runtime.sendMessage({ type: 'prepare', item: d }).catch(() => {});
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
  function bigEnoughAt(v) { const r = v.getBoundingClientRect(); return r.width >= MIN_W && r.height >= MIN_H; }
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

  let px = 0, py = 0, pending = false, lastDeep = 0;
  // on window, so it runs before any page handler that stops the event
  window.addEventListener('pointermove', (e) => {
    if (!enabled) return;
    px = e.clientX; py = e.clientY;
    if (host && e.composedPath().includes(host)) { clearTimeout(hideTimer); return; }
    if (pending) return;
    // pages with no video known yet: look into shadow roots under the pointer at most 4 times a second
    const deep = !videos.length && !seen.size;
    if (deep && Date.now() - lastDeep < 250) return;
    pending = true;
    requestAnimationFrame(() => {
      pending = false;
      let v = videoAt(px, py);
      if (!v && Date.now() - lastDeep >= 250) { lastDeep = Date.now(); v = shadowVideoAt(px, py); if (v && !bigEnoughAt(v)) v = null; }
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
    scanShadow(document.documentElement);
    for (const el of [...videos, ...audios, ...seen]) if (el.readyState >= 1 || el.currentSrc) report(el, true);
    reply({ ok: true });
  });
})();
