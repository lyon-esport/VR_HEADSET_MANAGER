###############################################################
# voice_conference.ps1
# Conference: the players of a voice group (or all players) hear each other and the operators there, hands-free.
# See docs\talk-technical.md, "Conference".
#
# Every member headset sends its microphone while its player speaks (POST /voice/mic/start, codec g722) to
# mic/<headset>; the mixer (modules\voice\voice_mixer.cs) publishes conf/<key>/h<id> for each headset (everybody but
# this player), which the headset plays (POST /voice/play, conference), and conf/<key>/ops for the operators.
# The mixer runs in ONE process of its own, modules\voice\voice_mixer_host.ps1, started when a conference is wanted
# and ended by itself when none is left.
#
#   app_kv 'voice_conferences'      wish, written here:     { all|g<id>: { by; at } }
#   app_kv 'voice_conference_live'  state, written by the host: { pid; start; atMs; items: [ conference ] }
#
# Rules (Resolve-VoiceConferencePlan): the conference of everybody wins over the ones of the groups (a headset is in
# one group at most, migration 014), a headset with push to talk off stays out.
# Requires: database.ps1, companion_api.ps1, voice_ptt.ps1. No code runs at dot-source time. ASCII only.
###############################################################

$script:VoiceConfWishKey    = 'voice_conferences'
$script:VoiceConfLiveKey    = 'voice_conference_live'
$script:VoiceConfPathPrefix = 'conf/'
$script:VoiceConfLiveSec    = 15               # live state older than this: the mixer process is gone
$script:VoiceConfMinVersion = [version]'1.8'   # Companion that can send its microphone to a conference
$script:VoiceConfRejoinSec  = 10               # a headset that did not answer is asked again after this

# 'all' or 'g<group id>'. Example: Get-VoiceConferenceKey -Type group -Id 2   # -> g2
function Get-VoiceConferenceKey {
    param([Parameter(Mandatory)][ValidateSet('group', 'all')][string]$Type, [int]$Id = 0)
    if ($Type -eq 'all') { return 'all' }
    return ('g{0}' -f $Id)
}

# The conferences switched on, as a hashtable key -> @{ by; at }. Example: (Get-VoiceConferenceWish).ContainsKey('all')
function Get-VoiceConferenceWish {
    $out = @{}
    $doc = Get-DbKeyValue -Key $script:VoiceConfWishKey
    if ($doc) { foreach ($p in $doc.PSObject.Properties) { if ($p.Name -match '^(all|g\d{1,9})\z') { $out[$p.Name] = @{ by = [string]$p.Value.by; at = [string]$p.Value.at } } } }
    return $out
}

# Pure. Which conferences run with which headsets. -Wish = keys switched on, -Groups = rows of Get-VoiceGroups,
# -Rows = targets of Resolve-VoiceTarget -Type all, -OffIds = headsets with push to talk off.
# Returns @( @{ Key; Type; Id; Name; Rows } ) in a stable order.
# Example: Resolve-VoiceConferencePlan -Wish 'g1','g2' -Groups (Get-VoiceGroups) -Rows (Resolve-VoiceTarget -Type all)
function Resolve-VoiceConferencePlan {
    param([string[]]$Wish = @(), [array]$Groups = @(), [array]$Rows = @(), [int[]]$OffIds = @())
    $free = @(@($Rows) | Where-Object { $_ -and $OffIds -notcontains [int]$_.Id })
    if ($Wish -contains 'all') { return @(@{ Key = 'all'; Type = 'all'; Id = 0; Name = (Get-VoiceText -Key 'TargetAll' -Fallback 'All headsets'); Rows = $free }) }
    $plan = @()
    foreach ($g in @(@($Groups) | Where-Object { $_ } | Sort-Object { [int]$_.Id })) {
        $key = Get-VoiceConferenceKey -Type group -Id ([int]$g.Id)
        if ($Wish -notcontains $key) { continue }
        $mine = @($free | Where-Object { @($g.HeadsetIds) -contains [int]$_.Id })
        $plan += @{ Key = $key; Type = 'group'; Id = [int]$g.Id; Name = [string]$g.Name; Rows = $mine }
    }
    return $plan
}

# The conferences: what is switched on, joined with what the mixer process reports. Never throws. Returns
# @( { Key; Type; Id; By; Path; Running; Paused; Waiting; Headsets: [ { Id; Name; State; Speaking } ] } ).
# State: ok, joining, offline, old (Companion too old), error. Waiting = on, but the conference of everybody runs.
# Example: Get-VoiceConference | ForEach-Object { $_.Key }
function Get-VoiceConference {
    try {
        $wish = Get-VoiceConferenceWish
        if ($wish.Count -eq 0) { return @() }
        $live = Get-VoiceConferenceLive
        $items = @{}
        if ($live) { foreach ($i in @($live.items)) { if ($i) { $items[[string]$i.key] = $i } } }
        return @($wish.Keys | Sort-Object | ForEach-Object {
            $i = $items[$_]
            [PSCustomObject]@{
                Key = $_; Type = $(if ($_ -eq 'all') { 'all' } else { 'group' }); Id = $(if ($_ -eq 'all') { 0 } else { [int]$_.Substring(1) })
                By = $wish[$_].by; Path = ($script:VoiceConfPathPrefix + $_ + '/ops')
                Running = [bool]($i -and $i.ready); Paused = [bool]($i -and $i.paused); Waiting = ($_ -ne 'all' -and $wish.ContainsKey('all'))
                Headsets = @(@($(if ($i) { $i.headsets })) | Where-Object { $_ } | ForEach-Object { [PSCustomObject]@{ Id = [int]$_.id; Name = [string]$_.name; State = [string]$_.state; Speaking = [bool]$_.speaking } })
            }
        })
    } catch {
        Write-Log ("Get-VoiceConference failed: {0}" -f $_.Exception.Message) -Level WARNING
        return @()
    }
}

# What the mixer process wrote last, or $null when it does not run. Internal.
function Get-VoiceConferenceLive {
    $live = Get-DbKeyValue -Key $script:VoiceConfLiveKey
    if (-not $live -or -not $live.PSObject.Properties['pid']) { return $null }
    $age = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [long]$live.atMs
    if ($age -gt ($script:VoiceConfLiveSec * 1000)) { return $null }
    if (-not (Test-VoiceProcessAlive -ProcessId ([int]$live.pid) -Name 'powershell' -StartTicks ([long]$live.start))) { return $null }
    return $live
}

# $true when this headset is in a running conference (not when its app is too old or it does not answer). Example: Test-VoiceConferenceMember -HeadsetId 10
function Test-VoiceConferenceMember {
    param([Parameter(Mandatory)][int]$HeadsetId)
    foreach ($c in @(Get-VoiceConference)) { if (-not $c.Waiting -and @($c.Headsets | Where-Object { $_.State -in @('ok', 'joining', 'error') } | ForEach-Object { $_.Id }) -contains $HeadsetId) { return $true } }
    return $false
}

# Switches the conference of a voice group, or of everybody, on or off. -By = who asked, for the log.
# Returns @{ Ok; Error }. Example: Set-VoiceConference -Type group -Id 1 -On $true -By 'Merlin'
function Set-VoiceConference {
    param([Parameter(Mandatory)][ValidateSet('group', 'all')][string]$Type, [int]$Id = 0, [Parameter(Mandatory)][bool]$On, [string]$By = 'console', [switch]$NoSound)
    try {
        $name = Get-VoiceText -Key 'TargetAll' -Fallback 'All headsets'
        if ($On) {
            if (-not [bool](Get-VoiceSetting -Name 'enabled')) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.') } }
            $avail = Get-ExternalStreamAvailability
            if (-not $avail.Available) { return @{ Ok = $false; Error = (Get-VoiceMediaMtxError -Reason $avail.Reason) } }
        }
        if ($Type -eq 'group') {
            $group = @(Get-VoiceGroups) | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
            if ($group) { $name = $group.Name } elseif ($On) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.') } } else { $name = '#' + $Id }
        }
        $confKey = Get-VoiceConferenceKey -Type $Type -Id $Id; $confOn = $On; $confBy = $By
        # The players hear a short sound (Send-VoiceSound, it returns at once): before the end, and once it is on; not when nothing changes.
        $wasOn = (Get-VoiceConferenceWish).ContainsKey($confKey)
        if (-not $On -and -not $NoSound -and $wasOn) { [void](Send-VoiceSound -Kind conference_stop -TargetType $Type -TargetId $Id) }
        Invoke-DbTransaction -Script {
            $wish = Get-VoiceConferenceWish
            if ($confOn) { $wish[$confKey] = @{ by = $confBy; at = (Get-VoiceNowText) } } else { $wish.Remove($confKey) }
            Set-DbKeyValue -Key $script:VoiceConfWishKey -Value $wish -Depth 4
        } | Out-Null
        Write-Log ("Voice: conference '{0}' switched {1} by {2}" -f $name, $(if ($On) { 'on' } else { 'off' }), $By) -Level INFO
        if ($On) { Start-VoiceConferenceHost; if (-not $NoSound -and -not $wasOn) { [void](Send-VoiceSound -Kind conference_start -TargetType $Type -TargetId $Id) } }
        return @{ Ok = $true; Error = '' }
    } catch {
        Write-Log ("Set-VoiceConference failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Error = [string]$_.Exception.Message }
    }
}

# Switches every conference off (STOP ALL, application start). Returns how many were on. Example: Clear-VoiceConference
function Clear-VoiceConference {
    $n = (Get-VoiceConferenceWish).Count
    if ($n -gt 0) { Set-DbKeyValue -Key $script:VoiceConfWishKey -Value @{} }
    return $n
}

# Starts the mixer process when a conference is wanted and none runs. Also called by the slow tick of VRMonitor, so
# a mixer that died comes back. Never throws. Example: Start-VoiceConferenceHost
function Start-VoiceConferenceHost {
    try {
        if ((Get-VoiceConferenceWish).Count -eq 0 -or (Get-VoiceConferenceLive)) { return }
        if (Test-Path -LiteralPath (Join-Path $global:ScriptPath 'data\shutdown.flag')) { return }
        $file = Join-Path $global:ScriptPath 'modules\voice\voice_mixer_host.ps1'
        $config = if ($global:ConfigFilePath) { $global:ConfigFilePath } else { Join-Path $global:ScriptPath 'config\config.json' }
        # The process claims the live row itself; a second one started at the same moment sees the claim and ends.
        $p = Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$file`"",
            '-ScriptPath', "`"$($global:ScriptPath)`"", '-ConfigFilePath', "`"$config`"", '-LogFolder', "`"$($global:logFolder)`"", '-LogFile', "`"$($global:logFile)`"")
        Write-Log ("Voice: conference mixer started (pid {0})" -f $p.Id) -Level INFO
    } catch { Write-Log ("Start-VoiceConferenceHost failed: {0}" -f $_.Exception.Message) -Level ERROR }
}

# Application stop: the mixer process ends by itself on data\shutdown.flag and tells the headsets; killed when it
# is still there after -TimeoutSec. Example: Stop-VoiceConferenceHost
function Stop-VoiceConferenceHost {
    param([int]$TimeoutSec = 4)
    $live = Get-VoiceConferenceLive
    if (-not $live) { return }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ((Test-VoiceProcessAlive -ProcessId ([int]$live.pid) -Name 'powershell' -StartTicks ([long]$live.start))) {
        if ($sw.Elapsed.TotalSeconds -gt $TimeoutSec) { Stop-VoiceProcess -ProcessId ([int]$live.pid) -Name 'powershell' -StartTicks ([long]$live.start); break }
        Start-Sleep -Milliseconds 100
    }
}

# Pure. What one headset still needs, from its GET /voice/status answer ($null = no answer):
# @{ State; Play; Mic } (State ok | joining | old | off | error | offline; Play / Mic = send the request).
# Example: Get-VoiceConferenceNeed -Status $json -PlayPath 'conf/g1/h10' -MicPath 'mic/q3_blue'
function Get-VoiceConferenceNeed {
    param($Status, [Parameter(Mandatory)][string]$PlayPath, [Parameter(Mandatory)][string]$MicPath)
    if ($null -eq $Status) { return @{ State = 'offline'; Play = $false; Mic = $false } }
    $v = [version]'0.0'
    if (-not [version]::TryParse(([string]$Status.version -replace '[^0-9.].*$', ''), [ref]$v) -or $v -lt $script:VoiceConfMinVersion) { return @{ State = 'old'; Play = $false; Mic = $false } }
    if ($Status.PSObject.Properties['enabled'] -and -not [bool]$Status.enabled) { return @{ State = 'off'; Play = $false; Mic = $false } }
    $session = @($Status.sessions) | Where-Object { $_ -and [string]$_.path -eq $PlayPath } | Select-Object -First 1
    $play = (-not $session -or [string]$session.state -in @('ERROR', 'STOPPED'))
    $m = $Status.mic
    # A Listen may already send this microphone in G.722, but not speech only and in 10 ms packets: the mixer
    # reads speech-only 20 ms packets, so that stream is replaced.
    $mic = (-not $m -or -not [bool]$m.active -or [string]$m.path -ne $MicPath -or [string]$m.codec -ne 'g722' -or
            ($m.PSObject.Properties['speechOnly'] -and -not [bool]$m.speechOnly) -or ($m.PSObject.Properties['blockMs'] -and [int]$m.blockMs -ne 20))
    $ok = (-not $play -and -not $mic -and [string]$session.state -eq 'PLAYING' -and [bool]$m.connected)
    $state = if ($ok) { 'ok' } else { 'joining' }
    if ($ok -and [bool]$m.silenced) { $state = 'error' }
    return @{ State = $state; Play = $play; Mic = $mic }
}

# One pass over the headsets of the running conferences: asks each one how it is, sends what is missing, and says
# goodbye to the headsets that left. -Plan = Resolve-VoiceConferencePlan, -Members = hashtable kept by the caller
# (headset id -> @{ Key; Ip; Name; PlayPath; MicPath; State; NextAt; Granted }). Used by the mixer process only.
# Example: Sync-VoiceConferenceHeadsets -Plan $plan -Members $members
function Sync-VoiceConferenceHeadsets {
    param([AllowEmptyCollection()][array]$Plan = @(), [Parameter(Mandatory)][hashtable]$Members)
    $timeout = [int](Get-VoiceSetting -Name 'companion_timeout_ms')
    $now = [datetime]::UtcNow
    $wanted = @{}
    foreach ($c in @($Plan)) { foreach ($r in @($c.Rows)) { $wanted[[string]$r.Id] = @{ Key = $c.Key; Row = $r } } }
    $left = @($Members.Keys | Where-Object { -not $wanted.ContainsKey($_) -or $wanted[$_].Key -ne $Members[$_].Key })
    if ($left.Count) {
        $bye = @()
        foreach ($k in $left) {
            $m = $Members[$k]
            $bye += @{ Key = $k + 'p'; IP = $m.Ip; Path = '/voice/stop'; Body = @{ path = $m.PlayPath } }
            if (-not $wanted.ContainsKey($k)) { $bye += @{ Key = $k + 'm'; IP = $m.Ip; Path = '/voice/mic/stop'; Body = @{} } }
        }
        [void](Invoke-CompanionPostMany -Requests $bye -TimeoutMs $timeout)
        foreach ($k in $left) { $Members.Remove($k) }
    }
    foreach ($k in $wanted.Keys) {
        $r = $wanted[$k].Row
        if ($Members.ContainsKey($k)) { $Members[$k].Ip = [string]$r.Ip; continue }
        $listen = (Get-VoiceStateData).listens[$k]
        if ($listen) { [void](Stop-VoiceListen -HeadsetId ([int]$r.Id)) }       # its microphone now goes to the conference
        $Members[$k] = @{ Key = $wanted[$k].Key; Ip = [string]$r.Ip; Name = [string]$r.Name; PlayPath = ('{0}{1}/h{2}' -f $script:VoiceConfPathPrefix, $wanted[$k].Key, $r.Id)
            MicPath = (Get-VoiceMicPath -HeadsetName ([string]$r.Name)); State = 'joining'; NextAt = [datetime]::MinValue; Granted = $false }
    }
    $ask = @($Members.Keys | Where-Object { $Members[$_].NextAt -le $now })
    if ($ask.Count -eq 0) { return }
    $answers = @(Invoke-CompanionPostMany -TimeoutMs 800 -Requests @($ask | ForEach-Object { @{ Key = $_; IP = $Members[$_].Ip; Path = '/voice/status'; Method = 'GET' } }))
    $send = @()
    foreach ($a in $answers) {
        $m = $Members[[string]$a.Key]
        $status = $null
        if ($a.Ok) { try { $status = $(if ($a.Response -is [string]) { $a.Response | ConvertFrom-Json } else { $a.Response }) } catch { $status = $null } }
        $need = Get-VoiceConferenceNeed -Status $status -PlayPath $m.PlayPath -MicPath $m.MicPath
        if ([int]$a.Status -eq 404) { $need.State = 'old' }
        if ($need.State -ne $m.State) { Write-Log ("Voice: conference {0}: '{1}' {2} -> {3}" -f $m.Key, $m.Name, $m.State, $need.State) -Level INFO }
        $m.State = $need.State
        $m.NextAt = $now.AddSeconds($(if ($need.State -in @('offline', 'old', 'off')) { $script:VoiceConfRejoinSec } elseif ($need.State -eq 'ok') { 3 } else { 0 }))
        if ($need.Play) {
            $send += @{ Key = [string]$a.Key + 'p'; IP = $m.Ip; Path = '/voice/play'; Body = @{
                path = $m.PlayPath; rtspPort = [int]$global:mediamtxRtspPort; transport = 'tcp'; chime = $false; conference = $true; maxSec = 86400
                duck = [bool](Get-VoiceSetting -Name 'duck'); duckLevel = [int](Get-VoiceSetting -Name 'duck_level'); minVolumePct = (Get-VoiceHeadsetLevel -HeadsetId ([int]$a.Key) -Kind speaker)
                allowCapture = $false; jitterMs = [int](Get-VoiceSetting -Name 'jitter_ms') } }
        }
        if ($need.Mic) { $send += @{ Key = [string]$a.Key + 'm'; IP = $m.Ip; Path = '/voice/mic/start'; Body = @{ path = $m.MicPath; rtspPort = [int]$global:mediamtxRtspPort; speechOnly = $true; codec = 'g722' } } }
    }
    if ($send.Count -eq 0) { return }
    foreach ($x in @(Invoke-CompanionPostMany -Requests $send -TimeoutMs $timeout)) {
        if ($x.Ok) { continue }
        $id = ([string]$x.Key).TrimEnd('p', 'm'); $m = $Members[$id]
        Write-Log ("Voice: conference: '{0}' refused ({1}): {2}" -f $m.Name, $(if ([string]$x.Key -like '*m') { 'microphone' } else { 'playing' }), $x.Error) -Level WARNING
        $m.NextAt = $now.AddSeconds(2)
        if ([int]$x.Status -eq 409 -and [string]$x.Error -match 'permission' -and -not $m.Granted) {
            $m.Granted = $true                          # once per headset: give the app the right to record
            $row = @(Get-KnownHeadsets) | Where-Object { [string]$_.ID -eq $id } | Select-Object -First 1
            $device = Resolve-HeadsetAdbDevice -Headset $row
            if ($device) { [void](Invoke-AdbCmd -Device $device -Command ('pm grant {0} android.permission.RECORD_AUDIO' -f $global:CompanionPackageName) -ShellScript) }
        }
    }
}

# Pure. $true while an announcement (or its start / roger end sound) reaches one of these headsets: the conference is then silent.
# -Operators = the operators section of the voice state. Example: Test-VoiceAnnouncement -Operators $state.operators -HeadsetIds 3, 10
function Test-VoiceAnnouncement {
    param([hashtable]$Operators = @{}, [int[]]$HeadsetIds = @())
    foreach ($o in @($Operators.Values)) {
        if (-not ([bool]$o['announce'] -or [bool]$o['hush'])) { continue }
        # An entry past its end (a sound that played, removed only by the next voice maintenance) silences nothing.
        if ((Get-Command Test-VoiceEntryExpired -ErrorAction SilentlyContinue) -and (Test-VoiceEntryExpired -Entry $o)) { continue }
        foreach ($h in @($o.headsetIds)) { if ($HeadsetIds -contains [int]$h) { return $true } }
    }
    return $false
}
