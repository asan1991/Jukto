# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.9.0]

### Added
- **Jukto in Russian and Kyrgyz**, on the Mac and on Windows, beside English: the window, the menus, Settings, messages and the common errors of the sites. Units and dates follow the language too.
- **A language switch** at the bottom of the window (EN · РУ · КЫ), and the same choice in Settings. The change is immediate. The first time, Jukto takes the language of the system.
- The Kyrgyz letter ң is now part of Jukto's fonts.

### Fixed
- The page browser no longer says that ads are blocked: blocking them is a choice, and is off at first.

### Good to know
- On the Mac, the menus and dialogs that macOS draws itself follow the chosen language the next time Jukto opens.
- The Jukto tag in Chrome follows the language of Chrome (English or Russian).

## [1.8.0]

### Added
- **A new window, on the Mac and on Windows.** The video's picture fills the window, with the title and a play button on it. Below it is one line: **Video / Audio / Extras**, the quality, **Trim**, "…" with everything else, and **Download** with the size of the file. Dark and light, wide and narrow; vertical videos too.
- **The real choices, with sizes.** The quality list shows what the site really has for this video (8K, 5K, 4K, 1440p, 1080p…), with the codec, the frame rate and the size of the file. On the Mac it also says when a file will be converted for QuickTime.
- **Trim on a filmstrip.** Frames of the video lie under the two handles; while you drag one, the frame at that point is shown above it. The start and the end can also be typed.
- **History.** Everything you saved, beside the running downloads: show the file in its folder, or load the link again.
- **Unfinished downloads continue.** If Jukto was closed (or the computer restarted) during a download, it goes on from where it stopped. Settings → *Continue unfinished downloads*. A failed download has a *Try again* button.
- **Audio → Original.** The site's own sound track, taken out without converting it (.m4a or .opus), beside MP3.
- **Windows: what only the Mac had.** Size limit (*Fit into… MB*), subtitles as .vtt, only the subtitles or the cover, the choice of the audio language, all languages in one file.

### Changed
- **Links are read about twice as fast.** Jukto keeps one yt-dlp started and waiting for the next link, so nothing is lost on starting it (about a second for every link and every download); it does nothing and uses no network while it waits. YouTube pages are read in a quicker way first: about 2.5 seconds instead of 5.
- **A video that plays in Chrome gets Jukto ready.** The extension (1.2.1) tells the running Jukto that a video is playing, so a click on *Download* starts at once.

### Fixed
- **MOV at the size you chose (Mac).** A 4K video saved as MOV could come down as 1080p. A .mov now has the chosen size, and is converted only when its codec doesn't fit into MOV.
- **Subtitles inside the video leave no extra file** beside it.
- Windows: the unpacked parts of yt-dlp no longer pile up in the temporary folder.

### Good to know
- With the quicker way of reading YouTube, the few videos that have 5.1 surround sound are saved with stereo sound.

## [1.7.0]

### Added
- **The Jukto tag on every site that plays video.** The Chrome extension (1.2) now also finds players built as web components (BBC, Reddit and many news sites hide the video inside them), and in a feed it sends the post the video belongs to, not the feed's address: on instagram.com, x.com, Facebook, TikTok, Reddit, YouTube's home page or bbc.com/video, *Download* now saves that video. Video ads that play first are no longer taken for the video.
- **Clicks reach Jukto directly.** The extension talks to the running Jukto over a private local connection (127.0.0.1, with a secret only Jukto and the extension know): no "Open Jukto?" question from Chrome, no new window and no window jumping in front of the page for each click. If Jukto isn't running, the old `jukto://` link starts it.
- **Downloads from a site start sooner.** When the pointer rests on the Jukto tag, Jukto starts reading the page; by the time you click *Download* the video's information is usually ready.
- **Windows: progress on the taskbar button**, so downloads sent from the browser can be followed without bringing the window up.

### Changed
- **Windows: a window like the Mac's.** The window, its cards, buttons, pills, fields and the Settings / About / Report windows now have continuous (G2, "squircle") corners like macOS, with a soft shadow, and the title-bar buttons sit in Jukto's own header.
- **Windows: the options appear once a video is analysed** (Format, Resolution, Trim, Subtitles, Cover art and the Download button), as on the Mac.
- **Windows: Trim like on the Mac.** A *Trim* switch opens start / length / end and a bar with two handles. Short videos (or a large part of one) are downloaded whole at full speed and cut by Jukto, frame-exactly; only a short part of a long video is streamed through ffmpeg.

### Fixed
- **Trimmed clips had the wrong length (Mac and Windows).** When Jukto cut a clip out of a downloaded video, the result was as long as the clip's END time (from 0:00, the picture starting late). Clips are now exactly the chosen part.
- **Windows: every click in the browser opened another Jukto.** Jukto now always finds its running copy, so links from the extension join the running app's download list.

## [1.6.0]

### Added
- **Jukto for Windows.** A native Windows 10/11 app (`windows/`, C# / WPF) with the same look (dark matte glass, blue pills, Manrope) and the same engine: yt-dlp, ffmpeg and deno are bundled, at the same pinned versions as the Mac app. Paste or copy a link, choose MP4 / WebM / MP3, the resolution (up to 8K), trim, subtitles and cover art, press **Download**; two downloads at a time, up to 30 connections each (YouTube in parallel pieces, like on the Mac). Dark and light themes, Settings, About Jukto with the same QR codes, Report a Problem (to the same collector), crash reports offered on the next start.
- **Windows installer.** `Jukto-<version>-Windows-Setup.exe` installs for your user only (no administrator rights), adds Start-menu and desktop shortcuts and registers `jukto://` links, so the Chrome extension works on Windows too (**Add to Chrome** in the window's top bar).
- **Small updates on Windows too.** Click **Jukto v…** at the bottom of the window: Jukto checks GitHub and downloads only the files that changed since the previous release (`Jukto-<version>-Windows-patch.zip`, about a megabyte), checks every file against the release's SHA-256 list and restarts itself. If more than that changed, it downloads the full installer, which updates silently and reopens Jukto. **Settings → Update yt-dlp** keeps yt-dlp current between releases.
- Releases now also carry `Jukto-<version>-Windows-Setup.exe`, `Jukto-Windows-Setup.exe` (always the latest), the patch and `Jukto-<version>-Windows-update.json`; the Telegram post includes the Windows installer.

## [1.5.1]

### Changed
- **Chrome extension 1.1: a small "Jukto" tag above the video.** Instead of a round button on the picture, a translucent macOS-style tag (icon + "Jukto") stands just above the video's top-right corner, so it never covers the picture. Pointing at it opens the choices (no click needed); clicking it opens Jukto on GitHub. Its text is the same size as the page's own text. Three looks, chosen in Jukto's **Settings → Chrome extension**: *Glass (dark)* (default), *Light* and *Tab*; Jukto writes the choice into the extension's folder and Chrome uses it on the next page.
- **Cancel from the menu bar.** Each download in the menu-bar window has an × next to its progress bar.
- **Instagram videos play in Finder, without converting.** Jukto now takes Instagram's H.264 / HEVC streams (its AV1 / VP9 files often don't play in Finder). After every download it also asks macOS itself whether QuickTime can play the file; if not, it first re-wraps it losslessly (seconds, nothing converted) and converts the picture only if even that doesn't play.
- The extension no longer sends a part of a stream (video without sound, a byte range) as a fallback for sites Jukto reads itself (Instagram, YouTube, TikTok, X, Facebook, Vimeo…).
- **The save folder shows only finished files.** Pieces, separate video/audio streams and partial files are kept in a hidden folder next to them and removed when the download ends (leftovers from interrupted downloads after 3 days).
- **No more MKV.** When YouTube's usual ways fail, the last resort now saves an MP4 (or MOV / WebM, as chosen) instead of MKV, and Jukto makes it playable in QuickTime as usual.

### Fixed
- **Downloads from the browser start much sooner.** If YouTube refuses the parallel pieces (HTTP 403 / 429), Jukto stops at the first refusal and downloads the same streams the 1.4 way, instead of retrying every piece ten times first. A download sent from Chrome appears in the list at once ("Reading the page…").

## [1.5.0]

### Added
- **Faster downloads: up to 30 connections per download.** Settings → Speed → Parallel connections (1–30, 16 by default). YouTube videos are now fetched as 10 MB pieces in parallel (before, a YouTube video came over a single connection); sites that stream in pieces (HLS / DASH) use the same number of connections.
- If a site answers "too many requests" (HTTP 403 / 429), Jukto continues that download with 4 connections instead of failing.
- **Jukto for Chrome.** A browser extension (`browser-extension/chrome`) puts a Jukto button on any video that plays; its little window offers *Download in max quality*, *Download MP3* and *Open in Jukto* with every option. The toolbar popup lists all the video and audio the tab has played, and the right-click menu of a video or audio has the same choices. DRM-protected video is detected and not offered. **Add to Chrome** at the bottom of the window installs it: Jukto opens Chrome's Extensions page and the ready folder (Chrome itself allows only two clicks: Developer mode, then drop the folder), and refreshes the folder with each Jukto update. Each release also ships `Jukto-Chrome-Extension.zip`.
- **`jukto://` links.** Jukto opens `jukto://download?url=…&mode=best|mp3` (queues the download straight away, falling back to the stream the page played if the page can't be read) and `jukto://open?url=…` (shows Jukto with the link analysed).

### Changed
- Trimmed clips that are streamed through ffmpeg still use one connection (ffmpeg reads one continuous stream).

## [1.4.2]

### Fixed
- **4K (and 1440p) from YouTube again.** Many videos have their 4K only as VP9; Jukto preferred the Mac-native H.264 / AV1 streams even when those stop at 1080p, so "Max" or "4K" came down as 1080p. The native streams are now used only when they reach the height you asked for; otherwise the full-resolution original is taken (and made playable in Finder as before).
- **Smooth button glint.** The light around a hovered button now turns as a plain GPU rotation, perfectly even, instead of re-drawing the gradient each frame.

### Changed
- The Telegram link (footer, About, README) now points to the new channel, t.me/jukto_app.

## [1.4.1]

### Changed
- **Matte, three-dimensional glass everywhere.** Buttons, option pills, tabs, the link field and the day/night switch are now matte glass with a light top rim and a soft lower edge; chosen options and the main buttons are blue glass.
- **Corners after the macOS 26/27 guidance.** Controls are capsules or circles, cards are concentric with the window, and controls inside a card use the card's radius minus their inset.
- **Calmer light.** The light under the pointer is a third as strong and covers twice the area; it is drawn by the GPU only (no redraw of the interface). The glint on a hovered button is one colour, half as bright, slower and smoother, and keeps going while the pointer stays on it. Presses are a barely visible dip.
- **Lighter to draw.** No shadows under cards and plain buttons; hover effects exist only on the control under the pointer.
- **No connections of its own by default.** Background updates are now off by default: Jukto checks for a new version only when you click its version (footer or About), or if you turn them on in Settings → Updates.
- **Page browser:** ad blocking is now off by default (tick it when you want it).

### Added
- **Settings → Appearance:** turn off transparency (solid window) and turn off animations. Both also follow the macOS accessibility settings Reduce transparency and Reduce motion.

## [1.4.0]

### Added
- **Sound, subtitles or cover on their own.** Press the chosen format (MP4 / MOV / WEBM / MP3) again to un-choose it: then pick only what you want — the original sound track (saved as it is, no conversion), subtitle files (.srt / .vtt) and/or the cover picture (.jpg) — and press **Download Selected**. No video is downloaded.

### Changed
- **New look: macOS Liquid Glass.** Frosted glass window and cards with a thin top highlight, macOS system blue (#0A84FF) for the chosen options and the **Download** button (with a soft blue glow), compact 12-point option pills, video title and quality ("Up to 4K") in the preview, round glass buttons in the download list, green "Saved to …", tabular numbers for progress and times. Two themes: **Dark** (deep-navy glass) and **Light** (frosted white glass); the day/night switch flips between them.
- **Matte glass, alive under the pointer.** The window is frosted (matte) glass on every macOS; a soft light follows the pointer over the window, and on hover a glint runs once around a button's glass rim.
- **New fonts.** Manrope for the interface (Latin and Cyrillic) and JetBrains Mono for timecodes, speed, progress, sizes and versions; both are bundled with the app (SIL Open Font License).
- **Wide window.** Jukto now opens wide (920 × 720), so every resolution and option fits on one line; a window kept narrow from an earlier version is widened once.

## [1.3.1]

### Changed
- **Page browser downloads only the video that plays.** Press play on the video you want: Jukto shows that one video and downloads exactly it (no list of streams to guess from).
- **8K and 16K without conversion.** Above 4K, a video your Mac can't play natively (VP9 / AV1 without AV1 hardware) is no longer converted — that took hours and often failed — but saved as it is, ready for VLC or IINA. New **16K** choice.
- **Problem reports carry less personal data**: links keep only the site and path (no `?query` / `#fragment`, which can hold tokens or e-mails), and e-mail addresses, IP addresses and values named like a key, token or password are removed.

- **License**: from 1.3.1 Jukto's source is source-available, all rights reserved — free to download, read and compile to check it, but not to redistribute or republish (1.3.0 and earlier stay MIT).

### Fixed
- Videos in the page browser that only start with autoplay, or need full screen, now play.
- Pages whose player won't start (for example when it waits for blocked ads, as on bbc.com) still offer the video the page's own player loaded; blank placeholder clips are ignored.

## [1.3.0]

### Added
- **Four themes** in Settings → Appearance: Monochrome Dark, Monochrome Light, Liquid Glass Dark and Liquid Glass Light. Liquid Glass uses real Liquid Glass on macOS 26 and frosted glass on macOS 14 and 15. The day/night switch keeps the chosen style.
- **Small background updates.** Jukto checks for a new version shortly after it starts and then twice a day, downloads it and installs it quietly; it opens the next time Jukto starts, or press **Restart Now**. Usually only a small update is downloaded (the app without yt-dlp, ffmpeg and deno, which stay the same between releases) instead of the whole disk image. It can be turned off in Settings → Updates.

### Changed
- **Pages with no particular video** (like `bbc.com/video`, `site.com/videos`, `site.com/live`) open in the page browser straight away so you can choose the video, without trying yt-dlp first. When yt-dlp can't read a page, the page browser opens by itself.
- **No conversion: downloads play in Finder and QuickTime as they are.** H.264 / HEVC with AAC sound are chosen first. On Macs that decode AV1 in hardware (M3 and newer), AV1 counts as playable too, so 1440p, 4K and 8K download ready to play. The variable-to-constant frame rate re-encode is now off by default (Settings → Defaults, for video editors).
- **Lighter on the Mac while downloading.** Downloads run at background priority (macOS keeps them off the cores you are using, without losing speed: the network is the limit) and yt-dlp reports progress at most four times a second.
- The bundled yt-dlp, ffmpeg and deno versions are pinned in `scripts/components.lock`.

## [1.2.0]

### Added
- **Updates install themselves.** Press **Update**: the new Jukto downloads in the background with a progress bar, is checked (SHA-256, app id, version, signature) and replaces the app — **Restart Now**, or it happens when you quit. No disk image to open and nothing to drag. (From a disk image or a read-only folder, the old way is used.)
- **Snap to screen edges**: drag the window to the left or right edge of the screen for half the screen, to the top for the whole screen. A preview shows where it lands.
- Download buttons for Apple Silicon and Intel at the top of the GitHub page (always the latest version).
- The page browser has a **Block ads** switch: some sites serve their video from hosts that are on the ad list.

### Changed
- **Black theme**: the dark theme is now pure black at 95% opacity, so the desktop shows through; it is the default. Light is one click away (day/night switch).
- Problem reports are sent to the developer's report collector (no Telegram). Until it is available, **Send Report** opens a GitHub issue with the report.

### Fixed
- **Choosing a video in the page browser**: embedded players were blocked (frames that load `about:srcdoc`, `blob:` or `data:` pages were refused), so videos on many sites didn't play, couldn't be chosen and nothing could be downloaded.
- **Download this video** on a page yt-dlp can't read now downloads the stream the page played instead of failing.

## [1.1.2]

### Fixed
- The macOS password prompt for "Jukto WebCrypto Master Key" no longer appears when a page is open in Jukto's browser (choosing a video on a site, or signing in). Jukto now gives WebKit a temporary key of its own, so pages never reach the Keychain — including pages that store keys from background workers, which the 1.0.3 fix could not cover.

## [1.1.1]

### Added
- **Report a Problem** (Help menu, About Jukto, Settings, the menu-bar icon's right-click menu): send the developer a description of the problem, with the macOS crash report and Jukto's recent error messages attached if you want. You see exactly what is sent; your user name and home folder are removed. It goes to the developer in Telegram (or GitHub, or a saved file); nothing is ever sent without your click.
- After a crash, Jukto offers this window once on the next launch (Settings → General can turn it off).
- Every release also carries `Jukto-<ver>-dSYM.zip` (debug symbols, kept out of the app) so crash reports can be read exactly.

### Changed
- **Trimming is much faster.** For short videos (or a clip that is a large part of the video) Jukto now downloads the whole video with the fast downloader and cuts the clip on the Mac in one frame-exact pass, instead of streaming the section through ffmpeg over one slow connection. Long videos with a short clip still fetch only the section.
- **Faster on Intel Macs.** Their hardware encoder has no constant-quality mode, so trimming and QuickTime conversion fell back to slow software encoding. They now use the hardware encoder at a fixed bitrate first.
- A trimmed clip that has to be re-encoded is made QuickTime-playable and constant-frame-rate in the same pass, instead of being encoded twice. Trimming now shows progress.
- Downloads on a slow connection no longer stop and start again: yt-dlp's "throttled rate" re-extraction (which re-ran YouTube's JavaScript challenge each time) is off.

### Fixed
- Times and sizes that were not a number (an unknown or infinite ETA, a typed "inf") could crash the app; they now show "--:--".

## [1.1.0]

### Added
- **About Jukto** window (Jukto menu → About Jukto, the menu-bar icon's right-click menu, or Settings): version and build, a **GitHub** button, a one-click check for a newer Jukto, the app's SHA-256, and the MBank / USDT QR codes and USDT address (unchanged).
- Click **Jukto v…** in the footer to look for a newer Jukto on GitHub. If there is one, the update banner offers it.
- Saved sign-ins are unlocked with **Touch ID** (or the Mac password on Macs without Touch ID): once until Jukto quits, the Mac locks or sleeps, or 30 minutes pass without use. Settings → Accounts shows which account is saved (e.g. the Instagram @name) and can turn the Touch ID lock off.
- GitHub Actions: every push is compiled; pushing a `v*` tag builds both disk images with their checksums and publishes the release.

### Changed
- The thank-you card no longer appears when the window is closed or Jukto quits. Its QR codes moved into About Jukto.
- Instagram stories (and the other sites Jukto can sign in to) now use only Jukto's own saved sign-in, sent with the same browser identity it was created with. Jukto no longer reads Chrome / Brave / Edge / Safari cookies for these sites, which caused repeated macOS Keychain password prompts. Renewed cookies are saved back, so the session lasts instead of asking to sign in again.
- Other sites try the cookies of at most two browsers (the default one first), and only when the site asks for a login.
- Downloads use 8 connections instead of 16, which sites throttled or blocked.

### Fixed
- Cancelling or replacing an analysis now stops yt-dlp at once instead of leaving it running.
- A failed download is no longer retried 3 more times when retrying cannot help (removed video, unsupported link, full disk, 404…).
- Reading a large analysis answer was quadratic; it is now linear (faster analysis of big playlists and 8K videos).
- ffprobe runs once per file instead of up to three times.
- The saved analysis, which can contain the site's session cookies, is written to a private temporary folder (0700/0600) and removed after use.
- The in-app updater accepts both `Jukto-<ver>.sha256` and `<image>.sha256` checksum files (1.0.3 was published with the second kind).
- The release build scripts require deno's published checksum, and the bundled component versions can be pinned (`YTDLP_VERSION`, `FFMPEG_TAG`, `DENO_VERSION`).

## [1.0.3]

### Fixed
- YouTube: **Max** and 1080p-and-below now pick H.264 + AAC streams first, so the file plays in Finder / Quick Look / QuickTime with no conversion at all. An explicit 1440p / 4K / 8K keeps the original streams (YouTube offers those only as VP9 / AV1).
- 8K from YouTube: analysis now asks for every client's formats (default + android_vr), and a failed download is retried with other client sets and finally as MKV, so 8K is fetched whenever it exists.
- Trimmed clips: no more black or silent parts. The cut is checked after download and, only if the video and sound do not line up, the common part is cut out exactly (hardware encoder, a few seconds).
- Instagram stories (and other sign-in pages): if Jukto's own sign-in is refused, the sign-in of Chrome, Brave, Edge, Firefox or Safari is tried.
- Links yt-dlp cannot read: Chrome imitation, then browser sign-in, are tried before giving up.
- The Keychain prompt "Jukto WebCrypto Master Key" in the page browser: pages can no longer ask WebKit for that key.
- The SHA-256 shown in the app now has a matching line (same hash, same build) in `Jukto-<ver>-in-app.sha256` and in the release-notes table the release script writes.
- Download status: percent, speed and time left no longer disappear between updates; when the total size is unknown the size so far is shown. Trimmed clips and streams ffmpeg downloads show size and speed too.

### Added
- A link button next to every finished download and every history entry: opens the page in your default browser and copies the link.
- Text size: ⌘+ / ⌘− / ⌘0, or Settings → Appearance. The window grows and shrinks with it.
- A free-form window: any size (down to a narrow strip), drag any edge, snap to screen edges or full screen; Window menu: Snap to Left / Right Half, Fill Screen, Center.
- Unfinished downloads continue when Jukto opens (Settings → General can turn this off). Each download keeps its file name, so yt-dlp carries on from the partial file.

### Changed
- Faster: analysis skips hundreds of translated captions and reads the video once; YouTube downloads use 10 MB chunks and a 1 MB buffer; trimmed clips start ffmpeg with a shorter probe and keep-alive; ffprobe runs once instead of up to four times.
- Smaller: stripped symbols, no debug info.

## [1.0.2]

### Added
- New Jukto versions are published on GitHub Releases and downloaded from inside the app: click **yt-dlp** in the footer (or Settings → Check for Updates), then **Update**. The disk image for your Mac is checked against the release's SHA-256, saved in Downloads and opened. Nothing is checked in the background.
- A link with no particular video in it (a home page, channel or profile): **Analyze** now opens the page at once so you can open the video you want and press **Download this video**.
- Ads are blocked in that browser window only, with a built-in rule list. Nothing is loaded at launch, nothing is downloaded or updated over the network.

### Changed
- MP4 / MOV files that QuickTime can't play (VP9 / AV1 video or Opus sound, the usual case for 4K / 8K on YouTube) are now converted automatically with the Mac's hardware encoder. Files that already play are untouched.
- At most 2 downloads run at the same time; the rest wait in the queue.
- Instagram stories are tried without signing in first; the sign-in window opens only if Instagram refuses.
- The light theme is translucent in the same way as the dark one.

## [1.0.1]

### Added
- Day / night switch (top right of the window and in Settings) and a native-looking light theme.
- Click "Jukto v…" in the footer to show the app's SHA-256 at the bottom of the window and copy it to the clipboard.
- Trimming now shows progress.

### Changed
- Downloads start much faster: the analysis result is reused, so the page is no longer extracted a second time.
- Trimming is a stream copy (no re-encoding): far faster and no CPU load; the clip starts at the nearest keyframe.
- Instagram downloads prefer H.264 so Finder / Quick Look (space bar) can play them.
- The trim control is called "Trim" and sits right under the resolution.

## [1.0.0] — first public release

### Added
- Native SwiftUI interface for yt-dlp (macOS 14+, Apple Silicon and Intel builds).
- Downloads up to the maximum resolution offered (including 4K / 8K); MP4, MOV, WebM, MP3.
- Frame-accurate trimming; any blank tail left by a cut is removed with a lossless stream copy.
- Constant-frame-rate fix for variable-frame-rate files (only when needed).
- Subtitles (embedded, `.srt`, `.vtt`), extra audio tracks, cover art.
- Capture browser for pages yt-dlp can't read; DRM-protected streams are refused.
- Menu-bar status with progress arc, completion sound and notification.
- Optional "target size" compression.
- Updates for yt-dlp / ffmpeg only when you click — checked against publisher SHA-256 and self-tested.

### Privacy and performance
- No telemetry, no install counter, no automatic update checks.
- English-only interface, no language switcher.
- Opaque windows, no blur: the window and the thank-you card open and close instantly.
- Nothing heavy runs at launch (no hashing, no Keychain access, no GPU work).
- Throttled progress updates and a low-frequency clipboard watcher keep CPU and power use down.
