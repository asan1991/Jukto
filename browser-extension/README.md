# Jukto for Chrome

A small Chrome extension that works with the Jukto app for macOS and Windows. It notices the video or audio that plays on a page
and puts a small translucent **Jukto** tag just above the video (it never covers the picture). Point at the tag for
three choices:

- **Download in max quality** — Jukto saves the video at the highest resolution the site offers (your default video format, MP4 if none).
- **Download MP3** — only the sound.
- **Open in Jukto (all options)** — Jukto opens with the link already analysed: resolution, trimming, subtitles, audio tracks, cover.

<p align="center"><img src="../docs/screenshots/chrome-extension.png" width="70%" alt="The Jukto tag above a video, with its choices"></p>

The tag has three looks, chosen in the Jukto app under **Settings → Chrome extension**: **Glass (dark)** (default) and
**Light** (a macOS-style menu), and **Tab** (a blue tab on the video's top edge, the choices open beside it). Jukto
writes the choice to `jukto-settings.json` in the extension's folder (installed with **Add to Chrome**). Its text
follows the size of the page's own text. A click on the tag opens Jukto on GitHub.

The same choices are in the toolbar popup (it lists everything the tab has played, including audio-only players)
and in the right-click menu of any video or audio.

## Install

**Easiest:** in Jukto press **Add to Chrome** at the bottom of the window. Jukto opens Chrome's Extensions page and shows
the extension folder in Finder; turn on *Developer mode* and drag the folder onto the page. Jukto keeps that folder
up to date with each Jukto update (Chrome picks it up when it restarts).

By hand:

1. Install Jukto 1.5.0 or newer (it understands `jukto://` links) and open it once. With Jukto 1.7.0 or newer, clicks go
   straight to the running app (see below).
2. Download `Jukto-Chrome-Extension.zip` from the [latest release](https://github.com/asan1991/Jukto/releases/latest) and unzip it
   (or use the `browser-extension/chrome` folder of this repository).
3. In Chrome open `chrome://extensions`, turn on **Developer mode**, press **Load unpacked** and choose the unzipped folder.
4. When Jukto isn't running, the first click makes Chrome ask *"Open Jukto?"*: tick *Always allow* and press **Open**.

Works in Chrome, Edge, Brave, Arc, Vivaldi and other Chromium browsers (version 111 or newer).

## How it works

- `content.js` runs in every page and frame. It watches `play`/`loadedmetadata` events and the pointer, so a page with no
  video costs nothing. It reports each `<video>`/`<audio>` (its address, `src`, size and whether it is DRM-protected).
  Players inside web components (shadow DOM, open or closed) are found too. In a feed (Instagram, X, Facebook, TikTok,
  Reddit, YouTube, VK, Twitch, BBC) it walks up from the video to the nearest part of the page that links to exactly one
  post, and sends that post's address, because the feed's own address is not a video.
- `background.js` also watches the page's network traffic for media (MP4, WebM, MP3, M4A, HLS `.m3u8`, DASH `.mpd`).
  That is how it finds the real stream when a player feeds the video from a `blob:` address.
- A choice goes to the running Jukto through its local bridge: `POST http://127.0.0.1:47130/v1/download` with
  `{mode, url, media, title}` and a secret token. Jukto writes the token and its port into `jukto-settings.json` in the
  extension's folder (web pages can't read it), and accepts only requests that carry it and come from an extension.
  When the pointer rests on the tag, `/v1/prepare` lets Jukto start reading the page before the click.
- When Jukto isn't running, the choice becomes a link instead, such as
  `jukto://download?url=<page>&mode=best&media=<stream>&title=<title>` (or `jukto://open?url=…`), which starts Jukto.
- Either way Jukto first reads the **page** with yt-dlp (best quality, every format); only if that fails does it
  download the **stream** the page played, with the page as Referer — the same fallback as Jukto's own page browser.
  Video ads (Google IMA / DoubleClick) are never taken as the stream.

## Limits

- **DRM-protected video cannot be downloaded** (Netflix, Disney+, Amazon Prime Video, Apple TV+, Spotify, paid
  films on YouTube and similar). The extension detects it and says so instead of offering a download.
- Videos behind a sign-in need the same sign-in in Jukto (Jukto asks for it when needed).
- Live streams are recorded from the moment the download starts.
- Chrome's own pages (`chrome://…`) and the Chrome Web Store don't allow extensions to run on them.
- Download only what you have the right to save; respect each site's terms.
