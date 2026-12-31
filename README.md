<p align="center">
  <img src="docs/icon.png" width="128" alt="Jukto icon">
</p>

<h1 align="center">Jukto</h1>

<p align="center">
  A small, fast, native video downloader for macOS and Windows. A clean front-end for <a href="https://github.com/yt-dlp/yt-dlp">yt-dlp</a>.<br>
  No tracking · no ads · small updates with one click.
</p>

<p align="center">
  <a href="https://github.com/asan1991/Jukto/releases/latest/download/Jukto-AppleSilicon.dmg"><img alt="Download for Apple Silicon (M1–M4)" src="https://img.shields.io/badge/Download-Apple%20Silicon%20(M1%E2%80%93M4)-000000?style=for-the-badge&logo=apple&logoColor=white"></a>
  &nbsp;
  <a href="https://github.com/asan1991/Jukto/releases/latest/download/Jukto-Intel.dmg"><img alt="Download for Intel Macs" src="https://img.shields.io/badge/Download-Intel%20Mac-333333?style=for-the-badge&logo=apple&logoColor=white"></a>
  &nbsp;
  <a href="https://github.com/asan1991/Jukto/releases/latest/download/Jukto-Windows-Setup.exe"><img alt="Download for Windows" src="https://img.shields.io/badge/Download-Windows%2010%2F11-0A84FF?style=for-the-badge&logo=windows&logoColor=white"></a>
  <br><sub>Always the latest version · macOS 14 or newer · Windows 10/11 (64-bit) · <a href="https://github.com/asan1991/Jukto/releases/latest">all files and checksums</a></sub>
</p>

<p align="center">
  <img src="docs/screenshots/dark.png" width="49%" alt="Jukto, dark theme">
  <img src="docs/screenshots/light.png" width="49%" alt="Jukto, light theme">
  <br>
  <img src="docs/screenshots/russian.png" width="49%" alt="Jukto in Russian">
  <img src="docs/screenshots/kyrgyz.png" width="49%" alt="Jukto in Kyrgyz">
</p>

---

## Features

- **Paste a link, press Download.** Jukto reads the clipboard (can be turned off) and analyzes links automatically. The video's picture fills the window; everything else is one line under it.
- **Up to the maximum resolution** the site offers, including 4K and 8K. The list shows the codec, the frame rate and the size of the file before you download. MP4, MOV (Mac), WebM or MP3.
- **Trim on a filmstrip.** Drag two handles over frames of the video, or type the times. Only that part is saved, cut cleanly with no blank tail.
- **Quick.** One yt-dlp always waits, already started, for the next link; YouTube videos come in up to 30 parallel pieces.
- **Nothing is lost.** Unfinished downloads continue the next time Jukto opens, and History keeps everything you saved.
- **Plays in Finder as it is.** Jukto picks formats your Mac plays natively (H.264 / HEVC, and AV1 on M3 and newer) and merges them without re-encoding, so nothing is converted.
- **Light on the Mac.** Downloads run at background priority, so the Mac stays smooth.
- **Subtitles, extra audio tracks and cover art** (embedded or as separate files).
- **Only the sound, subtitles or cover.** *Audio* saves an MP3 or the site's own sound track, unconverted; *Extras* saves just the subtitles (.srt / .vtt) and the cover.
- **Fit into a size.** Give a limit in megabytes and Jukto compresses the video or MP3 to fit.
- **Capture browser** for sites yt-dlp can't read on its own. DRM-protected streams are detected and refused.
- **Chrome extension.** A Jukto tag above any video or audio that plays in Chrome, on any site (also players inside web components, and posts in Instagram, X, Facebook, TikTok, Reddit or BBC feeds): download in max quality, MP3, or open Jukto with every option. Clicks go straight to the running Jukto (no "Open Jukto?" prompt, no new window), and Jukto starts reading the page as soon as the pointer is on the tag. See [browser-extension](browser-extension/README.md).
- **Menu-bar status** with progress, a completion sound and a notification.
- **Three languages.** English, Russian and Kyrgyz: the switch is at the bottom of the window and in Settings.
- **Two themes.** Dark and Light, in Settings → Appearance, plus a day/night switch in the window corner.
- **Pages without a particular video** open in the page browser straight away, so you can pick the video.
- **Report a Problem.** If Jukto ever quits unexpectedly, it offers to send the crash report to the developer, with an optional comment (also in Help → Report a Problem…, About Jukto and Settings). Your user name and home folder are removed from it.
- **Private.** Jukto collects nothing and sends nothing about you, and makes no connection of its own: it asks GitHub for a newer version only when you click its version (or if you turn on background updates). A problem report goes to the developer only when you send it yourself, after you have seen exactly what it contains. Site sign-ins (Instagram stories, private videos) are kept encrypted in your Keychain and unlocked with Touch ID; your password only ever goes to the site itself.
- **Universal.** Separate builds for Apple Silicon and Intel Macs; macOS 14 or newer.

## Install

### Windows

1. Download **Jukto-Windows-Setup.exe** with the button above (or `Jukto-<version>-Windows-Setup.exe` from [Releases](../../releases)).
2. Run it. It installs for your user only — no administrator rights — and opens Jukto. The installer isn't signed yet, so Windows SmartScreen may say "Windows protected your PC": press **More info → Run anyway**.
3. Updates: click Jukto's version at the bottom of the window. Jukto downloads only the files that changed (usually about a megabyte), checks each against the release's SHA-256 list and restarts.

<p align="center">
  <img src="docs/screenshots/windows-dark.png" width="49%" alt="Jukto for Windows, dark theme">
  <img src="docs/screenshots/windows-light.png" width="49%" alt="Jukto for Windows, light theme">
</p>

### macOS

1. Download the disk image for your Mac with the buttons above, or from the [Releases](../../releases) page:
   - `Jukto-<version>-AppleSilicon.dmg` — M1 / M2 / M3 / M4 Macs
   - `Jukto-<version>-Intel.dmg` — Intel Macs
2. Open it and drag **Jukto** into **Applications**.
3. First launch: the app is not notarized, so macOS asks for confirmation. Open **System Settings → Privacy & Security**, scroll down and press **Open Anyway**. Or run once in Terminal:
   ```bash
   xattr -cr /Applications/Jukto.app
   ```

Not sure which Mac you have? Apple menu → **About This Mac**: "Chip: Apple M…" means Apple Silicon, "Processor: Intel…" means Intel.

## Updates

- **Jukto itself:** click its version (**Jukto 1.9.0**) at the bottom of the window (or **About Jukto → Check for Updates**). If this repository's [Releases](../../releases) page has a newer version, press **Update**: usually only a small update is downloaded, without the unchanged yt-dlp, ffmpeg and deno. It is checked against the release's SHA-256 and its signature, and replaces Jukto by itself — press **Restart Now**, or it installs when you quit Jukto. Nothing to drag. (If Jukto runs from a place it can't write to, the disk image opens instead.)
- **In the background (off by default):** turn it on in **Settings → Updates**. Jukto then looks for a new version after it starts and twice a day.
- **yt-dlp / ffmpeg** (sites change often): click **yt-dlp** in the footer or use **Settings → Check for Updates**. Downloads go over HTTPS, are verified against the publisher's SHA-256 and self-tested before use.

## Build from source

Requirements: macOS 14+, full Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/asan1991/Jukto.git
cd Jukto
./scripts/make-release.sh
```

This downloads and verifies the bundled components, builds the app and puts `Jukto-<version>-AppleSilicon.dmg` and `Jukto-<version>-Intel.dmg` on your Desktop (the version comes from `MARKETING_VERSION` in `project.yml`). For a quick development build:

```bash
./scripts/fetch-binaries.sh && xcodegen generate && open Jukto.xcodeproj
```

## Publishing a release

Bump `MARKETING_VERSION` in `project.yml`, add the version to `CHANGELOG.md`, then push a tag:

```bash
git tag v1.1.0 && git push origin v1.1.0
```

GitHub Actions builds both disk images, the `.sha256` files and the release notes, and publishes the release. The in-app updater relies on the asset names `Jukto-<version>-AppleSilicon.dmg`, `Jukto-<version>-Intel.dmg` and `Jukto-<version>.sha256`.

### Telegram

After a release is published, the **Telegram** workflow posts it to the channel: version, link, SHA-256 sums and, if possible, the disk images themselves. Set these repository secrets (**Settings → Secrets and variables → Actions**): `TELEGRAM_BOT_TOKEN` (a bot from @BotFather, added to the channel as an admin) and `TELEGRAM_CHAT_ID` (the channel id, `-100…`). The disk images are larger than Telegram's 50 MB bot limit, so to attach them also add `TELEGRAM_API_ID` and `TELEGRAM_API_HASH` from [my.telegram.org](https://my.telegram.org) (use a bot only for this: it is switched to a private Bot API server). To post an existing release again: **Actions → Telegram → Run workflow**.

## Responsible use

Jukto is a tool for saving videos you have the right to save: your own, public-domain, Creative Commons, or where the owner or the site's terms allow it. You are responsible for how you use it. It does not and will not bypass DRM.

## Credits

Built on [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org) and [Deno](https://deno.com). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Made by [@asan_djantaliev](https://t.me/jukto_app) · Telegram channel: [t.me/jukto_app](https://t.me/jukto_app).

## License

Source-available, **all rights reserved** ([LICENSE](LICENSE)): you may download, read and compile the code to check it and to verify the official builds, but not redistribute it, publish modified versions or use the Jukto name. Versions up to 1.3.0 were MIT-licensed. The bundled components (yt-dlp, FFmpeg, Deno) keep their own licenses.
