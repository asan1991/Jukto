# Builds Jukto for Windows and everything a release needs, into <OutDir>:
#   Jukto-<ver>-Windows-Setup.exe     the installer (what people download; also copied as Jukto-Windows-Setup.exe)
#   Jukto-<ver>-Windows-patch.zip     the small in-app update: only the files that changed since the previous release
#   Jukto-<ver>-Windows-update.json   SHA-256 of every installed file + the patch's and installer's checksums
#                                     (read by Jukto when you click its version, see Services/Updater.cs)
#   Jukto-<ver>-Windows.sha256        checksums for people
# The previous release's update.json is found with `gh` (GH_TOKEN), so the patch carries only what changed.
param(
    [Parameter(Mandatory)] [string] $Version,
    [string] $OutDir = "$PSScriptRoot/../dist",
    [string] $Repo = $env:GITHUB_REPOSITORY,
    [string] $Tag = "v$Version",
    # The previous release's Jukto-<ver>-Windows-update.json (instead of looking it up on GitHub): used by the CI update test.
    [string] $PrevManifest = ""
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$win = Resolve-Path "$PSScriptRoot/.."
$root = Resolve-Path "$win/.."
New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = Resolve-Path $OutDir
$stage = Join-Path $OutDir 'stage'
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }

# 1. the app (self-contained: no .NET to install)
dotnet publish "$win/Jukto/Jukto.csproj" -c Release -r win-x64 --self-contained true -p:Version=$Version -o $stage
if ($LASTEXITCODE) { throw 'dotnet publish failed' }

# 2. the tools and the Chrome extension
& "$PSScriptRoot/fetch-binaries.ps1" -Dest (Join-Path $stage 'bin')
Copy-Item -Recurse "$root/browser-extension/chrome" (Join-Path $stage 'chrome')
Copy-Item "$root/LICENSE" "$stage/LICENSE.txt"
Copy-Item "$root/THIRD_PARTY_NOTICES.md" "$stage/THIRD_PARTY_NOTICES.md"

# 3. SHA-256 of every file (paths with forward slashes, relative to the install folder)
$files = [ordered]@{}
Get-ChildItem -Recurse -File $stage | Sort-Object FullName | ForEach-Object {
    $rel = [IO.Path]::GetRelativePath($stage, $_.FullName).Replace('\', '/')
    $files[$rel] = (Get-FileHash -Algorithm SHA256 $_.FullName).Hash.ToLowerInvariant()
}

# 4. what changed since the previous release that has a Windows build
$prev = $null
if ($PrevManifest) { $prev = Get-Content $PrevManifest -Raw | ConvertFrom-Json }
elseif ($Repo -and (Get-Command gh -ErrorAction SilentlyContinue)) {
    $tags = gh release list -R $Repo --limit 30 --exclude-drafts --json tagName --jq '.[].tagName' 2>$null
    foreach ($t in $tags) {
        if ($t -eq $Tag) { continue }
        $v = $t.TrimStart('v', 'V')
        $tmp = Join-Path $OutDir "prev-$v"
        gh release download $t -R $Repo -p "Jukto-$v-Windows-update.json" -D $tmp --clobber 2>$null
        $f = Join-Path $tmp "Jukto-$v-Windows-update.json"
        if (Test-Path $f) { $prev = Get-Content $f -Raw | ConvertFrom-Json; Write-Host "Previous Windows release: $t"; break }
    }
}
$patchFiles = @()
foreach ($k in $files.Keys) {
    if ($prev) {
        $old = $prev.files.PSObject.Properties[$k]
        if (-not $old -or $old.Value -ne $files[$k]) { $patchFiles += $k }
    } elseif (-not $k.StartsWith('bin/')) {
        $patchFiles += $k            # first Windows release: everything but the tools
    }
}
Write-Host "Patch: $($patchFiles.Count) of $($files.Count) files"
$patchName = "Jukto-$Version-Windows-patch.zip"
$patchDir = Join-Path $OutDir 'patch'
if (Test-Path $patchDir) { Remove-Item -Recurse -Force $patchDir }
foreach ($k in $patchFiles) {
    $dest = Join-Path $patchDir $k
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item (Join-Path $stage $k) $dest
}
$patchZip = Join-Path $OutDir $patchName
if (Test-Path $patchZip) { Remove-Item $patchZip }
Add-Type -AssemblyName System.IO.Compression.FileSystem
if ($patchFiles.Count -gt 0) { [IO.Compression.ZipFile]::CreateFromDirectory($patchDir, $patchZip, 'Optimal', $false) }
else { [IO.Compression.ZipFile]::Open($patchZip, 'Create').Dispose() }

# 5. the installer
$iscc = (Get-Command iscc -ErrorAction SilentlyContinue).Source
if (-not $iscc) { $iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1 }
if (-not $iscc) { choco install innosetup -y --no-progress | Out-Null; $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" }
& $iscc /Q "/DAppVersion=$Version" "/DSourceDir=$stage" "/DOutputDir=$OutDir" "$win/installer/Jukto.iss"
if ($LASTEXITCODE) { throw 'Inno Setup failed' }
$setupName = "Jukto-$Version-Windows-Setup.exe"
$setup = Join-Path $OutDir $setupName
Copy-Item $setup (Join-Path $OutDir 'Jukto-Windows-Setup.exe') -Force

function Hash($f) { (Get-FileHash -Algorithm SHA256 $f).Hash.ToLowerInvariant() }
$manifest = [ordered]@{
    version = $Version
    files   = $files
    patch   = [ordered]@{ name = $patchName; sha256 = (Hash $patchZip); size = (Get-Item $patchZip).Length; files = @($patchFiles) }
    setup   = [ordered]@{ name = $setupName; sha256 = (Hash $setup); size = (Get-Item $setup).Length }
}
$manifest | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8NoBOM (Join-Path $OutDir "Jukto-$Version-Windows-update.json")
@(
    "$(Hash $setup)  $setupName"
    "$(Hash $patchZip)  $patchName"
) | Set-Content -Encoding ascii (Join-Path $OutDir "Jukto-$Version-Windows.sha256")
Get-ChildItem $OutDir -File | Format-Table Name, Length
