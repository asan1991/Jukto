# Jukto for Windows

A native Windows 10/11 (64-bit) app: C# / WPF on .NET 10, self-contained (nothing else to install).
It shares the Mac app's choices of yt-dlp arguments (`Services/YtDlp.cs` ↔ `Jukto/Services/YTDLPService.swift`),
its fonts, logo, QR codes and translations (`Jukto/Resources/translations.json`: the key is the English text in the code), the problem-report collector and the `jukto://` links of the Chrome extension.

| Folder | What |
| --- | --- |
| `Jukto/` | the app (`MainWindow`, `Views/`, `Services/`, `Themes/`) |
| `installer/Jukto.iss` | Inno Setup installer: per user, `%LOCALAPPDATA%\Programs\Jukto`, registers `jukto://` |
| `scripts/fetch-binaries.ps1` | yt-dlp / ffmpeg / ffprobe / deno for Windows, pinned by `scripts/components.lock`, SHA-256 checked |
| `scripts/make-release.ps1` | app + tools + extension → installer, patch, `update.json`, checksums |

## Build

```powershell
dotnet build windows/Jukto -c Release          # needs the .NET SDK in windows/global.json
./windows/scripts/make-release.ps1 -Version 1.6.0 -Repo asan1991/Jukto   # full release files in windows/dist
```
The app also compiles on macOS / Linux (`EnableWindowsTargeting`), but runs only on Windows.
CI: `.github/workflows/windows.yml` builds, photographs the window and tests install + patch update on every push;
the Release workflow's `windows` job adds the Windows files to each release.

## Updates (click "Jukto v…")

Each release has `Jukto-<ver>-Windows-update.json` with the SHA-256 of every installed file. Jukto hashes its own
files; if all the differing ones are in `Jukto-<ver>-Windows-patch.zip` (the files changed since the previous release —
normally just `Jukto.dll`, `Jukto.exe`, `Jukto.deps.json`, `Jukto.pdb`), it downloads only that, checks each file, swaps
them in (old ones are renamed, since a running .exe can't be overwritten, and removed on the next start) and restarts.
Otherwise it runs the full installer silently. Keep `windows/global.json` (the .NET runtime) and
`scripts/components.lock` (the tools) unchanged between releases and the patch stays small.

`Jukto.exe --design-preview [--light] [--screenshot file.png]` shows sample data (used for the screenshots).
