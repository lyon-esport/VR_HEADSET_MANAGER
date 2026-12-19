#Requires -Version 5.1
<#
.SYNOPSIS
    Creates a clean release zip of VR_HEADSET_MANAGER without touching the source folder.

.NOTES
    Run this script from within the scripts\ folder of the project. It resolves
    the project root as its own parent directory and writes the zip one level above
    (alongside the project folder). Makes zero changes to the project folder.

.DESCRIPTION
    Reads scripts\.releaseinclude to determine which files to bundle.
    The include file uses an inverted .gitignore syntax:
      - Lines without ! = include pattern
      - Lines with !    = exclude pattern (highest priority)
      - /folder/ or /folder/* = include all files under that folder recursively
      - * wildcard matches any characters except \ (no path separator crossing)
    A synthetic version.txt is added to the zip root entry.

.PARAMETER Version
    Release version string (e.g. "1.2.3" or "26.05B"). Prompted if omitted.

.PARAMETER Unzip
    Automatically extracts the created zip to a sibling folder after packaging, for testing the release.

.PARAMETER TestApp
    After packaging and extracting, runs scripts\Invoke-NonRegressionTests.ps1
    against the extracted release. Implies -Unzip. The harness exit code becomes
    this script's exit code (0 = all passed, 1 = failures, 2 = prerequisites).
    Requires an exclusive run: close the dev app first.

.PARAMETER UpdateType
    Major or Minor: written as "type" in release.json (self-update manifest, see .dev\update\spec.md S2).
    When omitted: a TEST version is written as major; any other version is prompted.

.PARAMETER Base
    Major release that started this update line (release.json "base"). Default: the version itself for a
    major; for a minor, the base of the previous release (highest older `git tag`, manifest read from the
    local <name>.release.json beside its zip or from the GitHub release), else the line prefix YYYY-MM.RCn.

.PARAMETER MinUpgradeFrom
    Oldest installed Release this package applies on (release.json "minUpgradeFrom").
    Default: empty for a major (any older release may reach it: a major is a new install with an import),
    the base for a minor.

.PARAMETER Breaking
    Short sentences shown to the operator before applying (release.json "breaking").

.PARAMETER NotesFile
    Text/markdown file whose content becomes release.json "notes" (UTF-8).

.PARAMETER Package
    Net | Full | Both (default Both). ADR-0058.
      Net  = <folder>.v<version>.zip: no scrcpy, MediaMTX or ffmpeg. The app downloads the builds
             pinned in release.json "binaries" (official URL + SHA-256) at its first start. A MINOR
             update downloads this zip (release.json zipName), so an older updater keeps working.
      Full = <folder>.v<version>.full.zip: the same files plus scrcpy, MediaMTX and ffmpeg
             (ffmpeg.exe, ffprobe.exe, LICENSE, README.txt with the GPL source link), for a PC
             without internet. A MAJOR update (new installation) downloads this zip.
    Both packages carry the same "binaries" block. The official zips are downloaded once into
    .dev\binary-cache\ and their main files must be byte-identical to the dev folders under sources\
    (the builds that were tested), else the build stops.

.PARAMETER AllowBinaryMismatch
    Build even when a pinned official file differs from the dev folder (prints a warning).

.NOTES
    release.json is written at the top folder of each zip and a copy with zipName/zipSha256/zipSize
    (the net zip when built) and "packages" (name/sha256/size of each zip) is written beside the zip
    as <folder>.v<version>.release.json.

.EXAMPLE
    .\Create-ZipRelease.ps1
    .\Create-ZipRelease.ps1 -Version "26.05B"
    .\Create-ZipRelease.ps1 -Version "26.05B" -Unzip
    .\Create-ZipRelease.ps1 -Version "26.05B" -Unzip -TestApp
    .\Create-ZipRelease.ps1 -Version "2026-11.RC1.2" -UpdateType Minor -Breaking "Restart needed" -NotesFile notes.md
#>
param(
    [string]$Version = "",
    [switch]$Unzip,
    [switch]$TestApp,
    [ValidateSet('Major', 'Minor')]
    [string]$UpdateType = "",
    [string]$Base = "",
    [string]$MinUpgradeFrom = "",
    [string[]]$Breaking = @(),
    [string]$NotesFile = "",
    [ValidateSet('Net', 'Full', 'Both')]
    [string]$Package = 'Both',
    [switch]$AllowBinaryMismatch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# --- LOCATE PROJECT ---
# Script lives in scripts\ so parent = project root
$projectRoot = Split-Path $PSScriptRoot -Parent
$folderName  = Split-Path $projectRoot -Leaf
$outputDir   = Split-Path $projectRoot -Parent   # one level above = DEV_VERSION\

Write-Host ""
Write-Host "=== VR HEADSET MANAGER - Create Zip Release ===" -ForegroundColor White
Write-Host "    Project : $projectRoot" -ForegroundColor DarkGray
Write-Host ""

# --- VERSION ---
while ($Version -notmatch '^[\d][\w.\-_]*$') {
    $Version = (Read-Host "  Enter release version (e.g. 1.2.3, 26.05B, 26.05-beta, 26.05_RC1)").Trim()
    if ($Version -notmatch '^[\d][\w.\-_]*$') {
        Write-Host "  Invalid format. Must start with a digit (e.g. 1.2.3, 26.05B, 26.05-beta, 26.05_RC1)." -ForegroundColor Red
    }
}
Write-Host "  Version : $Version" -ForegroundColor White

# --- UPDATE TYPE / BASE (release.json) ---
$isTestVersion = ($Version -match '(?i)\.TEST\d*$')
if (-not $UpdateType) {
    if ($isTestVersion) {
        $UpdateType = 'Major'
    } else {
        while ($UpdateType -notin @('Major', 'Minor')) {
            $UpdateType = (Read-Host "  Update type for release.json [Major/Minor]").Trim()
            if ($UpdateType -match '(?i)^maj') { $UpdateType = 'Major' }
            elseif ($UpdateType -match '(?i)^min') { $UpdateType = 'Minor' }
        }
    }
}
$versionCore = ($Version -replace '(?i)^v', '') -replace '(?i)\+dev\..*$', ''
if ($UpdateType -eq 'Major') {
    if (-not $Base)           { $Base = $versionCore }
    # A major is a new install with an import of the old folder: by default any older release may
    # reach it (empty = no limit in Get-AppUpdatePath). Pass -MinUpgradeFrom only when the importer
    # cannot read installs older than a given release.
} else {
    if (-not $Base) {
        # A minor continues the line of the PREVIOUS release: its base is the base of that release
        # (or that release itself when it is a major). The version prefix alone is wrong when the
        # prefix release was itself a minor (2026-11.RC2 is a minor on the 2026-11.RC1 line, so
        # 2026-11.RC2.1 must carry base 2026-11.RC1, otherwise Get-AppUpdatePath finds no route).
        $numKey = {
            param([string]$v)
            $n = @([regex]::Matches($v, '\d+') | ForEach-Object { [int64]$_.Value })
            while ($n.Count -lt 6) { $n += 0 }
            ($n[0..5] | ForEach-Object { '{0:D10}' -f $_ }) -join '.'
        }
        $myKey = & $numKey $versionCore
        $prevVer = $null
        foreach ($tag in @(& git -C $projectRoot tag 2>$null)) {
            $tv = ([string]$tag -replace '(?i)^v', '').Trim()
            if ($tv -notmatch '^\d{4}-\d{2}\.RC\d+(\.\d+)*$') { continue }
            $k = & $numKey $tv
            if ($k -ge $myKey) { continue }
            if ($null -eq $prevVer -or $k -gt (& $numKey $prevVer)) { $prevVer = $tv }
        }
        $prevManifest = $null
        if ($prevVer) {
            $localManifest = Join-Path $outputDir ("{0}.v{1}.release.json" -f $folderName, $prevVer)
            try {
                if (Test-Path -LiteralPath $localManifest) {
                    $prevManifest = (Get-Content -LiteralPath $localManifest -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
                } elseif (Get-Command gh -ErrorAction SilentlyContinue) {
                    $txt = (& gh release download ("V" + $prevVer) -p release.json -O - -R (& git -C $projectRoot remote get-url origin) 2>$null) -join "`n"
                    if ($txt) { $prevManifest = $txt.TrimStart([char]0xFEFF) | ConvertFrom-Json }
                }
            } catch { $prevManifest = $null }
        }
        if ($prevManifest -and $prevManifest.type) {
            if ([string]$prevManifest.type -eq 'major') { $Base = [string]$prevManifest.version }
            else { $Base = [string]$prevManifest.base }
            Write-Host "  Base    : $Base (from the manifest of previous release $prevVer)" -ForegroundColor DarkGray
        }
        if (-not $Base) {
            if ($versionCore -match '^(\d{4}-\d{2}\.RC\d+)') {
                $Base = $Matches[1]
                Write-Host "  WARNING: no manifest found for the previous release ($prevVer); base '$Base' taken from the version prefix. Check it, or pass -Base." -ForegroundColor Yellow
            } else {
                Write-Host "  ERROR: cannot derive the base of a minor from '$Version'; pass -Base." -ForegroundColor Red
                exit 1
            }
        }
    }
    if (-not $MinUpgradeFrom) { $MinUpgradeFrom = $Base }
}
$releaseNotes = ""
if ($NotesFile) {
    if (-not (Test-Path -LiteralPath $NotesFile)) {
        Write-Host "  ERROR: NotesFile not found: $NotesFile" -ForegroundColor Red
        exit 1
    }
    $releaseNotes = (Get-Content -LiteralPath $NotesFile -Raw -Encoding UTF8).TrimEnd()
}
Write-Host "  Type    : $($UpdateType.ToLower())  base=$Base  minUpgradeFrom=$MinUpgradeFrom" -ForegroundColor White
Write-Host ""

# --- RESTAMP TOOLBOX EXE WITH THE RELEASE VERSION ---
# The committed website\headset-toolbox\VRHM-Headset-Toolbox.exe was built with whatever
# version.txt said at the time (DEVELOPPMENT-VERSION in the dev tree). Rebuild it here with the
# real release version so the shipped exe's file properties actually match what is being
# released. website\generated\ is already release-excluded, so the stamped copy never leaks into
# the zip on its own - it is only ever substituted in explicitly below.
$toolboxBuildScript = Join-Path $projectRoot "scripts\headset-toolbox\Build-VrhmToolboxExe.ps1"
$toolboxRelativePath = "website\headset-toolbox\VRHM-Headset-Toolbox.exe"
$stampedToolboxExePath = $null
if (Test-Path -LiteralPath $toolboxBuildScript) {
    $candidatePath = Join-Path $projectRoot "website\generated\headset-toolbox\VRHM-Headset-Toolbox.release.exe"
    Write-Host "[ Restamping toolbox exe with version $Version ]" -ForegroundColor Gray
    try {
        & $toolboxBuildScript -Version $Version -OutputPath $candidatePath
        if (Test-Path -LiteralPath $candidatePath) {
            $stampedToolboxExePath = $candidatePath
            Write-Host "  Stamped exe : $candidatePath" -ForegroundColor White
        } else {
            Write-Host "  WARNING: restamp produced no output file - shipping the committed exe as-is." -ForegroundColor Yellow
        }
    } catch {
        Write-Host "  WARNING: could not restamp the toolbox exe ($($_.Exception.Message)) - shipping the committed exe as-is." -ForegroundColor Yellow
    }
} else {
    Write-Host "  WARNING: $toolboxBuildScript not found - shipping the committed toolbox exe as-is." -ForegroundColor Yellow
}
Write-Host ""

# --- ZIP PATHS ---
# Net keeps the historical name, so release.json zipName and the updater of an older release
# (which downloads the asset named in zipName) take it unchanged. Full adds ".full".
$buildNet  = ($Package -in @('Net', 'Both'))
$buildFull = ($Package -in @('Full', 'Both'))
$zipName     = "$folderName.v$Version.zip"
$zipPath     = Join-Path $outputDir $zipName
$fullZipName = "$folderName.v$Version.full.zip"
$fullZipPath = Join-Path $outputDir $fullZipName
foreach ($zp in @(@($buildNet, $zipPath), @($buildFull, $fullZipPath))) {
    if (-not $zp[0] -or -not (Test-Path -LiteralPath $zp[1])) { continue }
    Write-Host ("  WARNING: {0} already exists." -f (Split-Path -Leaf $zp[1])) -ForegroundColor Yellow
    $answer = (Read-Host "  Overwrite? [Y/N]").Trim().ToUpper()
    if ($answer -ne 'Y') { Write-Host "  Aborted." -ForegroundColor Red; exit 0 }
    Remove-Item -LiteralPath $zp[1] -Force
}

# --- PARSE .releaseinclude ---
# The matcher lives in modules\release_include.ps1 so the update code uses the SAME rules.
$releaseIncludeModule = Join-Path $projectRoot "modules\release_include.ps1"
if (-not (Test-Path -LiteralPath $releaseIncludeModule)) {
    Write-Host "  ERROR: release_include.ps1 not found at: $releaseIncludeModule" -ForegroundColor Red
    exit 1
}
. $releaseIncludeModule
# Pinned-binary helpers shared with the app (Get-ReleaseBinaryDownload, Expand-ReleaseBinaryZip, ...).
. (Join-Path $projectRoot "modules\binary_updates.ps1")

$releaseIncludePath = Join-Path $PSScriptRoot ".releaseinclude"
if (-not (Test-Path -LiteralPath $releaseIncludePath)) {
    Write-Host "  ERROR: .releaseinclude not found at: $releaseIncludePath" -ForegroundColor Red
    exit 1
}
$releaseRules = Read-ReleaseIncludeRules -Text (Get-Content -LiteralPath $releaseIncludePath -Raw -Encoding UTF8)

function Test-FileIncluded {
    param([System.IO.FileInfo]$File)
    $rel = $File.FullName.Substring($projectRoot.Length + 1)  # relative path from project root
    return (Test-ReleaseIncludePath -Path $rel -Rules $releaseRules)
}
# --- SCAN FILES ---
Write-Host "[ Scanning files ]" -ForegroundColor Gray
$allFiles = @(Get-ChildItem -LiteralPath $projectRoot -Recurse -File -Force -ErrorAction SilentlyContinue)
$included = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
$skipped  = 0
foreach ($f in $allFiles) {
    if (Test-FileIncluded -File $f) { $included.Add($f) } else { $skipped++ }
}
Write-Host "  Including : $($included.Count) files" -ForegroundColor White
Write-Host "  Excluding : $skipped files" -ForegroundColor DarkGray
Write-Host ""

# --- PINNED BINARIES (release.json "binaries", ADR-0058) ---
# The template config IS the config of a fresh install, so its folders name the versions.
Write-Host "[ Pinned binaries ]" -ForegroundColor Gray
$templateCfg = (Get-Content -LiteralPath (Join-Path $projectRoot 'templates\config\config.json') -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
$cacheDir = Join-Path $projectRoot '.dev\binary-cache'
if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null }
$pinFiles = @{
    scrcpy   = @('scrcpy.exe', 'adb.exe', 'scrcpy-server')
    mediamtx = @('mediamtx.exe')
    ffmpeg   = @('ffmpeg.exe', 'ffprobe.exe')
}
$binaries = [ordered]@{}
$binaryExtract = @{}      # name -> extracted official folder (used for the full zip)
foreach ($bn in @('scrcpy', 'mediamtx', 'ffmpeg')) {
    $folderValue = [string]$templateCfg.$bn.folder
    $dl = Get-ReleaseBinaryDownload -Binary $bn -Folder $folderValue
    if (-not $dl) {
        Write-Host "  ERROR: templates\config\config.json $bn.folder '$folderValue' carries no version." -ForegroundColor Red
        exit 1
    }
    $cacheZip = Join-Path $cacheDir $dl.Asset
    if (-not (Test-Path -LiteralPath $cacheZip -PathType Leaf)) {
        Write-Host ("  Downloading {0}" -f $dl.Url) -ForegroundColor DarkGray
        $d = Save-BinaryDownloadFile -Url $dl.Url -OutFile $cacheZip -Description ("Downloading {0}" -f $dl.Asset)
        if (-not $d.Ok) { Write-Host "  ERROR: download failed: $($d.Error)" -ForegroundColor Red; exit 1 }
    }
    $zipSha = Get-BinaryFileSha256 -Path $cacheZip
    $exDir = Join-Path $cacheDir ([System.IO.Path]::GetFileNameWithoutExtension($dl.Asset))
    if (Test-Path -LiteralPath $exDir) { Remove-Item -LiteralPath $exDir -Recurse -Force }
    Expand-ReleaseBinaryZip -Binary $bn -ZipPath $cacheZip -Destination $exDir
    $binaryExtract[$bn] = $exDir
    $devDir = Join-Path (Join-Path $projectRoot 'sources') $dl.Folder
    $hashes = [ordered]@{}
    foreach ($pf in $pinFiles[$bn]) {
        $official = Join-Path $exDir $pf
        if (-not (Test-Path -LiteralPath $official -PathType Leaf)) { Write-Host "  ERROR: $($dl.Asset) has no $pf" -ForegroundColor Red; exit 1 }
        $h = Get-BinaryFileSha256 -Path $official
        $hashes[$pf] = $h
        $devFile = Join-Path $devDir $pf
        $devHash = if (Test-Path -LiteralPath $devFile -PathType Leaf) { Get-BinaryFileSha256 -Path $devFile } else { '' }
        if ($devHash -ne $h) {
            $why = if ($devHash) { 'differs from' } else { 'is missing in' }
            if ($AllowBinaryMismatch) {
                Write-Host "  WARNING: official $bn $pf $why sources\$($dl.Folder) (the tested build)." -ForegroundColor Yellow
            } else {
                Write-Host "  ERROR: official $bn $pf $why sources\$($dl.Folder) (the tested build). Pass -AllowBinaryMismatch to build anyway." -ForegroundColor Red
                exit 1
            }
        }
    }
    $binaries[$bn] = [ordered]@{
        version = $dl.Version
        folder  = $dl.Folder
        asset   = $dl.Asset
        url     = $dl.Url
        sha256  = $zipSha
        size    = [long](Get-Item -LiteralPath $cacheZip).Length
        files   = $hashes
    }
    Write-Host ("  {0,-9} {1,-8} {2}  sha256 {3}" -f $bn, $dl.Version, $dl.Asset, $zipSha.Substring(0, 16)) -ForegroundColor White
}
# GPL notice beside the ffmpeg build shipped in the full package.
$ffReadme = @(
    "FFmpeg $($binaries['ffmpeg'].version) - essentials build by Gyan Doshi (https://www.gyan.dev/ffmpeg/builds/)",
    "Shipped unmodified in the VR HEADSET MANAGER full package. Licensed under the GNU GPL v3 (see LICENSE).",
    "Official archive: $($binaries['ffmpeg'].url)",
    "SHA-256 of that archive: $($binaries['ffmpeg'].sha256)",
    "Source code: https://github.com/GyanD/codexffmpeg/releases/tag/$($binaries['ffmpeg'].version) and https://ffmpeg.org/download.html"
) -join "`r`n"
[System.IO.File]::WriteAllText((Join-Path $binaryExtract['ffmpeg'] 'README.txt'), $ffReadme + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ""

# Files of each package: Rel (path under the app folder) + Source (file on disk).
$toolboxRelativePathLocal = $toolboxRelativePath
$baseEntries = [System.Collections.Generic.List[object]]::new()
foreach ($file in $included) {
    $rel = $file.FullName.Substring($projectRoot.Length + 1)
    $src = if ($rel -eq $toolboxRelativePathLocal -and $stampedToolboxExePath) { $stampedToolboxExePath } else { $file.FullName }
    $baseEntries.Add(@{ Rel = $rel; Source = $src })
}
$isBinaryRel = { param($r) ($r -match '^(?i)sources\\(scrcpy|MediaMTX)\\') }
$netEntries  = @($baseEntries | Where-Object { -not (& $isBinaryRel $_.Rel) })
$fullEntries = [System.Collections.Generic.List[object]]::new()
foreach ($e in $baseEntries) { if (-not (& $isBinaryRel $e.Rel)) { $fullEntries.Add($e) } }
foreach ($bn in @('scrcpy', 'mediamtx', 'ffmpeg')) {
    $exDir = $binaryExtract[$bn]
    foreach ($bf in @(Get-ChildItem -LiteralPath $exDir -Recurse -File)) {
        $sub = $bf.FullName.Substring($exDir.Length + 1)
        $fullEntries.Add(@{ Rel = ('sources\' + $binaries[$bn].folder + '\' + $sub); Source = $bf.FullName })
    }
}

# --- MANIFEST HELPERS (release.json) ---
$utf8NoBom     = New-Object System.Text.UTF8Encoding($false)

function Get-BytesSha256Hex {
    param([byte[]]$Bytes)
    $s = [System.Security.Cryptography.SHA256]::Create()
    try { return (($s.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $s.Dispose() }
}

# Highest NNN of modules\db\schema\NNN_*.sql
$dbSchemaMax = 0
foreach ($sf in @(Get-ChildItem -LiteralPath (Join-Path $projectRoot 'modules\db\schema') -Filter '*.sql' -File -ErrorAction SilentlyContinue)) {
    if ($sf.Name -match '^(\d+)_') { $nn = [int]$Matches[1]; if ($nn -gt $dbSchemaMax) { $dbSchemaMax = $nn } }
}

# Git state: HEAD and whether uncommitted changes touch the release set
$gitCommit = ''
$gitDirty  = $false
try {
    $gitCommit = ([string](& git -C $projectRoot rev-parse HEAD 2>$null)).Trim()
    if ($gitCommit -notmatch '^[0-9a-f]{40}$') { $gitCommit = '' }
    $relSet = @($included | ForEach-Object { $_.FullName.Substring($projectRoot.Length + 1).Replace('\', '/') })
    foreach ($pl in @(& git -c core.quotepath=off -C $projectRoot status --porcelain 2>$null)) {
        $p = ([string]$pl)
        if ($p.Length -lt 4) { continue }
        $p = $p.Substring(3)
        if ($p -match ' -> ') { $p = ($p -split ' -> ')[-1] }
        $p = $p.Trim('"')
        $hit = $false
        foreach ($r in $relSet) {
            if ($r -eq $p -or ($p.EndsWith('/') -and $r.StartsWith($p))) { $hit = $true; break }
        }
        # a removed/renamed-away tracked file that would have been shipped also counts
        if (-not $hit -and (Test-ReleaseIncludePath -Path $p -Rules $releaseRules)) { $hit = $true }
        if ($hit) { $gitDirty = $true; break }
    }
} catch {
    Write-Host "  WARNING: git state unavailable ($($_.Exception.Message))" -ForegroundColor Yellow
}

function New-ReleaseManifestObject {
    param([string]$PackageName, $Files)
    return [ordered]@{
        schema         = 1
        app            = 'VRHM'
        version        = $Version
        type           = $UpdateType.ToLower()
        base           = $Base
        minUpgradeFrom = $MinUpgradeFrom
        dbSchema       = $dbSchemaMax
        commit         = $gitCommit
        dirty          = $gitDirty
        createdAt      = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        package        = $PackageName
        binaries       = $binaries
        breaking       = @($Breaking)
        notes          = $releaseNotes
        files          = @($Files | Sort-Object path)
    }
}

# Writes one release zip: every entry (hashing the exact bytes packed), the synthetic version.txt
# and release.json (lists every file but itself). Returns the manifest.
function New-ReleaseZipPackage {
    param([string]$Path, [string]$PackageName, $Entries)
    $name = Split-Path -Leaf $Path
    Write-Host "[ Creating zip: $name ]" -ForegroundColor Gray
    $files = [System.Collections.Generic.List[object]]::new()
    $zip = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
    $n = 0
    try {
        foreach ($e in $Entries) {
            $entry = $zip.CreateEntry("$folderName\$($e.Rel)", [System.IO.Compression.CompressionLevel]::Optimal)
            $es   = $entry.Open()
            $fs   = [System.IO.File]::OpenRead($e.Source)
            $sha  = [System.Security.Cryptography.SHA256]::Create()
            $size = [long]0
            $buf  = New-Object byte[] 262144
            while (($r = $fs.Read($buf, 0, $buf.Length)) -gt 0) {
                $es.Write($buf, 0, $r)
                [void]$sha.TransformBlock($buf, 0, $r, $null, 0)
                $size += $r
            }
            [void]$sha.TransformFinalBlock($buf, 0, 0)
            $files.Add([pscustomobject][ordered]@{
                path   = $e.Rel.Replace('\', '/')
                sha256 = (($sha.Hash | ForEach-Object { $_.ToString('x2') }) -join '')
                size   = $size
            })
            $sha.Dispose(); $fs.Dispose(); $es.Dispose()
            $n++
            if ($n % 200 -eq 0) { Write-Host "  ... $n / $(@($Entries).Count) files" -ForegroundColor DarkGray }
        }
        $vEntry  = $zip.CreateEntry("$folderName\version.txt")
        $vStream = $vEntry.Open()
        $vBytes  = [System.Text.Encoding]::UTF8.GetBytes($Version)
        $vStream.Write($vBytes, 0, $vBytes.Length)
        $vStream.Dispose()
        $files.Add([pscustomobject][ordered]@{ path = 'version.txt'; sha256 = Get-BytesSha256Hex -Bytes $vBytes; size = [long]$vBytes.Length })
        $m = New-ReleaseManifestObject -PackageName $PackageName -Files $files
        $mBytes  = $utf8NoBom.GetBytes((ConvertTo-Json -InputObject $m -Depth 8))
        $mEntry  = $zip.CreateEntry("$folderName\release.json")
        $mStream = $mEntry.Open()
        $mStream.Write($mBytes, 0, $mBytes.Length)
        $mStream.Dispose()
    } finally { $zip.Dispose() }
    $info = Get-Item -LiteralPath $Path
    Write-Host ("  {0} files + version.txt packed, {1} MB" -f $n, [math]::Round($info.Length / 1MB, 1)) -ForegroundColor White
    return $m
}

# --- CREATE ZIPS ---
$packages = [ordered]@{}
$netManifest = $null; $fullManifest = $null
if ($buildNet) {
    $netManifest = New-ReleaseZipPackage -Path $zipPath -PackageName 'net' -Entries $netEntries
    $packages['net'] = [ordered]@{ name = $zipName; sha256 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLower(); size = [long](Get-Item -LiteralPath $zipPath).Length }
}
if ($buildFull) {
    $fullManifest = New-ReleaseZipPackage -Path $fullZipPath -PackageName 'full' -Entries $fullEntries
    $packages['full'] = [ordered]@{ name = $fullZipName; sha256 = (Get-FileHash -LiteralPath $fullZipPath -Algorithm SHA256).Hash.ToLower(); size = [long](Get-Item -LiteralPath $fullZipPath).Length }
}

# Copy of the manifest beside the zips (release asset "release.json"): zipName/zipSha256/zipSize name
# the zip the in-app updater downloads, "packages" lists both. A MINOR update downloads the net zip
# (the new version fetches its pinned tools at first start). A MAJOR update is a new installation
# (Install-AppMajorRelease, also in older updaters) and downloads the FULL zip, so it works offline
# and starts with every tool in place. "updatePackage" says which one.
$manifest = if ($netManifest) { $netManifest } else { $fullManifest }
$updKey = if ($UpdateType -eq 'Major' -and $packages.Contains('full')) { 'full' } elseif ($packages.Contains('net')) { 'net' } else { 'full' }
$manifest['updatePackage'] = $updKey
$manifest['zipName']   = $packages[$updKey].name
$manifest['zipSha256'] = $packages[$updKey].sha256
$manifest['zipSize']   = $packages[$updKey].size
$manifest['packages']  = $packages
$assetPath = Join-Path $outputDir ("$folderName.v$Version.release.json")
[System.IO.File]::WriteAllBytes($assetPath, $utf8NoBom.GetBytes((ConvertTo-Json -InputObject $manifest -Depth 8)))
Write-Host ""
Write-Host "  Manifest : $assetPath" -ForegroundColor White
foreach ($k in $packages.Keys) {
    Write-Host ("  {0,-4} : {1}  ({2} MB)" -f $k, (Join-Path $outputDir $packages[$k].name), [math]::Round($packages[$k].size / 1MB, 1)) -ForegroundColor White
}
Write-Host ""

$extractDir = ""
if ($Unzip -or $TestApp -or $Version -match 'TEST') {
    Write-Host "[ Extracting release for testing ]" -ForegroundColor Yellow
    foreach ($k in $packages.Keys) {
        $zp = Join-Path $outputDir $packages[$k].name
        $ed = Join-Path $outputDir ([System.IO.Path]::GetFileNameWithoutExtension($packages[$k].name))
        if (-not $extractDir) { $extractDir = $ed }
        Write-Host "  $ed" -ForegroundColor White
        if (Test-Path -LiteralPath $ed) { Remove-Item -LiteralPath $ed -Recurse -Force }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zp, $ed)
    }
    Write-Host "  Extracted." -ForegroundColor Green
    Write-Host ""
}

Write-Host "=== Zip release complete (v$Version). ===" -ForegroundColor Green
Write-Host ""

# --- OPTIONAL: NON-REGRESSION TESTS ---
if ($TestApp) {
    $harness = Join-Path $PSScriptRoot 'Invoke-NonRegressionTests.ps1'
    if (-not (Test-Path -LiteralPath $harness)) {
        Write-Host "ERROR: -TestApp requested but the harness is missing:" -ForegroundColor Red
        Write-Host "  $harness" -ForegroundColor DarkGray
        exit 2
    }

    Write-Host "[ Running non-regression tests against the extracted release ]" -ForegroundColor Yellow
    Write-Host ""

    if ($Host.Name -eq 'Windows PowerShell ISE') {
        # ISE's console pane is not a real Win32 console; a child process spawned via the call
        # operator inherits no usable console handle, so Read-Host in the harness would hang with
        # no way to type. Start-Process (without -NoNewWindow) always opens a real console window.
        Write-Host "  (Detected ISE - opening a separate console window so interactive prompts work.)" -ForegroundColor DarkGray
        $harnessArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$harness`" -TargetRoot `"$extractDir`" -Version `"$Version`""
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $harnessArgs -Wait -PassThru
        $testExit = $proc.ExitCode
    } else {
        # Child process, not dot-sourced: the harness sets its own strict-mode and
        # error preferences, and its exit code must survive back to the caller.
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $harness -TargetRoot $extractDir -Version $Version
        $testExit = $LASTEXITCODE
    }

    Write-Host ""
    if ($testExit -eq 0) {
        Write-Host "=== Non-regression tests PASSED for v$Version. ===" -ForegroundColor Green
    } elseif ($testExit -eq 1) {
        Write-Host "=== Non-regression tests FAILED for v$Version. ===" -ForegroundColor Red
    } else {
        Write-Host "=== Non-regression tests could not run (exit $testExit). ===" -ForegroundColor Red
    }
    Write-Host ""
    exit $testExit
}
