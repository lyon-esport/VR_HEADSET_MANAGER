###############################################################
# voice_ptt.ps1
# Push to talk: the operator talks to players (one headset, a group, everybody) and listens to
# a player's headset microphone. Backend only: the web routes (routes_voice.ps1) and the console
# menu (Show-SubMenu-Voice) are thin frontends over these functions. See docs\talk-technical.md.
#
# Audio path:
#   operator voice -> RTSP publish to mediamtx path ptt/op-<operator> (browser/WHIP elsewhere, or
#   Start-VoicePcMicPush / Send-VoiceTestTone here) -> each headset Companion plays that path
#   (POST /voice/play) -> POST /voice/stop ends it.
#   player voice   -> scrcpy audio-only mic capture -> pipe bridge -> ffmpeg -> mediamtx path
#   mic/<headset path name> (Start-VoiceListen).
#
# Cross-process state (web server, VRMonitor, console) lives in app_kv 'voice_state'.
# Groups live in the voice_groups / voice_group_members tables (migration 012).
# Requires: database.ps1, companion_api.ps1 (Invoke-CompanionPostMany), restream.ps1,
#           scrcpy_launcher.ps1 (pipe bridge, Start-FfmpegAudioPush), headsets_manager.ps1.
# No code runs at dot-source time. ASCII only.
###############################################################

# ---- constants -------------------------------------------------------------------------------
$script:VoiceStateKey            = 'voice_state'   # app_kv key of the cross-process state document
$script:VoiceGroupNameMaxLen     = 40              # characters, after trimming
$script:VoiceGroupColorPattern   = '^#[0-9a-fA-F]{6}\z'   # \z, not $: $ would accept a trailing newline
$script:VoiceGroupColorDefault   = '#3b82f6'
$script:VoiceOperatorDefault     = 'operator'      # operator name when none is given
$script:VoiceOperatorPathPrefix  = 'ptt/op-'       # mediamtx path of an operator voice
$script:VoiceOperatorSafeMaxLen  = 32              # characters of the operator part of the path
$script:VoiceConsoleOperator     = 'console'       # operator name used by the console and the test tone
$script:VoiceMicPathPrefix       = 'mic/'          # mediamtx path of a headset microphone
$script:VoicePttMaxTalkSec       = 600             # an operator entry older than this is stale (10 min)
$script:VoiceOperatorSafetyNetSec = 660            # operator entry this old is dropped by maintenance (and its headsets stopped): the Companion ends a talk by itself after maxTalkSec (600 s)
$script:VoiceRemoteKey           = 'voice_remote_ptt'   # app_kv key of the remote key down / up queue
$script:VoicePageStateKey        = 'voice_page_state'   # app_kv key: what the owner Talk page of each operator is doing (joined, muted, mode)
$script:VoicePageHostKey         = 'voice_page_hosts'   # app_kv key: client address -> operator of the last Talk page seen from it
$script:VoiceWarmMaxAgeSec       = 150                  # a ready (warm) link not renewed for this long is closed
$script:VoiceWarmMaxSec          = 900                  # maxSec of a ready session on the headset (each renew extends it)
$script:VoiceGroupReportDone     = $false               # Write-VoiceGroupMembershipReport ran in this process
$script:VoiceRemoteActions       = @('down', 'up', 'hold', 'join', 'leave', 'mute', 'unmute', 'phone', 'walkie')
$script:VoiceRemoteKeep          = 32              # remote commands kept per operator path
$script:VoiceRemoteMaxAgeSec     = 30              # a remote command older than this is dropped
$script:VoiceRemotePageTtlSec     = 10              # a Talk page not seen for this long no longer counts for its operator
$script:VoiceRemotePageRefreshSec = 4               # a page registers itself at most this often
$script:VoiceListenClaimSec      = 60             # a 'starting' listen claim older than this is stale
$script:VoiceStartToleranceTicks = 20000000        # process start time match tolerance (2 s)
$script:VoiceListenDataWaitMs    = 15000           # first mic data arrives ~5 s after scrcpy starts
$script:VoiceMicReadyWaitMs      = 3500            # the headset app must deliver sound within this time, else scrcpy takes over
$script:VoiceMicRetrySec         = 300             # after a failure of the headset app, 'auto' starts with scrcpy for this long
$script:VoiceMicLostSec          = 4               # a headset app stream missing from mediamtx for this long is dead
$script:VoiceListenReadyWaitMs   = 2000            # wait for mediamtx to list mic/<headset> as published (ffmpeg exit ends it)
$script:VoiceListenStopWaitMs    = 3000            # wait for ffmpeg to finish its file after scrcpy ends
$script:VoiceToneFrequencyHz     = 1000            # test tone
$script:VoiceToneDefaultSec      = 5
$script:VoiceToneMaxSec          = 60
$script:VoicePathReadyWaitMs     = 3000            # wait for the operator path to be published
$script:VoiceOpusBitrate         = '32k'           # operator voice encode (mono speech)
$script:VoiceOpusRate            = '48000'
$script:VoiceDshowBufferMs       = '50'            # DirectShow capture buffer (low latency)
$script:VoiceDeviceListTimeoutMs = 8000
$script:VoiceDeliveryTimeoutMs   = 800             # GET /voice/status of each target while talking (polled ~every 500 ms)
$script:VoiceDeliveryFreshMs     = 1000            # a packet older than this: the headset is not receiving the voice
$script:VoiceHeardLevelDb        = -45             # Companion output peak (dBFS) above which the voice counts as heard
$script:VoiceDeliveryRetrySec    = 5               # a headset that did not answer is asked again only after this (keeps the poll short)
$script:VoiceOperatorsKey        = 'voice_operators'    # app_kv key of the operator names in use (one per device)
$script:VoiceOperatorKeepDays    = 30              # a device not seen for this long frees its name
$script:VoiceOperatorActiveSec   = 900             # a device seen within this time is really using its name (a page refreshes it every 5 min)
$script:VoiceOperatorRefreshSec  = 120             # the same name of the same device is written again at most this often
# The built-in random operator names: the seed of the voice_operator_names table (migration 015) and the default
# (Restore default names, or an empty table). The dice reads the table (Get-VoiceRandomNames).
$script:VoiceRandomNameMaxLen    = 32
$script:VoiceOperatorNames       = @('God', 'Zeus', 'Odin', 'Thor', 'Athena', 'Apollo', 'Hermes', 'Poseidon', 'Anubis', 'Merlin', 'Gandalf',
    'The Master', 'The Architect', 'The Oracle', 'The Narrator', 'The Wizard', 'The Boss', 'The Chosen One', 'The Puppet Master', 'The Voice',
    'Big Boss', 'Game Master', 'Dungeon Master', 'Grand Master', 'Supreme Leader', 'Overlord', 'Captain', 'Commander', 'Admiral',
    'Mission Control', 'Ground Control', 'Control Tower', 'Voice From Above', 'Guardian Angel', 'Deus Ex Machina', 'Final Boss', 'Morpheus',
    'Trinity', 'Neo', 'Niobe', 'Tank', 'Link', 'Switch', 'Apoc', 'Dozer', 'Mouse', 'Agent Smith', 'The Keymaker', 'The Merovingian', 'Persephone',
    'Seraph', 'The Trainman', 'Zion', 'Thanos')
$script:VoiceAnnounceMinVolPct   = 80              # an announcement is never quieter than this on the headset
$script:VoiceDeliveryDown        = @{}             # headset id -> time before which it is not asked again (this process)
$script:VoiceReadyMicSkip         = ''               # last "microphones not kept ready" reasons logged (Sync-VoiceReadyMics, INFO once per change)
$script:VoiceReadyMicFail         = ''               # last mic/start failures logged by Sync-VoiceReadyMics (WARNING once per change)

# Defaults of the PTT.* settings, used when a process never ran Get-Config (the loader already
# applies the same defaults and clamps). Name = key under PTT in config.json.
$script:VoiceSettingDefaults = @{
    enabled                  = $true
    chime                    = $true
    duck                     = $true
    duck_level               = 30
    headset_speaker_pct      = 50
    headset_mic_pct          = 100
    operator_voice_in_stream = $false
    record_player_answers    = $false
    latch_mode               = $false
    headset_mic_source       = 'auto'
    listen_codec             = 'g722'
    near_voice_reduction     = $true
    listen_agc               = $true
    conference_max_speakers  = 4
    answer_tail_sec          = 0
    ready_player_mics        = $true
    announce_wait_chime      = $false
    hotkey                   = 'Space'
    transport                = 'tcp'
    jitter_ms                = 40
    companion_timeout_ms     = 1500
}

# Local (this process only) handles of the listen sessions and PC mic pushes, so a stop in the
# same process can also release the pipe bridge and the stderr writer. Other processes use pids.
$script:VoiceListenLocal = @{}
$script:VoicePushLocal   = @{}


# ---- small helpers ---------------------------------------------------------------------------

# Operator text from the nested $msg.Voice group, with an English fallback for runspaces that
# never loaded the translations. Example: Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled'
function Get-VoiceText {
    param([Parameter(Mandatory)][string]$Key, [string]$Fallback = '')
    if (-not (Get-Command Get-MessageString -ErrorAction SilentlyContinue)) { return $Fallback }
    return [string](Get-MessageString -Key ("Voice.{0}" -f $Key) -Fallback $Fallback)
}

# The Talk page texts: every string of the Voice.Talk translation group as one flat map
# (key -> text) in the language of the app. Empty map when the translations are not loaded; the
# page then keeps its own English texts. Example: (Get-VoiceTalkTexts)['Title']
function Get-VoiceTalkTexts {
    $texts = [ordered]@{}
    try {
        $node = $global:msg
        foreach ($part in @('Voice', 'Talk')) {
            if ($null -eq $node) { break }
            if ($node -is [hashtable]) { $node = if ($node.ContainsKey($part)) { $node[$part] } else { $null } }
            else { $p = $node.PSObject.Properties[$part]; $node = if ($p) { $p.Value } else { $null } }
        }
        if ($node -is [hashtable]) {
            foreach ($k in @($node.Keys | Sort-Object)) {
                if ($node[$k] -is [string] -and $node[$k] -ne '') { $texts[[string]$k] = [string]$node[$k] }
            }
        } elseif ($node -is [PSCustomObject]) {
            foreach ($p in @($node.PSObject.Properties | Sort-Object Name)) {
                if ($p.Value -is [string] -and $p.Value -ne '') { $texts[[string]$p.Name] = [string]$p.Value }
            }
        }
    } catch { }
    return $texts
}

# One PTT.* setting: the $global:PTT_<name> loaded by Get-Config, else the module default.
# Example: Get-VoiceSetting -Name 'companion_timeout_ms'   # -> 1500
function Get-VoiceSetting {
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -eq 'enabled') { Update-VoiceEnabledFromConfig }
    $g = Get-Variable -Name ("PTT_{0}" -f $Name) -Scope Global -ErrorAction SilentlyContinue
    if ($g -and $null -ne $g.Value) { return $g.Value }
    return $script:VoiceSettingDefaults[$Name]
}

# Talk on / off is switched from another process too (console Voice menu E, the web page): every process follows
# config.json within a second instead of at its next config reload. One file stat per second at most; the file is
# read only when its write time changed. Sets $global:PTT_enabled. Never throws. Example: Update-VoiceEnabledFromConfig
function Update-VoiceEnabledFromConfig {
    try {
        $path = [string]$global:ConfigFilePath
        if (-not $path) { return }
        $now = [datetime]::UtcNow
        if ($script:VoiceEnabledCheckAt -and ($now - $script:VoiceEnabledCheckAt).TotalMilliseconds -lt 1000) { return }
        $script:VoiceEnabledCheckAt = $now
        $fi = [System.IO.FileInfo]::new($path)
        if (-not $fi.Exists) { return }
        $stamp = $fi.LastWriteTimeUtc.Ticks
        if (-not $script:VoiceEnabledStamp) { $script:VoiceEnabledStamp = $stamp; return }   # first call: the loaded value is current
        if ($stamp -eq $script:VoiceEnabledStamp) { return }
        $script:VoiceEnabledStamp = $stamp
        $cfg = (Read-ConfigFileText -Path $path) | ConvertFrom-Json
        if ($cfg.PTT -and $null -ne $cfg.PTT.enabled) {
            $v = [bool]$cfg.PTT.enabled
            if ($v -ne [bool]$global:PTT_enabled) { Write-Log ("Voice: Talk {0} in config.json, applied in this process" -f $(if ($v) { 'enabled' } else { 'disabled' })) -Level INFO }
            $global:PTT_enabled = $v
        }
    } catch { }
}

# The PTT settings as one object (for the web config route and the Talk page).
# Example: (Get-VoiceSettings).duckLevel
function Get-VoiceSettings {
    return [ordered]@{
        enabled               = [bool](Get-VoiceSetting -Name 'enabled')
        chime                 = [bool](Get-VoiceSetting -Name 'chime')
        duck                  = [bool](Get-VoiceSetting -Name 'duck')
        duckLevel             = [int](Get-VoiceSetting -Name 'duck_level')
        minVoiceVolumePct     = [int](Get-VoiceSetting -Name 'headset_speaker_pct')   # same value, the name older clients read
        headsetSpeakerPct     = [int](Get-VoiceSetting -Name 'headset_speaker_pct')
        headsetMicPct         = [int](Get-VoiceSetting -Name 'headset_mic_pct')
        operatorVoiceInStream = [bool](Get-VoiceSetting -Name 'operator_voice_in_stream')
        recordPlayerAnswers   = [bool](Get-VoiceSetting -Name 'record_player_answers')
        latchMode             = [bool](Get-VoiceSetting -Name 'latch_mode')
        headsetMicSource      = [string](Get-VoiceSetting -Name 'headset_mic_source')
        listenCodec           = [string](Get-VoiceSetting -Name 'listen_codec')
        nearVoiceReduction    = [bool](Get-VoiceSetting -Name 'near_voice_reduction')
        listenAgc             = [bool](Get-VoiceSetting -Name 'listen_agc')
        announceSound         = (Get-VoiceSoundChoice -Kind announce)
        announceEndSound      = (Get-VoiceSoundChoice -Kind announce_end)
        conferenceStartSound  = (Get-VoiceSoundChoice -Kind conference_start)
        conferenceStopSound   = (Get-VoiceSoundChoice -Kind conference_stop)
        conferenceMaxSpeakers = [int](Get-VoiceSetting -Name 'conference_max_speakers')
        answerTailSec         = [int](Get-VoiceSetting -Name 'answer_tail_sec')
        readyPlayerMics       = [bool](Get-VoiceSetting -Name 'ready_player_mics')
        announceWaitChime     = [bool](Get-VoiceSetting -Name 'announce_wait_chime')
        hotkey                = [string](Get-VoiceSetting -Name 'hotkey')
        transport             = [string](Get-VoiceSetting -Name 'transport')
        jitterMs              = [int](Get-VoiceSetting -Name 'jitter_ms')
        companionTimeoutMs    = [int](Get-VoiceSetting -Name 'companion_timeout_ms')
    }
}

# UTC timestamp text stored in the state document. Example: Get-VoiceNowText   # -> 2026-12-13T10:15:00Z
function Get-VoiceNowText {
    return [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

# Seconds since a Get-VoiceNowText stamp; a large value when the stamp cannot be read (so the
# entry reads as stale). Example: Get-VoiceAgeSec -Stamp '2026-12-13T10:15:00Z'
function Get-VoiceAgeSec {
    param([string]$Stamp)
    try {
        $t = [datetime]::Parse($Stamp, [System.Globalization.CultureInfo]::InvariantCulture,
            ([System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal))
        return [int][Math]::Max(0, ([datetime]::UtcNow - $t).TotalSeconds)
    } catch { return [int]::MaxValue }
}

# Converts an operator name to its mediamtx path 'ptt/op-<safe>': accents dropped, lowercase,
# only a-z 0-9 and '-', at most 32 characters, 'operator' when nothing is left.
# Example: ConvertTo-VoiceOperatorPath -Operator 'Manu D.'   # -> ptt/op-manu-d
function ConvertTo-VoiceOperatorPath {
    param([string]$Operator = '')
    $s = [string]$Operator
    try {
        $decomposed = $s.Normalize([System.Text.NormalizationForm]::FormD)
        $sb = New-Object System.Text.StringBuilder
        foreach ($ch in $decomposed.ToCharArray()) {
            if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($ch) }
        }
        $s = $sb.ToString()
    } catch { }
    $s = ($s.ToLowerInvariant() -replace '[^a-z0-9-]+', '-') -replace '-{2,}', '-'
    $s = $s.Trim('-')
    if ($s.Length -gt $script:VoiceOperatorSafeMaxLen) { $s = $s.Substring(0, $script:VoiceOperatorSafeMaxLen).Trim('-') }
    if (-not $s) { $s = $script:VoiceOperatorDefault }
    return ($script:VoiceOperatorPathPrefix + $s)
}

# The mediamtx path one page publishes the voice of an operator to: the operator path plus the id of
# the page (4 to 12 letters or digits), so two pages of one operator never share a path. Without a
# valid id (console, test tone, older page) it is the operator path itself. Pure.
# Example: ConvertTo-VoiceTalkPath -Operator 'Manu' -VoiceId 'k3x9ab'   # -> ptt/op-manu-k3x9ab
function ConvertTo-VoiceTalkPath {
    param([string]$Operator = '', [string]$VoiceId = '')
    $path = ConvertTo-VoiceOperatorPath -Operator $Operator
    if ($VoiceId -match '^[a-z0-9]{4,12}\z') { $path += '-' + $VoiceId }
    return $path
}

# Profiles of the operators and what each may do ('*' = everything). Every profile may do everything for now:
# limiting one is a matter of listing its actions here. Actions: operators.move, groups.edit, headsets.switch,
# talk, announce, listen, conference.switch. Stopping a voice is never refused.
$script:VoiceRoleDefault = 'operator'
$script:VoiceRoles = @{ admin = @('*'); operator = @('*') }

# The one permission check of the voice functions. -DeviceId = the device that asks; '' (console, Stream Deck)
# is the server itself and may do everything. An unknown device has the default profile. Never throws.
# NOT authentication: a device id is only a random number of the browser.
# Example: Test-VoicePermission -DeviceId 'k3x9ab12cd' -Action 'operators.move'
function Test-VoicePermission {
    param([string]$DeviceId = '', [Parameter(Mandatory)][string]$Action)
    if (-not $DeviceId) { return $true }
    $role = $script:VoiceRoleDefault
    $known = @(Get-VoiceOperators) | Where-Object { $_.Device -ceq $DeviceId } | Select-Object -First 1
    if ($known) { $role = $known.Role }
    $may = @($script:VoiceRoles[$role])
    return ($may -contains '*' -or $may -contains $Action)
}

# The device entries of the app_kv document 'voice_operators' as a hashtable id -> @{ name; at; scope; role }.
function ConvertFrom-VoiceOperatorDoc {
    param($Doc)
    $devices = @{}
    if ($Doc -and $Doc.PSObject.Properties['devices'] -and $Doc.devices) {
        foreach ($p in $Doc.devices.PSObject.Properties) {
            $role = [string]$p.Value.role
            if (-not $script:VoiceRoles.ContainsKey($role)) { $role = $script:VoiceRoleDefault }
            $devices[$p.Name] = @{ name = [string]$p.Value.name; at = [long]$p.Value.at; scope = [int]$p.Value.scope; role = $role }
        }
    }
    return $devices
}

# Checks one name for the random operator names list: '' when valid, else the reason (translated). Trimmed by the
# caller; 1 to 32 characters, no < > & " \ ` and no control character (it is shown in pages and the console).
# Example: Test-VoiceRandomName -Name 'Thanos'
function Test-VoiceRandomName {
    param([string]$Name)
    $n = ([string]$Name).Trim()
    if (-not $n) { return (Get-VoiceText -Key 'OpNameEmpty' -Fallback 'A name is required.') }
    if ($n.Length -gt $script:VoiceRandomNameMaxLen) { return ((Get-VoiceText -Key 'OpNameTooLong' -Fallback 'A name has {0} characters at most.') -f $script:VoiceRandomNameMaxLen) }
    if ($n -match '[<>&"\\`]' -or $n -match '[\x00-\x1f\x7f]') { return (Get-VoiceText -Key 'OpNameBadChar' -Fallback 'A name cannot hold < > & " \ or control characters.') }
    return ''
}

# The random operator names the dice draws from (table voice_operator_names, migration 015), in display order.
# An empty table (or no database) gives the built-in list. -Detailed returns @{ Names; Default (the built-in list
# is used); Defaults; MaxLength }. Example: Get-VoiceRandomNames
function Get-VoiceRandomNames {
    param([switch]$Detailed)
    $rows = @()
    try { $rows = @(Invoke-DbQuery -Name 'voice_operator_names.list') } catch { $rows = @() }
    $names = @($rows | ForEach-Object { [string]$_.name } | Where-Object { $_ })
    $fromDb = $names.Count -gt 0
    if (-not $fromDb) { $names = @($script:VoiceOperatorNames) }
    if ($Detailed) { return @{ Names = $names; Default = -not $fromDb; Defaults = @($script:VoiceOperatorNames); MaxLength = $script:VoiceRandomNameMaxLen } }
    return $names
}

# Adds a name to the random operator names. Refused when invalid (Test-VoiceRandomName) or already in the list
# in any case. Returns @{ Ok; Name; Error }. Example: Add-VoiceRandomName -Name 'Thanos'
function Add-VoiceRandomName {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Name)
    $n = $Name.Trim()
    $bad = Test-VoiceRandomName -Name $n
    if ($bad) { return @{ Ok = $false; Name = $n; Error = $bad } }
    try {
        $box = @{ Added = 0 }
        Invoke-DbTransaction -Script {
            # An empty table means the built-in list: keep it, the new name comes on top of it.
            if ((Get-VoiceRandomNames -Detailed).Default) { foreach ($d in $script:VoiceOperatorNames) { Invoke-DbNonQuery -Name 'voice_operator_names.insert' -Parameters @{ name = $d } | Out-Null } }
            $box.Added = [int](Invoke-DbNonQuery -Name 'voice_operator_names.insert' -Parameters @{ name = $n })
        } | Out-Null
        $added = $box.Added
        if ([int]$added -lt 1) { return @{ Ok = $false; Name = $n; Error = (Get-VoiceText -Key 'OpNameExists' -Fallback 'This name is already in the list.') } }
        Write-Log ("Voice: random operator name '{0}' added" -f $n) -Level INFO
        return @{ Ok = $true; Name = $n; Error = '' }
    } catch { return @{ Ok = $false; Name = $n; Error = [string]$_.Exception.Message } }
}

# Removes a name from the random operator names (any case). A device using it keeps it; the last name stays.
# Returns @{ Ok; Error }.
# Example: Remove-VoiceRandomName -Name 'Thanos'
function Remove-VoiceRandomName {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Name)
    try {
        $cur = Get-VoiceRandomNames -Detailed
        $n = $Name.Trim()
        if (-not (@($cur.Names) | Where-Object { $_ -eq $n })) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'OpNameUnknown' -Fallback 'This name is not in the list.') } }
        if (@($cur.Names).Count -le 1) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'OpNameLast' -Fallback 'Keep at least one name.') } }
        $box = @{ Gone = 0 }
        Invoke-DbTransaction -Script {
            if ($cur.Default) { foreach ($d in $script:VoiceOperatorNames) { Invoke-DbNonQuery -Name 'voice_operator_names.insert' -Parameters @{ name = $d } | Out-Null } }
            $box.Gone = [int](Invoke-DbNonQuery -Name 'voice_operator_names.delete' -Parameters @{ name = $n })
        } | Out-Null
        $gone = $box.Gone
        if ([int]$gone -lt 1) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'OpNameUnknown' -Fallback 'This name is not in the list.') } }
        Write-Log ("Voice: random operator name '{0}' removed" -f $Name.Trim()) -Level INFO
        return @{ Ok = $true; Error = '' }
    } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } }
}

# Puts the built-in random operator names back, in one transaction (the names added are removed). Returns
# @{ Ok; Count; Error }. Example: Reset-VoiceRandomNames
function Reset-VoiceRandomNames {
    try {
        Invoke-DbTransaction -Script {
            Invoke-DbNonQuery -Name 'voice_operator_names.clear' | Out-Null
            foreach ($n in $script:VoiceOperatorNames) { Invoke-DbNonQuery -Name 'voice_operator_names.insert' -Parameters @{ name = $n } | Out-Null }
        } | Out-Null
        Write-Log 'Voice: random operator names back to the built-in list' -Level INFO
        return @{ Ok = $true; Count = $script:VoiceOperatorNames.Count; Error = '' }
    } catch { return @{ Ok = $false; Count = 0; Error = [string]$_.Exception.Message } }
}

# Gives a device its operator name and keeps it reserved (app_kv 'voice_operators', 30 days after the
# last sign of life). -Name '' draws a random name no other device used in the last 15 minutes (never -Not, the one to replace);
# when all are taken, the one unused for the longest time. A typed name is always accepted: InUse tells
# that another device is using it now. A name drawn by an older version ('Zeus 42') loses its number.
# Returns @{ Ok; Name; InUse; Error }.
# Example: (Register-VoiceOperatorName -DeviceId 'k3x9ab12cd34').Name
function Register-VoiceOperatorName {
    param([Parameter(Mandatory)][string]$DeviceId, [string]$Name = '', [string]$Not = '')
    try {
        $box = @{ Name = ''; InUse = $false }
        $regNames = @(Get-VoiceRandomNames)
        $regDevice = $DeviceId; $regName = $Name.Trim(); $regNot = $Not; $regBox = $box
        Invoke-DbTransaction -Script {
            $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            $devices = ConvertFrom-VoiceOperatorDoc -Doc (Get-DbKeyValue -Key $script:VoiceOperatorsKey)
            foreach ($k in @($devices.Keys)) { if (($now - $devices[$k].at) -gt ($script:VoiceOperatorKeepDays * 86400)) { $devices.Remove($k) } }
            $others = @{}   # operator path -> last time another device showed it
            foreach ($k in $devices.Keys) {
                if ($k -eq $regDevice) { continue }
                $op = ConvertTo-VoiceOperatorPath -Operator $devices[$k].name
                if (-not $others.ContainsKey($op) -or $others[$op] -lt $devices[$k].at) { $others[$op] = [long]$devices[$k].at }
            }
            $pick = $regName
            if ($pick -match '^(.+) \d\d\z' -and ($regNames -contains $Matches[1] -or $script:VoiceOperatorNames -contains $Matches[1])) {
                $pick = $Matches[1]
                if ($others.ContainsKey((ConvertTo-VoiceOperatorPath -Operator $pick))) { $pick = '' }
            }
            if (-not $pick) {
                $pool = @($regNames | Where-Object { $_ -ne $regNot })
                if (-not $pool.Count) { $pool = @($regNames) }
                # Only a name another device used in the last $script:VoiceOperatorActiveSec is out of the draw: devices keep
                # their name 30 days, and the many pages opened once (tests, other browsers) would otherwise leave only the
                # last names of the list free. Uniform among the others.
                $free = @($pool | Where-Object { $p = ConvertTo-VoiceOperatorPath -Operator $_; -not ($others.ContainsKey($p) -and (($now - $others[$p]) -lt $script:VoiceOperatorActiveSec)) })
                $pick = if ($free.Count) { [string](Get-Random -InputObject $free) }
                        else { [string]($pool | Sort-Object { $others[(ConvertTo-VoiceOperatorPath -Operator $_)] } | Select-Object -First 1) }
            }
            $pickPath = ConvertTo-VoiceOperatorPath -Operator $pick
            $regBox.Name = $pick
            $regBox.InUse = $others.ContainsKey($pickPath) -and (($now - $others[$pickPath]) -lt $script:VoiceOperatorActiveSec)
            $mine = $devices[$regDevice]
            if (-not $mine -or $mine.name -cne $pick -or ($now - $mine.at) -ge $script:VoiceOperatorRefreshSec) {
                # The place and the profile belong to the device: a new name changes neither.
                $devices[$regDevice] = @{ name = $pick; at = $now; scope = $(if ($mine) { $mine.scope } else { 0 }); role = $(if ($mine) { $mine.role } else { $script:VoiceRoleDefault }) }
                Set-DbKeyValue -Key $script:VoiceOperatorsKey -Value @{ devices = $devices } -Depth 5
            }
        } | Out-Null
        return @{ Ok = $true; Name = [string]$box.Name; InUse = [bool]$box.InUse; Error = '' }
    } catch {
        Write-Log ("Register-VoiceOperatorName failed: {0}" -f $_.Exception.Message) -Level WARNING
        return @{ Ok = $false; Name = $Name; InUse = $false; Error = [string]$_.Exception.Message }
    }
}

# Operators known to the server (one entry per device that opened a Talk or capture page in the last
# 30 days), most recent first: @{ Device; Name; Path; At; Active; ScopeId; ScopeName; Role }. Active = seen in
# the last 15 minutes. ScopeId = the voice group the operator is in, 0 = global (talks to and
# hears everyone); a deleted group counts as global. Wrap in @(). Never throws.
# Example: @(Get-VoiceOperators) | Format-Table Name, Active, ScopeName
function Get-VoiceOperators {
    try {
        $devices = ConvertFrom-VoiceOperatorDoc -Doc (Get-DbKeyValue -Key $script:VoiceOperatorsKey)
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $entries = @($devices.GetEnumerator() | Where-Object { ($now - $_.Value.at) -le ($script:VoiceOperatorKeepDays * 86400) })
        $names = @{}
        if (@($entries | Where-Object { [int]$_.Value.scope -gt 0 }).Count) { foreach ($g in @(Get-VoiceGroups)) { $names[[int]$g.Id] = [string]$g.Name } }
        return @($entries | Sort-Object { -[long]$_.Value.at } | ForEach-Object {
            $scope = [int]$_.Value.scope
            if (-not $names.ContainsKey($scope)) { $scope = 0 }
            [PSCustomObject]@{
                Device = $_.Name; Name = [string]$_.Value.name; Path = (ConvertTo-VoiceOperatorPath -Operator ([string]$_.Value.name))
                At = [long]$_.Value.at; Active = (($now - [long]$_.Value.at) -lt $script:VoiceOperatorActiveSec)
                ScopeId = $scope; ScopeName = $(if ($scope) { $names[$scope] } else { '' }); Role = $_.Value.role
            }
        })
    } catch {
        Write-Log ("Get-VoiceOperators failed: {0}" -f $_.Exception.Message) -Level WARNING
        return @()
    }
}

# Puts an operator (a device of Get-VoiceOperators) in one voice group, or back in the global section with
# -GroupId 0: an operator is always in exactly one place. -ByDevice = the device that asks (web page), checked
# with Test-VoicePermission; the console passes none. Returns @{ Ok; Error }. Never throws.
# Example: Set-VoiceOperatorScope -DeviceId 'k3x9ab12cd' -GroupId 2
function Set-VoiceOperatorScope {
    param([Parameter(Mandatory)][string]$DeviceId, [Parameter(Mandatory)][int]$GroupId, [string]$ByDevice = '')
    try {
        $all = @(Get-VoiceOperators)
        $target = $all | Where-Object { $_.Device -ceq $DeviceId } | Select-Object -First 1
        if (-not $target) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'OperatorUnknown' -Fallback 'Unknown operator.') } }
        if (-not (Test-VoicePermission -DeviceId $ByDevice -Action 'operators.move')) {
            return @{ Ok = $false; Error = (Get-VoiceText -Key 'NotAllowed' -Fallback 'Your profile does not allow this.') }
        }
        $group = $null
        if ($GroupId -gt 0) {
            $group = @(Get-VoiceGroups) | Where-Object { $_.Id -eq $GroupId } | Select-Object -First 1
            if (-not $group) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.') } }
        }
        $scopeDevice = $DeviceId; $scopeGroup = [Math]::Max(0, $GroupId)
        Invoke-DbTransaction -Script {
            $devices = ConvertFrom-VoiceOperatorDoc -Doc (Get-DbKeyValue -Key $script:VoiceOperatorsKey)
            if ($devices.ContainsKey($scopeDevice)) { $devices[$scopeDevice].scope = $scopeGroup }
            Set-DbKeyValue -Key $script:VoiceOperatorsKey -Value @{ devices = $devices } -Depth 5
        } | Out-Null
        Write-Log ("Voice: operator '{0}' is now {1}" -f $target.Name, $(if ($group) { "limited to group '" + $group.Name + "'" } else { 'global' })) -Level INFO
        return @{ Ok = $true; Error = '' }
    } catch {
        Write-Log ("Set-VoiceOperatorScope failed: {0}" -f $_.Exception.Message) -Level WARNING
        return @{ Ok = $false; Error = [string]$_.Exception.Message }
    }
}

# Applies the scope of an operator to a talk or listen target. A global or unknown operator (console,
# Stream Deck name never seen) keeps the target. For a limited one "all" becomes its group, and another
# group or a headset outside its group is refused. Two devices under one name: the last seen decides.
# Returns @{ Ok; Type; Id; ScopeId; Error }.
# Example: Resolve-VoiceScopedTarget -Operator 'Coach A' -TargetType all   # -> group 1
function Resolve-VoiceScopedTarget {
    param([string]$Operator = '', [Parameter(Mandatory)][string]$TargetType, [int]$TargetId = 0)
    $res = @{ Ok = $true; Type = $TargetType; Id = $TargetId; ScopeId = 0; Error = '' }
    $path = ConvertTo-VoiceOperatorPath -Operator $Operator
    $me = @(Get-VoiceOperators) | Where-Object { $_.Path -eq $path } | Select-Object -First 1
    if (-not $me -or $me.ScopeId -le 0) { return $res }
    $res.ScopeId = [int]$me.ScopeId
    if ($TargetType -eq 'all') { $res.Type = 'group'; $res.Id = $res.ScopeId; return $res }
    if ($TargetType -eq 'group') { $res.Ok = ($TargetId -eq $res.ScopeId) }
    else {
        $group = @(Get-VoiceGroups) | Where-Object { $_.Id -eq $res.ScopeId } | Select-Object -First 1
        $res.Ok = ($group -and @($group.HeadsetIds) -contains $TargetId)
    }
    if (-not $res.Ok) { $res.Error = (Get-VoiceText -Key 'OutOfScope' -Fallback "{0} is limited to the group '{1}'.") -f $Operator, $me.ScopeName }
    return $res
}

# Reason of a headset left out of a listen, as text. Example: Get-VoiceListenSkipText -Reason 'offline'
function Get-VoiceListenSkipText {
    param([string]$Reason)
    if ($Reason -eq 'off') { return (Get-VoiceText -Key 'PttOffHeadset' -Fallback 'Push to talk is off on this headset.') }
    return (Get-VoiceText -Key 'HeadsetNotReachable' -Fallback 'The headset is not reachable over USB or WiFi ADB.')
}

# Headsets an operator can listen to in a target, and those it cannot with the reason:
# @{ Ok; Error; Rows = @(@{Id;Name}); Skipped = @(@{Id;Name;Reason}) } (Reason 'off' = push to talk
# off on the headset, 'offline' = not reachable over ADB). Used to listen to a group or to everyone.
# Example: (Resolve-VoiceListenTarget -TargetType group -TargetId 1).Rows
function Resolve-VoiceListenTarget {
    param([string]$Operator = '', [Parameter(Mandatory)][ValidateSet('headset', 'group', 'all')][string]$TargetType, [int]$TargetId = 0)
    $scoped = Resolve-VoiceScopedTarget -Operator $Operator -TargetType $TargetType -TargetId $TargetId
    if (-not $scoped.Ok) { return @{ Ok = $false; Error = $scoped.Error; Rows = @(); Skipped = @() } }
    $wanted = $null
    if ($scoped.Type -eq 'group') {
        $group = @(Get-VoiceGroups) | Where-Object { $_.Id -eq $scoped.Id } | Select-Object -First 1
        $wanted = if ($group) { @($group.HeadsetIds) } else { @() }
    } elseif ($scoped.Type -eq 'headset') { $wanted = @($scoped.Id) }
    $live = @{}
    foreach ($i in @(Get-HeadsetInfosMerged)) { if ($i) { $live[[string]$i.ID] = ([string]$i.ADBWifi -eq 'True') } }
    $rows = @(); $skipped = @()
    $cabled = @(Get-PublishedUsbDevices | ForEach-Object { [string]$_.Serial })
    foreach ($h in @(Get-KnownHeadsets)) {
        $id = [int]$h.ID
        if ($null -ne $wanted -and $wanted -notcontains $id) { continue }
        $item = @{ Id = $id; Name = [string]$h.Name; Reason = '' }
        if (-not (Get-HeadsetVoiceEnabled -HeadsetId $id)) { $item.Reason = 'off' }
        elseif (-not $live[[string]$id] -and $cabled -notcontains [string]$h.SerialNumber) { $item.Reason = 'offline' }
        if ($item.Reason) { $skipped += $item } else { $rows += $item }
    }
    return @{ Ok = $true; Error = ''; Rows = $rows; Skipped = $skipped }
}

# The mediamtx path prefix of every headset microphone ('mic/'). Example: Get-VoiceMicPathPrefix
function Get-VoiceMicPathPrefix {
    return $script:VoiceMicPathPrefix
}

# The mediamtx path of a headset microphone: 'mic/<restream path name>'.
# Example: Get-VoiceMicPath -HeadsetName 'Quest 3 Manu'   # -> mic/quest_3_manu
function Get-VoiceMicPath {
    param([Parameter(Mandatory)][string]$HeadsetName)
    return ($script:VoiceMicPathPrefix + (ConvertTo-RestreamPathName -HeadsetName $HeadsetName))
}

# $true for a group name of 1 to 40 characters (after trimming) without control characters.
# Example: Test-VoiceGroupName -Name 'Team red'   # -> $true
function Test-VoiceGroupName {
    param([string]$Name)
    if ($null -eq $Name) { return $false }
    $n = $Name.Trim()
    if ($n.Length -lt 1 -or $n.Length -gt $script:VoiceGroupNameMaxLen) { return $false }
    if ($n -match '[\x00-\x1F\x7F]') { return $false }
    return $true
}

# $true for a '#rrggbb' colour. Example: Test-VoiceGroupColor -Color '#3b82f6'   # -> $true
function Test-VoiceGroupColor {
    param([string]$Color)
    if ($null -eq $Color) { return $false }
    return ($Color -match $script:VoiceGroupColorPattern)
}

# Registry row (ID, Name, IPAddress) -> @{ Id; Name; Ip }, or $null when the headset has no real
# address (placeholder 127.0.0.x or empty). Example: ConvertTo-VoiceTargetRow -Row $headsetRow
function ConvertTo-VoiceTargetRow {
    param($Row)
    if (-not $Row) { return $null }
    $ip = [string]$Row.IPAddress
    $unknown = $false
    if (Get-Command Test-UnknownIp -ErrorAction SilentlyContinue) { $unknown = [bool](Test-UnknownIp -IPAddress $ip) }
    elseif (-not $ip.Trim()) { $unknown = $true }
    if ($unknown) { return $null }
    return [PSCustomObject]@{ Id = [int]$Row.ID; Name = [string]$Row.Name; Ip = $ip }
}


# ---- groups ----------------------------------------------------------------------------------

# All voice groups in display order with their members:
# @{ Id; Name; Color; SortOrder; HeadsetIds; Headsets = @(@{ Id; Name }) }. Wrap in @().
# Example: @(Get-VoiceGroups) | ForEach-Object { '{0}: {1}' -f $_.Name, ($_.HeadsetIds -join ',') }
function Get-VoiceGroups {
    if (-not $script:VoiceGroupReportDone) { $script:VoiceGroupReportDone = $true; [void](Write-VoiceGroupMembershipReport) }
    $groups  = @(Invoke-DbQuery -Name 'voice_groups.list')
    $members = @(Invoke-DbQuery -Name 'voice_group_members.list')
    $byGroup = @{}
    foreach ($m in $members) {
        $gid = [string][int]$m.group_id
        if (-not $byGroup.ContainsKey($gid)) { $byGroup[$gid] = New-Object System.Collections.Generic.List[object] }
        $byGroup[$gid].Add([PSCustomObject]@{ Id = [int]$m.headset_id; Name = [string]$m.headset_name })
    }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($g in $groups) {
        $gid = [string][int]$g.id
        $list = if ($byGroup.ContainsKey($gid)) { $byGroup[$gid].ToArray() } else { @() }
        $out.Add([PSCustomObject]@{
            Id         = [int]$g.id
            Name       = [string]$g.name
            Color      = [string]$g.color
            SortOrder  = [int]$g.sort_order
            HeadsetIds = @($list | ForEach-Object { $_.Id })
            Headsets   = $list
        })
    }
    return $out.ToArray()
}

# Logs, once, the memberships migration 014 removed (a headset that was in several groups keeps only the most
# recently added one) and empties that list. Called by the first Get-VoiceGroups of a process. Returns the number of
# memberships reported; never throws. Example: Write-VoiceGroupMembershipReport
function Write-VoiceGroupMembershipReport {
    try {
        $rows = @(Invoke-DbQuery -Name 'voice_group_members.dropped_list')
        if ($rows.Count -eq 0) { return 0 }
        foreach ($r in $rows) {
            Write-Log ("Voice groups: '{0}' (id {1}) was in several groups; it stays in '{2}' and was removed from '{3}' (id {4})." -f [string]$r.headset_name, [int]$r.headset_id, [string]$r.kept_group_name, [string]$r.group_name, [int]$r.group_id) -Level WARNING
        }
        Invoke-DbNonQuery -Name 'voice_group_members.dropped_clear' | Out-Null
        return $rows.Count
    } catch {
        Write-Log ("Write-VoiceGroupMembershipReport failed: {0}" -f $_.Exception.Message) -Level WARNING
        return 0
    }
}

# Creates a voice group. Returns @{ Ok; Id; Error }.
# Example: New-VoiceGroup -Name 'Team red' -Color '#ef4444'
function New-VoiceGroup {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Name,
        [string]$Color = $script:VoiceGroupColorDefault
    )
    $n = ([string]$Name).Trim()
    if (-not (Test-VoiceGroupName -Name $n)) {
        return @{ Ok = $false; Id = 0; Error = (Get-VoiceText -Key 'GroupNameInvalid' -Fallback 'The group name must be 1 to 40 characters.') }
    }
    if (-not (Test-VoiceGroupColor -Color $Color)) {
        return @{ Ok = $false; Id = 0; Error = (Get-VoiceText -Key 'GroupColorInvalid' -Fallback 'The group colour must look like #3b82f6.') }
    }
    try {
        if (@(Invoke-DbQuery -Name 'voice_groups.find_by_name' -Parameters @{ name = $n }).Count -gt 0) {
            return @{ Ok = $false; Id = 0; Error = (Get-VoiceText -Key 'GroupExists' -Fallback 'A group with this name already exists.') }
        }
        $next = [int](Invoke-DbScalar -Name 'voice_groups.next_sort')
        Invoke-DbNonQuery -Name 'voice_groups.insert' -Parameters @{ name = $n; color = $Color.ToLowerInvariant(); sort_order = $next } | Out-Null
        $row = @(Invoke-DbQuery -Name 'voice_groups.find_by_name' -Parameters @{ name = $n }) | Select-Object -First 1
        Write-Log ("Voice group '{0}' created" -f $n) -Level INFO
        return @{ Ok = $true; Id = [int]$row.id; Error = '' }
    } catch {
        Write-Log ("New-VoiceGroup failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Id = 0; Error = [string]$_.Exception.Message }
    }
}

# Changes the name, colour and/or display order of a group (only the given parameters change).
# Returns @{ Ok; Error }. Example: Set-VoiceGroup -Id 2 -Name 'Team blue' -Color '#3b82f6'
function Set-VoiceGroup {
    param(
        [Parameter(Mandatory)][int]$Id,
        [string]$Name,
        [string]$Color,
        [int]$SortOrder
    )
    try {
        $cur = @(Invoke-DbQuery -Name 'voice_groups.get' -Parameters @{ id = $Id }) | Select-Object -First 1
        if (-not $cur) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.') } }
        $newName  = if ($PSBoundParameters.ContainsKey('Name'))  { ([string]$Name).Trim() } else { [string]$cur.name }
        $newColor = if ($PSBoundParameters.ContainsKey('Color')) { [string]$Color } else { [string]$cur.color }
        $newSort  = if ($PSBoundParameters.ContainsKey('SortOrder')) { [int]$SortOrder } else { [int]$cur.sort_order }
        if (-not (Test-VoiceGroupName -Name $newName)) {
            return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupNameInvalid' -Fallback 'The group name must be 1 to 40 characters.') }
        }
        if (-not (Test-VoiceGroupColor -Color $newColor)) {
            return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupColorInvalid' -Fallback 'The group colour must look like #3b82f6.') }
        }
        $other = @(Invoke-DbQuery -Name 'voice_groups.find_by_name' -Parameters @{ name = $newName }) | Select-Object -First 1
        if ($other -and [int]$other.id -ne $Id) {
            return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupExists' -Fallback 'A group with this name already exists.') }
        }
        Invoke-DbNonQuery -Name 'voice_groups.update' -Parameters @{ id = $Id; name = $newName; color = $newColor.ToLowerInvariant(); sort_order = $newSort } | Out-Null
        return @{ Ok = $true; Error = '' }
    } catch {
        Write-Log ("Set-VoiceGroup failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Error = [string]$_.Exception.Message }
    }
}

# Deletes a group (its member rows go by ON DELETE CASCADE). Returns @{ Ok; Error }.
# Example: Remove-VoiceGroup -Id 2
function Remove-VoiceGroup {
    param([Parameter(Mandatory)][int]$Id)
    try {
        $cur = @(Invoke-DbQuery -Name 'voice_groups.get' -Parameters @{ id = $Id }) | Select-Object -First 1
        if (-not $cur) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.') } }
        Invoke-DbNonQuery -Name 'voice_groups.delete' -Parameters @{ id = $Id } | Out-Null
        [void](Set-VoiceConference -Type group -Id $Id -On $false -By 'group deleted')
        Write-Log ("Voice group '{0}' deleted" -f $cur.name) -Level INFO
        return @{ Ok = $true; Error = '' }
    } catch {
        Write-Log ("Remove-VoiceGroup failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Error = [string]$_.Exception.Message }
    }
}

# Replaces the member set of a group in one transaction. Ids of unknown headsets are ignored. A headset is in one
# group at most (migration 014): a listed headset that was in another group is moved out of it.
# Returns @{ Ok; Count; Moved = @(@{ HeadsetId; FromGroupId }); Error }. Example: Set-VoiceGroupMembers -GroupId 2 -HeadsetIds @(1, 4, 7)
function Set-VoiceGroupMembers {
    param(
        [Parameter(Mandatory)][int]$GroupId,
        [AllowEmptyCollection()][int[]]$HeadsetIds = @()
    )
    try {
        if (@(Invoke-DbQuery -Name 'voice_groups.get' -Parameters @{ id = $GroupId }).Count -eq 0) {
            return @{ Ok = $false; Count = 0; Moved = @(); Error = (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.') }
        }
        $ids = @($HeadsetIds | Sort-Object -Unique)
        $voiceGroupId = $GroupId
        $voiceIds = $ids
        $voiceMoved = New-Object System.Collections.Generic.List[object]
        Invoke-DbTransaction -Script {
            Invoke-DbNonQuery -Name 'voice_group_members.clear' -Parameters @{ group_id = $voiceGroupId } | Out-Null
            foreach ($hid in $voiceIds) {
                $old = @(Invoke-DbQuery -Name 'voice_group_members.group_of' -Parameters @{ headset_id = [int]$hid }) | Select-Object -First 1
                if ($old) { $voiceMoved.Add(@{ HeadsetId = [int]$hid; FromGroupId = [int]$old.group_id }) }
                Invoke-DbNonQuery -Name 'voice_group_members.leave_others' -Parameters @{ group_id = $voiceGroupId; headset_id = [int]$hid } | Out-Null
                Invoke-DbNonQuery -Name 'voice_group_members.add' -Parameters @{ group_id = $voiceGroupId; headset_id = [int]$hid } | Out-Null
            }
        } | Out-Null
        foreach ($mv in $voiceMoved) { Write-Log ("Voice groups: headset {0} moved from group {1} to group {2}" -f $mv.HeadsetId, $mv.FromGroupId, $GroupId) -Level INFO }
        $count = @(@(Get-VoiceGroups) | Where-Object { $_.Id -eq $GroupId } | ForEach-Object { $_.HeadsetIds }).Count
        return @{ Ok = $true; Count = $count; Moved = $voiceMoved.ToArray(); Error = '' }
    } catch {
        Write-Log ("Set-VoiceGroupMembers failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Count = 0; Moved = @(); Error = [string]$_.Exception.Message }
    }
}

# Puts one headset in a group. A headset is in one group at most (migration 014): when it was in another group it is
# MOVED (taken out of the old one in the same transaction). Returns @{ Ok; FromGroupId (0 = was in no other group);
# Error }; an unknown group or headset is refused. Example: Add-VoiceGroupMember -GroupId 2 -HeadsetId 5
function Add-VoiceGroupMember {
    param([Parameter(Mandatory)][int]$GroupId, [Parameter(Mandatory)][int]$HeadsetId)
    try {
        if (@(Invoke-DbQuery -Name 'voice_groups.get' -Parameters @{ id = $GroupId }).Count -eq 0) {
            return @{ Ok = $false; FromGroupId = 0; Error = (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.') }
        }
        if (@(Invoke-DbQuery -Name 'headsets.get_by_id' -Parameters @{ id = $HeadsetId }).Count -eq 0) {
            return @{ Ok = $false; FromGroupId = 0; Error = (Get-VoiceText -Key 'HeadsetUnknown' -Fallback 'Unknown headset.') }
        }
        $old = @(Invoke-DbQuery -Name 'voice_group_members.group_of' -Parameters @{ headset_id = $HeadsetId }) | Select-Object -First 1
        $from = if ($old -and [int]$old.group_id -ne $GroupId) { [int]$old.group_id } else { 0 }
        $voiceGroupId = $GroupId; $voiceHeadsetId = $HeadsetId
        Invoke-DbTransaction -Script {
            Invoke-DbNonQuery -Name 'voice_group_members.leave_others' -Parameters @{ group_id = $voiceGroupId; headset_id = $voiceHeadsetId } | Out-Null
            Invoke-DbNonQuery -Name 'voice_group_members.add' -Parameters @{ group_id = $voiceGroupId; headset_id = $voiceHeadsetId } | Out-Null
        } | Out-Null
        if ($from) { Write-Log ("Voice groups: headset {0} moved from group {1} to group {2}" -f $HeadsetId, $from, $GroupId) -Level INFO }
        return @{ Ok = $true; FromGroupId = $from; Error = '' }
    } catch {
        Write-Log ("Add-VoiceGroupMember failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; FromGroupId = 0; Error = [string]$_.Exception.Message }
    }
}

# Removes one headset from one group. Returns @{ Ok; Error }.
# Example: Remove-VoiceGroupMember -GroupId 2 -HeadsetId 5
function Remove-VoiceGroupMember {
    param([Parameter(Mandatory)][int]$GroupId, [Parameter(Mandatory)][int]$HeadsetId)
    try {
        Invoke-DbNonQuery -Name 'voice_group_members.remove' -Parameters @{ group_id = $GroupId; headset_id = $HeadsetId } | Out-Null
        return @{ Ok = $true; Error = '' }
    } catch {
        Write-Log ("Remove-VoiceGroupMember failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Error = [string]$_.Exception.Message }
    }
}


# ---- target resolution -----------------------------------------------------------------------

# The headsets a talk request addresses, as @(@{ Id; Name; Ip }) (headsets without a real
# address are left out). -Type headset|group|all. -Headsets overrides the registry list (tests).
# Wrap in @(). Example: @(Resolve-VoiceTarget -Type group -Id 2) | ForEach-Object { $_.Name }
function Resolve-VoiceTarget {
    param(
        [Parameter(Mandatory)][ValidateSet('headset', 'group', 'all')][string]$Type,
        [int]$Id = 0,
        [array]$Headsets = $null
    )
    $rows = @()
    switch ($Type) {
        'group' {
            $rows = @(Invoke-DbQuery -Name 'voice_group_members.targets' -Parameters @{ group_id = $Id })
        }
        'headset' {
            $all = if ($null -ne $Headsets) { @($Headsets) } else { @(Get-KnownHeadsets) }
            $rows = @($all | Where-Object { [string]$_.ID -eq [string]$Id })
        }
        default {
            $rows = if ($null -ne $Headsets) { @($Headsets) } else { @(Get-KnownHeadsets) }
        }
    }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($r in $rows) {
        $t = ConvertTo-VoiceTargetRow -Row $r
        if ($t) { $out.Add($t) }
    }
    return $out.ToArray()
}

# Display name of a talk target: the headset name, the group name, or 'All headsets'.
# Example: Get-VoiceTargetLabel -Type group -Id 2
function Get-VoiceTargetLabel {
    param(
        [Parameter(Mandatory)][ValidateSet('headset', 'group', 'all')][string]$Type,
        [int]$Id = 0,
        [array]$Rows = @()
    )
    switch ($Type) {
        'all'   { return (Get-VoiceText -Key 'TargetAll' -Fallback 'All headsets') }
        'group' {
            $g = @(Invoke-DbQuery -Name 'voice_groups.get' -Parameters @{ id = $Id }) | Select-Object -First 1
            if ($g) { return [string]$g.name }
            return ('#{0}' -f $Id)
        }
        default {
            $r = @($Rows) | Select-Object -First 1
            if ($r) { return [string]$r.Name }
            return ('#{0}' -f $Id)
        }
    }
}


# The rows whose headset is connected now: its VRHM Companion reported within -MaxAgeSec (default 30 s,
# the window of Get-HeadsetVoiceIssue). An announcement is sent only to these, so a disconnected headset
# never gets it late. -IsConnected (scriptblock taking the id) overrides the test (tests). Wrap in @().
# Example: @(Select-VoiceConnectedRows -Rows @(Resolve-VoiceTarget -Type all)) | ForEach-Object { $_.Name }
function Select-VoiceConnectedRows {
    param(
        [array]$Rows = @(),
        [int]$MaxAgeSec = 30,
        [scriptblock]$IsConnected = $null
    )
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($Rows)) {
        if (-not $r) { continue }
        $ok = $false
        try {
            if ($IsConnected) { $ok = [bool](& $IsConnected ([int]$r.Id)) }
            else { $ok = [bool](Get-CompanionTelemetry -HeadsetId ([int]$r.Id) -MaxAgeSec $MaxAgeSec) }
        } catch { $ok = $false }
        if ($ok) { $out.Add($r) }
    }
    return $out.ToArray()
}


# ---- per-headset on / off switch -------------------------------------------------------------
# Push to talk can be switched off for one headset, in its Companion app or from here. The headset
# owns the value (telemetry field voiceEnabled, Companion 1.7.1+); the app_kv row
# headset_voice_enabled_<id> = { enabled; at; pending } holds the last change made from VRHM.
# pending = the headset has not taken it yet: it is then sent again in the answer to its next
# telemetry push. An off headset is never talked to, whatever its Companion version.

# The last change made from VRHM, @{ Enabled; At; Pending }, or $null when none. Memo 1 s.
# Example: Get-HeadsetVoiceWish -HeadsetId 3
function Get-HeadsetVoiceWish {
    param([Parameter(Mandatory)][int]$HeadsetId, [switch]$NoMemo)
    if ($HeadsetId -le 0) { return $null }
    if (-not $script:HeadsetVoiceMemo) { $script:HeadsetVoiceMemo = @{} }
    $m = $script:HeadsetVoiceMemo[$HeadsetId]
    if (-not $NoMemo -and $m -and ([datetime]::UtcNow - $m.At).TotalSeconds -lt 1) { return $m.Val }
    $val = $null
    try {
        $raw = Get-DbKeyValue -Key ('headset_voice_enabled_{0}' -f $HeadsetId)
        if ($raw -and $null -ne $raw.enabled) {
            $val = @{ Enabled = [bool]$raw.enabled; At = (ConvertTo-CompanionUtc -Text $raw.at); Pending = [bool]$raw.pending }
        }
    } catch { $val = $null }
    $script:HeadsetVoiceMemo[$HeadsetId] = @{ At = [datetime]::UtcNow; Val = $val }
    return $val
}

# Pure. The switch in effect from the VRHM change (-Wish, see Get-HeadsetVoiceWish) and the value the
# headset reported (-Reported, observed at -ReportedAt): a change not delivered yet wins, otherwise
# the most recent of the two, and on when neither exists.
# Example: Resolve-HeadsetVoiceEnabled -Wish $null -Reported $false -ReportedAt $utc   # -> $false
function Resolve-HeadsetVoiceEnabled {
    param($Wish, $Reported, $ReportedAt)
    if ($Wish -and $Wish.Pending) { return [bool]$Wish.Enabled }
    if ($null -eq $Reported) { if ($Wish) { return [bool]$Wish.Enabled } else { return $true } }
    if ($Wish -and $Wish.At -and $ReportedAt -and $Wish.At -gt $ReportedAt) { return [bool]$Wish.Enabled }
    return [bool]$Reported
}

# Whether push to talk is on for one headset (default on). Never throws.
# Example: if (-not (Get-HeadsetVoiceEnabled -HeadsetId 3)) { ... }
function Get-HeadsetVoiceEnabled {
    param([Parameter(Mandatory)][int]$HeadsetId, [switch]$NoMemo)
    try {
        $rep = $null; $repAt = $null
        $doc = Get-CompanionTelemetryDoc -HeadsetId $HeadsetId
        if ($doc -and $doc.PSObject.Properties['voiceEnabled'] -and $null -ne $doc.voiceEnabled) {
            $rep = [bool]$doc.voiceEnabled
            if ($doc.obs) { $repAt = ConvertTo-CompanionUtc -Text $doc.obs.voiceEnabled }
        }
        return (Resolve-HeadsetVoiceEnabled -Wish (Get-HeadsetVoiceWish -HeadsetId $HeadsetId -NoMemo:$NoMemo) -Reported $rep -ReportedAt $repAt)
    } catch { return $true }
}

# Whether a talk to this headset can work right now: push to talk and MediaMTX on, the switch of the
# headset on, and a Companion with the voice feature (1.5 or later) that reported recently. Read by
# the status routes for the push to talk button of the capture pages. Never throws.
# Example: Test-HeadsetPttReady -HeadsetId 10
function Test-HeadsetPttReady {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try {
        if (-not [bool](Get-VoiceSetting -Name 'enabled') -or -not [bool]$global:mediamtxEnabled) { return $false }
        $tel = Get-CompanionTelemetry -HeadsetId $HeadsetId
        if (-not $tel -or -not $tel._cap) { return $false }
        $v = [version]'0.0'
        if (-not [version]::TryParse((([string]$tel._cap.appVersion) -replace '[^0-9.].*$', ''), [ref]$v)) { return $false }
        if ($v -lt [version]'1.5') { return $false }
        return (Get-HeadsetVoiceEnabled -HeadsetId $HeadsetId)
    } catch { return $false }
}

# Pure. Why talking with a headset that is online cannot fully work: '' (nothing wrong), 'off' (push to talk switched
# off on it), 'missing' (no Companion app), 'foreign' (the app reports to another VRHM server), 'silent' (the app is
# installed but does not report), 'old' (older than -MinVersion: no microphone, no conference).
# -Fresh = the app reported recently, -AppVersion = the last version it reported, -NotInstalled = adb found no app.
# Example: Resolve-HeadsetVoiceIssue -Fresh $true -AppVersion '1.4.3'   # -> old
function Resolve-HeadsetVoiceIssue {
    param([bool]$Fresh, [string]$AppVersion = '', [bool]$VoiceOn = $true, [bool]$NotInstalled, [bool]$Foreign, [version]$MinVersion = $script:VoiceConfMinVersion)
    if (-not $Fresh) {
        if ($NotInstalled -or -not $AppVersion) { if ($Foreign) { return 'foreign' } else { return 'missing' } }
        if ($Foreign) { return 'foreign' }
        return 'silent'
    }
    $v = [version]'0.0'
    if (-not [version]::TryParse(($AppVersion -replace '[^0-9.].*$', ''), [ref]$v) -or $v -lt $MinVersion) { return 'old' }
    if (-not $VoiceOn) { return 'off' }
    return ''
}

# The same for one registered headset, with the text an operator reads: @{ Code; Text }, both '' when talk can work.
# Text names the reason, what to do, and a running or failed automatic update. Only meaningful while the headset is
# online. Read by /api/headsets-status (warning sign of the Talk page) and the Voice menu. Never throws.
# Example: (Get-HeadsetVoiceIssue -HeadsetId 9).Text
function Get-HeadsetVoiceIssue {
    param([Parameter(Mandatory)][int]$HeadsetId)
    $out = @{ Code = ''; Text = '' }
    try {
        # 30 s: one late report is no reason for a warning.
        $tel = Get-CompanionTelemetry -HeadsetId $HeadsetId -MaxAgeSec 30
        $version = [string](Get-CompanionCapability -HeadsetId $HeadsetId).AppVersion
        $owner = Get-CompanionOwnerState -HeadsetId $HeadsetId
        $update = Get-CompanionUpdateSummary -HeadsetId $HeadsetId
        $out.Code = Resolve-HeadsetVoiceIssue -Fresh ([bool]$tel) -AppVersion $version -VoiceOn (Get-HeadsetVoiceEnabled -HeadsetId $HeadsetId) -NotInstalled ($update.action -eq 'install' -and $update.state -ne 'ok') -Foreign ($owner -and [string]$owner.state -eq 'foreign')
        $out.Text = switch ($out.Code) {
            'off'     { Get-VoiceText -Key 'PttOffHeadset' -Fallback 'Push to talk is off on this headset.' }
            'missing' { Get-VoiceText -Key 'IssueMissing' -Fallback 'No talk: the VRHM Companion app is not installed. Install it from the headset settings page.' }
            'foreign' { Get-VoiceText -Key 'IssueForeign' -Fallback 'No talk: the VRHM Companion app is attached to another VRHM server. Adopt the headset from its settings page.' }
            'silent'  { Get-VoiceText -Key 'IssueSilent' -Fallback 'No talk: the VRHM Companion app does not answer. Open it on the headset, or install it again from the headset settings page.' }
            'old'     { (Get-VoiceText -Key 'IssueOld' -Fallback 'VRHM Companion {0} is too old, {1} is needed. Update it from the headset settings page.') -f $(if ($version) { $version } else { '?' }), $script:VoiceConfMinVersion.ToString() }
            default   { '' }
        }
        if ($out.Code -in @('missing', 'old', 'silent') -and $update.state -in @('updating', 'waiting', 'retry', 'failed') -and $update.text) { $out.Text += ' ' + $update.text }
    } catch { $out = @{ Code = ''; Text = '' } }
    return $out
}

# Ids of the registered headsets whose push to talk is off. Wrap in @().
# Example: @(Get-VoiceOffHeadsetIds) -contains 3
function Get-VoiceOffHeadsetIds {
    return @(@(Get-KnownHeadsets) | Where-Object { $_ -and -not (Get-HeadsetVoiceEnabled -HeadsetId ([int]$_.ID)) } | ForEach-Object { [int]$_.ID })
}

# Writes the app_kv row of the switch. Internal.
function Save-HeadsetVoiceWish {
    param([int]$HeadsetId, [bool]$Enabled, [bool]$Pending, [string]$At)
    Set-DbKeyValue -Key ('headset_voice_enabled_{0}' -f $HeadsetId) -Value ([PSCustomObject]@{ enabled = $Enabled; at = $At; pending = $Pending })
    if ($script:HeadsetVoiceMemo) { $script:HeadsetVoiceMemo.Remove($HeadsetId) }
}

# Switches push to talk on or off for one headset (registry row): stored first, then sent to its
# Companion (POST /voice/enabled), which also stops a voice that is playing. Returns
# @{ Ok; Applied; Error }: Ok = stored, VRHM follows it from now on; Applied = the headset took it
# now, otherwise it is sent again when the headset reports. Never throws.
# Example: Set-HeadsetVoiceEnabled -Headset $row -Enabled $false
function Set-HeadsetVoiceEnabled {
    param([Parameter(Mandatory)]$Headset, [Parameter(Mandatory)][bool]$Enabled)
    $res = @{ Ok = $false; Applied = $false; Error = '' }
    try {
        $id = [int]$Headset.ID
        if ($id -le 0) { $res.Error = (Get-VoiceText -Key 'HeadsetUnknown' -Fallback 'Unknown headset.'); return $res }
        $at = [datetime]::UtcNow.ToString('o')
        Save-HeadsetVoiceWish -HeadsetId $id -Enabled $Enabled -Pending $true -At $at
        $res.Ok = $true
        $row = ConvertTo-VoiceTargetRow -Row $Headset
        if ($row) {
            $r = @(Send-VoiceCompanion -Rows @($row) -Path '/voice/enabled' -Body @{ enabled = $Enabled }) | Select-Object -First 1
            if ($r -and [bool]$r.Ok) {
                Save-HeadsetVoiceWish -HeadsetId $id -Enabled $Enabled -Pending $false -At $at
                $res.Applied = $true
            } else {
                $res.Error = ConvertTo-VoiceCompanionError -Raw $r
                # An older Companion has no switch: stop what it may be playing, VRHM then leaves it alone.
                if (-not $Enabled -and $r -and [int]$r.Status -eq 404) { [void](Send-VoiceCompanion -Rows @($row) -Path '/voice/stop' -Body @{}) }
            }
        }
        if (-not $res.Applied -and -not $res.Error) { $res.Error = (Get-VoiceText -Key 'DeliveryUnreachable' -Fallback 'no answer') }
        Write-Log ("Voice: push to talk {0} for {1}{2}" -f $(if ($Enabled) { 'on' } else { 'off' }), $Headset.Name, $(if ($res.Applied) { '' } else { ' (not taken by the headset yet)' })) -Level INFO
    } catch {
        $res.Error = [string]$_.Exception.Message
    }
    return $res
}

# Called for every telemetry push: the value to send back to the headset ($true / $false) while a
# change made from VRHM is not applied there, else $null. Clears the pending mark once the headset
# reports the wanted value. Never throws. Example: $v = Sync-HeadsetVoiceWish -HeadsetId 3
function Sync-HeadsetVoiceWish {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try {
        $w = Get-HeadsetVoiceWish -HeadsetId $HeadsetId
        if (-not $w -or -not $w.Pending) { return $null }
        $w = Get-HeadsetVoiceWish -HeadsetId $HeadsetId -NoMemo
        if (-not $w -or -not $w.Pending) { return $null }
        $doc = Get-CompanionTelemetryDoc -HeadsetId $HeadsetId
        if ($doc -and $doc.PSObject.Properties['voiceEnabled'] -and $null -ne $doc.voiceEnabled -and [bool]$doc.voiceEnabled -eq $w.Enabled) {
            $at = if ($w.At) { $w.At.ToString('o') } else { [datetime]::UtcNow.ToString('o') }
            Save-HeadsetVoiceWish -HeadsetId $HeadsetId -Enabled $w.Enabled -Pending $false -At $at
            return $null
        }
        return [bool]$w.Enabled
    } catch { return $null }
}

# Forgets the switch of a removed headset. Called by Remove-Headset. Never throws.
# Example: Remove-HeadsetVoiceEnabled -HeadsetId 3
function Remove-HeadsetVoiceEnabled {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try { Remove-DbKeyValue -Key ('headset_voice_enabled_{0}' -f $HeadsetId) } catch { }
    if ($script:HeadsetVoiceMemo) { $script:HeadsetVoiceMemo.Remove($HeadsetId) }
}


# ---- cross-process state ---------------------------------------------------------------------

# Reads the voice_state document as @{ epoch; operators; listens; pushes }; the three sections
# are hashtables of hashtable entries keyed by operator path / headset id / operator path.
# epoch counts emergency stops (see Stop-VoiceAll). Internal. Example: $s = Get-VoiceStateData; $s.listens.Count
function Get-VoiceStateData {
    $state = @{ epoch = 0; operators = @{}; listens = @{}; pushes = @{}; stops = @{}; micFails = @{}; warm = @{}; readyMics = @{} }
    $raw = $null
    try { $raw = Get-DbKeyValue -Key $script:VoiceStateKey } catch { $raw = $null }
    if (-not $raw) { return $state }
    if ($raw.PSObject.Properties['epoch'] -and $null -ne $raw.epoch) { $state.epoch = [int]$raw.epoch }
    foreach ($section in @('operators', 'listens', 'pushes', 'stops', 'micFails', 'warm', 'readyMics')) {
        $prop = $raw.PSObject.Properties[$section]
        if (-not $prop -or -not $prop.Value) { continue }
        foreach ($p in $prop.Value.PSObject.Properties) {
            $entry = @{}
            foreach ($f in $p.Value.PSObject.Properties) { $entry[[string]$f.Name] = $f.Value }
            $state[$section][[string]$p.Name] = $entry
        }
    }
    return $state
}

# The emergency-stop counter of the voice state. A start reads it before it spawns or calls
# anything and checks it again when it records its work; a change means Stop-VoiceAll ran in
# between and the start must undo what it did. Example: $e0 = Get-VoiceEpoch
function Get-VoiceEpoch {
    return [int](Get-VoiceStateData).epoch
}

# Writes the voice_state document. Internal. Example: Save-VoiceStateData -State $s
function Save-VoiceStateData {
    param([Parameter(Mandatory)][hashtable]$State)
    Set-DbKeyValue -Key $script:VoiceStateKey -Value $State -Depth 6
}

# Read-modify-write of the state in ONE transaction: -Edit receives the state hashtable and
# mutates it. Two runspaces editing at once cannot lose each other's change. Internal.
# Example: Edit-VoiceState -Edit { param($s) $s.listens.Remove('3') }
function Edit-VoiceState {
    param([Parameter(Mandatory)][scriptblock]$Edit)
    $voiceEdit = $Edit
    Invoke-DbTransaction -Script {
        $voiceState = Get-VoiceStateData
        & $voiceEdit $voiceState
        Save-VoiceStateData -State $voiceState
    } | Out-Null
}

# $true when a process with this id exists, carries this name and (when -StartTicks is given)
# started at that time (UTC ticks, 2 s tolerance): guards against a recycled pid.
# Example: Test-VoiceProcessAlive -ProcessId 4321 -Name 'ffmpeg' -StartTicks 639000000000000000
function Test-VoiceProcessAlive {
    param([int]$ProcessId, [string]$Name, [long]$StartTicks = 0)
    if ($ProcessId -le 0) { return $false }
    try {
        $p = [System.Diagnostics.Process]::GetProcessById($ProcessId)
        if ($p.HasExited) { return $false }
        if ($Name -and ($p.ProcessName -ne $Name)) { return $false }
        if ($StartTicks -gt 0) {
            if ([Math]::Abs($p.StartTime.ToUniversalTime().Ticks - $StartTicks) -gt $script:VoiceStartToleranceTicks) { return $false }
        }
        return $true
    } catch { return $false }
}

# Start time of a process as UTC ticks (0 when unreadable), stored next to each pid.
# Example: Get-VoiceProcessStamp -Process $proc
function Get-VoiceProcessStamp {
    param($Process)
    try { return [long]$Process.StartTime.ToUniversalTime().Ticks } catch { return [long]0 }
}

# Kills a process only when its name AND start time still match what was recorded. Never throws.
# Example: Stop-VoiceProcess -ProcessId 4321 -Name 'scrcpy' -StartTicks 639000000000000000
function Stop-VoiceProcess {
    param([int]$ProcessId, [string]$Name, [long]$StartTicks = 0)
    if (-not (Test-VoiceProcessAlive -ProcessId $ProcessId -Name $Name -StartTicks $StartTicks)) { return }
    try { [System.Diagnostics.Process]::GetProcessById($ProcessId).Kill() } catch { }
}

# $true when a listen entry of the voice state is alive: a 'starting' claim whose owner process
# lives and is younger than 60 s, an active entry whose scrcpy AND ffmpeg processes live, or one sent by
# the headset app (source 'companion') whose stream is still published.
# Example: Test-VoiceListenEntryAlive -Entry $state.listens['3']
function Test-VoiceListenEntryAlive {
    param($Entry)
    if (-not $Entry) { return $false }
    if ([string]$Entry['state'] -eq 'starting') {
        if ((Get-VoiceAgeSec -Stamp ([string]$Entry.startedAt)) -gt $script:VoiceListenClaimSec) { return $false }
        return (Test-VoiceProcessAlive -ProcessId ([int]$Entry['ownerPid']))
    }
    if ([string]$Entry['source'] -eq 'companion') { return (Test-VoiceMicStreamAlive -MicPath ([string]$Entry.micPath)) }
    return ((Test-VoiceProcessAlive -ProcessId ([int]$Entry.scrcpyPid) -Name 'scrcpy' -StartTicks ([long]$Entry['scrcpyStart'])) -and
            (Test-VoiceProcessAlive -ProcessId ([int]$Entry.ffmpegPid) -Name 'ffmpeg' -StartTicks ([long]$Entry['ffmpegStart'])))
}

# $false once mediamtx has listed the stream of a headset app as not published for VoiceMicLostSec. An
# unreadable media server counts as alive. One API read per 2 s in each process. -Now reads again and gives no
# grace time: each runspace times the loss by itself, so one that looks for the first time would call a dead
# stream alive. Never throws. Example: Test-VoiceMicStreamAlive -MicPath 'mic/q3_blue'
function Test-VoiceMicStreamAlive {
    param([string]$MicPath, [switch]$Now)
    $at = [datetime]::UtcNow
    if (-not $script:VoiceMicSeen) { $script:VoiceMicSeen = @{ At = [datetime]::MinValue; States = $null; Lost = @{} } }
    $m = $script:VoiceMicSeen
    if ($Now -or ($at - $m.At).TotalSeconds -ge 2) {
        # A runspace without restream.ps1 cannot read mediamtx: unknown, so the stream counts as alive.
        $m.States = $(if (Get-Command Get-MediaMtxPathStates -ErrorAction SilentlyContinue) { Get-MediaMtxPathStates -TimeoutMs 400 } else { $null })
        $m.At = $at
    }
    if (-not $m.States -or ($m.States[$MicPath] -and [bool]$m.States[$MicPath].Ready)) { [void]$m.Lost.Remove($MicPath); return $true }
    if (-not $m.Lost.ContainsKey($MicPath)) { $m.Lost[$MicPath] = $at }
    return (-not $Now -and ($at - $m.Lost[$MicPath]).TotalSeconds -lt $script:VoiceMicLostSec)
}

# Current voice state, READ ONLY (no write, no kill; stale cleanup is Invoke-VoiceStateMaintenance):
# operator sessions, live listens (State 'starting' or 'active') and live PC microphone pushes.
# Lost = headset ids whose headset app stopped sending without a stop from VRHM.
# Returns @{ Operators; Listens; Lost; Pushes; MaxTalkSec } with PascalCase objects. Never throws.
# Example: (Get-VoiceState).Operators | ForEach-Object { $_.Operator }
function Get-VoiceState {
    $result = @{ Operators = @(); Listens = @(); Lost = @(); Pushes = @(); MaxTalkSec = $script:VoicePttMaxTalkSec }
    try {
        $state = Get-VoiceStateData
        $result.Operators = @($state.operators.Keys | Where-Object { -not (Test-VoiceEntryExpired -Entry $state.operators[$_]) } | Sort-Object | ForEach-Object {
            $e = $state.operators[$_]
            [PSCustomObject]@{
                Operator = [string]$e.operator; Path = [string]$e.path
                TargetType = [string]$e.targetType; TargetId = [int]$e.targetId; TargetName = [string]$e.targetName
                HeadsetIds = @(@($e.headsetIds) | ForEach-Object { [int]$_ }); Announce = [bool]$e['announce']; Hush = [bool]($e['announce'] -or $e['hush'])
                StartedAt = [string]$e.startedAt; ElapsedSec = (Get-VoiceAgeSec -Stamp ([string]$(if ($e['since']) { $e['since'] } else { $e.startedAt })))
            }
        })
        $result.Listens = @($state.listens.Keys | Where-Object { Test-VoiceListenEntryAlive -Entry $state.listens[$_] } | Sort-Object { [int]$_ } | ForEach-Object {
            $e = $state.listens[$_]
            [PSCustomObject]@{
                HeadsetId = [int]$e.headsetId; Name = [string]$e.name; MicPath = [string]$e.micPath
                State = $(if ([string]$e['state'] -eq 'starting') { 'starting' } else { 'active' })
                Source = $(if ($e['source']) { [string]$e['source'] } else { 'scrcpy' }); Fallback = [string]$e['fallback']
                ScrcpyPid = [int]$e.scrcpyPid; FfmpegPid = [int]$e.ffmpegPid
                StartedAt = [string]$e.startedAt; RecordFile = [string]$e.recordFile
            }
        })
        $result.Lost = @($state.listens.Keys | Where-Object { [string]$state.listens[$_]['source'] -eq 'companion' -and -not (Test-VoiceListenEntryAlive -Entry $state.listens[$_]) } | ForEach-Object { [int]$_ })
        $result.Pushes = @($state.pushes.Keys | Where-Object { Test-VoiceProcessAlive -ProcessId ([int]$state.pushes[$_].pid) -Name 'ffmpeg' -StartTicks ([long]$state.pushes[$_]['pidStart']) } | Sort-Object | ForEach-Object {
            $e = $state.pushes[$_]
            [PSCustomObject]@{ Operator = [string]$e.operator; Path = [string]$e.path; Pid = [int]$e.pid; Source = [string]$e.source; StartedAt = [string]$e.startedAt }
        })
    } catch {
        Write-Log ("Get-VoiceState failed: {0}" -f $_.Exception.Message) -Level WARNING
    }
    return $result
}

# Stale-entry cleanup of the voice state (Get-VoiceState itself never writes). Dead listens
# (a process gone, or a claim whose owner is gone) are stopped and removed, dead PC microphone
# pushes removed, and an operator session older than the safety net is removed AFTER its
# headsets were sent /voice/stop (660 s: the Companion ends a talk itself after 600 s). Called by every start, by stops and by the console menu.
# Returns the number of entries removed. Never throws. Example: Invoke-VoiceStateMaintenance
# Pure. True when a voice entry has an end ('until', a sound) that has passed. Example: Test-VoiceEntryExpired -Entry $e
function Test-VoiceEntryExpired {
    param($Entry)
    $u = [string]$Entry['until']
    if (-not $u) { return $false }
    try { return ([datetime]::Parse($u, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() -lt [datetime]::UtcNow) } catch { return $false }
}

function Invoke-VoiceStateMaintenance {
    $removed = 0
    try {
        $state = Get-VoiceStateData
        $staleOps = @($state.operators.Keys | Where-Object { (Get-VoiceAgeSec -Stamp ([string]$state.operators[$_].startedAt)) -gt $script:VoiceOperatorSafetyNetSec -or (Test-VoiceEntryExpired -Entry $state.operators[$_]) })
        $deadListens = @($state.listens.Keys | Where-Object { -not (Test-VoiceListenEntryAlive -Entry $state.listens[$_]) })
        $deadPushes = @($state.pushes.Keys | Where-Object { -not (Test-VoiceProcessAlive -ProcessId ([int]$state.pushes[$_].pid) -Name 'ffmpeg' -StartTicks ([long]$state.pushes[$_]['pidStart'])) })
        $staleWarm = @($state.warm.Keys | Where-Object { (Get-VoiceAgeSec -Stamp ([string]$state.warm[$_].at)) -gt $script:VoiceWarmMaxAgeSec })
        foreach ($k in $staleWarm) {
            $talkIds = @(if ($state.operators[$k]) { @($state.operators[$k].headsetIds) | ForEach-Object { [int]$_ } })
            $ids = @(@($state.warm[$k].headsetIds) | ForEach-Object { [int]$_ } | Where-Object { $talkIds -notcontains $_ })
            $rows = @(Resolve-VoiceTarget -Type all | Where-Object { $ids -contains $_.Id })
            [void](Send-VoiceCompanion -Rows $rows -Path '/voice/stop' -Body @{ path = [string]$k })
            Write-Log ("Voice: ready link {0} not renewed for {1} s, closed on {2} headset(s)" -f $k, $script:VoiceWarmMaxAgeSec, $rows.Count) -Level INFO
        }
        if ($staleWarm.Count -gt 0) { $voiceWarm = $staleWarm; Edit-VoiceState -Edit { param($s) foreach ($k in $voiceWarm) { [void]$s.warm.Remove($k) } }; [void](Sync-VoiceReadyMics) }
        if ($staleOps.Count -eq 0 -and $deadListens.Count -eq 0 -and $deadPushes.Count -eq 0) { return $staleWarm.Count }
        foreach ($k in $staleOps) {
            $ids = @(@($state.operators[$k].headsetIds) | ForEach-Object { [int]$_ })
            $rows = @(Resolve-VoiceTarget -Type all | Where-Object { $ids -contains $_.Id })
            [void](Send-VoiceStopOrReady -Rows $rows -Path ([string]$k))
            if (Test-VoiceEntryExpired -Entry $state.operators[$k]) { Write-Log ("Voice: sound {0} ended" -f $k) -Level DEBUG }
            else { Write-Log ("Voice: operator session {0} older than {1} s stopped and removed" -f $k, $script:VoiceOperatorSafetyNetSec) -Level WARNING }
        }
        foreach ($k in $deadListens) {
            if ([string]$state.listens[$k]['source'] -eq 'companion') { Set-VoiceMicFailure -HeadsetId ([int]$k) -Reason 'the stream of the headset app stopped' }
            [void](Stop-VoiceListen -HeadsetId ([int]$k))
            Write-Log ("Voice: listen on headset {0} ended (a process is gone) - entry removed" -f $k) -Level INFO
        }
        foreach ($k in $deadPushes) { [void](Stop-VoicePcMicPush -Path ([string]$k)) }
        $voiceOps = $staleOps
        Edit-VoiceState -Edit { param($s) foreach ($k in $voiceOps) { [void]$s.operators.Remove($k) } }
        $removed = $staleOps.Count + $deadListens.Count + $deadPushes.Count
    } catch {
        Write-Log ("Invoke-VoiceStateMaintenance failed: {0}" -f $_.Exception.Message) -Level WARNING
    }
    return $removed
}

# Invoke-VoiceStateMaintenance at most every -EverySec seconds (default 30) per process, for a timer
# (the VRMonitor slow tick). Skipped while Talk is disabled. Returns the number of entries removed,
# or -1 when it did not run. Never throws. Example: Invoke-VoiceStateMaintenanceTick -EverySec 30
function Invoke-VoiceStateMaintenanceTick {
    param([int]$EverySec = 30)
    try {
        $now = [datetime]::UtcNow
        if ($script:VoiceMaintenanceLastTick -and ($now - $script:VoiceMaintenanceLastTick).TotalSeconds -lt $EverySec) { return -1 }
        $script:VoiceMaintenanceLastTick = $now
        if (-not [bool](Get-VoiceSetting -Name 'enabled')) { return -1 }
        $n = Invoke-VoiceStateMaintenance
        $n += Stop-VoiceUnheardListens
        if ($n -gt 0) { Write-Log ("Voice: periodic clean-up removed {0} entr(y/ies)" -f $n) -Level DEBUG }
        return $n
    } catch { return -1 }
}

# Pure. The listens nobody hears: active (not starting), older than -MinAgeSec, not recording,
# not in a conference, and whose microphone path had no reader at this check AND the previous one
# (-Seen: hashtable headset id -> count, kept by the caller). Returns the headset ids.
# Example: Get-VoiceUnheardListenIds -Listens (Get-VoiceState).Listens -Paths (Get-MediaMtxPathStates) -Seen $seen
function Get-VoiceUnheardListenIds {
    param([object[]]$Listens = @(), $Paths, [hashtable]$Seen = @{}, [int]$MinAgeSec = 60, [int[]]$ConferenceIds = @())
    $out = @()
    $live = @{}
    foreach ($l in @($Listens)) {
        if (-not $l) { continue }
        $k = [string]$l.HeadsetId
        $live[$k] = 1
        $p = if ($Paths) { $Paths[[string]$l.MicPath] } else { $null }
        $unheard = $Paths -and [string]$l.State -ne 'starting' -and -not [string]$l.RecordFile -and ($ConferenceIds -notcontains [int]$l.HeadsetId) -and
            (Get-VoiceAgeSec -Stamp ([string]$l.StartedAt)) -ge $MinAgeSec -and (-not $p -or [int]$p.Readers -eq 0)
        if ($unheard) { $Seen[$k] = [int]$Seen[$k] + 1; if ($Seen[$k] -ge 2) { $out += [int]$l.HeadsetId } }
        else { [void]$Seen.Remove($k) }
    }
    foreach ($k in @($Seen.Keys)) { if (-not $live[$k]) { [void]$Seen.Remove($k) } }
    return @($out)
}

# Stops the listens nobody has heard for two timer checks (a page that closed without its stop):
# the headset microphone would otherwise stream for nothing. Returns the number stopped. Never throws.
# Example: Stop-VoiceUnheardListens
function Stop-VoiceUnheardListens {
    try {
        if (-not $script:VoiceUnheardSeen) { $script:VoiceUnheardSeen = @{} }
        $listens = @((Get-VoiceState).Listens)
        if ($listens.Count -eq 0) { $script:VoiceUnheardSeen.Clear(); return 0 }
        $paths = Get-MediaMtxPathStates
        if ($null -eq $paths) { return 0 }
        $conf = @($listens | Where-Object { try { Test-VoiceConferenceMember -HeadsetId ([int]$_.HeadsetId) } catch { $true } } | ForEach-Object { [int]$_.HeadsetId })
        $ids = @(Get-VoiceUnheardListenIds -Listens $listens -Paths $paths -Seen $script:VoiceUnheardSeen -ConferenceIds $conf)
        foreach ($id in $ids) {
            [void](Stop-VoiceListen -HeadsetId $id)
            [void]$script:VoiceUnheardSeen.Remove([string]$id)
            Write-Log ("Voice: listen on headset {0} stopped - nobody heard it for a minute" -f $id) -Level INFO
        }
        return $ids.Count
    } catch { return 0 }
}

# Converts Invoke-CompanionPostMany results to the per-headset result objects
# @{ headsetId; name; ok; error; ms}. Internal. Example: ConvertTo-VoiceResults -Raw $r -Rows $rows
function ConvertTo-VoiceResults {
    param([array]$Raw, [array]$Rows)
    $names = @{}
    foreach ($r in $Rows) { $names[[string]$r.Id] = [string]$r.Name }
    return @(@($Raw) | ForEach-Object {
        [ordered]@{
            headsetId = [int]$_.Key
            name      = [string]$names[[string]$_.Key]
            ok        = [bool]$_.Ok
            error     = (ConvertTo-VoiceCompanionError -Raw $_)
            ms        = [int]$_.Ms
        }
    })
}

# Operator text of a failed Companion call: an HTTP 404 means the Companion app answers but has
# no voice API (installed version older than 1.5.0, or a build without it), which deserves a
# clear "update the Companion" instead of "HTTP 404". HTTP 403 = push to talk was switched off in
# the headset. Other errors are returned unchanged.
# Example: ConvertTo-VoiceCompanionError -Raw @{ Ok = $false; Status = 404; Error = 'HTTP 404' }
function ConvertTo-VoiceCompanionError {
    param($Raw)
    if ($null -eq $Raw -or [bool]$Raw.Ok) { return '' }
    if ([int]$Raw.Status -eq 404) {
        return (Get-VoiceText -Key 'CompanionNoVoice' -Fallback 'The VRHM Companion on this headset has no voice support: update the Companion (headset settings, Install VRHM Companion).')
    }
    if ([int]$Raw.Status -eq 403) { return (Get-VoiceText -Key 'PttOffHeadset' -Fallback 'Push to talk is off on this headset.') }
    return [string]$Raw.Error
}

# Operator text of a talk start no headset accepted. Pure. One reason shared by every headset (for
# example "update the Companion") is shown as it is; different reasons are listed with the headset
# name, at most 3. A reason that is not an answer of the Companion (timeout, refused) stays
# "No headset answered.". -Results = the rows of ConvertTo-VoiceResults, -Raw = the same calls as
# returned by Invoke-CompanionPostMany (HTTP status).
# Example: Get-VoiceStartError -Results $results -Raw $raw
function Get-VoiceStartError {
    param([array]$Results, [array]$Raw)
    $none = Get-VoiceText -Key 'NoHeadsetReached' -Fallback 'No headset answered.'
    $answered = @{}
    foreach ($x in @($Raw)) { if ($x -and [int]$x.Status -gt 0) { $answered[[string]$x.Key] = $true } }
    $told = @(@($Results) | Where-Object { $_ -and -not $_.ok -and $_.error -and $answered.ContainsKey([string]$_.headsetId) })
    if ($told.Count -eq 0) { return $none }
    $reasons = @($told | ForEach-Object { [string]$_.error } | Select-Object -Unique)
    if ($reasons.Count -eq 1 -and $told.Count -eq @($Results).Count) { return $reasons[0] }
    return (@($told | Select-Object -First 3 | ForEach-Object { '{0}: {1}' -f $_.name, $_.error }) -join ' ')
}

# Parallel POST of one body to the Companion of each row (default port of the companion calls,
# companion_timeout_ms timeout). Headsets that reported recently (Get-CompanionTelemetry) and those in
# -ReachedIds (they accepted the talk) are waited for; the others only get a short grace, so an
# offline headset of a group does not delay the talk of the others. Internal.
# Example: Send-VoiceCompanion -Rows $rows -Path '/voice/stop' -Body @{ path = 'ptt/op-manu' }
function Send-VoiceCompanion {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Rows,
        [Parameter(Mandatory)][string]$Path,
        [hashtable]$Body = @{},
        [int[]]$ReachedIds = @()
    )
    if (@($Rows).Count -eq 0) { return @() }
    $wait = @()
    if (@($Rows).Count -gt 1) {
        $wait = @(@($Rows) | Where-Object { $ReachedIds -contains [int]$_.Id -or (Get-CompanionTelemetry -HeadsetId ([int]$_.Id)) } | ForEach-Object { [string]$_.Id })
    }
    # The voice level of each headset (Get-VoiceHeadsetLevel): an announcement is never below its own floor.
    $perHeadset = ($Path -eq '/voice/play' -and $Body.ContainsKey('minVolumePct'))
    $levels = if ($perHeadset) { Get-VoiceLevels } else { $null }
    $requests = @(@($Rows) | ForEach-Object {
        $b = $Body
        if ($perHeadset) {
            $b = $Body.Clone()
            $lv = Get-VoiceHeadsetLevel -HeadsetId ([int]$_.Id) -Kind speaker -Levels $levels
            $b.minVolumePct = $(if ($Body['exclusive']) { [Math]::Max($script:VoiceAnnounceMinVolPct, $lv) } else { $lv })
        }
        @{ Key = $_.Id; IP = $_.Ip; Path = $Path; Body = $b }
    })
    return @(Invoke-CompanionPostMany -Requests $requests -WaitKeys $wait -TimeoutMs ([int](Get-VoiceSetting -Name 'companion_timeout_ms')))
}


# Lowers the voice of one talk on some of its headsets only, for -HoldMs; the headset then gives it back slowly
# (2 dB/s). -GainDb 0 = at once. Only headsets of a running talk of -Path are asked. Used by the Talk page when it hears
# its own voice come back (voice_near.js), and by hand from a script. Returns @{ Ok; Sent = ids; Error }.
# Example: Set-VoiceReduction -Path 'ptt/op-manu-ab12cd' -HeadsetIds 10 -GainDb -20
function Set-VoiceReduction {
    param([Parameter(Mandatory)][string]$Path, [int[]]$HeadsetIds = @(), [double]$GainDb = -20, [int]$HoldMs = 15000)
    $entry = (Get-VoiceStateData).operators[$Path]
    if (-not $entry) { return @{ Ok = $false; Sent = @(); Error = 'this operator is not talking' } }
    $mine = @(@($entry.headsetIds) | ForEach-Object { [int]$_ })
    $rows = @(Resolve-VoiceTarget -Type all | Where-Object { $HeadsetIds -contains [int]$_.Id -and $mine -contains [int]$_.Id })
    if ($rows.Count -eq 0) { return @{ Ok = $false; Sent = @(); Error = 'no headset of this talk' } }
    $raw = @(Send-VoiceCompanion -Rows $rows -Path '/voice/reduce' -Body @{ path = $Path; db = [Math]::Min(0, [Math]::Max(-40, $GainDb)); holdMs = [Math]::Min(60000, [Math]::Max(0, $HoldMs)) })
    $sent = @($raw | Where-Object { [bool]$_.Ok } | ForEach-Object { [int]$_.Key })
    return @{ Ok = ($sent.Count -gt 0); Sent = $sent; Error = $(if ($sent.Count) { '' } else { 'the headset did not answer (Companion 1.8.0 needed)' }) }
}

# ---- delivery feedback (is each headset really hearing the operator?) -------------------------

# Pure. Delivery verdict of ONE headset from its Companion /voice/status session of the operator
# path. Returns 'heard' (playing, packets arriving, output level above VoiceHeardLevelDb, or no
# level reported by a Companion older than 1.5.1), 'silent' (playing and receiving, but the voice
# is near silence: muted or wrong microphone, or the operator is not speaking), 'waiting'
# (connecting, waiting for the stream, or no recent packet), 'error' (session failed),
# 'idle' (the headset does not play this path), 'novoice' (Companion without voice API, HTTP 404)
# or 'unreachable' (no answer).
# Example: Get-VoiceDeliveryStatus -Session $sess -Status 200 -ErrorText ''
function Get-VoiceDeliveryStatus {
    param($Session, [int]$Status = 200, [string]$ErrorText = '')
    if ($Status -eq 404) { return 'novoice' }
    if ($ErrorText) { return 'unreachable' }
    if ($null -eq $Session) { return 'idle' }
    $state = [string]$Session.state
    if ($state -eq 'ERROR') { return 'error' }
    if ($state -ne 'PLAYING') { return 'waiting' }
    $ago = $Session.lastPacketAgoMs
    if ($null -eq $ago -or [double]$ago -gt $script:VoiceDeliveryFreshMs) { return 'waiting' }
    $level = $null
    if ($Session.PSObject -and $Session.PSObject.Properties['levelDb']) { $level = $Session.levelDb }
    elseif ($Session -is [hashtable] -and $Session.ContainsKey('levelDb')) { $level = $Session['levelDb'] }
    # A voice lowered on purpose (talker next to the headset) is not silence: judge it as it came.
    if ($null -ne $level -and ([double]$level - (Get-VoiceReductionDb -Session $Session)) -lt $script:VoiceHeardLevelDb) { return 'silent' }
    return 'heard'
}

# How much a headset lowers this voice because its talker is close, in dB (0 or lower; 0 with an older
# Companion). Pure. Example: Get-VoiceReductionDb -Session $sess
function Get-VoiceReductionDb {
    param($Session)
    $v = $null
    if ($Session -is [hashtable]) { $v = $Session['reductionDb'] }
    elseif ($Session -and $Session.PSObject.Properties['reductionDb']) { $v = $Session.reductionDb }
    if ($null -eq $v) { return 0 }
    return [Math]::Min(0, [int]$v)
}

# What each headset of an operator's talk session is receiving right now: one parallel
# GET /voice/status per target headset (short timeout), reduced to a verdict per headset
# (Get-VoiceDeliveryStatus) plus the raw counters. -Path overrides the operator path (the console
# uses ptt/op-console). Returns @{ Ok; Active; Path; Headsets = @([ordered]@{ headsetId; name;
# status; state; packets; lost; underruns; levelDb; lastPacketAgoMs; error }); Summary =
# @{ heard; silent; waiting; failed; total } }. Active is $false when the operator is not talking.
# Example: (Get-VoiceDelivery -Operator 'manu').Summary.heard
function Get-VoiceDelivery {
    param(
        [string]$Operator = $script:VoiceOperatorDefault,
        [string]$Path = ''
    )
    if (-not $Path) { $Path = ConvertTo-VoiceOperatorPath -Operator $Operator }
    $out = @{ Ok = $true; Active = $false; Path = $Path; Headsets = @(); Summary = @{ heard = 0; silent = 0; waiting = 0; failed = 0; total = 0 } }
    try {
        $state = Get-VoiceStateData
        $entry = $state.operators[$Path]
        if (-not $entry) { return $out }
        $ids = @(@($entry.headsetIds) | ForEach-Object { [string]$_ })
        $rows = @(Resolve-VoiceTarget -Type all | Where-Object { $ids -contains [string]$_.Id })
        $out.Active = $true
        if ($rows.Count -eq 0) { return $out }
        $timeout = [Math]::Min([int](Get-VoiceSetting -Name 'companion_timeout_ms'), $script:VoiceDeliveryTimeoutMs)
        # A headset that did not answer recently is not asked again before VoiceDeliveryRetrySec:
        # an offline headset would otherwise hold every poll for the whole timeout.
        $now = Get-Date
        $ask = @($rows | Where-Object { -not ($script:VoiceDeliveryDown.ContainsKey([string]$_.Id) -and $script:VoiceDeliveryDown[[string]$_.Id] -gt $now) })
        $requests = @($ask | ForEach-Object { @{ Key = $_.Id; IP = $_.Ip; Path = '/voice/status'; Method = 'GET' } })
        $raw = if ($requests.Count) { @(Invoke-CompanionPostMany -Requests $requests -TimeoutMs $timeout) } else { @() }
        $byKey = @{}
        foreach ($r in $raw) {
            $byKey[[string]$r.Key] = $r
            if ([int]$r.Status -eq 0 -and -not [bool]$r.Ok) { $script:VoiceDeliveryDown[[string]$r.Key] = $now.AddSeconds($script:VoiceDeliveryRetrySec) }
            else { [void]$script:VoiceDeliveryDown.Remove([string]$r.Key) }
        }
        $list = New-Object System.Collections.Generic.List[object]
        foreach ($row in $rows) {
            $r = $byKey[[string]$row.Id]
            $sess = $null
            $err = ''
            $status = 0
            if ($r) {
                $status = [int]$r.Status
                $err = if ([bool]$r.Ok) { '' } else { ConvertTo-VoiceCompanionError -Raw $r }
                if ($r.Response -and $r.Response.PSObject.Properties['sessions']) {
                    $sess = @(@($r.Response.sessions) | Where-Object { $_ -and [string]$_.path -eq $Path }) | Select-Object -First 1
                }
            } else { $err = (Get-VoiceText -Key 'DeliveryUnreachable' -Fallback 'no answer') }
            $verdict = Get-VoiceDeliveryStatus -Session $sess -Status $status -ErrorText $err
            $level = $null
            if ($sess -and $sess.PSObject.Properties['levelDb']) { $level = $sess.levelDb }
            $list.Add([ordered]@{
                headsetId       = [int]$row.Id
                name            = [string]$row.Name
                status          = $verdict
                state           = $(if ($sess) { [string]$sess.state } else { '' })
                packets         = $(if ($sess) { [int64]$sess.packets } else { 0 })
                lost            = $(if ($sess) { [int64]$sess.lost } else { 0 })
                underruns       = $(if ($sess) { [int64]$sess.underruns } else { 0 })
                levelDb         = $level
                reductionDb     = (Get-VoiceReductionDb -Session $sess)
                lastPacketAgoMs = $(if ($sess) { $sess.lastPacketAgoMs } else { $null })
                error           = $err
            })
            switch ($verdict) {
                'heard'   { $out.Summary.heard++ }
                'silent'  { $out.Summary.silent++ }
                'waiting' { $out.Summary.waiting++ }
                default   { $out.Summary.failed++ }
            }
        }
        $out.Summary.total = $list.Count
        $out.Headsets = $list.ToArray()
    } catch {
        Write-Log ("Get-VoiceDelivery failed: {0}" -f $_.Exception.Message) -Level WARNING
        $out.Ok = $false
    }
    return $out
}

# One line of text from a Get-VoiceDelivery result, for the console:
# '1/2 headsets hear you - Q3 BLUE: hears you, Q3 RED: no answer'. '' when not talking.
# Example: Format-VoiceDeliveryText -Delivery (Get-VoiceDelivery -Operator 'console')
function Format-VoiceDeliveryText {
    param($Delivery)
    if ($null -eq $Delivery -or -not [bool]$Delivery.Active) { return '' }
    $words = @{
        heard       = (Get-VoiceText -Key 'DeliveryHeard' -Fallback 'hears you')
        silent      = (Get-VoiceText -Key 'DeliverySilent' -Fallback 'receives silence')
        waiting     = (Get-VoiceText -Key 'DeliveryWaiting' -Fallback 'waiting for audio')
        error       = (Get-VoiceText -Key 'DeliveryError' -Fallback 'not receiving')
        idle        = (Get-VoiceText -Key 'DeliveryIdle' -Fallback 'not playing')
        novoice     = (Get-VoiceText -Key 'DeliveryNoVoice' -Fallback 'Companion without voice')
        unreachable = (Get-VoiceText -Key 'DeliveryUnreachable' -Fallback 'no answer')
    }
    $s = $Delivery.Summary
    $head = (Get-VoiceText -Key 'DeliverySummary' -Fallback '{0}/{1} headsets hear you') -f [int]$s.heard, [int]$s.total
    $parts = @(@($Delivery.Headsets) | ForEach-Object {
        $w = $words[[string]$_.status]; if (-not $w) { $w = [string]$_.status }
        if ([int]$_.reductionDb -lt 0) { $w += ' ' + ((Get-VoiceText -Key 'DeliveryReduced' -Fallback '(near you, {0} dB)') -f [int]$_.reductionDb) }
        '{0}: {1}' -f $_.name, $w
    })
    if ($parts.Count -eq 0) { return $head }
    return ('{0} - {1}' -f $head, ($parts -join ', '))
}


# ---- push to talk ----------------------------------------------------------------------------

# Starts a talk session: every target headset Companion is asked IN PARALLEL to play the
# operator's path (POST /voice/play). The operator voice itself is published to that path by
# the browser (web) or by Start-VoicePcMicPush / Send-VoiceTestTone. Returns
# @{ Ok; Disabled; Path; Error; Results = @(@{ headsetId; name; ok; error; ms }); Skipped = names of
# the headsets left out because their push to talk is off }; Ok when at least one headset answered. Switching target without a stop first stops the headsets that
# are no longer targeted. If an emergency stop (Stop-VoiceAll) happened while the requests were
# in flight, the headsets reached are stopped again and nothing is recorded. -VoiceId = the page that
# talks (ConvertTo-VoiceTalkPath). -Renew = a phone call goes on: the headsets are told again without the chime (each
# ends a talk 10 minutes after the last request), the elapsed time goes on, and a talk that was ended meanwhile is not
# started again (Gone = $true).
# Example: Start-VoicePtt -Operator 'manu' -TargetType group -TargetId 2
# The /voice/play body of an operator talk on -Path. -Ready = the same session kept ready between talks: no chime,
# the game is not lowered, a long maxSec. A later talk on the same path (same URL, transport and capture policy)
# updates that live session on the headset instead of opening a new RTSP session, so the voice is heard at once.
# Pure but for the settings. Example: Get-VoicePlayBody -Path 'ptt/op-manu-ab12cd' -Ready
function Get-VoicePlayBody {
    param([Parameter(Mandatory)][string]$Path, [switch]$Ready)
    $body = @{
        path         = $Path
        rtspPort     = [int]$global:mediamtxRtspPort
        transport    = [string](Get-VoiceSetting -Name 'transport')
        chime        = [bool](Get-VoiceSetting -Name 'chime')
        duck         = [bool](Get-VoiceSetting -Name 'duck')
        duckLevel    = [int](Get-VoiceSetting -Name 'duck_level')
        minVolumePct = [int](Get-VoiceSetting -Name 'headset_speaker_pct')   # per headset in Send-VoiceCompanion
        allowCapture = [bool](Get-VoiceSetting -Name 'operator_voice_in_stream')
        jitterMs     = [int](Get-VoiceSetting -Name 'jitter_ms')
    }
    if ($Ready) { $body.chime = $false; $body.duck = $false; $body.maxSec = $script:VoiceWarmMaxSec }
    return $body
}

# The ids of the headsets where the talk path -Path is kept ready (Set-VoiceReady). Example: Get-VoiceReadyIds -Path $p
function Get-VoiceReadyIds {
    param([Parameter(Mandatory)][string]$Path, [hashtable]$State)
    if (-not $State) { $State = Get-VoiceStateData }
    $w = $State.warm[$Path]
    if (-not $w) { return @() }
    return @(@($w.headsetIds) | ForEach-Object { [int]$_ })
}

# Ends a talk of -Path on -Rows: a headset where the path is kept ready goes back to its ready session (no game
# lowering, silence), the others get /voice/stop. A ready headset that does not take it is stopped. Returns the
# Invoke-CompanionPostMany results of all rows (Key = headset id). Internal.
# Example: Send-VoiceStopOrReady -Rows $rows -Path 'ptt/op-manu-ab12cd'
function Send-VoiceStopOrReady {
    param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Rows, [Parameter(Mandatory)][string]$Path, [int[]]$ReachedIds = @())
    $readyIds = @(Get-VoiceReadyIds -Path $Path)
    $ready = @(@($Rows) | Where-Object { $readyIds -contains [int]$_.Id })
    $stop = @(@($Rows) | Where-Object { $readyIds -notcontains [int]$_.Id })
    $raw = @()
    if ($ready.Count -gt 0) {
        $rr = @(Send-VoiceCompanion -Rows $ready -Path '/voice/play' -Body (Get-VoicePlayBody -Path $Path -Ready) -ReachedIds $ReachedIds)
        $okKeys = @($rr | Where-Object { [int]$_.Status -eq 200 } | ForEach-Object { [string]$_.Key })
        $raw += @($rr | Where-Object { $okKeys -contains [string]$_.Key })
        $stop += @($ready | Where-Object { $okKeys -notcontains [string]$_.Id })
    }
    if ($stop.Count -gt 0) { $raw += @(Send-VoiceCompanion -Rows $stop -Path '/voice/stop' -Body @{ path = $Path } -ReachedIds $ReachedIds) }
    return $raw
}

# The headsets whose microphone is kept ready (Sync-VoiceReadyMics), as ints. Example: Get-VoiceReadyMicIds
function Get-VoiceReadyMicIds {
    param([hashtable]$State)
    if (-not $State) { $State = Get-VoiceStateData }
    return @($State.readyMics.Keys | ForEach-Object { [int]$_ } | Sort-Object)
}

# Players' microphones kept ready (ADR-0059): while a voice link is kept ready on a headset (Set-VoiceReady), its
# headset app keeps sending its microphone to mediamtx mic/<name>, unheard, so a press (walkie-talkie) or a Listen
# is heard at once instead of after the app opens the microphone and connects (about 1 s). Only for a headset app
# 1.8 or newer whose microphone did not fail lately: never scrcpy (one capture process per headset on the PC).
# Off with PTT.ready_player_mics = false, with PTT.record_player_answers on (nothing unheard may be kept) or with
# PTT.headset_mic_source = scrcpy. A headset in a conference, or already listened to, is left to that session.
# Headsets no longer ready get /voice/mic/stop. Called by Set-VoiceReady, the maintenance and on its own.
# Returns @{ Ok; Ready = ids; Started = ids; Stopped = ids }. Never throws. Example: Sync-VoiceReadyMics
function Sync-VoiceReadyMics {
    param([hashtable]$State)
    $out = @{ Ok = $true; Ready = @(); Started = @(); Stopped = @() }
    try {
        if (-not $State) { $State = Get-VoiceStateData }
        $on = [bool](Get-VoiceSetting -Name 'enabled') -and [bool](Get-VoiceSetting -Name 'ready_player_mics') -and
              -not [bool](Get-VoiceSetting -Name 'record_player_answers') -and [string](Get-VoiceSetting -Name 'headset_mic_source') -ne 'scrcpy'
        $wantIds = @()
        if ($on) {
            $ids = @($State.warm.Values | ForEach-Object { @($_.headsetIds) + @($_['micIds']) } | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ } | Sort-Object -Unique)
            $conf = [bool](Get-Command -Name Test-VoiceConferenceMember -ErrorAction SilentlyContinue)
            $skip = @()
            foreach ($id in $ids) {
                if ($conf -and (Test-VoiceConferenceMember -HeadsetId $id)) { $skip += ('{0}: conference' -f $id); continue }
                $version = ''
                $tel = Get-CompanionTelemetry -HeadsetId $id
                if ($tel -and $tel._cap) { $version = [string]$tel._cap.appVersion }
                $failedAgo = [int]::MaxValue
                if ($State.micFails[[string]$id]) { $failedAgo = Get-VoiceAgeSec -Stamp ([string]$State.micFails[[string]$id].at) }
                if ((Resolve-VoiceMicSource -Setting 'auto' -AppVersion $version -FailedAgoSec $failedAgo) -eq 'companion') { $wantIds += $id }
                elseif ($failedAgo -lt $script:VoiceMicRetrySec) { $skip += ('{0}: microphone failed {1} s ago' -f $id, $failedAgo) }
                else { $skip += ('{0}: headset app {1}' -f $id, $(if ($version) { $version + ' (older than 1.8)' } else { 'not reporting' })) }
            }
            $skipText = ($skip -join ', ')
            if ($skipText -ne [string]$script:VoiceReadyMicSkip) {
                $script:VoiceReadyMicSkip = $skipText
                if ($skipText) { Write-Log ('Voice: player microphones not kept ready on {0}' -f $skipText) -Level INFO }
            }
            if ($wantIds.Count -gt 0 -and -not (Get-ExternalStreamAvailability).Available) { $wantIds = @() }
        }
        $rows = @(Resolve-VoiceTarget -Type all | Where-Object { $wantIds -contains [int]$_.Id })
        $start = @($rows | Where-Object { -not $State.listens[[string]$_.Id] })
        $okIds = @($rows | Where-Object { $State.listens[[string]$_.Id] } | ForEach-Object { [int]$_.Id })
        $micPaths = @{}
        foreach ($r in $rows) { $micPaths[[string]$r.Id] = Get-VoiceMicPath -HeadsetName ([string]$r.Name) }
        if ($start.Count -gt 0) {
            $requests = @($start | ForEach-Object { @{ Key = [string]$_.Id; IP = [string]$_.Ip; Path = '/voice/mic/start'; Body = (Get-VoiceListenMicBody -MicPath $micPaths[[string]$_.Id]) } })
            $failText = @()
            foreach ($a in @(Invoke-CompanionPostMany -Requests $requests -TimeoutMs ([int](Get-VoiceSetting -Name 'companion_timeout_ms')))) {
                if ($a.Ok) { $okIds += [int]$a.Key } else { $failText += ('{0}: {1}' -f $a.Key, $(if ($a.Error) { [string]$a.Error } else { 'HTTP ' + $a.Status })) }
            }
            $failText = ($failText -join ', ')
            if ($failText -and $failText -ne [string]$script:VoiceReadyMicFail) { Write-Log ('Voice: the headset app did not keep the microphone ready on {0}' -f $failText) -Level WARNING }
            $script:VoiceReadyMicFail = $failText
        }
        $old = @(Get-VoiceReadyMicIds -State $State)
        $conf2 = [bool](Get-Command -Name Test-VoiceConferenceMember -ErrorAction SilentlyContinue)
        $stop = @($old | Where-Object { $okIds -notcontains $_ -and -not $State.listens[[string]$_] -and -not ($conf2 -and (Test-VoiceConferenceMember -HeadsetId $_)) })
        if ($stop.Count -gt 0) {
            $stopRows = @(Resolve-VoiceTarget -Type all | Where-Object { $stop -contains [int]$_.Id })
            [void](Invoke-CompanionPostMany -Requests @($stopRows | ForEach-Object { @{ Key = [string]$_.Id; IP = [string]$_.Ip; Path = '/voice/mic/stop'; Body = @{} } }) -TimeoutMs 1000)
        }
        $okIds = @($okIds | Sort-Object -Unique)
        $voiceMics = @{}; $voiceNow = Get-VoiceNowText
        foreach ($id in $okIds) { $voiceMics[[string]$id] = @{ micPath = $micPaths[[string]$id]; at = $voiceNow } }
        Edit-VoiceState -Edit { param($s) $s.readyMics.Clear(); foreach ($k in $voiceMics.Keys) { $s.readyMics[$k] = $voiceMics[$k] } }
        $added = @($okIds | Where-Object { $old -notcontains $_ })
        if ($added.Count -gt 0 -or $stop.Count -gt 0) {
            Write-Log ("Voice: player microphones kept ready on {0} headset(s) (+{1} -{2})" -f $okIds.Count, $added.Count, $stop.Count) -Level INFO
        }
        $out.Ready = $okIds; $out.Started = $added; $out.Stopped = $stop
    } catch {
        Write-Log ("Sync-VoiceReadyMics failed: {0}" -f $_.Exception.Message) -Level WARNING
        $out.Ok = $false
    }
    return $out
}

# True when the headset app of -HeadsetId keeps a ready session muted until a talk is meant for it (telemetry
# capability voiceReadyMute). Without it a ready session plays every talk of the page on that headset, so it gets
# no ready link. Example: Test-VoiceReadyMuteSupported -HeadsetId 10
function Test-VoiceReadyMuteSupported {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try {
        $tel = Get-CompanionTelemetry -HeadsetId $HeadsetId
        return [bool]($tel -and $tel._cap -and $tel._cap.PSObject.Properties['voiceReadyMute'] -and $tel._cap.voiceReadyMute)
    } catch { return $false }
}

# Keeps the talk path of an operator page ready on -HeadsetIds (instant press, ADR-0056): each headset plays the
# path silently (no chime, game not lowered) so a press only updates that session. Call it again within
# $script:VoiceWarmMaxAgeSec to keep it (the Talk page and the capture pages renew every 60 s); headsets left out
# are released, -Off releases all. Headsets with push to talk off, in a running conference (a playing operator
# session lowers the conference) or talking now on this path are not touched. Returns
# @{ Ok; Disabled; Path; Ready = ids; Results; Error }. Example: Set-VoiceReady -Operator 'Manu' -VoiceId 'ab12cd' -HeadsetIds 9,10
function Set-VoiceReady {
    param(
        [string]$Operator = $script:VoiceOperatorDefault,
        [string]$VoiceId = '',
        [int[]]$HeadsetIds = @(),
        [switch]$Off
    )
    $path = ConvertTo-VoiceTalkPath -Operator $Operator -VoiceId $VoiceId
    if (-not [bool](Get-VoiceSetting -Name 'enabled')) {
        return @{ Ok = $false; Disabled = $true; Path = $path; Ready = @(); Results = @(); Error = (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.') }
    }
    try {
        $state = Get-VoiceStateData
        $readyEpoch = [int]$state.epoch
        $old = @(Get-VoiceReadyIds -Path $path -State $state)
        $talkIds = @(if ($state.operators[$path]) { @($state.operators[$path].headsetIds) | ForEach-Object { [int]$_ } })
        $want = @()
        if (-not $Off -and @($HeadsetIds).Count -gt 0) {
            $confIds = @()
            if (Get-Command -Name Get-VoiceConference -ErrorAction SilentlyContinue) {
                foreach ($c in @(Get-VoiceConference)) { if (-not $c.Waiting) { $confIds += @($c.Headsets | Where-Object { $_.State -in @('ok', 'joining', 'error') } | ForEach-Object { [int]$_.Id }) } }
            }
            $want = @(Resolve-VoiceTarget -Type all | Where-Object { $HeadsetIds -contains [int]$_.Id -and $confIds -notcontains [int]$_.Id -and (Get-HeadsetVoiceEnabled -HeadsetId $_.Id) })
        }
        $micIds = @($want | ForEach-Object { [int]$_.Id })
        # A ready session plays the operator path; a headset app that cannot keep it muted would play every talk of
        # this page, whoever it is meant for, so those headsets get no ready link (microphones are still kept ready).
        $want = @($want | Where-Object { Test-VoiceReadyMuteSupported -HeadsetId ([int]$_.Id) })
        $wantIds = @($want | ForEach-Object { [int]$_.Id })
        $send = @($want | Where-Object { $talkIds -notcontains [int]$_.Id })
        $results = @()
        if ($send.Count -gt 0) { $results = @(ConvertTo-VoiceResults -Raw (Send-VoiceCompanion -Rows $send -Path '/voice/play' -Body (Get-VoicePlayBody -Path $path -Ready)) -Rows $send) }
        $drop = @($old | Where-Object { $wantIds -notcontains $_ -and $talkIds -notcontains $_ })
        if ($drop.Count -gt 0) {
            $dropRows = @(Resolve-VoiceTarget -Type all | Where-Object { $drop -contains $_.Id })
            [void](Send-VoiceCompanion -Rows $dropRows -Path '/voice/stop' -Body @{ path = $path })
        }
        $ready = @(@($results | Where-Object { $_.ok } | ForEach-Object { [int]$_.headsetId }) + @($wantIds | Where-Object { $talkIds -contains $_ }))
        $voicePath = $path; $voiceIds = $ready; $voiceMics = $micIds; $voiceOp = [string]$Operator; $voiceNow = Get-VoiceNowText
        $voiceEpoch = $readyEpoch; $readyFence = @{ Fenced = $false }
        Edit-VoiceState -Edit {
            param($s)
            # An emergency stop while the links were set up (the stop epoch moved): record nothing, undo below.
            if ([int]$s.epoch -ne $voiceEpoch) { $readyFence.Fenced = $true; return }
            if ($voiceIds.Count -eq 0 -and $voiceMics.Count -eq 0) { [void]$s.warm.Remove($voicePath) }
            else { $s.warm[$voicePath] = @{ operator = $voiceOp; headsetIds = $voiceIds; micIds = $voiceMics; at = $voiceNow } }
        }
        if ($readyFence.Fenced) {
            $undo = @(Resolve-VoiceTarget -Type all | Where-Object { $ready -contains [int]$_.Id })
            if ($undo.Count -gt 0) { [void](Send-VoiceCompanion -Rows $undo -Path '/voice/stop' -Body @{ path = $path }) }
            Write-Log ("Voice: ready link {0} undone - an emergency stop happened while it was set up" -f $path) -Level INFO
            return @{ Ok = $false; Disabled = $false; Path = $path; Ready = @(); Results = $results; Error = 'stopped' }
        }
        [void](Sync-VoiceReadyMics)
        $added = @($ready | Where-Object { $old -notcontains $_ })
        if ($added.Count -gt 0 -or $drop.Count -gt 0) {
            Write-Log ("Voice: ready link {0} on {1} headset(s) (+{2} -{3})" -f $path, $ready.Count, $added.Count, $drop.Count) -Level INFO
        }
        return @{ Ok = $true; Disabled = $false; Path = $path; Ready = $ready; Results = $results; Error = '' }
    } catch {
        Write-Log ("Set-VoiceReady failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Disabled = $false; Path = $path; Ready = @(); Results = @(); Error = [string]$_.Exception.Message }
    }
}

function Start-VoicePtt {
    param(
        [string]$Operator = $script:VoiceOperatorDefault,
        [Parameter(Mandatory)][ValidateSet('headset', 'group', 'all')][string]$TargetType,
        [int]$TargetId = 0,
        [string]$VoiceId = '',
        [switch]$Announce,
        [switch]$ConnectedOnly,
        [switch]$Renew,
        [switch]$NoChime,
        [switch]$Exclusive,
        [switch]$Hush,
        [int]$MaxSec = 0
    )
    $path = ConvertTo-VoiceTalkPath -Operator $Operator -VoiceId $VoiceId
    $startTicks = [datetime]::UtcNow.Ticks
    if (-not [bool](Get-VoiceSetting -Name 'enabled')) {
        return @{ Ok = $false; Disabled = $true; Path = $path; Results = @(); Error = (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.') }
    }
    try {
        $scoped = Resolve-VoiceScopedTarget -Operator $Operator -TargetType $TargetType -TargetId $TargetId
        if (-not $scoped.Ok) { return @{ Ok = $false; Disabled = $false; Path = $path; Results = @(); Error = $scoped.Error } }
        $TargetType = $scoped.Type; $TargetId = [int]$scoped.Id
        [void](Invoke-VoiceStateMaintenance)
        $rows = @(Resolve-VoiceTarget -Type $TargetType -Id $TargetId)
        if ($rows.Count -eq 0) {
            return @{ Ok = $false; Disabled = $false; Path = $path; Results = @(); Error = (Get-VoiceText -Key 'NoTarget' -Fallback 'No headset with a known address in this target.') }
        }
        # An announcement (and its sound) goes only to the headsets connected now: a disconnected one is
        # left out instead of getting it when it comes back.
        if ($Announce -or $ConnectedOnly) {
            $rows = @(Select-VoiceConnectedRows -Rows $rows)
            if ($rows.Count -eq 0) {
                return @{ Ok = $false; Disabled = $false; Path = $path; Results = @(); Error = (Get-VoiceText -Key 'NoConnected' -Fallback 'No connected headset in this target.') }
            }
        }
        # Headsets whose push to talk is off are left out of every talk.
        $skipped = @($rows | Where-Object { -not (Get-HeadsetVoiceEnabled -HeadsetId $_.Id) })
        if ($skipped.Count -gt 0) {
            $offIds = @($skipped | ForEach-Object { [int]$_.Id })
            $rows = @($rows | Where-Object { $offIds -notcontains [int]$_.Id })
            if ($rows.Count -eq 0) {
                $offText = if ($skipped.Count -eq 1) { Get-VoiceText -Key 'PttOffHeadset' -Fallback 'Push to talk is off on this headset.' }
                           else { Get-VoiceText -Key 'PttOffTarget' -Fallback 'Push to talk is off on every headset of this target.' }
                return @{ Ok = $false; Disabled = $false; Path = $path; Results = @(); Skipped = @($skipped | ForEach-Object { $_.Name }); Error = $offText }
            }
        }
        # A previous session of this operator on other headsets must not keep playing.
        $state = Get-VoiceStateData
        $epoch0 = [int]$state.epoch
        $prev = $state.operators[$path]
        if ($Renew -and -not $prev) {
            return @{ Ok = $false; Gone = $true; Disabled = $false; Path = $path; Results = @(); Error = (Get-VoiceText -Key 'CallGone' -Fallback 'This call was already ended.') }
        }
        $since = if ($Renew) { if ($prev['since']) { [string]$prev['since'] } else { [string]$prev.startedAt } } else { '' }
        if ($prev) {
            $newIds = @($rows | ForEach-Object { [string]$_.Id })
            $oldIds = @(@($prev.headsetIds) | Where-Object { $newIds -notcontains [string]$_ } | ForEach-Object { [int]$_ })
            if ($oldIds.Count -gt 0) {
                $oldRows = @(Resolve-VoiceTarget -Type all | Where-Object { $oldIds -contains $_.Id })
                [void](Send-VoiceStopOrReady -Rows $oldRows -Path $path)
            }
        }
        $body = Get-VoicePlayBody -Path $path
        if ($Announce) {
            # The headset silences every other voice while an exclusive one plays.
            $body.exclusive = $true; $body.chime = ((Get-VoiceSoundChoice -Kind announce) -eq 'chime'); $body.minVolumePct = [Math]::Max($script:VoiceAnnounceMinVolPct, $body.minVolumePct)
        }
        # -Exclusive: an exclusive voice that is not an announcement (the announcement sound): heard together with the
        # announcement voice instead of silenced by it.
        if ($Exclusive) { $body.exclusive = $true }
        if ($Renew -or $NoChime) { $body.chime = $false }
        if ($MaxSec -gt 0) { $body.maxSec = [Math]::Min(600, $MaxSec) }
        $raw = Send-VoiceCompanion -Rows $rows -Path '/voice/play' -Body $body
        $results = @(ConvertTo-VoiceResults -Raw $raw -Rows $rows)
        $reached = @($results | Where-Object { $_.ok } | ForEach-Object { [int]$_.headsetId })
        $label = Get-VoiceTargetLabel -Type $TargetType -Id $TargetId -Rows $rows
        if ($reached.Count -gt 0) {
            $entry = @{
                operator = [string]$Operator; path = $path; targetType = $TargetType; targetId = [int]$TargetId
                targetName = $label; headsetIds = @($rows | ForEach-Object { [int]$_.Id }); reachedIds = $reached; startedAt = (Get-VoiceNowText); announce = [bool]$Announce; hush = [bool]($Announce -or $Hush); since = $since
                until = $(if ($MaxSec -gt 0) { [datetime]::UtcNow.AddSeconds($MaxSec).ToString('o') } else { '' })
            }
            # A stop of this operator that arrived during the start (page closed right after a tap) wins too.
            $fence = @{ Fenced = $false; Stopped = $false }
            $voiceEntry = $entry; $voicePath = $path; $voiceEpoch = $epoch0; $voiceFence = $fence; $voiceStart = $startTicks; $voiceRenew = [bool]$Renew
            Edit-VoiceState -Edit {
                param($s)
                if ([int]$s.epoch -ne $voiceEpoch) { $voiceFence.Fenced = $true }
                elseif ($s.stops[$voicePath] -and [long]$s.stops[$voicePath].at -gt $voiceStart) { $voiceFence.Fenced = $true; $voiceFence.Stopped = $true; [void]$s.operators.Remove($voicePath) }
                elseif ($voiceRenew -and -not $s.operators[$voicePath]) { $voiceFence.Fenced = $true; $voiceFence.Stopped = $true }
                else { $s.operators[$voicePath] = $voiceEntry }
            }
            if ($fence.Fenced) {
                $undo = @($rows)
                [void](Send-VoiceStopOrReady -Rows $undo -Path $path)
                if ($fence.Stopped) {
                    Write-Log ("Voice: talk '{0}' undone, it was stopped while it started" -f $Operator) -Level INFO
                    return @{ Ok = $false; Disabled = $false; Path = $path; Results = $results; Error = (Get-VoiceText -Key 'TalkStopped' -Fallback 'The talk was stopped while it started.') }
                }
                Write-Log ("Voice: talk '{0}' undone, an emergency stop happened while it started" -f $Operator) -Level WARNING
                return @{ Ok = $false; Disabled = $false; Path = $path; Results = $results; Error = (Get-VoiceText -Key 'EmergencyStopped' -Fallback 'Stopped by an emergency stop.') }
            }
        }
        $failed = @($results | Where-Object { -not $_.ok })
        Write-Log ("Voice: {4} '{0}' -> {1} ({2}/{3} headsets reached)" -f $Operator, $label, $reached.Count, $rows.Count, $(if ($Announce) { 'announcement' } elseif ($Renew) { 'call goes on' } else { 'talk' })) -Level $(if ($Renew) { 'DEBUG' } elseif ($failed.Count) { 'WARNING' } else { 'INFO' })
        $err = ''
        if ($reached.Count -eq 0) { $err = (Get-VoiceStartError -Results $results -Raw $raw) }
        return @{ Ok = ($reached.Count -gt 0); Disabled = $false; Path = $path; Results = $results; Skipped = @($skipped | ForEach-Object { $_.Name }); Error = $err }
    } catch {
        Write-Log ("Start-VoicePtt failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Disabled = $false; Path = $path; Results = @(); Error = [string]$_.Exception.Message }
    }
}

# Headset ids of a /voice/stop fan-out (Invoke-CompanionPostMany results) worth a retry: the
# Companion answered with an HTTP error other than 404, so it may still be playing. A headset that
# did not answer (Status 0: offline, timeout, refused) or has no voice feature (404) cannot be
# playing and is not kept. Pure. Example: Get-VoiceStopRetryIds -Raw $raw
function Get-VoiceStopRetryIds {
    param([array]$Raw)
    return @(@($Raw) | Where-Object { $_ -and -not [bool]$_.Ok -and [int]$_.Status -gt 0 -and [int]$_.Status -ne 404 } | ForEach-Object { [int]$_.Key })
}

# Ends the talk session of an operator: POST /voice/stop to the headsets its last start reached,
# in parallel. A headset that answered with an error stays recorded so a second stop retries it;
# one that did not answer at all (offline, timeout) or has no voice feature (HTTP 404) cannot be
# playing and is dropped, so a talk aimed at offline headsets never lingers in the state. With no
# recorded session it STILL sends the stop (the state may be lost): to -TargetType/-TargetId when
# given, else to every headset with an address. -VoiceId as in Start-VoicePtt; -Note is added to the log
# line (what the page measured during the talk). Returns @{ Ok; Stopped; Results }.
# Example: Stop-VoicePtt -Operator 'manu' -TargetType group -TargetId 2
function Stop-VoicePtt {
    param(
        [string]$Operator = $script:VoiceOperatorDefault,
        [ValidateSet('headset', 'group', 'all')][string]$TargetType,
        [int]$TargetId = 0,
        [string]$VoiceId = '',
        [string]$Note = ''
    )
    $path = ConvertTo-VoiceTalkPath -Operator $Operator -VoiceId $VoiceId
    try {
        [void](Invoke-VoiceStateMaintenance)
        # Seen by a start of this operator that is still running (kept one minute).
        $voicePath = $path; $voiceNow = [datetime]::UtcNow.Ticks
        Edit-VoiceState -Edit {
            param($s)
            foreach ($k in @($s.stops.Keys)) { if ($voiceNow - [long]$s.stops[$k].at -gt 600000000) { [void]$s.stops.Remove($k) } }
            $s.stops[$voicePath] = @{ at = $voiceNow }
        }
        $state = Get-VoiceStateData
        $entry = $state.operators[$path]
        if (-not $entry) {
            $rows = if ($PSBoundParameters.ContainsKey('TargetType')) { @(Resolve-VoiceTarget -Type $TargetType -Id $TargetId) } else { @(Resolve-VoiceTarget -Type all) }
            $results = @(ConvertTo-VoiceResults -Raw (Send-VoiceStopOrReady -Rows $rows -Path $path) -Rows $rows)
            $bad = @($results | Where-Object { -not $_.ok })
            return @{ Ok = ($bad.Count -eq 0); Stopped = ($results.Count - $bad.Count); Results = $results }
        }
        # The recorded headsets AND the requested target: a start that timed out on the client may not be recorded yet.
        $ids = @(@($entry.headsetIds) | ForEach-Object { [int]$_ })
        if ($PSBoundParameters.ContainsKey('TargetType')) { $ids += @(Resolve-VoiceTarget -Type $TargetType -Id $TargetId | ForEach-Object { [int]$_.Id }) }
        $ids = @($ids | Select-Object -Unique)
        $rows = @(Resolve-VoiceTarget -Type all | Where-Object { $ids -contains $_.Id })
        $reachedIds = @(@($entry['reachedIds']) | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
        $raw = @(Send-VoiceStopOrReady -Rows $rows -Path $path -ReachedIds $reachedIds)
        $results = @(ConvertTo-VoiceResults -Raw $raw -Rows $rows)
        $failedIds = @(Get-VoiceStopRetryIds -Raw $raw)
        $voicePath = $path; $voiceFailed = $failedIds
        Edit-VoiceState -Edit {
            param($s)
            if ($voiceFailed.Count -eq 0) { [void]$s.operators.Remove($voicePath) }
            elseif ($s.operators[$voicePath]) { $s.operators[$voicePath].headsetIds = $voiceFailed }
        }
        Write-Log ("Voice: talk '{0}' stopped ({1} stopped, {2} failed){3}" -f $Operator, ($results.Count - $failedIds.Count), $failedIds.Count, $(if ($Note) { ' - ' + $Note })) -Level INFO
        return @{ Ok = ($failedIds.Count -eq 0); Stopped = ($results.Count - $failedIds.Count); Results = $results }
    } catch {
        Write-Log ("Stop-VoicePtt failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Stopped = 0; Results = @(); Error = [string]$_.Exception.Message }
    }
}

# Emergency stop: every talk session, every PC mic push and every listen ends. The stop epoch of
# the state is raised FIRST, so a start still in flight notices it and undoes its work. Besides
# the recorded sessions, EVERY registered headset with an address receives POST /voice/stop with
# path '*' (the Companion then stops whatever it plays), so a lost state cannot leave a headset
# open. Returns @{ Ok; Results; ListensStopped }. Example: Stop-VoiceAll
function Stop-VoiceAll {
    try {
        $micState = Get-VoiceStateData
        $micIds = @($micState.readyMics.Keys | Where-Object { -not $micState.listens[$_] })
        Edit-VoiceState -Edit { param($s) $s.epoch = [int]$s.epoch + 1; $s.operators.Clear(); $s.warm.Clear(); $s.readyMics.Clear() }
        if ($micIds.Count -gt 0) { [void](Invoke-CompanionPostMany -Requests @(@(Resolve-VoiceTarget -Type all | Where-Object { $micIds -contains [string]$_.Id }) | ForEach-Object { @{ Key = [string]$_.Id; IP = [string]$_.Ip; Path = '/voice/mic/stop'; Body = @{} } }) -TimeoutMs 1000) }
        [void](Clear-VoiceConference)
        $rows = @(Resolve-VoiceTarget -Type all)
        $results = @(ConvertTo-VoiceResults -Raw (Send-VoiceCompanion -Rows $rows -Path '/voice/stop' -Body @{ path = '*' }) -Rows $rows)
        $state = Get-VoiceStateData
        foreach ($k in @($state.pushes.Keys)) { Stop-VoicePcMicPush -Path $k | Out-Null }
        $listens = @($state.listens.Keys)
        foreach ($k in $listens) { Stop-VoiceListen -HeadsetId ([int]$k) | Out-Null }
        $failed = @($results | Where-Object { -not $_.ok })
        # A headset that is not connected (no recent report from its app) plays nothing: its timeout is not a failure.
        $connected = @(@(Select-VoiceConnectedRows -Rows $rows) | ForEach-Object { [int]$_.Id })
        $realFail = @($failed | Where-Object { $connected -contains [int]$_.headsetId })
        Write-Log ("Voice: STOP ALL ({0} headsets asked, {1} failed of which {2} connected, {3} listens ended)" -f $rows.Count, $failed.Count, $realFail.Count, $listens.Count) -Level WARNING
        return @{ Ok = ($realFail.Count -eq 0); Results = $results; ListensStopped = $listens.Count }
    } catch {
        Write-Log ("Stop-VoiceAll failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Results = @(); ListensStopped = 0; Error = [string]$_.Exception.Message }
    }
}


# ---- remote push to talk (Stream Deck and other remote controls) -------------------------------
#
# A remote talk is a LEASE. The browser owns the microphone, so a remote control posts commands
# here and the Talk page of that operator runs the same press / release code as its buttons. Every
# key down carries a holdId (random, chosen by the control); the control repeats a 'hold'
# heartbeat with that holdId while the key is held and ends with an 'up' with the same holdId. The
# page only stops the talk whose holdId matches and drops it when the heartbeat stops, so a lost
# 'up' or a dead control cannot leave a microphone open. The queue lives in app_kv
# 'voice_remote_ptt': { seq; cmds:[{ seq; path; action; holdId; targetType; targetId; announce; atMs }];
# pages:{ <path>:{ <pageId>: lastSeenMs } } }. The write moves the app_kv counter (SSE nudge).
# seq is a millisecond clock kept strictly increasing. A heartbeat replaces the previous heartbeat
# of the same holdId; the queue is capped per operator path and evicts heartbeats first, then
# key downs, and an 'up' only as the very last resort. Commands older than 30 s are dropped.

# Reads the remote document (empty when none) with old commands and stale pages pruned.
# Returns @{ Seq; Cmds = List of ordered entries; Pages = @{ path = @{ id = ms } } }. Throws on a
# database error. Internal. Example: $doc = Read-VoiceRemoteDoc -NowMs $now
function Read-VoiceRemoteDoc {
    param([Parameter(Mandatory)][long]$NowMs)
    $doc = @{ Seq = [long]0; Cmds = (New-Object System.Collections.Generic.List[object]); Pages = @{} }
    $raw = Get-DbKeyValue -Key $script:VoiceRemoteKey
    if (-not $raw) { return $doc }
    if ($raw.PSObject.Properties['seq'] -and $null -ne $raw.seq) { $doc.Seq = [long]$raw.seq }
    foreach ($c in @($raw.cmds)) {
        if ($null -eq $c) { continue }
        if (($NowMs - [long]$c.atMs) -gt ([long]$script:VoiceRemoteMaxAgeSec * 1000)) { continue }
        $doc.Cmds.Add([ordered]@{ seq = [long]$c.seq; path = [string]$c.path; action = [string]$c.action; holdId = [string]$c.holdId; targetType = [string]$c.targetType; targetId = [int]$c.targetId; announce = [bool]$c.announce; atMs = [long]$c.atMs })
    }
    $pp = $raw.PSObject.Properties['pages']
    if ($pp -and $pp.Value) {
        foreach ($p in $pp.Value.PSObject.Properties) {
            $ids = @{}
            foreach ($i in $p.Value.PSObject.Properties) {
                if (($NowMs - [long]$i.Value) -le ([long]$script:VoiceRemotePageTtlSec * 1000)) { $ids[[string]$i.Name] = [long]$i.Value }
            }
            if ($ids.Count -gt 0) { $doc.Pages[[string]$p.Name] = $ids }
        }
    }
    return $doc
}

# Pure. One form per host for a client address: IPv4-mapped IPv6 to IPv4, ::1 to 127.0.0.1; '' when not an address.
# Example: ConvertTo-VoiceHostKey -Address '::ffff:192.168.1.20'   # -> 192.168.1.20
function ConvertTo-VoiceHostKey {
    param([string]$Address)
    $ip = $null
    if (-not [System.Net.IPAddress]::TryParse(([string]$Address).Trim(), [ref]$ip)) { return '' }
    if ($ip.IsIPv4MappedToIPv6) { $ip = $ip.MapToIPv4() }
    if ([System.Net.IPAddress]::IsLoopback($ip)) { return '127.0.0.1' }
    if ($ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) { $ip.ScopeId = 0 }
    $text = $ip.ToString()
    # A client on this PC that calls the server by its LAN address (the Stream Deck plugin) is the same
    # host as a Talk page opened on http://localhost: file it under the loopback key too.
    if ((Get-VoiceLocalAddresses) -contains $text) { return '127.0.0.1' }
    return $text
}

# This PC's own unicast addresses (scope id stripped), cached for 60 s.
# Example: (Get-VoiceLocalAddresses) -contains '192.168.1.37'
function Get-VoiceLocalAddresses {
    $now = [Environment]::TickCount
    if ($script:VoiceLocalAddrCache -and [Math]::Abs($now - [int]$script:VoiceLocalAddrAt) -lt 60000) { return $script:VoiceLocalAddrCache }
    $list = @()
    try {
        foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            foreach ($u in $nic.GetIPProperties().UnicastAddresses) {
                $a = $u.Address
                if ($a.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) { $a = [System.Net.IPAddress]::Parse($a.ToString()); $a.ScopeId = 0 }
                $list += $a.ToString()
            }
        }
    } catch { $list = @() }
    $script:VoiceLocalAddrCache = $list
    $script:VoiceLocalAddrAt = $now
    return $list
}

# Records that a Talk page of -Operator (browser -Device) polled from -ClientIp (written with the page registration,
# at most every 4 s per page). Entries older than a day are dropped. Returns `$true when written.
# Example: Set-VoicePageHost -ClientIp '192.168.1.20' -Operator 'Merlin' -Device 'k1abc123'
function Set-VoicePageHost {
    param([Parameter(Mandatory)][string]$ClientIp, [string]$Operator = '', [string]$Device = '')
    $key = ConvertTo-VoiceHostKey -Address $ClientIp
    if (-not $key -or [string]::IsNullOrWhiteSpace($Operator)) { return $false }
    try {
        $hostKey = $key; $hostEntry = [ordered]@{ operator = $Operator; device = $Device; at = (Get-VoiceNowText) }
        Invoke-DbTransaction -Script {
            $doc = @{}
            $raw = Get-DbKeyValue -Key $script:VoicePageHostKey
            if ($raw) { foreach ($p in $raw.PSObject.Properties) { if ((Get-VoiceAgeSec -Stamp ([string]$p.Value.at)) -le 86400) { $doc[$p.Name] = $p.Value } } }
            $doc[$hostKey] = $hostEntry
            Set-DbKeyValue -Key $script:VoicePageHostKey -Value $doc -Depth 4
        } | Out-Null
        return $true
    } catch { Write-Log ("Set-VoicePageHost failed: {0}" -f $_.Exception.Message) -Level WARNING; return $false }
}

# The operator of the most recent Talk page seen from a client address (the operator name belongs to the computer):
# @{ Ok; Operator; Device; Connected; At }. Operator '' when none; Connected = that page polled in the last 30 s.
# Example: Get-VoiceMyOperator -ClientIp '127.0.0.1'
function Get-VoiceMyOperator {
    param([string]$ClientIp = '127.0.0.1')
    $r = @{ Ok = $true; Operator = ''; Device = ''; Connected = $false; At = '' }
    try {
        $key = ConvertTo-VoiceHostKey -Address $ClientIp
        $raw = Get-DbKeyValue -Key $script:VoicePageHostKey
        if (-not $key -or -not $raw -or -not $raw.PSObject.Properties[$key]) { return $r }
        $e = $raw.$key
        $r.Operator = [string]$e.operator; $r.Device = [string]$e.device; $r.At = [string]$e.at
        $r.Connected = ((Get-VoiceAgeSec -Stamp $r.At) -le 30)
    } catch { $r.Ok = $false }
    return $r
}

# What the owner Talk page of an operator path is doing, as it last reported: @{ joined = @{type;id} or `$null; muted;
# mode = phone|walkie; talking; at }, or `$null when no page reported in the last 30 s. Example: Get-VoicePageState -Path 'ptt/op-manu'
function Get-VoicePageState {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $doc = Get-DbKeyValue -Key $script:VoicePageStateKey
        if (-not $doc -or -not $doc.PSObject.Properties[$Path]) { return $null }
        $s = $doc.$Path
        if ((Get-VoiceAgeSec -Stamp ([string]$s.at)) -gt 30) { return $null }
        $j = $null
        if ($s.joined -and [string]$s.joined.type -in @('headset', 'group', 'all')) { $j = [ordered]@{ type = [string]$s.joined.type; id = [int]$s.joined.id } }
        return [ordered]@{ joined = $j; muted = [bool]$s.muted; mode = $(if ([string]$s.mode -eq 'phone') { 'phone' } else { 'walkie' }); talking = [bool]$s.talking; at = [string]$s.at }
    } catch { return $null }
}

# Records the state the owner Talk page of an operator path reports with its remote poll (-State: object with
# joined {type,id} or null, muted, mode, talking). Written when it changed, else at most every 10 s. Returns `$true when
# written. Example: Set-VoicePageState -Path 'ptt/op-manu' -State @{ joined = @{ type = 'group'; id = 1 }; muted = `$false; mode = 'phone' }
function Set-VoicePageState {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$State)
    try {
        $j = $null
        if ($State.joined -and [string]$State.joined.type -in @('headset', 'group', 'all')) { $j = [ordered]@{ type = [string]$State.joined.type; id = [int]$State.joined.id } }
        $new = [ordered]@{ joined = $j; muted = [bool]$State.muted; mode = $(if ([string]$State.mode -eq 'phone') { 'phone' } else { 'walkie' }); talking = [bool]$State.talking }
        $sig = ($new | ConvertTo-Json -Compress -Depth 3)
        $old = Get-VoicePageState -Path $Path
        if ($old) {
            $oldSig = ([ordered]@{ joined = $old.joined; muted = $old.muted; mode = $old.mode; talking = $old.talking } | ConvertTo-Json -Compress -Depth 3)
            if ($oldSig -eq $sig -and (Get-VoiceAgeSec -Stamp $old.at) -lt 10) { return $false }
        }
        $new.at = Get-VoiceNowText
        $pagePath = $Path; $pageNew = $new
        Invoke-DbTransaction -Script {
            $doc = @{}
            $raw = Get-DbKeyValue -Key $script:VoicePageStateKey
            if ($raw) { foreach ($p in $raw.PSObject.Properties) { if ((Get-VoiceAgeSec -Stamp ([string]$p.Value.at)) -le 300) { $doc[$p.Name] = $p.Value } } }
            $doc[$pagePath] = $pageNew
            Set-DbKeyValue -Key $script:VoicePageStateKey -Value $doc -Depth 5
        } | Out-Null
        return $true
    } catch { Write-Log ("Set-VoicePageState failed: {0}" -f $_.Exception.Message) -Level WARNING; return $false }
}

# Writes the remote document. Internal. Example: Save-VoiceRemoteDoc -Doc $doc
function Save-VoiceRemoteDoc {
    param([Parameter(Mandatory)][hashtable]$Doc)
    Set-DbKeyValue -Key $script:VoiceRemoteKey -Value @{ seq = [long]$Doc.Seq; cmds = @($Doc.Cmds.ToArray()); pages = $Doc.Pages } -Depth 6
}

# Queues a remote command for the Talk page open under an operator name. -Action down starts
# (needs -TargetType/-TargetId, refused while push to talk is disabled), hold is the heartbeat of
# a held key, up ends it (always queued). One-shot commands: join (a target, refused while disabled) /
# leave the place of the page, mute / unmute its microphone in a phone call, phone / walkie = call mode. -HoldId (8 to 64 letters, digits or dashes) identifies
# the key press. -Announce: the talk is an announcement (only this operator is heard).
# Returns @{ Ok; Disabled; Seq; Path; Error }.
# Example: Send-VoiceRemotePtt -Operator 'manu' -Action down -HoldId 'k1-abcdef12' -TargetType group -TargetId 2
function Send-VoiceRemotePtt {
    param(
        [string]$Operator = '',
        [Parameter(Mandatory)][ValidateSet('down', 'up', 'hold', 'join', 'leave', 'mute', 'unmute', 'phone', 'walkie')][string]$Action,
        [string]$HoldId = '',
        [ValidateSet('headset', 'group', 'all')][string]$TargetType = 'all',
        [int]$TargetId = 0,
        [switch]$Announce
    )
    $path = ConvertTo-VoiceOperatorPath -Operator $Operator
    if ([string]::IsNullOrWhiteSpace($Operator)) {
        return @{ Ok = $false; Disabled = $false; Seq = 0; Path = $path; Error = (Get-VoiceText -Key 'RemoteOperatorRequired' -Fallback 'An operator name is required.') }
    }
    if ($HoldId -notmatch '^[A-Za-z0-9-]{8,64}\z') {
        return @{ Ok = $false; Disabled = $false; Seq = 0; Path = $path; Error = 'holdId (8 to 64 letters, digits or dashes) required' }
    }
    if ($Action -in @('down', 'join') -and -not [bool](Get-VoiceSetting -Name 'enabled')) {
        return @{ Ok = $false; Disabled = $true; Seq = 0; Path = $path; Error = (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.') }
    }
    try {
        $box = @{ Seq = [long]0 }
        $remotePath = $path; $remoteAction = $Action; $remoteHold = $HoldId; $remoteType = $TargetType; $remoteId = [int]$TargetId; $remoteAnnounce = [bool]$Announce; $remoteBox = $box
        $remoteKeep = [int]$script:VoiceRemoteKeep
        Invoke-DbTransaction -Script {
            $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            $doc = Read-VoiceRemoteDoc -NowMs $nowMs
            if ($remoteAction -eq 'hold') {
                for ($i = $doc.Cmds.Count - 1; $i -ge 0; $i--) {
                    if ($doc.Cmds[$i].action -eq 'hold' -and $doc.Cmds[$i].holdId -eq $remoteHold -and $doc.Cmds[$i].path -eq $remotePath) { $doc.Cmds.RemoveAt($i) }
                }
            }
            $newSeq = [Math]::Max($doc.Seq + 1, $nowMs)
            $doc.Cmds.Add([ordered]@{ seq = $newSeq; path = $remotePath; action = $remoteAction; holdId = $remoteHold; targetType = $remoteType; targetId = $remoteId; announce = $remoteAnnounce; atMs = $nowMs })
            # Per operator cap: heartbeats go first, then key downs, an 'up' only when nothing else is left.
            foreach ($victim in @('hold', 'down', 'phone', 'walkie', 'mute', 'unmute', 'join', 'leave', 'up')) {
                while (@($doc.Cmds | Where-Object { $_.path -eq $remotePath }).Count -gt $remoteKeep) {
                    $idx = -1
                    for ($i = 0; $i -lt $doc.Cmds.Count; $i++) { if ($doc.Cmds[$i].path -eq $remotePath -and $doc.Cmds[$i].action -eq $victim) { $idx = $i; break } }
                    if ($idx -lt 0) { break }
                    $doc.Cmds.RemoveAt($idx)
                }
            }
            $doc.Seq = $newSeq
            Save-VoiceRemoteDoc -Doc $doc
            # The Talk pages read their queue when this counter moves (migration 016), not on every app_kv change.
            Invoke-DbNonQuery -Name 'voice_remote.touch' | Out-Null
            $remoteBox.Seq = $newSeq
        } | Out-Null
        if ($Action -ne 'hold') { Write-Log ("Voice: remote talk {0} for '{1}' ({2} {3})" -f $Action, $Operator, $TargetType, $TargetId) -Level INFO }
        return @{ Ok = $true; Disabled = $false; Seq = [long]$box.Seq; Path = $path; Error = '' }
    } catch {
        Write-Log ("Send-VoiceRemotePtt failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Disabled = $false; Seq = 0; Path = $path; Error = [string]$_.Exception.Message }
    }
}

# The queued remote commands of one operator, oldest first, with their age. -AfterSeq keeps only
# the newer ones. -PageId registers the calling Talk page as alive for this operator (written at
# most every 4 s per page); Pages lists the live page ids of the operator, oldest first, so the
# first one is the owner that answers key downs. Returns @{ Ok; Seq; Path; Pages;
# Commands = @(@{ Seq; Action; HoldId; TargetType; TargetId; AgeMs }) }; Seq is the newest sequence
# of ANY operator. Ok is $false (and Error set) when the queue could not be read; never throws.
# Example: Get-VoiceRemotePtt -Operator 'manu' -AfterSeq 1765700000000 -PageId 'k1abc'
function Get-VoiceRemotePtt {
    param([string]$Operator = '', [long]$AfterSeq = 0, [string]$PageId = '', $PageState = $null, [string]$ClientIp = '', [string]$Device = '')
    $path = ConvertTo-VoiceOperatorPath -Operator $Operator
    $result = @{ Ok = $true; Error = ''; Seq = [long]0; Path = $path; Pages = @(); Commands = @(); State = $null }
    if ($PageState) { [void](Set-VoicePageState -Path $path -State $PageState) }
    $result.State = Get-VoicePageState -Path $path
    try {
        $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        $doc = Read-VoiceRemoteDoc -NowMs $nowMs
        $result.Seq = [long]$doc.Seq
        if ($PageId -match '^[A-Za-z0-9]{1,40}\z') {
            $seen = if ($doc.Pages.ContainsKey($path) -and $doc.Pages[$path].ContainsKey($PageId)) { [long]$doc.Pages[$path][$PageId] } else { 0 }
            if (($nowMs - $seen) -gt ([long]$script:VoiceRemotePageRefreshSec * 1000)) {
                try {
                    $remotePath = $path; $remotePage = $PageId; $remoteNow = $nowMs
                    Invoke-DbTransaction -Script {
                        $d2 = Read-VoiceRemoteDoc -NowMs $remoteNow
                        if (-not $d2.Pages.ContainsKey($remotePath)) { $d2.Pages[$remotePath] = @{} }
                        $d2.Pages[$remotePath][$remotePage] = $remoteNow
                        Save-VoiceRemoteDoc -Doc $d2
                    } | Out-Null
                    if ($ClientIp) { [void](Set-VoicePageHost -ClientIp $ClientIp -Operator $Operator -Device $Device) }
                    if (-not $doc.Pages.ContainsKey($path)) { $doc.Pages[$path] = @{} }
                    $doc.Pages[$path][$PageId] = $nowMs
                } catch {
                    Write-Log ("Get-VoiceRemotePtt page register failed: {0}" -f $_.Exception.Message) -Level WARNING
                }
            }
        }
        if ($doc.Pages.ContainsKey($path)) { $result.Pages = @($doc.Pages[$path].Keys | Sort-Object { [string]$_ } -CaseSensitive) }
        $result.Commands = @($doc.Cmds | Where-Object { [string]$_.path -eq $path -and [long]$_.seq -gt $AfterSeq } | Sort-Object { [long]$_.seq } | ForEach-Object {
            @{ Seq = [long]$_.seq; Action = [string]$_.action; HoldId = [string]$_.holdId; TargetType = [string]$_.targetType; TargetId = [int]$_.targetId; Announce = [bool]$_.announce; AgeMs = [int][Math]::Max(0, [Math]::Min(2000000000, $nowMs - [long]$_.atMs)) }
        })
    } catch {
        Write-Log ("Get-VoiceRemotePtt failed: {0}" -f $_.Exception.Message) -Level WARNING
        $result.Ok = $false
        $result.Error = [string]$_.Exception.Message
    }
    return $result
}

# ---- operator voice sources on this PC (console / test) ---------------------------------------

# Starts ffmpeg encoding an audio input to Opus (low delay, mono) and publishing it to the
# operator's path on the local mediamtx. -InputArgs are the ffmpeg input options (everything up
# to and including -i <source>). Registers the push in the voice state (pid + start time); the
# ffmpeg is killed again if registering fails or an emergency stop happened meanwhile. Returns
# @{ Ok; Pid; Path; Error }. Internal. Example: see Send-VoiceTestTone.
function Start-VoiceOperatorPush {
    param(
        [Parameter(Mandatory)][string]$Operator,
        [Parameter(Mandatory)][string[]]$InputArgs,
        [Parameter(Mandatory)][string]$Source,
        [int]$DurationSec = 0
    )
    $path = ConvertTo-VoiceOperatorPath -Operator $Operator
    if (-not $global:ffmpegFilePath -or -not (Test-Path -LiteralPath $global:ffmpegFilePath)) {
        return @{ Ok = $false; Pid = 0; Path = $path; Error = (Get-VoiceText -Key 'FfmpegMissing' -Fallback 'ffmpeg.exe was not found.') }
    }
    $avail = Get-ExternalStreamAvailability
    if (-not $avail.Available) {
        return @{ Ok = $false; Pid = 0; Path = $path; Error = (Get-VoiceMediaMtxError -Reason $avail.Reason) }
    }
    [void](Invoke-VoiceStateMaintenance)
    # One push per operator path: a second start replaces the first.
    Stop-VoicePcMicPush -Path $path | Out-Null
    $started = $null
    try {
        $epoch0 = Get-VoiceEpoch
        $url = "rtsp://127.0.0.1:{0}/{1}" -f [int]$global:mediamtxRtspPort, $path
        $ffLogLevel = if ($global:ffmpegLogLevel) { [string]$global:ffmpegLogLevel } else { 'warning' }
        $argList = [System.Collections.Generic.List[string]]::new()
        $argList.AddRange([string[]]@('-hide_banner', '-loglevel', $ffLogLevel))
        $argList.AddRange([string[]]$InputArgs)
        if ($DurationSec -gt 0) { $argList.AddRange([string[]]@('-t', [string]$DurationSec)) }
        $argList.AddRange([string[]]@('-ac', '1', '-ar', $script:VoiceOpusRate, '-c:a', 'libopus', '-application', 'lowdelay',
            '-b:a', $script:VoiceOpusBitrate, '-f', 'rtsp', '-rtsp_transport', 'tcp', $url))
        $safe = 'ptt_' + ($path.Substring($script:VoiceOperatorPathPrefix.Length))
        $started = Start-FfmpegProcess -SafeName $safe -ArgList $argList -LogPath (Get-HeadsetLogPath -SafeName $safe -Kind ffmpeg)
        $procId = [int]$started.Process.Id
        $entry = @{ operator = $Operator; path = $path; pid = $procId; pidStart = (Get-VoiceProcessStamp -Process $started.Process); source = $Source; startedAt = (Get-VoiceNowText) }
        $fence = @{ Fenced = $false }
        $voiceEntry = $entry; $voicePath = $path; $voiceEpoch = $epoch0; $voiceFence = $fence
        Edit-VoiceState -Edit {
            param($s)
            if ([int]$s.epoch -ne $voiceEpoch) { $voiceFence.Fenced = $true } else { $s.pushes[$voicePath] = $voiceEntry }
        }
        if ($fence.Fenced) { throw (Get-VoiceText -Key 'EmergencyStopped' -Fallback 'Stopped by an emergency stop.') }
        $script:VoicePushLocal[$path] = $started
        Write-Log ("Voice: operator audio '{0}' publishing to {1} (ffmpeg pid {2}, source {3})" -f $Operator, $path, $procId, $Source) -Level INFO
        return @{ Ok = $true; Pid = $procId; Path = $path; Error = '' }
    } catch {
        Write-Log ("Start-VoiceOperatorPush failed: {0}" -f $_.Exception.Message) -Level ERROR
        if ($started) {
            try { if (-not $started.Process.HasExited) { $started.Process.Kill() } } catch { }
            try { if ($started.ErrorWriter) { $started.ErrorWriter.Dispose() } } catch { }
        }
        return @{ Ok = $false; Pid = 0; Path = $path; Error = [string]$_.Exception.Message }
    }
}

# Clear operator message for a mediamtx availability Reason (disabled / localwindow / down).
# Example: Get-VoiceMediaMtxError -Reason 'localwindow'
function Get-VoiceMediaMtxError {
    param([string]$Reason)
    switch ($Reason) {
        'disabled'    { return (Get-VoiceText -Key 'NeedMediaMtx' -Fallback 'Streaming (MediaMTX) is disabled: enable it in the configuration to use push to talk.') }
        'localwindow' { return (Get-VoiceText -Key 'NeedStreamMode' -Fallback 'The capture mode is LocalWindow, which has no streaming server: switch to a streaming mode.') }
        default       { return (Get-VoiceText -Key 'MediaMtxDown' -Fallback 'The streaming server (MediaMTX) does not answer.') }
    }
}

# Waits until mediamtx lists a path as published (at most -TimeoutMs); proceeds silently at the cap.
# Example: Wait-VoicePathReady -Path 'ptt/op-console' -TimeoutMs 3000
function Wait-VoicePathReady {
    param([Parameter(Mandatory)][string]$Path, [int]$TimeoutMs = $script:VoicePathReadyWaitMs)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        try {
            $states = Get-MediaMtxPathStates
            if ($states -and $states.ContainsKey($Path) -and $states[$Path].Ready) { return $true }
        } catch { }
        Start-Sleep -Milliseconds 150
    }
    return $false
}

# Audio capture devices DirectShow offers to ffmpeg, as @(names). Wrap in @().
# Example: @(Get-VoicePcMicDevices) | ForEach-Object { $_ }
function Get-VoicePcMicDevices {
    if (-not $global:ffmpegFilePath -or -not (Test-Path -LiteralPath $global:ffmpegFilePath)) { return @() }
    $text = ''
    try {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $global:ffmpegFilePath
        $psi.Arguments = '-hide_banner -list_devices true -f dshow -i dummy'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardError = $true
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        $proc = [System.Diagnostics.Process]::new()
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($script:VoiceDeviceListTimeoutMs)) { try { $proc.Kill() } catch { } }
        $text = [string]$errTask.GetAwaiter().GetResult()
        $proc.Dispose()
    } catch { return @() }
    return @(ConvertFrom-VoiceDeviceList -Text $text)
}

# Parses the text of "ffmpeg -list_devices true -f dshow -i dummy" into audio device names. Both
# output styles are handled: '"name" (audio)' (ffmpeg 5+) and the older "DirectShow audio
# devices" section. Example: ConvertFrom-VoiceDeviceList -Text $stderrText
function ConvertFrom-VoiceDeviceList {
    param([string]$Text)
    $names = New-Object System.Collections.Generic.List[string]
    $inAudio = $false
    foreach ($line in ($Text -split "`r?`n")) {
        $m = [regex]::Match($line, '"([^"]+)"\s+\(audio\)')
        if ($m.Success) { if (-not $names.Contains($m.Groups[1].Value)) { $names.Add($m.Groups[1].Value) }; continue }
        if ($line -match 'DirectShow audio devices') { $inAudio = $true; continue }
        if ($line -match 'DirectShow video devices') { $inAudio = $false; continue }
        if ($inAudio -and $line -notmatch 'Alternative name') {
            $m2 = [regex]::Match($line, '\]\s+"([^"]+)"\s*$')
            if ($m2.Success -and -not $names.Contains($m2.Groups[1].Value)) { $names.Add($m2.Groups[1].Value) }
        }
    }
    return $names.ToArray()
}

# Publishes a PC microphone (DirectShow device name) as the voice of an operator. Pair with
# Start-VoicePtt (which tells the headsets to play it). Returns @{ Ok; Pid; Path; Error }.
# Example: Start-VoicePcMicPush -Device 'Microphone (USB Audio)' -Operator 'console'
function Start-VoicePcMicPush {
    param(
        [Parameter(Mandatory)][string]$Device,
        [string]$Operator = $script:VoiceConsoleOperator
    )
    if ([string]::IsNullOrWhiteSpace($Device) -or $Device.Contains('"')) {
        return @{ Ok = $false; Pid = 0; Path = (ConvertTo-VoiceOperatorPath -Operator $Operator); Error = (Get-VoiceText -Key 'DeviceInvalid' -Fallback 'Invalid audio device name.') }
    }
    return Start-VoiceOperatorPush -Operator $Operator -Source 'pcmic' -InputArgs @('-f', 'dshow', '-audio_buffer_size', $script:VoiceDshowBufferMs, '-i', ("audio={0}" -f $Device))
}

# Stops a PC mic / test tone push (by operator path or operator name). Idempotent. Returns
# @{ Ok; Stopped }. Example: Stop-VoicePcMicPush -Operator 'console'
function Stop-VoicePcMicPush {
    param([string]$Operator = $script:VoiceConsoleOperator, [string]$Path = '')
    if (-not $Path) { $Path = ConvertTo-VoiceOperatorPath -Operator $Operator }
    $stopped = 0
    try {
        $state = Get-VoiceStateData
        $entry = $state.pushes[$Path]
        $local = $script:VoicePushLocal[$Path]
        if ($entry) {
            if (Test-VoiceProcessAlive -ProcessId ([int]$entry.pid) -Name 'ffmpeg' -StartTicks ([long]$entry['pidStart'])) { $stopped = 1 }
            Stop-VoiceProcess -ProcessId ([int]$entry.pid) -Name 'ffmpeg' -StartTicks ([long]$entry['pidStart'])
            $voicePath = $Path
            Edit-VoiceState -Edit { param($s) [void]$s.pushes.Remove($voicePath) }
        }
        if ($local) {
            try { if ($local.ErrorWriter) { $local.ErrorWriter.Dispose() } } catch { }
            [void]$script:VoicePushLocal.Remove($Path)
        }
        return @{ Ok = $true; Stopped = $stopped }
    } catch {
        Write-Log ("Stop-VoicePcMicPush failed: {0}" -f $_.Exception.Message) -Level WARNING
        return @{ Ok = $false; Stopped = $stopped }
    }
}

# Plays a 1 kHz tone to a target for N seconds: publishes the tone to ptt/op-console, tells the
# target headsets to play it (Start-VoicePtt), waits, then stops both. Blocks for the duration.
# Returns the Start-VoicePtt result (Ok, Results, Error). The web can reuse it from a slow route.
# Example: Send-VoiceTestTone -TargetType headset -TargetId 3 -DurationSec 5
function Send-VoiceTestTone {
    param(
        [Parameter(Mandatory)][ValidateSet('headset', 'group', 'all')][string]$TargetType,
        [int]$TargetId = 0,
        [int]$DurationSec = $script:VoiceToneDefaultSec,
        [string]$Operator = $script:VoiceConsoleOperator
    )
    $DurationSec = [Math]::Min($script:VoiceToneMaxSec, [Math]::Max(1, $DurationSec))
    if (-not [bool](Get-VoiceSetting -Name 'enabled')) {
        return @{ Ok = $false; Disabled = $true; Results = @(); Error = (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.') }
    }
    $tone = Start-VoiceOperatorPush -Operator $Operator -Source 'tone' -DurationSec ($DurationSec + 2) `
        -InputArgs @('-re', '-f', 'lavfi', '-i', ("sine=frequency={0}:sample_rate={1}" -f $script:VoiceToneFrequencyHz, $script:VoiceOpusRate))
    if (-not $tone.Ok) { return @{ Ok = $false; Disabled = $false; Results = @(); Error = $tone.Error } }
    try {
        [void](Wait-VoicePathReady -Path $tone.Path)
        $res = Start-VoicePtt -Operator $Operator -TargetType $TargetType -TargetId $TargetId
        if ($res.Ok) { Start-Sleep -Seconds $DurationSec }
        return $res
    } finally {
        Stop-VoicePtt -Operator $Operator | Out-Null
        Stop-VoicePcMicPush -Operator $Operator | Out-Null
    }
}


# ---- listen to a headset microphone ---------------------------------------------------------

# Starts listening to one player, see Start-VoiceListenMany. Returns
# @{ Ok; AlreadyRunning; MicPath; RecordFile; Error }. Example: Start-VoiceListen -HeadsetId 3
function Start-VoiceListen {
    param([Parameter(Mandatory)][int]$HeadsetId)
    return (Start-VoiceListenMany -HeadsetIds @($HeadsetId))[[string]$HeadsetId]
}

# Starts listening to one or several players. The headset app sends the microphone itself to mediamtx
# (Start-VoiceMicFromApp); where it cannot, scrcpy takes over (setting PTT.headset_mic_source: auto,
# companion = never scrcpy, scrcpy = never the app). The scrcpy way: audio-only scrcpy capture of the headset microphone (raw PCM, next
# to any running video capture) -> pipe bridge -> ffmpeg -> mediamtx path mic/<name>. With
# PTT.record_player_answers the stream is also written to an .mka file in the headset recordings
# folder. Needs MediaMTX on and a streaming capture mode. The listen entry is CLAIMED in the
# voice state (state 'starting', owner pid) before anything is spawned, so a second start from
# any process answers "already starting" or "already active"; the claim is released on failure.
# An emergency stop during the start undoes it. The steps run over all headsets one step at a time, so
# the slow part (waiting for the first sound of each headset) is shared: several headsets take about
# the time of one. Returns headset id (string) -> @{ Ok; AlreadyRunning; MicPath; RecordFile; Error; Source }.
# Example: (Start-VoiceListenMany -HeadsetIds 3, 10)['10'].MicPath
function Start-VoiceListenMany {
    param([Parameter(Mandatory)][int[]]$HeadsetIds)
    $out = @{}
    $open = @()
    foreach ($id in @($HeadsetIds | Select-Object -Unique)) {
        $c = Open-VoiceListen -HeadsetId $id
        if ($c.Done) { $out[[string]$id] = $c.Done } else { $open += $c }
    }
    $app = Start-VoiceMicFromApp -Contexts $open
    foreach ($k in $app.Keys) { $out[$k] = $app[$k] }
    $open = @($open | Where-Object { -not $app.ContainsKey($_.key) } | ForEach-Object {
        $c = Start-VoiceListenCapture -C $_
        if ($c.Done) { $out[[string]$_.HeadsetId] = $c.Done } else { $c }
    })
    foreach ($c in $open) { Connect-VoiceListen -C $c }
    foreach ($c in $open) { $out[[string]$c.HeadsetId] = Complete-VoiceListen -C $c }
    return $out
}

# Step 1 of Start-VoiceListenMany: checks and claims the listen. Returns the context of the
# next steps, or @{ Done = <result> } when there is nothing more to do.
function Open-VoiceListen {
    param([Parameter(Mandatory)][int]$HeadsetId)
    $fail = { param($text) return @{ Done = @{ Ok = $false; AlreadyRunning = $false; MicPath = ''; RecordFile = ''; Error = $text } } }
    if (-not [bool](Get-VoiceSetting -Name 'enabled')) {
        return (& $fail (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.'))
    }
    $avail = Get-ExternalStreamAvailability
    if (-not $avail.Available) { return (& $fail (Get-VoiceMediaMtxError -Reason $avail.Reason)) }
    if (Test-VoiceConferenceMember -HeadsetId $HeadsetId) { return (& $fail (Get-VoiceText -Key 'ListenInConference' -Fallback 'This headset is in a conference: you hear it there.')) }
    $row = Get-HeadsetDiagTarget -Id $HeadsetId
    if (-not $row) { return (& $fail (Get-VoiceText -Key 'HeadsetUnknown' -Fallback 'Unknown headset.')) }
    $display = Convert-Displayname -displayName ([string]$row.Name)
    $safe    = 'mic_' + $display
    $micPath = Get-VoiceMicPath -HeadsetName ([string]$row.Name)
    $rtspUrl = "rtsp://127.0.0.1:{0}/{1}" -f [int]$global:mediamtxRtspPort, $micPath
    $names   = Get-HeadsetPipeNames -SafeName $safe
    $key     = [string]$HeadsetId

    # Asked again after the headset app died: do not answer "already active" for a stream that is gone.
    $old = (Get-VoiceStateData).listens[$key]
    if ($old -and [string]$old['source'] -eq 'companion' -and [string]$old['state'] -ne 'starting' -and -not (Test-VoiceMicStreamAlive -MicPath ([string]$old.micPath) -Now)) {
        Set-VoiceMicFailure -HeadsetId $HeadsetId -Reason 'the stream of the headset app stopped'
        [void](Stop-VoiceListen -HeadsetId $HeadsetId)
    }

    # Claim the entry (and read the stop epoch) in one transaction.
    [void](Invoke-VoiceStateMaintenance)
    $claim = @{ Won = $false; Reason = ''; Existing = $null; Epoch = 0 }
    $voiceKey = $key; $voiceClaim = $claim
    $voiceClaimEntry = @{
        headsetId = $HeadsetId; name = [string]$row.Name; micPath = $micPath; safeName = $safe; state = 'starting'
        ownerPid = [int]$PID; scrcpyPid = 0; ffmpegPid = 0; scrcpyStart = 0; ffmpegStart = 0
        startedAt = (Get-VoiceNowText); recordFile = ''
    }
    Edit-VoiceState -Edit {
        param($s)
        $voiceClaim.Epoch = [int]$s.epoch
        $e = $s.listens[$voiceKey]
        if ($e -and (Test-VoiceListenEntryAlive -Entry $e)) {
            $voiceClaim.Reason = $(if ([string]$e['state'] -eq 'starting') { 'starting' } else { 'active' })
            $voiceClaim.Existing = $e
            return
        }
        $s.listens[$voiceKey] = $voiceClaimEntry
        $voiceClaim.Won = $true
    }
    if (-not $claim.Won) {
        if ($claim.Reason -eq 'active') {
            return @{ Done = @{ Ok = $true; AlreadyRunning = $true; Source = [string]$claim.Existing['source']; MicPath = [string]$claim.Existing.micPath; RecordFile = [string]$claim.Existing.recordFile; Error = '' } }
        }
        return (& $fail (Get-VoiceText -Key 'ListenAlreadyStarting' -Fallback 'Listening to this headset is already starting.'))
    }

    return @{ HeadsetId = $HeadsetId; row = $row; display = $display; names = $names; fallback = ''; safe = $safe; micPath = $micPath; rtspUrl = $rtspUrl; key = $key; claim = $claim
            recordFile = ''; bridge = $null; scrcpyProc = $null; push = $null; lock = $null; errWriter = $null; failed = '' }
}

# The .mka file of a listen when PTT.record_player_answers is on, else ''. Creates the folder. Internal.
function New-VoiceListenRecordFile {
    param([Parameter(Mandatory)][string]$Display)
    if (-not [bool](Get-VoiceSetting -Name 'record_player_answers') -or -not $global:scrcpyRecordFolder) { return '' }
    $folder = Join-Path -Path $global:scrcpyRecordFolder -ChildPath ("{0}\{1}" -f (Get-Date -Format 'yyyy-MM-dd'), $Display)
    if (-not (Test-Path -LiteralPath $folder)) { [void][System.IO.Directory]::CreateDirectory($folder) }
    return (Join-Path -Path $folder -ChildPath ("{0}_{1}_mic.mka" -f $Display, (Get-Date -Format 'yyyyMMdd_HHmmss')))
}

# Remembers that the headset app could not deliver the microphone of one headset ('auto' then starts with
# scrcpy for VoiceMicRetrySec). -Reason '' forgets it. Internal.
function Set-VoiceMicFailure {
    param([Parameter(Mandatory)][int]$HeadsetId, [string]$Reason = '')
    $voiceKey = [string]$HeadsetId; $voiceReason = $Reason
    try {
        if (-not $Reason -and -not (Get-VoiceStateData).micFails.ContainsKey($voiceKey)) { return }
        Edit-VoiceState -Edit { param($s) if ($voiceReason) { $s.micFails[$voiceKey] = @{ at = (Get-VoiceNowText); why = $voiceReason } } else { [void]$s.micFails.Remove($voiceKey) } }
    } catch { }
}

# Pure. Body of POST /voice/mic/start for a Listen (or a microphone kept ready): never speech only (a browser takes
# the silences for network delay and buffers up to 0.9 s), codec PTT.listen_codec: g722 (no codec frame or encoder
# delay) or opus (smaller). Both in 20 ms packets: 10 ms blocks (Companion 1.8.1, blockMs 10) were measured worse,
# the headsets hand the microphone over every 20 ms, so the packets came in pairs and the browser buffered more.
# Example: Get-VoiceListenMicBody -MicPath 'mic/q3_blue'
function Get-VoiceListenMicBody {
    param([Parameter(Mandatory)][string]$MicPath, [string]$Codec = '')
    if (-not $Codec) { $Codec = [string](Get-VoiceSetting -Name 'listen_codec') }
    $b = @{ path = $MicPath; rtspPort = [int]$global:mediamtxRtspPort; speechOnly = $false }
    $b.codec = $(if ($Codec -eq 'opus') { 'opus' } else { 'g722' })
    return $b
}

# Pure. The way to get the microphone of one headset: 'companion' or 'scrcpy'. -Setting = PTT.headset_mic_source,
# -AppVersion = version of the headset app ('' = unknown or not reporting), -FailedAgoSec = age of its last failure.
# Example: Resolve-VoiceMicSource -Setting auto -AppVersion '1.8.0' -FailedAgoSec 9999   # -> companion
function Resolve-VoiceMicSource {
    param([string]$Setting = 'auto', [string]$AppVersion = '', [int]$FailedAgoSec = [int]::MaxValue)
    if ($Setting -eq 'scrcpy' -or $Setting -eq 'companion') { return $Setting }
    $v = [version]'0.0'
    if (-not [version]::TryParse(($AppVersion -replace '[^0-9.].*$', ''), [ref]$v) -or $v -lt [version]'1.8') { return 'scrcpy' }
    if ($FailedAgoSec -lt $script:VoiceMicRetrySec) { return 'scrcpy' }
    return 'companion'
}

# Asks the headset app of every context (Open-VoiceListen) to send its microphone and waits until the sound
# really arrives: published in mediamtx, and not the silence Android gives to an app without the right to
# record. A missing permission is granted over adb once. Returns headset id (string) -> result for the
# headsets that are done; the others go on with scrcpy (their .fallback says why). Internal.
function Start-VoiceMicFromApp {
    param([AllowEmptyCollection()][array]$Contexts = @())
    $done = @{}
    $setting = [string](Get-VoiceSetting -Name 'headset_mic_source')
    $state = Get-VoiceStateData
    $wait = @{}
    foreach ($c in @($Contexts)) {
        $version = ''
        $tel = Get-CompanionTelemetry -HeadsetId $c.HeadsetId
        if ($tel -and $tel._cap) { $version = [string]$tel._cap.appVersion }
        $failedAgo = [int]::MaxValue
        if ($state.micFails[$c.key]) { $failedAgo = Get-VoiceAgeSec -Stamp ([string]$state.micFails[$c.key].at) }
        if ((Resolve-VoiceMicSource -Setting $setting -AppVersion $version -FailedAgoSec $failedAgo) -eq 'companion') { $wait[$c.key] = $c }
        elseif ($setting -ne 'scrcpy') { $c.fallback = $(if ($failedAgo -lt $script:VoiceMicRetrySec) { [string]$state.micFails[$c.key].why } else { 'headset app missing or older than 1.8' }) }
    }
    if ($wait.Count -eq 0) { return $done }
    # Not speech only: a browser takes the silences for network delay and buffers up to 0.9 s (measured).
    $requests = { param($Path, $Method) @($wait.Values | ForEach-Object { @{ Key = $_.key; IP = [string]$_.row.IPAddress; Path = $Path; Method = $Method; Body = (Get-VoiceListenMicBody -MicPath $_.micPath) } }) }
    $timeout = [int](Get-VoiceSetting -Name 'companion_timeout_ms')
    $why = @{}
    $answers = @(Invoke-CompanionPostMany -Requests (& $requests '/voice/mic/start' 'POST') -TimeoutMs $timeout)
    $denied = @($answers | Where-Object { [int]$_.Status -eq 409 -and [string]$_.Error -match 'permission' })
    if ($denied.Count) {
        foreach ($a in $denied) {
            $device = Resolve-HeadsetAdbDevice -Headset $wait[[string]$a.Key].row
            if ($device) { [void](Invoke-AdbCmd -Device $device -Command ('pm grant {0} android.permission.RECORD_AUDIO' -f $global:CompanionPackageName) -ShellScript) }
        }
        $answers = @(Invoke-CompanionPostMany -Requests (& $requests '/voice/mic/start' 'POST') -TimeoutMs $timeout)
    }
    foreach ($a in $answers) { if (-not $a.Ok) { $why[[string]$a.Key] = $(if ([int]$a.Status -eq 404) { 'headset app older than 1.8' } else { [string]$a.Error }) } }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        foreach ($k in @($why.Keys)) { if ($wait.ContainsKey($k)) { $wait[$k].fallback = $why[$k]; [void]$wait.Remove($k) } }
        if ($wait.Count -eq 0) { break }
        $states = Get-MediaMtxPathStates -TimeoutMs 300
        foreach ($a in @(Invoke-CompanionPostMany -Requests (& $requests '/voice/status' 'GET') -TimeoutMs 800)) {
            $k = [string]$a.Key; $mic = $null
            if ($a.Ok) { try { $mic = $(if ($a.Response -is [string]) { ($a.Response | ConvertFrom-Json).mic } else { $a.Response.mic }) } catch { $mic = $null } }
            if (-not $mic) { continue }
            if ([bool]$mic.silenced) { $why[$k] = 'Android gives no microphone sound to the headset app'; continue }
            if (-not [bool]$mic.active) { $why[$k] = $(if ($mic.error) { [string]$mic.error } else { 'the headset app stopped its microphone' }); continue }
            $c = $wait[$k]
            if ([bool]$mic.heard -and [bool]$mic.connected -and $states -and $states[$c.micPath] -and [bool]$states[$c.micPath].Ready) {
                $done[$k] = Complete-VoiceMicFromApp -C $c
                [void]$wait.Remove($k)
            }
        }
        if ($sw.ElapsedMilliseconds -gt $script:VoiceMicReadyWaitMs) { foreach ($k in $wait.Keys) { if (-not $why.ContainsKey($k)) { $why[$k] = 'no sound came from the headset app' } } }
        elseif ($wait.Count -and $why.Count -eq 0) { Start-Sleep -Milliseconds 60 }
    }
    foreach ($c in @($Contexts | Where-Object { $why.ContainsKey($_.key) })) {
        [void](Invoke-CompanionPostMany -Requests @(@{ Key = $c.key; IP = [string]$c.row.IPAddress; Path = '/voice/mic/stop'; Body = @{} }) -TimeoutMs 800)
        Set-VoiceMicFailure -HeadsetId $c.HeadsetId -Reason $c.fallback
        Write-Log ("Voice: the headset app of '{0}' could not send the microphone ({1})" -f $c.row.Name, $c.fallback) -Level WARNING
        if ($setting -eq 'companion') { $done[$c.key] = Undo-VoiceListen -C $c -Why $c.fallback }
    }
    return $done
}

# Records a listen whose sound comes from the headset app; with PTT.record_player_answers ffmpeg also writes
# the stream to a file (it ends by itself with the stream). Internal.
function Complete-VoiceMicFromApp {
    param([Parameter(Mandatory)][hashtable]$C)
    $rec = $null
    try {
        $C.recordFile = New-VoiceListenRecordFile -Display $C.display
        if ($C.recordFile) {
            $argList = [System.Collections.Generic.List[string]]::new()
            $argList.AddRange([string[]]@('-hide_banner', '-loglevel', 'warning', '-rtsp_transport', 'tcp', '-i', $C.rtspUrl, '-c', 'copy', $C.recordFile))
            $rec = Start-FfmpegProcess -SafeName $C.safe -ArgList $argList -LogPath (Get-HeadsetLogPath -SafeName $C.safe -Kind ffmpeg)
        }
        $entry = @{
            headsetId = $C.HeadsetId; name = [string]$C.row.Name; micPath = $C.micPath; safeName = $C.safe; state = 'active'; source = 'companion'
            ip = [string]$C.row.IPAddress; ownerPid = [int]$PID; scrcpyPid = 0; scrcpyStart = 0
            ffmpegPid = $(if ($rec) { [int]$rec.Process.Id } else { 0 }); ffmpegStart = $(if ($rec) { Get-VoiceProcessStamp -Process $rec.Process } else { 0 })
            startedAt = (Get-VoiceNowText); recordFile = $C.recordFile
        }
        if (-not (Save-VoiceListenEntry -C $C -Entry $entry)) { throw (Get-VoiceText -Key 'EmergencyStopped' -Fallback 'Stopped by an emergency stop.') }
        if ($rec) { $script:VoiceListenLocal[$C.key] = @{ Ffmpeg = $rec.Process; FfmpegWriter = $rec.ErrorWriter } }
        Set-VoiceMicFailure -HeadsetId $C.HeadsetId
        Write-Log ("Voice: listening to '{0}' on {1} (sent by the headset app{2})" -f $C.row.Name, $C.micPath, $(if ($C.recordFile) { ', recording' } else { '' })) -Level SUCCESS
        return @{ Ok = $true; AlreadyRunning = $false; MicPath = $C.micPath; RecordFile = $C.recordFile; Error = ''; Source = 'companion' }
    } catch {
        $C.push = $rec
        [void](Invoke-CompanionPostMany -Requests @(@{ Key = $C.key; IP = [string]$C.row.IPAddress; Path = '/voice/mic/stop'; Body = @{} }) -TimeoutMs 800)
        return (Undo-VoiceListen -C $C -Why ([string]$_.Exception.Message))
    }
}

# Replaces our claim with the final entry. $false when the claim is gone or an emergency stop happened. Internal.
function Save-VoiceListenEntry {
    param([Parameter(Mandatory)][hashtable]$C, [Parameter(Mandatory)][hashtable]$Entry)
    $fin = @{ Fenced = $false }
    $voiceKey = $C.key; $voiceEntry = $Entry; $voiceFin = $fin; $voiceEpoch = [int]$C.claim.Epoch
    Edit-VoiceState -Edit {
        param($s)
        $c = $s.listens[$voiceKey]
        if ([int]$s.epoch -ne $voiceEpoch -or -not $c -or [string]$c['state'] -ne 'starting' -or [int]$c['ownerPid'] -ne [int]$PID) { $voiceFin.Fenced = $true }
        else { $s.listens[$voiceKey] = $voiceEntry }
    }
    return (-not $fin.Fenced)
}

# $true while somebody uses the microphone of this headset: the answer to its telemetry tells the app to stop
# when a stop did not reach it. Never throws. Example: Test-VoiceMicWanted -HeadsetId 10
function Test-VoiceMicWanted {
    param([Parameter(Mandatory)][int]$HeadsetId)
    try { if (Test-VoiceConferenceMember -HeadsetId $HeadsetId) { return $true }; $vs = Get-VoiceStateData; if ($vs.readyMics[[string]$HeadsetId]) { return $true }; $e = $vs.listens[[string]$HeadsetId]; return [bool]($e -and ([string]$e['state'] -eq 'starting' -or [string]$e['source'] -eq 'companion')) } catch { return $true }
}

# Writes one PTT.* setting to config.json and applies it to this process. Returns @{ Ok; Error }.
# Example: Set-VoiceConfigValue -Name near_voice_reduction -Value $false
function Set-VoiceConfigValue {
    param([Parameter(Mandatory)][ValidateSet('enabled', 'headset_mic_source', 'listen_codec', 'headset_speaker_pct', 'headset_mic_pct', 'near_voice_reduction', 'listen_agc', 'conference_max_speakers', 'answer_tail_sec', 'ready_player_mics', 'announce_wait_chime', 'announce_sound', 'announce_end_sound', 'conference_start_sound', 'conference_stop_sound')][string]$Name, [Parameter(Mandatory)]$Value)
    try {
        $path = if ($global:ConfigFilePath) { $global:ConfigFilePath } else { Join-Path $global:ScriptPath 'config\config.json' }
        $lock = Enter-VqaLock -TimeoutMs 5000
        try {
        $cfg = Read-ConfigJson -ConfigFilePath $path -NonInteractive
        if (-not $cfg) { throw 'config.json cannot be read' }
        if (-not $cfg.PSObject.Properties['PTT']) { $cfg | Add-Member -NotePropertyName PTT -NotePropertyValue ([PSCustomObject]@{}) }
        $cfg.PTT | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
        Write-ConfigJson -Object $cfg -Path $path -Depth 20
        } finally { if ($lock) { Exit-VqaLock -Stream $lock } }
        Set-Variable -Scope Global -Name ('PTT_' + $Name) -Value $Value
        return @{ Ok = $true; Error = '' }
    } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } }
}

# Talk on / off for the whole application (PTT.enabled). Turning it off also ends every communication at once
# (Stop-VoiceAll: talks, calls, announcements, conferences, listens), so nothing keeps playing on a headset.
# Returns @{ Ok; Error; Stopped }. Backs the configuration page save (PTT.enabled) and the console Voice menu key E.
# Example: Set-VoiceEnabled -Enabled $false
function Set-VoiceEnabled {
    param([Parameter(Mandatory)][bool]$Enabled)
    $was = [bool](Get-VoiceSetting -Name 'enabled')
    $r = Set-VoiceConfigValue -Name enabled -Value $Enabled
    if (-not $r.Ok) { return @{ Ok = $false; Error = $r.Error; Stopped = $false } }
    $stopped = $false
    if ($was -and -not $Enabled) {
        try { [void](Stop-VoiceAll); $stopped = $true } catch { Write-Log ("Talk disabled, stop of the communications failed: " + $_.Exception.Message) -Level WARNING }
        Write-Log 'Talk disabled for the whole application: every communication stopped' -Level INFO
    }
    return @{ Ok = $true; Error = ''; Stopped = $stopped }
}

# ---- voice levels of the headsets (Talk page sliders) -------------------------------------------------------
# speaker = how loud the operator voice plays in a headset: the minimum share of the headset volume range (0-100 %,
#           was PTT.min_voice_volume_pct). The player cannot turn it lower; the near-operator reduction still can.
# mic     = how loud the player is heard by the operators (0-200 %, 100 = as received), applied by the pages.
# Global values: PTT.headset_speaker_pct / PTT.headset_mic_pct in config.json. Team and per headset overrides: app_kv row
# 'voice_levels' = { headsets: { "<id>": { speaker, mic } }, groups: { "<group id>": { speaker, mic } } }.
# A headset value wins, then the value of its team (voice group), then the global one.
$script:VoiceLevelsKey = 'voice_levels'
$script:VoiceLevelMax = @{ speaker = 100; mic = 200 }

# Internal: one { "<id>": { speaker, mic } } map of the levels document as @{ id(int) -> @{ speaker; mic } }.
function ConvertFrom-VoiceLevelMap {
    param($Map)
    $out = @{}
    if (-not $Map) { return $out }
    $names = if ($Map -is [System.Collections.IDictionary]) { @($Map.Keys) } else { @($Map.PSObject.Properties.Name) }
    foreach ($n in $names) {
        if ([string]$n -notmatch '^\d{1,9}$') { continue }
        $e = $Map.$n
        $v = @{ speaker = $null; mic = $null }
        foreach ($k in 'speaker', 'mic') { if ($e -and $null -ne $e.$k) { try { $v[$k] = [Math]::Min($script:VoiceLevelMax[$k], [Math]::Max(0, [int]$e.$k)) } catch {} } }
        if ($null -ne $v.speaker -or $null -ne $v.mic) { $out[[int]$n] = $v }
    }
    return $out
}

# The voice levels: @{ Speaker; Mic; Headsets = @{ id -> @{ speaker; mic } }; Groups = @{ group id -> @{ speaker; mic } };
# GroupOf = @{ headset id -> group id } (filled only when a team has a level) }. A missing value is $null. Never throws.
# Example: (Get-VoiceLevels).Groups[2].speaker
function Get-VoiceLevels {
    $out = @{ Speaker = [int](Get-VoiceSetting -Name 'headset_speaker_pct'); Mic = [int](Get-VoiceSetting -Name 'headset_mic_pct'); Headsets = @{}; Groups = @{}; GroupOf = @{} }
    try {
        $doc = Get-DbKeyValue -Key $script:VoiceLevelsKey
        if ($doc) {
            $out.Headsets = ConvertFrom-VoiceLevelMap -Map $doc.headsets
            $out.Groups = ConvertFrom-VoiceLevelMap -Map $doc.groups
        }
        if ($out.Groups.Count -gt 0) {
            foreach ($g in @(Get-VoiceGroups)) { foreach ($id in @($g.HeadsetIds)) { $out.GroupOf[[int]$id] = [int]$g.Id } }
        }
    } catch { }
    return $out
}

# The level -Kind (speaker or mic) of one headset: its own value, else the value of its team, else the global one.
# -Levels = a Get-VoiceLevels answer to reuse. Example: Get-VoiceHeadsetLevel -HeadsetId 10 -Kind speaker
function Get-VoiceHeadsetLevel {
    param([Parameter(Mandatory)][int]$HeadsetId, [Parameter(Mandatory)][ValidateSet('speaker', 'mic')][string]$Kind, $Levels = $null)
    if (-not $Levels) { $Levels = Get-VoiceLevels }
    $h = $Levels.Headsets[$HeadsetId]
    if ($h -and $null -ne $h[$Kind]) { return [int]$h[$Kind] }
    if ($Levels.GroupOf -and $Levels.GroupOf.ContainsKey($HeadsetId)) {
        $g = $Levels.Groups[[int]$Levels.GroupOf[$HeadsetId]]
        if ($g -and $null -ne $g[$Kind]) { return [int]$g[$Kind] }
    }
    return $(if ($Kind -eq 'speaker') { [int]$Levels.Speaker } else { [int]$Levels.Mic })
}

# Sets a voice level. -HeadsetId 0 and -GroupId 0 = the global value (config.json); -GroupId = the value of that team;
# -HeadsetId = that headset's own value. A speaker change reaches the voices playing now (Update-VoiceSpeakerLive).
# Returns @{ Ok; Error }. Example: Set-VoiceLevel -Kind speaker -Value 70; Set-VoiceLevel -Kind mic -Value 150 -GroupId 2
function Set-VoiceLevel {
    param([Parameter(Mandatory)][ValidateSet('speaker', 'mic')][string]$Kind, [Parameter(Mandatory)][int]$Value, [int]$HeadsetId = 0, [int]$GroupId = 0)
    $v = [Math]::Min($script:VoiceLevelMax[$Kind], [Math]::Max(0, $Value))
    try {
        $live = @()
        if ($HeadsetId -gt 0) {
            Edit-VoiceLevelsDoc -Edit { param($h, $g) if (-not $h[[string]$HeadsetId]) { $h[[string]$HeadsetId] = @{} }; $h[[string]$HeadsetId][$Kind] = $v }
            $where = 'headset ' + $HeadsetId; $live = @($HeadsetId)
        } elseif ($GroupId -gt 0) {
            Edit-VoiceLevelsDoc -Edit { param($h, $g) if (-not $g[[string]$GroupId]) { $g[[string]$GroupId] = @{} }; $g[[string]$GroupId][$Kind] = $v }
            $where = 'team ' + $GroupId
            $live = @(@(Get-VoiceGroups) | Where-Object { [int]$_.Id -eq $GroupId } | ForEach-Object { @($_.HeadsetIds) } | ForEach-Object { [int]$_ })
            if ($live.Count -eq 0) { $live = @(-1) }
        } else {
            $r = Set-VoiceConfigValue -Name ('headset_{0}_pct' -f $Kind) -Value $v
            if (-not $r.Ok) { return $r }
            $where = 'all headsets'
        }
        Write-Log ("Voice: {0} level {1} % on {2}" -f $Kind, $v, $where) -Level INFO
        if ($Kind -eq 'speaker' -and -not ($live.Count -eq 1 -and $live[0] -eq -1)) { [void](Update-VoiceSpeakerLive -HeadsetIds $live) }
        return @{ Ok = $true; Error = '' }
    } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } }
}

# The headset (-HeadsetId) or the team (-GroupId) follows the next level up again (both values, or only -Kind).
# Example: Reset-VoiceLevel -HeadsetId 10; Reset-VoiceLevel -GroupId 2 -Kind mic
function Reset-VoiceLevel {
    param([int]$HeadsetId = 0, [int]$GroupId = 0, [ValidateSet('', 'speaker', 'mic')][string]$Kind = '')
    if ($HeadsetId -le 0 -and $GroupId -le 0) { return @{ Ok = $false; Error = 'HeadsetId or GroupId required' } }
    try {
        $isGroup = ($HeadsetId -le 0)
        $lvKey = [string]$(if ($isGroup) { $GroupId } else { $HeadsetId })   # not $k: Edit-VoiceLevelsDoc has its own
        Edit-VoiceLevelsDoc -Edit {
            param($h, $g)
            $map = if ($isGroup) { $g } else { $h }
            if (-not $map[$lvKey]) { return }
            if ($Kind) { $map[$lvKey].Remove($Kind) } else { $map[$lvKey].Clear() }
            if ($map[$lvKey].Count -eq 0) { $map.Remove($lvKey) }
        }
        if ($isGroup) {
            Write-Log ("Voice: team {0} follows the global voice levels again" -f $GroupId) -Level INFO
            $ids = @(@(Get-VoiceGroups) | Where-Object { [int]$_.Id -eq $GroupId } | ForEach-Object { @($_.HeadsetIds) } | ForEach-Object { [int]$_ })
            if ($ids.Count) { [void](Update-VoiceSpeakerLive -HeadsetIds $ids) }
        } else {
            Write-Log ("Voice: headset {0} follows its team or the global voice levels again" -f $HeadsetId) -Level INFO
            [void](Update-VoiceSpeakerLive -HeadsetIds @($HeadsetId))
        }
        return @{ Ok = $true; Error = '' }
    } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } }
}

# Pure. Headsets whose microphone nobody may hear now: the targets of an announcement and of its start / end sounds
# (Get-VoiceState operators with Hush). The Talk page and the tile talk buttons mute their Listens and answers of
# these, the conference mixer is paused for them (Test-VoiceAnnouncement); every other voice on the headset is
# silenced by the headset app (exclusive play). Example: Get-VoiceHushedHeadsetIds -Operators (Get-VoiceState).Operators
function Get-VoiceHushedHeadsetIds {
    param([object[]]$Operators = @())
    $ids = @{}
    foreach ($o in @($Operators)) {
        if (-not $o -or -not ([bool]$o.Hush -or [bool]$o.Announce)) { continue }
        foreach ($h in @($o.HeadsetIds)) { $ids[[int]$h] = 1 }
    }
    return @($ids.Keys | Sort-Object)
}

# Internal: read-modify-write of the team and per-headset levels (two hashtables id string -> hashtable, headsets then
# groups). Example: see Set-VoiceLevel
function Edit-VoiceLevelsDoc {
    param([Parameter(Mandatory)][scriptblock]$Edit)
    $cur = Get-VoiceLevels
    $maps = @(@{}, @{})
    $src = @($cur.Headsets, $cur.Groups)
    for ($i = 0; $i -lt 2; $i++) {
        foreach ($id in $src[$i].Keys) {
            $e = @{}
            foreach ($k in 'speaker', 'mic') { if ($null -ne $src[$i][$id][$k]) { $e[$k] = $src[$i][$id][$k] } }
            $maps[$i][[string]$id] = $e
        }
    }
    & $Edit $maps[0] $maps[1]
    Set-DbKeyValue -Key $script:VoiceLevelsKey -Value @{ headsets = $maps[0]; groups = $maps[1] } | Out-Null
}

# Sends the new speaker level to the voices playing now (talks and ready links) on -HeadsetIds (all when empty): the
# same /voice/play again updates the live session in place, without the chime. Returns the number of requests.
# Example: Update-VoiceSpeakerLive -HeadsetIds 10
function Update-VoiceSpeakerLive {
    param([int[]]$HeadsetIds = @())
    $n = 0
    try {
        $state = Get-VoiceStateData
        $all = @(Resolve-VoiceTarget -Type all)
        foreach ($src in @(@{ Map = $state.operators; Ready = $false }, @{ Map = $state.warm; Ready = $true })) {
            foreach ($p in @($src.Map.Keys)) {
                $e = $src.Map[$p]
                if (-not $src.Ready -and $e['announce']) { continue }
                $ids = @(@($e.headsetIds) | ForEach-Object { [int]$_ } | Where-Object { $HeadsetIds.Count -eq 0 -or $HeadsetIds -contains $_ })
                if ($ids.Count -eq 0) { continue }
                $rows = @($all | Where-Object { $ids -contains [int]$_.Id })
                $body = Get-VoicePlayBody -Path ([string]$p) -Ready:$src.Ready
                $body.chime = $false
                [void](Send-VoiceCompanion -Rows $rows -Path '/voice/play' -Body $body)
                $n += $rows.Count
            }
        }
    } catch { Write-Log ("Update-VoiceSpeakerLive failed: {0}" -f $_.Exception.Message) -Level WARNING }
    return $n
}

# Who sends the headset microphone (auto, companion or scrcpy). Example: Set-VoiceMicSource -Source scrcpy
function Set-VoiceMicSource {
    param([Parameter(Mandatory)][ValidateSet('auto', 'companion', 'scrcpy')][string]$Source)
    return (Set-VoiceConfigValue -Name headset_mic_source -Value $Source)
}

# Step 1b, the scrcpy way: starts the pipe bridge and the audio-only scrcpy. Returns the context, or @{ Done }.
function Start-VoiceListenCapture {
    param([Parameter(Mandatory)][hashtable]$C)
    $names = $C.names
    try {
        if (-not $global:scrcpyFilePath -or -not (Test-Path -LiteralPath $global:scrcpyFilePath)) { throw (Get-VoiceText -Key 'ScrcpyMissing' -Fallback 'scrcpy.exe was not found.') }
        if (-not $global:ffmpegFilePath -or -not (Test-Path -LiteralPath $global:ffmpegFilePath)) { throw (Get-VoiceText -Key 'FfmpegMissing' -Fallback 'ffmpeg.exe was not found.') }
        $device = Resolve-HeadsetAdbDevice -Headset $C.row
        if (-not $device) { throw (Get-VoiceText -Key 'HeadsetNotReachable' -Fallback 'The headset is not reachable over USB or WiFi ADB.') }
        $C.recordFile = New-VoiceListenRecordFile -Display $C.display
        # The bridge listens on both pipes before scrcpy starts writing to the input one.
        $C.bridge = Start-HeadsetPipeBridge -SafeName $C.safe
        if (-not (Wait-HeadsetPipeBridgeSignal -Bridge $C.bridge -Signal 'listening' -TimeoutMs 1000)) {
            throw (Get-VoiceText -Key 'ListenBridgeFailed' -Fallback 'The audio relay could not start.')
        }

        # --no-window with --no-video crashes scrcpy 5.0.1: never add it. No adb tunnel is used.
        $scrcpyArgs = @('-s', [string]$device.DeviceId, '--no-video', '--no-control', '--no-playback',
            '--audio-source=mic', '--audio-codec=raw', ("--record=\\.\pipe\{0}" -f $names.In), '--record-format=wav')
        $scrcpyLog = Get-HeadsetLogPath -SafeName $C.safe -Kind scrcpy
        if (-not (Initialize-PipeBridgeType)) { throw 'the log helper (VrhmStderrSink) is not available' }
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $global:scrcpyFilePath
        $psi.WorkingDirectory = (Split-Path -Parent $global:scrcpyFilePath)
        $psi.Arguments = ($scrcpyArgs | ForEach-Object { ConvertTo-ProcessArgument $_ }) -join ' '
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $C.scrcpyProc = [System.Diagnostics.Process]::new()
        $C.scrcpyProc.StartInfo = $psi
        # Same machine-wide lock as the video captures, held only around the process start: two
        # scrcpy clients starting together can pick the same local port.
        $C.lock = Enter-ScrcpyLaunchLock -Name $C.safe
        try {
            [void]$C.scrcpyProc.Start()
            $C.errWriter = [VrhmStderrSink]::AttachAppend($C.scrcpyProc, $scrcpyLog, ("=== scrcpy mic session {0} | {1} | pid {2} ===" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $C.safe, $C.scrcpyProc.Id), $true)
        } finally {
            Exit-ScrcpyLaunchLock -Lock $C.lock; $C.lock = $null
        }
        return $C
    } catch { return @{ Done = (Undo-VoiceListen -C $C -Why ([string]$_.Exception.Message)) } }
}

# Step 2: waits for the first sound of the headset, then starts ffmpeg. An error goes to $C.failed.
function Connect-VoiceListen {
    param([Parameter(Mandatory)][hashtable]$C)
    try {
        $gotData = Wait-HeadsetPipeBridgeSignal -Bridge $C.bridge -Signal 'data' -TimeoutMs $script:VoiceListenDataWaitMs -PollMs 100 -Process $C.scrcpyProc
        if (-not $gotData) { throw ((Get-VoiceText -Key 'ListenNoAudio' -Fallback 'No audio came from the headset microphone (see the scrcpy log of {0}).') -f $C.safe) }

        $C.push = Start-FfmpegAudioPush -SafeName $C.safe -RtspUrl $C.rtspUrl -RecordFile $C.recordFile
    } catch { $C.failed = [string]$_.Exception.Message }
}

# Step 3: waits until the stream can be played, records the listen and returns its result.
function Complete-VoiceListen {
    param([Parameter(Mandatory)][hashtable]$C)
    try {
        if ($C.failed) { throw $C.failed }
        # Wait until mediamtx lists the path as published (the page then connects at its first WHEP
        # try, instead of a 404 and a retry), at most VoiceListenReadyWaitMs; ffmpeg dying ends it.
        [void](Wait-VoiceMicPathReady -MicPath $C.micPath -Process $C.push.Process -TimeoutMs $script:VoiceListenReadyWaitMs)
        if ($C.push.Process.HasExited) { throw ((Get-VoiceText -Key 'ListenPushFailed' -Fallback 'ffmpeg stopped right after it started (see {0}).') -f $C.push.ErrorLogPath) }

        $entry = @{
            headsetId = $C.HeadsetId; name = [string]$C.row.Name; micPath = $C.micPath; safeName = $C.safe; state = 'active'
            ownerPid = [int]$PID
            scrcpyPid = [int]$C.scrcpyProc.Id; scrcpyStart = (Get-VoiceProcessStamp -Process $C.scrcpyProc)
            ffmpegPid = [int]$C.push.Process.Id; ffmpegStart = (Get-VoiceProcessStamp -Process $C.push.Process)
            startedAt = (Get-VoiceNowText); recordFile = $C.recordFile; source = 'scrcpy'; fallback = $C.fallback
        }
        if (-not (Save-VoiceListenEntry -C $C -Entry $entry)) { throw (Get-VoiceText -Key 'EmergencyStopped' -Fallback 'Stopped by an emergency stop.') }
        $script:VoiceListenLocal[$C.key] = @{ Bridge = $C.bridge; Scrcpy = $C.scrcpyProc; Ffmpeg = $C.push.Process; ScrcpyWriter = $C.errWriter; FfmpegWriter = $C.push.ErrorWriter; SafeName = $C.safe }
        Write-Log ("Voice: listening to '{0}' on {1} (scrcpy pid {2}, ffmpeg pid {3}{4})" -f $C.row.Name, $C.micPath, $C.scrcpyProc.Id, $C.push.Process.Id, $(if ($C.recordFile) { ', recording' } else { '' })) -Level SUCCESS
        return @{ Ok = $true; AlreadyRunning = $false; MicPath = $C.micPath; RecordFile = $C.recordFile; Error = ''; Source = 'scrcpy' }
    } catch { return (Undo-VoiceListen -C $C -Why ([string]$_.Exception.Message)) }
}

# Stops what a failed start left running, releases its claim and returns the failed result.
function Undo-VoiceListen {
    param([Parameter(Mandatory)][hashtable]$C, [Parameter(Mandatory)][string]$Why)
    $voiceKey = $C.key
    Write-Log ("Start-VoiceListen {0} failed: {1}" -f $C.row.Name, $why) -Level ERROR
    if ($C.lock) { Exit-ScrcpyLaunchLock -Lock $C.lock }
    if ($C.push -and $C.push.Process) { try { if (-not $C.push.Process.HasExited) { $C.push.Process.Kill() } } catch { } }
    if ($C.scrcpyProc) { try { if (-not $C.scrcpyProc.HasExited) { $C.scrcpyProc.Kill() } } catch { } }
    if ($C.bridge) { Stop-HeadsetPipeBridge -Bridge $C.bridge -SafeName $C.safe }
    foreach ($w in @($C.errWriter, $(if ($C.push) { $C.push.ErrorWriter } else { $null }))) { try { if ($w) { $w.Dispose() } } catch { } }
    # Release our claim (only if it is still ours).
    try {
        Edit-VoiceState -Edit {
            param($s)
            $c = $s.listens[$voiceKey]
            if ($c -and [string]$c['state'] -eq 'starting' -and [int]$c['ownerPid'] -eq [int]$PID) { [void]$s.listens.Remove($voiceKey) }
        }
    } catch { }
    return @{ Ok = $false; AlreadyRunning = $false; MicPath = ''; RecordFile = ''; Error = $Why }
}

# Waits until mediamtx lists one path as published (Get-MediaMtxPathStates, one API read every
# 50 ms), or -Process exits, or -TimeoutMs passes. $true when the path is ready; $false on
# timeout, process exit or an unreadable API (the caller then goes on as before). Never throws.
# Example: Wait-VoiceMicPathReady -MicPath 'mic/q3_red' -Process $push.Process -TimeoutMs 2000
function Wait-VoiceMicPathReady {
    param([Parameter(Mandatory)][string]$MicPath, [System.Diagnostics.Process]$Process, [int]$TimeoutMs = 2000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        try { if ($Process -and $Process.HasExited) { return $false } } catch { return $false }
        $states = $null
        try { $states = Get-MediaMtxPathStates -TimeoutMs 300 } catch { $states = $null }
        if ($states -and $states[$MicPath] -and [bool]$states[$MicPath].Ready) { return $true }
        Start-Sleep -Milliseconds 50
    }
    return $false
}

# Stops listening to a headset (or cancels a start in progress). Sent by the headset app: the app is asked
# to stop (its telemetry answer repeats it, see Test-VoiceMicWanted). Else scrcpy is ended first so the
# pipe closes and ffmpeg finishes its .mka file by itself; ffmpeg is killed only if it is still
# there after a few seconds. Processes are matched by name and start time. Works from any
# process (pids from the voice state). Idempotent. Returns @{ Ok; WasListening }.
# Example: Stop-VoiceListen -HeadsetId 3
function Stop-VoiceListen {
    param([Parameter(Mandatory)][int]$HeadsetId)
    $key = [string]$HeadsetId
    $was = $false
    try {
        $state = Get-VoiceStateData
        $entry = $state.listens[$key]
        $local = $script:VoiceListenLocal[$key]
        if ($entry) {
            $was = $true
            if ([string]$entry['source'] -eq 'companion' -and -not $state.readyMics[$key]) { [void](Invoke-CompanionPostMany -Requests @(@{ Key = $key; IP = [string]$entry['ip']; Path = '/voice/mic/stop'; Body = @{} }) -TimeoutMs 1000) }
            $ffId = [int]$entry.ffmpegPid; $ffStart = [long]$entry['ffmpegStart']
            Stop-VoiceProcess -ProcessId ([int]$entry.scrcpyPid) -Name 'scrcpy' -StartTicks ([long]$entry['scrcpyStart'])
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ((Test-VoiceProcessAlive -ProcessId $ffId -Name 'ffmpeg' -StartTicks $ffStart) -and $sw.ElapsedMilliseconds -lt $script:VoiceListenStopWaitMs) { Start-Sleep -Milliseconds 100 }
            Stop-VoiceProcess -ProcessId $ffId -Name 'ffmpeg' -StartTicks $ffStart
        }
        if ($local) {
            if ($local.Bridge) { Stop-HeadsetPipeBridge -Bridge $local.Bridge -SafeName ([string]$local.SafeName) }
            foreach ($w in @($local.ScrcpyWriter, $local.FfmpegWriter)) { try { if ($w) { $w.Dispose() } } catch { } }
            [void]$script:VoiceListenLocal.Remove($key)
        }
        if ($entry) {
            $voiceKey = $key
            Edit-VoiceState -Edit { param($s) [void]$s.listens.Remove($voiceKey) }
            Write-Log ("Voice: listen on headset {0} stopped" -f $HeadsetId) -Level INFO
        }
        return @{ Ok = $true; WasListening = $was }
    } catch {
        Write-Log ("Stop-VoiceListen failed: {0}" -f $_.Exception.Message) -Level WARNING
        return @{ Ok = $false; WasListening = $was }
    }
}

# Forgets everything voice-related about a removed headset (called by Remove-Headset): stops its
# listen and drops it from every operator session. Group membership goes by ON DELETE CASCADE.
# Example: Remove-VoiceHeadsetState -HeadsetId 3
function Remove-VoiceHeadsetState {
    param([Parameter(Mandatory)][int]$HeadsetId)
    [void](Stop-VoiceListen -HeadsetId $HeadsetId)
    $voiceId = $HeadsetId
    Edit-VoiceState -Edit {
        param($s)
        foreach ($k in @($s.operators.Keys)) {
            $left = @(@($s.operators[$k].headsetIds) | Where-Object { [int]$_ -ne $voiceId })
            if ($left.Count -eq 0) { [void]$s.operators.Remove($k) } else { $s.operators[$k].headsetIds = $left }
        }
    }
}


# ---- sounds: conference start / stop, announcement --------------------------------------------
# A sound is a 48 kHz mono WAV in data\voice_sounds (git-ignored). Built-in ones are synthesized by ffmpeg on first
# use (no third-party audio); uploaded ones are converted from the file the operator sends (MP3, WAV, OGG, FLAC,
# M4A), at most $script:VoiceSoundMaxSec long. A sound plays like a talk of the operator 'VRHM sounds' (ffmpeg
# push, POST /voice/play with maxSec, no chime) and ends by itself. Choices (config.json PTT section, read from the
# file so a save on the config page applies at once): announce_sound (default 'builtin:station'; 'chime' = the two tones
# the headset app plays itself), announce_end_sound (default 'builtin:roger', played when the announcement ends),
# conference_start_sound, conference_stop_sound. A choice is 'none', 'chime' (announcement only), 'builtin:<id>' or
# 'custom:<id>'.
$script:VoiceSoundOperator    = 'VRHM sounds'
$script:VoiceSoundMaxBytes    = 3MB
$script:VoiceSoundMaxSec      = 8
$script:VoiceSoundLeadMs      = 1000       # silence in front of the stream: the headset connects meanwhile
$script:VoiceSoundDefaults    = @{ announce = 'builtin:station'; announce_end = 'builtin:roger'; conference_start = 'builtin:rise'; conference_stop = 'builtin:fall' }
# Built-in sounds: notes @(frequency Hz, start s, length s, decay per s). Own designs, simple intervals.
$script:VoiceSoundBuiltins = [ordered]@{
    station = @{ Label = 'Station chime'; Notes = @(@(659.3, 0, 0.55, 5), @(784.0, 0.45, 0.55, 5), @(1046.5, 0.9, 1.1, 3.5)) }
    twotone = @{ Label = 'Two-tone';      Notes = @(@(880, 0, 0.6, 4), @(659.3, 0.5, 1.0, 3)) }
    bell    = @{ Label = 'Soft bell';     Notes = @(,@(1174.7, 0, 1.6, 2.6)) }
    beep    = @{ Label = 'Radio beep';    Notes = @(@(1500, 0, 0.09, 0), @(1500, 0.16, 0.09, 0)) }
    rise    = @{ Label = 'Rising (conference start)';  Notes = @(@(523.3, 0, 0.3, 6), @(659.3, 0.14, 0.3, 6), @(784.0, 0.28, 0.6, 4)) }
    fall    = @{ Label = 'Falling (conference end)';   Notes = @(@(784.0, 0, 0.3, 6), @(659.3, 0.14, 0.3, 6), @(523.3, 0.28, 0.6, 4)) }
    # two short blasts of a major-third chord, held (announcement start); a quick two-tone end beep (announcement end)
    horn    = @{ Label = 'Horn (announcement)';        Notes = @(@(440, 0, 0.42, 0.8), @(554.4, 0, 0.42, 0.8), @(440, 0.55, 0.75, 0.8), @(554.4, 0.55, 0.75, 0.8)) }
    roger   = @{ Label = 'Roger beep (announcement end)'; Notes = @(@(1200, 0, 0.08, 0), @(1650, 0.1, 0.12, 0)) }
}

# Folder of the sound files (created). Example: Get-VoiceSoundFolder
function Get-VoiceSoundFolder {
    $dir = Join-Path $global:ScriptPath 'data\voice_sounds'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    return $dir
}

# Pure. ffmpeg aevalsrc expression of a note list (sine plus a soft octave, 5 ms attack, exponential decay).
# Example: ConvertTo-VoiceSoundExpression -Notes @(@(880, 0, 0.5, 4))
function ConvertTo-VoiceSoundExpression {
    param([Parameter(Mandatory)][object[]]$Notes)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $parts = foreach ($n in $Notes) {
        $f = [double]$n[0]; $s = [double]$n[1]; $len = [double]$n[2]; $d = [double]$n[3]
        $e = [string]::Format($inv, 'between(t,{0},{1})*min(1,(t-{0})*200)*min(1,({1}-t)*100)*exp(-(t-{0})*{2})*(0.32*sin(2*PI*{3}*t)+0.08*sin(4*PI*{3}*t))', $s, ($s + $len), $d, $f)
        $e
    }
    return ($parts -join '+')
}

# Pure. Length in seconds of a 48 kHz mono 16-bit WAV of -Bytes bytes. Example: Get-VoiceSoundSeconds -Bytes 96044
function Get-VoiceSoundSeconds {
    param([Parameter(Mandatory)][long]$Bytes)
    return [Math]::Round([Math]::Max(0, $Bytes - 44) / 96000.0, 2)
}

# Pure. Audio container of the first bytes of a file: mp3 | wav | ogg | flac | m4a, or '' when none of them.
# Example: Get-VoiceSoundFormat -Head ([byte[]](0x49,0x44,0x33,4,0,0,0,0,0,0,0,0))
function Get-VoiceSoundFormat {
    param([Parameter(Mandatory)][byte[]]$Head)
    if ($Head.Length -lt 12) { return '' }
    $ascii = [System.Text.Encoding]::ASCII
    if ($ascii.GetString($Head, 0, 3) -eq 'ID3' -or ($Head[0] -eq 0xFF -and ($Head[1] -band 0xE0) -eq 0xE0)) { return 'mp3' }
    if ($ascii.GetString($Head, 0, 4) -eq 'RIFF' -and $ascii.GetString($Head, 8, 4) -eq 'WAVE') { return 'wav' }
    if ($ascii.GetString($Head, 0, 4) -eq 'OggS') { return 'ogg' }
    if ($ascii.GetString($Head, 0, 4) -eq 'fLaC') { return 'flac' }
    if ($ascii.GetString($Head, 4, 4) -eq 'ftyp') { return 'm4a' }
    return ''
}

# Runs ffmpeg once and waits (sound files only). Returns @{ Ok; Error }.
function Invoke-VoiceSoundFfmpeg {
    param([Parameter(Mandatory)][string[]]$ArgList, [int]$TimeoutSec = 20)
    if (-not $global:ffmpegFilePath -or -not (Test-Path -LiteralPath $global:ffmpegFilePath)) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'FfmpegMissing' -Fallback 'ffmpeg.exe was not found.') } }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $global:ffmpegFilePath
    $psi.Arguments = (@('-hide_banner', '-loglevel', 'error', '-y') + $ArgList | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch { }; return @{ Ok = $false; Error = 'ffmpeg took too long' } }
    $err = ([string]$errTask.Result).Trim()
    if ($p.ExitCode -ne 0) { return @{ Ok = $false; Error = $(if ($err) { ($err -split "`n")[-1] } else { 'ffmpeg failed' }) } }
    return @{ Ok = $true; Error = '' }
}

# Path of the WAV of a sound id (a built-in one is made on first use), or '' when there is none.
# Example: Get-VoiceSoundFile -Id 'builtin:station'
function Get-VoiceSoundFile {
    param([Parameter(Mandatory)][string]$Id)
    $dir = Get-VoiceSoundFolder
    if ($Id -match '^builtin:([a-z0-9]+)\z') {
        $spec = $script:VoiceSoundBuiltins[$Matches[1]]
        if (-not $spec) { return '' }
        $file = Join-Path $dir ('builtin_{0}.wav' -f $Matches[1])
        if (Test-Path -LiteralPath $file) { return $file }
        $len = ($spec.Notes | ForEach-Object { [double]$_[1] + [double]$_[2] } | Measure-Object -Maximum).Maximum + 0.05
        $expr = ConvertTo-VoiceSoundExpression -Notes $spec.Notes
        $r = Invoke-VoiceSoundFfmpeg -ArgList @('-f', 'lavfi', '-i', ("aevalsrc='{0}':s=48000:d={1}" -f $expr, ([string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.00}', $len))), '-ac', '1', '-c:a', 'pcm_s16le', $file)
        if (-not $r.Ok) { Write-Log ("Voice: built-in sound {0} not made: {1}" -f $Id, $r.Error) -Level WARNING; return '' }
        return $file
    }
    if ($Id -match '^custom:([a-z0-9_-]{1,40})\z') {
        $file = Join-Path $dir ('custom_{0}.wav' -f $Matches[1])
        if (Test-Path -LiteralPath $file) { return $file }
    }
    return ''
}

# The sounds: @{ Builtin = @(@{Id; Label}); Custom = @(@{Id; Name; DurationSec}) }. Example: (Get-VoiceSounds).Custom
function Get-VoiceSounds {
    $builtin = @($script:VoiceSoundBuiltins.Keys | ForEach-Object { @{ Id = 'builtin:' + $_; Label = (Get-VoiceText -Key ('Sound_' + $_) -Fallback $script:VoiceSoundBuiltins[$_].Label) } })
    $custom = @()
    try {
        $dir = Get-VoiceSoundFolder
        $names = @{}
        $idx = Join-Path $dir 'custom_names.json'
        if (Test-Path -LiteralPath $idx) { $j = Get-Content -LiteralPath $idx -Raw -Encoding UTF8 | ConvertFrom-Json; if ($j) { $j.PSObject.Properties | ForEach-Object { $names[$_.Name] = [string]$_.Value } } }
        $custom = @(Get-ChildItem -LiteralPath $dir -Filter 'custom_*.wav' -File | Sort-Object Name | ForEach-Object {
            $id = $_.BaseName.Substring(7)
            @{ Id = 'custom:' + $id; Name = $(if ($names[$id]) { $names[$id] } else { $id }); DurationSec = (Get-VoiceSoundSeconds -Bytes $_.Length) }
        })
    } catch { Write-Log ("Get-VoiceSounds failed: {0}" -f $_.Exception.Message) -Level WARNING }
    return @{ Builtin = $builtin; Custom = $custom }
}

# The sound chosen for -Kind, read from config.json (a save on the config page applies at once); a choice whose
# file is gone falls back to the default. Example: Get-VoiceSoundChoice -Kind announce
function Get-VoiceSoundChoice {
    param([Parameter(Mandatory)][ValidateSet('announce', 'announce_end', 'conference_start', 'conference_stop')][string]$Kind)
    $v = ''
    try {
        $path = if ($global:ConfigFilePath) { $global:ConfigFilePath } else { Join-Path $global:ScriptPath 'config\config.json' }
        $cfg = Read-ConfigJson -ConfigFilePath $path -NonInteractive
        if ($cfg -and $cfg.PTT -and $cfg.PTT.PSObject.Properties[$Kind + '_sound']) { $v = ([string]$cfg.PTT.($Kind + '_sound')).Trim() }
    } catch { }
    if (-not $v) { return $script:VoiceSoundDefaults[$Kind] }
    if ($v -eq 'none' -or ($v -eq 'chime' -and $Kind -eq 'announce')) { return $v }
    if ($v -match '^(builtin|custom):' -and (($v -match '^builtin:' -and $script:VoiceSoundBuiltins[$v.Substring(8)]) -or (Get-VoiceSoundFile -Id $v))) { return $v }
    return $script:VoiceSoundDefaults[$Kind]
}

# Sets the sound of -Kind (config.json). Returns @{ Ok; Error }. Example: Set-VoiceSound -Kind announce -Id 'builtin:station'
function Set-VoiceSound {
    param([Parameter(Mandatory)][ValidateSet('announce', 'announce_end', 'conference_start', 'conference_stop')][string]$Kind, [Parameter(Mandatory)][string]$Id)
    $ok = $Id -eq 'none' -or ($Id -eq 'chime' -and $Kind -eq 'announce') -or ($Id -match '^builtin:' -and $script:VoiceSoundBuiltins[$Id.Substring(8)]) -or ($Id -match '^custom:' -and (Get-VoiceSoundFile -Id $Id))
    if (-not $ok) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'SoundUnknown' -Fallback 'Unknown sound.') } }
    return (Set-VoiceConfigValue -Name ($Kind + '_sound') -Value $Id)
}

# Adds an uploaded sound: checks the size and the format, converts it to the 48 kHz mono WAV the headsets play
# (cut at $script:VoiceSoundMaxSec, loudness evened out). Returns @{ Ok; Id; Error }.
# Example: Add-VoiceSound -Path 'C:\sounds\gong.mp3' -Name 'Gong'
function Add-VoiceSound {
    param([Parameter(Mandatory)][string]$Path, [string]$Name = '')
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @{ Ok = $false; Id = ''; Error = 'File not found.' } }
        $len = (Get-Item -LiteralPath $Path).Length
        if ($len -gt $script:VoiceSoundMaxBytes -or $len -lt 64) { return @{ Ok = $false; Id = ''; Error = (Get-VoiceText -Key 'SoundTooBig' -Fallback 'The file must be between 64 bytes and 3 MB.') } }
        $fs = [System.IO.File]::OpenRead($Path)
        try { $head = New-Object byte[] 12; [void]$fs.Read($head, 0, 12) } finally { $fs.Dispose() }
        if (-not (Get-VoiceSoundFormat -Head $head)) { return @{ Ok = $false; Id = ''; Error = (Get-VoiceText -Key 'SoundFormat' -Fallback 'Not an audio file (MP3, WAV, OGG, FLAC or M4A).') } }
        if (-not $Name) { $Name = [System.IO.Path]::GetFileNameWithoutExtension($Path) }
        $Name = (($Name -replace '[^\x20-\x7E]', '') -replace '\s+', ' ').Trim()
        if ($Name.Length -gt 40) { $Name = $Name.Substring(0, 40) }
        if (-not $Name) { $Name = 'Sound' }
        $slug = ($Name.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
        if (-not $slug) { $slug = 'sound' }
        if ($slug.Length -gt 30) { $slug = $slug.Substring(0, 30) }
        $dir = Get-VoiceSoundFolder
        $id = $slug; $n = 2
        while (Test-Path -LiteralPath (Join-Path $dir ('custom_{0}.wav' -f $id))) { $id = '{0}-{1}' -f $slug, $n; $n++ }
        $out = Join-Path $dir ('custom_{0}.wav' -f $id)
        $r = Invoke-VoiceSoundFfmpeg -ArgList @('-i', $Path, '-vn', '-t', [string]$script:VoiceSoundMaxSec, '-ac', '1', '-ar', '48000', '-af', 'loudnorm=I=-16:TP=-1.5', '-c:a', 'pcm_s16le', $out)
        if (-not $r.Ok -or -not (Test-Path -LiteralPath $out) -or (Get-Item -LiteralPath $out).Length -lt 4844) {
            if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
            return @{ Ok = $false; Id = ''; Error = (Get-VoiceText -Key 'SoundFormat' -Fallback 'Not an audio file (MP3, WAV, OGG, FLAC or M4A).') }
        }
        $idx = Join-Path $dir 'custom_names.json'
        $names = @{}
        if (Test-Path -LiteralPath $idx) { $j = Get-Content -LiteralPath $idx -Raw -Encoding UTF8 | ConvertFrom-Json; if ($j) { $j.PSObject.Properties | ForEach-Object { $names[$_.Name] = [string]$_.Value } } }
        $names[$id] = $Name
        [System.IO.File]::WriteAllText($idx, ($names | ConvertTo-Json -Compress), (New-Object System.Text.UTF8Encoding($false)))
        Write-Log ("Voice: sound '{0}' added (custom:{1})" -f $Name, $id) -Level INFO
        return @{ Ok = $true; Id = 'custom:' + $id; Error = '' }
    } catch {
        Write-Log ("Add-VoiceSound failed: {0}" -f $_.Exception.Message) -Level ERROR
        return @{ Ok = $false; Id = ''; Error = [string]$_.Exception.Message }
    }
}

# Deletes an uploaded sound; a choice that used it goes back to its default. Returns @{ Ok; Error }.
# Example: Remove-VoiceSound -Id 'custom:gong'
function Remove-VoiceSound {
    param([Parameter(Mandatory)][string]$Id)
    $file = Get-VoiceSoundFile -Id $Id
    if ($Id -notmatch '^custom:' -or -not $file) { return @{ Ok = $false; Error = (Get-VoiceText -Key 'SoundUnknown' -Fallback 'Unknown sound.') } }
    try {
        foreach ($k in @('announce', 'announce_end', 'conference_start', 'conference_stop')) {
            if ((Get-VoiceSoundChoice -Kind $k) -eq $Id) { [void](Set-VoiceConfigValue -Name ($k + '_sound') -Value $script:VoiceSoundDefaults[$k]) }
        }
        Remove-Item -LiteralPath $file -Force
        Write-Log ("Voice: sound {0} deleted" -f $Id) -Level INFO
        return @{ Ok = $true; Error = '' }
    } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } }
}

# Plays a sound in the headsets of a target and returns at once: the push and the headset end by themselves
# (maxSec). -Kind picks the configured sound; -Id a given one. Returns @{ Ok; Played; DurationSec; Error }
# (Played = $false when the choice is 'none' or 'chime'). Example: Send-VoiceSound -Kind conference_start -TargetType group -TargetId 2
function Send-VoiceSound {
    param(
        [ValidateSet('', 'announce', 'announce_end', 'conference_start', 'conference_stop')][string]$Kind = '',
        [string]$Id = '',
        [Parameter(Mandatory)][ValidateSet('headset', 'group', 'all')][string]$TargetType,
        [int]$TargetId = 0
    )
    if (-not $Id) { $Id = if ($Kind) { Get-VoiceSoundChoice -Kind $Kind } else { 'none' } }
    if ($Id -eq 'none' -or $Id -eq 'chime') { return @{ Ok = $true; Played = $false; DurationSec = 0; Error = '' } }
    $file = Get-VoiceSoundFile -Id $Id
    if (-not $file) { return @{ Ok = $false; Played = $false; DurationSec = 0; Error = (Get-VoiceText -Key 'SoundUnknown' -Fallback 'Unknown sound.') } }
    $sec = Get-VoiceSoundSeconds -Bytes (Get-Item -LiteralPath $file).Length
    $lead = $script:VoiceSoundLeadMs
    $push = Start-VoiceOperatorPush -Operator $script:VoiceSoundOperator -Source 'sound' -DurationSec ([int][Math]::Ceiling($sec + $lead / 1000.0 + 0.5)) `
        -InputArgs @('-i', $file, '-af', ('adelay={0}:all=1,apad=pad_dur=0.5,arealtime' -f $lead))
    if (-not $push.Ok) { return @{ Ok = $false; Played = $false; DurationSec = 0; Error = $push.Error } }
    [void](Wait-VoicePathReady -Path $push.Path -TimeoutMs 1500)
    # The announcement sound is exclusive like the announcement itself: the voice that starts during it does not
    # silence it (the headset mixes two exclusive voices) and every other voice stays silenced.
    # The announcement sounds (start and roger end) hush the headset microphones like the announcement voice.
    $res = Start-VoicePtt -Operator $script:VoiceSoundOperator -TargetType $TargetType -TargetId $TargetId -NoChime -Exclusive:($Kind -eq 'announce') -Hush:($Kind -eq 'announce' -or $Kind -eq 'announce_end') -ConnectedOnly:($Kind -eq 'announce' -or $Kind -eq 'announce_end') -MaxSec ([int][Math]::Ceiling($sec + $lead / 1000.0 + 2))
    return @{ Ok = [bool]$res.Ok; Played = [bool]$res.Ok; DurationSec = $sec; Error = [string]$res.Error }
}
