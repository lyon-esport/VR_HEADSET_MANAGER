#requires -Version 5.1
<#
.SYNOPSIS
    Headset-free non-regression tests of the VRHM Companion integration (PC side, ADR-0042/0043).

.DESCRIPTION
    Exercises the REAL PC-side functions (modules\companion_api.ps1, the discovery in
    modules\network_scanner.ps1 and the telemetry helpers of routes_usb.ps1) against fakes:
      - app_kv           in-memory (Get/Set/Remove-DbKeyValue, Invoke-DbNonQuery are replaced);
      - companion HTTP   a fake companion app (Invoke-RestMethod / Invoke-WebRequest are replaced
                         by functions that answer /health, /status, /settings, /approve... like the
                         Kotlin HttpApiServer does, token gate included);
      - adb              Invoke-AdbCmd is replaced: it records every command and answers the
                         companion's CmdReceiver broadcasts (settoken really changes the fake
                         companion's token, so pairing is tested end to end);
      - UDP              a real loopback socket: a responder runspace sends crafted VRHM_COMPANION
                         replies from 127.0.0.2 to the discovery socket, on a test port (never 5556).
    No database, no headset, no LAN traffic except one probe broadcast on the unused test port.

    Areas (all by default, or pick with -Area):
      upgrade    old -> current version: version compare, shipped APK, tools status, reinstall over
                 an old install, old companion without boot modes, proto-1 pushes from old apps
      token      fleet token creation and stability, header, constant-time compare, epoch, 401
                 drift records, ADB self-heal, push-to-row matching
      telemetry  v2 row merge (full / merge / new run / seq gap / known-absent / withdrawn), freshness
                 window, info-record formatting, server config, rate guard and push counters
      keepawake  default ON, applied through the companion, ADB fallback, Pico, unreachable
      approve    adb key fingerprint, /approve, /approve/trust, provisioning order at install
      discovery  UDP probe/reply validation, IP heal, shared port bind (the 1.3.3 regression)
      fallback   info source resolution, companion missing or stopped -> ADB, revive over ADB
      ipchange   server IP changed: ownership stays 'ours', bootstrap re-push, report target
                 re-pointing, operator re-attach

    Prints [PASS] / [FAIL] / [SKIP] per case and a summary; exit 1 when any case fails.
    Section 83 of scripts\Invoke-NonRegressionTests.ps1 runs this suite.

    ASCII only (CLAUDE.md rule 1).

.PARAMETER Area
    Areas to run (comma separated or array). Default: all.

.EXAMPLE
    .\scripts\Test-Companion.ps1

.EXAMPLE
    .\scripts\Test-Companion.ps1 -Area token,ipchange
#>
param([string[]]$Area = @())

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

# -File delivers "-Area a,b" as ONE string: split it here.
$areas = @()
foreach ($a in @($Area)) { foreach ($t in ([string]$a -split '[,;\s]+')) { if ($t) { $areas += $t.ToLowerInvariant() } } }
function Test-AreaSelected([string]$Name) { return ($areas.Count -eq 0 -or $areas -contains $Name) }

# ------------------------------------------------------------------ modules under test
# Same base set as Test-AdbWifiModes.ps1, plus the companion API, the discovery and the telemetry
# route helpers. The fakes below are defined AFTER, so they replace the real dependencies.
. (Join-Path $root 'modules\mdns_scanner.ps1')
. (Join-Path $root 'modules\utils.ps1')
. (Join-Path $root 'modules\adb_wifi_modes.ps1')
. (Join-Path $root 'modules\adb_transport.ps1')
. (Join-Path $root 'modules\network_scanner.ps1')
. (Join-Path $root 'modules\companion_api.ps1')
. (Join-Path $root 'modules\Pode_WebServer\routes\routes_usb.ps1')

# ------------------------------------------------------------------ verdicts
$script:fails = 0
$script:count = 0
$script:skips = 0
function Assert-Case([string]$Name, [bool]$Condition, [string]$Detail = '') {
    $script:count++
    if ($Condition) { Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fails++; Write-Host ("[FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Skip-Case([string]$Name, [string]$Reason) {
    $script:skips++
    Write-Host ("[SKIP] {0} ({1})" -f $Name, $Reason) -ForegroundColor Yellow
}
function Write-Area([string]$Name) { Write-Host ''; Write-Host ("--- {0}" -f $Name) -ForegroundColor Cyan }

# ------------------------------------------------------------------ globals the modules read
$global:adbPort_default = 5555
$global:WebServer_port  = 8080
$global:ADB_wifi_classic_enabled = $true
$global:ADB_wifi_tls_enabled     = $true
$global:ADB_wifi_preferred_mode  = 'tls'
$global:ADB_wifi_effective_preferred = 'tls'
$global:ADB_info_source = 'companion'
$global:Companion_report_interval_sec = 1
$global:Companion_telemetry_stale_sec = 10
$global:CompanionPackageName    = 'com.vrheadsetmanager.companion'
$global:CompanionApproveService = 'com.vrheadsetmanager.companion/com.vrheadsetmanager.companion.ApproveService'
$global:CompanionAPK            = Join-Path $root 'sources\VRHM Companion\VRHM-Companion.apk'
$global:CompanionVersion        = ''
$global:ADBAutoEnablePackageName = 'com.example.adbautoenable'
$global:ADBAutoEnableAPK        = ''
$global:msg = @{ ADBNotFound = 'adb not found in {0}' }

$scratch = Join-Path ([IO.Path]::GetTempPath()) ('vrhm_test_companion_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
# Install-VrhmCompanion only checks that adb.exe exists: a stub file is enough (adb is faked).
$global:adbPath   = Join-Path $scratch 'adb.exe'
$global:adbFolder = $scratch
Set-Content -LiteralPath $global:adbPath -Value 'stub' -Encoding ASCII

# Known adb public key and its fingerprint, computed independently (MD5 of the decoded blob,
# upper-hex, colon separated): this is what Horizon shows in the "allow debugging" popup.
$keyBlob = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+P1ZSSE0tTlJU'
$keyFp   = '58:75:2D:A5:0A:23:A3:FD:A9:80:21:92:EF:C7:91:47'
$vault = Join-Path $scratch 'vault'
New-Item -ItemType Directory -Path $vault -Force | Out-Null
Set-Content -LiteralPath (Join-Path $vault 'adbkey.pub') -Value ($keyBlob + ' nrt@vrhm') -Encoding ASCII
$savedEnv = @{ ANDROID_VAULT = $env:ANDROID_VAULT; ANDROID_SDK_HOME = $env:ANDROID_SDK_HOME; USERPROFILE = $env:USERPROFILE; HOME = $env:HOME }
$env:ANDROID_VAULT = $vault

# ------------------------------------------------------------------ fake: log
$script:logLines = New-Object System.Collections.ArrayList
function Write-Log { param($Message, $Level = 'INFO') [void]$script:logLines.Add(('{0}|{1}' -f $Level, $Message)) }
function Test-LogMatch([string]$Pattern) { return [bool](@($script:logLines | Where-Object { $_ -match $Pattern }).Count -gt 0) }

# ------------------------------------------------------------------ fake: app_kv
$script:kv = @{}
function Set-DbKeyValue { param([string]$Key, $Value) $script:kv[$Key] = (ConvertTo-Json -InputObject $Value -Compress -Depth 10) }
function Get-DbKeyValue { param([string]$Key, $Default = $null) if ($script:kv.ContainsKey($Key)) { return ($script:kv[$Key] | ConvertFrom-Json) } else { return $Default } }
function Remove-DbKeyValue { param([string]$Key) [void]$script:kv.Remove($Key) }
function Invoke-DbNonQuery {
    param([string]$Name, [hashtable]$Parameters)
    if ($Name -eq 'kv.insert_if_absent') {
        if ($script:kv.ContainsKey([string]$Parameters.key)) { return 0 }
        $script:kv[[string]$Parameters.key] = [string]$Parameters.value_json
        return 1
    }
    return 0
}
function Reset-CompanionMemos {
    $script:CompanionTokenCache = $null; $script:CompanionEpochMemo = $null
    $script:CompanionTelemetryMemo = $null; $script:HeadsetInfoSourceMemo = $null
    $script:HeadsetKeepAwakeMemo = $null; $script:CompanionReportMemo = $null
    $script:CompanionBootUrl = $null; $script:CompanionPushStats = $null
    $script:CompanionHealState = $null; $script:CompanionReviveState = $null
    $script:CompanionBootModeGlobalMemo = $null
}

# ------------------------------------------------------------------ fake: companion HTTP API
if (-not ('NrtFakeHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class NrtFakeHttpResponse {
    public int StatusCode;
    public NrtFakeHttpResponse(int code) { StatusCode = code; }
}
public class NrtFakeHttpException : System.Exception {
    public NrtFakeHttpResponse Response;
    public NrtFakeHttpException(int code) : base("The remote server returned an error: (" + code + ").") { Response = new NrtFakeHttpResponse(code); }
}
'@
}

function New-FakeCompanion {
    # One companion app as the PC sees it over HTTP. Token '' = never provisioned (fails closed).
    param([string]$Ip = '192.168.1.243', [string]$Token = '', [string]$Version = '1.4.5')
    return @{
        Ip = $Ip; Up = $true; Token = $Token; Version = $Version; VersionCode = 16
        ReportUrl = ''; ReportInterval = 1; KeepAwake = $true; AutoApprove = $false
        Trusted = (New-Object System.Collections.ArrayList); BootMode = 'TLS'; ClassicPort = 5555
        HasBootMode = $true; RefuseSettings = $false
    }
}
$script:dev = New-FakeCompanion
$script:httpCalls = New-Object System.Collections.ArrayList

function Get-FakeReportHost([string]$Url) {
    if (-not $Url) { return '' }
    try { $u = [Uri]$Url; return ('{0}:{1}' -f $u.Host, $u.Port) } catch { return '' }
}

function Invoke-FakeCompanionHttp {
    # Returns @{Code;Body}. A down / wrong host companion throws like a timeout (no HTTP answer).
    param([string]$Uri, [string]$Method = 'GET', $Body = $null, $Headers = $null)
    $u = [Uri]$Uri
    $path = $u.AbsolutePath
    $tok = ''
    if ($Headers -and $Headers.ContainsKey('X-VRHM-Token')) { $tok = [string]$Headers['X-VRHM-Token'] }
    $b = $null
    if ($null -ne $Body -and "$Body" -ne '') { try { $b = ([string]$Body) | ConvertFrom-Json } catch { $b = $null } }
    $hdrNames = @(); if ($Headers) { $hdrNames = @($Headers.Keys) }
    [void]$script:httpCalls.Add([PSCustomObject]@{ Method = $Method; Path = $path; Host = $u.Host; Token = $tok; Body = $b; HeaderNames = $hdrNames })

    $d = $script:dev
    if (-not $d -or -not $d.Up -or $u.Host -ne $d.Ip) { throw (New-Object System.Net.WebException('The operation has timed out')) }
    if ($Method -eq 'GET' -and $path -eq '/health') {
        return @{ Code = 200; Body = [PSCustomObject]@{ ok = $true; version = $d.Version; versionCode = $d.VersionCode; reportHost = (Get-FakeReportHost $d.ReportUrl) } }
    }
    # Kotlin HttpApiServer: no token provisioned -> 401 for everything but /health; wrong token -> 401.
    if (-not $d.Token -or $tok -cne $d.Token) { return @{ Code = 401; Body = [PSCustomObject]@{ ok = $false; error = 'bad or missing token' } } }

    $key = '{0} {1}' -f $Method, $path
    if ($key -eq 'GET /status') {
        $st = [ordered]@{ ok = $true }
        if ($d.HasBootMode) { $st.bootMode = $d.BootMode; $st.classicPort = $d.ClassicPort }
        $st.autoApprove = [bool]$d.AutoApprove
        $st.trustedCount = $d.Trusted.Count
        $st.keepAwake = [PSCustomObject]@{ enabled = [bool]$d.KeepAwake; wakeLock = [bool]$d.KeepAwake; proxOverride = 'on' }
        $st.tokenSet = [bool]$d.Token
        $st.reportUrl = $d.ReportUrl
        $st.reporting = [bool]$d.ReportUrl
        $st.reportIntervalSec = $d.ReportInterval
        return @{ Code = 200; Body = [PSCustomObject]$st }
    }
    if ($key -eq 'GET /info') { return @{ Code = 200; Body = [PSCustomObject]@{ ok = $true; version = $d.Version } } }
    if ($key -eq 'POST /settings') {
        if ($d.RefuseSettings) { return @{ Code = 200; Body = [PSCustomObject]@{ ok = $false } } }
        if ($b) {
            if ($b.PSObject.Properties['keep_awake']) { $d.KeepAwake = [bool]$b.keep_awake }
            if ($b.PSObject.Properties['report_url']) { $d.ReportUrl = [string]$b.report_url }
            if ($b.PSObject.Properties['report_interval_sec']) { $d.ReportInterval = [int]$b.report_interval_sec }
        }
        return @{ Code = 200; Body = [PSCustomObject]@{ ok = $true } }
    }
    if ($key -eq 'POST /approve') {
        $d.AutoApprove = [bool]$b.enabled
        return @{ Code = 200; Body = [PSCustomObject]@{ ok = $true; autoApprove = $d.AutoApprove } }
    }
    if ($key -eq 'POST /approve/trust') {
        if ($b -and $b.PSObject.Properties['clear'] -and [bool]$b.clear) { $d.Trusted.Clear() }
        if ($b -and $b.PSObject.Properties['set']) { $d.Trusted.Clear(); foreach ($x in @($b.set)) { [void]$d.Trusted.Add([string]$x) } }
        if ($b -and $b.PSObject.Properties['add'] -and -not $d.Trusted.Contains([string]$b.add)) { [void]$d.Trusted.Add([string]$b.add) }
        return @{ Code = 200; Body = [PSCustomObject]@{ ok = $true; trusted = @($d.Trusted) } }
    }
    if ($key -eq 'POST /adb/mode') {
        $d.BootMode = [string]$b.mode
        if ($b.PSObject.Properties['port']) { $d.ClassicPort = [int]$b.port }
        return @{ Code = 200; Body = [PSCustomObject]@{ ok = $true } }
    }
    return @{ Code = 404; Body = $null }
}

function Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Body = $null, [hashtable]$Headers = @{}, [string]$ContentType = '', [int]$TimeoutSec = 0)
    $r = Invoke-FakeCompanionHttp -Uri $Uri -Method $Method -Body $Body -Headers $Headers
    if ($r.Code -lt 200 -or $r.Code -ge 300) { throw (New-Object NrtFakeHttpException($r.Code)) }
    return $r.Body
}

function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Body = $null, [hashtable]$Headers = @{}, [string]$ContentType = '', [int]$TimeoutSec = 0, [switch]$UseBasicParsing)
    $r = Invoke-FakeCompanionHttp -Uri $Uri -Method $Method -Body $Body -Headers $Headers
    if ($r.Code -lt 200 -or $r.Code -ge 300) { throw (New-Object NrtFakeHttpException($r.Code)) }
    return [PSCustomObject]@{ StatusCode = $r.Code; Content = (ConvertTo-Json -InputObject $r.Body -Compress -Depth 6) }
}

# ------------------------------------------------------------------ fake: adb
$script:adbCmds = New-Object System.Collections.ArrayList
$script:adbOffline = $false
$script:adbFailInstall = $false
$script:adbInstalled = @{}          # package -> versionName
$script:reviveOut = @('REVIVE_DONE')
$script:bundledVersion = ''         # filled from the shipped APK below

function Invoke-AdbCmd {
    [CmdletBinding()]
    param($Device, [string]$Command, [switch]$ShellScript, [string]$adb = '', [switch]$SilentOnFail, [int]$TimeoutSeconds = 0)
    [void]$script:adbCmds.Add($Command)
    if ($script:adbOffline) { return $false }
    if ($Command -match '^am broadcast .*--es cmd (\S+)') {
        $c = $Matches[1]
        # The CmdReceiver of the fake companion: settoken really provisions the token.
        if ($c -eq 'settoken' -and $Command -match '--es token (\S+)') { $script:dev.Token = $Matches[1] }
        if ($c -eq 'trust_add' -and $Command -match '--es fp (\S+)') { if (-not $script:dev.Trusted.Contains($Matches[1])) { [void]$script:dev.Trusted.Add($Matches[1]) } }
        if ($c -eq 'trust_clear') { $script:dev.Trusted.Clear() }
        if ($c -eq 'approve_on') { $script:dev.AutoApprove = $true }
        return @('Broadcasting: Intent { act=CMD }', 'Broadcast completed: result=0')
    }
    if ($Command -match '^install ') {
        if ($script:adbFailInstall) { return @('Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]') }
        $script:adbInstalled[$global:CompanionPackageName] = $script:bundledVersion
        return @('Performing Streamed Install', 'Success')
    }
    if ($Command -match '^pm list packages (\S+)') {
        $p = $Matches[1]
        if ($script:adbInstalled.ContainsKey($p)) { return @("package:$p") }
        return @()
    }
    if ($Command -match '^dumpsys package (\S+) \| grep versionName') {
        $p = $Matches[1]
        if ($script:adbInstalled.ContainsKey($p)) { return @(('    versionName={0}' -f $script:adbInstalled[$p])) }
        return @()
    }
    if ($Command -eq 'settings get secure enabled_accessibility_services') { return @('null') }
    if ($Command -match 'REVIVE_DONE') { return $script:reviveOut }
    return @('ok')
}
function Get-AdbCmdBroadcasts {
    # The CmdReceiver commands sent so far, in order (settoken, trust_add, setmode...).
    return @($script:adbCmds | ForEach-Object { if ($_ -match '^am broadcast .*--es cmd (\S+)') { $Matches[1] } })
}
function Get-HeadsetBrandModel { param($Device, [string]$adb = '', [switch]$IncludeSerial) return @{ Brand = [string]$Device.Brand; Model = [string]$Device.Model; Serial = [string]$Device.DeviceId } }
function ConvertTo-DiagShellQuoted { param([string]$Text) return ("'" + $Text + "'") }
function Get-ServerLanUrl { param([int]$Port = 8080) return $script:serverLanUrl }
$script:serverLanUrl = 'http://192.168.1.37:8080'

$q3Device = [PSCustomObject]@{ DeviceId = '2G0YC5ZG1W00ZJ'; Model = 'Quest 3'; Brand = 'Oculus'; ConnectionType = 'USB'; IP = '' }
$q3Row    = [PSCustomObject]@{ ID = 3; Name = 'Q3 BLUE'; Brand = 'Oculus'; Model = 'Quest 3'; IPAddress = '192.168.1.243'; SerialNumber = '2G0YC5ZG1W00ZJ' }
$picoRow  = [PSCustomObject]@{ ID = 9; Name = 'PICO 4'; Brand = 'Pico'; Model = 'PICO 4 Ultra'; IPAddress = '192.168.1.250'; SerialNumber = 'PA94100GH1234' }

function Reset-World {
    # Fresh store, fresh fake companion (already ours), fresh call logs.
    param([string]$Token = '')
    $script:kv = @{}
    Reset-CompanionMemos
    $script:dev = New-FakeCompanion -Token $Token
    $script:httpCalls.Clear(); $script:adbCmds.Clear(); $script:logLines.Clear()
    $script:adbOffline = $false; $script:adbFailInstall = $false; $script:adbInstalled = @{}
}

# The shipped APK is read once: the "available" version every upgrade compares against.
$apkInfo = $null
try { $apkInfo = Get-ApkManifestInfo -Path $global:CompanionAPK } catch { $apkInfo = $null }
if ($apkInfo -and $apkInfo.VersionName) { $script:bundledVersion = [string]$apkInfo.VersionName } else { $script:bundledVersion = '1.4.5' }

try {
# ====================================================================== upgrade
if (Test-AreaSelected 'upgrade') {
    Write-Area 'upgrade: from an older companion to the current one'

    $cases = @(
        @('1.1', '1.4.5', 'older'), @('1.4.4', '1.4.5', 'older'), @('1.4.5', '1.4.5', 'ok'),
        @('1.4.10', '1.4.5', 'newer'), @('v1.4.5', '1.4.5', 'ok'), @('', '1.4.5', 'ok'),
        @('1.4', '1.4.0', 'ok'), @('1.3.3', '1.4', 'older'), @('2.0', '1.4.5', 'newer')
    )
    foreach ($c in $cases) {
        $got = Get-CompanionVersionState -Installed $c[0] -Available $c[1]
        Assert-Case ("version state: '{0}' vs '{1}' -> {2}" -f $c[0], $c[1], $c[2]) ($got -eq $c[2]) ("got {0}" -f $got)
    }

    Assert-Case 'shipped APK: manifest readable' ($null -ne $apkInfo) ("path {0}" -f $global:CompanionAPK)
    if ($apkInfo) {
        Assert-Case 'shipped APK: package is the companion package' ([string]$apkInfo.Package -eq $global:CompanionPackageName) ("got {0}" -f $apkInfo.Package)
        $gradle = Join-Path $root 'android_companion\app\build.gradle'
        if (Test-Path -LiteralPath $gradle) {
            $gv = ''; $gc = 0
            foreach ($ln in (Get-Content -LiteralPath $gradle -Encoding UTF8)) {
                if ($ln -match 'versionName\s+"([^"]+)"') { $gv = $Matches[1] }
                if ($ln -match 'versionCode\s+(\d+)') { $gc = [int]$Matches[1] }
            }
            Assert-Case 'shipped APK: versionName matches build.gradle (APK rebuilt)' ([string]$apkInfo.VersionName -eq $gv) ("apk {0} gradle {1}" -f $apkInfo.VersionName, $gv)
            Assert-Case 'shipped APK: versionCode matches build.gradle' ([int64]$apkInfo.VersionCode -eq $gc) ("apk {0} gradle {1}" -f $apkInfo.VersionCode, $gc)
        } else { Skip-Case 'shipped APK vs build.gradle' 'android_companion\app\build.gradle not found' }
    }

    $global:CompanionVersion = '1.0-stale'
    Assert-Case 'bundled version comes from the APK, not the retired config key' ((Get-CompanionBundledVersion) -eq $script:bundledVersion) ("got {0}" -f (Get-CompanionBundledVersion))
    $keepApk = $global:CompanionAPK
    $global:CompanionAPK = Join-Path $scratch 'missing.apk'
    Assert-Case 'bundled version falls back to the config key when the APK is missing' ((Get-CompanionBundledVersion) -eq '1.0-stale')
    $global:CompanionAPK = $keepApk
    $global:CompanionVersion = ''

    Reset-World
    $script:adbInstalled[$global:CompanionPackageName] = '1.1'
    $tools = @(Get-HeadsetAdbToolsStatus -Device $q3Device -Brand 'Oculus')
    $comp = $tools | Where-Object { $_.key -eq 'companion' } | Select-Object -First 1
    Assert-Case 'tools status: old 1.1 installed -> upgrade offered' ($comp -and $comp.installed -and $comp.upgrade -and $comp.installedVersion -eq '1.1' -and $comp.availableVersion -eq $script:bundledVersion) ("installed={0} upgrade={1} avail={2}" -f $comp.installed, $comp.upgrade, $comp.availableVersion)
    $script:adbInstalled[$global:CompanionPackageName] = $script:bundledVersion
    $comp = @(Get-HeadsetAdbToolsStatus -Device $q3Device -Brand 'Oculus') | Where-Object { $_.key -eq 'companion' } | Select-Object -First 1
    Assert-Case 'tools status: current version installed -> no upgrade' ($comp.installed -and -not $comp.upgrade)
    $picoTools = @(Get-HeadsetAdbToolsStatus -Device $q3Device -Brand 'Pico')
    Assert-Case 'tools status: Pico offers the companion only (no ADB Auto Enable, ADR-0038)' ($picoTools.Count -eq 1 -and $picoTools[0].key -eq 'companion')

    # Reinstall over an old provisioned install: install -r -d, then the token over ADB, then the rest.
    Reset-World -Token 'token-of-the-old-install'
    $script:adbInstalled[$global:CompanionPackageName] = '1.1'
    $dev2 = $q3Device.PSObject.Copy(); $dev2.IP = $script:dev.Ip
    $res = Install-VrhmCompanion -Device $dev2 -Mode TLS
    $ourTok = Get-CompanionToken
    $bc = @(Get-AdbCmdBroadcasts)
    $installIdx = -1; for ($i = 0; $i -lt $script:adbCmds.Count; $i++) { if ($script:adbCmds[$i] -match '^install ') { $installIdx = $i; break } }
    $tokIdx = -1; for ($i = 0; $i -lt $script:adbCmds.Count; $i++) { if ($script:adbCmds[$i] -match '--es cmd settoken') { $tokIdx = $i; break } }
    Assert-Case 'upgrade install: ok, every step ok' ([bool]$res.Ok) ("error: {0}" -f $res.Error)
    Assert-Case 'upgrade install: detected as a reinstall' ([bool]$res.Reinstalled)
    Assert-Case 'upgrade install: install -r -d (replace, allow version change)' ($installIdx -ge 0 -and $script:adbCmds[$installIdx] -match '^install -r -d ')
    Assert-Case 'upgrade install: token sent over ADB after the install' ($tokIdx -gt $installIdx)
    Assert-Case 'upgrade install: the fleet token replaces the old one' ($script:dev.Token -eq $ourTok -and $res.Token -eq $ourTok)
    Assert-Case 'upgrade install: serial, allowlist, mode, a11y provisioned' ((@('setserial', 'trust_add', 'setport', 'setmode', 'a11y_on') | Where-Object { $bc -notcontains $_ }).Count -eq 0) ("broadcasts: {0}" -f ($bc -join ','))
    Assert-Case 'upgrade install: usage-stats appop and battery allowlist granted (telemetry v2)' ((@($script:adbCmds | Where-Object { $_ -match 'appops set .* GET_USAGE_STATS allow' }).Count -eq 1) -and (@($script:adbCmds | Where-Object { $_ -match 'deviceidle whitelist \+' }).Count -eq 1))
    $verify = @($res.Steps | Where-Object { $_.Name -eq 'verify' })[0]
    Assert-Case 'upgrade install: verified over HTTP with the new token (tokenSet)' ($verify -and $verify.Ok -and $verify.Detail -match 'tokenSet=True') ("detail: {0}" -f $verify.Detail)
    Assert-Case 'upgrade install: no HTTP call carried another token' (@($script:httpCalls | Where-Object { $_.Path -ne '/health' -and $_.Token -ne $ourTok }).Count -eq 0)
    $ver = Get-HeadsetAppVersion -Device $q3Device -Pkg $global:CompanionPackageName
    Assert-Case 'upgrade install: installed version is now the bundled one' ($ver -eq $script:bundledVersion) ("got {0}" -f $ver)

    Reset-World
    $script:adbInstalled[$global:CompanionPackageName] = '1.1'
    $script:adbFailInstall = $true
    $res = Install-VrhmCompanion -Device $q3Device -Mode TLS
    Assert-Case 'upgrade install refused (signature): stops, reports, sends no token' ((-not $res.Ok) -and ($res.Error -match 'install') -and (@(Get-AdbCmdBroadcasts) -notcontains 'settoken')) ("error: {0}" -f $res.Error)

    # An old companion (< 1.3) has no boot modes in /status: stamped 'unsupported', never pushed.
    Reset-World -Token 'tok'
    $script:CompanionTokenCache = 'tok'
    $script:dev.HasBootMode = $false
    Set-DbKeyValue -Key 'companion_bootmode_global' -Value @{ sig = 'TLS|5555'; gen = 1 }
    $st = @{}
    $pushed = Sync-CompanionBootMode -Headset $q3Row -IP $script:dev.Ip -State $st
    $stamp = Get-DbKeyValue -Key 'companion_bootmode_3'
    Assert-Case 'old companion without boot modes: stamped unsupported, no /adb/mode push' ((-not $pushed) -and $stamp -and $stamp.mode -eq 'unsupported' -and @($script:httpCalls | Where-Object { $_.Path -eq '/adb/mode' }).Count -eq 0) ("stamp {0}" -f $script:kv['companion_bootmode_3'])

    # Telemetry from an app that is not upgraded yet (proto 1, flat fields, 'wattage').
    Reset-World
    $r1 = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 1; Full = $true; Fields = @{ battery = 64; charging = $false; wattage = 3.5; temp = 31.2 } }
    Assert-Case 'proto-1 push (old app) stored, never asked for a full resend' ($r1.Ok -and -not $r1.RequestFull)
    $script:CompanionTelemetryMemo = $null
    $t1 = Get-CompanionTelemetry -HeadsetId 3
    Assert-Case 'proto-1 push reads back fresh, _proto 1' ($t1 -and $t1._proto -eq 1 -and $t1.battery -eq 64)
    $info = [PSCustomObject]@{ Battery = '-'; Charging = $null; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '-'; GpuTemp = '-'; SkinTemp = '-'; BatteryControllerLeft = '-'; BatteryControllerRight = '-' }
    Set-HeadsetInfoFromCompanion -Info $info -Telemetry $t1
    Assert-Case 'legacy wattage (app <= 1.4.2) unplugged -> negative battery power' ($info.BatteryPower -eq '-3.5') ("got {0}" -f $info.BatteryPower)
    Assert-Case 'proto-1 app still needs the /settings bootstrap' (Test-CompanionBootstrapNeeded -HeadsetId 3 -IP $script:dev.Ip -ReportUrl 'http://192.168.1.37:8080/api/companion/telemetry')
}

# ====================================================================== token
if (Test-AreaSelected 'token') {
    Write-Area 'token: pairing and token handling'

    Reset-World
    $t1 = Get-CompanionToken
    Assert-Case 'token: created on first use, 32 hex chars' ($t1 -match '^[0-9a-f]{32}$') ("got {0}" -f $t1)
    Assert-Case 'token: stored in app_kv companion_token' ((Get-DbKeyValue -Key 'companion_token').token -eq $t1)
    $script:CompanionTokenCache = $null
    Assert-Case 'token: stable across restarts (read back, not regenerated)' ((Get-CompanionToken) -eq $t1)
    Reset-CompanionMemos
    $script:kv = @{}
    # Synthetic fixture token, built at run time so secret scanners don't flag a literal.
    $otherToken = 'ab' * 16
    Set-DbKeyValue -Key 'companion_token' -Value @{ token = $otherToken; at = 'x' }
    Assert-Case 'token: another runspace created it first -> that one is used' ((Get-CompanionToken) -eq $otherToken)

    $h = Get-CompanionHttpHeaders -Token 'abc'
    Assert-Case 'header: X-VRHM-Token carries the token' ($h['X-VRHM-Token'] -eq 'abc')
    Assert-Case 'header: no Connection header (PS 5.1 refuses it)' (-not $h.ContainsKey('Connection'))
    Assert-Case 'header: no token -> no header' ((Get-CompanionHttpHeaders -Token '').Count -eq 0)

    Assert-Case 'compare: equal tokens match' (Test-CompanionTokenMatch -Expected 'abcDEF123' -Sent 'abcDEF123')
    Assert-Case 'compare: case-sensitive' (-not (Test-CompanionTokenMatch -Expected 'abcDEF123' -Sent 'abcdef123'))
    Assert-Case 'compare: same length, other value -> no match' (-not (Test-CompanionTokenMatch -Expected 'abcDEF123' -Sent 'abcDEF124'))
    Assert-Case 'compare: other length -> no match' (-not (Test-CompanionTokenMatch -Expected 'abcDEF123' -Sent 'abcDEF12'))
    Assert-Case 'compare: empty expected never matches' (-not (Test-CompanionTokenMatch -Expected '' -Sent ''))
    Assert-Case 'compare: missing header never matches' (-not (Test-CompanionTokenMatch -Expected 'abc' -Sent $null))

    # Pairing over HTTP: a never-provisioned companion fails closed, a provisioned one answers ours only.
    Reset-World -Token ''
    $tok = Get-CompanionToken
    Assert-Case 'pairing: unprovisioned companion refuses /status (fails closed)' ($null -eq (Get-CompanionStatus -IP $script:dev.Ip))
    Assert-Case 'pairing: /health stays open without a token' ((Invoke-CompanionHttpGet -Url ('http://{0}:8765/health' -f $script:dev.Ip)).Code -eq 200)
    $okCmd = Invoke-CompanionCmd -Device $q3Device -Cmd 'settoken' -Extra @('--es', 'token', $tok)
    Assert-Case 'pairing: settoken over ADB delivered' ([bool]$okCmd)
    $st = Get-CompanionStatus -IP $script:dev.Ip
    Assert-Case 'pairing: /status answers with our token, tokenSet' ($st -and [bool]$st.tokenSet)
    Assert-Case 'pairing: every non-/health call carried our token' (@($script:httpCalls | Where-Object { $_.Path -ne '/health' -and $_.Token -ne $tok }).Count -eq 0)
    $script:dev.Token = 'someone-else'
    Assert-Case 'pairing: a companion holding another token answers 401 -> $null' ($null -eq (Get-CompanionStatus -IP $script:dev.Ip))
    Assert-Case 'pairing: 401 is told apart from a timeout' ((Invoke-CompanionHttpGet -Url ('http://{0}:8765/status' -f $script:dev.Ip) -Token $tok).Code -eq 401)

    Reset-World
    Assert-Case 'epoch: starts at 1' ((Get-CompanionTokenEpoch) -eq 1)
    Assert-Case 'epoch: bump -> 2' ((Update-CompanionTokenEpoch) -eq 2 -and (Get-CompanionTokenEpoch) -eq 2)

    Reset-World
    [void](Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '1')
    [void](Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '1')
    $f3 = Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '1'
    Assert-Case 'auth failures: counted (3 within 2 min)' ($f3.Count -eq 3 -and -not $f3.Foreign) ("count {0}" -f $f3.Count)
    $row = Get-DbKeyValue -Key 'companion_auth_fail_3'
    $row.firstAt = [datetime]::UtcNow.AddMinutes(-5).ToString('o')
    Set-DbKeyValue -Key 'companion_auth_fail_3' -Value $row
    Assert-Case 'auth failures: window older than 2 min restarts the count' ((Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '1').Count -eq 1)
    Assert-Case 'auth failures: newer epoch than ours = foreign database' ((Register-CompanionAuthFailure -HeadsetId 4 -SentEpoch '7').Foreign)

    # Self-heal: 3 rejected pushes -> settoken (+ setserial) over ADB, once per 10 min, never foreign.
    Reset-World -Token 'stale-token'
    $tok = Get-CompanionToken
    1..3 | ForEach-Object { [void](Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '1') }
    $did = Invoke-CompanionIdentityHeal -Headset $q3Row -Device $q3Device
    Assert-Case 'heal: token re-sent over ADB after 3 rejected pushes' ($did.Token -and $script:dev.Token -eq $tok)
    Assert-Case 'heal: serial re-sent with it' ((@(Get-AdbCmdBroadcasts)) -contains 'setserial')
    Assert-Case 'heal: one WARNING logged' ((@($script:logLines | Where-Object { $_ -match '^WARNING\|.*token re-sent' })).Count -eq 1)
    Assert-Case 'heal: failure record marked healed' ([bool](Get-DbKeyValue -Key 'companion_auth_fail_3').healedAt)
    $script:adbCmds.Clear()
    1..3 | ForEach-Object { [void](Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '1') }
    $did2 = Invoke-CompanionIdentityHeal -Headset $q3Row -Device $q3Device
    Assert-Case 'heal: not repeated within 10 min' ((-not $did2.Token) -and @(Get-AdbCmdBroadcasts).Count -eq 0)
    Reset-World
    1..3 | ForEach-Object { [void](Register-CompanionAuthFailure -HeadsetId 3 -SentEpoch '9') }
    $did3 = Invoke-CompanionIdentityHeal -Headset $q3Row -Device $q3Device
    Assert-Case 'heal: a companion of another database (foreign epoch) is never healed' ((-not $did3.Token) -and @(Get-AdbCmdBroadcasts) -notcontains 'settoken')

    # Which registry row a push belongs to.
    $known = @(
        [PSCustomObject]@{ ID = 3; Name = 'Q3 BLUE'; SerialNumber = '2G0YC5ZG1W00ZJ'; IPAddress = '192.168.1.243' },
        [PSCustomObject]@{ ID = 5; Name = 'Q3 RED';  SerialNumber = '2G0YC5ZG5400PS'; IPAddress = '192.168.1.244' },
        [PSCustomObject]@{ ID = 6; Name = 'DUP A';   SerialNumber = 'AAAA0001';       IPAddress = '192.168.1.99' },
        [PSCustomObject]@{ ID = 7; Name = 'DUP B';   SerialNumber = 'AAAA0002';       IPAddress = '192.168.1.99' })
    $req = { param($ip) [PSCustomObject]@{ RemoteEndPoint = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Parse($ip), 40000) } }
    $m1 = Resolve-CompanionPushHeadset -Request (& $req '192.168.1.200') -Serial '2G0YC5ZG5400PS' -Known $known
    Assert-Case 'push match: by serial first (whatever the sender address)' ($m1.Row.ID -eq 5 -and $m1.Match -eq 'serial')
    $m2 = Resolve-CompanionPushHeadset -Request (& $req '192.168.1.243') -Serial 'aid-1234567890abcdef' -Known $known
    Assert-Case 'push match: unprovisioned serial -> the ONE row at the sender address' ($m2.Row.ID -eq 3 -and $m2.Match -eq 'address')
    $m3 = Resolve-CompanionPushHeadset -Request (& $req '192.168.1.99') -Serial 'aid-x' -Known $known
    Assert-Case 'push match: two rows on the sender address -> no match' ($null -eq $m3.Row)
    $m4 = Resolve-CompanionPushHeadset -Request (& $req '10.9.9.9') -Serial 'NOPE' -Known $known
    Assert-Case 'push match: unknown serial, unknown address -> no match (route answers 404)' ($null -eq $m4.Row)
}

# ====================================================================== telemetry
if (Test-AreaSelected 'telemetry') {
    Write-Area 'telemetry: push ingest (v2) and read-back'

    $names = @(Get-CompanionTelemetryFieldNames)
    Assert-Case 'fields: wire names include the v2 and local-probe fields' ((@('battery', 'battW', 'sourceW', 'thermalStatus', 'rssi', 'plugged', 'refreshHz') | Where-Object { $names -notcontains $_ }).Count -eq 0)

    Reset-World
    $a = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r1'; Seq = 4; Full = $false; Fields = @{ battery = 80 } }
    Assert-Case 'v2: delta with no stored state -> requestFull' ($a.Ok -and $a.RequestFull)
    $b = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r1'; Seq = 5; Full = $true; Fields = @{ battery = 81; temp = 30.5; cpuTemp = $null }; Cap = [PSCustomObject]@{ appVersion = '1.4.5'; keepaliveSec = 5; hasTls = $true }; StoreAppsSig = 'sig1'; IdMatch = 'serial'; Rtt = 12 }
    Assert-Case 'v2: full push stored, no requestFull' ($b.Ok -and -not $b.RequestFull)
    $c = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r1'; Seq = 6; Full = $false; Fields = @{ temp = 31.0 } }
    $doc = Get-DbKeyValue -Key 'companion_telemetry_3'
    Assert-Case 'v2: delta merges (battery kept, temp updated)' ($c.Ok -and -not $c.RequestFull -and $doc.battery -eq 81 -and $doc.temp -eq 31.0)
    Assert-Case 'v2: explicit null = known absent' (@($doc.absent) -contains 'cpuTemp' -and $null -eq $doc.cpuTemp)
    Assert-Case 'v2: cap, appsSig and rtt kept from the full push' ($doc.cap.appVersion -eq '1.4.5' -and $doc.appsSig -eq 'sig1' -and $doc.rtt -eq 12)
    $g = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r1'; Seq = 9; Full = $false; Fields = @{ battery = 79 } }
    Assert-Case 'v2: seq gap -> gap + requestFull' ($g.Gap -and $g.RequestFull)
    $w = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r1'; Seq = 10; Full = $false; Fields = @{}; Unknown = @('temp') }
    $doc = Get-DbKeyValue -Key 'companion_telemetry_3'
    Assert-Case 'v2: withdrawn field is no longer known' ($w.Ok -and $null -eq $doc.temp -and @($doc.absent) -notcontains 'temp')
    $n = Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r2'; Seq = 1; Full = $false; Fields = @{ temp = 29.0 } }
    $doc = Get-DbKeyValue -Key 'companion_telemetry_3'
    Assert-Case 'v2: new run (app restarted) -> requestFull, old fields not carried' ($n.RequestFull -and $null -eq $doc.battery)
    Assert-Case 'v2: invalid headset id -> not stored' (-not (Update-CompanionTelemetryRow -HeadsetId 0 -Push @{ Proto = 2 }).Ok)

    Reset-World
    [void](Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r1'; Seq = 1; Full = $true; Fields = @{ battery = 87; charging = $true; sourceW = 18.0; battW = 150.0; temp = 36.44; cpuTemp = $null; ctrlLeft = 90 }; AgeMs = @{ battery = 3000 } })
    $script:CompanionTelemetryMemo = $null
    $t = Get-CompanionTelemetry -HeadsetId 3
    Assert-Case 'read: fresh push -> object with _fresh (present + absent)' ($t -and @($t._fresh) -contains 'battery' -and @($t._fresh) -contains 'cpuTemp' -and @($t._absent) -contains 'cpuTemp')
    Assert-Case 'read: per-field age from the device observation time' ($t._age['battery'] -ge 2 -and $t._age['battery'] -le 5) ("age {0}" -f $t._age['battery'])
    Assert-Case 'read: field never pushed is not fresh (ADB fills it)' (@($t._fresh) -notcontains 'gpuTemp')
    $info = [PSCustomObject]@{ Battery = '-'; Charging = $null; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '55.0'; GpuTemp = '-'; SkinTemp = '-'; BatteryControllerLeft = '-'; BatteryControllerRight = '-' }
    $ci = [System.Threading.Thread]::CurrentThread.CurrentCulture
    try {
        [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR')
        Set-HeadsetInfoFromCompanion -Info $info -Telemetry $t
    } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $ci }
    Assert-Case 'info: battery "87 %"' ($info.Battery -eq '87 %') ("got {0}" -f $info.Battery)
    Assert-Case 'info: temperature with a dot under a comma culture' ($info.Temp -eq '36.4') ("got {0}" -f $info.Temp)
    Assert-Case 'info: charger rating from sourceW' ($info.ChargingWattage -eq '18') ("got {0}" -f $info.ChargingWattage)
    Assert-Case 'info: battery power clamped to 100 W' ($info.BatteryPower -eq '100.0') ("got {0}" -f $info.BatteryPower)
    Assert-Case 'info: known-absent field shown as "-"' ($info.CpuTemp -eq '-')
    Assert-Case 'info: controller "90 %"' ($info.BatteryControllerLeft -eq '90 %')

    $doc = Get-DbKeyValue -Key 'companion_telemetry_3'
    $doc.at = [datetime]::UtcNow.AddSeconds(-30).ToString('o')
    Set-DbKeyValue -Key 'companion_telemetry_3' -Value $doc
    $script:CompanionTelemetryMemo = $null
    Assert-Case 'read: push older than the stale window -> $null (ADB takes over)' ($null -eq (Get-CompanionTelemetry -HeadsetId 3))
    $doc | Add-Member -NotePropertyName cap -NotePropertyValue ([PSCustomObject]@{ keepaliveSec = 20 }) -Force
    Set-DbKeyValue -Key 'companion_telemetry_3' -Value $doc
    $script:CompanionTelemetryMemo = $null
    Assert-Case 'read: window widened to 2.5 x keepaliveSec' ($null -ne (Get-CompanionTelemetry -HeadsetId 3))
    Set-DbKeyValue -Key 'companion_telemetry_3' -Value ([PSCustomObject]@{ proto = 2; run = 'r1'; seq = 2; absent = @(); at = [datetime]::UtcNow.ToString('o') })
    $script:CompanionTelemetryMemo = $null
    Assert-Case 'read: keepalive-only document is not fresh' ($null -eq (Get-CompanionTelemetry -HeadsetId 3))

    Reset-World
    $cfg = Get-CompanionServerConfig -HeadsetId 3 -Hot $true -AppsSig 'sig9'
    Assert-Case 'server config: proto 2, ok, id, keepalive 5 s, tokenEpoch' ($cfg.ok -and $cfg.proto -eq 2 -and $cfg.id -eq 3 -and $cfg.keepaliveSec -eq 5 -and $cfg.tokenEpoch -ge 1 -and $cfg.hot -and $cfg.appsSig -eq 'sig9')
    Assert-Case 'server config: interval at least 1 s, staleSec from config' ($cfg.intervalSec -ge 1 -and $cfg.staleSec -eq 10)
    Assert-Case 'server config: -Slow (rate guard) doubles the interval, minimum 2 s' ((Get-CompanionServerConfig -HeadsetId 3 -Slow).intervalSec -ge 2)
    Assert-Case 'server config: carries no token' (-not $cfg.ContainsKey('token'))

    Reset-World
    Add-CompanionPushStat -HeadsetId 3 -Kind ok -Bytes 200 -HandlerMs 4
    Assert-Case 'rate guard: a push right after a processed one is too soon' (Test-CompanionPushTooSoon -HeadsetId 3)
    Start-Sleep -Milliseconds 260
    Assert-Case 'rate guard: 250 ms later it is accepted' (-not (Test-CompanionPushTooSoon -HeadsetId 3))
    Add-CompanionPushStat -HeadsetId 3 -Kind dropped -Bytes 100
    1..3 | ForEach-Object { Add-CompanionPushStat -HeadsetId 3 -Kind '401' }
    $ps = Get-CompanionPushStats -HeadsetId 3
    Assert-Case 'push stats: counts, dropped, 401s' ($ps.Count -eq 2 -and $ps.Dropped -eq 1 -and $ps.N401 -eq 3)
    Assert-Case 'push stats: 3 x 401 within 2 min = token drift' ([bool]$ps.TokenDrift)
    Add-CompanionPushStat -HeadsetId 3 -Kind ok
    Assert-Case 'push stats: a good push clears the drift' (-not (Get-CompanionPushStats -HeadsetId 3).TokenDrift)
    $sum = Get-CompanionPushSummary -HeadsetId 3
    Assert-Case 'push summary: status fields present (no push row -> age -1)' ($sum.push_count -eq 3 -and $sum.companion_age_ms -eq -1 -and $sum.ContainsKey('token_drift'))
}

# ====================================================================== keepawake
if (Test-AreaSelected 'keepawake') {
    Write-Area 'keepawake: "Keep headset awake" switch'

    $script:pxCalls = New-Object System.Collections.ArrayList
    $script:sessionCalls = New-Object System.Collections.ArrayList
    $script:resolveDevice = $q3Device
    $script:pxOk = $true
    function Resolve-HeadsetAdbDevice { param($Headset) return $script:resolveDevice }
    function Set-HeadsetProximitySensorOverride { param($Device, [switch]$Clear) [void]$script:pxCalls.Add($(if ($Clear) { 'clear' } else { 'set' })); return $script:pxOk }
    function Set-HeadsetSessionSettings { param([int]$HeadsetId, $Reapply = $null, [hashtable]$Desired = @{}) [void]$script:sessionCalls.Add(@{ Id = $HeadsetId; Reapply = $Reapply; Desired = $Desired }); return $true }

    Reset-World -Token 'tok'
    $script:CompanionTokenCache = 'tok'
    Assert-Case 'default: keep awake is ON when no wish is stored' ((Get-HeadsetKeepAwake -HeadsetId 3) -and -not (Get-HeadsetKeepAwake -HeadsetId 3 -Stored))

    $r = Set-HeadsetKeepAwake -Headset $q3Row -Enabled $false
    Assert-Case 'companion up: applied through the companion' ($r.Ok -and $r.Applied -and $r.Via -eq 'companion') ("via {0} err {1}" -f $r.Via, $r.Error)
    Assert-Case 'companion up: POST /settings keep_awake=false with our token' (@($script:httpCalls | Where-Object { $_.Path -eq '/settings' -and $_.Token -eq 'tok' -and $_.Body -and $_.Body.PSObject.Properties['keep_awake'] -and -not [bool]$_.Body.keep_awake }).Count -eq 1)
    Assert-Case 'companion up: the companion now reports keep awake off' (-not $script:dev.KeepAwake)
    Assert-Case 'companion up: no ADB proximity override used' ($script:pxCalls.Count -eq 0)
    Assert-Case 'wish stored (OFF) and read back' ((-not (Get-HeadsetKeepAwake -HeadsetId 3 -NoMemo)) -and (Get-HeadsetKeepAwake -HeadsetId 3 -Stored -NoMemo))

    $script:dev.Up = $false
    $r = Set-HeadsetKeepAwake -Headset $q3Row -Enabled $true
    Assert-Case 'companion missing, Meta: falls back to the ADB proximity override' ($r.Ok -and $r.Applied -and $r.Via -eq 'adb' -and $script:pxCalls[$script:pxCalls.Count - 1] -eq 'set') ("via {0} err {1}" -f $r.Via, $r.Error)
    Assert-Case 'ADB path: re-apply after reboot recorded (proxKeepAwake, ADR-0040)' (@($script:sessionCalls | Where-Object { $_.Desired.proxKeepAwake -eq $true -and $_.Reapply -eq $true }).Count -eq 1)
    $r = Set-HeadsetKeepAwake -Headset $q3Row -Enabled $false
    Assert-Case 'ADB path: switching off clears the override' ($r.Via -eq 'adb' -and $script:pxCalls[$script:pxCalls.Count - 1] -eq 'clear')

    $script:dev.Up = $true; $script:dev.RefuseSettings = $true
    $r = Set-HeadsetKeepAwake -Headset $q3Row -Enabled $true
    Assert-Case 'companion refuses the setting: ADB fallback still applies it' ($r.Applied -and $r.Via -eq 'adb')
    $script:dev.RefuseSettings = $false

    $script:dev.Up = $false
    $r = Set-HeadsetKeepAwake -Headset $picoRow -Enabled $true
    Assert-Case 'Pico without companion: wish stored, not applied, explained' ($r.Ok -and -not $r.Applied -and $r.Error -match 'Pico')

    $script:resolveDevice = $null; $script:sessionCalls.Clear()
    $r = Set-HeadsetKeepAwake -Headset $q3Row -Enabled $true
    Assert-Case 'unreachable headset: wish stored, not applied' ($r.Ok -and -not $r.Applied -and $r.Error -match 'not reachable')
    Assert-Case 'unreachable headset: re-apply still recorded for the next boot' ($script:sessionCalls.Count -eq 1)
    $script:resolveDevice = $q3Device

    Remove-HeadsetKeepAwake -HeadsetId 3
    Assert-Case 'Remove-HeadsetKeepAwake: back to the default (ON, nothing stored)' ((Get-HeadsetKeepAwake -HeadsetId 3 -NoMemo) -and -not $script:kv.ContainsKey('headset_keep_awake_3'))
    Assert-Case 'invalid headset: refused, nothing stored' (-not (Set-HeadsetKeepAwake -Headset ([PSCustomObject]@{ ID = 0 }) -Enabled $true).Ok)
}

# ====================================================================== approve
if (Test-AreaSelected 'approve') {
    Write-Area 'approve: auto-approve of the "allow debugging" popup'

    Reset-World -Token 'tok'
    $script:CompanionTokenCache = 'tok'
    Assert-Case 'fingerprint: MD5 of the decoded adb key, as Horizon shows it' ((Get-VrhmAdbKeyFingerprint) -eq $keyFp) ("got {0}" -f (Get-VrhmAdbKeyFingerprint))
    Assert-Case 'fingerprint: explicit path wins' ((Get-VrhmAdbKeyFingerprint -PubKeyPath (Join-Path $vault 'adbkey.pub')) -eq $keyFp)
    $empty = Join-Path $scratch 'empty'; New-Item -ItemType Directory -Path $empty -Force | Out-Null
    $env:ANDROID_VAULT = $empty; $env:ANDROID_SDK_HOME = $empty; $env:USERPROFILE = $empty; $env:HOME = $empty
    try { $noFp = Get-VrhmAdbKeyFingerprint } finally {
        $env:ANDROID_VAULT = $vault; $env:ANDROID_SDK_HOME = $savedEnv.ANDROID_SDK_HOME; $env:USERPROFILE = $savedEnv.USERPROFILE; $env:HOME = $savedEnv.HOME
    }
    Assert-Case 'fingerprint: no adbkey.pub anywhere -> $null, no throw' ($null -eq $noFp)

    Assert-Case '/approve on' ((Set-CompanionApprove -IP $script:dev.Ip -Enabled $true -Token 'tok') -and $script:dev.AutoApprove)
    Assert-Case '/approve off' ((Set-CompanionApprove -IP $script:dev.Ip -Enabled $false -Token 'tok') -and -not $script:dev.AutoApprove)
    Assert-Case '/approve with a wrong token -> $false, unchanged' ((-not (Set-CompanionApprove -IP $script:dev.Ip -Enabled $true -Token 'bad')) -and -not $script:dev.AutoApprove)
    $l1 = Set-CompanionTrustedKeys -IP $script:dev.Ip -Add $keyFp -Token 'tok'
    Assert-Case '/approve/trust add -> list holds the key' (@($l1) -contains $keyFp)
    $l2 = Set-CompanionTrustedKeys -IP $script:dev.Ip -Clear -Set @('AA:BB', 'CC:DD') -Token 'tok'
    Assert-Case '/approve/trust clear + set -> exactly the set' (@($l2).Count -eq 2 -and @($l2) -contains 'AA:BB' -and @($l2) -notcontains $keyFp)
    $script:dev.Up = $false
    Assert-Case '/approve/trust unreachable -> $null' ($null -eq (Set-CompanionTrustedKeys -IP $script:dev.Ip -Add 'EE:FF' -Token 'tok'))

    Reset-World
    $res = Install-VrhmCompanion -Device $q3Device -Mode TLS -AutoApprove -ResetAllowlist -TrustedFingerprints @('11:22:33')
    $bc = @(Get-AdbCmdBroadcasts)
    $clearIdx = [array]::IndexOf($bc, 'trust_clear'); $addIdx = [array]::IndexOf($bc, 'trust_add')
    Assert-Case 'install -ResetAllowlist: trust_clear before the first trust_add' ($clearIdx -ge 0 -and $addIdx -gt $clearIdx) ("broadcasts: {0}" -f ($bc -join ','))
    Assert-Case 'install: this PC key and the extra key allowlisted' ($script:dev.Trusted.Contains($keyFp) -and $script:dev.Trusted.Contains('11:22:33') -and $res.Fingerprint -eq $keyFp)
    Assert-Case 'install -AutoApprove: approve_on sent, companion approves' (($bc -contains 'approve_on') -and $script:dev.AutoApprove)
    Reset-World
    [void](Install-VrhmCompanion -Device $q3Device -Mode TLS)
    Assert-Case 'install without -AutoApprove: approve_on NOT sent, keys only added' ((@(Get-AdbCmdBroadcasts) -notcontains 'approve_on') -and (@(Get-AdbCmdBroadcasts) -notcontains 'trust_clear'))
}

# ====================================================================== discovery
if (Test-AreaSelected 'discovery') {
    Write-Area 'discovery: UDP probe and reply validation (loopback, test port)'

    $script:identityCalls = New-Object System.Collections.ArrayList
    function Set-HeadsetIdentity { param([string]$SerialNumber, [string]$IPAddress, [string]$Model = '', [string]$Source = '') [void]$script:identityCalls.Add([PSCustomObject]@{ Serial = $SerialNumber; Ip = $IPAddress; Source = $Source }); return $true }
    # Confine the probe: only loopback as "local" + broadcast target. Replies come from 127.0.0.2,
    # which is then a non-local sender like a headset on the LAN.
    $seed = {
        $script:CompanionLocalIpCache = @('192.0.2.254'); $script:CompanionLocalIpCacheAt = [datetime]::UtcNow
        $script:CompanionBcastCache = @('127.0.0.1'); $script:CompanionBcastCacheAt = Get-Date
    }
    $testPort = 55656

    $responder = {
        param([int]$Port, [string[]]$Payloads, [int]$DelayMs)
        $u = $null
        try {
            $u = New-Object System.Net.Sockets.UdpClient
            $u.Client.Bind([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Parse('127.0.0.2'), 0))
        } catch { return ('BINDFAIL: ' + $_.Exception.Message) }
        try {
            Start-Sleep -Milliseconds $DelayMs
            $dst = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Loopback, $Port)
            foreach ($p in $Payloads) {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($p)
                [void]$u.Send($bytes, $bytes.Length, $dst)
                Start-Sleep -Milliseconds 40
            }
            return 'SENT'
        } catch { return ('SENDFAIL: ' + $_.Exception.Message) }
        finally { if ($u) { $u.Close() } }
    }
    $reply = { param($h) ConvertTo-Json -InputObject $h -Compress }
    $payloads = @(
        (& $reply @{ type = 'VRHM_COMPANION'; serial = 'NRTFAKE0001'; model = 'Quest 3'; ip = '127.0.0.2'; companion_port = 8765; auto_adb_wifi = $true; adb_wifi_enabled = $true; version = '1.4.5' }),
        (& $reply @{ type = 'VRHM_COMPANION'; serial = 'NRTFAKE0002'; model = 'Quest 3'; ip = '192.168.1.99'; companion_port = 8765 }),
        (& $reply @{ type = 'VRHM_COMPANION'; serial = 'bad serial!'; model = 'Quest 3'; ip = '127.0.0.2'; companion_port = 8765 }),
        (& $reply @{ type = 'OTHER'; serial = 'NRTFAKE0004'; model = 'Quest 3'; ip = '127.0.0.2'; companion_port = 8765 }),
        'this is not json',
        (& $reply @{ type = 'VRHM_COMPANION'; serial = ''; model = 'Quest 3'; ip = '127.0.0.2'; companion_port = 8765 })
    )

    function Invoke-DiscoveryWithResponder {
        param([switch]$NoHeal)
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript($responder.ToString()).AddArgument($testPort).AddArgument($payloads).AddArgument(700)
        $h = $ps.BeginInvoke()
        try {
            & $seed
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $found = @(Invoke-CompanionDiscovery -TimeoutMs 2500 -UdpPort $testPort -NoHeal:$NoHeal)
            $sw.Stop()
            $out = @($ps.EndInvoke($h)) -join ' '
        } finally { $ps.Dispose() }
        return @{ Found = $found; Responder = $out; Ms = $sw.ElapsedMilliseconds }
    }

    Reset-World
    $d1 = Invoke-DiscoveryWithResponder -NoHeal
    if ($d1.Responder -notmatch '^SENT') {
        Skip-Case 'discovery reply validation' ("loopback responder unavailable: {0}" -f $d1.Responder)
    } else {
        $fake = @($d1.Found | Where-Object { [string]$_.Serial -like 'NRTFAKE*' })
        Assert-Case 'discovery: a valid reply is kept' (@($fake | Where-Object { $_.Serial -eq 'NRTFAKE0001' }).Count -ge 1) ("found: {0}" -f (($d1.Found | ForEach-Object { $_.Serial }) -join ','))
        $ok = $fake | Where-Object { $_.Serial -eq 'NRTFAKE0001' } | Select-Object -First 1
        Assert-Case 'discovery: reply fields mapped (ip, port, model, version)' ($ok -and $ok.IP -eq '127.0.0.2' -and $ok.CompanionPort -eq 8765 -and $ok.Model -eq 'Quest 3' -and $ok.Version -eq '1.4.5' -and $ok.AutoAdbWifi)
        Assert-Case 'discovery: claimed ip different from the sender -> ignored (anti-spoofing)' (@($fake | Where-Object { $_.Serial -eq 'NRTFAKE0002' }).Count -eq 0 -and (Test-LogMatch 'claimed ip 192\.168\.1\.99 differs'))
        Assert-Case 'discovery: invalid serial -> ignored' (@($d1.Found | Where-Object { $_.Serial -eq 'bad serial!' }).Count -eq 0 -and (Test-LogMatch 'invalid serial'))
        Assert-Case 'discovery: other message type -> ignored' (@($fake | Where-Object { $_.Serial -eq 'NRTFAKE0004' }).Count -eq 0)
        Assert-Case 'discovery: garbage datagram does not stop the loop' ((Test-LogMatch 'parse error') -and $ok)
        Assert-Case 'discovery: our own probe looping back is ignored' (@($d1.Found | Where-Object { $_.IP -eq '127.0.0.1' }).Count -eq 0)
        Assert-Case 'discovery: one overall deadline (no re-armed waits)' ($d1.Ms -lt 4500) ("took {0} ms" -f $d1.Ms)
        Assert-Case 'discovery -NoHeal: the registry is not written' ($script:identityCalls.Count -eq 0)

        $script:logLines.Clear()
        $d2 = Invoke-DiscoveryWithResponder
        $heals = @($script:identityCalls | Where-Object { $_.Serial -like 'NRTFAKE*' })
        Assert-Case 'discovery heal: IP drift healed through Set-HeadsetIdentity (source companion)' ($heals.Count -ge 1 -and $heals[0].Serial -eq 'NRTFAKE0001' -and $heals[0].Ip -eq '127.0.0.2' -and $heals[0].Source -eq 'companion')
        Assert-Case 'discovery heal: rejected replies never reach the registry' (@($heals | Where-Object { $_.Serial -ne 'NRTFAKE0001' }).Count -eq 0)
    }

    # 1.3.3 regression: the bind failed ("only one usage of each socket address") while another
    # discovery socket held the port, which disabled the feature. It must bind and run.
    Reset-World
    $blocker = New-Object System.Net.Sockets.UdpClient
    try {
        $blocker.Client.SetSocketOption([System.Net.Sockets.SocketOptionLevel]::Socket, [System.Net.Sockets.SocketOptionName]::ReuseAddress, $true)
        $blocker.Client.Bind([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, $testPort + 1))
        & $seed
        $r = @(Invoke-CompanionDiscovery -TimeoutMs 400 -UdpPort ($testPort + 1) -NoHeal)
        Assert-Case 'discovery: binds while another discovery socket holds the port (ReuseAddress)' (-not (Test-LogMatch '^WARNING\|Invoke-CompanionDiscovery: error')) (($script:logLines | Where-Object { $_ -match 'error' }) -join ' / ')
        Assert-Case 'discovery: probe sent to the directed broadcast list and 255.255.255.255' (Test-LogMatch 'probe sent to 127\.0\.0\.1, 255\.255\.255\.255')
    } finally { $blocker.Close() }
}

# ====================================================================== fallback
if (Test-AreaSelected 'fallback') {
    Write-Area 'fallback: companion missing or stopped -> ADB'

    Reset-World
    $global:ADB_info_source = 'companion'
    Assert-Case 'info source: global companion, no override -> companion' ((Resolve-HeadsetInfoSource -HeadsetId 3) -eq 'companion')
    Assert-Case 'info source: per-headset adb override wins' ((Set-HeadsetInfoSource -HeadsetId 3 -Source 'adb') -and (Resolve-HeadsetInfoSource -HeadsetId 3) -eq 'adb')
    foreach ($s in @('tls', 'classic')) {
        [void](Set-HeadsetInfoSource -HeadsetId 3 -Source $s)
        Assert-Case ("info source: '{0}' override resolves to adb telemetry" -f $s) ((Resolve-HeadsetInfoSource -HeadsetId 3) -eq 'adb')
    }
    Assert-Case 'info source: invalid value refused' (-not (Set-HeadsetInfoSource -HeadsetId 3 -Source 'bogus'))
    [void](Set-HeadsetInfoSource -HeadsetId 3 -Source 'default')
    Assert-Case 'info source: default removes the override' ((Get-HeadsetInfoSource -HeadsetId 3 -NoMemo) -eq 'default' -and -not $script:kv.ContainsKey('headset_info_source_3'))
    $global:ADB_info_source = 'adb'
    Assert-Case 'info source: global adb -> adb' ((Resolve-HeadsetInfoSource -HeadsetId 3) -eq 'adb')
    [void](Set-HeadsetInfoSource -HeadsetId 3 -Source 'companion')
    Assert-Case 'info source: companion override under global adb -> companion' ((Resolve-HeadsetInfoSource -HeadsetId 3) -eq 'companion')
    $global:ADB_info_source = $null
    [void](Set-HeadsetInfoSource -HeadsetId 3 -Source 'default')
    Assert-Case 'info source: unset global (runspace without config) -> adb' ((Resolve-HeadsetInfoSource -HeadsetId 3) -eq 'adb')
    $script:kv['headset_info_source_3'] = '{"source":"weird"}'
    Assert-Case 'info source: unknown stored value reads as default' ((Get-HeadsetInfoSource -HeadsetId 3 -NoMemo) -eq 'default')
    $global:ADB_info_source = 'companion'

    Reset-World -Token 'tok'
    $script:CompanionTokenCache = 'tok'
    $script:dev.Up = $false
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $ci = Get-CompanionInfo -IP $script:dev.Ip
    $cs = Get-CompanionStatus -IP $script:dev.Ip
    Assert-Case 'companion not running: /info and /status give $null, no throw' ($null -eq $ci -and $null -eq $cs)
    Assert-Case 'companion not running: ownership unreachable' ((Get-CompanionOwnership -IP $script:dev.Ip).State -eq 'unreachable')
    Assert-Case 'companion not running: no telemetry -> ADB polls everything' ($null -eq (Get-CompanionTelemetry -HeadsetId 3))
    $script:dev.Up = $true

    $tools = @(Get-HeadsetAdbToolsStatus -Device $q3Device -Brand 'Oculus')
    $comp = $tools | Where-Object { $_.key -eq 'companion' } | Select-Object -First 1
    Assert-Case 'companion not installed: reported not installed, no upgrade flag' ((-not $comp.installed) -and (-not $comp.upgrade) -and $comp.installedVersion -eq '')

    # Partial push: what the push does not carry is read over ADB (the poll runspace's gap test).
    [void](Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r'; Seq = 1; Full = $true; Fields = @{ battery = 50; charging = $false; temp = 30 } })
    $script:CompanionTelemetryMemo = $null
    $t = Get-CompanionTelemetry -HeadsetId 3
    $fresh = @($t._fresh)
    $gapBatt = -not (($fresh -contains 'battery') -and ($fresh -contains 'charging') -and ($fresh -contains 'temp'))
    $gapThermal = -not (($fresh -contains 'cpuTemp') -and ($fresh -contains 'gpuTemp') -and ($fresh -contains 'skinTemp'))
    Assert-Case 'partial push: battery from the companion, thermal gap read over ADB' ((-not $gapBatt) -and $gapThermal)

    # Revive: the app was force-stopped (pushes stopped > 60 s) -> one ADB script restarts it.
    Reset-World
    $old = [PSCustomObject]@{ at = [datetime]::UtcNow.AddSeconds(-120).ToString('o') }
    $script:reviveOut = @('REVIVE_START', 'REVIVE_DONE')
    $rv = Invoke-CompanionRevive -Headset $q3Row -Device $q3Device -Doc $old
    Assert-Case 'revive: silent > 60 s -> restarted over ADB, one WARNING' ($rv.Attempted -and $rv.Started -and (Test-LogMatch '^WARNING\|Companion on Q3 BLUE: app was stopped'))
    Assert-Case 'revive: the script starts the service with -f 0x20 (stopped packages)' (@($script:adbCmds | Where-Object { $_ -match 'am broadcast -f 0x20 .*--es cmd start' }).Count -eq 1)
    $rv2 = Invoke-CompanionRevive -Headset $q3Row -Device $q3Device -Doc $old
    Assert-Case 'revive: at most once per 3 min' (-not $rv2.Attempted)
    $fresh = [PSCustomObject]@{ at = [datetime]::UtcNow.AddSeconds(-5).ToString('o') }
    $script:CompanionReviveState = $null
    Assert-Case 'revive: pushes still fresh -> nothing done' (-not (Invoke-CompanionRevive -Headset $q3Row -Device $q3Device -Doc $fresh).Attempted)
    $script:reviveOut = @('REVIVE_DONE')
    $script:CompanionReviveState = $null
    $script:logLines.Clear()
    $rv3 = Invoke-CompanionRevive -Headset $q3Row -Device $q3Device -Doc $old
    Assert-Case 'revive: service already running -> attempted, nothing started, no WARNING' ($rv3.Attempted -and -not $rv3.Started -and -not (Test-LogMatch '^WARNING\|.*app was stopped'))
    $script:adbOffline = $true; $script:CompanionReviveState = $null
    Assert-Case 'revive: ADB unreachable -> no throw' (-not (Invoke-CompanionRevive -Headset $q3Row -Device $q3Device -Doc $old).Started)
}

# ====================================================================== ipchange
if (Test-AreaSelected 'ipchange') {
    Write-Area 'ipchange: the VRHM server changed IP (fix of 2026-11-09)'

    $ourOld = 'http://192.168.1.37:8080/api/companion/telemetry'
    $ourNew = 'http://192.168.1.60:8080/api/companion/telemetry'
    $h200 = [PSCustomObject]@{ version = '1.4.5'; versionCode = 16; reportHost = '192.168.1.37:8080' }
    $o = ConvertTo-CompanionOwnership -HealthCode 200 -StatusCode 200 -Health $h200 -Status ([PSCustomObject]@{ reportUrl = $ourOld }) -OurUrl $ourNew
    Assert-Case 'ownership: our token accepted + stale report address -> ours (was foreign before the fix)' ($o.State -eq 'ours' -and $o.Reason -eq 'report address is stale' -and $o.ReportUrl -eq $ourOld) ("state {0} reason {1}" -f $o.State, $o.Reason)
    $o = ConvertTo-CompanionOwnership -HealthCode 200 -StatusCode 200 -Health $h200 -Status ([PSCustomObject]@{ reportUrl = $ourNew + '/' }) -OurUrl $ourNew
    Assert-Case 'ownership: same address (trailing slash) -> ours, no reason' ($o.State -eq 'ours' -and -not $o.Reason)
    $o = ConvertTo-CompanionOwnership -HealthCode 200 -StatusCode 401 -Health $h200 -OurUrl $ourNew
    Assert-Case 'ownership: 401 with our token -> foreign, version kept from /health' ($o.State -eq 'foreign' -and $o.Version -eq '1.4.5' -and $o.ReportUrl -eq '192.168.1.37:8080')
    Assert-Case 'ownership: no /health -> unreachable' ((ConvertTo-CompanionOwnership -HealthCode 0).State -eq 'unreachable')
    Assert-Case 'ownership: other status code -> unknown' ((ConvertTo-CompanionOwnership -HealthCode 200 -StatusCode 500 -Health $h200).State -eq 'unknown')

    # End to end with the fake companion: it still reports to the OLD address of this server.
    Reset-World -Token 'tok'
    $script:CompanionTokenCache = 'tok'
    $script:dev.ReportUrl = $ourOld
    $script:serverLanUrl = 'http://192.168.1.60:8080'
    Assert-Case 'report url: built from the current LAN address' ((Get-CompanionReportUrl) -eq $ourNew)
    $own = Get-CompanionOwnership -IP $script:dev.Ip
    Assert-Case 'ownership (live): ours with a stale address after the IP change' ($own.State -eq 'ours' -and $own.Reason -eq 'report address is stale')
    $script:dev.Token = 'other-server'
    Assert-Case 'ownership (live): another server token -> foreign (never re-pointed)' ((Get-CompanionOwnership -IP $script:dev.Ip).State -eq 'foreign')
    $script:dev.Token = 'tok'

    # Bootstrap decision of the poll runspace: a fresh proto-2 app needs no /settings push, until the
    # server URL changes.
    [void](Update-CompanionTelemetryRow -HeadsetId 3 -Push @{ Proto = 2; Run = 'r'; Seq = 1; Full = $true; Fields = @{ battery = 70 } })
    $script:CompanionTelemetryMemo = $null
    Assert-Case 'bootstrap: first sight of the URL, fresh proto-2 pushes -> not needed' (-not (Test-CompanionBootstrapNeeded -HeadsetId 3 -IP $script:dev.Ip -ReportUrl $ourOld))
    Assert-Case 'bootstrap: server URL changed -> needed' (Test-CompanionBootstrapNeeded -HeadsetId 3 -IP $script:dev.Ip -ReportUrl $ourNew)
    Assert-Case 'bootstrap: same new URL next cycle -> not needed again' (-not (Test-CompanionBootstrapNeeded -HeadsetId 3 -IP $script:dev.Ip -ReportUrl $ourNew))
    $doc = Get-DbKeyValue -Key 'companion_telemetry_3'; $doc.at = [datetime]::UtcNow.AddMinutes(-6).ToString('o'); Set-DbKeyValue -Key 'companion_telemetry_3' -Value $doc
    $script:CompanionTelemetryMemo = $null
    Assert-Case 'bootstrap: nothing pushed for 5 min (pushes going to the old address) -> needed' (Test-CompanionBootstrapNeeded -HeadsetId 3 -IP $script:dev.Ip -ReportUrl $ourNew)

    # Re-pointing.
    $script:httpCalls.Clear()
    Assert-Case 're-point: report target pushed to the new address' ((Set-CompanionReportTarget -IP $script:dev.Ip -ReportUrl $ourNew) -and $script:dev.ReportUrl -eq $ourNew)
    $push = @($script:httpCalls | Where-Object { $_.Path -eq '/settings' })[0]
    Assert-Case 're-point: /settings carries report_url + interval with our token' ($push -and $push.Body.report_url -eq $ourNew -and $push.Body.report_interval_sec -eq 1 -and $push.Token -eq 'tok')
    $script:httpCalls.Clear()
    Assert-Case 're-point: same target again -> no HTTP (memo)' ((Set-CompanionReportTarget -IP $script:dev.Ip -ReportUrl $ourNew) -and $script:httpCalls.Count -eq 0)
    $script:dev.ReportUrl = $ourOld
    $script:CompanionReportMemo[$script:dev.Ip].CheckAt = [datetime]::UtcNow.AddMinutes(-6)
    [void](Set-CompanionReportTarget -IP $script:dev.Ip -ReportUrl $ourNew)
    Assert-Case 're-point: 5-min check sees a stored address that differs -> re-pushed' ($script:dev.ReportUrl -eq $ourNew -and @($script:httpCalls | Where-Object { $_.Path -eq '/settings' }).Count -eq 1)
    $script:dev.Up = $false
    $script:CompanionReportMemo = $null
    $script:httpCalls.Clear()
    $f1 = Set-CompanionReportTarget -IP $script:dev.Ip -ReportUrl $ourNew
    $n1 = $script:httpCalls.Count
    $f2 = Set-CompanionReportTarget -IP $script:dev.Ip -ReportUrl $ourNew
    Assert-Case 're-point: unreachable -> $false, then back-off (no new HTTP)' ((-not $f1) -and (-not $f2) -and $script:httpCalls.Count -eq $n1)
    Assert-Case 're-point: -Force ignores the back-off' ((-not (Set-CompanionReportTarget -IP $script:dev.Ip -ReportUrl $ourNew -Force)) -and $script:httpCalls.Count -gt $n1)
    $script:dev.Up = $true
    $script:serverLanUrl = ''
    Assert-Case 're-point: no LAN address -> nothing pushed' (-not (Set-CompanionReportTarget -IP $script:dev.Ip))
    $script:serverLanUrl = 'http://192.168.1.60:8080'

    # Operator re-attach (companion of another server, or token lost): token over ADB, then the URL.
    Reset-World -Token 'other-server'
    $script:dev.ReportUrl = 'http://10.0.0.5:8080/api/companion/telemetry'
    $tok = Get-CompanionToken
    $ra = Invoke-CompanionReattach -Headset $q3Row -Device $q3Device
    Assert-Case 're-attach: ours, token and report address re-pointed' ($ra.Ok -and $ra.State -eq 'ours' -and $script:dev.Token -eq $tok -and $script:dev.ReportUrl -eq $ourNew) ("state {0} err {1}" -f $ra.State, $ra.Error)
    Assert-Case 're-attach: ownership stored' ((Get-CompanionOwnerState -HeadsetId 3).state -eq 'ours')
    Reset-World -Token 'other-server'
    $script:adbOffline = $true
    $ra = Invoke-CompanionReattach -Headset $q3Row -Device $q3Device
    Assert-Case 're-attach: ADB down -> refused before any HTTP' ((-not $ra.Ok) -and $ra.Error -and @($script:httpCalls | Where-Object { $_.Path -eq '/settings' }).Count -eq 0)
}
}
finally {
    $env:ANDROID_VAULT = $savedEnv.ANDROID_VAULT; $env:ANDROID_SDK_HOME = $savedEnv.ANDROID_SDK_HOME
    $env:USERPROFILE = $savedEnv.USERPROFILE; $env:HOME = $savedEnv.HOME
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("{0} case(s), {1} failed, {2} skipped" -f $script:count, $script:fails, $script:skips)
if ($script:fails -gt 0) { exit 1 } else { exit 0 }
