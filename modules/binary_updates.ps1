###############################################################
# binary_updates.ps1
# Bundled binary versions: check / update / switch for ffmpeg, mediamtx
# and scrcpy, the config + template folder setters and the dev-tree
# tracking (.releaseinclude / .gitignore). Split out of utils.ps1 (S9-1).
# Auto-loaded by scripts_init.ps1.
# ASCII only (no em dashes, no curly quotes, no accents).
###############################################################

# Returns the installed ffmpeg version string (e.g. "7.0.2"), or $null if the
# exe is missing or the output cannot be parsed. Runs "ffmpeg -version" and
# reads the first line ("ffmpeg version 7.0.2-full_build-www.gyan.dev ...").
function Get-FfmpegVersion {
    param([string]$FfmpegPath = $global:ffmpegFilePath)
    if (-not $FfmpegPath -or -not (Test-Path -LiteralPath $FfmpegPath)) { return $null }
    try {
        $out = & $FfmpegPath -version 2>&1
        $first = $out | Select-Object -First 1
        # Gyan builds report "ffmpeg version 9.0.1-essentials_build-www.gyan.dev ...".
        # Extract just the numeric version so it compares equal to the bare
        # X.Y.Z string Get-LatestFfmpegVersion parses from the release asset name.
        if ($first -match 'ffmpeg version\s+(\d+(?:\.\d+){1,2})') { return $Matches[1] }
        if ($first -match 'ffmpeg version\s+(\S+)') { return $Matches[1] }
        return $null
    } catch {
        return $null
    }
}

# Queries the GyanD/codexffmpeg GitHub releases API for the latest available
# build. Returns @{Version; DownloadUrl; AssetName} or $null on network/parse
# failure. Never called automatically (only on operator-triggered "check for
# update") to avoid hitting GitHub on every page load.
function Get-LatestFfmpegVersion {
    try {
        $apiUrl = "https://api.github.com/repos/GyanD/codexffmpeg/releases/latest"
        $headers = @{ 'User-Agent' = 'VR-Headset-Manager' }
        $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -TimeoutSec 15
        $asset = $release.assets | Where-Object { $_.name -like "*essentials_build-www.zip" } | Select-Object -First 1
        if (-not $asset) {
            $asset = $release.assets | Where-Object { $_.name -like "*.zip" } | Select-Object -First 1
        }
        if (-not $asset) { return $null }
        $version = $release.tag_name
        if ($asset.name -match '(\d+\.\d+(\.\d+)?)') { $version = $Matches[1] }
        return @{ Version = $version; DownloadUrl = $asset.browser_download_url; AssetName = $asset.name }
    } catch {
        return $null
    }
}

# Downloads and installs the latest ffmpeg build to a NEW versioned folder
# "<SourcesFolder>\ffmpeg\ffmpeg-<version>\ffmpeg.exe" - the previously installed version's
# folder is left untouched on disk (no in-place upgrade; config.ffmpeg.folder is what selects
# the active one), same convention as Update-MediaMtxBinary/Update-ScrcpyBinary.
# No-ops (Success=true) if that version's folder already exists.
# Shared implementation used by the first-run welcome wizard (Invoke-FfmpegDownload in
# welcome.ps1) and the web UI update endpoint - same GitHub release, same
# BITS-with-WebClient-fallback download, same zip extraction logic.
# Returns @{Success; Version; Folder (relative to SourcesFolder); Error}.
function Update-FfmpegBinary {
    param([string]$SourcesFolder = (Join-Path $global:ScriptPath "sources"))
    try {
        $latest = Get-LatestFfmpegVersion
        if (-not $latest) {
            return @{ Success = $false; Version = $null; Folder = $null; Error = "Could not query latest ffmpeg release from GitHub." }
        }
        $parentFolder = Join-Path $SourcesFolder "ffmpeg"
        $destFolder   = Join-Path $parentFolder ("ffmpeg-{0}" -f $latest.Version)
        $relFolder    = Join-Path "ffmpeg" (Split-Path -Path $destFolder -Leaf)
        $destExe      = Join-Path $destFolder "ffmpeg.exe"

        if (Test-Path -LiteralPath $destExe) {
            return @{ Success = $true; Version = $latest.Version; Folder = $relFolder; Error = $null }
        }

        $zipPath = Join-Path $env:TEMP "vrm_ffmpeg_download.zip"
        $bitsOk = $false
        try {
            $bits = Get-Service -Name BITS -ErrorAction Stop
            if ($bits.Status -eq 'Running' -or $bits.StartType -ne 'Disabled') {
                Start-BitsTransfer -Source $latest.DownloadUrl -Destination $zipPath -Description "Downloading ffmpeg..." -ErrorAction Stop
                $bitsOk = $true
            }
        } catch { }
        if (-not $bitsOk) {
            $wc = [System.Net.WebClient]::new()
            $wc.Headers.Add('User-Agent', 'VR-Headset-Manager')
            $wc.DownloadFile($latest.DownloadUrl, $zipPath)
            $wc.Dispose()
        }

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
        $entry = $zip.Entries | Where-Object { $_.FullName -like "*/bin/ffmpeg.exe" } | Select-Object -First 1
        if (-not $entry) {
            $zip.Dispose()
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
            return @{ Success = $false; Version = $null; Folder = $null; Error = "Could not find bin\ffmpeg.exe in the downloaded archive." }
        }
        if (-not (Test-Path -LiteralPath $destFolder)) {
            New-Item -ItemType Directory -Path $destFolder | Out-Null
        }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destExe, $true)

        # Best-effort: the same gyan.dev zip normally also ships bin/ffprobe.exe.
        # Not every build variant includes it, so a miss here must not fail the
        # ffmpeg update itself - callers that need ffprobe (e.g. the non-regression
        # harness) tolerate its absence.
        try {
            $probeEntry = $zip.Entries | Where-Object { $_.FullName -like "*/bin/ffprobe.exe" } | Select-Object -First 1
            if ($probeEntry) {
                $destProbe = Join-Path $destFolder "ffprobe.exe"
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($probeEntry, $destProbe, $true)
            }
        } catch { }

        $zip.Dispose()
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

        if (-not (Test-Path -LiteralPath $destExe)) {
            return @{ Success = $false; Version = $null; Folder = $null; Error = "Downloaded archive did not contain ffmpeg.exe." }
        }
        $newVersion = Get-FfmpegVersion -FfmpegPath $destExe
        return @{ Success = $true; Version = $newVersion; Folder = $relFolder; Error = $null }
    } catch {
        return @{ Success = $false; Version = $null; Folder = $null; Error = $_.Exception.Message }
    }
}

# Returns the installed mediamtx version string (e.g. "1.17.1"), or $null if
# unparsable. mediamtx binaries are shipped one-per-version-folder (no shared
# in-place upgrade), so the version is read from the folder name itself
# (e.g. "mediamtx_v1.17.1_windows_amd64") rather than by invoking the exe.
function Get-MediaMtxVersion {
    param([string]$MediaMtxFolder = $global:mediamtxFolder)
    if (-not $MediaMtxFolder) { return $null }
    $leaf = Split-Path -Path $MediaMtxFolder -Leaf
    if ($leaf -match 'v(\d+(?:\.\d+){1,2})') { return $Matches[1] }
    return $null
}

# Queries the bluenviron/mediamtx GitHub releases API for the latest available
# Windows amd64 build. Returns @{Version; DownloadUrl; AssetName} or $null on
# network/parse failure. Only called on operator-triggered "check for update".
function Get-LatestMediaMtxVersion {
    try {
        $apiUrl = "https://api.github.com/repos/bluenviron/mediamtx/releases/latest"
        $headers = @{ 'User-Agent' = 'VR-Headset-Manager' }
        $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -TimeoutSec 15
        $asset = $release.assets | Where-Object { $_.name -like "*windows_amd64.zip" } | Select-Object -First 1
        if (-not $asset) { return $null }
        $version = $release.tag_name -replace '^v', ''
        if ($asset.name -match 'v?(\d+(?:\.\d+){1,2})') { $version = $Matches[1] }
        return @{ Version = $version; DownloadUrl = $asset.browser_download_url; AssetName = $asset.name }
    } catch {
        return $null
    }
}

# Downloads and installs the latest mediamtx build to a NEW versioned folder
# "<SourcesFolder>\MediaMTX\mediamtx_v<version>_windows_amd64\" - the existing
# installed version's folder is left untouched on disk (mediamtx has no
# in-place upgrade; config.mediamtx.folder is what selects the active one).
# No-ops (returns Success=true) if that version's folder already exists.
# Returns @{Success; Version; Folder (relative to SourcesFolder); Error}.
function Update-MediaMtxBinary {
    param([string]$SourcesFolder = (Join-Path $global:ScriptPath "sources"))
    try {
        $latest = Get-LatestMediaMtxVersion
        if (-not $latest) {
            return @{ Success = $false; Version = $null; Folder = $null; Error = "Could not query latest mediamtx release from GitHub." }
        }
        $parentFolder = Join-Path $SourcesFolder "MediaMTX"
        $destFolder   = Join-Path $parentFolder ("mediamtx_v{0}_windows_amd64" -f $latest.Version)
        $relFolder    = Join-Path "MediaMTX" (Split-Path -Path $destFolder -Leaf)

        if (Test-Path -LiteralPath (Join-Path $destFolder "mediamtx.exe")) {
            return @{ Success = $true; Version = $latest.Version; Folder = $relFolder; Error = $null }
        }

        $zipPath = Join-Path $env:TEMP "vrm_mediamtx_download.zip"
        $bitsOk = $false
        try {
            $bits = Get-Service -Name BITS -ErrorAction Stop
            if ($bits.Status -eq 'Running' -or $bits.StartType -ne 'Disabled') {
                Start-BitsTransfer -Source $latest.DownloadUrl -Destination $zipPath -Description "Downloading mediamtx..." -ErrorAction Stop
                $bitsOk = $true
            }
        } catch { }
        if (-not $bitsOk) {
            $wc = [System.Net.WebClient]::new()
            $wc.Headers.Add('User-Agent', 'VR-Headset-Manager')
            $wc.DownloadFile($latest.DownloadUrl, $zipPath)
            $wc.Dispose()
        }

        if (-not (Test-Path -LiteralPath $parentFolder)) {
            New-Item -ItemType Directory -Path $parentFolder | Out-Null
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        # destFolder must not exist yet for ExtractToDirectory - guaranteed by the
        # early-return check above.
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destFolder)
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

        if (-not (Test-Path -LiteralPath (Join-Path $destFolder "mediamtx.exe"))) {
            return @{ Success = $false; Version = $null; Folder = $null; Error = "Downloaded archive did not contain mediamtx.exe." }
        }
        return @{ Success = $true; Version = $latest.Version; Folder = $relFolder; Error = $null }
    } catch {
        return @{ Success = $false; Version = $null; Folder = $null; Error = $_.Exception.Message }
    }
}

# Enumerates all installed version folders of a bundled binary under
# "<SourcesFolder>\<ParentFolder>\" (Update-*Binary never deletes an old version folder on
# update, so multiple can coexist). Shared body for Get-MediaMtxInstalledVersions,
# Get-ScrcpyInstalledVersions and Get-FfmpegInstalledVersions - only the parent folder name,
# exe file name, and version regex differ between binaries.
# -VersionPattern must contain exactly one capture group for the version string (matched
# against the folder name). Returns [PSCustomObject[]] of @{Version; RelativeFolder; IsActive},
# sorted by version descending. Folders without a parsable version or without the expected exe
# are skipped.
function Get-InstalledBinaryVersions {
    param(
        [Parameter(Mandatory = $true)][string]$ParentFolder,
        [Parameter(Mandatory = $true)][string]$ExeName,
        [Parameter(Mandatory = $true)][string]$VersionPattern,
        [string]$ActiveFolder,
        [string]$SourcesFolder = (Join-Path $global:ScriptPath "sources")
    )
    $parentPath = Join-Path $SourcesFolder $ParentFolder
    if (-not (Test-Path -LiteralPath $parentPath)) { return @() }
    $results = @()
    Get-ChildItem -LiteralPath $parentPath -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not (Test-Path -LiteralPath (Join-Path $_.FullName $ExeName))) { return }
        if ($_.Name -notmatch $VersionPattern) { return }
        $relFolder = Join-Path $ParentFolder $_.Name
        $isActive = $ActiveFolder -and ((Split-Path -Path $ActiveFolder -Leaf) -eq $_.Name)
        $results += [PSCustomObject]@{ Version = $Matches[1]; RelativeFolder = $relFolder; IsActive = [bool]$isActive }
    }
    return @($results | Sort-Object -Property { [version]$_.Version } -Descending)
}

# Enumerates all installed mediamtx version folders under "<SourcesFolder>\MediaMTX\".
# Thin wrapper over Get-InstalledBinaryVersions - see that function for details.
function Get-MediaMtxInstalledVersions {
    param([string]$SourcesFolder = (Join-Path $global:ScriptPath "sources"))
    return Get-InstalledBinaryVersions -ParentFolder "MediaMTX" -ExeName "mediamtx.exe" `
        -VersionPattern 'v(\d+(?:\.\d+){1,2})' -ActiveFolder $global:mediamtxFolder -SourcesFolder $SourcesFolder
}

# Reads templates\config\config.json and sets one or more dotted-path values (e.g.
# @{ 'mediamtx.folder' = 'MediaMTX\mediamtx_v1.21.0_windows_amd64' }), writing back via
# Write-FileWithoutBom. Used to keep the fresh-install template pointed at the latest bundled
# binary version whenever a real update (not a rollback) is applied - see Set-BinaryFolderConfig.
# Missing intermediate objects along a dotted path are created. Throws on read/parse/write
# failure - callers should catch and log, since template sync is a nice-to-have and should never
# fail the underlying config.json write it accompanies.
function Set-ConfigTemplateFields {
    param([Parameter(Mandatory = $true)][hashtable]$Fields)
    $tplFile = Join-Path $global:ScriptPath "templates\config\config.json"
    $lock = Enter-VqaLock -TimeoutMs 5000
    try {
        $raw = Get-Content -LiteralPath $tplFile -Raw -Encoding UTF8
        $tpl = $raw | ConvertFrom-Json
        if ($null -eq $tpl) { throw "templates\config\config.json is empty or invalid" }
        foreach ($path in $Fields.Keys) {
            $parts = $path -split '\.'
            $node = $tpl
            for ($i = 0; $i -lt $parts.Count - 1; $i++) {
                if (-not $node.($parts[$i])) {
                    $node | Add-Member -NotePropertyName $parts[$i] -NotePropertyValue ([PSCustomObject]@{}) -Force
                }
                $node = $node.($parts[$i])
            }
            $leaf = $parts[-1]
            if ($node.PSObject.Properties.Name -contains $leaf) {
                $node.$leaf = $Fields[$path]
            } else {
                $node | Add-Member -NotePropertyName $leaf -NotePropertyValue $Fields[$path] -Force
            }
        }
        Write-ConfigJson -Object $tpl -Path $tplFile -Depth 20
    } finally {
        if ($lock) { Exit-VqaLock -Stream $lock }
    }
}

# Persists $RelativeFolder to every dotted config path in -ConfigPaths (e.g.
# @('mediamtx.folder'), or @('scrcpy.folder','ADB.folder') for scrcpy's bundled adb.exe) inside
# config.json, and re-runs Get-Config so the corresponding $global: binary path variables pick
# up the new binary immediately - same refresh pattern used by /api/config/save. Shared body for
# Set-MediaMtxFolderConfig, Set-ScrcpyAdbFolderConfig and Set-FfmpegFolderConfig.
# When -UpdateTemplate is passed, also mirrors the same paths into
# templates\config\config.json via Set-ConfigTemplateFields (used for real GitHub updates, so
# fresh installs default to the latest known-good version) - failures there are logged as
# WARNING and do not fail the call, since the live config.json write already succeeded.
# -UpdateTemplate is intentionally omitted for version-switch/rollback callers: rolling back to
# an older already-installed version is a per-instance choice, not a new baseline.
function Set-BinaryFolderConfig {
    param(
        [Parameter(Mandatory = $true)][string[]]$ConfigPaths,
        [Parameter(Mandatory = $true)][string]$RelativeFolder,
        [switch]$UpdateTemplate
    )
    $cfgFile = Join-Path $global:ScriptPath "config\config.json"
    # Read-modify-write under the config lock (re-entrant: the update endpoints already hold it).
    $lock = Enter-VqaLock -TimeoutMs 5000
    try {
        $cfg = Read-ConfigJson -ConfigFilePath $cfgFile -NonInteractive
        if ($null -eq $cfg) { throw "config\config.json could not be read" }
        foreach ($path in $ConfigPaths) {
            $parts = $path -split '\.'
            $node = $cfg
            for ($i = 0; $i -lt $parts.Count - 1; $i++) {
                if (-not $node.($parts[$i])) {
                    $node | Add-Member -NotePropertyName $parts[$i] -NotePropertyValue ([PSCustomObject]@{}) -Force
                }
                $node = $node.($parts[$i])
            }
            $leaf = $parts[-1]
            if ($node.PSObject.Properties.Name -contains $leaf) {
                $node.$leaf = $RelativeFolder
            } else {
                $node | Add-Member -NotePropertyName $leaf -NotePropertyValue $RelativeFolder -Force
            }
        }
        Write-ConfigJson -Object $cfg -Path $cfgFile -Depth 20
    } finally {
        if ($lock) { Exit-VqaLock -Stream $lock }
    }
    $null = Get-Config -ConfigFilePath $cfgFile

    # The active binary folder changed: drop the startup unblock marker (main.ps1) so the
    # next start runs Unblock-File over the new folder too.
    Remove-Item -LiteralPath (Join-Path $global:ScriptPath 'data\unblock.marker') -Force -ErrorAction SilentlyContinue

    if ($UpdateTemplate) {
        try {
            $fields = @{}
            foreach ($path in $ConfigPaths) { $fields[$path] = $RelativeFolder }
            Set-ConfigTemplateFields -Fields $fields
        } catch {
            Write-Log ("Set-BinaryFolderConfig: failed to sync templates\config\config.json: " + $_.Exception.Message) -Level WARNING
        }
    }
}

# Persists a new mediamtx.folder value to config.json (path relative to
# sources\, e.g. "MediaMTX\mediamtx_v1.18.0_windows_amd64") and re-runs
# Get-Config so $global:mediamtxFolder / $global:mediamtxFilePath pick up the
# new binary immediately - same refresh pattern used by /api/config/save.
# Thin wrapper over Set-BinaryFolderConfig - see that function for -UpdateTemplate details.
function Set-MediaMtxFolderConfig {
    param([Parameter(Mandatory = $true)][string]$RelativeFolder, [switch]$UpdateTemplate)
    Set-BinaryFolderConfig -ConfigPaths @('mediamtx.folder') -RelativeFolder $RelativeFolder -UpdateTemplate:$UpdateTemplate
}

# Returns the installed scrcpy version string (e.g. "3.3.4"), or $null if
# unparsable. Like mediamtx, scrcpy is shipped one folder per version, so the
# version is read from the folder name (e.g. "scrcpy-win64-v3.3.4_patchedNoFlickering")
# rather than by invoking the exe.
function Get-ScrcpyVersion {
    param([string]$ScrcpyFolder = $global:scrcpyFolder)
    if (-not $ScrcpyFolder) { return $null }
    $leaf = Split-Path -Path $ScrcpyFolder -Leaf
    if ($leaf -match 'v(\d+(?:\.\d+){1,2})') { return $Matches[1] }
    return $null
}

# Queries the official Genymobile/scrcpy GitHub releases API for the latest
# available Windows 64-bit build. Returns @{Version; DownloadUrl; AssetName}
# or $null on network/parse failure. Only called on operator-triggered
# "check for update". NOTE: this is the STOCK scrcpy build, not the
# "patchedNoFlickering" variant this project currently ships - there is no
# public source for that patch, so updating replaces it with the official build.
function Get-LatestScrcpyVersion {
    try {
        $apiUrl = "https://api.github.com/repos/Genymobile/scrcpy/releases/latest"
        $headers = @{ 'User-Agent' = 'VR-Headset-Manager' }
        $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -TimeoutSec 15
        $asset = $release.assets | Where-Object { $_.name -like "*win64*.zip" } | Select-Object -First 1
        if (-not $asset) { return $null }
        $version = $release.tag_name -replace '^v', ''
        if ($asset.name -match 'v?(\d+(?:\.\d+){1,2})') { $version = $Matches[1] }
        return @{ Version = $version; DownloadUrl = $asset.browser_download_url; AssetName = $asset.name }
    } catch {
        return $null
    }
}

# Downloads and installs the latest scrcpy build (which also bundles adb.exe)
# to a NEW folder "<SourcesFolder>\scrcpy\scrcpy-win64-v<version>\". As part of
# consolidating all scrcpy installs under one root, the CURRENTLY active
# folder (config.scrcpy.folder, wherever it currently lives - e.g. a legacy
# top-level "sources\scrcpy-win64-v3.3.4_patchedNoFlickering\") is moved
# (not copied - content preserved, nothing deleted) into "<SourcesFolder>\scrcpy\"
# too, if it is not already there. Migration is best-effort and does not fail
# the update if it errors, since the newly downloaded version is already usable.
# Returns @{Success; Version; Folder (relative to SourcesFolder); Error}.
function Update-ScrcpyBinary {
    param([string]$SourcesFolder = (Join-Path $global:ScriptPath "sources"))
    try {
        $latest = Get-LatestScrcpyVersion
        if (-not $latest) {
            return @{ Success = $false; Version = $null; Folder = $null; Error = "Could not query latest scrcpy release from GitHub." }
        }
        $parentFolder = Join-Path $SourcesFolder "scrcpy"
        $destFolder   = Join-Path $parentFolder ("scrcpy-win64-v{0}" -f $latest.Version)
        $relFolder    = Join-Path "scrcpy" (Split-Path -Path $destFolder -Leaf)

        if (-not (Test-Path -LiteralPath (Join-Path $destFolder "scrcpy.exe"))) {
            $zipPath = Join-Path $env:TEMP "vrm_scrcpy_download.zip"
            $bitsOk = $false
            try {
                $bits = Get-Service -Name BITS -ErrorAction Stop
                if ($bits.Status -eq 'Running' -or $bits.StartType -ne 'Disabled') {
                    Start-BitsTransfer -Source $latest.DownloadUrl -Destination $zipPath -Description "Downloading scrcpy..." -ErrorAction Stop
                    $bitsOk = $true
                }
            } catch { }
            if (-not $bitsOk) {
                $wc = [System.Net.WebClient]::new()
                $wc.Headers.Add('User-Agent', 'VR-Headset-Manager')
                $wc.DownloadFile($latest.DownloadUrl, $zipPath)
                $wc.Dispose()
            }

            if (-not (Test-Path -LiteralPath $parentFolder)) {
                New-Item -ItemType Directory -Path $parentFolder | Out-Null
            }
            if (Test-Path -LiteralPath $destFolder) {
                Remove-Item -LiteralPath $destFolder -Recurse -Force -ErrorAction SilentlyContinue
            }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destFolder)
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

            # Some releases (seen with v5.0.1) wrap everything in one top-level folder inside the
            # zip; flatten it so scrcpy.exe sits directly in $destFolder like every other version.
            if (-not (Test-Path -LiteralPath (Join-Path $destFolder "scrcpy.exe"))) {
                $inner = @(Get-ChildItem -LiteralPath $destFolder -Directory)
                if ($inner.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $inner[0].FullName "scrcpy.exe"))) {
                    foreach ($item in @(Get-ChildItem -LiteralPath $inner[0].FullName -Force)) {
                        Move-Item -LiteralPath $item.FullName -Destination $destFolder -Force
                    }
                    Remove-Item -LiteralPath $inner[0].FullName -Recurse -Force -ErrorAction SilentlyContinue
                }
            }

            if (-not (Test-Path -LiteralPath (Join-Path $destFolder "scrcpy.exe"))) {
                return @{ Success = $false; Version = $null; Folder = $null; Error = "Downloaded archive did not contain scrcpy.exe." }
            }
        }

        # Consolidate: move the currently-active scrcpy folder into sources\scrcpy\
        # if it lives elsewhere (e.g. a legacy top-level install). Best-effort.
        try {
            $currentFolder = $global:scrcpyFolder
            if ($currentFolder -and (Test-Path -LiteralPath $currentFolder -PathType Container)) {
                $currentParent = Split-Path -Path $currentFolder -Parent
                if ($currentParent -ne $parentFolder) {
                    $leaf = Split-Path -Path $currentFolder -Leaf
                    $migratedPath = Join-Path $parentFolder $leaf
                    if (-not (Test-Path -LiteralPath $migratedPath)) {
                        if (-not (Test-Path -LiteralPath $parentFolder)) {
                            New-Item -ItemType Directory -Path $parentFolder | Out-Null
                        }
                        Move-Item -LiteralPath $currentFolder -Destination $migratedPath -Force
                    }
                }
            }
        } catch { }

        return @{ Success = $true; Version = $latest.Version; Folder = $relFolder; Error = $null }
    } catch {
        return @{ Success = $false; Version = $null; Folder = $null; Error = $_.Exception.Message }
    }
}

# Enumerates all installed scrcpy version folders under "<SourcesFolder>\scrcpy\".
# Thin wrapper over Get-InstalledBinaryVersions - see that function for details.
function Get-ScrcpyInstalledVersions {
    param([string]$SourcesFolder = (Join-Path $global:ScriptPath "sources"))
    return Get-InstalledBinaryVersions -ParentFolder "scrcpy" -ExeName "scrcpy.exe" `
        -VersionPattern 'v(\d+(?:\.\d+){1,2})' -ActiveFolder $global:scrcpyFolder -SourcesFolder $SourcesFolder
}

# Persists a new folder value to BOTH config.scrcpy.folder and config.ADB.folder
# (the scrcpy release bundles adb.exe, so they always point at the same folder -
# see templates\config\config.json where both keys already share one value) and
# re-runs Get-Config so $global:scrcpyFolder/$global:scrcpyFilePath and
# $global:adbFolder/$global:adbPath all pick up the new binaries immediately.
# Thin wrapper over Set-BinaryFolderConfig - see that function for -UpdateTemplate details.
function Set-ScrcpyAdbFolderConfig {
    param([Parameter(Mandatory = $true)][string]$RelativeFolder, [switch]$UpdateTemplate)
    Set-BinaryFolderConfig -ConfigPaths @('scrcpy.folder', 'ADB.folder') -RelativeFolder $RelativeFolder -UpdateTemplate:$UpdateTemplate
}

# Enumerates all installed ffmpeg version folders under "<SourcesFolder>\ffmpeg\".
# Thin wrapper over Get-InstalledBinaryVersions - see that function for details.
function Get-FfmpegInstalledVersions {
    param([string]$SourcesFolder = (Join-Path $global:ScriptPath "sources"))
    return Get-InstalledBinaryVersions -ParentFolder "ffmpeg" -ExeName "ffmpeg.exe" `
        -VersionPattern 'ffmpeg-(\d+(?:\.\d+){1,2})' -ActiveFolder $global:ffmpegFolder -SourcesFolder $SourcesFolder
}

# Persists a new ffmpeg.folder value to config.json (path relative to sources\, e.g.
# "ffmpeg\ffmpeg-9.0.1") and re-runs Get-Config so $global:ffmpegFilePath picks up the new
# binary immediately. Thin wrapper over Set-BinaryFolderConfig - see that function for
# -UpdateTemplate details.
function Set-FfmpegFolderConfig {
    param([Parameter(Mandatory = $true)][string]$RelativeFolder, [switch]$UpdateTemplate)
    Set-BinaryFolderConfig -ConfigPaths @('ffmpeg.folder') -RelativeFolder $RelativeFolder -UpdateTemplate:$UpdateTemplate
}

# Returns $true when running from the development tree. version.txt holds the literal
# "DEVELOPPMENT-VERSION" there; a released build carries its real version number (the release
# zip substitutes a synthetic version.txt), and a missing file counts as "not dev".
# Used to gate dev-only housekeeping (template / .releaseinclude / .gitignore sync after a
# binary update) that must never run on a production install.
# Example: if (Test-DevVersion) { ... }
function Test-DevVersion {
    try {
        $versionFile = Join-Path $global:ScriptPath 'version.txt'
        if (-not (Test-Path -LiteralPath $versionFile -PathType Leaf)) { return $false }
        $raw = Get-Content -LiteralPath $versionFile -Raw -Encoding UTF8
        return ($null -ne $raw -and $raw.Trim() -eq 'DEVELOPPMENT-VERSION')
    } catch {
        return $false
    }
}

# After a REAL binary update (not a rollback), keeps the dev tree's packaging files in step with
# the newly installed version. Dev version only - returns $false and touches nothing otherwise.
#   scripts\.releaseinclude : scrcpy / mediamtx -> the /sources/<parent>/<old>/ line is replaced by
#                             the new folder; ffmpeg is NOT shipped, so its line (and the comment
#                             block directly above it) is removed.
#   .gitignore              : scrcpy / mediamtx -> a managed block ignoring every version under
#                             sources\<parent>\ except the new one; ffmpeg -> nothing to do, the
#                             existing "/sources/ffmpeg*" rule already ignores any version.
#   git index               : scrcpy / mediamtx -> every older folder or zip under
#                             sources\<parent>\ is untracked (git rm --cached, kept on disk).
# templates\config\config.json is handled by Set-BinaryFolderConfig -UpdateTemplate.
# Each file is handled independently; a failure is logged as WARNING and never throws, because
# the download and config.json write it follows already succeeded.
# Returns @{ Dev; ReleaseInclude; GitIgnore } (booleans: file was changed) and Untracked
# (number of older version folders/zips untracked).
# Example: Sync-DevBinaryTracking -Binary scrcpy -RelativeFolder 'scrcpy\scrcpy-win64-v4.2'
function Sync-DevBinaryTracking {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg')][string]$Binary,
        [Parameter(Mandatory = $true)][string]$RelativeFolder
    )
    $out = @{ Dev = $false; ReleaseInclude = $false; GitIgnore = $false; Untracked = 0 }
    if (-not (Test-DevVersion)) { return $out }
    $out.Dev = $true

    $spec = @{
        scrcpy   = @{ Parent = 'scrcpy';   InRelease = $true }
        mediamtx = @{ Parent = 'MediaMTX'; InRelease = $true }
        ffmpeg   = @{ Parent = 'ffmpeg';   InRelease = $false }
    }[$Binary]
    $leaf = Split-Path -Path $RelativeFolder -Leaf
    $parentEsc = [regex]::Escape($spec.Parent)

    # Splits text into lines (remembering the line ending and the trailing newline) so a file is
    # rewritten the way it was found.
    $readLines = {
        param($file)
        $raw = Get-Content -LiteralPath $file -Raw -Encoding UTF8
        $eol = if ($raw -match "`r`n") { "`r`n" } else { "`n" }
        $hadTrailing = $raw.EndsWith("`n")
        $lines = [System.Collections.Generic.List[string]]::new()
        foreach ($l in ($raw -split "\r?\n")) { $lines.Add($l) }
        if ($hadTrailing -and $lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }
        return @{ Lines = $lines; Eol = $eol; Trailing = $hadTrailing }
    }
    $writeLines = {
        param($file, $doc)
        $text = ($doc.Lines -join $doc.Eol)
        if ($doc.Trailing) { $text += $doc.Eol }
        $text | Write-FileWithoutBom -Path $file
    }

    # --- scripts\.releaseinclude ---
    try {
        $file = Join-Path $global:ScriptPath 'scripts\.releaseinclude'
        if (Test-Path -LiteralPath $file -PathType Leaf) {
            $doc = & $readLines $file
            $lines = $doc.Lines
            $before = $lines -join "`n"
            $pattern = '^\s*/sources/' + $parentEsc + '/'

            if ($spec.InRelease) {
                $newLine = "/sources/{0}/{1}/" -f $spec.Parent, $leaf
                $first = -1
                for ($i = $lines.Count - 1; $i -ge 0; $i--) {
                    if ($lines[$i] -imatch $pattern) {
                        if ($first -ge 0) { $lines.RemoveAt($first) }
                        $first = $i
                    }
                }
                if ($first -ge 0) {
                    $lines[$first] = $newLine
                } else {
                    $last = -1
                    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -imatch '^\s*/sources/') { $last = $i } }
                    if ($last -ge 0) { $lines.Insert($last + 1, $newLine) } else { $lines.Add($newLine) }
                }
            } else {
                for ($i = $lines.Count - 1; $i -ge 0; $i--) {
                    if ($lines[$i] -imatch $pattern) {
                        $lines.RemoveAt($i)
                        # drop the comment lines that sat directly above it
                        while ($i -gt 0 -and $lines[$i - 1] -match '^\s*#') { $lines.RemoveAt($i - 1); $i-- }
                    }
                }
            }
            if (($lines -join "`n") -ne $before) {
                & $writeLines $file $doc
                $out.ReleaseInclude = $true
                Write-Log ("Sync-DevBinaryTracking: updated scripts\.releaseinclude for {0} ({1})" -f $Binary, $leaf) -Level INFO
            }
        }
    } catch {
        Write-Log ("Sync-DevBinaryTracking: .releaseinclude not updated: " + $_.Exception.Message) -Level WARNING
    }

    # --- .gitignore (ffmpeg is already covered by "/sources/ffmpeg*") ---
    if ($spec.InRelease) {
        try {
            $file = Join-Path $global:ScriptPath '.gitignore'
            if (Test-Path -LiteralPath $file -PathType Leaf) {
                $doc = & $readLines $file
                $lines = $doc.Lines
                $before = $lines -join "`n"
                $begin = "# BEGIN vrhm-managed $Binary (Sync-DevBinaryTracking)"
                $end   = "# END vrhm-managed $Binary"
                $block = @(
                    $begin,
                    "# only the active version is tracked; older folders under sources are ignored",
                    ("/sources/{0}/*" -f $spec.Parent),
                    ("!/sources/{0}/{1}/" -f $spec.Parent, $leaf),
                    $end
                )
                $s = $lines.IndexOf($begin)
                $e = if ($s -ge 0) { $lines.IndexOf($end) } else { -1 }
                if ($s -ge 0 -and $e -gt $s) {
                    $lines.RemoveRange($s, $e - $s + 1)
                    $lines.InsertRange($s, [string[]]$block)
                } else {
                    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -ne '') { $lines.Add('') }
                    $lines.AddRange([string[]]$block)
                    $doc.Trailing = $true
                }
                if (($lines -join "`n") -ne $before) {
                    & $writeLines $file $doc
                    $out.GitIgnore = $true
                    Write-Log ("Sync-DevBinaryTracking: updated .gitignore for {0} ({1})" -f $Binary, $leaf) -Level INFO
                }
            }
        } catch {
            Write-Log ("Sync-DevBinaryTracking: .gitignore not updated: " + $_.Exception.Message) -Level WARNING
        }

        # --- untrack the older versions: .gitignore does not untrack files that are already
        # committed, so every old folder stayed in Git (50-100 MB each). git rm --cached keeps
        # them on disk; the deletion is staged for the next commit.
        try {
            $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($git -and (Test-Path -LiteralPath (Join-Path $global:ScriptPath '.git'))) {
                $prefix  = "sources/{0}/" -f $spec.Parent
                $tracked = @(& $git.Source -C $global:ScriptPath ls-files -- $prefix 2>$null)
                $stale   = @($tracked | Where-Object { $_ -and $_.StartsWith($prefix) } |
                    ForEach-Object { ($_.Substring($prefix.Length) -split '/')[0] } |
                    Where-Object { $_ -and $_ -ne $leaf } | Sort-Object -Unique)
                foreach ($name in $stale) {
                    & $git.Source -C $global:ScriptPath rm -r --cached --quiet -- ($prefix + $name) 2>$null | Out-Null
                    if ($LASTEXITCODE -eq 0) { $out.Untracked++ }
                }
                if ($out.Untracked -gt 0) {
                    Write-Log ("Sync-DevBinaryTracking: untracked {0} older {1} item(s) under {2} (kept on disk, commit to apply)" -f $out.Untracked, $Binary, $prefix) -Level INFO
                }
            }
        } catch {
            Write-Log ("Sync-DevBinaryTracking: older versions not untracked: " + $_.Exception.Message) -Level WARNING
        }
    }
    return $out
}

# Console recovery for ONE missing program binary at startup (S8-7). Offers [1] download the
# latest (default), [2] select the path of an existing copy, [3] stop. -Binary is the DOWNLOAD
# unit: scrcpy (also supplies adb.exe), mediamtx, ffmpeg, or sqlite (no download source, only
# [2] and [3]). A selected folder (or exe) is COPIED into sources\<parent>\<name>\ unless it is
# already under sources\, so the config keeps a relative path like a download does. The config
# is updated with Set-*FolderConfig (never -UpdateTemplate). Console only: the caller must have
# checked that input is not redirected. Returns @{Ok;Action('download'|'path'|'stop');Folder;Error}.
# Example: $r = Resolve-MissingBinary -Binary scrcpy
function Resolve-MissingBinary {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg', 'sqlite')][string]$Binary
    )
    $sources = Join-Path $global:ScriptPath 'sources'
    $spec = switch ($Binary) {
        'scrcpy'   { @{ Parent = 'scrcpy';   Required = @('scrcpy.exe', 'adb.exe');                                  ConfigPaths = @('scrcpy.folder', 'ADB.folder'); Download = $true } }
        'mediamtx' { @{ Parent = 'MediaMTX'; Required = @('mediamtx.exe');                                          ConfigPaths = @('mediamtx.folder');             Download = $true } }
        'ffmpeg'   { @{ Parent = 'ffmpeg';   Required = @('ffmpeg.exe');                                            ConfigPaths = @('ffmpeg.folder');               Download = $true } }
        'sqlite'   { @{ Parent = 'sqlite';   Required = @('System.Data.SQLite.dll', 'x64\SQLite.Interop.dll');      ConfigPaths = @('database.folder');             Download = $false } }
    }

    while ($true) {
        Write-Host ""
        Write-Host (" " + ((Get-MessageString -Key 'Binaries.MissingTitle') -f $Binary)) -ForegroundColor Yellow
        if ($spec.Download) { Write-Host (" " + (Get-MessageString -Key 'Binaries.OptDownload')) }
        Write-Host (" " + (Get-MessageString -Key 'Binaries.OptPath'))
        Write-Host (" " + (Get-MessageString -Key 'Binaries.OptStop'))
        $choice = (Read-Host (" " + (Get-MessageString -Key 'Binaries.Choice'))).Trim()
        if ($choice -eq '' -and $spec.Download) { $choice = '1' }

        if ($choice -eq '3') {
            return @{ Ok = $false; Action = 'stop'; Folder = $null; Error = $null }
        }

        if ($choice -eq '1') {
            if (-not $spec.Download) {
                Write-Host (" " + ((Get-MessageString -Key 'Binaries.NoDownload') -f $Binary)) -ForegroundColor Red
                continue
            }
            Write-Host (" " + ((Get-MessageString -Key 'Binaries.Downloading') -f $Binary))
            # A release installs the version it was built with (release.json "binaries");
            # only a dev tree (no manifest) falls back to the latest GitHub release.
            $res = Install-ReleaseOrLatestBinary -Binary $Binary -SourcesFolder $sources
            if (-not $res -or -not $res.Success) {
                $why = if ($res -and $res.Error) { $res.Error } else { 'unknown error' }
                Write-Host (" " + ((Get-MessageString -Key 'Binaries.DownloadFailed') -f $why)) -ForegroundColor Red
                Write-Log "Resolve-MissingBinary: download of $Binary failed: $why" -Level WARNING
                continue
            }
            try {
                Set-BinaryFolderConfig -ConfigPaths $spec.ConfigPaths -RelativeFolder $res.Folder
            } catch {
                Write-Host (" " + ((Get-MessageString -Key 'Binaries.DownloadFailed') -f $_.Exception.Message)) -ForegroundColor Red
                continue
            }
            Write-Host (" " + ((Get-MessageString -Key 'Binaries.DownloadOk') -f $Binary, $res.Version, $res.Folder)) -ForegroundColor Green
            Write-Log "Resolve-MissingBinary: $Binary $($res.Version) downloaded to $($res.Folder)" -Level INFO
            return @{ Ok = $true; Action = 'download'; Folder = $res.Folder; Error = $null }
        }

        if ($choice -eq '2') {
            $typed = (Read-Host (" " + ((Get-MessageString -Key 'Binaries.AskPath') -f $Binary))).Trim().Trim('"')
            if (-not $typed -or -not (Test-Path -LiteralPath $typed)) {
                Write-Host (" " + ((Get-MessageString -Key 'Binaries.PathInvalid') -f $spec.Required[0])) -ForegroundColor Red
                continue
            }
            $dir = if (Test-Path -LiteralPath $typed -PathType Leaf) { Split-Path -LiteralPath $typed -Parent } else { $typed }
            # An exe/dll chosen inside x64\ (SQLite.Interop.dll): the version folder is one level up.
            if ($Binary -eq 'sqlite' -and (Split-Path -Leaf $dir) -ieq 'x64') { $dir = Split-Path -LiteralPath $dir -Parent }
            $dir = (Get-Item -LiteralPath $dir).FullName.TrimEnd('\')
            $absent = @($spec.Required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dir $_)) })
            if ($absent.Count -gt 0) {
                Write-Host (" " + ((Get-MessageString -Key 'Binaries.PathInvalid') -f ($absent -join ', '))) -ForegroundColor Red
                continue
            }

            # Already under sources\: use as is. Otherwise copy it in, same layout as a download.
            $sourcesFull = (Get-Item -LiteralPath $sources).FullName.TrimEnd('\') + '\'
            if (($dir + '\').StartsWith($sourcesFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                $target = $dir
            } else {
                $target = Join-Path (Join-Path $sources $spec.Parent) (Split-Path -Leaf $dir)
                if (-not (Test-Path -LiteralPath $target)) {
                    try {
                        New-Item -ItemType Directory -Path (Split-Path -LiteralPath $target -Parent) -Force | Out-Null
                        Copy-Item -LiteralPath $dir -Destination $target -Recurse -Force -ErrorAction Stop
                    } catch {
                        Write-Host (" " + ((Get-MessageString -Key 'Binaries.CopyFailed') -f $_.Exception.Message)) -ForegroundColor Red
                        continue
                    }
                    Write-Host (" " + ((Get-MessageString -Key 'Binaries.Copied') -f $target)) -ForegroundColor Green
                }
            }
            $rel = $target.Substring($sourcesFull.Length)
            try {
                Set-BinaryFolderConfig -ConfigPaths $spec.ConfigPaths -RelativeFolder $rel
            } catch {
                Write-Host (" " + ((Get-MessageString -Key 'Binaries.CopyFailed') -f $_.Exception.Message)) -ForegroundColor Red
                continue
            }
            Write-Log "Resolve-MissingBinary: $Binary set to $rel (operator-selected path)" -Level INFO
            return @{ Ok = $true; Action = 'path'; Folder = $rel; Error = $null }
        }
    }
}


###############################################################
# Release-pinned binaries (net install / full install, ADR-0058)
# A release records in release.json "binaries" the exact scrcpy, MediaMTX and ffmpeg it was
# built and tested with: version, folder (relative to sources\), the official download URL,
# the SHA-256 of that download and the SHA-256 of the main files inside it. A NET release zip
# ships none of the three; the app downloads exactly those builds (Install-ReleaseBinaries at
# startup, Invoke-AppUpgradeSteps after an update, the first-run wizard and the missing-binary
# prompt). A FULL release zip ships them. The "update to latest" buttons of the config page
# keep using the Update-*Binary functions above.
###############################################################

# The three pinned programs: parent folder under sources\, the files that must exist in a
# working folder, the config keys that select it and the GitHub repository of the official build.
function Get-ReleaseBinarySpec {
    param([Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg')][string]$Binary)
    switch ($Binary) {
        'scrcpy'   { return @{ Name = 'scrcpy';   Parent = 'scrcpy';   Required = @('scrcpy.exe', 'adb.exe'); ConfigPaths = @('scrcpy.folder', 'ADB.folder'); Repo = 'Genymobile/scrcpy' } }
        'mediamtx' { return @{ Name = 'mediamtx'; Parent = 'MediaMTX'; Required = @('mediamtx.exe');           ConfigPaths = @('mediamtx.folder');             Repo = 'bluenviron/mediamtx' } }
        'ffmpeg'   { return @{ Name = 'ffmpeg';   Parent = 'ffmpeg';   Required = @('ffmpeg.exe');             ConfigPaths = @('ffmpeg.folder');               Repo = 'GyanD/codexffmpeg' } }
    }
}

# Pure. Official download of one version: @{Version;Folder;Url;Asset} from a folder value of the
# config template (e.g. 'scrcpy\scrcpy-win64-v5.1'), or $null when the folder name carries no version.
# Example: Get-ReleaseBinaryDownload -Binary ffmpeg -Folder 'ffmpeg\ffmpeg-9.1'
function Get-ReleaseBinaryDownload {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg')][string]$Binary,
        [Parameter(Mandatory = $true)][string]$Folder
    )
    $leaf = Split-Path -Path ($Folder -replace '/', '\') -Leaf
    switch ($Binary) {
        'scrcpy' {
            if ($leaf -notmatch '^scrcpy-win64-v(\d+(?:\.\d+){1,2})$') { return $null }
            $v = $Matches[1]; $asset = "scrcpy-win64-v$v.zip"
            return @{ Version = $v; Folder = "scrcpy\$leaf"; Asset = $asset; Url = "https://github.com/Genymobile/scrcpy/releases/download/v$v/$asset" }
        }
        'mediamtx' {
            if ($leaf -notmatch '^mediamtx_v(\d+(?:\.\d+){1,2})_windows_amd64$') { return $null }
            $v = $Matches[1]; $asset = "mediamtx_v$($v)_windows_amd64.zip"
            return @{ Version = $v; Folder = "MediaMTX\$leaf"; Asset = $asset; Url = "https://github.com/bluenviron/mediamtx/releases/download/v$v/$asset" }
        }
        'ffmpeg' {
            if ($leaf -notmatch '^ffmpeg-(\d+(?:\.\d+){1,2})$') { return $null }
            $v = $Matches[1]; $asset = "ffmpeg-$v-essentials_build.zip"
            return @{ Version = $v; Folder = "ffmpeg\$leaf"; Asset = $asset; Url = "https://github.com/GyanD/codexffmpeg/releases/download/$v/$asset" }
        }
    }
}

# The "binaries" block of the release.json at the install root: hashtable name -> pin object
# (version, folder, url, asset, sha256, size, files), or $null in a dev tree / older release
# without the block. Never throws.
# Example: $pins = Get-ReleaseBinaryPins; if ($pins) { $pins['scrcpy'].version }
function Get-ReleaseBinaryPins {
    param([string]$Root = $global:ScriptPath)
    try {
        if ([string]::IsNullOrWhiteSpace($Root)) { return $null }
        $path = Join-Path $Root 'release.json'
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
        $m = (Get-Content -LiteralPath $path -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
        if ($null -eq $m -or -not $m.PSObject.Properties['binaries'] -or $null -eq $m.binaries) { return $null }
        $out = @{}
        foreach ($name in @('scrcpy', 'mediamtx', 'ffmpeg')) {
            $p = $m.binaries.PSObject.Properties[$name]
            if ($null -eq $p -or $null -eq $p.Value) { continue }
            $pin = $p.Value
            if (-not $pin.folder -or -not $pin.url -or -not $pin.sha256) { continue }
            $out[$name] = $pin
        }
        if ($out.Count -eq 0) { return $null }
        return $out
    } catch { return $null }
}

# SHA-256 of a file, lowercase hex, or '' when unreadable.
function Get-BinaryFileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $s = [System.Security.Cryptography.SHA256]::Create()
        $fs = [System.IO.File]::OpenRead($Path)
        try { return (($s.ComputeHash($fs) | ForEach-Object { $_.ToString('x2') }) -join '') }
        finally { $fs.Dispose(); $s.Dispose() }
    } catch { return '' }
}

# Downloads -Url to -OutFile (BITS when the service is not disabled, else WebClient, TLS 1.2).
# Returns @{Ok;Error}; never throws.
function Save-BinaryDownloadFile {
    param([Parameter(Mandatory = $true)][string]$Url, [Parameter(Mandatory = $true)][string]$OutFile, [string]$Description = 'Downloading...')
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue }
        $bitsOk = $false
        try {
            $bits = Get-Service -Name BITS -ErrorAction Stop
            if ($bits.Status -eq 'Running' -or $bits.StartType -ne 'Disabled') {
                Start-BitsTransfer -Source $Url -Destination $OutFile -Description $Description -ErrorAction Stop
                $bitsOk = $true
            }
        } catch { $bitsOk = $false }
        if (-not $bitsOk) {
            $wc = [System.Net.WebClient]::new()
            try { $wc.Headers.Add('User-Agent', 'VR-Headset-Manager'); $wc.DownloadFile($Url, $OutFile) } finally { $wc.Dispose() }
        }
        if (-not (Test-Path -LiteralPath $OutFile -PathType Leaf)) { return @{ Ok = $false; Error = 'Download produced no file.' } }
        return @{ Ok = $true; Error = $null }
    } catch {
        if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue }
        return @{ Ok = $false; Error = $_.Exception.Message }
    }
}

# Extracts the official zip of -Binary into -Destination (which must not exist), in the layout the
# app uses: scrcpy flattened (no top folder), mediamtx as is, ffmpeg = bin\ffmpeg.exe + bin\ffprobe.exe
# + LICENSE only. Throws on error.
function Expand-ReleaseBinaryZip {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg')][string]$Binary,
        [Parameter(Mandatory = $true)][string]$ZipPath,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $destFull = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\') + '\'
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $files = @($zip.Entries | Where-Object { $_.FullName -notmatch '[\\/]$' })
        $strip = ''
        if ($Binary -eq 'scrcpy') {
            $firsts = @($files | ForEach-Object { ($_.FullName -replace '\\', '/').Split('/')[0] } | Select-Object -Unique)
            $allDeep = (@($files | Where-Object { ($_.FullName -replace '\\', '/') -notmatch '/' }).Count -eq 0)
            if ($firsts.Count -eq 1 -and $allDeep) { $strip = $firsts[0] + '/' }
        }
        foreach ($e in $files) {
            $rel = $e.FullName -replace '\\', '/'
            if ($Binary -eq 'ffmpeg') {
                if ($rel -match '/bin/(ffmpeg|ffprobe)\.exe$') { $rel = $Matches[1] + '.exe' }
                elseif ($rel -match '^[^/]+/LICENSE$') { $rel = 'LICENSE' }
                else { continue }
            } elseif ($strip -and $rel.StartsWith($strip)) { $rel = $rel.Substring($strip.Length) }
            if ($rel -eq '') { continue }
            $target = [System.IO.Path]::GetFullPath((Join-Path $Destination ($rel -replace '/', '\')))
            if (-not $target.StartsWith($destFull, [System.StringComparison]::OrdinalIgnoreCase)) { throw "Unsafe path in archive: $($e.FullName)" }
            $tdir = Split-Path -Path $target -Parent
            if (-not (Test-Path -LiteralPath $tdir)) { New-Item -ItemType Directory -Path $tdir -Force | Out-Null }
            $in = $e.Open()
            try { $out = [System.IO.File]::Create($target); try { $in.CopyTo($out) } finally { $out.Dispose() } } finally { $in.Dispose() }
        }
    } finally { $zip.Dispose() }
}

# Installs one pinned binary into sources\<pin.folder>: downloads the official zip, refuses it
# when its SHA-256 differs from the pin, extracts to a temporary sibling folder, checks the
# required files and the pinned file hashes, then renames the folder into place. A folder that
# already holds the required files is kept as is. Returns @{Success;Version;Folder;Error;Downloaded}.
# Example: Install-PinnedBinary -Binary scrcpy -Pin (Get-ReleaseBinaryPins)['scrcpy']
function Install-PinnedBinary {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg')][string]$Binary,
        [Parameter(Mandatory = $true)]$Pin,
        [string]$SourcesFolder = (Join-Path $global:ScriptPath 'sources')
    )
    $spec = Get-ReleaseBinarySpec -Binary $Binary
    $fail = { param($e) return @{ Success = $false; Version = $null; Folder = $null; Error = $e; Downloaded = $false } }
    $zipPath = $null; $tmp = $null
    try {
        $folder = ([string]$Pin.folder) -replace '/', '\'
        $version = [string]$Pin.version
        $url = [string]$Pin.url
        $want = ([string]$Pin.sha256).ToLowerInvariant()
        if ($folder -notmatch ('^' + [regex]::Escape($spec.Parent) + '\\[^\\]+$')) { return (& $fail "Pinned folder '$folder' is not under sources\$($spec.Parent)\") }
        if ($url -notmatch '^(https|file)://') { return (& $fail "Pinned URL is not https: $url") }
        if ($want -notmatch '^[0-9a-f]{64}$') { return (& $fail 'Pinned SHA-256 is not valid.') }
        $dest = Join-Path $SourcesFolder $folder
        $missing = @($spec.Required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dest $_) -PathType Leaf) })
        if ($missing.Count -eq 0) { return @{ Success = $true; Version = $version; Folder = $folder; Error = $null; Downloaded = $false } }

        $parent = Split-Path -Path $dest -Parent
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        $zipPath = Join-Path $parent ('.download_' + (Split-Path -Path $dest -Leaf) + '.zip')
        $d = Save-BinaryDownloadFile -Url $url -OutFile $zipPath -Description ("Downloading {0} {1}..." -f $Binary, $version)
        if (-not $d.Ok) { return (& $fail ("Download of {0} {1} failed: {2}" -f $Binary, $version, $d.Error)) }
        $got = Get-BinaryFileSha256 -Path $zipPath
        if ($got -ne $want) { return (& $fail ("SHA-256 mismatch for {0} {1}: expected {2}, got {3}." -f $Binary, $version, $want, $got)) }

        $tmp = Join-Path $parent ('.partial_' + (Split-Path -Path $dest -Leaf))
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        Expand-ReleaseBinaryZip -Binary $Binary -ZipPath $zipPath -Destination $tmp
        $absent = @($spec.Required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $tmp $_) -PathType Leaf) })
        if ($absent.Count -gt 0) { return (& $fail ("The {0} {1} archive has no {2}." -f $Binary, $version, ($absent -join ', '))) }
        if ($Pin.PSObject.Properties['files'] -and $null -ne $Pin.files) {
            foreach ($fp in $Pin.files.PSObject.Properties) {
                $fh = Get-BinaryFileSha256 -Path (Join-Path $tmp ($fp.Name -replace '/', '\'))
                if ($fh -ne ([string]$fp.Value).ToLowerInvariant()) { return (& $fail ("File hash mismatch for {0} in {1} {2}." -f $fp.Name, $Binary, $version)) }
            }
        }
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        Move-Item -LiteralPath $tmp -Destination $dest
        $tmp = $null
        return @{ Success = $true; Version = $version; Folder = $folder; Error = $null; Downloaded = $true }
    } catch {
        return (& $fail $_.Exception.Message)
    } finally {
        if ($zipPath -and (Test-Path -LiteralPath $zipPath)) { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue }
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# One download for the first-run wizard and the missing-binary prompt: the version pinned by this
# release when release.json has one, else (dev tree, older release) the latest GitHub release
# through Update-*Binary. Same result shape as Update-*Binary: @{Success;Version;Folder;Error}.
# Example: $r = Install-ReleaseOrLatestBinary -Binary ffmpeg
function Install-ReleaseOrLatestBinary {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('scrcpy', 'mediamtx', 'ffmpeg')][string]$Binary,
        [string]$SourcesFolder = (Join-Path $global:ScriptPath 'sources')
    )
    $pins = Get-ReleaseBinaryPins -Root (Split-Path -Path $SourcesFolder -Parent)
    if ($pins -and $pins.ContainsKey($Binary)) { return (Install-PinnedBinary -Binary $Binary -Pin $pins[$Binary] -SourcesFolder $SourcesFolder) }
    switch ($Binary) {
        'scrcpy'   { return (Update-ScrcpyBinary   -SourcesFolder $SourcesFolder) }
        'mediamtx' { return (Update-MediaMtxBinary -SourcesFolder $SourcesFolder) }
        'ffmpeg'   { return (Update-FfmpegBinary   -SourcesFolder $SourcesFolder) }
    }
}

# Startup half of the net install (main process, before Test-RequiredBinaries): for each binary
# pinned in release.json whose configured folder lacks its program, downloads the pinned build.
# Installed when the configured folder is missing (fresh net install, an update by an older updater
# that removed the previous version, a config pointing at a folder that is gone); the config is then
# switched to the pinned folder, so the app never starts without the program. A configured folder
# that IS present is left alone here (an operator rollback stays); moving every install to the
# versions of a new release is done once per update by Invoke-AppUpgradeSteps (ADR-0058).
# -ConfigPath: the config to read (default config\config.json, else the template). -NoConfigSwitch:
# never write the config (harness provisioning). Returns @{Installed;Switched;Failed}; never throws.
# Example: $r = Install-ReleaseBinaries; $r.Failed
function Install-ReleaseBinaries {
    param(
        [string]$Root = $global:ScriptPath,
        [string]$ConfigPath = '',
        [switch]$NoConfigSwitch
    )
    $res = @{ Installed = @(); Switched = @(); Failed = @() }
    try {
        $pins = Get-ReleaseBinaryPins -Root $Root
        if (-not $pins) { return $res }
        if (-not $ConfigPath) {
            $ConfigPath = Join-Path (Join-Path $Root 'config') 'config.json'
            if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { $ConfigPath = Join-Path (Join-Path (Join-Path $Root 'templates') 'config') 'config.json' }
        }
        $cfg = $null
        if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) { $cfg = (Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json }
        $sources = Join-Path $Root 'sources'
        foreach ($name in @('scrcpy', 'mediamtx', 'ffmpeg')) {
            if (-not $pins.ContainsKey($name)) { continue }
            $pin = $pins[$name]
            $spec = Get-ReleaseBinarySpec -Binary $name
            $pinFolder = ([string]$pin.folder) -replace '/', '\'
            $cfgFolder = ''
            if ($cfg) {
                $node = $cfg
                foreach ($part in ($spec.ConfigPaths[0] -split '\.')) { if ($null -ne $node) { $node = $node.$part } }
                if ($null -ne $node) { $cfgFolder = ([string]$node) -replace '/', '\' }
            }
            if (-not $cfgFolder) { $cfgFolder = $pinFolder }
            $cfgAbs = if ([System.IO.Path]::IsPathRooted($cfgFolder)) { $cfgFolder } else { Join-Path $sources $cfgFolder }
            $present = (@($spec.Required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $cfgAbs $_) -PathType Leaf) }).Count -eq 0)
            if ($present) { continue }
            $msgTxt = "Downloading {0} {1} for this release (first start)..." -f $name, $pin.version
            if (Get-Command -Name Write-Log -ErrorAction SilentlyContinue) { Write-Log $msgTxt -Level INFO } else { Write-Host $msgTxt }
            $r = Install-PinnedBinary -Binary $name -Pin $pin -SourcesFolder $sources
            if (-not $r.Success) {
                $res.Failed += @{ Name = $name; Error = $r.Error }
                if (Get-Command -Name Write-Log -ErrorAction SilentlyContinue) { Write-Log ("Release binary {0} not installed: {1}" -f $name, $r.Error) -Level WARNING }
                continue
            }
            $res.Installed += $name
            if ($cfgFolder -ne $pinFolder -and -not $NoConfigSwitch -and (Get-Command -Name Set-BinaryFolderConfig -ErrorAction SilentlyContinue)) {
                try { Set-BinaryFolderConfig -ConfigPaths $spec.ConfigPaths -RelativeFolder $pinFolder; $res.Switched += $name }
                catch { $res.Failed += @{ Name = $name; Error = 'config switch: ' + $_.Exception.Message } }
            }
        }
    } catch {
        $res.Failed += @{ Name = '*'; Error = $_.Exception.Message }
    }
    return $res
}
