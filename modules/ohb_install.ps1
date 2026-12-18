###############################################################################
# ohb_install.ps1
#
# Manual install / update / removal of the OpenHaptic Bridge (OHB) app on a headset.
# OHB is a separate Lyon e-Sport project: its APK is NEVER shipped in the VRHM release.
# It is downloaded from the latest GitHub release of the OHB repository (Internet
# required), cached under data\ohb\, then installed over ADB (USB or WiFi).
# No automatic install or update: OHB updates itself once installed.
#
# Public functions:
#   Get-OhbLatestRelease    - latest OHB GitHub release (memoised in data\ohb\release.json)
#   Select-OhbReleaseAsset  - the .apk asset that fits a headset brand
#   Get-OhbApk              - downloads (or reuses) the APK of the latest release
#   Get-OhbToolStatus       - one helper-app entry for Get-HeadsetAdbToolsStatus
#   Install-OhbApp          - install / update on one headset, with best-effort grants
#
# Requires: logging.ps1, adb_transport.ps1 (Invoke-AdbCmd), companion_api.ps1
# (Get-ApkManifestInfo, Get-HeadsetAppVersion, Get-CompanionVersionState).
# No code runs at dot-source time. ASCII only.
###############################################################################

$script:OhbRepo        = 'lyon-esport/OpenHaptic-Bridge'
$script:OhbPackageName = 'fr.lyonesport.openhaptic'
$script:OhbHomepage    = 'https://github.com/lyon-esport/OpenHaptic-Bridge'
$script:OhbCacheMinOk  = 10   # minutes a successful release lookup is reused
$script:OhbCacheMinErr = 2    # minutes a failed lookup is reused (offline: do not wait on every call)

# The folder holding the release memo and downloaded APKs (data\ohb, gitignored, not in the release).
# Example: Get-OhbCacheFolder
function Get-OhbCacheFolder {
    $root = if ($global:ScriptPath) { [string]$global:ScriptPath } else { (Split-Path -Parent $PSScriptRoot) }
    $dir = Join-Path (Join-Path $root 'data') 'ohb'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    return $dir
}

# Version text of a release tag: 'v0.2.0' -> '0.2.0'. Example: ConvertTo-OhbVersion 'v1.2.0'
function ConvertTo-OhbVersion {
    param([string]$Tag = '')
    return ([string]$Tag).Trim().TrimStart('vV')
}

<#
.SYNOPSIS
Latest published (non-draft, non-prerelease) OHB release from the GitHub API, memoised in
data\ohb\release.json (10 min after a success, 2 min after a failure). Returns
@{ Ok; Error; Version; Tag; Url; Assets=@(@{Name;Url;Size;Digest}) }. Never throws.
Error is a short operator text: no Internet, or no public release yet (the repository answers 404
while it is private or has no release).
.EXAMPLE
$r = Get-OhbLatestRelease -Force; $r.Version; $r.Assets | Format-Table Name,Size
#>
function Get-OhbLatestRelease {
    param([switch]$Force)
    $memoPath = $null
    try { $memoPath = Join-Path (Get-OhbCacheFolder) 'release.json' } catch { $memoPath = $null }
    if (-not $Force -and $memoPath -and (Test-Path -LiteralPath $memoPath)) {
        try {
            $m = Get-Content -LiteralPath $memoPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $age = ([datetime]::UtcNow - ([datetime]::Parse([string]$m.fetchedAt).ToUniversalTime())).TotalMinutes
            $ttl = if ($m.ok) { $script:OhbCacheMinOk } else { $script:OhbCacheMinErr }
            if ($age -ge 0 -and $age -lt $ttl) {
                return @{ Ok = [bool]$m.ok; Error = [string]$m.error; Version = [string]$m.version; Tag = [string]$m.tag
                          Url = [string]$m.url; Assets = @($m.assets | ForEach-Object { @{ Name = [string]$_.name; Url = [string]$_.url; Size = [long]$_.size; Digest = [string]$_.digest } }) }
            }
        } catch { }
    }
    $res = @{ Ok = $false; Error = ''; Version = ''; Tag = ''; Url = $script:OhbHomepage; Assets = @() }
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        $headers = @{ 'User-Agent' = 'VR-Headset-Manager'; 'Accept' = 'application/vnd.github+json' }
        $rel = Invoke-RestMethod -Uri ("https://api.github.com/repos/{0}/releases/latest" -f $script:OhbRepo) -Headers $headers -TimeoutSec 8 -ErrorAction Stop
        $apks = @(@($rel.assets) | Where-Object { $_ -and ([string]$_.name) -match '\.apk$' })
        $res.Tag = [string]$rel.tag_name
        $res.Version = ConvertTo-OhbVersion $res.Tag
        if ($rel.html_url) { $res.Url = [string]$rel.html_url }
        $res.Assets = @($apks | ForEach-Object {
            $dg = ''; if ($_.PSObject.Properties['digest'] -and $_.digest) { $dg = [string]$_.digest }
            @{ Name = [string]$_.name; Url = [string]$_.browser_download_url; Size = [long]$_.size; Digest = $dg } })
        if ($res.Assets.Count -eq 0) { $res.Error = ("The latest OpenHaptic Bridge release ({0}) has no APK file" -f $res.Tag) }
        else { $res.Ok = $true }
    } catch {
        $code = 0
        try { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } } catch { $code = 0 }
        $res.Error = if ($code -eq 404) { 'No public OpenHaptic Bridge release on GitHub yet' }
                     elseif ($code -gt 0) { ("GitHub answered HTTP {0}" -f $code) }
                     else { 'GitHub unreachable: Internet required' }
        Write-Log ("OHB release lookup failed: {0} ({1})" -f $res.Error, $_.Exception.Message) -Level WARNING
    }
    if ($memoPath) {
        try {
            [PSCustomObject]@{ fetchedAt = [datetime]::UtcNow.ToString('o'); ok = $res.Ok; error = $res.Error; version = $res.Version
                               tag = $res.Tag; url = $res.Url
                               assets = @($res.Assets | ForEach-Object { [PSCustomObject]@{ name = $_.Name; url = $_.Url; size = $_.Size; digest = $_.Digest } }) } |
                ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $memoPath -Encoding UTF8
        } catch { }
    }
    return $res
}

<#
.SYNOPSIS
The release asset to install on a headset of -Brand. One APK: that one. Several: the one whose
name names the brand family (quest/meta/oculus, pico), else one naming no brand (universal), else
the first. Returns the asset hashtable or $null.
.EXAMPLE
Select-OhbReleaseAsset -Assets $rel.Assets -Brand 'Meta'
#>
function Select-OhbReleaseAsset {
    param([object[]]$Assets = @(), [string]$Brand = '')
    $list = @($Assets | Where-Object { $_ })
    if ($list.Count -eq 0) { return $null }
    if ($list.Count -eq 1) { return $list[0] }
    $families = @{ meta = 'quest|meta|oculus'; pico = 'pico' }
    $fam = ''
    if ($Brand -match 'pico') { $fam = 'pico' } elseif ($Brand -match 'meta|oculus|quest') { $fam = 'meta' }
    if ($fam) {
        $hit = $list | Where-Object { ([string]$_.Name).ToLowerInvariant() -match $families[$fam] } | Select-Object -First 1
        if ($hit) { return $hit }
    }
    $anyBrand = ($families.Values -join '|')
    $neutral = $list | Where-Object { ([string]$_.Name).ToLowerInvariant() -notmatch $anyBrand } | Select-Object -First 1
    if ($neutral) { return $neutral }
    return $list[0]
}

<#
.SYNOPSIS
Local path of the OHB APK for -Brand from the latest release: reused from data\ohb\<version>\ when
already there with the right size, else downloaded. Checks the GitHub sha256 digest when the release
gives one, and that the file is the OHB package. Returns @{Ok;Error;Path;Version;Asset}. Never throws.
.EXAMPLE
(Get-OhbApk -Brand 'Meta').Path
#>
function Get-OhbApk {
    param([string]$Brand = '', [switch]$Force)
    $out = @{ Ok = $false; Error = ''; Path = ''; Version = ''; Asset = '' }
    $rel = Get-OhbLatestRelease -Force:$Force
    if (-not $rel.Ok) { $out.Error = $rel.Error; return $out }
    $asset = Select-OhbReleaseAsset -Assets $rel.Assets -Brand $Brand
    if (-not $asset) { $out.Error = 'No APK in the latest OpenHaptic Bridge release'; return $out }
    $out.Version = $rel.Version; $out.Asset = [string]$asset.Name
    if ([string]$asset.Name -notmatch '^[A-Za-z0-9._\-]+\.apk$' -or [string]$asset.Url -notmatch '^https://') {
        $out.Error = ("Unexpected release asset '{0}'" -f $asset.Name); return $out
    }
    $verDir = if ($rel.Version -match '^[A-Za-z0-9._\-]+$') { $rel.Version } else { 'latest' }
    try {
        $dir = Join-Path (Get-OhbCacheFolder) $verDir
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        $path = Join-Path $dir ([string]$asset.Name)
        $have = (Test-Path -LiteralPath $path) -and ($asset.Size -le 0 -or (Get-Item -LiteralPath $path).Length -eq $asset.Size)
        if (-not $have) {
            $tmp = $path + '.part'
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
            Write-Log ("OHB: downloading {0} ({1})" -f $asset.Name, $rel.Tag) -Level INFO
            $wc = [System.Net.WebClient]::new()
            try { $wc.Headers.Add('User-Agent', 'VR-Headset-Manager'); $wc.DownloadFile([string]$asset.Url, $tmp) } finally { $wc.Dispose() }
            if ($asset.Digest -match '^sha256:([0-9a-fA-F]{64})$') {
                $want = $Matches[1].ToLowerInvariant()
                $got = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($got -ne $want) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue; $out.Error = 'Downloaded APK does not match the release checksum'; return $out }
            }
            Move-Item -LiteralPath $tmp -Destination $path -Force
        }
        $info = Get-ApkManifestInfo -Path $path
        if (-not $info -or [string]$info.Package -ne $script:OhbPackageName) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            $out.Error = ("The release APK is not the OpenHaptic Bridge app ({0})" -f $(if ($info) { $info.Package } else { 'unreadable' })); return $out
        }
        if ($info.VersionName) { $out.Version = [string]$info.VersionName }
        $out.Path = $path; $out.Ok = $true
    } catch {
        $out.Error = ("Download failed: {0}" -f $_.Exception.Message)
        Write-Log ("OHB: {0}" -f $out.Error) -Level ERROR
    }
    return $out
}

<#
.SYNOPSIS
The OpenHaptic Bridge entry of the headset helper-app list (Get-HeadsetAdbToolsStatus): installed
version read over ADB, available version from the latest GitHub release (Internet required, '' with
releaseError when it cannot be read). Never throws.
.EXAMPLE
Get-OhbToolStatus -Device (Get-AdbUsbDeviceDetails)
#>
function Get-OhbToolStatus {
    param([Parameter(Mandatory)]$Device, [string]$adb = $global:adbPath)
    $ver = ''
    try { $ver = Get-HeadsetAppVersion -Device $Device -Pkg $script:OhbPackageName -adb $adb } catch { $ver = '' }
    $rel = Get-OhbLatestRelease
    $avail = if ($rel.Ok) { [string]$rel.Version } else { '' }
    return @{
        key = 'ohb'; packageName = $script:OhbPackageName; name = 'OpenHaptic Bridge'; recommended = $false
        optional = $true; internet = $true; homepage = $script:OhbHomepage
        installed = [bool]$ver; installedVersion = $ver; availableVersion = $avail
        releaseError = $(if ($rel.Ok) { '' } else { [string]$rel.Error })
        upgrade = ([bool]$ver -and [bool]$avail -and ((Get-CompanionVersionState -Installed $ver -Available $avail) -eq 'older'))
    }
}

<#
.SYNOPSIS
Installs (or updates) OpenHaptic Bridge on a headset from the latest GitHub release. Steps, each in
Steps: download, install -r (no downgrade), then best-effort grants (Bluetooth, microphone,
notifications, overlay, usage access) and a start of the app. A failed grant does not fail the
install: the app asks for it on the headset. Caller holds Set-UsbBusy for a USB target.
Returns @{Ok;Error;Steps;Reinstalled;Version}.
.EXAMPLE
$r = Install-OhbApp -Device (Get-AdbUsbDeviceDetails); $r.Steps | Format-Table Name,Ok,Detail
#>
function Install-OhbApp {
    param([Parameter(Mandatory)]$Device, [string]$Brand = '', [string]$adb = $global:adbPath)
    $pkg = $script:OhbPackageName
    $steps = New-Object System.Collections.ArrayList
    $result = @{ Ok = $false; Error = ''; Steps = @(); Reinstalled = $false; Version = '' }
    $addStep = {
        param([string]$Name, $Ok, [string]$Detail)
        $okBool = if ($Ok -is [bool]) { $Ok } elseif ($null -eq $Ok) { $false } elseif ($Ok -is [array]) { @($Ok | Where-Object { $_ }).Count -gt 0 } else { [bool]$Ok }
        [void]$steps.Add(@{ Name = $Name; Ok = $okBool; Detail = $Detail })
        Write-Log ("OpenHaptic Bridge: {0} - {1}" -f $Name, $Detail) -Level $(if ($okBool) { 'INFO' } else { 'WARNING' })
    }
    if (-not $Brand) { try { if ($Device.PSObject.Properties['Brand']) { $Brand = [string]$Device.Brand } } catch { } }

    $apk = Get-OhbApk -Brand $Brand
    & $addStep 'download' $apk.Ok $(if ($apk.Ok) { ("{0} v{1}" -f $apk.Asset, $apk.Version) } else { $apk.Error })
    if (-not $apk.Ok) { $result.Error = $apk.Error; $result.Steps = @($steps); return $result }
    $result.Version = $apk.Version

    try {
        $pm = Invoke-AdbCmd -Device $Device -Command "pm list packages $pkg" -ShellScript -adb $adb -SilentOnFail
        $result.Reinstalled = ($pm -ne $false) -and [bool](@($pm) | Where-Object { $_ -match "^package:$([regex]::Escape($pkg))\s*$" })
        $o = Invoke-AdbCmd -Device $Device -Command ("install -r `"{0}`"" -f $apk.Path) -TimeoutSeconds 180 -adb $adb
        $ok = ($o -ne $false) -and [bool](@($o) -match 'Success')
        & $addStep 'install' $ok $(if ($ok) { if ($result.Reinstalled) { 'updated' } else { 'installed' } } else { (@($o) -join ' ') })
    } catch { & $addStep 'install' $false $_.Exception.Message }
    $inst = @($steps | Where-Object { $_.Name -eq 'install' })[0]
    if (-not $inst -or -not $inst.Ok) {
        $result.Error = ("install failed: {0}" -f $(if ($inst) { $inst.Detail } else { '?' }))
        if ($result.Error -match 'DOWNGRADE|VERSION_DOWNGRADE') { $result.Error = 'The headset already has a newer OpenHaptic Bridge than the latest release' }
        $result.Steps = @($steps); return $result
    }

    foreach ($perm in @('BLUETOOTH_SCAN', 'BLUETOOTH_CONNECT', 'RECORD_AUDIO', 'POST_NOTIFICATIONS')) {
        try {
            $r = Invoke-AdbCmd -Device $Device -Command "pm grant $pkg android.permission.$perm" -ShellScript -adb $adb -SilentOnFail
            & $addStep "grant $perm" ($r -ne $false) $(if ($r -ne $false) { 'granted' } else { 'left to the app' })
        } catch { & $addStep "grant $perm" $false $_.Exception.Message }
    }
    foreach ($op in @('SYSTEM_ALERT_WINDOW', 'GET_USAGE_STATS')) {
        try {
            $r = Invoke-AdbCmd -Device $Device -Command "appops set $pkg $op allow" -ShellScript -adb $adb -SilentOnFail
            & $addStep "allow $op" ($r -ne $false) $(if ($r -ne $false) { 'allowed' } else { 'left to the app' })
        } catch { & $addStep "allow $op" $false $_.Exception.Message }
    }
    # Start through the launcher intent (the activity class may move between OHB versions). adb exits 0
    # even when the start fails, so the output is read: 'Error', 'No activities found' or 'aborted' = failed.
    try {
        $r = Invoke-AdbCmd -Device $Device -Command "monkey -p $pkg -c android.intent.category.LAUNCHER 1" -ShellScript -adb $adb -SilentOnFail
        $txt = if ($r -eq $false) { '' } else { (@($r) -join ' ') }
        $started = ($r -ne $false) -and ($txt -notmatch 'Error|No activities found|aborted')
        & $addStep 'start' $started $(if ($started) { 'started' } elseif ($txt) { $txt } else { 'start failed' })
    } catch { & $addStep 'start' $false $_.Exception.Message }

    $result.Ok = $true
    $result.Steps = @($steps)
    return $result
}
