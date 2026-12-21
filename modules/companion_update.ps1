###############################################################
# companion_update.ps1
# Automatic install / update of the VRHM Companion app on the registered headsets (ADR-0054).
#
# VRMonitor runs ONE worker runspace ($companionUpdatePollBlock, Sync-CompanionUpdateRunspace) that calls
# Update-HeadsetCompanion for each reachable headset, one headset at a time:
#   Companion missing                 -> Install-VrhmCompanion -Silent (full provisioning)
#   older than the APK of this server -> Update-VrhmCompanion (install -r, background restart)
#   ADB Auto Enable still there       -> removed, once the Companion of that headset answers
#   attached to another VRHM server   -> never touched (the pages show an "Adopt" button)
# Versions are compared on versionCode. A newer app is never downgraded. No step opens an activity, runs
# tcpip or changes the boot ADB mode, so the running game and the capture go on.
#
#   app_kv companion_auto_update_<id>      operator switch {enabled;at}, ON when absent
#   app_kv companion_update_<id>           last state {state;action;from;to;fromCode;toCode;reason;failures;
#                                          failCode;nextAt;owner;at}. state: ok, updating, waiting, retry,
#                                          failed, blocked
#   app_kv companion_update_request_<id>   check now (headset registered, or Companion adopted)
#   app_kv companion_install_lock          one install at a time (Enter-CompanionInstallLock)
#
# Requires: database.ps1, adb_transport.ps1, companion_api.ps1. No code runs at dot-source time. ASCII only.
###############################################################

$script:CompanionUpdateMaxFailures = 3
$script:CompanionUpdateBackoffMin  = @(2, 10)     # wait after the 1st and the 2nd failure
$script:CompanionUpdateRecheckSec  = 600          # full adb check of a headset with nothing to do
$script:CompanionUpdateStaleMin    = 10           # an 'updating' row older than this: its process is gone


# The fleet mode: 'off', 'update' (update only) or 'install_update' (default, also for an unknown value).
# Example: Get-CompanionAutoUpdateMode
function Get-CompanionAutoUpdateMode {
    $m = ([string]$global:Companion_auto_update_mode).Trim().ToLowerInvariant()
    if ($m -in @('off', 'update', 'install_update')) { return $m }
    return 'install_update'
}

# Is the automatic install / update on for this headset? ON when the operator never switched it.
# Example: Get-HeadsetCompanionAutoUpdate -HeadsetId 3
function Get-HeadsetCompanionAutoUpdate {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try {
        $raw = Get-DbKeyValue -Key ("companion_auto_update_{0}" -f $HeadsetId)
        if ($raw -and $null -ne $raw.enabled) { return [bool]$raw.enabled }
    } catch { }
    return $true
}

# Switches the automatic install / update of one headset. Switching it on also forgets earlier failures
# and checks the headset now. Returns $true when stored. Never throws.
# Example: Set-HeadsetCompanionAutoUpdate -HeadsetId 3 -Enabled $false
function Set-HeadsetCompanionAutoUpdate {
    param([Parameter(Mandatory)][int]$HeadsetId, [Parameter(Mandatory)][bool]$Enabled)
    if ($HeadsetId -le 0) { return $false }
    try {
        Set-DbKeyValue -Key ("companion_auto_update_{0}" -f $HeadsetId) -Value ([PSCustomObject]@{ enabled = $Enabled; at = [datetime]::UtcNow.ToString('o') })
        # The state row holds the failures; without it the worker starts again from zero.
        Remove-DbKeyValue -Key ("companion_update_{0}" -f $HeadsetId)
        if ($Enabled) { Request-HeadsetCompanionUpdate -HeadsetId $HeadsetId -Reason 'switched on' }
        return $true
    } catch { return $false }
}

# Forgets everything stored for a removed headset. Called by Remove-Headset. Never throws.
# Example: Remove-HeadsetCompanionUpdateData -HeadsetId 3
function Remove-HeadsetCompanionUpdateData {
    param([Parameter(Mandatory)][int]$HeadsetId)
    foreach ($k in 'companion_auto_update_{0}', 'companion_update_{0}', 'companion_update_request_{0}') {
        try { Remove-DbKeyValue -Key ($k -f $HeadsetId) } catch { }
    }
}

# Asks the worker to check this headset within seconds: a headset was registered, or its Companion adopted.
# The update then runs even with the automatic mode off. Never throws.
# Example: Request-HeadsetCompanionUpdate -HeadsetId 3 -Reason 'adopted'
function Request-HeadsetCompanionUpdate {
    param([Parameter(Mandatory)][int]$HeadsetId, [string]$Reason = '')
    if ($HeadsetId -le 0) { return }
    try { Set-DbKeyValue -Key ("companion_update_request_{0}" -f $HeadsetId) -Value ([PSCustomObject]@{ reason = $Reason; at = [datetime]::UtcNow.ToString('o') }) } catch { }
}

# The stored state row of one headset, or $null. Example: (Get-CompanionUpdateState -HeadsetId 3).state
function Get-CompanionUpdateState {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try { return (Get-DbKeyValue -Key ("companion_update_{0}" -f $HeadsetId)) } catch { return $null }
}

# Writes the state row, only when something else than its time changed. Never throws.
# Example: Set-CompanionUpdateState -HeadsetId 3 -Row @{ state = 'ok' }
function Set-CompanionUpdateState {
    param([Parameter(Mandatory)][int]$HeadsetId, [Parameter(Mandatory)][hashtable]$Row)
    try {
        $new = [ordered]@{}
        foreach ($k in 'state', 'action', 'from', 'to', 'reason', 'nextAt', 'owner') { $new[$k] = [string]$Row[$k] }
        foreach ($k in 'fromCode', 'toCode', 'failures', 'failCode') { $new[$k] = [int64]$Row[$k] }
        $cur = Get-CompanionUpdateState -HeadsetId $HeadsetId
        if ($cur) {
            $same = $true
            foreach ($k in @($new.Keys)) { if ([string]$cur.$k -ne [string]$new[$k]) { $same = $false; break } }
            if ($same) { return }
        }
        $new['at'] = [datetime]::UtcNow.ToString('o')
        Set-DbKeyValue -Key ("companion_update_{0}" -f $HeadsetId) -Value ([PSCustomObject]$new)
    } catch { }
}

# What the pages and the console show for one headset: @{state;action;from;to;reason;failures;at;enabled;mode;text}.
# state is '' when nothing is known. An 'updating' row left by a dead process reads as 'waiting'. Never throws.
# Example: (Get-CompanionUpdateSummary -HeadsetId 3).state
function Get-CompanionUpdateSummary {
    param([Parameter(Mandatory)][int]$HeadsetId)
    $s = @{ state = ''; action = ''; from = ''; to = ''; reason = ''; failures = 0; at = ''; text = ''
        enabled = (Get-HeadsetCompanionAutoUpdate -HeadsetId $HeadsetId); mode = (Get-CompanionAutoUpdateMode) }
    $row = Get-CompanionUpdateState -HeadsetId $HeadsetId
    if (-not $row) { return $s }
    foreach ($k in 'state', 'action', 'from', 'to', 'reason', 'at') { $s[$k] = [string]$row.$k }
    $s.failures = [int]$row.failures
    if ($s.state -eq 'updating') {
        $at = ConvertTo-CompanionUtc -Text $row.at
        if (-not $at -or ([datetime]::UtcNow - $at).TotalMinutes -gt $script:CompanionUpdateStaleMin) { $s.state = 'waiting' }
    }
    $s.text = Get-CompanionUpdateText -Summary $s
    return $s
}

# One line for the console: 'updating 1.7.0 -> 1.8.0', 'update failed ...'. '' when there is nothing to say.
# Example: Get-CompanionUpdateText -Summary (Get-CompanionUpdateSummary -HeadsetId 3)
function Get-CompanionUpdateText {
    param([Parameter(Mandatory)][hashtable]$Summary)
    $v = if ($Summary.from) { '{0} -> {1}' -f $Summary.from, $Summary.to } else { [string]$Summary.to }
    if ($Summary.action -eq 'remove_autoenable') { $v = (Get-CompanionText -Key 'AutoRemoveAe' -Fallback 'Removal of ADB Auto Enable') }
    # The reasons are stored in English; the known ones have a translation.
    $why = [string]$Summary.reason
    $key = switch ($why) {
        'the Companion does not say which server it belongs to' { 'AutoWhyOwner' }
        'the Companion does not answer yet' { 'AutoWhyNoAnswer' }
        'a voice session is live'           { 'AutoWhyVoice' }
        'a benchmark is running'            { 'AutoWhyBenchmark' }
        'USB is busy'                       { 'AutoWhyUsb' }
        'the headset went offline'          { 'AutoWhyOffline' }
        default { '' }
    }
    if ($key) { $why = (Get-CompanionText -Key $key -Fallback $why) }
    switch ([string]$Summary.state) {
        'updating' {
            if ($Summary.action -eq 'install') { return ((Get-CompanionText -Key 'AutoInstalling' -Fallback 'Installing {0}...') -f $v) }
            return ((Get-CompanionText -Key 'AutoUpdating' -Fallback 'Updating {0}...') -f $v)
        }
        'waiting'  { return ((Get-CompanionText -Key 'AutoWaiting' -Fallback '{0} waiting: {1}') -f $v, $why) }
        'retry'    { return ((Get-CompanionText -Key 'AutoRetry' -Fallback '{0} will be tried again: {1}') -f $v, $why) }
        'failed'   { return ((Get-CompanionText -Key 'AutoFailed' -Fallback '{0} failed: {1}') -f $v, $why) }
        'blocked'  { return (Get-CompanionText -Key 'AutoForeign' -Fallback 'Attached to another VRHM server') }
    }
    return ''
}

# Pure. Parses the answer of Get-CompanionDeviceState. Ok = the headset is booted and its package manager
# answers. Returns @{Ok;Serial;Installed;VersionCode;VersionName;AutoEnable}.
# Example: ConvertFrom-CompanionDeviceState -Lines $out -Pkg 'com.vrheadsetmanager.companion' -AutoEnablePkg 'eu.x'
function ConvertFrom-CompanionDeviceState {
    param([AllowNull()]$Lines, [Parameter(Mandatory)][string]$Pkg, [string]$AutoEnablePkg = '')
    $r = @{ Ok = $false; Serial = ''; Installed = $false; VersionCode = [int64]0; VersionName = ''; AutoEnable = $false }
    $boot = $false; $pmOk = $false; $end = $false
    foreach ($l in @($Lines)) {
        $t = ([string]$l).Trim()
        if ($t -match '^VRHM_SERIAL=(.*)$') { $r.Serial = $Matches[1].Trim() }
        elseif ($t -eq 'VRHM_BOOT=1') { $boot = $true }
        elseif ($t -eq 'VRHM_END') { $end = $true }
        elseif ($t -eq 'package:android') { $pmOk = $true }
        elseif ($t -eq "package:$Pkg") { $r.Installed = $true }
        elseif ($AutoEnablePkg -and $t -eq "package:$AutoEnablePkg") { $r.AutoEnable = $true }
        # The first hit is the installed package, a later one can be a disabled system copy.
        elseif ($r.VersionCode -eq 0 -and $t -match '^versionCode=(\d+)') { $r.VersionCode = [int64]$Matches[1] }
        elseif (-not $r.VersionName -and $t -match '^versionName=(\S+)') { $r.VersionName = $Matches[1] }
    }
    $r.Ok = ($boot -and $pmOk -and $end)
    if (-not $r.Installed) { $r.VersionCode = [int64]0; $r.VersionName = '' }
    return $r
}

# Reads the Companion and ADB Auto Enable packages of a headset in ONE adb call. Same result as
# ConvertFrom-CompanionDeviceState, Ok = $false when the headset does not answer. Never throws.
# Example: (Get-CompanionDeviceState -Device $d).VersionCode
function Get-CompanionDeviceState {
    param([Parameter(Mandatory)]$Device, [string]$adb = $global:adbPath)
    $pkg = [string]$global:CompanionPackageName
    $ae = [string]$global:ADBAutoEnablePackageName
    $script = @(
        'echo VRHM_SERIAL=$(getprop ro.serialno)',
        'echo VRHM_BOOT=$(getprop sys.boot_completed)',
        'pm list packages android | grep -x package:android',
        "pm list packages $pkg",
        "pm list packages $ae",
        "dumpsys package $pkg | grep -E 'versionCode=|versionName='",
        'echo VRHM_END'
    ) -join "`n"
    $out = $null
    try {
        $out = Invoke-AdbCmd -Device $Device -Command $script -ShellScript -adb $adb -TimeoutSeconds 20 -SilentOnFail
        if ($out -eq $false) { $out = $null }
    } catch { $out = $null }
    return (ConvertFrom-CompanionDeviceState -Lines $out -Pkg $pkg -AutoEnablePkg $ae)
}

# $true while an operator talks to this headset, listens to it, or it is in a conference. Never throws.
# Example: Test-HeadsetVoiceLive -HeadsetId 3
function Test-HeadsetVoiceLive {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try {
        if (Get-Command Get-VoiceState -ErrorAction SilentlyContinue) {
            $v = Get-VoiceState
            foreach ($o in @($v.Operators)) { if ($o -and @($o.HeadsetIds) -contains $HeadsetId) { return $true } }
            foreach ($l in @($v.Listens)) { if ($l -and [int]$l.HeadsetId -eq $HeadsetId) { return $true } }
        }
        if (Get-Command Test-VoiceConferenceMember -ErrorAction SilentlyContinue) { return [bool](Test-VoiceConferenceMember -HeadsetId $HeadsetId) }
    } catch { }
    return $false
}

# Pure. What to do with one headset now. Returns @{Action;Reason;Want}; Action is none, install, update,
# remove_autoenable, wait, blocked (attached to another server) or failed (gave up for this version).
#   -Owner   ours, foreign or unknown            -Healthy  the Companion answers this server now
#   -Forced  registered or adopted just now: the update runs even when the automatic mode is off
#   -Hold    why nothing may start now ('' = free)
# Want = the step that waits or failed ('' otherwise).
# Example: Get-CompanionAutoUpdateDecision -Installed $true -InstalledCode 22 -BundledCode 23 -Owner ours
function Get-CompanionAutoUpdateDecision {
    param(
        [string]$Mode = 'install_update', [bool]$Enabled = $true, [bool]$Forced = $false,
        [bool]$Installed = $false, [int64]$InstalledCode = 0, [int64]$BundledCode = 0,
        [string]$Owner = 'unknown', [bool]$Healthy = $false,
        [bool]$AutoEnable = $false, [bool]$AutoEnableOffered = $false,
        [bool]$VoiceLive = $false, [string]$Hold = '',
        [int]$Failures = 0, [int64]$FailCode = 0,
        [datetime]$NextAt = [datetime]::MinValue, [datetime]$Now = [datetime]::UtcNow
    )
    $auto = ($Enabled -and $Mode -ne 'off')
    if ($Installed -and $Owner -eq 'foreign') { return @{ Action = 'blocked'; Reason = 'attached to another VRHM server' } }
    if ($BundledCode -le 0) { return @{ Action = 'none'; Reason = 'the Companion APK of this server cannot be read' } }

    $want = 'none'; $why = 'up to date'
    if (-not $Installed) {
        if ($auto -and $Mode -eq 'install_update') { $want = 'install' } else { $why = 'not installed, automatic install is off' }
    }
    elseif ($InstalledCode -le 0) { $why = 'installed version unknown' }
    elseif ($InstalledCode -lt $BundledCode) {
        if ($auto -or $Forced) { $want = 'update' } else { $why = 'older, automatic update is off' }
    }
    else {
        if ($InstalledCode -gt $BundledCode) { $why = 'newer than the version of this server' }
        if ($AutoEnable -and -not $AutoEnableOffered -and $auto) { $want = 'remove_autoenable' }
    }
    if ($want -eq 'none') { return @{ Action = 'none'; Reason = $why } }

    if ($want -eq 'update' -and $Owner -ne 'ours') { return @{ Action = 'wait'; Reason = 'the Companion does not say which server it belongs to'; Want = $want } }
    if ($want -eq 'remove_autoenable' -and -not $Healthy) { return @{ Action = 'wait'; Reason = 'the Companion does not answer yet'; Want = $want } }
    if (-not $Forced -and $FailCode -eq $BundledCode) {
        if ($Failures -ge $script:CompanionUpdateMaxFailures) { return @{ Action = 'failed'; Reason = 'gave up for this version'; Want = $want } }
        if ($Failures -gt 0 -and $NextAt -gt $Now) { return @{ Action = 'wait'; Reason = 'next try later'; Want = $want } }
    }
    if ($VoiceLive) { return @{ Action = 'wait'; Reason = 'a voice session is live'; Want = $want } }
    if ($Hold) { return @{ Action = 'wait'; Reason = $Hold; Want = $want } }
    return @{ Action = $want; Reason = '' }
}

# Updates the Companion already installed on a headset to the APK of this server, silently: install -r
# (data, token and settings are kept, a downgrade is refused by Android), the grants a newer version may
# need, and a restart of its background service. No activity, no tcpip. Returns @{Ok;Busy;Error}. Never throws.
# Example: $r = Update-VrhmCompanion -Device $d
function Update-VrhmCompanion {
    param([Parameter(Mandatory)]$Device, [string]$adb = $global:adbPath)
    $res = @{ Ok = $false; Busy = $false; Error = '' }
    $pkg = [string]$global:CompanionPackageName
    $apk = [string]$global:CompanionAPK
    if ($pkg -notmatch '^[A-Za-z0-9._]+$') { $res.Error = ((Get-CompanionText -Key 'InvalidPackage' -Fallback 'Invalid package name: {0}') -f $pkg); return $res }
    if (-not $apk -or -not (Test-Path -LiteralPath $apk)) { $res.Error = ((Get-CompanionText -Key 'ApkNotFound' -Fallback 'VRHM Companion APK not found at {0}') -f $apk); return $res }
    $lock = Enter-CompanionInstallLock -By "update $($Device.DeviceId)"
    if (-not $lock) { $res.Busy = $true; $res.Error = (Get-CompanionText -Key 'InstallBusy' -Fallback 'Another Companion install is running, try again in a minute'); return $res }
    try {
        $out = Invoke-AdbCmd -Device $Device -Command "install -r `"$apk`"" -TimeoutSeconds 180 -adb $adb
        if ($out -eq $false -or -not [bool](@($out) -match 'Success')) {
            $res.Error = ((Get-CompanionText -Key 'InstallStepFailed' -Fallback 'install failed: {0}') -f $(if ($out -eq $false) { 'adb install' } else { @($out) -join ' ' }))
            return $res
        }
        $script = @(
            "pkg=$pkg",
            'svc=$pkg/$pkg.ApproveService',
            'for p in WRITE_SECURE_SETTINGS POST_NOTIFICATIONS RECORD_AUDIO; do pm grant $pkg android.permission.$p >/dev/null 2>&1; done',
            'appops set $pkg GET_USAGE_STATS allow >/dev/null 2>&1',
            'dumpsys deviceidle whitelist +$pkg >/dev/null 2>&1',
            'cur=$(settings get secure enabled_accessibility_services)',
            'case ":$cur:" in *":$svc:"*) ;; *) if [ -z "$cur" ] || [ "$cur" = null ]; then new=$svc; else new="$cur:$svc"; fi; settings put secure enabled_accessibility_services "$new"; settings put secure accessibility_enabled 1;; esac',
            'am broadcast -f 0x20 -n $pkg/.CmdReceiver -a $pkg.CMD --es cmd start >/dev/null 2>&1',
            'echo UPDATE_DONE'
        ) -join "`n"
        $out = Invoke-AdbCmd -Device $Device -Command $script -ShellScript -adb $adb -TimeoutSeconds 30 -SilentOnFail
        $res.Ok = ($out -ne $false) -and [bool](@($out) -match 'UPDATE_DONE')
        if ($res.Ok) {
            # The start broadcast of the script can be lost while Android replaces the old process: retry it.
            $svc = Wait-CompanionServiceStarted -Device $Device -adb $adb
            if ($svc.Retries -gt 0) { Write-Log ("Companion on {0}: background service started after {1} more start(s), running: {2}" -f $Device.DeviceId, $svc.Retries, $svc.Ok) -Level INFO }
            if (-not $svc.Ok) { $res.Ok = $false; $res.Error = 'installed, but its background service did not start' }
        }
        if (-not $res.Ok -and -not $res.Error) { $res.Error = 'installed, but the app was not restarted' }
    } catch { $res.Error = $_.Exception.Message }
    finally { Exit-CompanionInstallLock -Token $lock }
    return $res
}

# Which server the Companion of a headset belongs to, for the decision: @{Owner=ours|foreign|unknown;Healthy}.
# A fresh push means ours. Else the app is asked over HTTP; when it does not answer, the last clear answer
# counts (-LastOwner, then the stored owner, then "it pushed to this server before"). Never throws.
# Example: Resolve-CompanionUpdateOwner -Headset $row -LastOwner 'ours'
function Resolve-CompanionUpdateOwner {
    param([Parameter(Mandatory)]$Headset, [string]$LastOwner = '')
    $id = [int]$Headset.ID
    try { if (Get-CompanionTelemetry -HeadsetId $id) { return @{ Owner = 'ours'; Healthy = $true } } } catch { }
    $stored = ''
    try { $os = Get-CompanionOwnerState -HeadsetId $id; if ($os) { $stored = [string]$os.state } } catch { }
    $ip = [string]$Headset.IPAddress
    if ($ip -and -not (Test-UnknownIp $ip)) {
        $o = Get-CompanionOwnership -IP $ip
        if ($o.State -in @('ours', 'foreign')) {
            [void](Set-CompanionOwnerState -HeadsetId $id -Ownership $o)
            return @{ Owner = [string]$o.State; Healthy = ($o.State -eq 'ours') }
        }
    }
    foreach ($s in $LastOwner, $stored) { if ($s -in @('ours', 'foreign')) { return @{ Owner = $s; Healthy = $false } } }
    if (Get-CompanionTelemetryDoc -HeadsetId $id) { return @{ Owner = 'ours'; Healthy = $false } }
    return @{ Owner = 'unknown'; Healthy = $false }
}

# One step of the worker for ONE headset: checks it when it is due and installs, updates or cleans up.
# -Memo is a hashtable the worker keeps for its whole life. A headset with nothing to do costs one small
# database read per call, and one adb call every 10 minutes. Returns what was done ('' = not due). Never throws.
# Example: Update-HeadsetCompanion -Headset $row -Online $true -Memo $memo
function Update-HeadsetCompanion {
    param(
        [Parameter(Mandatory)]$Headset,
        [bool]$Online = $false,
        [string]$Hold = '',
        [Parameter(Mandatory)][hashtable]$Memo,
        [string]$adb = $global:adbPath
    )
    try {
        $id = [int]$Headset.ID
        if ($id -le 0) { return '' }
        $name = [string]$Headset.Name
        $key = [string]$id
        if (-not $Online) { $Memo.Remove($key); return '' }

        $now = [datetime]::UtcNow
        $forced = [bool](Get-DbKeyValue -Key ("companion_update_request_{0}" -f $id))
        $mode = Get-CompanionAutoUpdateMode
        $enabled = Get-HeadsetCompanionAutoUpdate -HeadsetId $id
        $offered = [bool]$global:ADBAutoEnableOffered
        $apk = Get-ApkManifestInfo -Path ([string]$global:CompanionAPK)
        $bundled = [int64]0; $bundledName = ''
        if ($apk) { $bundled = [int64]$apk.VersionCode; $bundledName = [string]$apk.VersionName }

        # Due: first look (or back online), settings or APK changed, request, or time.
        $sig = '{0}|{1}|{2}|{3}' -f $mode, $enabled, $offered, $bundled
        $m = $Memo[$key]
        if (-not $m -or $m.Sig -ne $sig) { $m = @{ Sig = $sig; NextAt = [datetime]::MinValue; NoAutoEnable = $false; ReqAt = [datetime]::MinValue }; $Memo[$key] = $m }
        if ($forced) { if ($now -lt $m.ReqAt) { return '' } } elseif ($now -lt $m.NextAt) { return '' }
        $later = { param([int]$Sec) $m.NextAt = [datetime]::UtcNow.AddSeconds($Sec); $m.ReqAt = [datetime]::UtcNow.AddSeconds([Math]::Min($Sec, 20)) }
        $dropRequest = { if ($forced) { Remove-DbKeyValue -Key ("companion_update_request_{0}" -f $id) } }

        $row = Get-CompanionUpdateState -HeadsetId $id
        $st = @{ state = 'ok'; action = ''; from = ''; to = $bundledName; fromCode = 0; toCode = $bundled; reason = ''; failures = 0; failCode = 0; nextAt = ''; owner = '' }
        if ($row) {
            $st.owner = [string]$row.owner
            # Failures count for one version of the APK only.
            if ([int64]$row.failCode -eq $bundled) { $st.failures = [int]$row.failures; $st.failCode = [int64]$row.failCode; $st.nextAt = [string]$row.nextAt }
        }

        # Everything switched off for this headset: leave it alone.
        if (-not $forced -and ($mode -eq 'off' -or -not $enabled)) {
            if ($row) { Remove-DbKeyValue -Key ("companion_update_{0}" -f $id) }
            & $later $script:CompanionUpdateRecheckSec
            return 'off'
        }

        # The app itself says it is up to date: no adb call.
        if ($m.NoAutoEnable -and -not $forced -and (Get-CompanionTelemetry -HeadsetId $id)) {
            $cap = Get-CompanionCapability -HeadsetId $id
            if ($cap.Known -and [int64]$cap.VersionCode -ge $bundled -and $bundled -gt 0) {
                $st.owner = 'ours'; $st.failures = 0; $st.failCode = 0; $st.nextAt = ''; $st.from = [string]$cap.AppVersion; $st.fromCode = [int64]$cap.VersionCode
                Set-CompanionUpdateState -HeadsetId $id -Row $st
                & $later $script:CompanionUpdateRecheckSec
                return 'ok'
            }
        }

        $dev = Resolve-HeadsetAdbDevice -Headset $Headset -adb $adb
        if (-not $dev) { & $later 60; return 'unreachable' }
        $info = Get-CompanionDeviceState -Device $dev -adb $adb
        if (-not $info.Ok) { & $later 30; return 'unreachable' }
        # Another headset can answer at an address the registry has not corrected yet.
        $serial = ([string]$Headset.SerialNumber).Trim()
        if ($serial -and $serial -ne '-' -and $info.Serial -and $info.Serial -ne $serial) { & $later 60; return 'other headset' }
        $m.NoAutoEnable = -not $info.AutoEnable

        $own = @{ Owner = 'unknown'; Healthy = $false }
        if ($info.Installed) { $own = Resolve-CompanionUpdateOwner -Headset $Headset -LastOwner $st.owner }
        else { Remove-CompanionOwnerState -HeadsetId $id }
        $st.owner = $(if ($own.Owner -eq 'unknown') { '' } else { $own.Owner })
        $st.from = $info.VersionName; $st.fromCode = $info.VersionCode

        $nextAt = ConvertTo-CompanionUtc -Text $st.nextAt
        if (-not $nextAt) { $nextAt = [datetime]::MinValue }
        $d = Get-CompanionAutoUpdateDecision -Mode $mode -Enabled $enabled -Forced $forced -Installed $info.Installed `
            -InstalledCode $info.VersionCode -BundledCode $bundled -Owner $own.Owner -Healthy $own.Healthy `
            -AutoEnable $info.AutoEnable -AutoEnableOffered $offered -VoiceLive (Test-HeadsetVoiceLive -HeadsetId $id) -Hold $Hold `
            -Failures $st.failures -FailCode $st.failCode -NextAt $nextAt -Now $now
        $st.reason = [string]$d.Reason
        $st.action = [string]$d.Want

        switch ($d.Action) {
            'none' {
                $st.state = 'ok'; $st.failures = 0; $st.failCode = 0; $st.nextAt = ''
                Set-CompanionUpdateState -HeadsetId $id -Row $st
                & $dropRequest; & $later $script:CompanionUpdateRecheckSec
                return 'none'
            }
            'blocked' {
                $st.state = 'blocked'
                if (-not $row -or [string]$row.state -ne 'blocked') { Write-Log ((Get-CompanionText -Key 'AutoBlocked' -Fallback 'Companion on {0} is attached to another VRHM server: left alone') -f $name) -Level WARNING }
                Set-CompanionUpdateState -HeadsetId $id -Row $st
                & $dropRequest; & $later 300
                return 'blocked'
            }
            'failed' {
                $st.state = 'failed'
                if ($row -and $row.reason) { $st.reason = [string]$row.reason; $st.action = [string]$row.action }
                Set-CompanionUpdateState -HeadsetId $id -Row $st
                & $later $script:CompanionUpdateRecheckSec
                return 'failed'
            }
            'wait' {
                if ($st.failures -gt 0 -and $nextAt -gt $now) {
                    $st.state = 'retry'; if ($row -and $row.reason) { $st.reason = [string]$row.reason; $st.action = [string]$row.action }
                } else { $st.state = 'waiting' }
                # A Companion nobody started cannot say who owns it: start its service, in the background.
                if ($info.Installed -and -not $own.Healthy) { [void](Invoke-CompanionCmd -Device $dev -Cmd 'start' -adb $adb) }
                Set-CompanionUpdateState -HeadsetId $id -Row $st
                & $later 20
                return 'wait'
            }
        }

        # --- install / update / remove_autoenable
        $action = [string]$d.Action
        if ($forced) { $st.failures = 0; $st.failCode = 0 }
        $st.state = 'updating'; $st.action = $action; $st.reason = ''; $st.nextAt = ''
        Set-CompanionUpdateState -HeadsetId $id -Row $st
        $what = switch ($action) { 'install' { "install $bundledName" } 'update' { "$($info.VersionName) -> $bundledName" } default { 'remove ADB Auto Enable' } }
        Write-Log ((Get-CompanionText -Key 'AutoStart' -Fallback 'Companion on {0}: {1} started') -f $name, $what) -Level INFO
        $r = switch ($action) {
            'install' { Install-VrhmCompanion -Device $dev -Silent -adb $adb }
            'update'  { Update-VrhmCompanion -Device $dev -adb $adb }
            default   { Uninstall-AdbAutoEnableApk -Device $dev -adb $adb }
        }
        if ($r.ContainsKey('Busy') -and $r.Busy) {
            $st.state = 'waiting'; $st.reason = [string]$r.Error
            Set-CompanionUpdateState -HeadsetId $id -Row $st
            & $later 20
            return 'wait'
        }

        # The package list of the headset decides, not the output of the command.
        $after = @{ Ok = $false }
        for ($k = 0; $k -lt 3 -and -not $after.Ok; $k++) {
            if ($k -gt 0) { Start-Sleep -Seconds 3 }
            $dev2 = Resolve-HeadsetAdbDevice -Headset $Headset -adb $adb
            if ($dev2) { $after = Get-CompanionDeviceState -Device $dev2 -adb $adb }
        }
        if (-not $after.Ok) {
            # The link dropped: says nothing about the APK, so it is not counted as a failure.
            $st.state = 'waiting'; $st.reason = 'the headset went offline'
            Set-CompanionUpdateState -HeadsetId $id -Row $st
            & $later 120
            return 'offline'
        }
        $done = if ($action -eq 'remove_autoenable') { -not $after.AutoEnable } else { $after.Installed -and $after.VersionCode -ge $bundled }
        if ($done) {
            $st.state = 'ok'; $st.failures = 0; $st.failCode = 0; $st.owner = 'ours'
            if ($action -eq 'install') { Remove-CompanionBootModeStamp -HeadsetId $id }
            $m.NoAutoEnable = -not $after.AutoEnable
            Set-CompanionUpdateState -HeadsetId $id -Row $st
            Write-Log ((Get-CompanionText -Key 'AutoDone' -Fallback 'Companion on {0}: {1} done') -f $name, $what) -Level SUCCESS
            if (-not $r.Ok) { Write-Log ((Get-CompanionText -Key 'AutoPartial' -Fallback 'Companion on {0}: some steps failed: {1}') -f $name, $r.Error) -Level WARNING }
            & $dropRequest; & $later 30
            return $action
        }
        $st.failures = [int]$st.failures + 1; $st.failCode = $bundled
        $st.reason = $(if ($r.Error) { [string]$r.Error } else { 'the version did not change' })
        if ($st.reason.Length -gt 300) { $st.reason = $st.reason.Substring(0, 300) }
        if ($st.failures -ge $script:CompanionUpdateMaxFailures) {
            $st.state = 'failed'
            & $later $script:CompanionUpdateRecheckSec
        } else {
            $wait = [int]$script:CompanionUpdateBackoffMin[[Math]::Min($st.failures, $script:CompanionUpdateBackoffMin.Count) - 1]
            $st.state = 'retry'; $st.nextAt = [datetime]::UtcNow.AddMinutes($wait).ToString('o')
            & $later ($wait * 60 + 5)
        }
        Set-CompanionUpdateState -HeadsetId $id -Row $st
        & $dropRequest
        Write-Log ((Get-CompanionText -Key 'AutoAttemptFailed' -Fallback 'Companion on {0}: {1} failed (try {2} of {3}): {4}') -f $name, $what, $st.failures, $script:CompanionUpdateMaxFailures, $st.reason) -Level $(if ($st.state -eq 'failed') { 'ERROR' } else { 'WARNING' })
        return 'error'
    } catch {
        Write-Log ("Update-HeadsetCompanion failed for {0}: {1}" -f [string]$Headset.Name, $_.Exception.Message) -Level WARNING
        if ($m) { $m.NextAt = [datetime]::UtcNow.AddSeconds(60); $m.ReqAt = $m.NextAt }
        return 'error'
    }
}

# Starts the worker runspace if absent, respawns it if it died (same pattern as
# Sync-CompanionDiscoveryRunspace). Called by the VRMonitor slow tick.
# Example: Sync-CompanionUpdateRunspace -registry ([ref]$r) -sharedState $s -scriptPath $p -configFilePath $c -pollBlock $b
function Sync-CompanionUpdateRunspace {
    param([ref]$registry, [hashtable]$sharedState, [string]$scriptPath, [string]$configFilePath, [scriptblock]$pollBlock)
    $entry = $registry.Value
    if ($entry -and $entry.Handle.IsCompleted) {
        Write-Log "VRMonitor: companion update runspace died, restarting" -Level WARNING
        try { $entry.PS.Dispose() } catch { }
        try { $entry.Runspace.Dispose() } catch { }
        $registry.Value = $null
        $entry = $null
    }
    if (-not $entry) {
        $registry.Value = Start-HeadsetDiscoveryRunspace -sharedState $sharedState -scriptPath $scriptPath -configFilePath $configFilePath -pollBlock $pollBlock
        Write-Log "VRMonitor: started companion update runspace" -Level INFO
    }
}
