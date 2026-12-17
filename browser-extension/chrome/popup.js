// The toolbar popup: what the current tab plays, with the same three choices as the button on the video.
const T = (k) => chrome.i18n.getMessage(k) || k;
const $ = (id) => document.getElementById(id);

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

async function run() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  $('openPage').textContent = T('openPage');
  $('needApp').textContent = T('needApp');
  $('getApp').textContent = T('getApp');
  $('showButtonLabel').textContent = T('showButton');
  const { showButton } = await chrome.storage.sync.get({ showButton: true });
  $('showButton').checked = showButton;
  $('showButton').onchange = (e) => chrome.storage.sync.set({ showButton: e.target.checked });
  $('lookLabel').textContent = T('look');
  const { buttonStyle } = await chrome.storage.sync.get({ buttonStyle: 'glass' });
  const names = { glass: T('lookGlass'), light: T('lookLight'), tab: T('lookTab') };
  for (const b of document.querySelectorAll('#looks button')) {
    b.textContent = names[b.dataset.look];
    b.classList.toggle('sel', b.dataset.look === buttonStyle);
    b.onclick = () => {
      chrome.storage.sync.set({ buttonStyle: b.dataset.look });
      document.querySelectorAll('#looks button').forEach((x) => x.classList.toggle('sel', x === b));
    };
  }
  if (!tab) return;

  const isWeb = /^https?:/i.test(tab.url || '');
  $('openPage').hidden = !isWeb;
  $('openPage').onclick = () => go(tab, 'open', { frameUrl: tab.url, frameId: 0, title: tab.title });

  if (isWeb) {
    await chrome.tabs.sendMessage(tab.id, { type: 'collect' }).catch(() => {});
    await new Promise((r) => setTimeout(r, 120));      // let the frames' reports arrive
  }
  const state = await chrome.runtime.sendMessage({ type: 'state', tabId: tab.id });
  render(tab, state || { media: [], streams: [] });
}

function label(m) {
  if (m.kind === 'audio') return T('audio');
  return m.h ? `${T('video')} · ${m.h}p` : T('video');
}

function render(tab, state) {
  const list = $('list');
  list.replaceChildren();
  // Elements first (the newest at the top); a stream alone only when the page showed no element at all.
  const media = state.media.slice().reverse();
  const items = media.length ? media
    : state.streams.slice(0, 1).map((s) => ({ kind: s.kind === 'audio' ? 'audio' : 'video', src: s.url, frameId: s.frameId, title: tab.title, stream: true }));
  if (!items.length) { list.append(el('div', 'note', T('nothing'))); return; }

  for (const m of items) {
    const card = el('div', 'card');
    const meta = el('div', 'meta');
    meta.append(el('span', 'tag', m.stream ? T('stream') : label(m)), el('span', 'name', m.title || tab.title || ''));
    card.append(meta);
    const row = el('div', 'row');
    if (m.drm) {
      row.append(el('div', 'note', '🔒 ' + T('drm')));
    } else {
      if (m.kind !== 'audio') row.append(button(T('best'), true, () => go(tab, 'best', m, card)));
      row.append(button(T('mp3'), m.kind === 'audio', () => go(tab, 'mp3', m, card)));
      row.append(button(T('openApp'), false, () => go(tab, 'open', m, card)));
    }
    card.append(row);
    list.append(card);
  }
}

function button(text, main, onclick) {
  const b = el('button', 'a' + (main ? ' main' : ''), text);
  b.onclick = onclick;
  return b;
}

async function go(tab, mode, item, card) {
  await chrome.runtime.sendMessage({ type: 'popupAction', tabId: tab.id, mode, item });
  if (card) card.replaceChildren(el('div', 'ok', '✓ ' + T('sent')));
  setTimeout(() => window.close(), 900);
}

run();
