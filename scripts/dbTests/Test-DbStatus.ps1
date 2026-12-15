#Requires -Version 5.1
<#
.SYNOPSIS
    Live headset status: the id-keyed contract, the startup reset, the merged
    view and the battery-history sampling trigger.

.DESCRIPTION
    Dot-sourced by Invoke-DbTests.ps1 inside a section context.

    This area is ADR-0016 made concrete. Status rows carry NO identity columns:
    a rename, a reorder or a DHCP address change must not require a single
    status write. The tests below assert exactly that, because the defect the
    ADR removes - joining live status onto a headset by NAME - is silent when it
    happens and shows one headset's battery under another headset's label.

    It is also the most frequently written table in the application: the monitor
    fast path upserts every row at up to 2 Hz behind a fingerprint gate.

    ASCII only.
#>

$modulesRoot = Join-Path -Path (Get-DbTestRepoRoot) -ChildPath 'modules'
. (Join-Path $modulesRoot 'logging.ps1')
. (Join-Path $modulesRoot 'utils.ps1')
. (Join-Path $modulesRoot 'network_scanner.ps1')

$global:msg = Import-PowerShellDataFile -Path (Join-Path $modulesRoot 'translations\en-US.psd1')

# Add-Headset builds the default scrcpy profile through ConvertTo-ScrcpyProfile and
# Get-ScrcpyDefaultView (scrcpy_launcher.ps1) and reads three globals that Get-Config
# normally sets. Loaded BEFORE the stubs below so those still win for the process and
# window helpers; dot-sourcing only defines functions, nothing here launches scrcpy.
. (Join-Path $modulesRoot 'scrcpy_launcher.ps1')
$global:scrcpyParameters         = [PSCustomObject]@{}
$global:scrcpyDefaultFps         = 30
$global:scrcpyDefaultBitrateMbps = 8
# The real one indexes $global:scrcpyParameters by model, which the strict-mode harness rejects
# for a model with no entry. This is its documented fallback for an unknown model.
function Get-ScrcpyDefaultView { param([string]$Model) return 'square' }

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
# Only for Get-HeadsetInfosCsvColumn, the single source of truth for the status
# column set. Dot-sourcing defines functions; nothing here starts the monitor.
. (Join-Path $modulesRoot 'headsets_monitoring.ps1')
# Set-HeadsetAccessories / Get-HeadsetAccessories (haptic accessories, migration 013).
. (Join-Path $modulesRoot 'openhaptic_bridge.ps1')

function New-StatusSandbox {
    param([string]$Name = 'status')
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
    return $sandbox
}

function Set-TestStatus {
    <#
    .SYNOPSIS
        Write one status row the way the monitor fast path does.
    #>
    param(
        [int]$HeadsetId,
        [int]$Ping = 1,
        [int]$AdbWifi = 1,
        [string]$Battery = '80',
        [string]$Scrcpy = '-',
        [string]$RunningApp = '-'
    )
    Invoke-DbNonQuery -Name 'status.upsert' -Parameters @{
        ID                     = $HeadsetId
        Ping                   = $Ping
        ADBWifi                = $AdbWifi
        Battery                = $Battery
        Charging               = '-'
        ChargingWattage        = '-'
        BatteryPower           = '-'
        Temp                   = '-'
        CpuTemp                = '-'
        GpuTemp                = '-'
        SkinTemp               = '-'
        AdbTransport           = '-'
        AdbWifiMode            = '-'
        BatteryControllerLeft  = '-'
        BatteryControllerRight = '-'
        PowerState             = '-'
        TimeRemainingMin       = '-'
        SCRCPY                 = $Scrcpy
        RunningApp             = $RunningApp
        RunningAppIcon         = ''
    } | Out-Null
}

# ---------------------------------------------------------------------------
# Shape and contract
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'status rows keep the legacy CSV shape and carry no identity' -Test {
    $sandbox = New-StatusSandbox -Name 'stshape'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'Q3 RED' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'Q3 RED'
        Set-TestStatus -HeadsetId $id

        $rows = @(Invoke-DbQuery -Name 'status.list')
        Assert-Equal 1 $rows.Count 'one status row'

        foreach ($col in (Get-HeadsetInfosCsvColumn)) {
            Assert-True ($rows[0].PSObject.Properties.Name -contains $col) ("legacy column {0} present" -f $col)
        }

        # ADR-0016: identity must NOT be here. If these ever appear, a consumer
        # will start joining on them again and a rename will corrupt the display.
        foreach ($forbidden in @('Name', 'IPAddress', 'Brand', 'Model', 'SerialNumber')) {
            Assert-False ($rows[0].PSObject.Properties.Name -contains $forbidden) ("identity column {0} must NOT be in a status row" -f $forbidden)
        }

        Add-TestEvidence ("ID '{0}' ({1}); Ping '{2}'" -f $rows[0].ID, $rows[0].ID.GetType().Name, $rows[0].Ping)
        Assert-True ($rows[0].ID -is [string]) 'ID is TEXT so loose compares keep working'
        Assert-Equal 'True' ([string]$rows[0].Ping) 'booleans are the strings the CSV carried'
        Assert-True (ConvertTo-BoolField $rows[0].Ping) 'and ConvertTo-BoolField reads them'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'a rename or an address change writes nothing to status (ADR-0016)' -Test {
    $sandbox = New-StatusSandbox -Name 'stadr16'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'Q3 RED' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'Q3 RED'
        Set-TestStatus -HeadsetId $id -Battery '73'

        $before = Get-DbTableVersion -Name 'headset_status'

        Rename-Headset -OldName 'Q3 RED' -NewName 'Q3 BLUE' | Out-Null
        Set-HeadsetIdentity -SerialNumber 'SER-A' -IPAddress '10.0.0.99' | Out-Null

        $after = Get-DbTableVersion -Name 'headset_status'
        Add-TestEvidence ("headset_status counter {0} -> {1}" -f $before, $after)
        Assert-Equal $before $after 'neither a rename nor an address change touched the status table'

        # And the status is still attached to the same headset, now under its new
        # name and address.
        $merged = @(Get-HeadsetInfosMerged)
        Assert-Equal 1 $merged.Count 'one merged row'
        Assert-Equal 'Q3 BLUE'    ([string]$merged[0].Name)      'identity comes from the registry'
        Assert-Equal '10.0.0.99'  ([string]$merged[0].IPAddress) 'and so does the address'
        Assert-Equal '73'         ([string]$merged[0].Battery)   'while the live battery survived untouched'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'the merged view joins identity on ID and drops orphans' -Test {
    $sandbox = New-StatusSandbox -Name 'stmerge'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
        $idA = Resolve-HeadsetIdByName -Name 'A'
        $idB = Resolve-HeadsetIdByName -Name 'B'
        Set-TestStatus -HeadsetId $idA -Battery '10'
        Set-TestStatus -HeadsetId $idB -Battery '90'

        $merged = @(Get-HeadsetInfosMerged)
        Assert-Equal 2 $merged.Count 'both headsets merged'
        foreach ($col in @('ID','Name','IPAddress','Brand','Model','SerialNumber','Battery','Ping','SCRCPY')) {
            Assert-True ($merged[0].PSObject.Properties.Name -contains $col) ("merged column {0} present" -f $col)
        }
        $rowA = $merged | Where-Object { $_.Name -eq 'A' }
        Assert-Equal '10' ([string]$rowA.Battery) 'each headset kept its own live values'

        # Removing a headset must take its status with it, and the merged view
        # must not surface a row with no owner.
        Remove-Headset -ID $idA
        $merged = @(Get-HeadsetInfosMerged)
        Add-TestEvidence ("after removal: {0}" -f (($merged | ForEach-Object { $_.Name }) -join ', '))
        Assert-Equal 1 $merged.Count 'the removed headset is gone from the merged view'
        Assert-Equal 'B' ([string]$merged[0].Name) 'and the survivor is the right one'
        Assert-Equal 1 (@(Invoke-DbQuery -Name 'status.list')).Count 'its status row cascaded away too'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'merged rows come back in display order, not id order' -Test {
    $sandbox = New-StatusSandbox -Name 'storder'
    try {
        foreach ($n in @('A', 'B', 'C')) {
            Add-Headset -IPAddress ("10.0.0." + ([array]::IndexOf(@('A','B','C'), $n) + 1)) -Name $n -Model 'Quest 3' -SerialNumber ("SER-" + $n)
            Set-TestStatus -HeadsetId (Resolve-HeadsetIdByName -Name $n)
        }

        # Reorder the registry the way a drag-and-drop does: array order IS
        # display order. Status must follow it, not the id sequence.
        $rows = @(Get-KnownHeadsets)
        $reordered = @($rows | Where-Object { $_.Name -eq 'C' }) + @($rows | Where-Object { $_.Name -eq 'A' }) + @($rows | Where-Object { $_.Name -eq 'B' })
        Save-Headsets -headsets $reordered

        $merged = @(Get-HeadsetInfosMerged)
        Add-TestEvidence ("order: {0}" -f (($merged | ForEach-Object { $_.Name }) -join ' > '))
        Assert-Equal 'C' ([string]$merged[0].Name) 'display order is honoured'
        Assert-Equal 'A' ([string]$merged[1].Name) 'second in display order'
        Assert-Equal 'B' ([string]$merged[2].Name) 'third in display order'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

# ---------------------------------------------------------------------------
# Startup reset and seed
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'startup truncates stale status and seeds a default row per headset' -Test {
    $sandbox = New-StatusSandbox -Name 'stseed'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
        Set-TestStatus -HeadsetId (Resolve-HeadsetIdByName -Name 'A') -Battery '42' -Scrcpy 'Running'

        # What scripts_init.ps1 does at startup.
        Invoke-DbTransaction -Script {
            Invoke-DbNonQuery -Name 'status.truncate'     | Out-Null
            Invoke-DbNonQuery -Name 'status.seed_missing' | Out-Null
        } | Out-Null

        $rows = @(Invoke-DbQuery -Name 'status.list')
        Assert-Equal 2 $rows.Count 'every headset has a row, including the one that never reported'

        $a = $rows | Where-Object { $_.ID -eq (Resolve-HeadsetIdByName -Name 'A') }
        Add-TestEvidence ("seeded A: battery '{0}' scrcpy '{1}' ping '{2}'" -f $a.Battery, $a.SCRCPY, $a.Ping)
        Assert-Equal '-'     ([string]$a.Battery) 'stale battery from the previous run is gone'
        Assert-Equal '-'     ([string]$a.SCRCPY)  'and so is the stale scrcpy state'
        Assert-Equal 'False' ([string]$a.Ping)    'a seeded row is not reachable until something polls it'

        # The seed is idempotent: running it twice must not duplicate or reset.
        Set-TestStatus -HeadsetId (Resolve-HeadsetIdByName -Name 'A') -Battery '55'
        Invoke-DbNonQuery -Name 'status.seed_missing' | Out-Null
        $a = @(Invoke-DbQuery -Name 'status.list') | Where-Object { $_.ID -eq (Resolve-HeadsetIdByName -Name 'A') }
        Assert-Equal '55' ([string]$a.Battery) 'seed_missing leaves an existing row alone'
        Assert-Equal 2 (@(Invoke-DbQuery -Name 'status.list')).Count 'and does not duplicate rows'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'a newly added headset gets a status row without a poll' -Test {
    $sandbox = New-StatusSandbox -Name 'stnew'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        Invoke-DbNonQuery -Name 'status.seed_missing' | Out-Null
        Assert-Equal 1 (@(Invoke-DbQuery -Name 'status.list')).Count 'first headset seeded'

        Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
        Invoke-DbNonQuery -Name 'status.seed_missing' | Out-Null
        Assert-Equal 2 (@(Invoke-DbQuery -Name 'status.list')).Count 'the new headset got a row too'
        Assert-Equal 2 (@(Get-HeadsetInfosMerged)).Count 'and shows up in the merged view immediately'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

# ---------------------------------------------------------------------------
# Battery history
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'battery history samples on change, one row per second, latest wins' -Test {
    $sandbox = New-StatusSandbox -Name 'stbatt'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'
        Set-TestStatus -HeadsetId $id -Battery '-'

        # Several changes inside one second. Before migration 003 this raised
        # "UNIQUE constraint failed" and aborted the entire status batch, because
        # SQLite ignores OR REPLACE inside a trigger body. Now the last value for
        # a given second wins and nothing throws.
        foreach ($pct in @('80', '79', '79', '78')) { Set-TestStatus -HeadsetId $id -Battery $pct }

        $hist   = @(Invoke-DbQuery -Sql "SELECT ts, value AS pct FROM metric_history WHERE headset_id = $id AND metric = 'battery' ORDER BY ts;")
        $levels = @($hist | ForEach-Object { [int]$_.pct })
        Add-TestEvidence ("after burst: {0} row(s), values {1}" -f $hist.Count, ($levels -join ', '))
        Assert-Equal 1 $hist.Count 'a burst inside one second collapses to a single sample'
        Assert-Equal 78 $levels[0] 'and that sample carries the newest reading'
        Assert-False ($levels -contains 0) 'the - placeholder was never sampled as a number'

        # A change in a later second is a new sample, not an overwrite.
        Start-Sleep -Seconds 2
        Set-TestStatus -HeadsetId $id -Battery '77'
        $hist   = @(Invoke-DbQuery -Sql "SELECT ts, value AS pct FROM metric_history WHERE headset_id = $id AND metric = 'battery' ORDER BY ts;")
        $levels = @($hist | ForEach-Object { [int]$_.pct })
        Add-TestEvidence ("after the next second: {0} row(s), values {1}" -f $hist.Count, ($levels -join ', '))
        Assert-Equal 2 $hist.Count 'a change in a later second is a new sample'
        Assert-Equal 77 $levels[1] 'and it holds the new reading'

        # A repeated value never fires the trigger at all.
        $before = @(Invoke-DbQuery -Sql "SELECT ts FROM metric_history WHERE headset_id = $id AND metric = 'battery';").Count
        Set-TestStatus -HeadsetId $id -Battery '77'
        $after = @(Invoke-DbQuery -Sql "SELECT ts FROM metric_history WHERE headset_id = $id AND metric = 'battery';").Count
        Assert-Equal $before $after 'an unchanged battery value adds no history row'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'a battery burst does not abort the whole status batch (migration 003)' -Test {
    $sandbox = New-StatusSandbox -Name 'stbatch'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
        $idA = Resolve-HeadsetIdByName -Name 'A'
        $idB = Resolve-HeadsetIdByName -Name 'B'
        Set-TestStatus -HeadsetId $idA -Battery '90'
        Set-TestStatus -HeadsetId $idB -Battery '50'

        # This is the shape of the real failure: the monitor writes EVERY
        # headset in one batch, so a collision on one headset's battery history
        # used to roll back every other headset's live status for that tick.
        $rows = @()
        foreach ($pair in @(@{ Id = $idA; Pct = '89' }, @{ Id = $idB; Pct = '49' })) {
            $rows += @{
                ID = $pair.Id; Ping = 1; ADBWifi = 1; Battery = $pair.Pct
                Charging = '-'; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '-'; GpuTemp = '-'; SkinTemp = '-'; AdbTransport = '-'; AdbWifiMode = '-'
                BatteryControllerLeft = '-'; BatteryControllerRight = '-'
                PowerState = '-'; TimeRemainingMin = '-'
                SCRCPY = '-'; RunningApp = '-'; RunningAppIcon = ''
            }
        }
        Invoke-DbBatch -Name 'status.upsert' -Rows $rows | Out-Null
        Invoke-DbBatch -Name 'status.upsert' -Rows $rows | Out-Null

        $stored = @(Invoke-DbQuery -Name 'status.list')
        $a = $stored | Where-Object { $_.ID -eq $idA }
        $b = $stored | Where-Object { $_.ID -eq $idB }
        Add-TestEvidence ("A battery '{0}', B battery '{1}'" -f $a.Battery, $b.Battery)
        Assert-Equal '89' ([string]$a.Battery) 'headset A committed'
        Assert-Equal '49' ([string]$b.Battery) 'headset B committed in the same batch'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'battery history is stored ONLY in its own table (migration 005)' -Test {
    $sandbox = New-StatusSandbox -Name 'stpack'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'

        # The packed cell on headset_status is gone. Keeping the same data in two
        # shapes with two retention policies, only one of which anything read, is
        # what 005 removed - so assert the column really is absent rather than
        # trusting the migration ran.
        $cols = @(Invoke-DbQuery -Sql "PRAGMA table_info(headset_status);" | ForEach-Object { [string]$_.name })
        Add-TestEvidence ("headset_status columns: {0}" -f ($cols -join ', '))
        Assert-False ($cols -contains 'battery_history') 'the packed battery_history column is gone from headset_status'

        # A row has to exist before the view can be inspected for its shape.
        Set-TestStatus -HeadsetId $id
        $viewCols = @(Invoke-DbQuery -Name 'status.list')[0].PSObject.Properties.Name
        Assert-False ($viewCols -contains 'BatteryHistory') 'and it is gone from the status view'
        Assert-False ((Get-HeadsetInfosCsvColumn) -contains 'BatteryHistory') 'and from the canonical column list'

        # The table is still fed, by the trigger on the Battery column.
        Set-TestStatus -HeadsetId $id -Battery '80'
        Set-TestStatus -HeadsetId $id -Battery '79'
        $rows = @(Invoke-DbQuery -Sql "SELECT value AS pct FROM metric_history WHERE headset_id = $id AND metric = 'battery';")
        Assert-True ($rows.Count -gt 0) 'samples still land in the metric_history table'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'the poll runspace preloads its history from the table, per headset' -Test {
    $sandbox = New-StatusSandbox -Name 'stpreload'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
        $idA = Resolve-HeadsetIdByName -Name 'A'
        $idB = Resolve-HeadsetIdByName -Name 'B'

        foreach ($s in @(@{h=$idA;t='2026-01-01T10:00:00Z';p=80}, @{h=$idA;t='2026-01-01T10:05:00Z';p=79},
                         @{h=$idA;t='2026-01-01T10:10:00Z';p=78}, @{h=$idA;t='2026-01-01T10:15:00Z';p=77},
                         @{h=$idB;t='2026-01-01T10:00:00Z';p=50})) {
            Invoke-DbNonQuery -Sql ("INSERT INTO metric_history(headset_id, metric, ts, value) VALUES ({0}, 'battery', '{1}', {2});" -f $s.h, $s.t, $s.p) | Out-Null
        }

        # battery.recent is what the runspace calls. Newest N, returned OLDEST
        # first, because Get-BatteryTimeEstimate reads the series as a slope and
        # treats the final entry as the current level.
        $recent = @(Invoke-DbQuery -Name 'battery.recent' -Parameters @{ headset_id = $idA; limit = 3 })
        $levels = @($recent | ForEach-Object { [int]$_.pct })
        Add-TestEvidence ("A preload: {0}" -f ($levels -join ' > '))
        Assert-Equal 3 $recent.Count 'the limit is honoured'
        Assert-Equal 79 $levels[0] 'oldest of the newest three comes first'
        Assert-Equal 77 $levels[2] 'and the current level comes last'

        # Per headset, never the previous occupant of an address.
        $bRecent = @(Invoke-DbQuery -Name 'battery.recent' -Parameters @{ headset_id = $idB; limit = 3 })
        Assert-Equal 1 $bRecent.Count 'B sees only its own sample'
        Assert-Equal 50 ([int]$bRecent[0].pct) 'and it is B''s value'

        # Unlike the packed cell, these rows survive the startup status reset -
        # which is what makes the estimate genuinely restart-proof for the first
        # time.
        Invoke-DbNonQuery -Name 'status.truncate' | Out-Null
        Assert-Equal 3 (@(Invoke-DbQuery -Name 'battery.recent' -Parameters @{ headset_id = $idA; limit = 3 })).Count 'history survives a status truncate'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'maintenance prunes metric history to the retention window' -Test {
    $sandbox = New-StatusSandbox -Name 'stretain'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'

        $now = [datetime]::UtcNow
        $fresh = @(1, 5, 23)   # hours old - inside a 24h window
        $stale = @(25, 48, 200)
        foreach ($h in ($fresh + $stale)) {
            $ts = $now.AddHours(-$h).ToString('yyyy-MM-ddTHH:mm:ssZ')
            Invoke-DbNonQuery -Sql ("INSERT INTO metric_history(headset_id, metric, ts, value) VALUES ({0}, 'battery', '{1}', 50);" -f $id, $ts) | Out-Null
        }
        Assert-Equal 6 (@(Invoke-DbQuery -Sql "SELECT ts FROM metric_history WHERE headset_id = $id AND metric = 'battery';")).Count 'six samples seeded'

        # Retention is enforced by the maintenance sweep, NOT by the sampling
        # trigger: sampling fires on every battery change and sits inside the
        # monitor's batched status write, where a DELETE has no business.
        $global:databaseMetricHistoryHours = 24
        Invoke-DbMaintenance -Force | Out-Null

        $left = @(Invoke-DbQuery -Sql "SELECT ts FROM metric_history WHERE headset_id = $id AND metric = 'battery';")
        Add-TestEvidence ("{0} of 6 samples left after a 24h prune" -f $left.Count)
        Assert-Equal 3 $left.Count 'only the samples inside the window survived'

        # And it self-throttles, so the slow loop can call it every tick.
        Invoke-DbNonQuery -Sql ("INSERT INTO metric_history(headset_id, metric, ts, value) VALUES ({0}, 'battery', '{1}', 50);" -f $id, $now.AddHours(-99).ToString('yyyy-MM-ddTHH:mm:ssZ')) | Out-Null
        $global:databaseMaintenanceIntervalMin = 60
        Assert-False ([bool](Invoke-DbMaintenance)) 'a second call inside the interval is skipped'
        Assert-Equal 4 (@(Invoke-DbQuery -Sql "SELECT ts FROM metric_history WHERE headset_id = $id AND metric = 'battery';")).Count 'so the stale sample is still there'
        Assert-True ([bool](Invoke-DbMaintenance -Force)) '-Force overrides the throttle'
        Assert-Equal 3 (@(Invoke-DbQuery -Sql "SELECT ts FROM metric_history WHERE headset_id = $id AND metric = 'battery';")).Count 'and prunes it'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

# ---------------------------------------------------------------------------
# Write path used by the monitor
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'an offline headset writes a valid row through the batch path' -Test {
    $sandbox = New-StatusSandbox -Name 'stoffline'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'

        # Every text column is NOT NULL and the two flags are CHECK (x IN (0,1)),
        # so a record from a headset that never answered - nulls and .NET bools -
        # is exactly the case that would fail if the write path bound it raw.
        $row = @{
            ID = $id; Ping = (ConvertTo-DbBool $false); ADBWifi = (ConvertTo-DbBool $false)
            Battery = '-'; Charging = '-'; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '-'; GpuTemp = '-'; SkinTemp = '-'; AdbTransport = '-'; AdbWifiMode = '-'
            BatteryControllerLeft = '-'; BatteryControllerRight = '-'
            PowerState = '-'; TimeRemainingMin = '-'
            SCRCPY = '-'; RunningApp = '-'; RunningAppIcon = ''
        }
        Invoke-DbBatch -Name 'status.upsert' -Rows @($row) | Out-Null

        $stored = @(Invoke-DbQuery -Name 'status.list')
        Assert-Equal 1 $stored.Count 'the offline headset produced a row'
        Assert-Equal 'False' ([string]$stored[0].Ping) 'a .NET false became the string False through the view'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'a failed statement does not poison the query for the whole process' -Test {
    $sandbox = New-StatusSandbox -Name 'stpoison'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'
        Set-TestStatus -HeadsetId $id -Battery '80'

        # Exactly the production failure: the monitor holds a registry snapshot,
        # a headset is removed through the web UI or the console, and the next
        # fast tick still writes a status row for the id that just went away.
        # headset_status has a foreign key to headsets(id), so SQLite rejects it.
        $bogus = 999999
        Assert-Throws -Script { Set-TestStatus -HeadsetId $bogus } -Match 'constraint' -Label 'a status row for a headset that does not exist'

        # THIS is what turned a one-tick blip into a permanent freeze. The failed
        # statement left its cached prepared command unusable, so every later call
        # returned "bad parameter or other API misuse" - for the life of the
        # process. Live status stopped updating for every headset until a restart.
        Set-TestStatus -HeadsetId $id -Battery '77'
        $row = @(Invoke-DbQuery -Name 'status.get' -Parameters @{ headset_id = $id }) | Select-Object -First 1
        Assert-NotNull $row 'the query still works after a failure'
        Assert-Equal '77' ([string]$row.Battery) 'and the write that followed the failure took effect'

        # The same must hold for the batch path, which holds one command across
        # every row and is what the monitor actually calls.
        $good = @{
            ID = $id; Ping = 1; ADBWifi = 1; Battery = '66'
            Charging = '-'; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '-'; GpuTemp = '-'; SkinTemp = '-'; AdbTransport = '-'; AdbWifiMode = '-'
            BatteryControllerLeft = '-'; BatteryControllerRight = '-'
            PowerState = '-'; TimeRemainingMin = '-'
            SCRCPY = '-'; RunningApp = '-'; RunningAppIcon = ''
        }
        $bad = $good.Clone(); $bad.ID = $bogus
        Assert-Throws -Script { Invoke-DbBatch -Name 'status.upsert' -Rows @($good, $bad) } -Match 'constraint' -Label 'a batch containing an orphan row'

        Invoke-DbBatch -Name 'status.upsert' -Rows @($good) | Out-Null
        $row = @(Invoke-DbQuery -Name 'status.get' -Parameters @{ headset_id = $id }) | Select-Object -First 1
        Add-TestEvidence ("battery after the failed batch: {0}" -f $row.Battery)
        Assert-Equal '66' ([string]$row.Battery) 'the batch path recovers too'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'the status change counter moves on every write, so caches invalidate' -Test {
    $sandbox = New-StatusSandbox -Name 'stver'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'

        Set-TestStatus -HeadsetId $id -Battery '80'
        $v1 = Get-DbTableVersion -Name 'headset_status'
        Set-TestStatus -HeadsetId $id -Battery '79'
        $v2 = Get-DbTableVersion -Name 'headset_status'
        Add-TestEvidence ("counter {0} -> {1}" -f $v1, $v2)

        # The web server keys its live-status cache on this counter instead of a
        # file mtime. If an in-place update did not bump it, every poller would
        # serve the first reading forever.
        Assert-True ($v2 -gt $v1) 'an in-place status update bumps the counter'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}

Invoke-RegressionTest -Name 'haptic accessories: replace-the-set writes, counter bump and battery history' -Test {
    $sandbox = New-StatusSandbox -Name 'accessory'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        $id = Resolve-HeadsetIdByName -Name 'A'
        Set-TestStatus -HeadsetId $id -Battery '80'
        $vest = [PSCustomObject]@{ id = 'bhaptics:AA:BB:CC:00:00:01'; brand = 'bhaptics'; type = 'vest'; name = 'Vest'; model = 'X40'; serial = ''; connected = $true; battery = 70; zones = @('vest.front', 'vest.back') }
        $gun  = [PSCustomObject]@{ id = 'protube:100000001'; brand = 'protube'; type = 'gun'; name = 'ProVolver'; model = ''; serial = ''; connected = $false; battery = $null; zones = @('gun.right') }

        $v1 = Get-DbTableVersion -Name 'headset_status'
        Set-HeadsetAccessories -HeadsetId $id -Accessories @($vest, $gun) -Source 'adb'
        $v2 = Get-DbTableVersion -Name 'headset_status'
        Add-TestEvidence ("headset_status counter {0} -> {1}" -f $v1, $v2)
        Assert-True ($v2 -gt $v1) 'an accessory write bumps the headset_status counter (no new event name)'

        $acc = Get-HeadsetAccessories -HeadsetId $id
        Assert-Equal 2 (@($acc).Count) 'both accessories are listed'
        $vestRow = @($acc | Where-Object { $_.id -eq 'bhaptics:AA:BB:CC:00:00:01' })[0]
        Assert-Equal 2 (@($vestRow.zones).Count) 'zones come back as an array'
        Assert-Equal 70 ([int]$vestRow.battery) 'battery stored'

        # History: numeric battery only. The accessory without a level has no sample.
        $n1 = [int](Invoke-DbScalar -Sql "SELECT COUNT(*) FROM accessory_history WHERE accessory_id = 'bhaptics:AA:BB:CC:00:00:01';")
        $n2 = [int](Invoke-DbScalar -Sql "SELECT COUNT(*) FROM accessory_history WHERE accessory_id = 'protube:100000001';")
        Assert-Equal 1 $n1 'the vest battery was sampled on insert'
        Assert-Equal 0 $n2 'an accessory without a battery level is not sampled'

        # Replace: the vest drops to 40, the gun leaves the set.
        $vest.battery = 40
        Set-HeadsetAccessories -HeadsetId $id -Accessories @($vest) -Source 'adb'
        $acc = Get-HeadsetAccessories -HeadsetId $id
        Assert-Equal 1 (@($acc).Count) 'the unlisted accessory was deleted'
        $last = [double](Invoke-DbScalar -Sql "SELECT value FROM accessory_history WHERE accessory_id = 'bhaptics:AA:BB:CC:00:00:01' ORDER BY ts DESC LIMIT 1;")
        Assert-Equal 40 $last 'the battery change was sampled'

        # OHB unreachable or headset offline: links go, registry and history stay.
        Set-HeadsetAccessories -HeadsetId $id -Accessories $null
        # Get-HeadsetAccessories always returns an array (unary comma, for JSON): assign it, do not wrap it in @().
        $acc = Get-HeadsetAccessories -HeadsetId $id
        Assert-True ($null -ne $acc) 'an empty set is still an array, not $null'
        Assert-Equal 0 $acc.Count 'no accessory left'
        $kept = [int](Invoke-DbScalar -Sql "SELECT COUNT(*) FROM accessory_history WHERE accessory_id = 'bhaptics:AA:BB:CC:00:00:01';")
        Assert-True ($kept -ge 1) 'the history stays after the links are removed'
        Assert-Equal 2 ((Get-AccessoryRegistry).Count) 'both devices stay in the registry'
        Assert-Equal 'Vest' (Get-HeadsetAccessoryLabel -HeadsetId $id -AccessoryId 'bhaptics:AA:BB:CC:00:00:01') 'label is the registry name'
        Assert-Equal 'protube:9' (Get-HeadsetAccessoryLabel -AccessoryId 'protube:9') 'label of an unknown device falls back to the id'
        Assert-True ($null -ne (Get-HeadsetMetricInfo -HeadsetId $id -Metric 'acc:protube:1')) 'an acc: key is a known metric'
        Assert-True ($null -eq (Get-HeadsetMetricInfo -HeadsetId $id -Metric 'acc:../x')) 'a malformed acc: key is rejected'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}
Invoke-RegressionTest -Name 'haptic accessories: device registry follows the device across headsets, friendly name rule' -Test {
    $sandbox = New-StatusSandbox -Name 'accessory_move'
    try {
        Add-Headset -IPAddress '10.0.0.1' -Name 'A' -Model 'Quest 3' -SerialNumber 'SER-A'
        Add-Headset -IPAddress '10.0.0.2' -Name 'B' -Model 'Quest 3' -SerialNumber 'SER-B'
        $idA = Resolve-HeadsetIdByName -Name 'A'
        $idB = Resolve-HeadsetIdByName -Name 'B'
        $accId = 'bhaptics:AA:BB:CC:00:00:02'
        $vest = [PSCustomObject]@{ id = $accId; brand = 'bhaptics'; type = 'vest'; name = 'TactSuit X40'; model = 'X40'; serial = ''; connected = $true; battery = 90; zones = @('vest.front') }

        # Seen on A first.
        Set-HeadsetAccessories -HeadsetId $idA -Accessories @($vest) -Source 'adb'
        $reg = Get-AccessoryRegistry -AccessoryId $accId
        Assert-Equal 'TactSuit X40' $reg.name 'a new device takes the OHB name'
        Assert-Equal $idA $reg.lastHeadsetId 'last headset is A'

        # Renamed in VRHM: kept while OHB keeps reporting the same name.
        $r = Set-AccessoryName -AccessoryId $accId -Name 'Vest 1'
        Assert-True $r.Ok 'rename accepted'
        Set-HeadsetAccessories -HeadsetId $idA -Accessories @($vest) -Source 'adb'
        $reg = Get-AccessoryRegistry -AccessoryId $accId
        Assert-Equal 'Vest 1' $reg.name 'a VRHM name stays while the OHB name is unchanged'
        Assert-Equal 'TactSuit X40' $reg.ohbName 'the OHB name is kept apart'
        Assert-True $reg.renamed 'renamed flag'
        $live = @((Get-HeadsetAccessories -HeadsetId $idA) | Where-Object { $_.id -eq $accId })[0]
        Assert-Equal 'Vest 1' $live.name 'the live list shows the friendly name'

        # Moved to B (A no longer reports it): one registry row, history continues.
        Set-HeadsetAccessories -HeadsetId $idA -Accessories $null
        $vest.battery = 85
        Set-HeadsetAccessories -HeadsetId $idB -Accessories @($vest) -Source 'companion'
        Assert-Equal 1 ((Get-AccessoryRegistry).Count) 'one registry row for the moved device'
        $reg = Get-AccessoryRegistry -AccessoryId $accId
        Assert-Equal $idB $reg.lastHeadsetId 'last headset is now B'
        Assert-Equal 'Vest 1' $reg.name 'the friendly name follows the device'
        Assert-Equal 1 (Get-HeadsetAccessories -HeadsetId $idB).Count 'B lists it'
        $hist = @(Get-AccessoryHistory -AccessoryId $accId -Since ([datetime]::UtcNow.AddHours(-1)))
        Assert-True ($hist.Count -ge 1) 'history readable by device'
        Assert-Equal 85 ([double]$hist[$hist.Count - 1].value) 'latest sample is from B'
        Assert-Equal $idB ([int]$hist[$hist.Count - 1].headset_id) 'the sample names the reporting headset'
        $viaMetric = @(Get-MetricHistory -HeadsetId $idA -Metric ('acc:' + $accId) -Hours 1)
        Assert-Equal $hist.Count $viaMetric.Count 'Get-MetricHistory reads the device history, whatever headset id is asked'

        # OHB renames the device: the new OHB name wins (last change wins).
        $vest.name = 'X40 Red'
        Set-HeadsetAccessories -HeadsetId $idB -Accessories @($vest) -Source 'companion'
        $reg = Get-AccessoryRegistry -AccessoryId $accId
        Assert-Equal 'X40 Red' $reg.name 'a new OHB name replaces the VRHM name'
        Assert-True (-not $reg.renamed) 'not renamed any more'

        # Empty name in VRHM: back to the OHB name. Bad input refused.
        [void](Set-AccessoryName -AccessoryId $accId -Name 'Temp')
        $r = Set-AccessoryName -AccessoryId $accId -Name ''
        Assert-Equal 'X40 Red' $r.Name 'empty name goes back to the OHB name'
        Assert-True (-not (Set-AccessoryName -AccessoryId 'bhaptics:00:00:00:00:00:09' -Name 'x').Ok) 'unknown device refused'
        Assert-True (-not (Set-AccessoryName -AccessoryId '../x' -Name 'x').Ok) 'malformed id refused'
        Assert-True (-not (Set-AccessoryName -AccessoryId $accId -Name ('n' * 65)).Ok) 'too long name refused'

        # An empty OHB name never erases the friendly name.
        $vest.name = ''
        Set-HeadsetAccessories -HeadsetId $idB -Accessories @($vest) -Source 'companion'
        Assert-Equal 'X40 Red' (Get-AccessoryRegistry -AccessoryId $accId).name 'empty OHB name ignored'

        # Headset B removed: the device and its history survive, last headset unknown.
        Invoke-DbNonQuery -Sql "DELETE FROM headsets WHERE id = $idB;" | Out-Null
        $reg = Get-AccessoryRegistry -AccessoryId $accId
        Assert-True ($null -ne $reg) 'the device survives the headset removal'
        Assert-Equal 0 $reg.lastHeadsetId 'last headset cleared'
        $kept = [int](Invoke-DbScalar -Sql "SELECT COUNT(*) FROM accessory_history WHERE accessory_id = '$accId';")
        Assert-True ($kept -ge 1) 'the history survives the headset removal'

        # Retention prune shares the metric window.
        Invoke-DbNonQuery -Sql "UPDATE accessory_history SET ts = '2000-01-01T00:00:00Z';" | Out-Null
        [void](Invoke-DbMaintenance -Force)
        Assert-Equal 0 ([int](Invoke-DbScalar -Sql "SELECT COUNT(*) FROM accessory_history;")) 'old samples pruned by Invoke-DbMaintenance'
    } finally {
        Remove-TempDatabaseRoot -Sandbox $sandbox | Out-Null
    }
}
