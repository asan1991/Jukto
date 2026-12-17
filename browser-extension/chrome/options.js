// Extension options (chrome://extensions → Jukto → Details → Extension options): the same settings as the popup.
const T = (k) => chrome.i18n.getMessage(k) || k;
const $ = (id) => document.getElementById(id);
(async () => {
  $('lookLabel').textContent = T('look');
  $('showButtonLabel').textContent = T('showButton');
  $('needApp').textContent = T('needApp');
  const { buttonStyle, showButton } = await chrome.storage.sync.get({ buttonStyle: 'glass', showButton: true });
  const names = { glass: T('lookGlass'), light: T('lookLight'), tab: T('lookTab') };
  for (const b of document.querySelectorAll('#looks button')) {
    b.textContent = names[b.dataset.look];
    b.classList.toggle('sel', b.dataset.look === buttonStyle);
    b.onclick = () => {
      chrome.storage.sync.set({ buttonStyle: b.dataset.look });
      document.querySelectorAll('#looks button').forEach((x) => x.classList.toggle('sel', x === b));
    };
  }
  $('showButton').checked = showButton;
  $('showButton').onchange = (e) => chrome.storage.sync.set({ showButton: e.target.checked });
})();
