# Downloads the Windows builds of yt-dlp, ffmpeg, ffprobe and deno into <Dest>, verifying each against its
# publisher's SHA-256. Versions: scripts/components.lock (the same pins as the Mac app), overridable by environment
# variables YTDLP_VERSION / FFMPEG_TAG / DENO_VERSION. Keeping the pins unchanged keeps bin\ byte-for-byte the same
# between releases, so the in-app update stays a small patch.
param([Parameter(Mandatory)] [string] $Dest)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Resolve-Path "$PSScriptRoot/../.."
$pins = @{}
Get-Content "$root/scripts/components.lock" | Where-Object { $_ -match '^[A-Z_]+=' } | ForEach-Object {
    $k, $v = $_ -split '=', 2; $pins[$k] = $v.Trim()
}
foreach ($k in 'YTDLP_VERSION', 'FFMPEG_TAG', 'DENO_VERSION') {
    $e = [Environment]::GetEnvironmentVariable($k)
    if ($e) { $pins[$k] = $e }
}
New-Item -ItemType Directory -Force $Dest | Out-Null
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("jukto-bin-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null

function Get-File($url, $out) {
    for ($i = 1; $i -le 3; $i++) {
        try { Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing; return } catch { if ($i -eq 3) { throw } Start-Sleep 5 }
    }
}
function Assert-Hash($file, $want) {
    $got = (Get-FileHash -Algorithm SHA256 $file).Hash.ToLowerInvariant()
    if ($got -ne $want.ToLowerInvariant()) { throw "Checksum mismatch for $file (got $got, want $want)" }
}

# yt-dlp (one .exe; checksums in SHA2-256SUMS)
$y = "https://github.com/yt-dlp/yt-dlp/releases/download/$($pins.YTDLP_VERSION)"
Write-Host "-> yt-dlp $($pins.YTDLP_VERSION)"
Get-File "$y/yt-dlp.exe" "$Dest/yt-dlp.exe"
Get-File "$y/SHA2-256SUMS" "$tmp/sums"
$want = (Get-Content "$tmp/sums" | Where-Object { $_ -match '\s\*?yt-dlp\.exe$' } | Select-Object -First 1) -split '\s+' | Select-Object -First 1
if (-not $want) { throw 'No checksum for yt-dlp.exe' }
Assert-Hash "$Dest/yt-dlp.exe" $want

# ffmpeg / ffprobe (shaka-project static builds; GitHub publishes each asset's SHA-256)
$tag = $pins.FFMPEG_TAG
Write-Host "-> ffmpeg $tag"
$headers = @{ 'User-Agent' = 'jukto-build' }
if ($env:GH_TOKEN) { $headers.Authorization = "Bearer $($env:GH_TOKEN)" }
$rel = Invoke-RestMethod -Headers $headers "https://api.github.com/repos/shaka-project/static-ffmpeg-binaries/releases/tags/$tag"
foreach ($name in 'ffmpeg', 'ffprobe') {
    $asset = $rel.assets | Where-Object { $_.name -eq "$name-win-x64.exe" }
    if (-not $asset -or -not $asset.digest) { throw "No $name-win-x64.exe (with a checksum) in $tag" }
    Get-File $asset.browser_download_url "$Dest/$name.exe"
    Assert-Hash "$Dest/$name.exe" ($asset.digest -replace '^sha256:', '')
}
Set-Content -NoNewline -Path "$Dest/../ffmpeg-tag.txt" -Value $tag

# deno (YouTube's JavaScript challenge)
$d = "https://github.com/denoland/deno/releases/download/$($pins.DENO_VERSION)/deno-x86_64-pc-windows-msvc.zip"
Write-Host "-> deno $($pins.DENO_VERSION)"
Get-File $d "$tmp/deno.zip"
Get-File "$d.sha256sum" "$tmp/deno.sha"
# Either "<hash>  <file>" or PowerShell's Get-FileHash listing ("Hash      : <HASH>"): take the 64-hex-digit word.
$want = [regex]::Match((Get-Content "$tmp/deno.sha" -Raw), '\b[0-9a-fA-F]{64}\b').Value
if ($want.Length -ne 64) { throw 'Bad deno checksum file' }
Assert-Hash "$tmp/deno.zip" $want
Expand-Archive "$tmp/deno.zip" -DestinationPath "$tmp/deno" -Force
Copy-Item "$tmp/deno/deno.exe" "$Dest/deno.exe" -Force

Remove-Item -Recurse -Force $tmp
"yt-dlp  $($pins.YTDLP_VERSION)`nffmpeg  $tag`ndeno    $($pins.DENO_VERSION)" | Set-Content "$Dest/../components.txt"
Get-ChildItem $Dest | Format-Table Name, Length
