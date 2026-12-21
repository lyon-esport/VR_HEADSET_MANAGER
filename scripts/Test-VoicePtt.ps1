<#
.SYNOPSIS
    Headset-free tests of the push-to-talk backend (modules\voice_ptt.ps1).

.DESCRIPTION
    No app, no database, no headset, no ffmpeg: every dependency is an in-memory fake.
    - ConvertTo-VoiceOperatorPath: lower case, accents dropped, [a-z0-9-], 32 characters, default.
    - Group name and colour validation.
    - Resolve-VoiceTarget over a fake registry (headset, all, placeholder address left out).
    - Start-VoicePtt / Stop-VoicePtt / Stop-VoiceAll against a fake Companion fan-out: request
      body fields, partial failure, recorded state, previous target stopped on a switch,
      disabled setting, stale operator entries.
    - ConvertFrom-VoiceDeviceList on both ffmpeg dshow output styles.
    - Announcement, conference plan and member state, mixer code (compiled; no network).
    - Invoke-CompanionPostMany against a real local HTTP listener: success, HTTP 500, token
      header, unreachable host, timeout. SKIPPED when the listener cannot be opened.
    The database-backed groups are covered by scripts\dbTests\Test-DbVoice.ps1
    (Invoke-DbTests.ps1 -Layer Voice). Prints PASS/FAIL per case; exit 1 when any case fails.

.EXAMPLE
    powershell.exe -NoProfile -File <repo>\scripts\Test-VoicePtt.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'modules\utils.ps1')
. (Join-Path $root 'modules\companion_api.ps1')
. (Join-Path $root 'modules\voice_ptt.ps1')
. (Join-Path $root 'modules\voice_conference.ps1')

$script:fails = 0
$script:count = 0
function Assert-Case([string]$Name, [bool]$Condition, [string]$Detail = '') {
    $script:count++
    if ($Condition) { Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fails++; Write-Host ("[FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

# ------------------------------------------------------------------ fakes
function Write-Log { param($Message, $Level) }
function Get-MessageString { param([string]$Key, [string]$Fallback = '') return $Fallback }
function ConvertTo-RestreamPathName { param([string]$HeadsetName) return ($HeadsetName -replace ' ', '_').ToLower() }

$script:kv = @{}
function Set-DbKeyValue { param([string]$Key, $Value, [int]$Depth = 20) $script:kv[$Key] = (ConvertTo-Json -InputObject $Value -Depth $Depth -Compress) }
function Get-DbKeyValue { param([string]$Key, $Default = $null) if ($script:kv.ContainsKey($Key)) { return ($script:kv[$Key] | ConvertFrom-Json) } else { return $Default } }
function Invoke-DbTransaction { param([scriptblock]$Script) return (& $Script) }
# Named statements without a fake of their own (counter touches): counted by name.
$script:dbNonQueries = @{}
function Invoke-DbNonQuery { param([string]$Name, [hashtable]$Parameters) $script:dbNonQueries[$Name] = 1 + [int]$script:dbNonQueries[$Name]; return 1 }

# Registry: 1 A, 2 B, 3 C (placeholder address), 4 D.
$script:registry = @(
    [PSCustomObject]@{ ID = '1'; Name = 'Quest A'; IPAddress = '10.0.0.1' }
    [PSCustomObject]@{ ID = '2'; Name = 'Quest B'; IPAddress = '10.0.0.2' }
    [PSCustomObject]@{ ID = '3'; Name = 'Quest C'; IPAddress = '127.0.0.3' }
    [PSCustomObject]@{ ID = '4'; Name = 'Quest D'; IPAddress = '10.0.0.4' }
)
function Get-KnownHeadsets { return $script:registry }
function Invoke-DbQuery { param([string]$Name, [hashtable]$Parameters) return @() }

# The Companion fan-out: records every call; headset ids in $script:failIds answer an error.
$script:calls = New-Object System.Collections.Generic.List[object]
$script:failIds = @()
$script:failStatus = 0   # Status of a failing fake answer: 0 = no answer (timeout), else an HTTP code
$script:onPlay = $null
function Invoke-CompanionPostMany {
    param([array]$Requests, [string]$Token = '', [int]$CompanionPort = 8765, [int]$TimeoutMs = 1500, [string[]]$WaitKeys = @(), [int]$GraceMs = 120)
    $script:lastWait = @($WaitKeys | Sort-Object)
    $out = @()
    if ($script:onPlay -and @($Requests | Where-Object { $_.Path -eq '/voice/play' }).Count -gt 0) { & $script:onPlay }
    foreach ($r in $Requests) {
        $script:calls.Add(@{ Key = $r.Key; IP = $r.IP; Path = $r.Path; Body = $r.Body; Timeout = $TimeoutMs; Port = $CompanionPort })
        $ok = ($script:failIds -notcontains [int]$r.Key)
        $out += @{ Key = $r.Key; Ok = $ok; Status = $(if ($ok) { 200 } else { [int]$script:failStatus }); Error = $(if ($ok) { '' } elseif ($script:failStatus) { 'HTTP ' + $script:failStatus } else { 'timeout' }); Ms = 12; Response = $null }
    }
    return $out
}
$script:lastWait = @()
$script:freshIds = @()    # headsets whose Companion reported recently
function Get-CompanionTelemetry { param([int]$HeadsetId, [int]$MaxAgeSec = 0) if ($script:freshIds -contains $HeadsetId) { return @{ at = 'now' } } return $null }
function Reset-Fakes { $script:freshIds = @(); $script:calls.Clear(); $script:failIds = @(); $script:kv = @{}; $script:onPlay = $null }

$global:mediamtxRtspPort = 8554
foreach ($v in 'enabled', 'chime', 'duck', 'duck_level', 'headset_speaker_pct', 'headset_mic_pct', 'operator_voice_in_stream', 'jitter_ms', 'companion_timeout_ms', 'transport') {
    Remove-Variable -Name ("PTT_{0}" -f $v) -Scope Global -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ headset microphone source
foreach ($c in @(
        @('auto', '1.8.0', 99999, 'companion'), @('auto', '1.7.1', 99999, 'scrcpy'), @('auto', '', 99999, 'scrcpy'), @('auto', '1.8.0-beta', 99999, 'companion'),
        @('auto', '1.10', 99999, 'companion'), @('auto', '1.8.0', 10, 'scrcpy'), @('companion', '', 10, 'companion'), @('scrcpy', '1.8.0', 99999, 'scrcpy'))) {
    Assert-Case ("mic source {0} / app '{1}' / failed {2} s ago -> {3}" -f $c) ((Resolve-VoiceMicSource -Setting $c[0] -AppVersion $c[1] -FailedAgoSec $c[2]) -eq $c[3])
}
$lb = Get-VoiceListenMicBody -MicPath 'mic/q3_blue' -Codec 'g722'
Assert-Case 'listen mic: g722 in 20 ms packets (no blockMs sent), never speech only' ($lb.codec -eq 'g722' -and -not $lb.ContainsKey('blockMs') -and $lb.speechOnly -eq $false -and $lb.path -eq 'mic/q3_blue')
$lb = Get-VoiceListenMicBody -MicPath 'mic/q3_blue' -Codec 'opus'
Assert-Case 'listen mic: opus keeps 20 ms (no blockMs sent)' ($lb.codec -eq 'opus' -and -not $lb.ContainsKey('blockMs') -and $lb.speechOnly -eq $false)
Assert-Case 'listen mic: the default codec is g722' ((Get-VoiceListenMicBody -MicPath 'mic/x').codec -eq 'g722')

# ------------------------------------------------------------------ stop during a start
Reset-Fakes
$realPost = ${function:Send-VoiceCompanion}
function Send-VoiceCompanion {
    param($Rows, [string]$Path, $Body)
    $res = & $realPost -Rows $Rows -Path $Path -Body $Body
    if ($Path -eq '/voice/play') { Start-Sleep -Milliseconds 20; [void](Stop-VoicePtt -Operator 'manu') }
    return $res
}

# A headset app that stopped sending: 4 s of grace for the display, none for a new Listen.
& {
    function Get-MediaMtxPathStates { param([int]$TimeoutMs) return @{ 'mic/on' = @{ Ready = $true } } }
    $script:VoiceMicSeen = $null
    Assert-Case 'mic stream: published = alive' (Test-VoiceMicStreamAlive -MicPath 'mic/on' -Now)
    Assert-Case 'mic stream: just gone = still alive for the display' (Test-VoiceMicStreamAlive -MicPath 'mic/gone')
    Assert-Case 'mic stream: just gone = dead for a new Listen' (-not (Test-VoiceMicStreamAlive -MicPath 'mic/gone' -Now))
}
$r = Start-VoicePtt -Operator 'manu' -TargetType all
Assert-Case 'stop during a start: the start is undone, nothing recorded' (-not $r.Ok -and @((Get-VoiceState).Operators).Count -eq 0 -and $script:calls[$script:calls.Count - 1].Path -eq '/voice/stop')
Set-Item -Path function:Send-VoiceCompanion -Value $realPost
$r = Start-VoicePtt -Operator 'manu' -TargetType all
Assert-Case 'stop during a start: the next start works' ($r.Ok -and @((Get-VoiceState).Operators).Count -eq 1)
[void](Stop-VoicePtt -Operator 'manu')

# ------------------------------------------------------------------ phone call (renewed every minute)
Reset-Fakes
$r = Start-VoicePtt -Operator 'manu' -TargetType all -Renew
Assert-Case 'call: a renewal never starts a talk that is over' (-not $r.Ok -and $r.Gone -and $script:calls.Count -eq 0 -and @((Get-VoiceState).Operators).Count -eq 0)
[void](Start-VoicePtt -Operator 'manu' -TargetType all)
$op = @((Get-VoiceStateData).operators.Keys)[0]
Edit-VoiceState -Edit { param($s) $s.operators[$op].startedAt = [datetime]::UtcNow.AddSeconds(-500).ToString('yyyy-MM-ddTHH:mm:ssZ') }
$script:calls.Clear()
$r = Start-VoicePtt -Operator 'manu' -TargetType all -Renew
$plays = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })
Assert-Case 'call: a renewal tells the headsets again, without the chime' ($r.Ok -and -not $r.Gone -and $plays.Count -eq 3 -and $plays[0].Body.chime -eq $false -and @($script:calls | Where-Object { $_.Path -eq '/voice/stop' }).Count -eq 0)
$e = (Get-VoiceStateData).operators[$op]
Assert-Case 'call: the elapsed time goes on, the safety limit starts again' (@((Get-VoiceState).Operators)[0].ElapsedSec -ge 499 -and (Get-VoiceAgeSec -Stamp ([string]$e.startedAt)) -lt 60)
[void](Start-VoicePtt -Operator 'manu' -TargetType all -Renew)
Assert-Case 'call: still the first start after a second renewal' (@((Get-VoiceState).Operators)[0].ElapsedSec -ge 499)
[void](Stop-VoicePtt -Operator 'manu')
[void](Start-VoicePtt -Operator 'manu' -TargetType all)
Assert-Case 'call: a new talk counts from zero' (@((Get-VoiceState).Operators)[0].ElapsedSec -lt 60)
[void](Stop-VoicePtt -Operator 'manu')

# ------------------------------------------------------------------ announcement
Reset-Fakes
$script:freshIds = @(1, 2)    # headset 4 is disconnected
$r = Start-VoicePtt -Operator 'manu' -TargetType all -Announce
$b = $script:calls[0].Body
Assert-Case 'announce: not sent to a disconnected headset' (@($script:calls | Where-Object { $_.Path -eq '/voice/play' -and [int]$_.Key -eq 4 }).Count -eq 0 -and @($script:calls | Where-Object { $_.Path -eq '/voice/play' }).Count -eq 2)
Assert-Case 'announce: alone on the headset, a minimum volume, no headset chime with the default station chime' ($r.Ok -and $b.exclusive -and -not $b.chime -and [int]$b.minVolumePct -ge 80)
[void](Stop-VoicePtt -Operator 'manu')
Reset-Fakes
$script:freshIds = @(1, 2)
$r = Start-VoicePtt -Operator 'sounds' -TargetType all -NoChime -Exclusive -ConnectedOnly
$b = $script:calls[0].Body
Assert-Case 'announce sound: exclusive (heard with the announcement voice), no chime, not an announcement' ($r.Ok -and $b.exclusive -and -not $b.chime -and -not @((Get-VoiceState).Operators | Where-Object { $_.Announce }).Count)
Assert-Case 'announce sound: a plain sound hushes no microphone' (@(Get-VoiceHushedHeadsetIds -Operators @((Get-VoiceState).Operators)).Count -eq 0)
[void](Stop-VoicePtt -Operator 'sounds')
Reset-Fakes
$script:freshIds = @(1, 2)
$r = Start-VoicePtt -Operator 'sounds' -TargetType all -NoChime -Hush -ConnectedOnly
Assert-Case 'announce sound (start / roger end): hushes the microphones of its headsets and pauses their conference' ((@(Get-VoiceHushedHeadsetIds -Operators @((Get-VoiceState).Operators)) -join ',') -eq '1,2' -and (Test-VoiceAnnouncement -Operators (Get-VoiceStateData).operators -HeadsetIds 2))
# Periodic clean-up: a listen nobody hears for two checks is stopped; a recorded, starting, young or conference one is kept.
$old = [datetime]::UtcNow.AddMinutes(-5).ToString('o'); $young = [datetime]::UtcNow.ToString('o')
$ul = @(
    [PSCustomObject]@{ HeadsetId = 1; MicPath = 'mic/a'; State = 'active'; RecordFile = ''; StartedAt = $old },
    [PSCustomObject]@{ HeadsetId = 2; MicPath = 'mic/b'; State = 'active'; RecordFile = ''; StartedAt = $old },
    [PSCustomObject]@{ HeadsetId = 3; MicPath = 'mic/c'; State = 'active'; RecordFile = 'x.mka'; StartedAt = $old },
    [PSCustomObject]@{ HeadsetId = 4; MicPath = 'mic/d'; State = 'starting'; RecordFile = ''; StartedAt = $old },
    [PSCustomObject]@{ HeadsetId = 5; MicPath = 'mic/e'; State = 'active'; RecordFile = ''; StartedAt = $young },
    [PSCustomObject]@{ HeadsetId = 6; MicPath = 'mic/f'; State = 'active'; RecordFile = ''; StartedAt = $old })
$up = @{ 'mic/a' = @{ Readers = 0 }; 'mic/b' = @{ Readers = 1 }; 'mic/c' = @{ Readers = 0 }; 'mic/d' = @{ Readers = 0 }; 'mic/e' = @{ Readers = 0 }; 'mic/f' = @{ Readers = 0 } }
$useen = @{}
$u1 = @(Get-VoiceUnheardListenIds -Listens $ul -Paths $up -Seen $useen -ConferenceIds @(6))
$u2 = @(Get-VoiceUnheardListenIds -Listens $ul -Paths $up -Seen $useen -ConferenceIds @(6))
Assert-Case 'clean-up: an unheard listen is stopped at the second check only, the others are kept' ($u1.Count -eq 0 -and ($u2 -join ',') -eq '1')
$up['mic/a'] = @{ Readers = 1 }
$u3 = @(Get-VoiceUnheardListenIds -Listens $ul -Paths $up -Seen $useen)
Assert-Case 'clean-up: a reader again resets the count; unknown path states stop nothing' ($u3.Count -eq 0 -and -not $useen.ContainsKey('1') -and @(Get-VoiceUnheardListenIds -Listens $ul -Paths $null -Seen @{ '1' = 5 }).Count -eq 0)
[void](Stop-VoicePtt -Operator 'sounds')
Reset-Fakes
$script:freshIds = @(1, 2)
$r = Start-VoicePtt -Operator 'manu' -TargetType all -Announce
$b = $script:calls[0].Body
Assert-Case 'announce: shown in the state' ([bool]@((Get-VoiceState).Operators)[0].Announce)
Assert-Case 'announce: hushes the microphones of its targets only' ((@(Get-VoiceHushedHeadsetIds -Operators @((Get-VoiceState).Operators)) -join ',') -eq (@((Get-VoiceState).Operators)[0].HeadsetIds -join ',') -and @(Get-VoiceHushedHeadsetIds -Operators @([PSCustomObject]@{ HeadsetIds = @(5); Announce = $false; Hush = $false })).Count -eq 0)
$ops = (Get-VoiceStateData).operators
Assert-Case 'announce: silences the conferences it reaches, not the others' ((Test-VoiceAnnouncement -Operators $ops -HeadsetIds 2) -and -not (Test-VoiceAnnouncement -Operators $ops -HeadsetIds 77) -and -not (Test-VoiceAnnouncement))
[void](Stop-VoicePtt -Operator 'manu')
Assert-Case 'announce: over at the release' (-not (Test-VoiceAnnouncement -Operators (Get-VoiceStateData).operators -HeadsetIds 2))
Assert-Case 'announce: microphones heard again at the release' (@(Get-VoiceHushedHeadsetIds -Operators @((Get-VoiceState).Operators)).Count -eq 0)
[void](Start-VoicePtt -Operator 'manu' -TargetType all)
Assert-Case 'announce: a normal talk is not one' (-not $script:calls[$script:calls.Count - 1].Body.exclusive -and -not (Test-VoiceAnnouncement -Operators (Get-VoiceStateData).operators -HeadsetIds 2) -and @(Get-VoiceHushedHeadsetIds -Operators @((Get-VoiceState).Operators)).Count -eq 0)
[void](Stop-VoicePtt -Operator 'manu')
[void](Send-VoiceRemotePtt -Operator 'manu' -Action down -HoldId 'announce-1' -TargetType all -Announce)
Assert-Case 'announce: the Stream Deck key reaches the Talk page as an announcement' ([bool]@((Get-VoiceRemotePtt -Operator 'manu').Commands)[0].Announce)

# ------------------------------------------------------------------ conference
Reset-Fakes
$groups = @([PSCustomObject]@{ Id = 2; Name = 'B'; HeadsetIds = @(4) }, [PSCustomObject]@{ Id = 1; Name = 'A'; HeadsetIds = @(1, 2) })
$rows = @(1, 2, 4 | ForEach-Object { @{ Id = $_; Name = "Q$_"; Ip = "10.0.0.$_" } })
function Format-Plan($Plan) { return (@($Plan | Where-Object { $_ } | ForEach-Object { '{0}:{1}' -f $_.Key, (@($_.Rows | ForEach-Object { $_.Id }) -join ',') }) -join ' ') }
Assert-Case 'conference: each group runs with its own headsets' ((Format-Plan (Resolve-VoiceConferencePlan -Wish 'g1', 'g2' -Groups $groups -Rows $rows)) -eq 'g1:1,2 g2:4')
Assert-Case 'conference: the one of everybody wins' ((Format-Plan (Resolve-VoiceConferencePlan -Wish 'g1', 'all' -Groups $groups -Rows $rows)) -eq 'all:1,2,4')
Assert-Case 'conference: push to talk off stays out' ((Format-Plan (Resolve-VoiceConferencePlan -Wish 'g1' -Groups $groups -Rows $rows -OffIds 2)) -eq 'g1:1')
Assert-Case 'conference: nothing wanted, a deleted group' ((Format-Plan (Resolve-VoiceConferencePlan -Groups $groups -Rows $rows)) -eq '' -and (Format-Plan (Resolve-VoiceConferencePlan -Wish 'g9' -Groups $groups -Rows $rows)) -eq '')
$mic = [PSCustomObject]@{ active = $true; path = 'mic/q1'; codec = 'g722'; connected = $true; silenced = $false }
$play = [PSCustomObject]@{ path = 'conf/g1/h1'; state = 'PLAYING' }
function Get-Need($Version, $Sessions, $Mic, $Enabled = $true) {
    $n = Get-VoiceConferenceNeed -PlayPath 'conf/g1/h1' -MicPath 'mic/q1' -Status ([PSCustomObject]@{ version = $Version; enabled = $Enabled; sessions = $Sessions; mic = $Mic })
    return ('{0} {1} {2}' -f $n.State, $n.Play, $n.Mic)
}
Assert-Case 'conference need: no answer' ((Get-VoiceConferenceNeed -Status $null -PlayPath 'a' -MicPath 'b').State -eq 'offline')
Assert-Case 'conference need: old app, switched off' ((Get-Need '1.7.1' @() $null) -eq 'old False False' -and (Get-Need '1.8.0' @() $null $false) -eq 'off False False')
Assert-Case 'conference need: everything to send, then nothing' ((Get-Need '1.8.0' @() $null) -eq 'joining True True' -and (Get-Need '1.8.0' @($play) $mic) -eq 'ok False False')
Assert-Case 'conference need: a Listen microphone (other codec) is replaced' ((Get-Need '1.8.0' @($play) ([PSCustomObject]@{ active = $true; path = 'mic/q1'; codec = 'opus'; connected = $true })) -eq 'joining False True')
Set-DbKeyValue -Key 'voice_conferences' -Value @{ g1 = @{ by = 'x'; at = '' }; nonsense = @{ by = 'x' } }
Assert-Case 'conference: only valid keys are read, and listed before the mixer runs' ((Get-VoiceConferenceWish).Count -eq 1 -and @(Get-VoiceConference)[0].Key -eq 'g1' -and -not @(Get-VoiceConference)[0].Running -and -not (Test-VoiceConferenceMember -HeadsetId 1))
Assert-Case 'conference: STOP ALL ends it' ((Clear-VoiceConference) -eq 1 -and (Get-VoiceConferenceWish).Count -eq 0)

# The mixer code: it compiles, G.722 halves the sample rate (2 samples a byte), one voice on two microphones is recognised.
Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $root 'modules\voice\voice_mixer.cs') -Raw -Encoding UTF8)
$pcm = New-Object 'float[]' 320
$g722 = New-Object 'byte[]' 400
Assert-Case 'mixer: 20 ms are 160 bytes of G.722' ((New-Object VrhmG722).Encode($pcm, $g722) -eq 160)
$rnd = New-Object System.Random 5
$a = New-Object 'float[]' ([VrhmVoiceMatch]::Window + 2 * [VrhmVoiceMatch]::MaxLag); $b2 = New-Object 'float[]' $a.Length; $c2 = New-Object 'float[]' $a.Length
for ($i = 0; $i -lt $a.Length; $i++) { $a[$i] = [float]($rnd.NextDouble() - 0.5); $c2[$i] = [float]($rnd.NextDouble() - 0.5); if ($i -ge 700) { $b2[$i] = 0.2 * $a[$i - 700] } }
$lag = 0
$same = [VrhmVoiceMatch]::Peak($a, $b2, [ref]$lag); $other = [VrhmVoiceMatch]::Peak($a, $c2, [ref]$lag)
Assert-Case 'mixer: one voice heard by two microphones is recognised' ($same -gt [VrhmVoiceMatch]::Same -and $other -lt [VrhmVoiceMatch]::Same) ("same {0:n1}, other {1:n1}" -f $same, $other)

# ------------------------------------------------------------------ operator scopes and listen targets
Reset-Fakes
$realGroups = (Get-Command Get-VoiceGroups).ScriptBlock
Set-Item -Path function:Get-VoiceGroups -Value { @([PSCustomObject]@{ Id = 1; Name = 'Team A'; HeadsetIds = @(3) }, [PSCustomObject]@{ Id = 2; Name = 'Team B'; HeadsetIds = @(5) }) }
[void](Register-VoiceOperatorName -DeviceId 'devmaster1' -Name 'Master')
[void](Register-VoiceOperatorName -DeviceId 'devcoachaa' -Name 'Coach A')
Assert-Case 'scope: a new operator is global' (@(Get-VoiceOperators | Where-Object { $_.ScopeId -ne 0 }).Count -eq 0 -and @(Get-VoiceOperators).Count -eq 2)
Assert-Case 'scope: a global operator limits another one' ((Set-VoiceOperatorScope -DeviceId 'devcoachaa' -GroupId 1 -ByDevice 'devmaster1').Ok)
Assert-Case 'scope: shown with the group name' (@(Get-VoiceOperators | Where-Object { $_.Name -eq 'Coach A' })[0].ScopeName -eq 'Team A')
Assert-Case 'scope: anyone can move an operator for now' ((Set-VoiceOperatorScope -DeviceId 'devcoachaa' -GroupId 0 -ByDevice 'devcoachaa').Ok -and (Set-VoiceOperatorScope -DeviceId 'devcoachaa' -GroupId 1 -ByDevice 'devcoachaa').Ok)
Assert-Case 'role: kept with the operator' (@(Get-VoiceOperators | Where-Object { $_.Role -ne 'operator' }).Count -eq 0)
$script:VoiceRoles['operator'] = @('talk')
Assert-Case 'role: a limited profile is refused' (-not (Set-VoiceOperatorScope -DeviceId 'devcoachaa' -GroupId 0 -ByDevice 'devcoachaa').Ok)
Assert-Case 'role: only what it does not list' ((Test-VoicePermission -DeviceId 'devcoachaa' -Action 'talk') -and -not (Test-VoicePermission -DeviceId 'devcoachaa' -Action 'listen'))
Assert-Case 'role: an unknown device has the default profile' (-not (Test-VoicePermission -DeviceId 'devnobody1' -Action 'listen'))
Assert-Case 'role: the console may do everything' ((Set-VoiceOperatorScope -DeviceId 'devcoachaa' -GroupId 1).Ok)
$script:VoiceRoles['operator'] = @('*')
Assert-Case 'scope: unknown group refused' (-not (Set-VoiceOperatorScope -DeviceId 'devcoachaa' -GroupId 99).Ok)
Assert-Case 'scope: unknown operator refused' (-not (Set-VoiceOperatorScope -DeviceId 'devnobody1' -GroupId 1).Ok)
$sc = Resolve-VoiceScopedTarget -Operator 'Coach A' -TargetType all
Assert-Case 'scope: everyone becomes the group' ($sc.Ok -and $sc.Type -eq 'group' -and $sc.Id -eq 1)
Assert-Case 'scope: own headset allowed' ((Resolve-VoiceScopedTarget -Operator 'Coach A' -TargetType headset -TargetId 3).Ok)
$no = Resolve-VoiceScopedTarget -Operator 'Coach A' -TargetType headset -TargetId 5
Assert-Case 'scope: headset of the other team refused with a reason' (-not $no.Ok -and $no.Error -match 'Team A')
Assert-Case 'scope: other group refused' (-not (Resolve-VoiceScopedTarget -Operator 'Coach A' -TargetType group -TargetId 2).Ok)
Assert-Case 'scope: global operator not limited' ((Resolve-VoiceScopedTarget -Operator 'Master' -TargetType all).Type -eq 'all')
Assert-Case 'scope: console not limited' ((Resolve-VoiceScopedTarget -Operator 'console' -TargetType headset -TargetId 5).Ok)
$deny = Start-VoicePtt -Operator 'Coach A' -TargetType headset -TargetId 5
Assert-Case 'scope: the talk start itself is refused, nothing sent' (-not $deny.Ok -and $deny.Error -match 'Team A' -and $script:calls.Count -eq 0)
[void](Register-VoiceOperatorName -DeviceId 'devcoachaa' -Name 'Coach Alpha')
Assert-Case 'scope: a new name keeps the scope' (@(Get-VoiceOperators | Where-Object { $_.Name -eq 'Coach Alpha' })[0].ScopeId -eq 1)
Set-Item -Path function:Get-HeadsetInfosMerged -Value { @([PSCustomObject]@{ ID = 3; ADBWifi = 'True' }, [PSCustomObject]@{ ID = 5; ADBWifi = 'False' }) }
Set-Item -Path function:Get-PublishedUsbDevices -Value { @() }
$lt = Resolve-VoiceListenTarget -Operator 'Master' -TargetType all
Assert-Case 'listen all: reachable headsets only' (@($lt.Rows).Count -eq 1 -and $lt.Rows[0].Id -eq 3)
Assert-Case 'listen all: the others have a reason' (@($lt.Skipped | Where-Object { $_.Id -eq 4 })[0].Reason -eq 'offline')
$lt = Resolve-VoiceListenTarget -Operator 'Coach Alpha' -TargetType all
Assert-Case 'listen all: a limited operator gets its group' (@($lt.Rows).Count -eq 1 -and @($lt.Skipped).Count -eq 0)
Assert-Case 'listen group: other team refused' (-not (Resolve-VoiceListenTarget -Operator 'Coach Alpha' -TargetType group -TargetId 2).Ok)
Set-Item -Path function:Get-VoiceGroups -Value { @() }
Assert-Case 'scope: a deleted group makes the operator global' ((Resolve-VoiceScopedTarget -Operator 'Coach Alpha' -TargetType all).Type -eq 'all')
Set-Item -Path function:Get-VoiceGroups -Value $realGroups

# ------------------------------------------------------------------ push to talk button of the capture pages
Reset-Fakes
$realTel = (Get-Command Get-CompanionTelemetry).ScriptBlock
$hadMtx = $global:mediamtxEnabled; $global:mediamtxEnabled = $true
foreach ($c in @(@('1.7.1', $true), @('1.5.0', $true), @('1.4.5', $false), @('', $false), @('2.0.0-beta', $true))) {
    $script:fakeVer = $c[0]
    Set-Item -Path function:Get-CompanionTelemetry -Value { param([int]$HeadsetId, [int]$MaxAgeSec = 0) [PSCustomObject]@{ _cap = [PSCustomObject]@{ appVersion = $script:fakeVer } } }
    Assert-Case ("ptt button: Companion '{0}' -> {1}" -f $c[0], $c[1]) ((Test-HeadsetPttReady -HeadsetId 3) -eq $c[1])
}
$script:fakeVer = '1.7.1'
$global:mediamtxEnabled = $false
Assert-Case 'ptt button: hidden without MediaMTX' (-not (Test-HeadsetPttReady -HeadsetId 3))
$global:mediamtxEnabled = $hadMtx
Set-Item -Path function:Get-CompanionTelemetry -Value $realTel
$global:mediamtxEnabled = $true
Assert-Case 'ptt button: hidden when the Companion does not report' (-not (Test-HeadsetPttReady -HeadsetId 3))
$global:mediamtxEnabled = $hadMtx
$btnJs = Get-Content -LiteralPath (Join-Path $root 'website\assets\ptt_button.js') -Raw -Encoding UTF8
Assert-Case 'ptt button: ASCII only' ($btnJs -notmatch '[^\x00-\x7F]')

# ------------------------------------------------------------------ offline headsets do not delay the others
Reset-Fakes
$allIds = @(Resolve-VoiceTarget -Type all | ForEach-Object { [int]$_.Id })
$script:freshIds = @($allIds[0]); $script:failIds = @($allIds | Select-Object -Skip 1)
[void](Start-VoicePtt -Operator 'manu' -TargetType all)
Assert-Case 'fan-out: a talk to all waits for the headsets that reported recently only' (($script:lastWait -join ',') -eq [string]$allIds[0])
$script:freshIds = @()
[void](Stop-VoicePtt -Operator 'manu' -TargetType all)
Assert-Case 'fan-out: the stop waits for a headset that accepted the talk, even without a recent report' (($script:lastWait -join ',') -eq [string]$allIds[0])
$script:freshIds = @()
[void](Start-VoicePtt -Operator 'manu' -TargetType headset -TargetId $allIds[0])
Assert-Case 'fan-out: one headset alone always gets the whole timeout' ($script:lastWait.Count -eq 0)
[void](Stop-VoicePtt -Operator 'manu')
Reset-Fakes

# ------------------------------------------------------------------ per-headset switch
function Remove-DbKeyValue { param([string]$Key) $script:kv.Remove($Key) }
function Get-CompanionTelemetryDoc { param([int]$HeadsetId) return (Get-DbKeyValue -Key ('companion_telemetry_{0}' -f $HeadsetId)) }
function Set-FakeVoiceReport([int]$Id, [bool]$On, [datetime]$At) {
    Set-DbKeyValue -Key ('companion_telemetry_{0}' -f $Id) -Value @{ voiceEnabled = $On; obs = @{ voiceEnabled = $At.ToString('o') } }
}
$rowA = $script:registry[0]; $rowB = $script:registry[1]
$t0 = [datetime]::UtcNow
foreach ($c in @(
        @($true, '1.8.0', $true, $false, $false, ''), @($true, '1.4.3', $true, $false, $false, 'old'), @($true, '1.8.0', $false, $false, $false, 'off'), @($true, '', $true, $false, $false, 'old'),
        @($false, '', $true, $false, $false, 'missing'), @($false, '1.8.0', $true, $true, $false, 'missing'), @($false, '1.8.0', $true, $false, $false, 'silent'), @($false, '1.8.0', $true, $false, $true, 'foreign'))) {
    Assert-Case ("talk issue: reports {0}, app '{1}', switch {2}, not installed {3}, other server {4} -> '{5}'" -f $c) ((Resolve-HeadsetVoiceIssue -Fresh $c[0] -AppVersion $c[1] -VoiceOn $c[2] -NotInstalled $c[3] -Foreign $c[4]) -eq $c[5])
}
Assert-Case 'switch: on by default' ((Resolve-HeadsetVoiceEnabled -Wish $null -Reported $null -ReportedAt $null) -eq $true)
Assert-Case 'switch: the headset value is followed' ((Resolve-HeadsetVoiceEnabled -Wish $null -Reported $false -ReportedAt $t0) -eq $false)
Assert-Case 'switch: a change not delivered yet wins' ((Resolve-HeadsetVoiceEnabled -Wish @{ Enabled = $false; At = $t0.AddMinutes(-5); Pending = $true } -Reported $true -ReportedAt $t0) -eq $false)
Assert-Case 'switch: a newer change on the headset wins' ((Resolve-HeadsetVoiceEnabled -Wish @{ Enabled = $false; At = $t0.AddMinutes(-5); Pending = $false } -Reported $true -ReportedAt $t0) -eq $true)
Assert-Case 'switch: a newer change from VRHM wins' ((Resolve-HeadsetVoiceEnabled -Wish @{ Enabled = $false; At = $t0; Pending = $false } -Reported $true -ReportedAt $t0.AddMinutes(-5)) -eq $false)

Reset-Fakes
$r = Set-HeadsetVoiceEnabled -Headset $rowA -Enabled $false
Assert-Case 'switch off: stored and applied' ($r.Ok -and $r.Applied -and -not (Get-HeadsetVoiceEnabled -HeadsetId 1 -NoMemo))
Assert-Case 'switch off: sent to the Companion' ($script:calls.Count -eq 1 -and $script:calls[0].Path -eq '/voice/enabled' -and $script:calls[0].Body.enabled -eq $false)
Assert-Case 'switch off: listed' (@(Get-VoiceOffHeadsetIds).Count -eq 1 -and @(Get-VoiceOffHeadsetIds)[0] -eq 1)
$script:calls.Clear()
[void](Start-VoicePtt -Operator 'manu' -TargetType headset -TargetId 2)
Assert-Case 'delivery: a voice lowered near the operator is still heard' ((Get-VoiceDeliveryStatus -Session @{ state = 'PLAYING'; lastPacketAgoMs = 10; levelDb = ($script:VoiceHeardLevelDb - 10); reductionDb = -20 }) -eq 'heard')
Assert-Case 'delivery: without a reduction the same level is silence' ((Get-VoiceDeliveryStatus -Session @{ state = 'PLAYING'; lastPacketAgoMs = 10; levelDb = ($script:VoiceHeardLevelDb - 10) }) -eq 'silent')
Assert-Case 'play: the minimum operator volume is sent (50 % by default)' (@($script:calls | Where-Object { $_.Path -eq '/voice/play' })[0].Body.minVolumePct -eq 50)
$playPath = [string]@($script:calls | Where-Object { $_.Path -eq '/voice/play' })[0].Body.path
$playId = [int]@((Get-VoiceStateData).operators[$playPath].headsetIds)[0]
$near = Set-VoiceReduction -Path $playPath -HeadsetIds $playId, 9999 -GainDb -90 -HoldMs 999999
$nearCalls = @($script:calls | Where-Object { $_.Path -eq '/voice/reduce' })
Assert-Case 'reduce: only the headset of the talk is asked' ($near.Ok -and $nearCalls.Count -eq 1 -and @($near.Sent).Count -eq 1 -and [int]@($near.Sent)[0] -eq $playId)
Assert-Case 'reduce: level and time are limited' ($nearCalls[0].Body.db -eq -40 -and $nearCalls[0].Body.holdMs -eq 60000 -and $nearCalls[0].Body.path -eq $playPath)
Assert-Case 'reduce: refused when nobody talks on that path' (-not (Set-VoiceReduction -Path 'ptt/op-nobody' -HeadsetIds $playId -GainDb -20).Ok)
[void](Stop-VoicePtt -Operator 'manu')
$script:calls.Clear()
$r = Start-VoicePtt -Operator 'manu' -TargetType headset -TargetId 1
Assert-Case 'switch off: a talk to it is refused, nothing sent' (-not $r.Ok -and $r.Error -match 'off on this headset' -and $script:calls.Count -eq 0)
$r = Start-VoicePtt -Operator 'manu' -TargetType all
Assert-Case 'switch off: left out of a talk to all' ($r.Ok -and @($script:calls | Where-Object { $_.Path -eq '/voice/play' -and $_.Key -eq 1 }).Count -eq 0 -and @($r.Skipped) -contains 'Quest A')
Assert-Case 'switch off: the others are reached' (@($r.Results | Where-Object { $_.ok }).Count -eq 2)
[void](Stop-VoicePtt -Operator 'manu')

Reset-Fakes; $script:HeadsetVoiceMemo = @{}
$script:failIds = @(2); $script:failStatus = 0
$r = Set-HeadsetVoiceEnabled -Headset $rowB -Enabled $false
Assert-Case 'switch, headset away: stored, not applied' ($r.Ok -and -not $r.Applied -and $r.Error -and -not (Get-HeadsetVoiceEnabled -HeadsetId 2 -NoMemo))
Set-FakeVoiceReport -Id 2 -On $true -At ([datetime]::UtcNow)
Assert-Case 'switch, headset back: the value is sent in the answer' ((Sync-HeadsetVoiceWish -HeadsetId 2) -eq $false)
Set-FakeVoiceReport -Id 2 -On $false -At ([datetime]::UtcNow)
Assert-Case 'switch, headset agrees: nothing more to send' ($null -eq (Sync-HeadsetVoiceWish -HeadsetId 2) -and -not (Get-HeadsetVoiceWish -HeadsetId 2 -NoMemo).Pending)
Set-FakeVoiceReport -Id 2 -On $true -At ([datetime]::UtcNow.AddSeconds(1))
Assert-Case 'switch turned on in the headset later: followed' ((Get-HeadsetVoiceEnabled -HeadsetId 2 -NoMemo) -and $null -eq (Sync-HeadsetVoiceWish -HeadsetId 2))

Reset-Fakes; $script:HeadsetVoiceMemo = @{}
$script:failIds = @(1); $script:failStatus = 404
$r = Set-HeadsetVoiceEnabled -Headset $rowA -Enabled $false
Assert-Case 'switch, old Companion: still off for VRHM, voice stopped' ($r.Ok -and -not $r.Applied -and @($script:calls | Where-Object { $_.Path -eq '/voice/stop' }).Count -eq 1 -and -not (Get-HeadsetVoiceEnabled -HeadsetId 1 -NoMemo))
Remove-HeadsetVoiceEnabled -HeadsetId 1
Assert-Case 'switch: forgotten with the headset' (Get-HeadsetVoiceEnabled -HeadsetId 1 -NoMemo)
Assert-Case 'HTTP 403 of a headset = push to talk off there' ((ConvertTo-VoiceCompanionError -Raw @{ Ok = $false; Status = 403; Error = 'x' }) -match 'off on this headset')
Reset-Fakes; $script:failStatus = 0; $script:HeadsetVoiceMemo = @{}

# ------------------------------------------------------------------ operator path
Assert-Case 'path: plain name' ((ConvertTo-VoiceOperatorPath -Operator 'Manu') -eq 'ptt/op-manu')
Assert-Case 'path: spaces and dots become one dash' ((ConvertTo-VoiceOperatorPath -Operator 'Manu D.') -eq 'ptt/op-manu-d')
Assert-Case 'path: empty gives the default operator' ((ConvertTo-VoiceOperatorPath -Operator '') -eq 'ptt/op-operator')
Assert-Case 'path: only symbols gives the default operator' ((ConvertTo-VoiceOperatorPath -Operator '***') -eq 'ptt/op-operator')
$eAcute = [string][char]0xE9
Assert-Case 'path: accents are dropped' ((ConvertTo-VoiceOperatorPath -Operator ("Jos{0}" -f $eAcute)) -eq 'ptt/op-jose')
Assert-Case 'path: lower case and underscore' ((ConvertTo-VoiceOperatorPath -Operator ' UPPER_case ') -eq 'ptt/op-upper-case')
$long = ConvertTo-VoiceOperatorPath -Operator ('a' * 80)
Assert-Case 'path: operator part is capped at 32 characters' ($long.Length -eq ('ptt/op-'.Length + 32)) $long
Assert-Case 'path: a dash left at the cut is trimmed' ((ConvertTo-VoiceOperatorPath -Operator (('a' * 31) + ' b')) -eq ('ptt/op-' + ('a' * 31)))
Assert-Case 'mic path' ((Get-VoiceMicPath -HeadsetName 'Quest 3 Manu') -eq 'mic/quest_3_manu')

# ------------------------------------------------------------------ validation
Assert-Case 'name: normal' (Test-VoiceGroupName -Name 'Team red')
Assert-Case 'name: empty refused' (-not (Test-VoiceGroupName -Name ''))
Assert-Case 'name: blank refused' (-not (Test-VoiceGroupName -Name '   '))
Assert-Case 'name: 40 characters accepted' (Test-VoiceGroupName -Name ('x' * 40))
Assert-Case 'name: 41 characters refused' (-not (Test-VoiceGroupName -Name ('x' * 41)))
Assert-Case 'name: control character refused' (-not (Test-VoiceGroupName -Name ("a" + [char]7 + "b")))
Assert-Case 'name: null refused' (-not (Test-VoiceGroupName -Name $null))
Assert-Case 'color: #3b82f6' (Test-VoiceGroupColor -Color '#3b82f6')
Assert-Case 'color: upper case hex' (Test-VoiceGroupColor -Color '#ABCDEF')
Assert-Case 'color: no hash refused' (-not (Test-VoiceGroupColor -Color '3b82f6'))
Assert-Case 'color: short form refused' (-not (Test-VoiceGroupColor -Color '#fff'))
Assert-Case 'color: non hex refused' (-not (Test-VoiceGroupColor -Color '#gggggg'))
Assert-Case 'color: trailing text refused' (-not (Test-VoiceGroupColor -Color "#3b82f6`n"))

# ------------------------------------------------------------------ target resolution
$one = @(Resolve-VoiceTarget -Type headset -Id 2)
Assert-Case 'target headset: one row with name and address' ($one.Count -eq 1 -and $one[0].Name -eq 'Quest B' -and $one[0].Ip -eq '10.0.0.2' -and $one[0].Id -eq 2)
Assert-Case 'target headset: placeholder address left out' (@(Resolve-VoiceTarget -Type headset -Id 3).Count -eq 0)
Assert-Case 'target headset: unknown id is empty' (@(Resolve-VoiceTarget -Type headset -Id 99).Count -eq 0)
$all = @(Resolve-VoiceTarget -Type all)
Assert-Case 'target all: every headset with a known address' ($all.Count -eq 3 -and (($all | ForEach-Object { $_.Id }) -join ',') -eq '1,2,4')
$conn = @(Select-VoiceConnectedRows -Rows $all -IsConnected { param($id) $id -ne 2 })
Assert-Case 'announce: disconnected headset left out' ((($conn | ForEach-Object { $_.Id }) -join ',') -eq '1,4')
Assert-Case 'announce: none connected gives no row' (@(Select-VoiceConnectedRows -Rows $all -IsConnected { param($id) $false }).Count -eq 0)
Assert-Case 'announce: a failing test counts as disconnected' (@(Select-VoiceConnectedRows -Rows $all -IsConnected { param($id) throw 'x' }).Count -eq 0)
$fake = @([PSCustomObject]@{ ID = '7'; Name = 'Z'; IPAddress = '10.9.9.9' })
Assert-Case 'target all: an explicit list overrides the registry' (@(Resolve-VoiceTarget -Type all -Headsets $fake).Count -eq 1)

# ------------------------------------------------------------------ talk
$res = Start-VoicePtt -Operator 'Manu' -TargetType all
Assert-Case 'ptt start: ok when headsets answer' ($res.Ok -and $res.Path -eq 'ptt/op-manu' -and @($res.Results).Count -eq 3)
$play = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })
Assert-Case 'ptt start: one /voice/play per headset' ($play.Count -eq 3)
$b = $play[0].Body
Assert-Case 'ptt start: body carries the Companion contract' ($b.path -eq 'ptt/op-manu' -and $b.rtspPort -eq 8554 -and $b.transport -eq 'tcp' -and $b.chime -eq $true -and $b.duck -eq $true -and $b.duckLevel -eq 30 -and $b.allowCapture -eq $false -and $b.jitterMs -eq 40)
Assert-Case 'ptt start: companion timeout comes from the setting, default companion port' ($play[0].Timeout -eq 1500 -and $play[0].Port -eq 8765)
$st = Get-VoiceState
Assert-Case 'ptt state: operator session recorded with every reached headset' (@($st.Operators).Count -eq 1 -and @($st.Operators[0].HeadsetIds).Count -eq 3 -and $st.Operators[0].TargetType -eq 'all')

Reset-Fakes
$global:PTT_duck_level = 55; $global:PTT_operator_voice_in_stream = $true; $global:PTT_transport = 'udp'; $global:PTT_jitter_ms = 120
$script:failIds = @(2)
$res = Start-VoicePtt -Operator 'manu' -TargetType all
$b = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })[0].Body
Assert-Case 'ptt start: settings are forwarded' ($b.duckLevel -eq 55 -and $b.allowCapture -eq $true -and $b.transport -eq 'udp' -and $b.jitterMs -eq 120)
Assert-Case 'ptt start: partial failure is still ok and reported' ($res.Ok -and (@($res.Results | Where-Object { -not $_.ok }).Count -eq 1) -and (@($res.Results | Where-Object { -not $_.ok })[0].headsetId -eq 2))
$st = Get-VoiceState
Assert-Case 'ptt state: every attempted headset is recorded (a timed-out one may be playing)' (@($st.Operators[0].HeadsetIds).Count -eq 3 -and (@($st.Operators[0].HeadsetIds) -contains 2))

$script:calls.Clear(); $script:failIds = @()
$res = Start-VoicePtt -Operator 'manu' -TargetType headset -TargetId 1
$stops = @($script:calls | Where-Object { $_.Path -eq '/voice/stop' })
Assert-Case 'ptt switch: headsets no longer targeted are stopped' ($stops.Count -eq 2 -and (@($stops | ForEach-Object { $_.Key } | Sort-Object) -join ',') -eq '2,4' -and $stops[0].Body.path -eq 'ptt/op-manu')
Assert-Case 'ptt switch: new target recorded' ((Get-VoiceState).Operators[0].TargetType -eq 'headset')

$script:calls.Clear()
$stop = Stop-VoicePtt -Operator 'manu'
$stops = @($script:calls | Where-Object { $_.Path -eq '/voice/stop' })
Assert-Case 'ptt stop: stop sent to the headsets the start reached' ($stop.Ok -and $stops.Count -eq 1 -and $stops[0].Key -eq 1)
Assert-Case 'ptt stop: session cleared' (@((Get-VoiceState).Operators).Count -eq 0)
$script:calls.Clear()
$ns = Stop-VoicePtt -Operator 'manu'
Assert-Case 'ptt stop: with no session the stop is still sent to every headset' ($ns.Ok -and $script:calls.Count -eq 3 -and @($script:calls | Where-Object { $_.Path -eq '/voice/stop' -and $_.Body.path -eq 'ptt/op-manu' }).Count -eq 3)
$script:calls.Clear()
[void](Stop-VoicePtt -Operator 'manu' -TargetType headset -TargetId 2)
Assert-Case 'ptt stop: with no session and a target only that target is stopped' ($script:calls.Count -eq 1 -and $script:calls[0].Key -eq 2)
$script:calls.Clear()

[void](Start-VoicePtt -Operator 'manu' -TargetType all)
$script:calls.Clear(); $script:failIds = @(4); $script:failStatus = 500
$stop = Stop-VoicePtt -Operator 'manu'
Assert-Case 'ptt stop: a headset that answered an error stays recorded for a retry' ((-not $stop.Ok) -and @((Get-VoiceState).Operators[0].HeadsetIds).Count -eq 1 -and (Get-VoiceState).Operators[0].HeadsetIds[0] -eq 4)
$script:failStatus = 0
$stop2 = Stop-VoicePtt -Operator 'manu'
Assert-Case 'ptt stop: a headset that does not answer at all is dropped, the session ends' ($stop2.Ok -and @((Get-VoiceState).Operators).Count -eq 0)
Assert-Case 'stop retry ids: only an HTTP error other than 404 is retried' ((@(Get-VoiceStopRetryIds -Raw @(@{ Key = 1; Ok = $false; Status = 0 }, @{ Key = 2; Ok = $false; Status = 404 }, @{ Key = 3; Ok = $false; Status = 500 }, @{ Key = 4; Ok = $true; Status = 200 })) -join ',') -eq '3')
$script:failIds = @()
[void](Stop-VoicePtt -Operator 'manu')
Assert-Case 'ptt stop: the retry clears it' (@((Get-VoiceState).Operators).Count -eq 0)

Reset-Fakes
$script:failIds = @(2)
[void](Start-VoicePtt -Operator 'manu' -TargetType all)
Assert-Case 'ptt start: every attempted headset is recorded, also the one that did not answer' ((@((Get-VoiceState).Operators[0].HeadsetIds | Sort-Object) -join ',') -eq '1,2,4')
$script:failIds = @()

Reset-Fakes
Set-DbKeyValue -Key 'voice_state' -Value @{ epoch = 0; operators = @{ 'ptt/op-manu' = @{ operator = 'manu'; path = 'ptt/op-manu'; targetType = 'headset'; targetId = 1; targetName = 'Quest A'; headsetIds = @(1); startedAt = (Get-VoiceNowText) } }; listens = @{}; pushes = @{} }
$script:calls.Clear()
[void](Stop-VoicePtt -Operator 'manu' -TargetType headset -TargetId 2)
$stopKeys = @($script:calls | Where-Object { $_.Path -eq '/voice/stop' } | ForEach-Object { $_.Key } | Sort-Object)
Assert-Case 'ptt stop: stops the union of the recorded headsets and the requested target' (($stopKeys -join ',') -eq '1,2') ($stopKeys -join ',')
Assert-Case 'ptt stop: the session is cleared once every one answered' (@((Get-VoiceState).Operators).Count -eq 0)

Reset-Fakes
$script:failIds = @(1, 2, 4)
$res = Start-VoicePtt -Operator 'manu' -TargetType all
Assert-Case 'ptt start: nobody answers = not ok, nothing recorded' ((-not $res.Ok) -and $res.Error -and @((Get-VoiceState).Operators).Count -eq 0)
$script:failIds = @()
$script:calls.Clear()
Assert-Case 'ptt start: a target without address is an error, no request sent' ((-not (Start-VoicePtt -Operator 'manu' -TargetType headset -TargetId 3).Ok) -and $script:calls.Count -eq 0)

$global:PTT_enabled = $false
$script:calls.Clear()
$res = Start-VoicePtt -Operator 'manu' -TargetType all
Assert-Case 'ptt start: refused when PTT.enabled is false (no request sent)' ((-not $res.Ok) -and $res.Disabled -and $script:calls.Count -eq 0)
$global:PTT_enabled = $true

Reset-Fakes
[void](Start-VoicePtt -Operator 'a' -TargetType all)
[void](Start-VoicePtt -Operator 'b' -TargetType headset -TargetId 2)
Assert-Case 'state: two operators at once' (@((Get-VoiceState).Operators).Count -eq 2)
$script:calls.Clear()
$all = Stop-VoiceAll
$allStops = @($script:calls | Where-Object { $_.Path -eq '/voice/stop' })
Assert-Case 'stop all: every addressable headset gets path *' ($allStops.Count -eq 3 -and (@($allStops | Where-Object { $_.Body.path -eq '*' }).Count -eq 3))
Assert-Case 'stop all: the stop epoch was raised' ((Get-VoiceEpoch) -ge 1)
Assert-Case 'stop all: sessions cleared' (@((Get-VoiceState).Operators).Count -eq 0)

# Get-VoiceState is read only; maintenance drops an operator entry only past the safety net
# (660 s) and stops its headsets first. A 5 minute old session must survive.
Reset-Fakes
$mid = [datetime]::UtcNow.AddSeconds(-300).ToString('yyyy-MM-ddTHH:mm:ssZ')
$old = [datetime]::UtcNow.AddSeconds(-($script:VoiceOperatorSafetyNetSec + 30)).ToString('yyyy-MM-ddTHH:mm:ssZ')
Set-DbKeyValue -Key 'voice_state' -Value @{ epoch = 0; operators = @{
    'ptt/op-mid' = @{ operator = 'mid'; path = 'ptt/op-mid'; targetType = 'all'; targetId = 0; targetName = 'All'; headsetIds = @(1); startedAt = $mid }
    'ptt/op-x'   = @{ operator = 'x'; path = 'ptt/op-x'; targetType = 'all'; targetId = 0; targetName = 'All'; headsetIds = @(1, 2); startedAt = $old } }; listens = @{}; pushes = @{} }
$before = $script:kv['voice_state']
Assert-Case 'state: both sessions listed, Get-VoiceState writes nothing' (@((Get-VoiceState).Operators).Count -eq 2 -and $script:kv['voice_state'] -eq $before)
$n = Invoke-VoiceStateMaintenance
$stopsSent = @($script:calls | Where-Object { $_.Path -eq '/voice/stop' -and $_.Body.path -eq 'ptt/op-x' })
Assert-Case 'maintenance: the session past the safety net is stopped on its headsets and removed' ($n -eq 1 -and $stopsSent.Count -eq 2 -and @((Get-VoiceState).Operators).Count -eq 1 -and (Get-VoiceState).Operators[0].Operator -eq 'mid')

# Fence: an emergency stop while /voice/play is in flight undoes the start.
Reset-Fakes
$script:onPlay = { Stop-VoiceAll | Out-Null }
$script:calls.Clear()
$res = Start-VoicePtt -Operator 'manu' -TargetType headset -TargetId 1
$undo = @($script:calls | Where-Object { $_.Path -eq '/voice/stop' -and $_.Body.path -eq 'ptt/op-manu' })
Assert-Case 'fence: a start overtaken by stop-all is refused, undone and not recorded' ((-not $res.Ok) -and $undo.Count -ge 1 -and @((Get-VoiceState).Operators).Count -eq 0)
$script:onPlay = $null

# Process identity and listen claims.
$me = [System.Diagnostics.Process]::GetCurrentProcess()
$stamp = Get-VoiceProcessStamp -Process $me
Assert-Case 'process: matching name and start time is alive' (Test-VoiceProcessAlive -ProcessId $me.Id -Name $me.ProcessName -StartTicks $stamp)
Assert-Case 'process: a different start time is not the same process' (-not (Test-VoiceProcessAlive -ProcessId $me.Id -Name $me.ProcessName -StartTicks ($stamp + 6000000000)))
Assert-Case 'process: a different name is refused' (-not (Test-VoiceProcessAlive -ProcessId $me.Id -Name 'notme' -StartTicks $stamp))
$claim = @{ state = 'starting'; ownerPid = $me.Id; startedAt = (Get-VoiceNowText) }
Assert-Case 'claim: a fresh claim of a live owner is alive' (Test-VoiceListenEntryAlive -Entry $claim)
$claim2 = @{ state = 'starting'; ownerPid = 999999; startedAt = (Get-VoiceNowText) }
Assert-Case 'claim: a claim of a dead owner is stale' (-not (Test-VoiceListenEntryAlive -Entry $claim2))
$claim3 = @{ state = 'starting'; ownerPid = $me.Id; startedAt = ([datetime]::UtcNow.AddSeconds(-($script:VoiceListenClaimSec + 5)).ToString('yyyy-MM-ddTHH:mm:ssZ')) }
Assert-Case 'claim: an old claim is stale' (-not (Test-VoiceListenEntryAlive -Entry $claim3))
# ------------------------------------------------------------------ one path per page, unique operator names
Reset-Fakes
Assert-Case 'talk path: the page id is added to the operator path' ((ConvertTo-VoiceTalkPath -Operator 'Manu D.' -VoiceId 'k3x9ab') -eq 'ptt/op-manu-d-k3x9ab')
Assert-Case 'talk path: no or a bad page id gives the operator path' ((ConvertTo-VoiceTalkPath -Operator 'Manu') -eq 'ptt/op-manu' -and (ConvertTo-VoiceTalkPath -Operator 'Manu' -VoiceId '../x') -eq 'ptt/op-manu')
$n1 = Register-VoiceOperatorName -DeviceId 'device0001'
Assert-Case 'names: a device without a name gets one of the list, without a number' ($n1.Ok -and $script:VoiceOperatorNames -contains $n1.Name -and -not $n1.InUse)
$again = Register-VoiceOperatorName -DeviceId 'device0001' -Name $n1.Name
Assert-Case 'names: a device keeps its own name' ($again.Name -eq $n1.Name -and -not $again.InUse)
$all = @($n1.Name); 2..$script:VoiceOperatorNames.Count | ForEach-Object { $all += (Register-VoiceOperatorName -DeviceId ('device{0:D4}' -f $_)).Name }
Assert-Case 'names: no name is given twice while one is free' (@($all | Sort-Object -Unique).Count -eq $script:VoiceOperatorNames.Count)
$over = Register-VoiceOperatorName -DeviceId 'device9999'
Assert-Case 'names: when all are taken one is shared, and it says so' ($script:VoiceOperatorNames -contains $over.Name -and $over.InUse)
$typed = Register-VoiceOperatorName -DeviceId 'device9998' -Name $n1.Name
Assert-Case 'names: a typed name is accepted, with a warning when another device uses it' ($typed.Name -eq $n1.Name -and $typed.InUse)
Reset-Fakes
Assert-Case 'names: the number of an old drawn name goes away' ((Register-VoiceOperatorName -DeviceId 'device0001' -Name 'Voice From Above 26').Name -eq 'Voice From Above')
$clash = Register-VoiceOperatorName -DeviceId 'device0002' -Name 'Voice From Above 31'
Assert-Case 'names: two old names with the same base do not end up equal' ($clash.Name -ne 'Voice From Above' -and $script:VoiceOperatorNames -contains $clash.Name)
Assert-Case 'names: a typed name with a number is left alone' ((Register-VoiceOperatorName -DeviceId 'device0003' -Name 'Table 12').Name -eq 'Table 12')
Assert-Case 'names: the dice never gives the same name back' (@(1..20 | ForEach-Object { (Register-VoiceOperatorName -DeviceId 'device0004' -Not 'Zeus').Name } | Where-Object { $_ -eq 'Zeus' }).Count -eq 0)

# ------------------------------------------------------------------ random operator names in the database (voice_operator_names)
# An in-memory table stands for the database: the same answers as the SQL of modules\db\queries\voice_operator_names.*.
$script:opTable = New-Object System.Collections.Generic.List[string]
$savedDbQuery = ${function:Invoke-DbQuery}
$savedDbNonQuery = ${function:Invoke-DbNonQuery}
function Invoke-DbQuery { param([string]$Name, [hashtable]$Parameters)
    if ($Name -eq 'voice_operator_names.list') { return @($script:opTable | ForEach-Object { [PSCustomObject]@{ name = $_ } }) }
    return @() }
function Invoke-DbNonQuery { param([string]$Name, [hashtable]$Parameters)
    switch ($Name) {
        'voice_operator_names.insert' { if (@($script:opTable | Where-Object { $_ -eq $Parameters.name }).Count) { return 0 }; $script:opTable.Add($Parameters.name); return 1 }
        'voice_operator_names.delete' { $hit = @($script:opTable | Where-Object { $_ -eq $Parameters.name }); foreach ($h in $hit) { [void]$script:opTable.Remove($h) }; return $hit.Count }
        'voice_operator_names.clear'  { $n = $script:opTable.Count; $script:opTable.Clear(); return $n }
    }
    return 0 }
$seedSql = [System.IO.File]::ReadAllText((Join-Path $root 'modules\db\schema\015_voice_operator_names.sql'))
$seeded = @([regex]::Matches($seedSql, "\('((?:[^']|'')+)'\)") | ForEach-Object { $_.Groups[1].Value -replace "''", "'" })
Assert-Case 'names db: migration 015 seeds exactly the built-in list, in order' (($seeded -join '|') -ceq ($script:VoiceOperatorNames -join '|'))
Assert-Case 'names db: an empty table gives the built-in list' ((Get-VoiceRandomNames -Detailed).Default -and @(Get-VoiceRandomNames).Count -eq $script:VoiceOperatorNames.Count)
$a1 = Add-VoiceRandomName -Name '  Galactus  '
Assert-Case 'names db: adding to an empty table keeps the built-in names and adds the new one, trimmed' ($a1.Ok -and $a1.Name -ceq 'Galactus' -and $script:opTable.Count -eq ($script:VoiceOperatorNames.Count + 1) -and -not (Get-VoiceRandomNames -Detailed).Default)
Assert-Case 'names db: a duplicate in another case is refused' (-not (Add-VoiceRandomName -Name 'GALACTUS').Ok -and -not (Add-VoiceRandomName -Name 'zeus').Ok)
Assert-Case 'names db: empty, too long and HTML-like names are refused' (-not (Add-VoiceRandomName -Name '   ').Ok -and -not (Add-VoiceRandomName -Name ('x' * 33)).Ok -and (Add-VoiceRandomName -Name ('y' * 32)).Ok -and -not (Add-VoiceRandomName -Name '<b>Boss</b>').Ok -and -not (Add-VoiceRandomName -Name 'Tom & Jerry').Ok -and -not (Add-VoiceRandomName -Name ("Bad" + [char]7)).Ok)
Assert-Case 'names db: a name is removed in any case, an unknown one is refused' ((Remove-VoiceRandomName -Name 'galactus').Ok -and -not ($script:opTable -contains 'Galactus') -and -not (Remove-VoiceRandomName -Name 'Nobody Here').Ok)
$script:opTable.Clear(); $script:opTable.Add('Solo Name'); $script:opTable.Add('Duo Name')
Assert-Case 'names db: the dice draws from the table only' (@(1..15 | ForEach-Object { (Register-VoiceOperatorName -DeviceId ('dbdice{0:D4}' -f $_)).Name } | Where-Object { $_ -notin @('Solo Name', 'Duo Name') }).Count -eq 0)
Assert-Case 'names db: the dice never gives back the name to replace, also with two names' (@(1..10 | ForEach-Object { (Register-VoiceOperatorName -DeviceId 'dbdice9999' -Not 'Solo Name').Name } | Where-Object { $_ -ne 'Duo Name' }).Count -eq 0)
Assert-Case 'names db: a removed name stays with the device that uses it' ((Remove-VoiceRandomName -Name 'Duo Name').Ok -and (Register-VoiceOperatorName -DeviceId 'dbdice9999' -Name 'Duo Name').Name -ceq 'Duo Name')
Assert-Case 'names db: the last name cannot be removed' (-not (Remove-VoiceRandomName -Name 'Solo Name').Ok -and $script:opTable.Count -eq 1)
$rs = Reset-VoiceRandomNames
Assert-Case 'names db: restore puts the built-in list back and drops the added names' ($rs.Ok -and $rs.Count -eq $script:VoiceOperatorNames.Count -and (($script:opTable -join '|') -ceq ($script:VoiceOperatorNames -join '|')))
Set-Item -Path function:Invoke-DbQuery -Value $savedDbQuery
if ($savedDbNonQuery) { Set-Item -Path function:Invoke-DbNonQuery -Value $savedDbNonQuery } else { Remove-Item -Path function:Invoke-DbNonQuery -ErrorAction SilentlyContinue }

# ------------------------------------------------------------------ loop guard (needs node, skipped without it)
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
    $guardOut = & $node.Source (Join-Path $root 'scripts\Test-VoiceGuard.js') (Join-Path $root 'website\assets\voice_guard.js')
    foreach ($line in @($guardOut)) { if ($line -match '^(OK|KO) (.+)$') { Assert-Case ('loop guard: ' + $Matches[2]) ($Matches[1] -eq 'OK') } }
    Assert-Case 'loop guard: the simulation ran' (@($guardOut | Where-Object { $_ -match '^(OK|KO) ' }).Count -ge 5)
}

# ------------------------------------------------------------------ Talk page texts
$savedMsg = $global:msg
$global:msg = $null
Assert-Case 'talk texts: no translations loaded gives an empty map' (@((Get-VoiceTalkTexts).Keys).Count -eq 0)
$global:msg = @{ Voice = @{ Disabled = 'x'; Talk = @{ Title = 'Talk'; PttAll = 'All'; Empty = ''; Nested = @{ A = 'b' } } } }
$tt = Get-VoiceTalkTexts
Assert-Case 'talk texts: the Voice.Talk group is returned flat' ($tt['Title'] -eq 'Talk' -and $tt['PttAll'] -eq 'All')
Assert-Case 'talk texts: empty values and sub-groups are left out, other Voice keys are not leaked' ((-not $tt.Contains('Empty')) -and (-not $tt.Contains('Nested')) -and (-not $tt.Contains('Disabled')) -and $tt.Count -eq 2)
$global:msg = [PSCustomObject]@{ Voice = [PSCustomObject]@{ Talk = [PSCustomObject]@{ Title = 'Parle' } } }
Assert-Case 'talk texts: works on an object tree too' ((Get-VoiceTalkTexts)['Title'] -eq 'Parle')
$global:msg = $savedMsg
$tjson = ConvertTo-Json -InputObject @{ texts = (Get-VoiceTalkTexts) } -Depth 4 -Compress
Assert-Case 'talk texts: serialises as a JSON object even when empty' ($tjson -match '"texts":\{')

# ------------------------------------------------------------------ Talk page files (static)
$talkHtmlPath = Join-Path $root 'website\vrhm_talk.html'
$talkJsPath   = Join-Path $root 'website\assets\vrhm_talk.js'
$voiceJsPath  = Join-Path $root 'website\assets\voice_client.js'
$guardJsPath  = Join-Path $root 'website\assets\voice_guard.js'
Assert-Case 'talk page: html, script and nav entry exist' ((Test-Path -LiteralPath $talkHtmlPath) -and (Test-Path -LiteralPath $talkJsPath) -and ((Get-Content -LiteralPath (Join-Path $root 'website\assets\topbar.js') -Raw -Encoding UTF8) -match 'href="/vrhm_talk\.html"'))
if ((Test-Path -LiteralPath $talkHtmlPath) -and (Test-Path -LiteralPath $talkJsPath)) {
    $talkHtml = Get-Content -LiteralPath $talkHtmlPath -Raw -Encoding UTF8
    $talkJs   = (Get-Content -LiteralPath $talkJsPath -Raw -Encoding UTF8) + (Get-Content -LiteralPath $voiceJsPath -Raw -Encoding UTF8)
    $enBlock  = [regex]::Match($talkJs, '(?s)var EN = \{(.*?)\n  \};').Groups[1].Value
    $enKeys   = @([regex]::Matches($enBlock, '(?m)^\s{4}(\w+):') | ForEach-Object { $_.Groups[1].Value })
    $used     = @([regex]::Matches($talkJs, "\bt\('(\w+)'") | ForEach-Object { $_.Groups[1].Value }) +
                @([regex]::Matches($talkJs, "\bt\(mine \? '(\w+)' : '(\w+)'") | ForEach-Object { $_.Groups[1].Value; $_.Groups[2].Value }) +
                @([regex]::Matches($talkJs, "t\(mine \? '(\w+)' : '(\w+)'") | ForEach-Object { $_.Groups[1].Value; $_.Groups[2].Value }) +
                @([regex]::Matches($talkHtml, 'data-t="(\w+)"') | ForEach-Object { $_.Groups[1].Value })
    $missingKeys = @($used | Sort-Object -Unique | Where-Object { $enKeys -notcontains $_ })
    Assert-Case 'talk page: every text key used has an English default' ($enKeys.Count -gt 30 -and $missingKeys.Count -eq 0) ($missingKeys -join ',')
    Assert-Case 'talk page: no duplicate English key' (@($enKeys | Group-Object | Where-Object { $_.Count -gt 1 }).Count -eq 0)
    $bytes = [System.IO.File]::ReadAllBytes($talkJsPath) + [System.IO.File]::ReadAllBytes($voiceJsPath) + [System.IO.File]::ReadAllBytes($guardJsPath) + [System.IO.File]::ReadAllBytes($talkHtmlPath)
    Assert-Case 'talk page: ASCII only, no BOM' (@($bytes | Where-Object { $_ -gt 127 }).Count -eq 0)
    Assert-Case 'talk page: the microphone is closed when a talk ends and never gets automatic gain' ($talkJs -match '(?s)function endLocal\(\).*?micClose\(\)' -and $talkJs.Contains('autoGainControl: false') -and $talkJs.Contains('stopStream(mic.stream)'))
    Assert-Case 'talk page: a held talk button keeps talking when the finger slides off it (no touch pan, pointer capture)' ($talkHtml -match '\.ptt \{ touch-action: none;' -and $talkJs.Contains('btn.setPointerCapture(e.pointerId)') -and -not $talkJs.Contains("addEventListener('pointerleave'"))
    Assert-Case 'talk page: the voice goes through the loop guard' ($talkJs.Contains("'voice-guard'") -and $talkHtml -match '(?s)voice_client\.js.*vrhm_talk\.js')
    Assert-Case 'talk page: the Listen of a headset row press ends with the press, also after a quick new press' ($talkJs -match '(?s)function privateDown\(.*?privOwned\[target\.id\]' -and $talkJs -match '(?s)function privateListenEnd\(.*?if \(!privOwned\[id\] \|\| \(priv && priv\.id === id\)\) return;.*?delete privOwned\[id\];\s+listenStop\(id\);' -and $talkJs -match '(?s)function listenStop\(hid\) \{\s+listenStopLocal\(hid\);\s+api\(''POST'', ''/api/voice/listen'', \{ headsetId: hid, on: false, ifUnused: true \}')
    Assert-Case 'talk page: a key or a lost focus releases a row press and an announcement still chiming like a button release' ($talkJs -match '(?s)function releaseHeld\(\).*?pttUp\(k, ''key''\).*?annPending = null.*?privateUp\(' -and $talkJs -match "(?s)addEventListener\('blur', function \(\) \{\s+releaseHeld\(\);" -and $talkJs.Contains('if (tg) pttUp(tg, ''key'');'))
    Assert-Case 'talk page: a Stream Deck announcement keeps its lease while the sound plays' ($talkJs.Contains('if (remoteHeld() || remotePending()) {') -and $talkJs.Contains('var mine = (remoteHeld() || remotePending()) && cmd.holdId === remote.holdId;'))
    Assert-Case 'talk page: no hardcoded port or CDN' ($talkJs -notmatch ':(8889|8554|8888)\b' -and ($talkJs + $talkHtml) -notmatch 'https?://(cdn|unpkg|cdnjs|fonts\.)')
    Assert-Case 'talk page: uses the Voice API routes it needs' (@('/api/voice/ptt/start', '/api/voice/ptt/stop', '/api/voice/stop-all', '/api/voice/listen', '/api/voice/state', '/api/voice/config', '/api/voice/groups', '/api/voice/groups/member', '/api/voice/groups/delete') | Where-Object { $talkJs.Contains("'$_") } | Measure-Object | ForEach-Object { $_.Count -eq 9 })
}

# ------------------------------------------------------------------ remote push to talk (Stream Deck)
Reset-Fakes
$H1 = 'hold-aaaa-0001'; $H2 = 'hold-bbbb-0002'
$r1 = Send-VoiceRemotePtt -Operator 'Manu D.' -Action down -HoldId $H1 -TargetType group -TargetId 2
Assert-Case 'remote: a key down is queued' ($r1.Ok -and -not $r1.Disabled -and $r1.Seq -gt 0 -and $r1.Path -eq 'ptt/op-manu-d')
Assert-Case 'remote: a queued command moves the voice_remote counter (the Talk pages read their queue on it, not on app_kv)' ([int]$script:dbNonQueries['voice_remote.touch'] -ge 1)
$talkJs = [System.IO.File]::ReadAllText((Join-Path $root 'website\assets\vrhm_talk.js'))
Assert-Case 'remote: the Talk page reads its queue on the voice_remote counter, not on every app_kv change' ($talkJs -match "subscribe\('voice_remote', remoteNudge\)" -and $talkJs -notmatch "subscribe\('app_kv', remoteNudge\)")
Assert-Case 'remote: migration 016 adds the voice_remote counter' ([System.IO.File]::ReadAllText((Join-Path $root 'modules\db\schema\016_voice_remote_counter.sql')) -match "INSERT OR IGNORE INTO db_versions\(name\) VALUES \('voice_remote'\)")
$q1 = Get-VoiceRemotePtt -Operator 'manu-d'
Assert-Case 'remote: the operator name is matched through its path, the holdId is kept' ($q1.Ok -and @($q1.Commands).Count -eq 1 -and $q1.Commands[0].Action -eq 'down' -and $q1.Commands[0].HoldId -eq $H1 -and $q1.Commands[0].TargetType -eq 'group' -and $q1.Commands[0].TargetId -eq 2 -and $q1.Seq -eq $r1.Seq)
Assert-Case 'remote: another operator does not see it' (@((Get-VoiceRemotePtt -Operator 'someone').Commands).Count -eq 0)
$r2 = Send-VoiceRemotePtt -Operator 'Manu D.' -Action up -HoldId $H1
Assert-Case 'remote: a key up is queued after it, with a higher sequence' ($r2.Ok -and $r2.Seq -gt $r1.Seq)
$q2 = Get-VoiceRemotePtt -Operator 'Manu D.'
Assert-Case 'remote: commands come oldest first, up without target defaults to all' (@($q2.Commands).Count -eq 2 -and $q2.Commands[0].Action -eq 'down' -and $q2.Commands[1].Action -eq 'up' -and $q2.Commands[1].HoldId -eq $H1 -and $q2.Commands[1].TargetType -eq 'all')
Assert-Case 'remote: -AfterSeq returns only newer commands' (@((Get-VoiceRemotePtt -Operator 'Manu D.' -AfterSeq $r1.Seq).Commands).Count -eq 1 -and @((Get-VoiceRemotePtt -Operator 'Manu D.' -AfterSeq $r2.Seq).Commands).Count -eq 0)
Assert-Case 'remote: commands carry their age in ms' ($q2.Commands[0].AgeMs -ge 0 -and $q2.Commands[0].AgeMs -lt 60000)
$bad = Send-VoiceRemotePtt -Operator '   ' -Action down -HoldId $H1 -TargetType all
Assert-Case 'remote: an empty operator is refused and nothing is queued' ((-not $bad.Ok) -and $bad.Error -and (Get-VoiceRemotePtt -Operator 'operator').Commands.Count -eq 0)
foreach ($badHold in '', 'short', ('x' * 65), 'has space 123456') {
    $bh = Send-VoiceRemotePtt -Operator 'Manu D.' -Action hold -HoldId $badHold
    Assert-Case ("remote: holdId '{0}' is refused" -f $badHold) (-not $bh.Ok)
}
Assert-Case 'remote: refused commands queued nothing' (@((Get-VoiceRemotePtt -Operator 'Manu D.').Commands).Count -eq 2)

# heartbeat: one entry per holdId, replaced by the next one
Reset-Fakes
[void](Send-VoiceRemotePtt -Operator 'Hb' -Action down -HoldId $H1 -TargetType all)
$hb1 = Send-VoiceRemotePtt -Operator 'Hb' -Action hold -HoldId $H1
$hb2 = Send-VoiceRemotePtt -Operator 'Hb' -Action hold -HoldId $H1
[void](Send-VoiceRemotePtt -Operator 'Hb' -Action hold -HoldId $H2)
$hq = @((Get-VoiceRemotePtt -Operator 'Hb').Commands)
Assert-Case 'remote: a heartbeat replaces the previous one of the same holdId' (@($hq | Where-Object { $_.Action -eq 'hold' -and $_.HoldId -eq $H1 }).Count -eq 1 -and @($hq | Where-Object { $_.Action -eq 'hold' -and $_.HoldId -eq $H2 }).Count -eq 1 -and $hb2.Seq -gt $hb1.Seq)
Assert-Case 'remote: the heartbeat does not remove the key down' (@($hq | Where-Object { $_.Action -eq 'down' }).Count -eq 1)

# disabled
$global:PTT_enabled = $false
$dis = Send-VoiceRemotePtt -Operator 'Dis' -Action down -HoldId $H1 -TargetType all
$disHold = Send-VoiceRemotePtt -Operator 'Dis' -Action hold -HoldId $H1
$disUp = Send-VoiceRemotePtt -Operator 'Dis' -Action up -HoldId $H1
Remove-Variable -Name PTT_enabled -Scope Global -ErrorAction SilentlyContinue
Assert-Case 'remote: a key down is refused while push to talk is disabled' ((-not $dis.Ok) -and $dis.Disabled)
Assert-Case 'remote: heartbeat and key up are always queued, even when disabled' ($disHold.Ok -and $disUp.Ok -and @((Get-VoiceRemotePtt -Operator 'Dis').Commands).Count -eq 2)

# per operator cap: heartbeats go first, an up is evicted last
Reset-Fakes
$keep = $script:VoiceRemoteKeep
[void](Send-VoiceRemotePtt -Operator 'Cap' -Action up -HoldId $H1)
1..($keep + 10) | ForEach-Object { [void](Send-VoiceRemotePtt -Operator 'Cap' -Action hold -HoldId ('hold-cap-{0:D4}' -f $_)) }
[void](Send-VoiceRemotePtt -Operator 'Other' -Action up -HoldId $H2)
$cap = @((Get-VoiceRemotePtt -Operator 'Cap').Commands)
Assert-Case 'remote: the queue is capped per operator path' ($cap.Count -eq $keep)
Assert-Case 'remote: an unread up survives a flood of heartbeats' (@($cap | Where-Object { $_.Action -eq 'up' -and $_.HoldId -eq $H1 }).Count -eq 1)
Assert-Case 'remote: the newest heartbeat is kept, the oldest evicted' (@($cap | Where-Object { $_.HoldId -eq ('hold-cap-{0:D4}' -f ($keep + 10)) }).Count -eq 1 -and @($cap | Where-Object { $_.HoldId -eq 'hold-cap-0001' }).Count -eq 0)
Assert-Case 'remote: another operator is not affected by the cap' (@((Get-VoiceRemotePtt -Operator 'Other').Commands).Count -eq 1)
1..($keep + 5) | ForEach-Object { [void](Send-VoiceRemotePtt -Operator 'Cap' -Action down -HoldId ('hold-dwn-{0:D4}' -f $_) -TargetType all) }
$cap2 = @((Get-VoiceRemotePtt -Operator 'Cap').Commands)
Assert-Case 'remote: key downs are evicted before an up' ($cap2.Count -eq $keep -and @($cap2 | Where-Object { $_.Action -eq 'up' }).Count -eq 1)
$seqs = @($cap2 | ForEach-Object { $_.Seq })
Assert-Case 'remote: sequences strictly increase even within one millisecond' ((@($seqs | Sort-Object -Unique).Count -eq $seqs.Count) -and (($seqs -join ',') -eq ((@($seqs | Sort-Object)) -join ',')))

# old commands, empty document, read error
Reset-Fakes
$oldMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - (($script:VoiceRemoteMaxAgeSec + 5) * 1000)
$script:kv[$script:VoiceRemoteKey] = (ConvertTo-Json -InputObject @{ seq = ($oldMs + 99999999); cmds = @(@{ seq = $oldMs; path = 'ptt/op-old'; action = 'down'; holdId = $H1; targetType = 'all'; targetId = 0; atMs = $oldMs }) } -Depth 6 -Compress)
$fresh = Send-VoiceRemotePtt -Operator 'Old' -Action down -HoldId $H2 -TargetType all
Assert-Case 'remote: a command older than the maximum age is dropped on the next write' (@((Get-DbKeyValue -Key $script:VoiceRemoteKey).cmds).Count -eq 1)
Assert-Case 'remote: the sequence never goes back below the stored one' ($fresh.Seq -gt ($oldMs + 99999999))
Reset-Fakes
$empty = Get-VoiceRemotePtt -Operator 'x'
Assert-Case 'remote: no stored document reads as an empty queue' ($empty.Ok -and $empty.Seq -eq 0 -and @($empty.Commands).Count -eq 0 -and @($empty.Pages).Count -eq 0)
$origGet = ${function:Get-DbKeyValue}
function Get-DbKeyValue { param([string]$Key, $Default = $null) throw 'database unavailable' }
$errRead = Get-VoiceRemotePtt -Operator 'x'
$errSend = Send-VoiceRemotePtt -Operator 'x' -Action up -HoldId $H1
${function:Get-DbKeyValue} = $origGet
Assert-Case 'remote: a read error is reported as not ok, not as an empty queue' ((-not $errRead.Ok) -and $errRead.Error -and (-not $errSend.Ok))

# pages: the oldest live page of an operator is the owner
Reset-Fakes
$pa = Get-VoiceRemotePtt -Operator 'Manu' -PageId 'aaa111'
Assert-Case 'remote pages: the first page registers itself' ($pa.Ok -and @($pa.Pages).Count -eq 1 -and $pa.Pages[0] -eq 'aaa111')
$before = $script:kv[$script:VoiceRemoteKey]
[void](Get-VoiceRemotePtt -Operator 'manu' -PageId 'aaa111')
Assert-Case 'remote pages: a page seen less than 4 s ago is not written again' ($script:kv[$script:VoiceRemoteKey] -eq $before)
$pb = Get-VoiceRemotePtt -Operator 'MANU' -PageId 'bbb222'
Assert-Case 'remote pages: two pages are listed oldest first' (@($pb.Pages).Count -eq 2 -and $pb.Pages[0] -eq 'aaa111' -and $pb.Pages[1] -eq 'bbb222')
Assert-Case 'remote pages: another operator has its own pages' (@((Get-VoiceRemotePtt -Operator 'zed' -PageId 'ccc333').Pages).Count -eq 1)
Assert-Case 'remote pages: a bad page id is not registered' (@((Get-VoiceRemotePtt -Operator 'manu' -PageId 'bad id!').Pages).Count -eq 2)
[void](Send-VoiceRemotePtt -Operator 'manu' -Action up -HoldId $H1)
Assert-Case 'remote pages: a command write keeps the pages' (@((Get-VoiceRemotePtt -Operator 'manu').Pages).Count -eq 2)
$stale = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - (($script:VoiceRemotePageTtlSec + 5) * 1000)
$doc = $script:kv[$script:VoiceRemoteKey] | ConvertFrom-Json
$docH = @{ seq = [long]$doc.seq; cmds = @($doc.cmds); pages = @{ 'ptt/op-manu' = @{ aaa111 = $stale; bbb222 = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() } } }
$script:kv[$script:VoiceRemoteKey] = (ConvertTo-Json -InputObject $docH -Depth 6 -Compress)
$pc = Get-VoiceRemotePtt -Operator 'manu'
Assert-Case 'remote pages: a page not seen for 10 s drops out, the next one becomes owner' (@($pc.Pages).Count -eq 1 -and $pc.Pages[0] -eq 'bbb222')

# Static checks of the remote routes, their lane and the frontends that use them.
$routesText = Get-Content -LiteralPath (Join-Path $root 'modules\Pode_WebServer\routes\routes_voice.ps1') -Raw -Encoding UTF8
$webRoutes  = Get-Content -LiteralPath (Join-Path $root 'modules\Pode_WebServer\web_routes.ps1') -Raw -Encoding UTF8
foreach ($fn in 'Invoke-RouteVoiceRemotePttPost', 'Invoke-RouteVoiceRemotePttGet') {
    $m = [regex]::Match($routesText, "(?s)function $fn \{.*?\n\}\r?\n")
    Assert-Case "remote route: $fn exists and closes its response in finally" ($m.Success -and $m.Value -match '(?s)finally \{\s*Close-HttpResponse -Response \$response')
    Assert-Case "remote route: $fn is registered" ($webRoutes.Contains("'$fn'"))
}
Assert-Case 'remote route: POST validates the holdId and the GET passes the page id and answers 500 on a read error' ($routesText.Contains("`$holdId -notmatch") -and $routesText.Contains("-PageId ([string]`$request.QueryString['pageId'])") -and $routesText.Contains('queue unreadable'))
Assert-Case 'remote route: POST and GET are registered on one path' ($webRoutes -match "'POST',\s+'/api/voice/remote-ptt'" -and $webRoutes -match "'GET',\s+'/api/voice/remote-ptt'")
Assert-Case 'remote route: it runs in the priority lane' ($webRoutes -match "(?s)PriorityRoutes = @\{.*?'/api/voice/remote-ptt'\s*=\s*\`$true")
if (Test-Path -LiteralPath (Join-Path $root 'website\assets\vrhm_talk.js')) {
    $tjs = Get-Content -LiteralPath (Join-Path $root 'website\assets\vrhm_talk.js') -Raw -Encoding UTF8
    Assert-Case 'talk page: reads the remote queue, subscribes to the app_kv counter and keeps its guards' ($tjs.Contains("/api/voice/remote-ptt") -and $tjs.Contains("subscribe('app_kv'") -and $tjs.Contains("talk.source !== 'remote'") -and $tjs.Contains('remoteGuard') -and $tjs.Contains('maxTalkSec'))
    Assert-Case 'talk page: lease, link-lost and nudge constants are named' ($tjs -match 'REMOTE_LEASE_MS = 5000' -and $tjs -match 'REMOTE_LINK_LOST_MS = 7000' -and $tjs -match 'REMOTE_NUDGE_MIN_MS = 250')
    Assert-Case 'talk page: a remote talk is stopped by the matching holdId only, heartbeats renew the lease' ($tjs.Contains('cmd.holdId === remote.holdId') -and $tjs.Contains("cmd.action === 'hold'") -and $tjs.Contains('remote.beatAt'))
    Assert-Case 'talk page: the lease guard runs from a Worker timer and the page id / owner rule is present' ($tjs.Contains('new Worker(') -and $tjs.Contains('remoteIsOwner') -and $tjs.Contains('pageId') -and $tjs.Contains('ban-dup'))
    Assert-Case 'talk page: the operator name field is frozen while talking' ($tjs.Contains('nameLock'))
    Assert-Case 'talk page: loads the shared live event stream and has the duplicate-page banner' ((Get-Content -LiteralPath (Join-Path $root 'website\vrhm_talk.html') -Raw -Encoding UTF8) -match '(?s)assets/live_events\.js.*id="ban-dup"')
}
$sdDir = Join-Path $root 'StreamDeck\vrhm-plugin'
if (Test-Path -LiteralPath $sdDir) {
    $manifest = Get-Content -LiteralPath (Join-Path $sdDir 'com.lyonesport.vrhm.sdPlugin\manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $pttAction = @($manifest.Actions | Where-Object { $_.UUID -eq 'com.lyonesport.vrhm.ptt' })
    Assert-Case 'stream deck: the Push to talk action is in the manifest with its inspector and images' ($pttAction.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $sdDir ('com.lyonesport.vrhm.sdPlugin\' + $pttAction[0].PropertyInspectorPath))) -and (Test-Path -LiteralPath (Join-Path $sdDir 'com.lyonesport.vrhm.sdPlugin\imgs\actions\ptt\key.png')) -and (Test-Path -LiteralPath (Join-Path $sdDir 'com.lyonesport.vrhm.sdPlugin\imgs\actions\ptt\icon@2x.png')))
    $pttTs = Get-Content -LiteralPath (Join-Path $sdDir 'src\actions\ptt.ts') -Raw -Encoding UTF8
    $pluginTs = Get-Content -LiteralPath (Join-Path $sdDir 'src\plugin.ts') -Raw -Encoding UTF8
    Assert-Case 'stream deck: the action is registered and sends key down / up to the remote route' ($pluginTs.Contains('new PttAction()') -and $pttTs.Contains('/api/voice/remote-ptt') -and $pttTs.Contains('onKeyDown') -and $pttTs.Contains('onKeyUp') -and $pttTs.Contains('fetchVoiceState'))
    Assert-Case 'stream deck: each press is a lease (holdId, heartbeat, up with the stored cfg)' ($pttTs.Contains('randomUUID()') -and $pttTs.Contains('startBeat') -and $pttTs.Contains('BEAT_MS = 1500') -and $pttTs -match '(?s)private endHold.*?this\.sendUp\(id, c, holdId\)')
    Assert-Case 'stream deck: the key up never depends on the key down result' ($pttTs -match '(?s)async onKeyUp.*?this\.endHold\(id, l\)')
    Assert-Case 'stream deck: a key that disappears while held releases the talk, up retries back off to 2 s for 30 s' ($pttTs -match '(?s)disappeared\(id: string\).*?this\.endHold\(id, l\)' -and $pttTs.Contains('UP_RETRY_MAX_MS = 2000') -and $pttTs.Contains('UP_RETRY_TOTAL_MS = 30000'))
}
# ------------------------------------------------------------------ device list parsing
$newStyle = @'
[dshow @ 000001] "Integrated Camera" (video)
[dshow @ 000001]   Alternative name "@device_pnp_x"
[dshow @ 000001] "Microphone (Realtek Audio)" (audio)
[dshow @ 000001]   Alternative name "@device_cm_{x}"
[dshow @ 000001] "Headset (USB Audio)" (audio)
'@
$names = @(ConvertFrom-VoiceDeviceList -Text $newStyle)
Assert-Case 'devices: new ffmpeg style lists audio devices only' ($names.Count -eq 2 -and $names[0] -eq 'Microphone (Realtek Audio)' -and $names[1] -eq 'Headset (USB Audio)')
$oldStyle = @'
[dshow @ 000001] DirectShow video devices
[dshow @ 000001]  "Integrated Camera"
[dshow @ 000001] DirectShow audio devices
[dshow @ 000001]  "Mic One"
[dshow @ 000001]     Alternative name "@device_cm_{y}"
[dshow @ 000001]  "Mic Two"
'@
$names = @(ConvertFrom-VoiceDeviceList -Text $oldStyle)
Assert-Case 'devices: old ffmpeg style lists the audio section only' ($names.Count -eq 2 -and $names[0] -eq 'Mic One' -and $names[1] -eq 'Mic Two')
Assert-Case 'devices: empty text gives no device' (@(ConvertFrom-VoiceDeviceList -Text '').Count -eq 0)

# ------------------------------------------------------------------ delivery feedback
$playing = [PSCustomObject]@{ path = 'ptt/op-x'; state = 'PLAYING'; packets = 100; lastPacketAgoMs = 20; levelDb = -18.0 }
Assert-Case 'delivery: playing, fresh packets, loud -> heard' ((Get-VoiceDeliveryStatus -Session $playing) -eq 'heard')
$quiet = [PSCustomObject]@{ path = 'ptt/op-x'; state = 'PLAYING'; packets = 100; lastPacketAgoMs = 20; levelDb = -90.0 }
Assert-Case 'delivery: playing but near silence -> silent' ((Get-VoiceDeliveryStatus -Session $quiet) -eq 'silent')
$old = [PSCustomObject]@{ path = 'ptt/op-x'; state = 'PLAYING'; packets = 100; lastPacketAgoMs = 20 }
Assert-Case 'delivery: Companion without a level (older than 1.5.1) -> heard' ((Get-VoiceDeliveryStatus -Session $old) -eq 'heard')
$stale = [PSCustomObject]@{ path = 'ptt/op-x'; state = 'PLAYING'; packets = 100; lastPacketAgoMs = 5000; levelDb = -18.0 }
Assert-Case 'delivery: last packet too old -> waiting' ((Get-VoiceDeliveryStatus -Session $stale) -eq 'waiting')
Assert-Case 'delivery: waiting for stream -> waiting' ((Get-VoiceDeliveryStatus -Session ([PSCustomObject]@{ state = 'WAITING_FOR_STREAM' })) -eq 'waiting')
Assert-Case 'delivery: session error -> error' ((Get-VoiceDeliveryStatus -Session ([PSCustomObject]@{ state = 'ERROR' })) -eq 'error')
Assert-Case 'delivery: no session for the path -> idle' ((Get-VoiceDeliveryStatus -Session $null) -eq 'idle')
Assert-Case 'delivery: HTTP 404 -> novoice' ((Get-VoiceDeliveryStatus -Session $null -Status 404 -ErrorText 'x') -eq 'novoice')
Assert-Case 'delivery: no answer -> unreachable' ((Get-VoiceDeliveryStatus -Session $null -Status 0 -ErrorText 'timeout') -eq 'unreachable')
Assert-Case 'companion error: 404 becomes the update-the-Companion text' ((ConvertTo-VoiceCompanionError -Raw @{ Ok = $false; Status = 404; Error = 'HTTP 404' }) -match 'Companion')
Assert-Case 'companion error: other errors unchanged' ((ConvertTo-VoiceCompanionError -Raw @{ Ok = $false; Status = 0; Error = 'timeout' }) -eq 'timeout')
Assert-Case 'companion error: success gives empty text' ((ConvertTo-VoiceCompanionError -Raw @{ Ok = $true; Status = 200; Error = '' }) -eq '')
$sr = @(@{ headsetId = 1; name = 'A'; ok = $false; error = 'update the Companion' }, @{ headsetId = 2; name = 'B'; ok = $false; error = 'update the Companion' })
Assert-Case 'start error: one reason for all is shown as it is' ((Get-VoiceStartError -Results $sr -Raw @(@{ Key = 1; Status = 404 }, @{ Key = 2; Status = 404 })) -eq 'update the Companion')
Assert-Case 'start error: the headset that answered is named' ((Get-VoiceStartError -Results $sr -Raw @(@{ Key = 1; Status = 404 }, @{ Key = 2; Status = 0 })) -eq 'A: update the Companion')
Assert-Case 'start error: nobody answered' ((Get-VoiceStartError -Results $sr -Raw @(@{ Key = 1; Status = 0 }, @{ Key = 2; Status = 0 })) -eq (Get-VoiceText -Key 'NoHeadsetReached' -Fallback 'No headset answered.'))

# ------------------------------------------------------------------ ready links never leak a talk to other headsets
Reset-Fakes
& {
    function Get-VoiceConference { return @() }
    function Test-VoiceReadyMuteSupported { param([int]$HeadsetId) return $false }
    $r = Set-VoiceReady -Operator 'manu' -VoiceId 'pg09' -HeadsetIds 1, 2, 3
    Assert-Case 'ready leak: a headset app that cannot keep a ready session muted gets no ready link' ($r.Ok -and @($script:calls | Where-Object { $_.Path -eq '/voice/play' }).Count -eq 0 -and @($r.Ready).Count -eq 0)
    $w = (Get-VoiceStateData).warm[$r.Path]
    Assert-Case 'ready leak: its microphone can still be kept ready' ($w -and (@($w['micIds'] | Sort-Object) -join ',') -eq '1,2')
    $script:calls.Clear()
    [void](Start-VoicePtt -Operator 'manu' -VoiceId 'pg09' -TargetType headset -TargetId 1)
    $p = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })
    Assert-Case 'ready leak: joining one headset plays on that headset only' ($p.Count -eq 1 -and [int]$p[0].Key -eq 1)
    [void](Stop-VoiceAll)
}
function Test-VoiceReadyMuteSupported { param([int]$HeadsetId) return $true }

# ------------------------------------------------------------------ instant press: links kept ready (ADR-0056)
Reset-Fakes
& {
    function Get-VoiceConference { return @() }
    $r = Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 1, 2, 3
    $plays = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })
    Assert-Case 'ready: a silent session is opened on each reachable headset (no chime, game not lowered)' ($r.Ok -and $plays.Count -eq 2 -and @($plays | Where-Object { $_.Body.chime -or $_.Body.duck }).Count -eq 0 -and $plays[0].Body.maxSec -eq 900 -and (@($r.Ready | Sort-Object) -join ',') -eq '1,2')
    $script:calls.Clear()
    [void](Start-VoicePtt -Operator 'manu' -VoiceId 'pg01' -TargetType headset -TargetId 1)
    $p = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })
    Assert-Case 'ready: a press updates the same path with the talk options' ($p.Count -eq 1 -and $p[0].Body.path -eq 'ptt/op-manu-pg01' -and $p[0].Body.duck -eq [bool](Get-VoiceSetting -Name 'duck') -and $p[0].Body.maxSec -ne 900 -and $p[0].Body.transport -eq $plays[0].Body.transport)
    $script:calls.Clear()
    [void](Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 1, 2)
    Assert-Case 'ready: a renewal during a talk leaves the talking headset alone' (@($script:calls | Where-Object { [int]$_.Key -eq 1 }).Count -eq 0 -and @($script:calls | Where-Object { [int]$_.Key -eq 2 -and $_.Path -eq '/voice/play' }).Count -eq 1)
    $script:calls.Clear()
    [void](Start-VoicePtt -Operator 'manu' -VoiceId 'pg01' -TargetType headset -TargetId 4)
    $back = @($script:calls | Where-Object { [int]$_.Key -eq 1 })
    Assert-Case 'ready: switching target puts the old ready headset back to silent, no stop' ($back.Count -eq 1 -and $back[0].Path -eq '/voice/play' -and -not $back[0].Body.duck)
    $script:calls.Clear()
    $st = Stop-VoicePtt -Operator 'manu' -VoiceId 'pg01'
    $k4 = @($script:calls | Where-Object { [int]$_.Key -eq 4 })
    Assert-Case 'ready: a release stops a headset that is not kept ready' ($st.Ok -and $k4.Count -eq 1 -and $k4[0].Path -eq '/voice/stop')
    [void](Start-VoicePtt -Operator 'manu' -VoiceId 'pg01' -TargetType headset -TargetId 2)
    $script:calls.Clear(); $script:failIds = @(2); $script:failStatus = 500
    [void](Stop-VoicePtt -Operator 'manu' -VoiceId 'pg01')
    $k2 = @($script:calls | Where-Object { [int]$_.Key -eq 2 } | ForEach-Object { $_.Path })
    Assert-Case 'ready: a ready headset that refuses the release is stopped' (($k2 -join ',') -eq '/voice/play,/voice/stop')
    $script:failIds = @(); $script:failStatus = 0
    [void](Stop-VoicePtt -Operator 'manu' -VoiceId 'pg01')
    $script:calls.Clear()
    [void](Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 2)
    Assert-Case 'ready: a headset left out is released' (@($script:calls | Where-Object { [int]$_.Key -eq 1 -and $_.Path -eq '/voice/stop' }).Count -eq 1)
    Edit-VoiceState -Edit { param($s) $s.warm['ptt/op-manu-pg01'].at = [datetime]::UtcNow.AddSeconds(-400).ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $script:calls.Clear()
    [void](Invoke-VoiceStateMaintenance)
    Assert-Case 'ready: a link not renewed is closed by the maintenance' (@($script:calls | Where-Object { [int]$_.Key -eq 2 -and $_.Path -eq '/voice/stop' }).Count -eq 1 -and (Get-VoiceStateData).warm.Count -eq 0)
    [void](Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 1)
    [void](Stop-VoiceAll)
    Assert-Case 'ready: STOP ALL forgets the ready links' ((Get-VoiceStateData).warm.Count -eq 0)
    $script:calls.Clear()
    $off = Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -Off
    Assert-Case 'ready: off with nothing ready sends nothing' ($off.Ok -and $script:calls.Count -eq 0)
}

# ------------------------------------------------------------------ players' microphones kept ready (ADR-0059)
Reset-Fakes
& {
    function Get-VoiceConference { return @() }
    function Test-VoiceConferenceMember { param([int]$HeadsetId) return ($script:confIds -contains $HeadsetId) }
    function Get-ExternalStreamAvailability { return @{ Available = $true; Reason = '' } }
    function Get-CompanionTelemetry { param([int]$HeadsetId, [int]$MaxAgeSec = 0) if ($HeadsetId -eq 1) { return @{ _cap = @{ appVersion = '1.8.0' } } } if ($HeadsetId -eq 2) { return @{ _cap = @{ appVersion = '1.7.2' } } } return $null }
    $script:confIds = @()
    [void](Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 1, 2)
    $ms = @($script:calls | Where-Object { $_.Path -eq '/voice/mic/start' })
    Assert-Case 'ready mics: only a headset app 1.8+ is asked to keep its microphone ready, unheard path mic/<name>' ($ms.Count -eq 1 -and [int]$ms[0].Key -eq 1 -and $ms[0].IP -eq '10.0.0.1' -and $ms[0].Body.path -like 'mic/*' -and -not $ms[0].Body.speechOnly)
    Assert-Case 'ready mics: recorded in the voice state' ((@(Get-VoiceReadyMicIds) -join ',') -eq '1')
    Assert-Case 'ready mics: the headset app is told to keep it (telemetry answer)' (Test-VoiceMicWanted -HeadsetId 1)
    Edit-VoiceState -Edit { param($s) $s.listens['1'] = @{ headsetId = 1; source = 'companion'; state = 'on'; ip = '10.0.0.1'; micPath = 'mic/a' } }
    $script:calls.Clear()
    [void](Stop-VoiceListen -HeadsetId 1)
    Assert-Case 'ready mics: the end of a Listen keeps a ready microphone running' (@($script:calls | Where-Object { $_.Path -eq '/voice/mic/stop' }).Count -eq 0 -and -not (Get-VoiceStateData).listens['1'])
    $script:calls.Clear()
    [void](Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 2)
    $stops = @($script:calls | Where-Object { $_.Path -eq '/voice/mic/stop' })
    Assert-Case 'ready mics: a headset no longer ready gets its microphone stopped' ($stops.Count -eq 1 -and [int]$stops[0].Key -eq 1 -and (Get-VoiceReadyMicIds).Count -eq 0)
    $global:PTT_record_player_answers = $true
    $script:calls.Clear()
    [void](Set-VoiceReady -Operator 'manu' -VoiceId 'pg01' -HeadsetIds 1, 2)
    Assert-Case 'ready mics: none while the answers are recorded' (@($script:calls | Where-Object { $_.Path -eq '/voice/mic/start' }).Count -eq 0)
    $global:PTT_record_player_answers = $false
    $global:PTT_ready_player_mics = $false
    $script:calls.Clear()
    [void](Sync-VoiceReadyMics)
    Assert-Case 'ready mics: none when PTT.ready_player_mics is off' (@($script:calls | Where-Object { $_.Path -eq '/voice/mic/start' }).Count -eq 0)
    $global:PTT_ready_player_mics = $true
    [void](Sync-VoiceReadyMics)
    $script:confIds = @(1)
    $script:calls.Clear()
    [void](Sync-VoiceReadyMics)
    Assert-Case 'ready mics: a headset in a conference is left to the conference (no start, no stop)' (@($script:calls | Where-Object { $_.Path -like '/voice/mic/*' }).Count -eq 0 -and (Get-VoiceReadyMicIds).Count -eq 0)
    $script:confIds = @()
    [void](Sync-VoiceReadyMics)
    $script:calls.Clear()
    [void](Stop-VoiceAll)
    Assert-Case 'ready mics: STOP ALL stops the ready microphones and forgets them' (@($script:calls | Where-Object { $_.Path -eq '/voice/mic/stop' -and [int]$_.Key -eq 1 -and $_.IP -eq '10.0.0.1' }).Count -eq 1 -and (Get-VoiceReadyMicIds).Count -eq 0)
}

# ------------------------------------------------------------------ voice levels of the headsets
Reset-Fakes
& {
    function Get-VoiceConference { return @() }
    [void](Set-VoiceLevel -Kind speaker -Value 30 -HeadsetId 2)
    [void](Start-VoicePtt -Operator 'manu' -VoiceId 'lv01' -TargetType all)
    $p = @($script:calls | Where-Object { $_.Path -eq '/voice/play' })
    $p1 = @($p | Where-Object { [int]$_.Key -eq 1 })[0]; $p2 = @($p | Where-Object { [int]$_.Key -eq 2 })[0]
    Assert-Case 'levels: a headset with its own speaker level plays at it, the others at the global one' ($p2.Body.minVolumePct -eq 30 -and $p1.Body.minVolumePct -eq 50)
    Assert-Case 'levels: the request body of the caller is not changed' ($p1.Body -ne $p2.Body)
    [void](Stop-VoiceAll)
    $script:calls.Clear()
    $script:freshIds = @(1, 2)
    [void](Start-VoicePtt -Operator 'manu' -VoiceId 'lv01' -TargetType all -Announce)
    $a2 = @($script:calls | Where-Object { $_.Path -eq '/voice/play' -and [int]$_.Key -eq 2 })[0]
    Assert-Case 'levels: an announcement is never below its own floor' ($a2.Body.minVolumePct -ge 80)
    [void](Stop-VoiceAll)
    [void](Set-VoiceLevel -Kind mic -Value 500 -HeadsetId 2)
    Assert-Case 'levels: mic level clamped to 200 %, speaker kept' ((Get-VoiceHeadsetLevel -HeadsetId 2 -Kind mic) -eq 200 -and (Get-VoiceHeadsetLevel -HeadsetId 2 -Kind speaker) -eq 30)
    [void](Reset-VoiceLevel -HeadsetId 2)
    Assert-Case 'levels: reset follows the global values again' ((Get-VoiceHeadsetLevel -HeadsetId 2 -Kind speaker) -eq 50 -and (Get-VoiceHeadsetLevel -HeadsetId 2 -Kind mic) -eq 100 -and (Get-VoiceLevels).Headsets.Count -eq 0)
    function Get-VoiceGroups { return @([PSCustomObject]@{ Id = 7; Name = 'Team Red'; HeadsetIds = @(2) }) }
    [void](Set-VoiceLevel -Kind speaker -Value 70 -GroupId 7)
    Assert-Case 'levels: a team level applies to its headsets only' ((Get-VoiceHeadsetLevel -HeadsetId 2 -Kind speaker) -eq 70 -and (Get-VoiceHeadsetLevel -HeadsetId 1 -Kind speaker) -eq 50 -and (Get-VoiceHeadsetLevel -HeadsetId 2 -Kind mic) -eq 100)
    [void](Set-VoiceLevel -Kind speaker -Value 20 -HeadsetId 2)
    Assert-Case 'levels: a headset value wins over its team value' ((Get-VoiceHeadsetLevel -HeadsetId 2 -Kind speaker) -eq 20 -and (Get-VoiceLevels).Groups[7].speaker -eq 70)
    [void](Reset-VoiceLevel -HeadsetId 2)
    Assert-Case 'levels: a headset reset keeps the team value' ((Get-VoiceHeadsetLevel -HeadsetId 2 -Kind speaker) -eq 70)
    [void](Reset-VoiceLevel -GroupId 7)
    Assert-Case 'levels: a team reset follows the global values again' ((Get-VoiceHeadsetLevel -HeadsetId 2 -Kind speaker) -eq 50 -and (Get-VoiceLevels).Groups.Count -eq 0)
    Assert-Case 'levels: a reset needs a headset or a team' (-not (Reset-VoiceLevel).Ok)
}

# Get-VoiceDelivery over the fake fan-out: headset 1 plays the path, headset 2 does not answer.
$script:kv.Remove('voice_state')
$script:failIds = @(); $script:calls.Clear()
$st = Start-VoicePtt -Operator 'deliv' -TargetType all
$script:statusAnswer = { param($key) if ([int]$key -eq 1) { [PSCustomObject]@{ ok = $true; sessions = @([PSCustomObject]@{ path = 'ptt/op-deliv'; state = 'PLAYING'; packets = 50; lastPacketAgoMs = 10; levelDb = -20.0; lost = 0; underruns = 0 }) } } else { $null } }
function Invoke-CompanionPostMany {
    param([array]$Requests, [string]$Token = '', [int]$CompanionPort = 8765, [int]$TimeoutMs = 1500)
    $script:calls.Add(@{ Count = $Requests.Count; Methods = @($Requests | ForEach-Object { $_.Method }); Timeout = $TimeoutMs })
    return @($Requests | ForEach-Object {
        $resp = & $script:statusAnswer $_.Key
        if ($resp) { @{ Key = $_.Key; Ok = $true; Status = 200; Error = ''; Ms = 5; Response = $resp } }
        else { @{ Key = $_.Key; Ok = $false; Status = 0; Error = 'timeout'; Ms = 800; Response = $null } }
    })
}
$script:calls.Clear()
$d = Get-VoiceDelivery -Operator 'deliv'
$h1 = @($d.Headsets | Where-Object { $_.headsetId -eq 1 })[0]
$h2 = @($d.Headsets | Where-Object { $_.headsetId -eq 2 })[0]
Assert-Case 'delivery: active while the operator talks' ($d.Active -and $d.Ok)
Assert-Case 'delivery: GET /voice/status sent with a short timeout' (@($script:calls[0].Methods | Where-Object { $_ -eq 'GET' }).Count -ge 2 -and $script:calls[0].Timeout -le 800)
Assert-Case 'delivery: headset playing the path is heard with its level' ($h1.status -eq 'heard' -and [double]$h1.levelDb -eq -20.0)
Assert-Case 'delivery: silent headset is unreachable' ($h2.status -eq 'unreachable')
Assert-Case 'delivery: summary counts heard of total' ($d.Summary.heard -eq 1 -and $d.Summary.total -eq $d.Headsets.Count)
$askedFirst = [int]$script:calls[0].Count
$script:calls.Clear()
[void](Get-VoiceDelivery -Operator 'deliv')
Assert-Case 'delivery: an unreachable headset is not asked again right away' ([int]$script:calls[0].Count -lt $askedFirst) ("first {0}, then {1}" -f $askedFirst, $script:calls[0].Count)
$txt = Format-VoiceDeliveryText -Delivery $d
Assert-Case 'delivery text: summary then one entry per headset' ($txt -match '^1/\d+ headsets hear you - ' -and $txt -match 'Quest A: hears you' -and $txt -match 'Quest B: no answer') $txt
Assert-Case 'delivery text: empty when not talking' ((Format-VoiceDeliveryText -Delivery @{ Active = $false }) -eq '')
$script:statusAnswer = { param($key) [PSCustomObject]@{ ok = $true } }
[void](Stop-VoicePtt -Operator 'deliv')
$dOff = Get-VoiceDelivery -Operator 'deliv'
Assert-Case 'delivery: not active after the stop' (-not $dOff.Active)

# ------------------------------------------------------------------ real HTTP fan-out
# The real Invoke-CompanionPostMany (the fake above is replaced by re-dot-sourcing the module).
. (Join-Path $root 'modules\companion_api.ps1')
$port = 0
$listener = $null
foreach ($candidate in 38765..38780) {
    try {
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add(("http://127.0.0.1:{0}/" -f $candidate))
        $l.Start()
        $listener = $l; $port = $candidate; break
    } catch { }
}
if (-not $listener) {
    Write-Host '[SKIP] Invoke-CompanionPostMany: no local HTTP listener could be opened' -ForegroundColor Yellow
} else {
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($l)
        try {
            while ($l.IsListening) {
                $ctx = $l.GetContext()
                $path = $ctx.Request.Url.AbsolutePath
                $tok = [string]$ctx.Request.Headers['X-VRHM-Token']
                $reader = New-Object System.IO.StreamReader($ctx.Request.InputStream)
                $body = $reader.ReadToEnd()
                if ($path -eq '/slow') { Start-Sleep -Seconds 3 }
                $code = 200
                $json = '{"ok":true,"tok":"' + $tok + '","len":' + $body.Length + ',"method":"' + $ctx.Request.HttpMethod + '"}'
                if ($path -eq '/bad') { $code = 500; $json = '{"ok":false,"error":"boom"}' }
                if ($path -eq '/notok') { $json = '{"ok":false,"error":"busy"}' }
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
                $ctx.Response.StatusCode = $code
                $ctx.Response.ContentType = 'application/json'
                $ctx.Response.ContentLength64 = $bytes.Length
                $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                $ctx.Response.Close()
            }
        } catch { }
    }).AddArgument($listener)
    $async = $ps.BeginInvoke()
    try {
        $r = @(Invoke-CompanionPostMany -Token 'tok123' -CompanionPort $port -TimeoutMs 1500 -Requests @(
            @{ Key = 1; IP = '127.0.0.1'; Path = '/voice/play'; Body = @{ path = 'ptt/op-x' } },
            @{ Key = 2; IP = '127.0.0.1'; Path = '/bad'; Body = @{} },
            @{ Key = 3; IP = '127.0.0.1'; Path = '/notok'; Body = @{} }))
        $r1 = $r | Where-Object { $_.Key -eq 1 }; $r2 = $r | Where-Object { $_.Key -eq 2 }; $r3 = $r | Where-Object { $_.Key -eq 3 }
        Assert-Case 'post many: three results, one per request' ($r.Count -eq 3)
        Assert-Case 'post many: HTTP 200 ok=true is Ok and the token header is sent' ($r1.Ok -and $r1.Status -eq 200 -and $r1.Response.tok -eq 'tok123')
        Assert-Case 'post many: HTTP 500 is not Ok and carries the error text' ((-not $r2.Ok) -and $r2.Status -eq 500 -and $r2.Error -eq 'boom')
        Assert-Case 'post many: HTTP 200 with ok=false is not Ok' ((-not $r3.Ok) -and $r3.Error -eq 'busy')
        Assert-Case 'post many: answered quickly' ($r1.Ms -ge 0 -and $r1.Ms -lt 1500)

        $dead = @(Invoke-CompanionPostMany -Token 't' -CompanionPort 1 -TimeoutMs 1500 -Requests @(@{ Key = 9; IP = '127.0.0.1'; Path = '/voice/play'; Body = @{} }))
        Assert-Case 'post many: a refused connection is reported, not thrown' ($dead.Count -eq 1 -and -not $dead[0].Ok -and $dead[0].Error)

        $g = @(Invoke-CompanionPostMany -Token 'tg' -CompanionPort $port -TimeoutMs 1500 -Requests @(@{ Key = 7; IP = '127.0.0.1'; Path = '/voice/status'; Method = 'GET' }))
        Assert-Case 'post many: a GET request is sent with no body and answered' ($g[0].Ok -and $g[0].Response.tok -eq 'tg' -and [int]$g[0].Response.len -eq 0 -and $g[0].Response.method -eq 'GET') (ConvertTo-Json -Compress -InputObject $g[0] -Depth 4)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $slow = @(Invoke-CompanionPostMany -Token 't' -CompanionPort $port -TimeoutMs 600 -Requests @(@{ Key = 5; IP = '127.0.0.1'; Path = '/slow'; Body = @{} }))
        $sw.Stop()
        Assert-Case 'post many: a silent headset times out within the limit' ((-not $slow[0].Ok) -and $sw.ElapsedMilliseconds -lt 2500) ("{0} ms, error '{1}'" -f $sw.ElapsedMilliseconds, $slow[0].Error)
        Assert-Case 'post many: empty request list gives an empty result' (@(Invoke-CompanionPostMany -Requests @()).Count -eq 0)
    } finally {
        try { $listener.Abort() } catch { }
        try { $ps.Stop() } catch { }
        try { $ps.Dispose() } catch { }
    }
}

# ---- remote one-shot commands and page state ----
$rj = Send-VoiceRemotePtt -Operator 'deck' -Action join -HoldId 'join-12345678' -TargetType group -TargetId 1
$rm = Send-VoiceRemotePtt -Operator 'deck' -Action mute -HoldId 'mute-12345678'
$rq = Get-VoiceRemotePtt -Operator 'deck'
Assert-Case 'remote: join and mute are queued in order' ($rj.Ok -and $rm.Ok -and (@($rq.Commands | ForEach-Object { $_.Action }) -join ',') -eq 'join,mute') (@($rq.Commands | ForEach-Object { $_.Action }) -join ',')
Assert-Case 'remote: join keeps its target' (@($rq.Commands)[0].TargetType -eq 'group' -and @($rq.Commands)[0].TargetId -eq 1)
$ps = Get-VoiceRemotePtt -Operator 'deck' -PageState ([PSCustomObject]@{ joined = [PSCustomObject]@{ type = 'group'; id = 1 }; muted = $true; mode = 'phone'; talking = $false })
Assert-Case 'page state: reported state is read back' ($ps.State -and $ps.State.joined.type -eq 'group' -and $ps.State.joined.id -eq 1 -and $ps.State.muted -and $ps.State.mode -eq 'phone')
Assert-Case 'page state: none for another operator' ($null -eq (Get-VoiceRemotePtt -Operator 'nobody').State)
Assert-Case 'page state: unchanged state is not rewritten' (-not (Set-VoicePageState -Path (ConvertTo-VoiceOperatorPath -Operator 'deck') -State @{ joined = @{ type = 'group'; id = 1 }; muted = $true; mode = 'phone'; talking = $false }))
# ---- operator of the calling computer ----
Assert-Case 'host key: ::1 and 127.0.0.1 are the same host' ((ConvertTo-VoiceHostKey '::1') -eq '127.0.0.1' -and (ConvertTo-VoiceHostKey '127.0.0.1') -eq '127.0.0.1')
Assert-Case 'host key: IPv4-mapped IPv6 becomes IPv4' ((ConvertTo-VoiceHostKey '::ffff:192.168.1.20') -eq '192.168.1.20')
Assert-Case 'host key: not an address is empty' ((ConvertTo-VoiceHostKey 'evil.example') -eq '' -and (ConvertTo-VoiceHostKey '') -eq '')
Assert-Case 'my operator: none recorded answers an empty name' ((Get-VoiceMyOperator -ClientIp '10.9.9.9').Operator -eq '')
[void](Get-VoiceRemotePtt -Operator 'Merlin' -PageId 'pgA1' -ClientIp '::1' -Device 'devA')
$mo = Get-VoiceMyOperator -ClientIp '127.0.0.1'
Assert-Case 'my operator: the page poll records its computer (::1 = 127.0.0.1)' ($mo.Ok -and $mo.Operator -eq 'Merlin' -and $mo.Device -eq 'devA' -and $mo.Connected)
[void](Get-VoiceRemotePtt -Operator 'Arthur' -PageId 'pgB1' -ClientIp '192.168.1.50')
Assert-Case 'my operator: another computer keeps its own operator' ((Get-VoiceMyOperator -ClientIp '192.168.1.50').Operator -eq 'Arthur' -and (Get-VoiceMyOperator -ClientIp '127.0.0.1').Operator -eq 'Merlin')
[void](Get-VoiceRemotePtt -Operator 'Nobody' -ClientIp '127.0.0.1')
Assert-Case 'my operator: a poll without pageId does not record' ((Get-VoiceMyOperator -ClientIp '127.0.0.1').Operator -eq 'Merlin')
# ---- sounds (pure parts) ----
Assert-Case 'sound format: ID3 is mp3' ((Get-VoiceSoundFormat -Head ([byte[]](0x49,0x44,0x33,4,0,0,0,0,0,0,0,0))) -eq 'mp3')
Assert-Case 'sound format: RIFF WAVE is wav' ((Get-VoiceSoundFormat -Head ([System.Text.Encoding]::ASCII.GetBytes('RIFF1234WAVE'))) -eq 'wav')
Assert-Case 'sound format: ftyp is m4a' ((Get-VoiceSoundFormat -Head ([System.Text.Encoding]::ASCII.GetBytes('0000ftypM4A '))) -eq 'm4a')
Assert-Case 'sound format: text is refused' ((Get-VoiceSoundFormat -Head ([System.Text.Encoding]::ASCII.GetBytes('hello world!'))) -eq '')
Assert-Case 'sound format: too short is refused' ((Get-VoiceSoundFormat -Head ([byte[]](0x49,0x44,0x33))) -eq '')
Assert-Case 'sound length: 1 s of 48 kHz mono 16-bit' ((Get-VoiceSoundSeconds -Bytes 96044) -eq 1)
$sx = ConvertTo-VoiceSoundExpression -Notes @(,@(880, 0.5, 1, 4))
Assert-Case 'sound expression: one note, invariant decimals' ($sx -like 'between(t,0.5,1.5)*' -and $sx -like '*sin(2*PI*880*t)*') $sx
Assert-Case 'sound expression: two notes joined by +' (@((ConvertTo-VoiceSoundExpression -Notes @(@(440, 0, 1, 1), @(660, 1, 1, 1))) -split '[+]between').Count -eq 2)
Assert-Case 'voice entry: past until is expired' (Test-VoiceEntryExpired -Entry @{ until = [datetime]::UtcNow.AddSeconds(-5).ToString('o') })
Assert-Case 'voice entry: future until is not expired' (-not (Test-VoiceEntryExpired -Entry @{ until = [datetime]::UtcNow.AddSeconds(30).ToString('o') }))
Assert-Case 'voice entry: no until is not expired' (-not (Test-VoiceEntryExpired -Entry @{ operator = 'x' }))
Write-Host ''
Write-Host ("{0} case(s), {1} failure(s)" -f $script:count, $script:fails) -ForegroundColor $(if ($script:fails) { 'Red' } else { 'Green' })
exit $(if ($script:fails) { 1 } else { 0 })
