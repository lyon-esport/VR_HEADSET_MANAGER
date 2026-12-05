#Requires -Version 5.1
<#
.SYNOPSIS
    Section 84 - VRHM Companion server side (companion-hardening T5.1, ADR-0042/0043/0046).

.DESCRIPTION
    Dot-sourced by scripts\Invoke-NonRegressionTests.ps1 inside a section context.

    Tests, in order:
      1. The headset-free unit suite scripts\Test-Companion.ps1 (run from the DEV tree: scripts\ is
         not shipped in a release). The section fails when it fails.
      2. POST /api/companion/telemetry without a token, and with a wrong one, answers 401 with a
         tokenEpoch and no secret.
      3. /api/headsets-status records carry the companion fields (info_source, companion_fresh,
         companion_proto, push counters).
      4. /api/config/save refuses an unknown ADB.info_source with a 400 and leaves config unchanged.
      5. /api/headset-companion-approve (T4.2) answers 400 without an id and 404 for an unknown id.
      6. (needs hardware, SKIP otherwise) a headset whose companion pushes telemetry: proto 2, the
         auto-approve state reads back, and an on/off round trip of the switch is restored. Pick
         the headset with VRHM_TEST_COMPANION_HEADSET (registered name), else the first one with
         fresh companion telemetry.

    Light depth runs 1 and 2 only.

    ASCII only (CLAUDE.md rule 1).
#>

$target  = $global:TestRun.TargetRoot
$devRoot = $global:TestRun.DevRoot
$depth   = $global:TestRun.Depth
$appUp   = Confirm-SandboxApp -TargetRoot $target -DevRoot $devRoot

function Get-Nrt84Config {
    $cur = Invoke-VrmApi -Path '/api/config'
    $cfg = $cur.Json
    if ($cfg -and $cfg.config) { $cfg = $cfg.config }
    return $cfg
}

Invoke-RegressionTest -Name 'App is running' -Test {
    Assert-True $appUp 'the sandbox app is not running'
}

Invoke-RegressionTest -Name 'The headset-free unit suite (Test-Companion.ps1) passes' -Test {
    $script = Join-Path $devRoot 'scripts\Test-Companion.ps1'
    if (-not (Test-Path -LiteralPath $script)) { Skip-Test 'scripts\Test-Companion.ps1 not found in the dev tree' }
    # Same runner as section 86: the console host from $PSHOME (never the ISE), output to files,
    # a timeout, and one retry when the process itself fails (exit not 0/1).
    $psExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = Join-Path $PSHOME 'pwsh.exe' }
    $code = $null; $out = @(); $err = ''
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        $outFile = Join-Path $env:TEMP ('vrhm_nrt84_{0}_out.txt' -f [guid]::NewGuid().ToString('N'))
        $errFile = [IO.Path]::ChangeExtension($outFile, '.err.txt')
        try {
            $p = Start-Process -FilePath $psExe -PassThru -NoNewWindow `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $script)) `
                -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            $null = $p.Handle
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
    foreach ($f in ($failed | Select-Object -First 10)) { Add-TestEvidence $f }
    Assert-True ($code -eq 0) ("unit suite exit code {0}, {1} failed case(s)" -f $code, $failed.Count)
}

Invoke-RegressionTest -Name 'Telemetry push without a valid token is refused (401, tokenEpoch, no secret)' -Test {
    $body = @{ serial = 'NRT84-NO-SUCH-SERIAL'; proto = 2; run = 'nrt84'; seq = 1; full = $true; battery = 50 }
    $r = Invoke-VrmApi -Path '/api/companion/telemetry' -Method POST -Body $body
    Add-TestEvidence ("no token: HTTP {0} {1}" -f $r.StatusCode, $r.Raw)
    Assert-Equal 401 $r.StatusCode 'no token -> 401'
    Assert-NotNull $r.Json.tokenEpoch 'the 401 carries tokenEpoch'
    Assert-False ([bool]($r.Raw -match '"token"\s*:')) 'the 401 does not carry a token'
    $r2 = Invoke-VrmApi -Path '/api/companion/telemetry' -Method POST -Body $body -Headers @{ 'X-VRHM-Token' = '00000000000000000000000000000000' }
    Add-TestEvidence ("wrong token: HTTP {0}" -f $r2.StatusCode)
    Assert-Equal 401 $r2.StatusCode 'wrong token -> 401'
}


Invoke-RegressionTest -Name '/api/headsets-status carries the companion fields' -Test {
    if ($depth -eq 'Light') { Skip-Test 'not run at Light depth' }
    $r = Invoke-VrmApi -Path '/api/headsets-status'
    Assert-True ($r.Ok) '/api/headsets-status answers'
    $rows = @($r.Json)
    if ($rows.Count -eq 0) { Skip-Test 'no registered headset in the sandbox' }
    $row = $rows[0]
    foreach ($f in 'info_source', 'companion_fresh', 'companion_proto', 'companion_age_ms', 'push_count', 'token_drift') {
        Assert-True ([bool]$row.PSObject.Properties[$f]) ("record carries {0}" -f $f)
    }
    Add-TestEvidence ("{0}: info_source={1} fresh={2} proto={3}" -f $row.name, $row.info_source, $row.companion_fresh, $row.companion_proto)
}

Invoke-RegressionTest -Name '/api/config/save refuses an unknown ADB.info_source' -Test {
    if ($depth -eq 'Light') { Skip-Test 'not run at Light depth' }
    $orig = Get-Nrt84Config
    Assert-NotNull $orig.ADB 'config has an ADB section'
    $before = [string]$orig.ADB.info_source
    $bad = Get-Nrt84Config
    if ($bad.ADB.PSObject.Properties['info_source']) { $bad.ADB.info_source = 'bogus' }
    else { $bad.ADB | Add-Member -NotePropertyName info_source -NotePropertyValue 'bogus' }
    $s = Invoke-VrmApi -Path '/api/config/save' -Method POST -Body $bad -TimeoutSec 180
    Add-TestEvidence ("save with info_source=bogus: HTTP {0} {1}" -f $s.StatusCode, $s.Raw)
    Assert-Equal 400 $s.StatusCode 'invalid info_source -> 400'
    Assert-Match 'info_source' ([string]$s.Raw) 'the error names info_source'
    $after = [string](Get-Nrt84Config).ADB.info_source
    Assert-Equal $before $after 'config.json unchanged'
}

Invoke-RegressionTest -Name '/api/headset-companion-approve validates its id' -Test {
    if ($depth -eq 'Light') { Skip-Test 'not run at Light depth' }
    $a = Invoke-VrmApi -Path '/api/headset-companion-approve'
    Add-TestEvidence ("no id: HTTP {0}" -f $a.StatusCode)
    Assert-Equal 400 $a.StatusCode 'no id -> 400'
    $b = Invoke-VrmApi -Path '/api/headset-companion-approve?id=987654'
    Add-TestEvidence ("unknown id: HTTP {0}" -f $b.StatusCode)
    Assert-Equal 404 $b.StatusCode 'unknown id -> 404'
    $c = Invoke-VrmApi -Path '/api/headset-companion-approve' -Method POST -Body @{ enabled = $true }
    Assert-Equal 400 $c.StatusCode 'POST without id -> 400'
}

Invoke-RegressionTest -Name 'A companion headset: proto 2 and the auto-approve switch round trip' -Test {
    if ($depth -eq 'Light') { Skip-Test 'not run at Light depth' }
    $r = Invoke-VrmApi -Path '/api/headsets-status'
    $rows = @($r.Json)
    $want = [string]$env:VRHM_TEST_COMPANION_HEADSET
    $row = if ($want) { @($rows | Where-Object { [string]$_.name -eq $want })[0] } else { @($rows | Where-Object { $_.companion_fresh })[0] }
    if (-not $row) { Skip-Test 'no headset with fresh companion telemetry (set VRHM_TEST_COMPANION_HEADSET)' }
    Add-TestEvidence ("headset {0} (id {1}): proto={2} age={3} ms" -f $row.name, $row.id, $row.companion_proto, $row.companion_age_ms)
    Assert-True ([bool]$row.companion_fresh) 'companion telemetry is fresh'
    Assert-Equal 2 ([int]$row.companion_proto) 'companion speaks telemetry v2'

    $g = Invoke-VrmApi -Path ('/api/headset-companion-approve?id={0}' -f $row.id) -TimeoutSec 30
    Add-TestEvidence ("approve state: {0}" -f $g.Raw)
    Assert-True ([bool]$g.Json.ok) 'auto-approve state reads back'
    Assert-True ([string]$g.Json.thisPc -match '^([0-9A-F]{2}:){15}[0-9A-F]{2}$') 'this PC key fingerprint is known'
    $orig = [bool]$g.Json.autoApprove
    try {
        $s = Invoke-VrmApi -Path '/api/headset-companion-approve' -Method POST -Body @{ id = [int]$row.id; enabled = (-not $orig) } -TimeoutSec 30
        Assert-True ([bool]$s.Json.ok) 'switch change accepted'
        Assert-Equal (-not $orig) ([bool]$s.Json.autoApprove) 'switch changed on the companion'
    } finally {
        $back = Invoke-VrmApi -Path '/api/headset-companion-approve' -Method POST -Body @{ id = [int]$row.id; enabled = $orig } -TimeoutSec 30
        Add-TestEvidence ("restored: {0}" -f $back.Raw)
    }
    Assert-Equal $orig ([bool]$back.Json.autoApprove) 'switch restored'
}
