#Requires -Version 5.1
<#
.SYNOPSIS
    Section 83 - VRHM Companion lifecycle (ADR-0042, ADR-0043): upgrade, token pairing, telemetry push,
    "Keep headset awake", auto-approve, UDP discovery, fallback to ADB, server IP change.

.DESCRIPTION
    Dot-sourced by scripts\Invoke-NonRegressionTests.ps1 inside a section context.

    Part 1 - no headset needed (also at Light depth):
      1. The headset-free unit suite scripts\Test-CompanionLifecycle.ps1 (run from the DEV tree:
         scripts\ is not shipped in a release). It covers the areas below with fakes; section 84
         runs scripts\Test-Companion.ps1 (server side). The section fails when it fails.
      2. The shipped companion APK: right package, readable version, not older than 1.4.4.
      3. POST /api/companion/telemetry against the running sandbox, with a synthetic headset on
         192.0.2.40 (TEST-NET-1, never routable): fleet token read from the sandbox database (the
         401 gate itself is section 84's), unknown
         serial (404), full v2 push stored and acknowledged with the server config, new app run ->
         requestFull, rate guard, proto-1 push of a not-yet-upgraded app, token drift record, then
         POST /api/headset-keep-awake and /api/headset-info-source for that headset. The synthetic
         headset is removed at the end (its keep-awake and info-source rows must go with it).

    Part 2 - real headset with the companion installed (Standard and Full, SKIP otherwise):
      Headset: VRHM_TEST_COMPANION_HEADSET (a name in the DEV registry), else -HeadsetName, else the
      usual Resolve-NrtTestHeadset pick. It is added to the sandbox registry when missing.
      Read-only checks (no change on the headset):
        - /health answers with the bundled version (WARN when the headset runs an older one);
        - /status refuses a wrong token (401), /health stays open;
        - UDP discovery (Invoke-CompanionDiscovery in the target modules) finds the serial at the
          registry address;
        - the sandbox sees the companion as 'foreign' (it holds another server's token), or has
          already taken it over through its token-drift self-heal (the sandbox listens on the dev
          port and has the dev database epoch); the companion is then handed back at the end.
      The original owner (token, report address, settings) is recorded before the headset is added
      to the sandbox registry, so the hand-back works in both cases.
      -AllowDestructive: the sandbox BORROWS the companion, then hands it back:
        - the original owner is recorded first: its token (VRHM_TEST_COMPANION_TOKEN, else the DEV
          database token, checked with GET /status), report address, keep-awake, auto-approve and
          boot ADB mode. When no token works, these tests SKIP: the headset could not be handed back.
        - upgrade: the current companion is uninstalled, an OLD one is installed (VRHM_TEST_COMPANION_OLD_APK,
          else extracted from the dev git history, companion 1.1 at b68014a), then
          POST /api/installvrhmcompanion upgrades and provisions it (token included). Without an old
          APK the upgrade is SKIPPED and pairing uses POST /api/headset-companion-reattach.
        - pairing: the sandbox token is accepted, a wrong one refused, ownership 'ours';
        - telemetry push reaches the sandbox (companion_fresh, proto 2);
        - "Keep headset awake" is applied through the companion (off, then on);
        - auto-approve: this PC's adb key is allowlisted, the switch round-trips;
        - fallback: the app is force-stopped -> the headset stays monitored over ADB, then the app
          comes back (Full: by the app's own revive over ADB, Standard: restarted by the test);
        - server IP change: the companion is pointed at a stale address (192.0.2.1) as if the
          server had moved; it must stay 'ours' (fix of 2026-11-09) and be re-pointed
          (Full: automatically, up to 9 min; Standard: by the operator re-attach route);
        - hand-back: original token, report address, keep-awake, auto-approve and boot mode are
          restored and checked with the original token. It runs whenever the borrow started.

    ASCII only (CLAUDE.md rule 1).
#>

$target  = $global:TestRun.TargetRoot
$devRoot = $global:TestRun.DevRoot
$depth   = $global:TestRun.Depth
$appUp   = Confirm-SandboxApp -TargetRoot $target -DevRoot $devRoot

$nrt83Name   = 'NRT_Companion'
$nrt83Ip     = '192.0.2.40'
$nrt83Serial = 'NRTCOMP0001'
$nrt83Stale  = 'http://192.0.2.1:8080/api/companion/telemetry'
$nrt83OldRev = 'b68014a'   # companion 1.1 (2026-11-06), the oldest app with a token gate

$script:Nrt83Token    = ''
$script:Nrt83Id       = 0
$script:Nrt83Facts    = $null
$script:Nrt83Hw       = $null
$script:Nrt83HwReason = ''
$script:Nrt83HwId     = 0
$script:Nrt83Orig     = $null
$script:Nrt83Borrowed = $false
$script:Nrt83Upgraded = $false
$script:Nrt83OurUrl   = ''

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Get-Nrt83KvValue {
    # One app_kv row of a VRHM database (the sandbox by default), parsed, or $null.
    param([Parameter(Mandatory = $true)][string]$Key, [string]$Root = '')
    if (-not $Root) { $Root = $target }
    $rows = @(Get-SandboxDbRows -TargetRoot $Root -Sql 'SELECT value_json FROM app_kv WHERE key = @k;' -Parameters @{ k = $Key })
    if ($rows.Count -eq 0 -or -not $rows[0].value_json) { return $null }
    try { return ($rows[0].value_json | ConvertFrom-Json) } catch { return $null }
}

function Send-Nrt83Push {
    # One telemetry push to the sandbox, as the companion app sends it.
    param([Parameter(Mandatory = $true)][hashtable]$Body, [string]$Token = '')
    $h = @{}
    if ($Token) { $h['X-VRHM-Token'] = $Token }
    return (Invoke-VrmApi -Path '/api/companion/telemetry' -Method POST -Body $Body -Headers $h)
}

function Get-Nrt83StatusRow {
    param([Parameter(Mandatory = $true)][int]$Id)
    $r = Invoke-VrmApi -Path '/api/headsets-status'
    if (-not $r.Ok) { return $null }
    return (@($r.Json) | Where-Object { [int]$_.id -eq $Id } | Select-Object -First 1)
}

function Wait-Nrt83Status {
    # Polls /api/headsets-status for one headset until -Until is true. Returns the last row.
    param([Parameter(Mandatory = $true)][int]$Id, [Parameter(Mandatory = $true)][scriptblock]$Until, [int]$TimeoutSec = 30, [int]$PollMs = 1000)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $row = $null
    while ((Get-Date) -lt $deadline) {
        $row = Get-Nrt83StatusRow -Id $Id
        try { if ($row -and (& $Until $row)) { return $row } } catch { }
        Start-Sleep -Milliseconds $PollMs
    }
    return $row
}

function Invoke-Nrt83Companion {
    # Direct HTTP to the companion app on a headset. Never throws: @{Code (0 = no answer);Json;Error}.
    param(
        [Parameter(Mandatory = $true)][string]$Ip,
        [string]$Path = '/health',
        [ValidateSet('GET', 'POST')][string]$Method = 'GET',
        [string]$Token = '',
        $Body = $null,
        [int]$TimeoutSec = 4
    )
    $res = [PSCustomObject]@{ Code = 0; Json = $null; Error = '' }
    $p = @{ Uri = ('http://{0}:8765{1}' -f $Ip, $Path); Method = $Method; TimeoutSec = $TimeoutSec; UseBasicParsing = $true; ErrorAction = 'Stop' }
    if ($Token) { $p['Headers'] = @{ 'X-VRHM-Token' = $Token } }
    if ($null -ne $Body) {
        $p['Body'] = [System.Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Body -Compress -Depth 6))
        $p['ContentType'] = 'application/json'
    }
    try {
        $r = Invoke-WebRequest @p
        $res.Code = [int]$r.StatusCode
        try { $res.Json = $r.Content | ConvertFrom-Json } catch { $res.Json = $null }
    }
    catch [System.Net.WebException] {
        if ($_.Exception.Response) { try { $res.Code = [int]$_.Exception.Response.StatusCode } catch { $res.Code = 0 } }
        else { $res.Error = $_.Exception.Message }
    }
    catch { $res.Error = $_.Exception.Message }
    return $res
}

function Invoke-Nrt83CompanionCmd {
    # The companion's CmdReceiver over the headset's adb link (the trusted channel), like the app does.
    param([Parameter(Mandatory = $true)][string]$Cmd, [string[]]$Extra = @())
    $pkg = [string]$script:Nrt83Facts.Package
    $args83 = @('-s', [string]$script:Nrt83Hw.ReachTarget, 'shell', 'am', 'broadcast', '-a', "$pkg.CMD", '-n', "$pkg/.CmdReceiver", '--es', 'cmd', $Cmd) + $Extra
    $r = Invoke-NrtAdb -Arguments $args83 -TimeoutMs 15000
    return ($r.Ok -and ([string]$r.Out -match 'Broadcast completed'))
}

function Get-Nrt83Facts {
    # What the TARGET release ships: package, APK version, this PC's adb key fingerprint, report URL.
    if ($script:Nrt83Facts) { return $script:Nrt83Facts }
    $script:Nrt83Facts = Invoke-InTargetModules -TargetRoot $target -Body {
        $i = $null
        try { $i = Get-ApkManifestInfo -Path $global:CompanionAPK } catch { $i = $null }
        $ver = ''; $code = 0; $pk = ''
        if ($i) { $ver = [string]$i.VersionName; $code = [int64]$i.VersionCode; $pk = [string]$i.Package }
        [PSCustomObject]@{
            Package     = [string]$global:CompanionPackageName
            ApkPath     = [string]$global:CompanionAPK
            ApkPackage  = $pk
            ApkVersion  = $ver
            ApkCode     = $code
            Bundled     = [string](Get-CompanionBundledVersion)
            MinState    = [string](Get-CompanionVersionState -Installed $ver -Available '1.4.4')
            Fingerprint = [string](Get-VrhmAdbKeyFingerprint)
        }
    }
    return $script:Nrt83Facts
}

function Get-Nrt83VersionState {
    # Same rule as Get-CompanionVersionState (ok / older / newer), harness side.
    param([string]$Installed, [string]$Available)
    $i = ([string]$Installed).Trim().TrimStart('vV'); $a = ([string]$Available).Trim().TrimStart('vV')
    if (-not $i -or -not $a) { return 'ok' }
    $pi = @($i -split '[.\-]' | ForEach-Object { $n = 0; [void][int]::TryParse($_, [ref]$n); $n })
    $pa = @($a -split '[.\-]' | ForEach-Object { $n = 0; [void][int]::TryParse($_, [ref]$n); $n })
    for ($k = 0; $k -lt [Math]::Max($pi.Count, $pa.Count); $k++) {
        $x = if ($k -lt $pi.Count) { $pi[$k] } else { 0 }
        $y = if ($k -lt $pa.Count) { $pa[$k] } else { 0 }
        if ($x -lt $y) { return 'older' }
        if ($x -gt $y) { return 'newer' }
    }
    return 'ok'
}

function Get-Nrt83Original {
    # The companion's current owner: token (VRHM_TEST_COMPANION_TOKEN, else the DEV database one),
    # report address and settings, read with GET /status. Restorable = false when no token works.
    param([Parameter(Mandatory = $true)][string]$Ip)
    $cands = @()
    if ($env:VRHM_TEST_COMPANION_TOKEN) { $cands += [string]$env:VRHM_TEST_COMPANION_TOKEN }
    $devTok = Get-Nrt83KvValue -Key 'companion_token' -Root $devRoot
    if ($devTok -and $devTok.token) { $cands += [string]$devTok.token }
    $orig = [PSCustomObject]@{ Restorable = $false; Reason = ''; Token = ''; ReportUrl = ''; KeepAwake = $true; AutoApprove = $false; BootMode = ''; ClassicPort = 0 }
    foreach ($t in $cands) {
        $s = Invoke-Nrt83Companion -Ip $Ip -Path '/status' -Token $t
        if ($s.Code -eq 200 -and $s.Json) {
            $orig.Restorable = $true; $orig.Token = $t
            $orig.ReportUrl = [string]$s.Json.reportUrl
            if ($s.Json.keepAwake -and $null -ne $s.Json.keepAwake.enabled) { $orig.KeepAwake = [bool]$s.Json.keepAwake.enabled }
            $orig.AutoApprove = [bool]$s.Json.autoApprove
            $orig.BootMode = [string]$s.Json.bootMode
            if ($s.Json.classicPort) { $orig.ClassicPort = [int]$s.Json.classicPort }
            break
        }
    }
    if (-not $orig.Restorable) { $orig.Reason = 'the companion token of its current server is unknown (not the DEV database one): set VRHM_TEST_COMPANION_TOKEN to borrow it safely' }
    return $orig
}

function Resolve-Nrt83Headset {
    # Picks the hardware headset once per run; every hardware test SKIPs with the same reason when none.
    if ($script:Nrt83Hw) { return $script:Nrt83Hw }
    if ($script:Nrt83HwReason) { Skip-Test $script:Nrt83HwReason }
    if ($depth -eq 'Light') { $script:Nrt83HwReason = 'hardware test, not run at Light depth'; Skip-Test $script:Nrt83HwReason }
    if ($global:TestRun.NoHeadset) { $script:Nrt83HwReason = 'no headset connected (-NoHeadset)'; Skip-Test $script:Nrt83HwReason }
    $row = $null
    if ($env:VRHM_TEST_COMPANION_HEADSET) {
        $row = Get-NrtDevHeadsets -DevRoot $devRoot | Where-Object { $_.Name -eq $env:VRHM_TEST_COMPANION_HEADSET } | Select-Object -First 1
        if (-not $row) { $script:Nrt83HwReason = ("headset '{0}' (VRHM_TEST_COMPANION_HEADSET) not found in the dev registry" -f $env:VRHM_TEST_COMPANION_HEADSET); Skip-Test $script:Nrt83HwReason }
        $row = Add-NrtReachNote -Headset $row
    } else {
        $row = Resolve-NrtTestHeadset -DevRoot $devRoot
    }
    if (-not $row) { $script:Nrt83HwReason = 'no reachable headset (set VRHM_TEST_COMPANION_HEADSET or -HeadsetName)'; Skip-Test $script:Nrt83HwReason }
    if (-not $row.ReachTarget) { $script:Nrt83HwReason = ("headset {0} has no verified ADB link" -f $row.Name); Skip-Test $script:Nrt83HwReason }
    $h = Invoke-Nrt83Companion -Ip ([string]$row.IPAddress) -Path '/health'
    if ($h.Code -ne 200) { $script:Nrt83HwReason = ("the companion app does not answer on {0} ({1}:8765): not installed or not running" -f $row.Name, $row.IPAddress); Skip-Test $script:Nrt83HwReason }
    # Record the original owner BEFORE the sandbox knows the headset: once it is registered, the
    # companion's own pushes (same port as dev) are rejected and the sandbox's token-drift self-heal
    # (same database epoch, copied from dev) re-sends the sandbox token over ADB within seconds.
    if (-not $script:Nrt83Orig) { $script:Nrt83Orig = Get-Nrt83Original -Ip ([string]$row.IPAddress) }
    $sb = Get-NrtSandboxHeadset -Name ([string]$row.Name)
    if (-not $sb) { Add-NrtSandboxHeadset -Headset $row | Out-Null; $sb = Get-NrtSandboxHeadset -Name ([string]$row.Name) }
    if (-not $sb) { $script:Nrt83HwReason = ("headset {0} could not be added to the sandbox registry" -f $row.Name); Skip-Test $script:Nrt83HwReason }
    $script:Nrt83HwId = [int]$sb.ID
    $script:Nrt83Hw = $row
    return $row
}

function Assert-Nrt83Borrowed {
    # The destructive part needs -AllowDestructive and a companion it can hand back.
    if (-not $global:TestRun.AllowDestructive) { Skip-Test 'borrows the companion from its server and hands it back: needs -AllowDestructive' }
    $null = Resolve-Nrt83Headset
    if (-not $script:Nrt83Orig) { Skip-Test 'the original owner of the companion was not recorded (see the "original owner" test)' }
    if (-not $script:Nrt83Orig.Restorable) { Skip-Test $script:Nrt83Orig.Reason }
}

# ---------------------------------------------------------------------------
# Part 1 - no headset
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'App is running' -Test {
    Assert-True $appUp 'the sandbox app is not running'
}

Invoke-RegressionTest -Name 'The headset-free lifecycle suite (Test-CompanionLifecycle.ps1) passes' -Test {
    $script = Join-Path $devRoot 'scripts\Test-CompanionLifecycle.ps1'
    if (-not (Test-Path -LiteralPath $script)) { Skip-Test 'scripts\Test-CompanionLifecycle.ps1 not found in the dev tree' }
    # Same launch as section 86: the console host from $PSHOME (never the ISE), output to files,
    # a timeout, one retry when the process itself fails (exit other than 0/1).
    $psExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = Join-Path $PSHOME 'pwsh.exe' }
    $code = $null; $out = @(); $err = ''
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        $outFile = Join-Path $env:TEMP ('vrhm_nrt83_{0}_out.txt' -f [guid]::NewGuid().ToString('N'))
        $errFile = [IO.Path]::ChangeExtension($outFile, '.err.txt')
        try {
            $p = Start-Process -FilePath $psExe -PassThru -NoNewWindow `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $script)) `
                -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            $null = $p.Handle   # PS 5.1: without the handle cached now, ExitCode reads back empty
            if (-not $p.WaitForExit(180000)) { try { $p.Kill() } catch { }; $code = 'timeout' }
            else { $code = $p.ExitCode }
            if (Test-Path -LiteralPath $outFile) { $out = @(Get-Content -LiteralPath $outFile -Encoding UTF8) }
            if (Test-Path -LiteralPath $errFile) { $err = [string](Get-Content -LiteralPath $errFile -Raw -Encoding UTF8) }
        } finally {
            Remove-Item -LiteralPath $outFile, $errFile -Force -ErrorAction SilentlyContinue
        }
        if ($code -eq 0 -or $code -eq 1) { break }
        Add-TestEvidence ("attempt {0}: exit {1}, {2} output line(s), stderr: {3}" -f $attempt, $code, $out.Count, ($err -replace '\s+', ' ').Trim())
    }
    $summary = @($out | Where-Object { $_ -match 'case\(s\)' }) | Select-Object -Last 1
    Add-TestEvidence ("summary: {0}" -f $summary)
    $failed = @($out | Where-Object { $_ -match '^\[FAIL\]' })
    foreach ($f in ($failed | Select-Object -First 15)) { Add-TestEvidence $f }
    foreach ($s in (@($out | Where-Object { $_ -match '^\[SKIP\]' }) | Select-Object -First 5)) { Add-TestEvidence $s }
    Assert-True ($code -eq 0) ("unit suite exit code {0}, {1} failed case(s)" -f $code, $failed.Count)
}

Invoke-RegressionTest -Name 'The shipped companion APK has the right package and a current version' -Test {
    $f = Get-Nrt83Facts
    Add-TestEvidence ("apk: {0}" -f $f.ApkPath)
    Add-TestEvidence ("package={0} manifest package={1} version={2} (code {3}) bundled={4}" -f $f.Package, $f.ApkPackage, $f.ApkVersion, $f.ApkCode, $f.Bundled)
    Assert-True ([bool]$f.ApkVersion) 'the APK manifest is readable (versionName)'
    Assert-Equal $f.Package $f.ApkPackage 'APK package = configured companion package'
    Assert-Equal $f.ApkVersion $f.Bundled 'the "available" version is read from the APK itself'
    Assert-True (@('ok', 'newer') -contains $f.MinState) ("the shipped companion {0} is not older than 1.4.4 (ownership / reportHost)" -f $f.ApkVersion)
}

Invoke-RegressionTest -Name 'Fleet token readable from the sandbox database' -Test {
    # A push without the token makes the route create the fleet token on first use (the 401 gate
    # itself is tested by section 84); then read it from the sandbox database.
    $r = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; full = $true; battery = 50 }
    Add-TestEvidence ("HTTP {0} body {1}" -f $r.StatusCode, (Get-VrmApiExcerpt $r.Raw))
    Assert-Equal 401 $r.StatusCode 'no X-VRHM-Token -> 401'
    $tok = Get-Nrt83KvValue -Key 'companion_token'
    Assert-True ($tok -and [string]$tok.token) 'app_kv companion_token exists'
    $script:Nrt83Token = [string]$tok.token
    Assert-True ($r.Raw -notmatch [regex]::Escape($script:Nrt83Token)) 'the token is not in the 401 body'
}

Invoke-RegressionTest -Name 'Synthetic companion headset registered (192.0.2.40, TEST-NET-1)' -Test {
    if (Get-NrtSandboxHeadset -Name $nrt83Name) { Invoke-VrmApi -Path '/api/removeheadset' -Method POST -Body @{ name = $nrt83Name } | Out-Null }
    $r = Invoke-VrmApi -Path '/api/addheadset' -Method POST -Body @{ name = $nrt83Name; ip = $nrt83Ip; model = 'Quest 3'; serialNumber = $nrt83Serial }
    Assert-VrmOk -Result $r -Label 'add synthetic headset'
    $row = Get-NrtSandboxHeadset -Name $nrt83Name
    Assert-NotNull $row 'synthetic headset in /api/headsets'
    $script:Nrt83Id = [int]$row.ID
    Add-TestEvidence ("id={0} ip={1} serial={2}" -f $row.ID, $row.IPAddress, $row.SerialNumber)
}

Invoke-RegressionTest -Name 'Telemetry route: an unknown serial with a valid token -> 404' -Test {
    if (-not $script:Nrt83Token) { Skip-Test 'no companion token (previous test failed)' }
    $r = Send-Nrt83Push -Body @{ serial = 'NRTCOMPUNKNOWN'; proto = 2; full = $true; battery = 50 } -Token $script:Nrt83Token
    Add-TestEvidence ("HTTP {0} body {1}" -f $r.StatusCode, (Get-VrmApiExcerpt $r.Raw))
    Assert-Equal 404 $r.StatusCode 'unknown serial -> 404 (the app keeps sending full pushes)'
    Assert-Equal 'unknown serial' ([string]$r.Json.error) 'error text'
}

Invoke-RegressionTest -Name 'Telemetry route: a full v2 push is stored and answered with the server config' -Test {
    if (-not $script:Nrt83Token -or $script:Nrt83Id -le 0) { Skip-Test 'no token or no synthetic headset (previous test failed)' }
    $body = @{
        serial = $nrt83Serial; proto = 2; run = 'nrt-run-1'; seq = 1; full = $true
        battery = 77; charging = $false; temp = 31.5; cpuTemp = $null; rtt = 9
        cap = @{ appVersion = '1.4.5'; versionCode = 16; keepaliveSec = 5; hasTls = $true; serialSource = 'provisioned' }
    }
    # The registry cache of the route may lag the add by a moment: 404 until it catches up.
    $r = $null
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline) {
        $r = Send-Nrt83Push -Body $body -Token $script:Nrt83Token
        if ($r.StatusCode -ne 404) { break }
        Start-Sleep -Milliseconds 1000
    }
    Add-TestEvidence ("HTTP {0} body {1}" -f $r.StatusCode, (Get-VrmApiExcerpt $r.Raw))
    Assert-Equal 200 $r.StatusCode 'push accepted'
    Assert-True ([bool]$r.Json.ok) 'ok'
    Assert-Equal 2 ([int]$r.Json.proto) 'server answers proto 2'
    Assert-Equal $script:Nrt83Id ([int]$r.Json.id) 'matched to the synthetic headset'
    Assert-True ([int]$r.Json.intervalSec -ge 1) 'intervalSec >= 1'
    Assert-Equal 5 ([int]$r.Json.keepaliveSec) 'keepaliveSec'
    Assert-True ([int]$r.Json.tokenEpoch -ge 1) 'tokenEpoch'
    Assert-False ([bool]$r.Json.requestFull) 'a full push needs no full resend'
    Assert-True ($r.Raw -notmatch [regex]::Escape($script:Nrt83Token)) 'the token is not echoed'

    $doc = Get-Nrt83KvValue -Key ("companion_telemetry_{0}" -f $script:Nrt83Id)
    Add-TestEvidence ("stored: battery={0} run={1} idMatch={2} absent={3}" -f $doc.battery, $doc.run, $doc.idMatch, (@($doc.absent) -join ','))
    Assert-Equal 77 ([int]$doc.battery) 'battery stored'
    Assert-Equal 'serial' ([string]$doc.idMatch) 'matched by serial'
    Assert-True (@($doc.absent) -contains 'cpuTemp') 'explicit null stored as known-absent'

    $row = Wait-Nrt83Status -Id $script:Nrt83Id -TimeoutSec 10 -Until { param($s) [bool]$s.companion_fresh }
    Add-TestEvidence ("status: fresh={0} proto={1} push_count={2} age_ms={3}" -f $row.companion_fresh, $row.companion_proto, $row.push_count, $row.companion_age_ms)
    Assert-True ([bool]$row.companion_fresh) '/api/headsets-status companion_fresh'
    Assert-Equal 2 ([int]$row.companion_proto) 'companion_proto'
    Assert-True ([int]$row.push_count -ge 1) 'push_count'
}

Invoke-RegressionTest -Name 'Telemetry route: a delta from a new app run asks for a full resend' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    Start-Sleep -Milliseconds 300   # stay clear of the 200 ms rate guard
    $r = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; run = 'nrt-run-2'; seq = 1; full = $false; battery = 76 } -Token $script:Nrt83Token
    Add-TestEvidence ("HTTP {0} body {1}" -f $r.StatusCode, (Get-VrmApiExcerpt $r.Raw))
    Assert-Equal 200 $r.StatusCode 'accepted'
    Assert-True ([bool]$r.Json.requestFull) 'requestFull after an app restart (new run, no state)'
}

Invoke-RegressionTest -Name 'Telemetry route: rate guard acknowledges a too-early delta without storing it' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    Start-Sleep -Milliseconds 300
    $before = Get-Nrt83StatusRow -Id $script:Nrt83Id
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $a = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; run = 'nrt-run-2'; seq = 2; full = $false; battery = 75 } -Token $script:Nrt83Token
    $mid = $sw.ElapsedMilliseconds
    $b = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; run = 'nrt-run-2'; seq = 3; full = $false; battery = 74 } -Token $script:Nrt83Token
    $after = Get-Nrt83StatusRow -Id $script:Nrt83Id
    Add-TestEvidence ("first {0} ms, second sent at +{1} ms; dropped {2} -> {3}; second intervalSec {4}" -f $a.Elapsed.TotalMilliseconds, $mid, $before.push_dropped, $after.push_dropped, $b.Json.intervalSec)
    Assert-Equal 200 $a.StatusCode 'first delta accepted'
    Assert-Equal 200 $b.StatusCode 'second delta acknowledged (never an error)'
    if ([int]$after.push_dropped -le [int]$before.push_dropped) {
        if ($b.Elapsed.TotalMilliseconds + $a.Elapsed.TotalMilliseconds -gt 200) { Skip-Test 'the two round trips took over 200 ms: the guard window could not be hit' }
        throw 'the second delta inside 200 ms was not dropped'
    }
    Assert-True ([int]$b.Json.intervalSec -ge 2) 'the guard answer slows the app down (interval doubled)'
}

Invoke-RegressionTest -Name 'Upgrade compatibility: a not-yet-upgraded app (proto 1) still reports, an upgraded one switches to proto 2' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    Start-Sleep -Milliseconds 300
    # Companion <= 1.2: flat fields, no proto/run/seq, legacy 'wattage'.
    $r1 = Send-Nrt83Push -Body @{ serial = $nrt83Serial; full = $true; battery = 70; charging = $false; temp = 30.2; wattage = 2.5 } -Token $script:Nrt83Token
    Add-TestEvidence ("proto 1: HTTP {0} body {1}" -f $r1.StatusCode, (Get-VrmApiExcerpt $r1.Raw))
    Assert-Equal 200 $r1.StatusCode 'proto-1 push accepted'
    $row = Wait-Nrt83Status -Id $script:Nrt83Id -TimeoutSec 5 -Until { param($s) [int]$s.companion_proto -eq 1 }
    Assert-Equal 1 ([int]$row.companion_proto) 'status shows proto 1'
    Assert-True ([bool]$row.companion_fresh) 'still fresh'
    Start-Sleep -Milliseconds 300
    $r2 = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; run = 'nrt-run-3'; seq = 1; full = $true; battery = 69; charging = $false; battW = -2.1 } -Token $script:Nrt83Token
    Assert-Equal 200 $r2.StatusCode 'proto-2 push accepted'
    $row = Wait-Nrt83Status -Id $script:Nrt83Id -TimeoutSec 5 -Until { param($s) [int]$s.companion_proto -eq 2 }
    Assert-Equal 2 ([int]$row.companion_proto) 'status shows proto 2 after the upgrade'
}

Invoke-RegressionTest -Name 'Token drift: three rejected pushes are recorded for the ADB self-heal, a good push clears it' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    1..3 | ForEach-Object {
        $w = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; run = 'nrt-run-3'; seq = 9; full = $true } -Token 'nrt-old-token-of-a-reset-database'
        if ($w.StatusCode -ne 401) { throw ("rejected push {0}: HTTP {1}" -f $_, $w.StatusCode) }
    }
    $row = Get-Nrt83StatusRow -Id $script:Nrt83Id
    $fail = Get-Nrt83KvValue -Key ("companion_auth_fail_{0}" -f $script:Nrt83Id)
    Add-TestEvidence ("status token_drift={0}; companion_auth_fail count={1} foreign={2}" -f $row.token_drift, $fail.count, $fail.foreign)
    Assert-True ([bool]$row.token_drift) '/api/headsets-status token_drift'
    Assert-True ($fail -and [int]$fail.count -ge 3) 'companion_auth_fail row counts the rejections (input of Invoke-CompanionIdentityHeal)'
    Assert-False ([bool]$fail.foreign) 'same database epoch -> not foreign (healable)'
    Start-Sleep -Milliseconds 300
    $ok = Send-Nrt83Push -Body @{ serial = $nrt83Serial; proto = 2; run = 'nrt-run-3'; seq = 2; full = $true; battery = 68 } -Token $script:Nrt83Token
    Assert-Equal 200 $ok.StatusCode 'good push accepted'
    $row = Get-Nrt83StatusRow -Id $script:Nrt83Id
    Assert-False ([bool]$row.token_drift) 'a good push clears token_drift'
}

Invoke-RegressionTest -Name 'Keep awake switch: the wish is stored even when the headset is unreachable' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    $bad = Invoke-VrmApi -Path '/api/headset-keep-awake' -Method POST -Body @{ id = $script:Nrt83Id }
    Assert-Equal 400 $bad.StatusCode 'missing "enabled" -> 400'
    $r = Invoke-VrmApi -Path '/api/headset-keep-awake' -Method POST -Body @{ id = $script:Nrt83Id; enabled = $false } -TimeoutSec 90
    Add-TestEvidence ("off: HTTP {0} body {1}" -f $r.StatusCode, (Get-VrmApiExcerpt $r.Raw))
    Assert-True ($r.Ok -and [bool]$r.Json.ok) 'stored'
    Assert-False ([bool]$r.Json.applied) 'not applied (192.0.2.40 is unreachable)'
    $kv = Get-Nrt83KvValue -Key ("headset_keep_awake_{0}" -f $script:Nrt83Id)
    Assert-True ($kv -and $kv.enabled -eq $false) 'app_kv headset_keep_awake row says OFF'
    $r2 = Invoke-VrmApi -Path '/api/headset-keep-awake' -Method POST -Body @{ id = $script:Nrt83Id; enabled = $true } -TimeoutSec 90
    Assert-True ($r2.Ok -and [bool]$r2.Json.ok) 'switched back on'
    $kv = Get-Nrt83KvValue -Key ("headset_keep_awake_{0}" -f $script:Nrt83Id)
    Assert-True ($kv -and $kv.enabled -eq $true) 'row says ON'
}

Invoke-RegressionTest -Name 'Info source: the per-headset ADB override round-trips (fallback to ADB polling)' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    $r = Invoke-VrmApi -Path '/api/headset-info-source' -Method POST -Body @{ id = $script:Nrt83Id; source = 'adb' }
    Assert-True ($r.Ok -and [bool]$r.Json.ok) 'set adb'
    $row = Get-Nrt83StatusRow -Id $script:Nrt83Id
    Assert-Equal 'adb' ([string]$row.info_source) 'status info_source adb'
    $bad = Invoke-VrmApi -Path '/api/headset-info-source' -Method POST -Body @{ id = $script:Nrt83Id; source = 'bogus' }
    Assert-Equal 400 $bad.StatusCode 'invalid source -> 400'
    $r = Invoke-VrmApi -Path '/api/headset-info-source' -Method POST -Body @{ id = $script:Nrt83Id; source = 'default' }
    Assert-True ($r.Ok -and [bool]$r.Json.ok) 'back to default'
    $row = Get-Nrt83StatusRow -Id $script:Nrt83Id
    Assert-Equal 'default' ([string]$row.info_source) 'status info_source default'
}

Invoke-RegressionTest -Name 'Synthetic companion headset removed with its keep-awake and info-source rows' -Test {
    if ($script:Nrt83Id -le 0) { Skip-Test 'no synthetic headset' }
    # Leave an override behind on purpose: removal must clean it.
    $null = Invoke-VrmApi -Path '/api/headset-info-source' -Method POST -Body @{ id = $script:Nrt83Id; source = 'adb' }
    $r = Invoke-VrmApi -Path '/api/removeheadset' -Method POST -Body @{ name = $nrt83Name }
    Assert-VrmOk -Result $r -Label 'remove synthetic headset'
    Assert-True ($null -eq (Get-NrtSandboxHeadset -Name $nrt83Name)) 'gone from /api/headsets'
    Assert-True ($null -eq (Get-Nrt83KvValue -Key ("headset_keep_awake_{0}" -f $script:Nrt83Id))) 'keep-awake row removed'
    Assert-True ($null -eq (Get-Nrt83KvValue -Key ("headset_info_source_{0}" -f $script:Nrt83Id))) 'info-source row removed'
}

# ---------------------------------------------------------------------------
# Part 2 - real headset, read-only
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Headset: the companion answers /health with the bundled version' -Test {
    $hw = Resolve-Nrt83Headset
    $f = Get-Nrt83Facts
    $h = Invoke-Nrt83Companion -Ip ([string]$hw.IPAddress) -Path '/health'
    Add-TestEvidence ("{0}: version={1} code={2} reportHost={3}" -f $hw.Name, $h.Json.version, $h.Json.versionCode, $h.Json.reportHost)
    Assert-Equal 200 $h.Code '/health answers without a token'
    $state = Get-Nrt83VersionState -Installed ([string]$h.Json.version) -Available ([string]$f.Bundled)
    if ($state -eq 'older') { Write-TestWarning ("the headset runs companion {0}, older than the bundled {1} (run with -AllowDestructive to test the upgrade)" -f $h.Json.version, $f.Bundled) }
}

Invoke-RegressionTest -Name 'Headset: /status refuses a wrong token (401)' -Test {
    $hw = Resolve-Nrt83Headset
    $s = Invoke-Nrt83Companion -Ip ([string]$hw.IPAddress) -Path '/status' -Token 'nrt-wrong-token'
    $n = Invoke-Nrt83Companion -Ip ([string]$hw.IPAddress) -Path '/status'
    Add-TestEvidence ("wrong token -> {0}; no token -> {1}" -f $s.Code, $n.Code)
    Assert-Equal 401 $s.Code 'wrong token'
    Assert-Equal 401 $n.Code 'no token'
}

Invoke-RegressionTest -Name 'Headset: UDP discovery finds the companion at the registry address' -Test {
    $hw = Resolve-Nrt83Headset
    $found = @(Invoke-InTargetModules -TargetRoot $target -Body {
        @(Invoke-CompanionDiscovery -TimeoutMs 3000 -NoHeal) | ForEach-Object { [PSCustomObject]@{ Serial = [string]$_.Serial; IP = [string]$_.IP; Version = [string]$_.Version } }
    })
    foreach ($c in $found) { Add-TestEvidence ("reply: serial={0} ip={1} version={2}" -f $c.Serial, $c.IP, $c.Version) }
    if ($found.Count -eq 0) { Add-TestEvidence 'no reply at all: check the Windows firewall program rule for UDP 5556' }
    $me = $found | Where-Object { $_.Serial -eq [string]$hw.SerialNumber } | Select-Object -First 1
    Assert-NotNull $me ("a reply for serial {0}" -f $hw.SerialNumber)
    Assert-Equal ([string]$hw.IPAddress) ([string]$me.IP) 'reply address = registry address'
}

Invoke-RegressionTest -Name 'Headset: the sandbox (its own token) sees the companion as foreign' -Test {
    $hw = Resolve-Nrt83Headset
    if ($script:Nrt83Borrowed) { Skip-Test 'already borrowed by this run' }
    $r = Invoke-VrmApi -Path ('/api/headset-adb-tools-status?id={0}' -f $script:Nrt83HwId) -TimeoutSec 60
    Add-TestEvidence ("HTTP {0} owner={1}" -f $r.StatusCode, (ConvertTo-Json -InputObject $r.Json.owner -Compress))
    Assert-True ($r.Ok -and [bool]$r.Json.ok) 'adb tools status answers'
    $comp = @($r.Json.apps) | Where-Object { $_.key -eq 'companion' } | Select-Object -First 1
    Assert-True ($comp -and [bool]$comp.installed) 'the companion is reported installed over ADB'
    $state = [string]$r.Json.owner.state
    $heal = Get-Nrt83KvValue -Key ("companion_auth_fail_{0}" -f $script:Nrt83HwId)
    if ($state -eq 'ours' -and $heal -and $heal.healedAt) {
        # Its pushes were rejected by the sandbox, which re-sent its own token over ADB (same
        # database epoch): intended behaviour. From now on the companion must be handed back.
        $script:Nrt83Borrowed = $true
        Add-TestEvidence ("taken over by the sandbox token-drift self-heal at {0} (same database epoch)" -f $heal.healedAt)
        return
    }
    Assert-Equal 'foreign' $state 'another server token -> foreign (401 on /status)'
}

# ---------------------------------------------------------------------------
# Part 2 - real headset, borrowed (-AllowDestructive)
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Headset: original owner of the companion recorded (token, report address, settings)' -Test {
    if (-not $global:TestRun.AllowDestructive) { Skip-Test 'borrows the companion from its server and hands it back: needs -AllowDestructive' }
    $null = Resolve-Nrt83Headset
    $orig = $script:Nrt83Orig
    Assert-NotNull $orig 'owner recorded before the headset was added to the sandbox'
    Add-TestEvidence ("restorable={0} reportUrl={1} keepAwake={2} autoApprove={3} bootMode={4}:{5}" -f $orig.Restorable, $orig.ReportUrl, $orig.KeepAwake, $orig.AutoApprove, $orig.BootMode, $orig.ClassicPort)
    if (-not $orig.Restorable) { Skip-Test $orig.Reason }
}

Invoke-RegressionTest -Name 'Headset: upgrade from an old companion to the bundled one (install route)' -Test {
    Assert-Nrt83Borrowed
    $hw = $script:Nrt83Hw
    $f = Get-Nrt83Facts
    $pkg = [string]$f.Package
    # Old APK: explicit, else from the dev git history.
    $old = [string]$env:VRHM_TEST_COMPANION_OLD_APK
    if (-not $old -or -not (Test-Path -LiteralPath $old)) {
        $old = Join-Path $env:TEMP ('vrhm_nrt83_old_{0}.apk' -f $nrt83OldRev)
        if (-not (Test-Path -LiteralPath $old)) {
            $git = Get-Command git -ErrorAction SilentlyContinue
            if (-not $git) { Skip-Test 'no old APK: set VRHM_TEST_COMPANION_OLD_APK (git not found to extract it)' }
            # Start-Process hands git a FILE handle: the APK bytes are written as is (a PowerShell
            # redirection would re-encode them).
            $p = Start-Process -FilePath $git.Source -ArgumentList @('-C', ('"{0}"' -f $devRoot), 'show', ('"{0}:sources/VRHM Companion/VRHM-Companion.apk"' -f $nrt83OldRev)) `
                -NoNewWindow -Wait -PassThru -RedirectStandardOutput $old -RedirectStandardError ($old + '.err')
            Remove-Item -LiteralPath ($old + '.err') -Force -ErrorAction SilentlyContinue
            if ($p.ExitCode -ne 0) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue; Skip-Test ("no old APK: git show {0} failed (set VRHM_TEST_COMPANION_OLD_APK)" -f $nrt83OldRev) }
        }
    }
    $head = [byte[]](Get-Content -LiteralPath $old -Encoding Byte -TotalCount 2)
    if ($head.Count -lt 2 -or $head[0] -ne 0x50 -or $head[1] -ne 0x4B) { Skip-Test ("{0} is not an APK (zip)" -f $old) }
    Add-TestEvidence ("old APK: {0} ({1} bytes)" -f $old, (Get-Item -LiteralPath $old).Length)

    $script:Nrt83Borrowed = $true   # from here on the companion must be handed back
    $t = [string]$hw.ReachTarget
    $u = Invoke-NrtAdb -Arguments @('-s', $t, 'uninstall', $pkg) -TimeoutMs 60000
    Add-TestEvidence ("uninstall current: {0}" -f ([string]$u.Out).Trim())
    $i = Invoke-NrtAdb -Arguments @('-s', $t, 'install', '-r', '-d', $old) -TimeoutMs 180000
    Add-TestEvidence ("install old: {0}" -f ([string]$i.Out).Trim())
    Assert-True ([string]$i.Out -match 'Success') 'the old companion installs'
    $v = Invoke-NrtAdb -Arguments @('-s', $t, 'shell', 'dumpsys', 'package', $pkg) -TimeoutMs 15000
    $oldName = ''; if ([string]$v.Out -match 'versionName=(\S+)') { $oldName = $Matches[1] }
    Add-TestEvidence ("installed before upgrade: {0}" -f $oldName)
    Assert-Equal 'older' (Get-Nrt83VersionState -Installed $oldName -Available $f.Bundled) 'an OLDER companion is installed before the upgrade'

    $r = Invoke-VrmApi -Path '/api/installvrhmcompanion' -Method POST -Body @{ id = $script:Nrt83HwId } -TimeoutSec 300
    foreach ($s in @($r.Json.steps)) { Add-TestEvidence ("step {0}: {1} {2}" -f $s.Name, $s.Ok, $s.Detail) }
    Add-TestEvidence ("install route: HTTP {0} ok={1} mode={2} error={3}" -f $r.StatusCode, $r.Json.ok, $r.Json.mode, $r.Json.error)
    Assert-True ($r.Ok -and [bool]$r.Json.ok) 'POST /api/installvrhmcompanion ok (every provisioning step)'
    Assert-True ([bool]$r.Json.reinstalled) 'seen as an upgrade over an installed app'

    $deadline = (Get-Date).AddSeconds(45); $h = $null
    while ((Get-Date) -lt $deadline) {
        $h = Invoke-Nrt83Companion -Ip ([string]$hw.IPAddress) -Path '/health'
        if ($h.Code -eq 200 -and [string]$h.Json.version -eq [string]$f.Bundled) { break }
        Start-Sleep -Seconds 2
    }
    Add-TestEvidence ("after upgrade: /health {0} version={1}" -f $h.Code, $h.Json.version)
    Assert-Equal ([string]$f.Bundled) ([string]$h.Json.version) 'the bundled version runs after the upgrade'
    $st = Invoke-VrmApi -Path ('/api/headset-adb-tools-status?id={0}' -f $script:Nrt83HwId) -TimeoutSec 60
    $comp = @($st.Json.apps) | Where-Object { $_.key -eq 'companion' } | Select-Object -First 1
    Assert-Equal 'ok' ([string]$comp.versionState) 'tools status: version state ok (no upgrade offered any more)'
    $script:Nrt83Upgraded = $true
}

Invoke-RegressionTest -Name 'Headset: pairing - the sandbox token is accepted, a wrong one refused, ownership ours' -Test {
    Assert-Nrt83Borrowed
    $hw = $script:Nrt83Hw
    $ip = [string]$hw.IPAddress
    if (-not $script:Nrt83Token) { $tk = Get-Nrt83KvValue -Key 'companion_token'; if ($tk) { $script:Nrt83Token = [string]$tk.token } }
    Assert-True ([bool]$script:Nrt83Token) 'the sandbox has a companion token'
    $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
    if ($s.Code -ne 200) {
        # Not upgraded by the previous test: pair through the operator re-attach route.
        $script:Nrt83Borrowed = $true
        $r = Invoke-VrmApi -Path '/api/headset-companion-reattach' -Method POST -Body @{ id = $script:Nrt83HwId } -TimeoutSec 120
        Add-TestEvidence ("re-attach: HTTP {0} ok={1} state={2} error={3}" -f $r.StatusCode, $r.Json.ok, $r.Json.state, $r.Json.error)
        Assert-True ($r.Ok -and [bool]$r.Json.ok) 'POST /api/headset-companion-reattach ok'
        $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
    }
    Add-TestEvidence ("sandbox token -> {0} tokenSet={1} reportUrl={2}" -f $s.Code, $s.Json.tokenSet, $s.Json.reportUrl)
    Assert-Equal 200 $s.Code '/status with the sandbox token'
    Assert-True ([bool]$s.Json.tokenSet) 'tokenSet'
    Assert-Equal 401 (Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token ('x' + $script:Nrt83Token.Substring(1))).Code 'a wrong token of the same length is refused'
    Assert-Equal 401 (Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Orig.Token).Code 'the previous server token no longer works'
    $o = Invoke-VrmApi -Path ('/api/headset-adb-tools-status?id={0}' -f $script:Nrt83HwId) -TimeoutSec 60
    Add-TestEvidence ("owner: {0}" -f (ConvertTo-Json -InputObject $o.Json.owner -Compress))
    Assert-Equal 'ours' ([string]$o.Json.owner.state) 'ownership seen by the sandbox'
}

Invoke-RegressionTest -Name 'Headset: telemetry push reaches the sandbox (proto 2)' -Test {
    Assert-Nrt83Borrowed
    $null = Invoke-VrmApi -Path '/api/headset-info-source' -Method POST -Body @{ id = $script:Nrt83HwId; source = 'default' }
    # The poll runspace pushes the report target within ~60 s (bootstrap), then the app pushes every second.
    $row = Wait-Nrt83Status -Id $script:Nrt83HwId -TimeoutSec 150 -PollMs 3000 -Until { param($s) [bool]$s.companion_fresh -and [int]$s.companion_proto -eq 2 }
    Add-TestEvidence ("fresh={0} proto={1} push_count={2} age_ms={3} rtt_ms={4} battery={5}" -f $row.companion_fresh, $row.companion_proto, $row.push_count, $row.companion_age_ms, $row.companion_rtt_ms, $row.battery)
    Assert-True ([bool]$row.companion_fresh) 'companion_fresh'
    Assert-Equal 2 ([int]$row.companion_proto) 'proto 2'
    Assert-True ([int]$row.push_count -gt 0) 'pushes counted'
    $s = Invoke-Nrt83Companion -Ip ([string]$script:Nrt83Hw.IPAddress) -Path '/status' -Token $script:Nrt83Token
    $script:Nrt83OurUrl = [string]$s.Json.reportUrl
    Add-TestEvidence ("companion reports to {0}" -f $script:Nrt83OurUrl)
    $port = Get-SandboxWebPort -TargetRoot $target
    Assert-True ($script:Nrt83OurUrl -match (':{0}/api/companion/telemetry$' -f $port)) 'the report address is this sandbox'
}

Invoke-RegressionTest -Name 'Headset: "Keep headset awake" is applied through the companion' -Test {
    Assert-Nrt83Borrowed
    $ip = [string]$script:Nrt83Hw.IPAddress
    try {
        $r = Invoke-VrmApi -Path '/api/headset-keep-awake' -Method POST -Body @{ id = $script:Nrt83HwId; enabled = $false } -TimeoutSec 60
        Add-TestEvidence ("off: {0}" -f (Get-VrmApiExcerpt $r.Raw))
        Assert-True ([bool]$r.Json.ok -and [bool]$r.Json.applied) 'off: stored and applied'
        Assert-Equal 'companion' ([string]$r.Json.via) 'off: via the companion'
        $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
        Assert-False ([bool]$s.Json.keepAwake.enabled) 'companion /status keepAwake.enabled is off'
    } finally {
        $r2 = Invoke-VrmApi -Path '/api/headset-keep-awake' -Method POST -Body @{ id = $script:Nrt83HwId; enabled = $true } -TimeoutSec 60
    }
    Add-TestEvidence ("on: {0}" -f (Get-VrmApiExcerpt $r2.Raw))
    Assert-True ([bool]$r2.Json.applied) 'on: applied'
    $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
    Assert-True ([bool]$s.Json.keepAwake.enabled) 'companion /status keepAwake.enabled is on again'
}

Invoke-RegressionTest -Name 'Headset: auto-approve - this PC is allowlisted, the switch round-trips' -Test {
    Assert-Nrt83Borrowed
    $ip = [string]$script:Nrt83Hw.IPAddress
    $f = Get-Nrt83Facts
    $tr = Invoke-Nrt83Companion -Ip $ip -Path '/approve/trust' -Method POST -Token $script:Nrt83Token -Body @{}
    $list = @($tr.Json.trusted)
    Add-TestEvidence ("this PC: {0}; allowlist ({1}): {2}" -f $f.Fingerprint, $list.Count, ($list -join ', '))
    Assert-Equal 200 $tr.Code '/approve/trust answers (no change requested)'
    if ($f.Fingerprint -and $list -notcontains [string]$f.Fingerprint) {
        if ($script:Nrt83Upgraded) { throw 'the install route did not allowlist this PC adb key' }
        Write-TestWarning 'this PC adb key is not in the allowlist (paired by re-attach, which does not add keys)'
    }
    try {
        $a = Invoke-Nrt83Companion -Ip $ip -Path '/approve' -Method POST -Token $script:Nrt83Token -Body @{ enabled = (-not $script:Nrt83Orig.AutoApprove) }
        Assert-Equal 200 $a.Code '/approve toggled'
        $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
        Assert-Equal (-not $script:Nrt83Orig.AutoApprove) ([bool]$s.Json.autoApprove) '/status autoApprove follows'
    } finally {
        $null = Invoke-Nrt83Companion -Ip $ip -Path '/approve' -Method POST -Token $script:Nrt83Token -Body @{ enabled = [bool]$script:Nrt83Orig.AutoApprove }
    }
    $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
    Assert-Equal ([bool]$script:Nrt83Orig.AutoApprove) ([bool]$s.Json.autoApprove) 'auto-approve restored'
}

Invoke-RegressionTest -Name 'Headset: companion stopped -> monitored over ADB, then the app comes back' -Test {
    Assert-Nrt83Borrowed
    $pkg = [string](Get-Nrt83Facts).Package
    $t = [string]$script:Nrt83Hw.ReachTarget
    $stop = Invoke-NrtAdb -Arguments @('-s', $t, 'shell', 'am', 'force-stop', $pkg) -TimeoutMs 15000
    Assert-True ([bool]$stop.Ok) 'am force-stop'
    $row = Wait-Nrt83Status -Id $script:Nrt83HwId -TimeoutSec 60 -PollMs 2000 -Until { param($s) -not [bool]$s.companion_fresh }
    Add-TestEvidence ("stopped: fresh={0} adb={1} ping={2} battery={3}" -f $row.companion_fresh, $row.adb, $row.ping, $row.battery)
    Assert-False ([bool]$row.companion_fresh) 'pushes stop being fresh'
    $row = Wait-Nrt83Status -Id $script:Nrt83HwId -TimeoutSec 60 -PollMs 3000 -Until { param($s) [bool]$s.adb -and [string]$s.battery -ne '-' }
    Assert-True ([bool]$row.adb) 'the headset stays reachable over ADB'
    Assert-True ([string]$row.battery -ne '-') 'battery still reported (ADB poll)'

    if ($depth -eq 'Full') {
        # The poll runspace revives a silent app (> 60 s) over ADB, at most every 3 min.
        $row = Wait-Nrt83Status -Id $script:Nrt83HwId -TimeoutSec 300 -PollMs 5000 -Until { param($s) [bool]$s.companion_fresh }
        Add-TestEvidence ("after automatic revive: fresh={0}" -f $row.companion_fresh)
        if (-not [bool]$row.companion_fresh) { [void](Invoke-Nrt83CompanionCmd -Cmd 'start') }
        Assert-True ([bool]$row.companion_fresh) 'the app is revived over ADB by VRHM (Invoke-CompanionRevive)'
    } else {
        $okStart = Invoke-NrtAdb -Arguments @('-s', $t, 'shell', 'am', 'broadcast', '-f', '0x20', '-n', "$pkg/.CmdReceiver", '-a', "$pkg.CMD", '--es', 'cmd', 'start') -TimeoutMs 15000
        Add-TestEvidence ("restart by the test (Standard depth): {0}" -f ([string]$okStart.Out).Trim())
        $row = Wait-Nrt83Status -Id $script:Nrt83HwId -TimeoutSec 90 -PollMs 3000 -Until { param($s) [bool]$s.companion_fresh }
        Assert-True ([bool]$row.companion_fresh) 'pushes resume after the restart'
    }
}

Invoke-RegressionTest -Name 'Headset: server IP change - a companion reporting to a stale address stays ours and is re-pointed' -Test {
    Assert-Nrt83Borrowed
    $ip = [string]$script:Nrt83Hw.IPAddress
    if (-not $script:Nrt83OurUrl) { $script:Nrt83OurUrl = [string](Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token).Json.reportUrl }
    Assert-True ([bool]$script:Nrt83OurUrl) 'the sandbox report address is known'
    # As if this server had moved: the companion still posts to the old address.
    $p = Invoke-Nrt83Companion -Ip $ip -Path '/settings' -Method POST -Token $script:Nrt83Token -Body @{ report_url = $nrt83Stale }
    Assert-Equal 200 $p.Code 'stale report address set on the companion'
    $o = Invoke-VrmApi -Path ('/api/headset-adb-tools-status?id={0}' -f $script:Nrt83HwId) -TimeoutSec 60
    Add-TestEvidence ("owner with a stale address: {0}" -f (ConvertTo-Json -InputObject $o.Json.owner -Compress))
    Assert-Equal 'ours' ([string]$o.Json.owner.state) 'our token is accepted -> ours, not foreign (fix of 2026-11-09)'
    Assert-Equal $nrt83Stale ([string]$o.Json.owner.reportUrl) 'the stale address is reported'

    if ($depth -eq 'Full') {
        # Automatic: no push for 5 min -> bootstrap needed -> /status check -> /settings re-push.
        $deadline = (Get-Date).AddMinutes(9); $s = $null
        while ((Get-Date) -lt $deadline) {
            $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
            if ([string]$s.Json.reportUrl -eq $script:Nrt83OurUrl) { break }
            Start-Sleep -Seconds 15
        }
        Add-TestEvidence ("automatic re-point: reportUrl={0}" -f $s.Json.reportUrl)
        Assert-Equal $script:Nrt83OurUrl ([string]$s.Json.reportUrl) 'VRHM re-pointed the companion by itself (within 9 min)'
    } else {
        $r = Invoke-VrmApi -Path '/api/headset-companion-reattach' -Method POST -Body @{ id = $script:Nrt83HwId } -TimeoutSec 120
        Add-TestEvidence ("operator re-attach (Standard depth; Full waits for the automatic path): ok={0} state={1}" -f $r.Json.ok, $r.Json.state)
        Assert-True ([bool]$r.Json.ok) 're-attach ok'
        $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $script:Nrt83Token
        Assert-Equal $script:Nrt83OurUrl ([string]$s.Json.reportUrl) 'report address re-pointed'
    }
    $row = Wait-Nrt83Status -Id $script:Nrt83HwId -TimeoutSec 60 -PollMs 2000 -Until { param($x) [bool]$x.companion_fresh }
    Assert-True ([bool]$row.companion_fresh) 'pushes reach the sandbox again'
}

Invoke-RegressionTest -Name 'Headset: companion handed back to its original server' -Test {
    if (-not $script:Nrt83Borrowed) { Skip-Test 'the companion was not borrowed in this run' }
    Assert-True ($script:Nrt83Orig -and $script:Nrt83Orig.Restorable) 'original owner token known (else re-attach the headset from its own server)'
    $hw = $script:Nrt83Hw
    $ip = [string]$hw.IPAddress
    $o = $script:Nrt83Orig
    # Token first, over the trusted ADB channel (the sandbox token stops working).
    Assert-True (Invoke-Nrt83CompanionCmd -Cmd 'settoken' -Extra @('--es', 'token', [string]$o.Token)) 'original token sent over ADB'
    Start-Sleep -Milliseconds 800
    $set = @{ keep_awake = [bool]$o.KeepAwake }
    if ($o.ReportUrl) { $set.report_url = [string]$o.ReportUrl }
    $p = Invoke-Nrt83Companion -Ip $ip -Path '/settings' -Method POST -Token $o.Token -Body $set
    Assert-Equal 200 $p.Code 'original report address and keep-awake restored'
    $null = Invoke-Nrt83Companion -Ip $ip -Path '/approve' -Method POST -Token $o.Token -Body @{ enabled = [bool]$o.AutoApprove }
    $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $o.Token
    if ($o.BootMode -and (([string]$s.Json.bootMode -ne $o.BootMode) -or ($o.BootMode -eq 'CLASSIC' -and [int]$s.Json.classicPort -ne $o.ClassicPort))) {
        # The sandbox pushed its own boot ADB mode while it owned the companion.
        $bm = @{ mode = $o.BootMode }
        if ($o.ClassicPort -ge 1024) { $bm.port = $o.ClassicPort }
        $null = Invoke-Nrt83Companion -Ip $ip -Path '/adb/mode' -Method POST -Token $o.Token -Body $bm
        $s = Invoke-Nrt83Companion -Ip $ip -Path '/status' -Token $o.Token
    }
    Add-TestEvidence ("after hand-back: /status {0} reportUrl={1} keepAwake={2} autoApprove={3} bootMode={4}" -f $s.Code, $s.Json.reportUrl, $s.Json.keepAwake.enabled, $s.Json.autoApprove, $s.Json.bootMode)
    Assert-Equal 200 $s.Code 'the original token works again'
    if ($o.ReportUrl) { Assert-Equal $o.ReportUrl ([string]$s.Json.reportUrl) 'report address' }
    Assert-Equal ([bool]$o.KeepAwake) ([bool]$s.Json.keepAwake.enabled) 'keep awake'
    Assert-Equal ([bool]$o.AutoApprove) ([bool]$s.Json.autoApprove) 'auto-approve'
    if ($o.BootMode) { Assert-Equal $o.BootMode ([string]$s.Json.bootMode) 'boot ADB mode' }
    $script:Nrt83Borrowed = $false
}
