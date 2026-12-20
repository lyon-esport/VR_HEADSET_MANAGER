#Requires -Version 5.1
<#
.SYNOPSIS
    Push-to-talk voice groups (migration 012) and the voice state in app_kv.

.DESCRIPTION
    Dot-sourced by Invoke-DbTests.ps1 inside a section context. Real SQLite databases in
    throwaway folders: the group CRUD and its validation, many-to-many membership, the ON DELETE
    CASCADE of both foreign keys (a deleted group, a removed headset), the voice_groups change
    counter, group target resolution, and the voice_state document (round trip, stale cleanup,
    removal of a headset). No network, no headset, no process is started.

    ASCII only.
#>

$modulesRoot = Join-Path -Path (Get-DbTestRepoRoot) -ChildPath 'modules'
. (Join-Path $modulesRoot 'logging.ps1')
. (Join-Path $modulesRoot 'utils.ps1')
. (Join-Path $modulesRoot 'network_scanner.ps1')

$global:msg = Import-PowerShellDataFile -Path (Join-Path $modulesRoot 'translations\en-US.psd1')

. (Join-Path $modulesRoot 'scrcpy_launcher.ps1')
$global:scrcpyParameters         = [PSCustomObject]@{}
$global:scrcpyDefaultFps         = 30
$global:scrcpyDefaultBitrateMbps = 8
function Get-ScrcpyDefaultView { param([string]$Model) return 'square' }

# Side effects that belong to modules this layer does not load (same stubs as the Apps layer).
function Write-htmlMonitor            { param($h) }
function Update-HeadsetMonitoringFile { }
function Update-HeadsetVideoFile      { }
function Update-HeadsetTimerFile      { }
function Initialize-TimerFiles        { }
function Get-ScrcpyProcess            { param($displayName, $headsetIP) return $null }
function Convert-Displayname          { param($Name) return ($Name -replace ' ', '_') }
function Stop-HeadsetTimer            { param($headsetId) }
function Get-TimerFilePath            { param($headsetId) return (Join-Path $global:ScriptPath "website\timer\$headsetId.txt") }
function Get-TimerRunFilePath         { param($headsetId) return (Join-Path $global:ScriptPath "website\timer\$headsetId.run") }
function Get-HeadsetSitePath          { param($Name, $Kind) return (Join-Path $global:ScriptPath "website\generated\$Name[$Kind].html") }

. (Join-Path $modulesRoot 'headsets_manager.ps1')
. (Join-Path $modulesRoot 'companion_api.ps1')
. (Join-Path $modulesRoot 'voice_ptt.ps1')
. (Join-Path $modulesRoot 'voice_conference.ps1')

# No network: every Companion call of the voice backend fails at once.
function Invoke-CompanionPostMany {
    param([array]$Requests, [string]$Token = '', [int]$CompanionPort = 8765, [int]$TimeoutMs = 1500)
    return @($Requests | ForEach-Object { @{ Key = $_.Key; Ok = $false; Status = 0; Error = 'offline'; Ms = 0; Response = $null } })
}

function New-VoiceSandbox {
    <#
    .SYNOPSIS
        Sandbox with a schema and three headsets (A, B, C).
    #>
    param([string]$Name = 'voice')
    $sandbox = New-TempDatabaseRoot -Name $Name
    Initialize-Database -Role Main -SkipBackup | Out-Null

    $logFolder = Join-Path $sandbox.Root 'logs'
    New-Item -ItemType Directory -Path $logFolder -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $sandbox.Root 'website\generated') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $sandbox.Root 'website\timer') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $sandbox.Root 'templates\data') -Force | Out-Null
    $global:logFolder             = $logFolder
    $global:logFile               = Join-Path $logFolder 'dbtest.log'
    $global:knownHeadsetsFilePath = Join-Path $sandbox.DataFolder 'known_headsets.csv'

    Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
    Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
    Add-Headset -IPAddress '10.0.0.3' -Name 'C' -Model 'Quest 3' -SerialNumber 'SER-C'
    $ids = @{
        A = [int](Resolve-HeadsetIdByName -Name 'A')
        B = [int](Resolve-HeadsetIdByName -Name 'B')
        C = [int](Resolve-HeadsetIdByName -Name 'C')
    }
    return @{ Sandbox = $sandbox; Ids = $ids }
}

Invoke-RegressionTest -Name 'voice groups: create, rename, recolour, list, validation' -Test {
    $s = New-VoiceSandbox -Name 'vgcrud'
    try {
        $r = New-VoiceGroup -Name '  Team red  ' -Color '#EF4444'
        Assert-True $r.Ok 'a valid group is created'
        $g = @(Get-VoiceGroups)
        Assert-Equal 1 $g.Count 'one group listed'
        Assert-Equal 'Team red' $g[0].Name 'the name is trimmed'
        Assert-Equal '#ef4444' $g[0].Color 'the colour is stored in lower case'

        Assert-False (New-VoiceGroup -Name 'TEAM RED').Ok 'a name is unique, ignoring case'
        Assert-False (New-VoiceGroup -Name '').Ok 'an empty name is refused'
        Assert-False (New-VoiceGroup -Name ('x' * 41)).Ok 'a 41 character name is refused'
        Assert-True  (New-VoiceGroup -Name ('x' * 40)).Ok 'a 40 character name is accepted'
        Assert-False (New-VoiceGroup -Name 'Bad colour' -Color 'red').Ok 'a colour that is not #rrggbb is refused'

        $u = Set-VoiceGroup -Id $g[0].Id -Name 'Team crimson' -Color '#dc2626' -SortOrder 9
        Assert-True $u.Ok 'rename and recolour'
        $g2 = @(Get-VoiceGroups) | Where-Object { $_.Id -eq $g[0].Id }
        Assert-Equal 'Team crimson' $g2.Name 'renamed'
        Assert-Equal 9 $g2.SortOrder 'sort order changed'
        Assert-False (Set-VoiceGroup -Id 9999 -Name 'x').Ok 'an unknown group is refused'
        Assert-True  (Set-VoiceGroup -Id $g[0].Id -Color '#111111').Ok 'only the colour changes when only it is given'
        Assert-Equal 'Team crimson' ((@(Get-VoiceGroups) | Where-Object { $_.Id -eq $g[0].Id }).Name) 'the name was kept'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice groups: a headset is in one group, adding it elsewhere moves it' -Test {
    $s = New-VoiceSandbox -Name 'vgone'
    try {
        $red  = (New-VoiceGroup -Name 'Red').Id
        $blue = (New-VoiceGroup -Name 'Blue').Id
        $sm = Set-VoiceGroupMembers -GroupId $red -HeadsetIds @($s.Ids.A, $s.Ids.B)
        Assert-True $sm.Ok ('set members of red: ' + $sm.Error)
        Assert-Equal 0 @($sm.Moved).Count 'nothing moved into an empty group set'
        $mv = Add-VoiceGroupMember -GroupId $blue -HeadsetId $s.Ids.A
        Assert-True $mv.Ok 'add A to blue'
        Assert-Equal $red $mv.FromGroupId 'A came from red'
        $again = Add-VoiceGroupMember -GroupId $blue -HeadsetId $s.Ids.A
        Assert-True ($again.Ok -and $again.FromGroupId -eq 0) 'adding twice is a no-op'

        $groups = @(Get-VoiceGroups)
        $gr = $groups | Where-Object { $_.Id -eq $red }
        $gb = $groups | Where-Object { $_.Id -eq $blue }
        Assert-True ($gb.HeadsetIds -contains $s.Ids.A) 'A is in blue'
        Assert-False ($gr.HeadsetIds -contains $s.Ids.A) 'A left red'
        Assert-Equal 1 $gr.HeadsetIds.Count 'red keeps B only'

        $rp = Set-VoiceGroupMembers -GroupId $red -HeadsetIds @($s.Ids.A, $s.Ids.C)
        Assert-True $rp.Ok 'replace the member set of red'
        Assert-True (@($rp.Moved).Count -eq 1 -and @($rp.Moved)[0].HeadsetId -eq $s.Ids.A -and @($rp.Moved)[0].FromGroupId -eq $blue) 'the replace reports A moved from blue'
        $groups = @(Get-VoiceGroups)
        Assert-Equal 0 (($groups | Where-Object { $_.Id -eq $blue }).HeadsetIds.Count) 'blue is empty: A moved back to red'
        Assert-Equal 2 (($groups | Where-Object { $_.Id -eq $red }).HeadsetIds.Count) 'red has A and C, B was dropped'

        $err = ''
        try { Invoke-DbNonQuery -Name 'voice_group_members.add' -Parameters @{ group_id = $blue; headset_id = $s.Ids.A } | Out-Null } catch { $err = $_.Exception.Message }
        Assert-Equal 1 @(($groups | Where-Object { $_.HeadsetIds -contains $s.Ids.A })).Count 'the database keeps one group per headset'
        Assert-Equal 0 ((@(Get-VoiceGroups) | Where-Object { $_.Id -eq $blue }).HeadsetIds.Count) 'a raw second add is refused or ignored by the unique index'

        Assert-True (Remove-VoiceGroupMember -GroupId $red -HeadsetId $s.Ids.A).Ok 'remove A from red'
        Assert-Equal 0 @(@(Get-VoiceGroups) | Where-Object { $_.HeadsetIds -contains $s.Ids.A }).Count 'A is in no group'
        Assert-False (Add-VoiceGroupMember -GroupId 9999 -HeadsetId $s.Ids.A).Ok 'an unknown group is refused'
        Assert-False (Add-VoiceGroupMember -GroupId $blue -HeadsetId 99999).Ok 'an unknown headset is refused'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice groups: migration 014 keeps the newest membership and reports the others' -Test {
    $s = New-VoiceSandbox -Name 'vgmig'
    try {
        $red  = (New-VoiceGroup -Name 'Red').Id
        $blue = (New-VoiceGroup -Name 'Blue').Id
        # Rebuild the pre-014 state: no unique index, A in red then in blue, B in red.
        Invoke-DbNonQuery -Sql 'DROP INDEX IF EXISTS ux_voice_members_headset;' | Out-Null
        foreach ($p in @(@($red, $s.Ids.A), @($red, $s.Ids.B), @($blue, $s.Ids.A))) {
            Invoke-DbNonQuery -Sql ('INSERT INTO voice_group_members (group_id, headset_id) VALUES ({0}, {1});' -f $p[0], $p[1]) | Out-Null
        }
        $file = Join-Path $modulesRoot 'db\schema\014_voice_group_one_per_headset.sql'
        Invoke-DbNonQuery -Sql (Get-Content -LiteralPath $file -Raw -Encoding UTF8) | Out-Null
        $script:VoiceGroupReportDone = $true
        $groups = @(Get-VoiceGroups)
        Assert-True (($groups | Where-Object { $_.Id -eq $blue }).HeadsetIds -contains $s.Ids.A) 'A stays in blue, its latest group'
        Assert-Equal 1 (($groups | Where-Object { $_.Id -eq $red }).HeadsetIds.Count) 'red keeps B only'
        Assert-Equal 1 (Write-VoiceGroupMembershipReport) 'one removed membership is reported'
        Assert-Equal 0 (Write-VoiceGroupMembershipReport) 'the report is written once'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice groups: deleting a group or removing a headset cascades' -Test {
    $s = New-VoiceSandbox -Name 'vgcascade'
    try {
        $red  = (New-VoiceGroup -Name 'Red').Id
        $blue = (New-VoiceGroup -Name 'Blue').Id
        Set-VoiceGroupMembers -GroupId $red  -HeadsetIds @($s.Ids.A, $s.Ids.B) | Out-Null
        Set-VoiceGroupMembers -GroupId $blue -HeadsetIds @($s.Ids.C) | Out-Null

        Remove-Headset -ID $s.Ids.A
        $groups = @(Get-VoiceGroups)
        Assert-Equal 2 $groups.Count 'removing a headset keeps the groups'
        $redIds = @(($groups | Where-Object { $_.Id -eq $red }).HeadsetIds)
        Assert-True ($redIds.Count -eq 1 -and $redIds[0] -eq $s.Ids.B) 'A left red by cascade'
        $blueIds = @(($groups | Where-Object { $_.Id -eq $blue }).HeadsetIds)
        Assert-True ($blueIds.Count -eq 1 -and $blueIds[0] -eq $s.Ids.C) 'blue keeps C'

        Assert-True (Remove-VoiceGroup -Id $red).Ok 'delete red'
        $left = @(Invoke-DbQuery -Name 'voice_group_members.list')
        Assert-Equal 1 $left.Count 'the member rows of red went with it'
        Assert-False (Remove-VoiceGroup -Id $red).Ok 'a second delete reports an unknown group'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice groups: the voice_groups counter moves on every change' -Test {
    $s = New-VoiceSandbox -Name 'vgcounter'
    try {
        $v0 = [int](Get-DbTableVersion -Name 'voice_groups')
        $id = (New-VoiceGroup -Name 'Red').Id
        $v1 = [int](Get-DbTableVersion -Name 'voice_groups')
        Assert-True ($v1 -gt $v0) 'create moves the counter'
        Set-VoiceGroup -Id $id -Name 'Red 2' | Out-Null
        $v2 = [int](Get-DbTableVersion -Name 'voice_groups')
        Assert-True ($v2 -gt $v1) 'update moves the counter'
        Add-VoiceGroupMember -GroupId $id -HeadsetId $s.Ids.A | Out-Null
        $v3 = [int](Get-DbTableVersion -Name 'voice_groups')
        Assert-True ($v3 -gt $v2) 'a membership insert moves the counter'
        Remove-VoiceGroupMember -GroupId $id -HeadsetId $s.Ids.A | Out-Null
        $v4 = [int](Get-DbTableVersion -Name 'voice_groups')
        Assert-True ($v4 -gt $v3) 'a membership delete moves the counter'
        Remove-VoiceGroup -Id $id | Out-Null
        Assert-True ([int](Get-DbTableVersion -Name 'voice_groups') -gt $v4) 'delete moves the counter'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice target: headset, group and all resolve to rows with a real address' -Test {
    $s = New-VoiceSandbox -Name 'vgtarget'
    try {
        $g = (New-VoiceGroup -Name 'Red').Id
        Set-VoiceGroupMembers -GroupId $g -HeadsetIds @($s.Ids.A, $s.Ids.C) | Out-Null
        Add-Headset -IPAddress '127.0.0.9' -Name 'Lost' -Model 'Quest 3' -SerialNumber 'SER-L'
        $lost = [int](Resolve-HeadsetIdByName -Name 'Lost')

        $one = @(Resolve-VoiceTarget -Type headset -Id $s.Ids.B)
        Assert-Equal 1 $one.Count 'a headset resolves to one row'
        Assert-Equal '10.0.0.2' $one[0].Ip 'with its address'
        Assert-Equal 0 @(Resolve-VoiceTarget -Type headset -Id $lost).Count 'a placeholder address is left out'
        Assert-Equal 0 @(Resolve-VoiceTarget -Type headset -Id 99999).Count 'an unknown headset is empty'

        $grp = @(Resolve-VoiceTarget -Type group -Id $g)
        Assert-Equal 2 $grp.Count 'the group has two addressable members'
        $all = @(Resolve-VoiceTarget -Type all)
        Assert-Equal 3 $all.Count 'all = every registered headset with a known address'
        Assert-Equal 'Red' (Get-VoiceTargetLabel -Type group -Id $g) 'group label'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice state: round trip, stale operator cleanup, headset removal' -Test {
    $s = New-VoiceSandbox -Name 'vgstate'
    try {
        $vtFresh = Get-VoiceNowText
        $vtA = $s.Ids.A; $vtB = $s.Ids.B; $vtC = $s.Ids.C
        $vtOld = [datetime]::UtcNow.AddSeconds(-($script:VoiceOperatorSafetyNetSec + 60)).ToString('yyyy-MM-ddTHH:mm:ssZ')
        Edit-VoiceState -Edit {
            param($st)
            $st.operators['ptt/op-manu'] = @{ operator = 'manu'; path = 'ptt/op-manu'; targetType = 'group'; targetId = 1; targetName = 'Red'; headsetIds = @($vtA, $vtB); startedAt = $vtFresh }
            $st.operators['ptt/op-old']  = @{ operator = 'old';  path = 'ptt/op-old';  targetType = 'all';   targetId = 0; targetName = 'All'; headsetIds = @($vtC); startedAt = $vtOld }
            $st.listens['999'] = @{ headsetId = 999; name = 'ghost'; micPath = 'mic/ghost'; scrcpyPid = 0; ffmpegPid = 0; startedAt = $vtFresh; recordFile = '' }
        }
        $state = Get-VoiceState
        Assert-Equal 2 @($state.Operators).Count 'Get-VoiceState is read only: nothing is dropped'
        Assert-Equal 0 @($state.Listens).Count 'a listen whose processes are dead is not listed'
        Assert-True ((Invoke-VoiceStateMaintenance) -ge 2) 'maintenance removes the old session and the dead listen'
        $state = Get-VoiceState
        Assert-Equal 1 @($state.Operators).Count 'the session past the safety net was dropped'
        Assert-Equal 'manu' $state.Operators[0].Operator 'the fresh one stays'
        Assert-Equal 2 @($state.Operators[0].HeadsetIds).Count 'its headset ids survive the JSON round trip'

        # A second read gives the same (the cleanup was persisted).
        Assert-Equal 1 @((Get-VoiceState).Operators).Count 'cleanup persisted'

        Remove-VoiceHeadsetState -HeadsetId $s.Ids.A
        $ids = @((Get-VoiceState).Operators[0].HeadsetIds)
        Assert-Equal 1 $ids.Count 'the removed headset left the operator session'
        Assert-Equal $s.Ids.B $ids[0] 'B remains'
        Remove-VoiceHeadsetState -HeadsetId $s.Ids.B
        Assert-Equal 0 @((Get-VoiceState).Operators).Count 'an operator session with no headset left is dropped'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'voice remote ptt: lease queue, heartbeat, pages and the app_kv counter on a real database' -Test {
    $s = New-VoiceSandbox -Name 'vgremote'
    try {
        $holdA = 'hold-dbtest-0001'
        $v0 = Get-DbTableVersion -Name 'app_kv'
        $d = Send-VoiceRemotePtt -Operator 'Manu' -Action down -HoldId $holdA -TargetType headset -TargetId $s.Ids.A
        Assert-True $d.Ok 'a key down is queued'
        Assert-True ((Get-DbTableVersion -Name 'app_kv') -gt $v0) 'the app_kv counter moved (the SSE nudge the Talk page waits for)'
        $h1 = Send-VoiceRemotePtt -Operator 'Manu' -Action hold -HoldId $holdA
        $h2 = Send-VoiceRemotePtt -Operator 'Manu' -Action hold -HoldId $holdA
        Assert-True ($h1.Ok -and $h2.Ok -and $h2.Seq -gt $h1.Seq) 'heartbeats are queued with growing sequences'
        $u = Send-VoiceRemotePtt -Operator 'Manu' -Action up -HoldId $holdA
        Assert-True ($u.Ok -and $u.Seq -gt $h2.Seq) 'a key up follows with a higher sequence'
        $q = Get-VoiceRemotePtt -Operator 'manu'
        Assert-True $q.Ok 'the queue is readable'
        Assert-Equal 3 @($q.Commands).Count 'down, one heartbeat (the first was replaced) and up survive the JSON round trip'
        Assert-Equal 'down' $q.Commands[0].Action 'oldest first'
        Assert-Equal $holdA $q.Commands[0].HoldId 'the holdId is kept'
        Assert-Equal $s.Ids.A $q.Commands[0].TargetId 'the target id is kept'
        Assert-Equal 'headset' $q.Commands[0].TargetType 'the target type is kept'
        Assert-Equal 0 @((Get-VoiceRemotePtt -Operator 'other').Commands).Count 'another operator sees nothing'
        Assert-Equal 1 @((Get-VoiceRemotePtt -Operator 'manu' -AfterSeq $h2.Seq).Commands).Count '-AfterSeq keeps only the newer command'
        $p1 = Get-VoiceRemotePtt -Operator 'manu' -PageId 'aaa111'
        $p2 = Get-VoiceRemotePtt -Operator 'manu' -PageId 'bbb222'
        Assert-Equal 2 @($p2.Pages).Count 'two pages of one operator are listed'
        Assert-Equal 'aaa111' $p2.Pages[0] 'the oldest page is first (the owner)'
        Assert-Equal 3 @((Get-VoiceRemotePtt -Operator 'manu').Commands).Count 'registering pages keeps the commands'
        $st = Get-VoiceState
        Assert-Equal 0 @($st.Operators).Count 'the remote queue is not part of the talk state'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}
# ---------------------------------------------------------------------------
# Random operator names (migration 015)
# ---------------------------------------------------------------------------
Invoke-RegressionTest -Name 'operator names: migration 015 seeds the built-in list, add / remove / restore on a real database, the dice reads it' -Test {
    $s = New-VoiceSandbox -Name 'voice_opnames'
    try {
        $d = Get-VoiceRandomNames -Detailed
        Assert-True (-not $d.Default) 'the table is seeded (not the in-code fallback)'
        Assert-Equal (($script:VoiceOperatorNames) -join '|') (@($d.Names) -join '|') 'seeded with the built-in list, in its order'
        Assert-True ((Add-VoiceRandomName -Name 'Galactus').Ok) 'a new name is added'
        Assert-True (-not (Add-VoiceRandomName -Name 'galactus').Ok) 'the same name in another case is refused (COLLATE NOCASE)'
        Assert-Equal 'Galactus' (@(Get-VoiceRandomNames))[-1] 'a new name comes last'
        Assert-True ((Remove-VoiceRandomName -Name 'GALACTUS').Ok) 'removed in any case'
        Invoke-DbNonQuery -Sql "DELETE FROM voice_operator_names WHERE name <> 'Thanos';" | Out-Null
        $picked = @(1..6 | ForEach-Object { (Register-VoiceOperatorName -DeviceId ('dbnames{0:D4}' -f $_)).Name } | Select-Object -Unique)
        Assert-Equal 'Thanos' ($picked -join ',') 'the dice draws from the table'
        Assert-True (-not (Remove-VoiceRandomName -Name 'Thanos').Ok) 'the last name stays'
        Invoke-DbNonQuery -Sql 'DELETE FROM voice_operator_names;' | Out-Null
        Assert-True ((Get-VoiceRandomNames -Detailed).Default) 'an empty table falls back to the built-in list'
        $r = Reset-VoiceRandomNames
        Assert-True $r.Ok 'restore works'
        Assert-Equal $script:VoiceOperatorNames.Count @(Get-VoiceRandomNames).Count 'every built-in name is back'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $s.Sandbox | Out-Null
    }
}
