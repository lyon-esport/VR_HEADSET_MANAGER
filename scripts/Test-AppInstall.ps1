<#
.SYNOPSIS
    Tests of the app install (modules\app_install.ps1), of its web routes and of the version compare
    that decides which app updates are shown (Test-AppVersionNewer).

.DESCRIPTION
    Never touches a headset: adb is replaced by a small script that records its arguments.
    - Test-AppVersionNewer: newer, older, equal, build tags, unreadable versions.
    - Upload: file name checks, chunks put back together, missing part refused, cleanup.
    - Which APK and which game data files are taken, and where they go on the headset.
    - Invoke-AppInstall: fresh install, already installed, overwrite, older version, adb errors.
    - Static: route rows, page wiring.
    Live, only with -BaseUrl (a running app): opens an upload, sends chunks, deletes it. With
    -HeadsetName too, sends the APK of -ApkPath (default: the bundled Companion) and stops at the
    "already installed" question, so nothing changes on the headset.
    Prints PASS/FAIL per case; exit 1 when any case fails.

.EXAMPLE
    powershell.exe -NoProfile -File "<repo>\scripts\Test-AppInstall.ps1"
    powershell.exe -NoProfile -File "<repo>\scripts\Test-AppInstall.ps1" -BaseUrl http://localhost:8080 -HeadsetName Q3_BLUE
#>
param([string]$BaseUrl = '', [string]$HeadsetName = '', [string]$ApkPath = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:fails = 0
$script:count = 0
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')   # Assert-Case
function Get-Text([string]$Rel) { return [System.IO.File]::ReadAllText((Join-Path $root $Rel), [System.Text.UTF8Encoding]::new($false)) }
function Get-FunctionText([string]$Text, [string]$Name) {
    return [regex]::Match($Text, '(?ms)^function ' + [regex]::Escape($Name) + ' \{.*?^\}').Value
}
if (-not $ApkPath) { $ApkPath = Join-Path $root 'sources/VRHM Companion/VRHM-Companion.apk' }

# ------------------------------------------------------------------ versions
. ([scriptblock]::Create((Get-FunctionText (Get-Text 'modules/adb_apps.ps1') 'Test-AppVersionNewer')))
$cases = @(
    @('1.0.46', '1.0.48', $false), @('1.0.48', '1.0.48', $false), @('1.0.49', '1.0.48', $true),
    @('0.950.2.03f010-beta-perma-rooms-beta', '0.950.2.a276a2-beta-perma-rooms-beta', $false),
    @('2.44l', '2.44h', $true),    @('2.44h', '2.44l', $false),   @('1.0.4d', '1.0.4', $false),
    @('1.0f2', '1.0f1', $true),    @('1.0-rc2', '1.0-rc1', $true),
    @('0.434.0_2026.7.29.4', '0.335.2_2024.8.6.20', $true),       @('1.86T', '1.77j', $true),
    @('v1.22.6 (eb25835b4)', 'v1.22.6', $false),
    @('1.0.10', '1.0.9', $true),   @('1.2', '1.2.0', $false),     @('1.2.0.1', '1.2', $true),
    @('v2.1', '2.0', $true),       @('2.0', '10.0', $false),      @('1.35.0', '1.35.0_8016709773', $false),
    @('1.35.0_9', '1.35.0', $false), @('1.35.0_10', '1.35.0_9', $true), @('1.36.0', '1.35.0_8016709773', $true),
    @('20251201123456789012345678901234', '3', $true),
    @('', '1.0', $false), @('1.0', '', $false), @('beta', '1.0', $false), @($null, $null, $false)
)
foreach ($c in $cases) {
    $r = Test-AppVersionNewer -Candidate $c[0] -Installed $c[1]
    Assert-Case ("version '{0}' newer than '{1}' = {2}" -f $c[0], $c[1], $c[2]) ($r -is [bool] -and $r -eq $c[2]) "got $r"
}

# ------------------------------------------------------------------ sandbox
$sandbox = Join-Path $root ('data/jobs/test_app_install_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[System.IO.Directory]::CreateDirectory($sandbox) | Out-Null
. (Join-Path $root 'modules/companion_api.ps1')
. (Join-Path $root 'modules/app_install.ps1')
$global:ScriptPath = $sandbox      # uploads go to <sandbox>\data\jobs

try {
    # The real parser on a real APK, before it is replaced by a fake.
    $real = Get-ApkManifestInfo -Path (Join-Path $root 'sources/VRHM Companion/VRHM-Companion.apk')
    Assert-Case 'APK manifest: package, version, no split' ($real.Package -eq 'com.vrheadsetmanager.companion' -and $real.VersionName -and $real.VersionCode -gt 0 -and $real.Split -eq '')

    # ------------------------------------------------------------------ upload
    Assert-Case 'path: folder kept, backslash accepted' ((ConvertTo-InstallRelativePath -Path 'My Game (v2)\com.a.b\main.obb') -eq 'My Game (v2)/com.a.b/main.obb')
    $bad = @('..\x.apk', 'a/../b.apk', 'C:\x.apk', "a'b.apk", 'a"b.apk', "a`nb.apk", '', 'a//b.apk') | Where-Object { ConvertTo-InstallRelativePath -Path $_ }
    Assert-Case 'path: unsafe names refused' (@($bad).Count -eq 0) ($bad -join ' | ')
    Assert-Case 'upload: no APK refused' (-not (New-AppInstallUpload -Files @(@{ path = 'a.obb'; size = 1 })).Ok)
    Assert-Case 'upload: missing size refused' (-not (New-AppInstallUpload -Files @(@{ path = 'a.apk' })).Ok)
    Assert-Case 'upload: unknown id has no chunk path' ((Get-AppInstallChunkPath -UploadId ('0' * 32) -File 0 -Chunk 0) -eq '')
    Assert-Case 'upload: malformed id has no path' ((Get-AppInstallUploadPath -UploadId '../../x') -eq '')

    $accent = 'Jeu ' + [char]0xE9 + 't' + [char]0xE9 + ' (1).apk'
    $up = New-AppInstallUpload -Files @(@{ path = $accent; size = 10 }, @{ path = 'com.a.b/main.1.com.a.b.obb'; size = 3 })
    Assert-Case 'upload: accent, space and brackets accepted' $up.Ok $up.Error
    $n = 0
    foreach ($part in @('01234', '567', '89')) { [System.IO.File]::WriteAllText((Get-AppInstallChunkPath -UploadId $up.UploadId -File 0 -Chunk $n), $part); $n++ }
    $upDir = Get-AppInstallUploadPath -UploadId $up.UploadId
    $files = @(Get-UploadedInstallFiles -Dir $upDir)
    Assert-Case 'upload: names read back' ($files.Count -eq 2 -and $files[0].Rel -eq $accent)
    Join-UploadedInstallFile -File $files[0]
    Assert-Case 'join: content in order, .apk name' ([System.IO.File]::ReadAllText($files[0].Local) -eq '0123456789' -and $files[0].Local -match 'f0\.apk$')
    Assert-Case 'join: pieces deleted' (@(Get-ChildItem -LiteralPath $upDir -Filter 'f0.c*').Count -eq 0)
    $again = @(Get-UploadedInstallFiles -Dir $upDir)[0]
    Join-UploadedInstallFile -File $again
    Assert-Case 'join: second run keeps the file' ([System.IO.File]::ReadAllText($again.Local) -eq '0123456789')
    $err = ''; try { Join-UploadedInstallFile -File $files[1] } catch { $err = $_.Exception.Message }
    Assert-Case 'join: missing file refused' ($err -match 'incomplete') $err
    [System.IO.File]::WriteAllText((Get-AppInstallChunkPath -UploadId $up.UploadId -File 1 -Chunk 0), 'ab')
    $err = ''; try { Join-UploadedInstallFile -File $files[1] } catch { $err = $_.Exception.Message }
    Assert-Case 'join: short file refused' ($err -match '2 of 3') $err
    Remove-AppInstallUpload -UploadId $up.UploadId
    Assert-Case 'upload: removed' (-not (Test-Path -LiteralPath $upDir))

    # ------------------------------------------------------------------ selection
    # A fake parser: "<package>~<versionCode>[~<split>].apk".
    function Get-ApkManifestInfo {
        param([string]$Path)
        $p = [System.IO.Path]::GetFileNameWithoutExtension($Path).Split('~')
        if ($p.Count -lt 2) { return $null }
        return @{ Package = $p[0]; VersionName = '1.' + $p[1]; VersionCode = [int64]$p[1]; Split = $(if ($p.Count -gt 2) { $p[2] } else { '' }) }
    }
    function New-F([string]$Rel, [int64]$Size = 5) { return [PSCustomObject]@{ Rel = $Rel; Size = $Size; Local = $Rel; Index = -1; Dir = '' } }
    $s = Select-InstallApkSet -Files @((New-F 'com.a.b~3~arm64.apk'), (New-F 'com.a.b~3.apk'))
    Assert-Case 'APK set: base first, then split' (-not $s.Error -and $s.Files[0].Rel -eq 'com.a.b~3.apk' -and $s.Files.Count -eq 2) $s.Error
    Assert-Case 'APK set: two apps refused' ((Select-InstallApkSet -Files @((New-F 'com.a.b~3.apk'), (New-F 'com.c.d~1.apk'))).Error -match 'choose only one')
    Assert-Case 'APK set: unreadable refused' ((Select-InstallApkSet -Files @((New-F 'broken.apk'))).Error -match 'not a valid APK')

    function Get-Targets([string[]]$Rels) { return (@(Select-InstallObbFiles -Files @($Rels | ForEach-Object { New-F $_ }) -Package 'com.a.b' | ForEach-Object { $_.Target } | Sort-Object) -join ',') }
    Assert-Case 'OBB: package folder'          ((Get-Targets @('G/x.apk', 'G/com.a.b/main.1.obb', 'G/com.a.b/sub/d.bin')) -eq 'main.1.obb,sub/d.bin')
    Assert-Case 'OBB: next to the APK'         ((Get-Targets @('G/x.apk', 'G/main.1.obb', 'G/readme.txt')) -eq 'main.1.obb')
    Assert-Case 'OBB: doubled package folder'  ((Get-Targets @('G/x.apk', 'G/com.a.b/com.a.b/main.1.obb')) -eq 'main.1.obb')
    Assert-Case 'OBB: app folder named like the package' ((Get-Targets @('com.a.b/x.apk', 'com.a.b/main.1.obb', 'com.a.b/readme.txt')) -eq 'main.1.obb')
    Assert-Case 'OBB: none'                    ((Get-Targets @('x.apk')) -eq '')

    $game = Join-Path $sandbox 'My Game'
    [System.IO.Directory]::CreateDirectory((Join-Path $game 'com.a.b/sub')) | Out-Null
    [System.IO.Directory]::CreateDirectory((Join-Path $game 'Photos')) | Out-Null
    foreach ($f in @('com.a.b~3.apk', 'notes.txt', 'Photos/p.obb', 'com.a.b/main.1.com.a.b.obb', 'com.a.b/sub/d.bin')) { [System.IO.File]::WriteAllText((Join-Path $game $f), 'hello') }
    $local = @(Get-LocalInstallFiles -Path $game)
    Assert-Case 'server folder: APK and package folder only' ((@($local | ForEach-Object { $_.Rel } | Sort-Object) -join ',') -eq 'com.a.b/main.1.com.a.b.obb,com.a.b/sub/d.bin,com.a.b~3.apk') (@($local | ForEach-Object { $_.Rel }) -join ',')

    # ------------------------------------------------------------------ install with a fake adb
    $log = Join-Path $sandbox 'adb.log'
    $env:VRHM_FAKE_ADB_LOG = $log
    if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
        $adb = Join-Path $sandbox 'adb.cmd'
        [System.IO.File]::WriteAllText($adb, (@(
            '@echo off', 'echo %*>>"%VRHM_FAKE_ADB_LOG%"',
            'echo %*| findstr /C:"getprop ro.serialno" >nul && (echo SERIAL1& exit /b 0)',
            'echo %*| findstr /E /C:" devices" >nul && (echo List of devices attached& echo USB1    device& exit /b 0)',
            'if defined VRHM_FAKE_DROP echo %*| findstr /C:"10.0.0.5:5555" | findstr /C:" %VRHM_FAKE_DROP% " >nul && (echo adb: failed to install x.apk:  device offline& exit /b 1)',
            'echo %*| findstr /C:"CompanionService" >nul && (echo   * ServiceRecord{1 u0}& exit /b 0)',
            'echo %*| findstr /C:"pm path" >nul && (if defined VRHM_FAKE_CODE (echo package:/data/app/base.apk& exit /b 0) else exit /b 1)',
            'echo %*| findstr /C:"dumpsys package" >nul && (echo     versionCode=%VRHM_FAKE_CODE% minSdk=29& echo     versionName=1.%VRHM_FAKE_CODE%& (echo %*| findstr /C:"USB1" >nul && if defined VRHM_FAKE_DROPDONE echo     lastUpdateTime=2026-01-01 10:00:00)& exit /b 0)',
            'echo %*| findstr /C:" install" >nul && (if defined VRHM_FAKE_FAIL (echo Failure [%VRHM_FAKE_FAIL%]& exit /b 1) else (echo Success& exit /b 0))',
            'echo %*| findstr /C:" push " >nul && (if defined VRHM_FAKE_PUSHFAIL (echo adb: error: no space& exit /b 1))',
            'exit /b 0') -join "`r`n"), [System.Text.Encoding]::ASCII)
    } else {
        $adb = Join-Path $sandbox 'adb'
        [System.IO.File]::WriteAllText($adb, (@(
            '#!/bin/sh', 'echo "$*" >> "$VRHM_FAKE_ADB_LOG"', 'case "$*" in',
            '*"getprop ro.serialno"*) echo SERIAL1; exit 0;;', '*" devices") echo "List of devices attached"; printf "USB1\tdevice\n"; exit 0;;',
            '*"CompanionService"*) echo "  * ServiceRecord{1 u0}"; exit 0;;', 'esac',
            'case "$*" in *"10.0.0.5:5555"*) [ -n "$VRHM_FAKE_DROP" ] && case "$*" in *" $VRHM_FAKE_DROP "*) echo "adb: failed to install x.apk:  device offline"; exit 1;; esac;; esac',
            'case "$*" in',
            '*"pm path"*) [ -n "$VRHM_FAKE_CODE" ] && { echo package:/data/app/base.apk; exit 0; }; exit 1;;',
            '*"dumpsys package"*) echo "    versionCode=$VRHM_FAKE_CODE minSdk=29"; echo "    versionName=1.$VRHM_FAKE_CODE"; case "$*" in *USB1*) [ -n "$VRHM_FAKE_DROPDONE" ] && echo "    lastUpdateTime=2026-01-01 10:00:00";; esac;;',
            '*" install"*) [ -n "$VRHM_FAKE_FAIL" ] && { echo "Failure [$VRHM_FAKE_FAIL]"; exit 1; }; echo Success;;',
            '*" push "*) [ -n "$VRHM_FAKE_PUSHFAIL" ] && { echo "adb: error: no space"; exit 1; };;',
            'esac', 'exit 0') -join "`n"))
        & chmod +x $adb
    }
    function Invoke-Fake {
        param([string]$Code = '', [string]$Fail = '', [string]$PushFail = '', [string]$Drop = '', [string]$DropDone = '', [string]$Companion = '', [switch]$Overwrite)
        $env:VRHM_FAKE_CODE = $Code; $env:VRHM_FAKE_FAIL = $Fail; $env:VRHM_FAKE_PUSHFAIL = $PushFail
        $env:VRHM_FAKE_DROP = $Drop; $env:VRHM_FAKE_DROPDONE = $DropDone
        [System.IO.File]::WriteAllText($log, '')
        $script:steps = @()
        $r = Invoke-AppInstall -Adb $adb -DeviceId '10.0.0.5:5555' -Files @(Get-LocalInstallFiles -Path $game) -Overwrite:$Overwrite -CompanionPackage $Companion -OnProgress { param($h) $script:steps += $h.step }
        $script:adbLog = [System.IO.File]::ReadAllText($log)
        return $r
    }
    $r = Invoke-Fake
    Assert-Case 'install: fresh install done' ($r.step -eq 'done' -and $r.package -eq 'com.a.b') ($r | ConvertTo-Json -Compress)
    Assert-Case 'install: steps in order' ((@($script:steps | Select-Object -Unique) -join ',') -eq 'preparing,apk_installing,obb_push,done') ($script:steps -join ',')
    Assert-Case 'install: right device' ($script:adbLog -notmatch '(?m)^(?!-s "?10\.0\.0\.5:5555)\S') $script:adbLog
    Assert-Case 'install: game data at its exact path' ($script:adbLog -match 'push .*main\.1\.com\.a\.b\.obb"? "?/sdcard/Android/obb/com\.a\.b/main\.1\.com\.a\.b\.obb' -and $script:adbLog -match '/sdcard/Android/obb/com\.a\.b/sub/d\.bin' -and $script:adbLog -notmatch 'obb/com\.a\.b/com\.a\.b') $script:adbLog
    $r = Invoke-Fake -Code '2'
    Assert-Case 'install: already installed asks first' ($r.step -eq 'confirm' -and $r.installedVersion -eq '1.2' -and $r.newVersion -eq '1.3' -and -not $r.older -and $script:adbLog -notmatch 'install -r') ($r | ConvertTo-Json -Compress)
    $r = Invoke-Fake -Code '9'
    Assert-Case 'install: newer on the headset is reported' ($r.step -eq 'confirm' -and $r.older)
    $r = Invoke-Fake -Code '2' -Overwrite
    Assert-Case 'install: overwrite installs' ($r.step -eq 'done' -and $script:adbLog -match 'install -r')
    $r = Invoke-Fake -Fail 'INSTALL_FAILED_VERSION_DOWNGRADE'
    Assert-Case 'install: Android refusal explained' ($r.step -eq 'error' -and $r.error -match 'newer version' -and $script:adbLog -notmatch ' push ') $r.error
    $r = Invoke-Fake -PushFail '1'
    Assert-Case 'install: failed game data copy reported' ($r.step -eq 'error' -and $r.error -match 'game data was not copied') $r.error
    # A USB cable plugged in during a WiFi install: the WiFi id goes away, the same headset answers as USB1.
    $r = Invoke-Fake -Code '2' -Drop 'install' -Overwrite
    Assert-Case 'link drop: install goes on over the other link' ($r.step -eq 'done' -and $script:adbLog -match '(?m)^-s "?USB1"? install -r' -and $script:adbLog -match '(?m)^-s "?USB1"? push ') ($r | ConvertTo-Json -Compress)
    $r = Invoke-Fake -Code '2' -Drop 'install' -DropDone '1' -Overwrite
    Assert-Case 'link drop: an app already installed is not an error' ($r.step -eq 'done' -and $script:adbLog -notmatch 'USB1"? install -r') ($r | ConvertTo-Json -Compress)
    $r = Invoke-Fake -Drop 'push'
    Assert-Case 'link drop: game data copied over the other link' ($r.step -eq 'done' -and ([regex]::Matches($script:adbLog, '(?m)^-s "?USB1"? push ')).Count -eq 2) ($r | ConvertTo-Json -Compress)
    Assert-Case 'link drop: another headset is never used' ((Find-InstallDevice -Adb $adb -DeviceId '10.0.0.5:5555' -Serial 'OTHER' -TimeoutSec 1) -eq '')
    Assert-Case 'companion: not started for another app' ($script:adbLog -notmatch 'am broadcast')
    $r = Invoke-Fake -Code '2' -Companion 'com.a.b' -Overwrite
    Assert-Case 'companion: service started again after its install' ($r.step -eq 'done' -and -not $r.warning -and $script:adbLog -match 'install -r[\s\S]*am broadcast -f 0x20 -a com\.a\.b\.CMD -n com\.a\.b/\.CmdReceiver --es cmd start') ($r | ConvertTo-Json -Compress)
} finally {
    foreach ($v in @('LOG', 'CODE', 'FAIL', 'PUSHFAIL', 'DROP', 'DROPDONE')) { Remove-Item -LiteralPath ("Env:VRHM_FAKE_" + $(if ($v -eq 'LOG') { 'ADB_LOG' } else { $v })) -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ static
$routes = Get-Text 'modules/Pode_WebServer/web_routes.ps1'
$apps   = Get-Text 'modules/Pode_WebServer/routes/routes_apps.ps1'
$page   = Get-Text 'website/headsets_apps_manager.html'
foreach ($pair in @(@('/api/installapk', 'Invoke-RouteInstallapk'), @('/api/install-upload', 'Invoke-RouteInstallUpload'), @('/api/install-upload/chunk', 'Invoke-RouteInstallUploadChunk'))) {
    Assert-Case ("route {0} wired" -f $pair[0]) ($routes -match ("'POST',\s+'" + [regex]::Escape($pair[0]) + "',\s+'" + $pair[1] + "'") -and $apps -match ('(?m)^function ' + $pair[1] + ' \{'))
}
Assert-Case 'page: no absolute server address (works over HTTPS too)' ($page -notmatch 'http://[^w]')
Assert-Case 'page: folder picker present' ($page -match 'webkitdirectory')

# ------------------------------------------------------------------ live
if ($BaseUrl) {
    $post = { param($path, $obj) Invoke-RestMethod -Uri ($BaseUrl + $path) -Method Post -ContentType 'application/json' -Body (ConvertTo-Json -InputObject $obj -Depth 4 -Compress) -TimeoutSec 60 }
    # Through a variable: PowerShell 5.1 hands a JSON array over as ONE object, which @() alone does not open.
    $json = Invoke-RestMethod -Uri ($BaseUrl + '/api/headsets') -TimeoutSec 20
    $list = @($json | ForEach-Object { $_ })
    $checked = 0
    Assert-Case 'live: headset list read' ($list.Count -gt 0)
    foreach ($h in $list) {
        # A headset that is off and has no stored app list answers 500: nothing to check for it.
        try { $json = Invoke-RestMethod -Uri ($BaseUrl + '/api/installedapps?name=' + ($h.Name -replace ' ', '_')) -TimeoutSec 60 }
        catch { Write-Host ("[SKIP] live: {0}: no app list ({1})" -f $h.Name, $_.Exception.Message); continue }
        $rows = @($json | ForEach-Object { $_ })
        $checked++
        $wrong = @($rows | Where-Object { $_.storeVersion -and -not (Test-AppVersionNewer -Candidate $_.storeVersion -Installed $_.version) })
        Assert-Case ("live: {0}: no older update shown ({1} apps)" -f $h.Name, $rows.Count) ($wrong.Count -eq 0) (@($wrong | ForEach-Object { $_.package }) -join ',')
    }
    Assert-Case 'live: app list of at least one headset read' ($checked -gt 0)
    $bytes = [System.IO.File]::ReadAllBytes($ApkPath)
    $up = & $post '/api/install-upload' @{ files = @(@{ path = 'My app (1).apk'; size = $bytes.Length }) }
    Assert-Case 'live: upload opened' ($up.ok -and $up.uploadId)
    # Two pieces, whatever the size, to exercise the joining.
    $half = [int]($bytes.Length / 2)
    foreach ($i in 0, 1) {
        $piece = if ($i -eq 0) { $bytes[0..($half - 1)] } else { $bytes[$half..($bytes.Length - 1)] }
        $c = Invoke-RestMethod -Uri ("{0}/api/install-upload/chunk?uploadId={1}&file=0&chunk={2}" -f $BaseUrl, $up.uploadId, $i) -Method Post -ContentType 'application/octet-stream' -Body ([byte[]]$piece) -TimeoutSec 120
        Assert-Case "live: piece $i stored" ($c.ok -and $c.length -eq $piece.Length)
    }
    if ($HeadsetName) {
        $job = & $post '/api/installapk' @{ name = $HeadsetName; uploadId = $up.uploadId }
        $p = $null
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Seconds 1
            $p = Invoke-RestMethod -Uri ($BaseUrl + '/api/install-progress?jobId=' + $job.jobId) -TimeoutSec 20
            if ($p.step -in @('confirm', 'done', 'error')) { break }
        }
        Assert-Case 'live: install job reads the APK and the headset' ($p.step -eq 'confirm' -and $p.package -and $p.installedVersion) ($p | ConvertTo-Json -Compress)
    }
    Assert-Case 'live: upload deleted' ((& $post '/api/install-cancel' @{ uploadId = $up.uploadId }).ok)
}

Write-Host ("{0} checks, {1} failed" -f $script:count, $script:fails)
if ($script:fails -gt 0) { exit 1 }
