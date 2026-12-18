#Requires -Version 5.1
<#
.SYNOPSIS
    Section 10 - release packaging invariants, then boot the sandbox and prove
    every service came up.

.DESCRIPTION
    Dot-sourced by scripts\Invoke-NonRegressionTests.ps1 inside a section
    context. Ordering matters: the "nothing personal was shipped" checks must
    run BEFORE the sandbox is seeded, because seeding creates exactly the files
    those checks assert are absent.

    The binary-path checks here are the cheap ones that catch the failure mode
    CLAUDE.md rule 7 records as having shipped broken once already:
    templates\config\config.json drifting away from what .releaseinclude puts
    in the zip, producing an app that dies at startup with
    "ADB executable not found".

    ASCII only (CLAUDE.md rule 1).
#>

$target  = $global:TestRun.TargetRoot
$devRoot = Split-Path -Parent $PSScriptRoot
$devRoot = Split-Path -Parent $devRoot          # scripts\nonRegressionTests\tests -> scripts
$devRoot = Split-Path -Parent $devRoot          # scripts -> repo root
$paths   = Get-SandboxPaths -TargetRoot $target

# ---------------------------------------------------------------------------
# Packaging - what the zip must and must not contain
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Release contains main.ps1 and the launcher' -Test {
    Assert-FileExists $paths.MainPs1 'main.ps1'
    Assert-FileExists (Join-Path $target 'START_VR_HEADSET_MANAGER.exe') 'START_VR_HEADSET_MANAGER.exe'
    Assert-FileExists (Join-Path $target 'modules\scripts_init.ps1') 'modules\scripts_init.ps1'
}

Invoke-RegressionTest -Name 'Shipped config template parses' -Test {
    Assert-FileExists $paths.TemplateConfig 'templates\config\config.json'
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    Assert-NotNull $cfg 'parsed template config'
    Assert-NotNull $cfg.scrcpy.folder   'scrcpy.folder'
    Assert-NotNull $cfg.ADB.folder      'ADB.folder'
    Assert-NotNull $cfg.mediamtx.folder 'mediamtx.folder'
    Add-TestEvidence ("scrcpy.folder   = {0}" -f $cfg.scrcpy.folder)
    Add-TestEvidence ("ADB.folder      = {0}" -f $cfg.ADB.folder)
    Add-TestEvidence ("mediamtx.folder = {0}" -f $cfg.mediamtx.folder)
}

Invoke-RegressionTest -Name 'Release package and pinned binaries (ADR-0058)' -Test {
    # release.json "binaries" pins the exact scrcpy / MediaMTX / ffmpeg builds; a net package ships
    # none of them (downloaded at first start), a full package ships exactly those folders.
    $relPath = Join-Path $target 'release.json'
    Assert-FileExists $relPath 'release.json'
    $rel = Read-JsonFileUtf8 -Path $relPath
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    if (-not $rel.PSObject.Properties['binaries'] -or $null -eq $rel.binaries) {
        Skip-Test 'release.json has no binaries block (built before ADR-0058)'
        return
    }
    $pkg = [string]$rel.package
    Assert-True ($pkg -in @('net', 'full')) ("release.json package is '{0}', expected net or full" -f $pkg)
    Add-TestEvidence ("package = {0}" -f $pkg)
    $want = @{ scrcpy = [string]$cfg.scrcpy.folder; mediamtx = [string]$cfg.mediamtx.folder; ffmpeg = [string]$cfg.ffmpeg.folder }
    Assert-Equal $cfg.scrcpy.folder $cfg.ADB.folder 'scrcpy.folder vs ADB.folder'
    foreach ($n in @('scrcpy', 'mediamtx', 'ffmpeg')) {
        $pin = $rel.binaries.$n
        Assert-NotNull $pin ("binaries.{0}" -f $n)
        Assert-Equal (($want[$n]) -replace '/', '\') (([string]$pin.folder) -replace '/', '\') ("binaries.{0}.folder vs the template" -f $n)
        Assert-True ([string]$pin.url -match '^https://github\.com/') ("binaries.{0}.url is not an official GitHub download: {1}" -f $n, $pin.url)
        Assert-True ([string]$pin.sha256 -match '^[0-9a-f]{64}$') ("binaries.{0}.sha256 is not a SHA-256" -f $n)
        Add-TestEvidence ("{0,-8} {1,-8} {2}" -f $n, $pin.version, $pin.url)
    }
    $shipped = @($rel.files | ForEach-Object { [string]$_.path } | Where-Object { $_ -match '^(?i)sources/(scrcpy|mediamtx|ffmpeg)/' })
    $tops = @($shipped | ForEach-Object { ($_ -split '/')[0..2] -join '/' } | Select-Object -Unique)
    Add-TestEvidence ("binary folders shipped: {0}" -f $(if ($tops.Count) { $tops -join ', ' } else { 'none' }))
    if ($pkg -eq 'net') {
        Assert-True ($shipped.Count -eq 0) ("a net package ships binaries: {0}" -f ($tops -join ', '))
        $rb = $global:TestRun.ReleaseBinaries
        if ($rb) {
            Add-TestEvidence ("first-start download: installed [{0}], failed [{1}]" -f (@($rb.Installed) -join ', '), ((@($rb.Failed) | ForEach-Object { $_.Name + ': ' + $_.Error }) -join '; '))
            Assert-True (@($rb.Failed).Count -eq 0) 'a pinned binary could not be downloaded'
        }
    } else {
        $expected = @($want.Values | ForEach-Object { 'sources/' + (($_ -replace '\\', '/').ToLowerInvariant()) }) | Sort-Object
        Assert-Equal ($expected -join ',') ((@($tops | ForEach-Object { $_.ToLowerInvariant() }) | Sort-Object) -join ',') 'binary folders of the full package'
    }
}

Invoke-RegressionTest -Name 'scrcpy.exe exists where the shipped config points' -Test {
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    $exe = Join-Path (Join-Path $paths.SourcesFolder $cfg.scrcpy.folder) 'scrcpy.exe'
    Add-TestEvidence ("expected: {0}" -f $exe)
    Assert-FileExists $exe 'scrcpy.exe'
}

Invoke-RegressionTest -Name 'adb.exe exists where the shipped config points' -Test {
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    $exe = Join-Path (Join-Path $paths.SourcesFolder $cfg.ADB.folder) 'adb.exe'
    Add-TestEvidence ("expected: {0}" -f $exe)
    Assert-FileExists $exe 'adb.exe'
}

Invoke-RegressionTest -Name 'scrcpy.folder and ADB.folder agree' -Test {
    # The scrcpy release bundles adb.exe, so these two keys must always point
    # at the same folder (CLAUDE.md rule 7).
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    Assert-Equal $cfg.scrcpy.folder $cfg.ADB.folder 'scrcpy.folder vs ADB.folder'
}

Invoke-RegressionTest -Name 'mediamtx.exe exists where the shipped config points' -Test {
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    $exe = Join-Path (Join-Path $paths.SourcesFolder $cfg.mediamtx.folder) 'mediamtx.exe'
    Add-TestEvidence ("expected: {0}" -f $exe)
    Assert-FileExists $exe 'mediamtx.exe'
}

Invoke-RegressionTest -Name 'ffmpeg acquisition path is shipped' -Test {
    # ffmpeg.exe is deliberately NOT bundled - it is ~102 MB, which would more
    # than double the release zip. The first-run wizard downloads it instead
    # (Invoke-FfmpegDownload in welcome.ps1). So the invariant to protect is
    # that the ACQUISITION PATH ships, not the binary.
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    $folder = 'ffmpeg'
    if ($cfg.ffmpeg -and $cfg.ffmpeg.folder) { $folder = $cfg.ffmpeg.folder }
    $exe = Join-Path (Join-Path $paths.SourcesFolder $folder) 'ffmpeg.exe'

    if (Test-Path -LiteralPath $exe) {
        Add-TestEvidence ("ffmpeg.exe is bundled at {0}" -f $exe)
        return
    }

    Add-TestEvidence 'ffmpeg.exe not bundled (expected) - checking the download path instead'

    $welcome = Join-Path $target 'modules\welcome.ps1'
    Assert-FileExists $welcome 'modules\welcome.ps1 (first-run wizard)'
    $welcomeText = Get-Content -LiteralPath $welcome -Raw -Encoding UTF8
    Assert-True ($welcomeText -match 'Invoke-FfmpegDownload') `
        'welcome.ps1 ships without Invoke-FfmpegDownload - a fresh install could never obtain ffmpeg'

    # S9-1 moved the binary updaters out of utils.ps1 into binary_updates.ps1.
    $updaters = Join-Path $target 'modules\binary_updates.ps1'
    Assert-FileExists $updaters 'modules\binary_updates.ps1'
    $updatersText = Get-Content -LiteralPath $updaters -Raw -Encoding UTF8
    Assert-True ($updatersText -match 'function\s+Update-FfmpegBinary') `
        'binary_updates.ps1 ships without Update-FfmpegBinary - the ffmpeg updater is missing'
}

Invoke-RegressionTest -Name 'ADB modules ship split (S9-2)' -Test {
    # S9-2 split adb_functions.ps1 by concern. A leftover adb_functions.ps1 would still be
    # dot-sourced by the scripts_init.ps1 glob and redefine functions with older copies.
    $split = [ordered]@{
        'adb_transport.ps1'       = 'Invoke-AdbCmd'
        'adb_telemetry.ps1'       = 'Get-HeadsetBatteryStatus'
        'adb_apps.ps1'            = 'Update-InstalledAppsCache'
        'adb_device_settings.ps1' = 'Invoke-HeadsetWifiPush'
        'companion_api.ps1'       = 'Get-CompanionInfo'
    }
    foreach ($file in $split.Keys) {
        $path = Join-Path $target ("modules\" + $file)
        Assert-FileExists $path ("modules\" + $file)
        $text = Get-Content -LiteralPath $path -Raw -Encoding UTF8
        Assert-True ($text -match ('function\s+' + $split[$file] + '\b')) `
            ("{0} ships without {1}" -f $file, $split[$file])
    }
    $old = Join-Path $target 'modules\adb_functions.ps1'
    Assert-True (-not (Test-Path -LiteralPath $old)) `
        'modules\adb_functions.ps1 is still present - it would override the S9-2 split modules'
}

Invoke-RegressionTest -Name 'Wireless-ADB activator APK is bundled' -Test {
    $cfg = Read-JsonFileUtf8 -Path $paths.TemplateConfig
    Assert-NotNull $cfg.apk.adbWirelessActivatorFolder 'apk.adbWirelessActivatorFolder'
    $apk = Join-Path (Join-Path $paths.SourcesFolder $cfg.apk.adbWirelessActivatorFolder) $cfg.apk.adbWirelessActivatorApk
    Add-TestEvidence ("expected: {0}" -f $apk)
    Assert-FileExists $apk 'wireless-ADB activator APK'
}

Invoke-RegressionTest -Name 'Test harness is NOT shipped in the release' -Test {
    # The harness proving its own exclusion. scripts\ is hard-excluded by
    # Create-ZipRelease.ps1 before .releaseinclude is even consulted; if that
    # ever changes, this fails the release immediately.
    Assert-FileMissing $paths.ScriptsFolder 'scripts\ folder'
}

Invoke-RegressionTest -Name 'No personal data shipped in the release' -Test {
    # Must run before the sandbox is seeded - seeding creates these very files.
    #
    # A folder that already hosted a run legitimately holds config\, data\ and logs\
    # (a run that keeps the app alive leaves them for troubleshooting), so there is
    # nothing left to prove about the zip. Same idea as .releaseinclude: those paths
    # are runtime output, never package content. Markers of a previous run: the
    # app database, or the nrt_runs_* archive folder next to the app folder.
    $usedMarkers = @()
    if (Test-Path -LiteralPath (Join-Path $paths.DataFolder 'vrhm.db')) { $usedMarkers += 'data\vrhm.db' }
    $releaseParent = Split-Path -Path $target -Parent
    if ($releaseParent -and (Test-Path -LiteralPath $releaseParent)) {
        $archives = @(Get-ChildItem -LiteralPath $releaseParent -Directory -Filter 'nrt_runs_*' -ErrorAction SilentlyContinue)
        if ($archives.Count -gt 0) { $usedMarkers += $archives[0].Name }
    }
    if ($usedMarkers.Count -gt 0) {
        Skip-Test ("target already used by a previous run ({0}); re-extract the release to verify packaging" -f ($usedMarkers -join ', '))
    }

    Assert-FileMissing $paths.ConfigFile 'config\config.json'
    Assert-FileMissing (Join-Path $target 'config\mediamtx_headsets.yml') 'config\mediamtx_headsets.yml'

    $strayCsv = @()
    if (Test-Path -LiteralPath $paths.DataFolder) {
        $strayCsv = @(Get-ChildItem -LiteralPath $paths.DataFolder -Filter '*.csv' -File -ErrorAction SilentlyContinue)
    }
    foreach ($f in $strayCsv) { Add-TestEvidence ("stray: data\{0}" -f $f.Name) }
    Assert-True ($strayCsv.Count -eq 0) ("release ships {0} personal CSV file(s) under data\" -f $strayCsv.Count)

    $strayLogs = @()
    if (Test-Path -LiteralPath $paths.LogsFolder) {
        $strayLogs = @(Get-ChildItem -LiteralPath $paths.LogsFolder -Recurse -File -ErrorAction SilentlyContinue)
    }
    Assert-True ($strayLogs.Count -eq 0) ("release ships {0} log file(s)" -f $strayLogs.Count)
}

Invoke-RegressionTest -Name 'No generated per-headset pages shipped' -Test {
    $generated = @()
    if (Test-Path -LiteralPath $paths.WebsiteFolder) {
        $generated = @(Get-ChildItem -LiteralPath $paths.WebsiteFolder -Filter '*`[*`].html' -File -ErrorAction SilentlyContinue)
    }
    foreach ($f in $generated) { Add-TestEvidence ("stray: website\{0}" -f $f.Name) }
    Assert-True ($generated.Count -eq 0) ("release ships {0} generated overlay page(s)" -f $generated.Count)
}

Invoke-RegressionTest -Name 'version.txt matches the requested version' -Test {
    $versionFile = Join-Path $target 'version.txt'
    Assert-FileExists $versionFile 'version.txt'
    $shipped = (Get-Content -LiteralPath $versionFile -Raw -Encoding UTF8).Trim()
    Add-TestEvidence ("version.txt = '{0}', run version = '{1}'" -f $shipped, $global:TestRun.Version)
    Assert-True ($shipped -like ("*" + $global:TestRun.Version + "*")) `
        ("version.txt says '{0}' but the run is labelled '{1}'" -f $shipped, $global:TestRun.Version)
}

Invoke-RegressionTest -Name 'Mandatory en-US translations are shipped' -Test {
    Assert-FileExists (Join-Path $target 'modules\translations\en-US.psd1') 'en-US.psd1'
}

Invoke-RegressionTest -Name 'Translation parity across shipped locales' -Test {
    # Delegate to the existing checker rather than reimplementing it.
    $checker = Join-Path $devRoot 'scripts\Test-TranslationParity.ps1'
    if (-not (Test-Path -LiteralPath $checker)) { Skip-Test 'Test-TranslationParity.ps1 not found' }

    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $checker -RepoRoot $target 2>&1
    $code = $LASTEXITCODE
    foreach ($line in @($output)) { Add-TestEvidence ([string]$line) }

    if ($code -eq 2) { Skip-Test 'en-US.psd1 unreadable for the parity checker' }

    $text = (@($output) | ForEach-Object { [string]$_ }) -join "`n"
    $parityDrift = $text -match 'Translation parity: DRIFT'
    $limitHit    = $text -match 'Key-count limit: EXCEEDED'

    # Real drift (missing/extra/type-mismatched key, unparsable file) is always a FAIL.
    Assert-True (-not $parityDrift) 'translation drift between locales (see evidence for the dotted keys)'
    # Top level at or over the warn threshold (480) is a hard FAIL since S1-5.
    Assert-True (-not $limitHit) 'a translation hashtable has >= 480 top-level keys (hard limit 500): regroup under a nested key'
    Assert-Equal 0 $code 'Test-TranslationParity exit code'
}

# ---------------------------------------------------------------------------
# Boot
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Sandbox profile is provisioned' -Test {
    $cfg = Initialize-SandboxConfig -TargetRoot $target -DevRoot $devRoot
    Assert-NotNull $cfg 'seeded config'
    Assert-FileExists $paths.ConfigFile 'config\config.json'
    # No known_headsets.csv to seed any more: the registry is a table the app
    # creates for itself on first start.

    $written = Read-JsonFileUtf8 -Path $paths.ConfigFile
    Assert-NotNull $written 'seeded config re-parses'
    Assert-Equal $false $written.WebServer.openBrowserOnStartup 'openBrowserOnStartup override'
    Add-TestEvidence ("web server port  = {0}" -f $written.WebServer.port)
    Add-TestEvidence ("record folder    = {0}" -f $written.scrcpy.recordFolder)
    Add-TestEvidence ("VQA enabled      = {0}" -f $written.VideoQualityAutomation.enabled)
}

Invoke-RegressionTest -Name 'Config schema matches the template' -Test {
    # Structural drift (missing/extra key, type mismatch) between the seeded
    # config\config.json and templates\config\config.json is a FAIL; value
    # differences are INFO-only inside the script and show up as evidence.
    $checker = Join-Path $devRoot 'scripts\Test-ConfigSchema.ps1'
    if (-not (Test-Path -LiteralPath $checker)) { Skip-Test 'Test-ConfigSchema.ps1 not found' }

    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $checker -RepoRoot $target 2>&1
    $code = $LASTEXITCODE
    foreach ($line in @($output)) { Add-TestEvidence ([string]$line) }

    if ($code -eq 2) { Skip-Test 'config.json or its template unreadable for the schema checker' }
    Assert-Equal 0 $code 'Test-ConfigSchema exit code (structural drift)'
}

Invoke-RegressionTest -Name 'App boots and every service comes up' -Test {
    $up = Confirm-SandboxApp -TargetRoot $target -DevRoot $devRoot -TimeoutSeconds 180
    Assert-True $up 'the app did not reach a ready state within 180s'
}

Invoke-RegressionTest -Name 'Web server PID file points at a live web server' -Test {
    Assert-FileExists $paths.WebServerPid 'data\webserver.pid'
    $storedPid = (Get-Content -LiteralPath $paths.WebServerPid -Raw -Encoding UTF8).Trim()
    Assert-Match $storedPid '^\d+$' 'webserver.pid contents'

    $proc = Get-Process -Id ([int]$storedPid) -ErrorAction SilentlyContinue
    Assert-NotNull $proc ("process {0} from webserver.pid" -f $storedPid)

    # Identity check, not just liveness: a bare PID test once let the watchdog
    # latch onto main.ps1 and never relaunch the server.
    $cim = Get-CimInstance Win32_Process -Filter "ProcessId = $storedPid" -ErrorAction SilentlyContinue
    Assert-NotNull $cim 'Win32_Process row for the web server PID'
    Add-TestEvidence ("cmdline: " + (Get-VrmApiExcerpt $cim.CommandLine 160))
    Assert-True ($cim.CommandLine -match 'web_server\.ps1') 'webserver.pid does not point at web_server.ps1'
}

Invoke-RegressionTest -Name 'mediamtx PID file points at a live mediamtx' -Test {
    $cfg = Read-JsonFileUtf8 -Path $paths.ConfigFile
    if (-not [bool]$cfg.mediamtx.enabled) { Skip-Test 'mediamtx disabled in config' }

    Assert-FileExists $paths.MediaMtxPid 'data\mediamtx.pid'
    $storedPid = (Get-Content -LiteralPath $paths.MediaMtxPid -Raw -Encoding UTF8).Trim()
    Assert-Match $storedPid '^\d+$' 'mediamtx.pid contents'
    $proc = Get-Process -Id ([int]$storedPid) -ErrorAction SilentlyContinue
    Assert-NotNull $proc ("process {0} from mediamtx.pid" -f $storedPid)
    Assert-Equal 'mediamtx' $proc.ProcessName 'mediamtx.pid process name'
}

Invoke-RegressionTest -Name 'Reaper watchdog is running' -Test {
    $reapers = @(Get-VrmProcessInventory -UnderRoot $target | Where-Object { $_.Role -eq 'reaper' })
    Add-TestEvidence ("reaper processes found: {0}" -f $reapers.Count)
    Assert-True ($reapers.Count -ge 1) 'no reaper.ps1 process found - ungraceful-exit cleanup will not happen'
}

Invoke-RegressionTest -Name 'VRMonitor is producing monitoring data' -Test {
    # Live status is a table now (ADR-0016). The startup seed gives every
    # registered headset a row before the first poll, so the check is that the
    # database exists and the status view is queryable - not that a CSV appeared.
    Assert-FileExists $paths.Database 'data\vrhm.db'
    $statusRows = @(Get-SandboxDbRows -TargetRoot $target -Sql 'SELECT ID FROM v_headset_status;')
    $registry   = @(Get-SandboxHeadsets -TargetRoot $target)
    Add-TestEvidence ("registry rows={0}  status rows={1}" -f $registry.Count, $statusRows.Count)
    Assert-Equal $registry.Count $statusRows.Count 'every registered headset has a live-status row'

    # The snapshot is a DATABASE row, not a file (ADR-0017). Update-ComputerMonitoring
    # writes it with Set-DbKeyValue -Key 'computer_monitoring'; data\computer_monitoring.json
    # is no longer produced at all. This used to assert on that file and so failed on
    # every run after the SQLite migration.
    # The endpoint answers 404 until the first snapshot exists, and the body IS
    # the snapshot object (no envelope) - so poll until Timestamp shows up.
    $deadline = (Get-Date).AddSeconds(60)
    $snapshot = $null
    while ((Get-Date) -lt $deadline) {
        $r = Invoke-VrmApi -Path '/api/computer-monitoring'
        if ($r.Ok -and $r.Json -and $r.Json.Timestamp) { $snapshot = $r.Json; break }
        Start-Sleep -Milliseconds 750
    }
    Assert-NotNull $snapshot 'GET /api/computer-monitoring returns a snapshot'
    Assert-NotNull $snapshot.Timestamp 'snapshot Timestamp'
    Assert-NotNull $snapshot.CPU 'snapshot CPU node'
    Add-TestEvidence ("timestamp = {0}" -f $snapshot.Timestamp)
    Add-TestEvidence ("cpu       = {0}" -f $snapshot.CPU.Model)
}

Invoke-RegressionTest -Name 'Startup produced no unexpected ERROR log lines' -Test {
    $logRoot = Join-Path $paths.LogsFolder $env:COMPUTERNAME
    if (-not (Test-Path -LiteralPath $logRoot)) { Skip-Test 'no log folder produced yet' }

    $logFile = Get-ChildItem -LiteralPath $logRoot -Filter 'log_*.txt' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($null -eq $logFile) { Skip-Test 'no log file produced yet' }

    Add-TestEvidence ("log: {0}" -f $logFile.FullName)
    $lines = @(Get-Content -LiteralPath $logFile.FullName -Encoding UTF8 -ErrorAction SilentlyContinue)
    $errors = @($lines | Where-Object { $_ -match '\[ERROR\]' })

    # Benign on a fresh sandbox with no headsets registered yet.
    $benign = @(
        'No headset',
        'not found in the known headsets',
        'known_headsets.csv is empty',
        'No device'
    )
    $unexpected = @($errors | Where-Object {
        $line = $_
        $isBenign = $false
        foreach ($pattern in $benign) { if ($line -like "*$pattern*") { $isBenign = $true } }
        -not $isBenign
    })

    foreach ($e in ($unexpected | Select-Object -First 15)) { Add-TestEvidence $e }
    if ($unexpected.Count -gt 0) {
        Write-TestWarning ("{0} unexpected ERROR line(s) during startup" -f $unexpected.Count)
    }
}
