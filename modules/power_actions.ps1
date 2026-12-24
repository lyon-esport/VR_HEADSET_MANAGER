# VR Headset Manager - power orders for the whole site: headsets, kiosk screens, the app and
# the host PC. Backend of POST /api/power (routes_system.ps1), of POST /api/shutdown-all
# (routes_headsets.ps1) and of the console Power screen (X on the main screen,
# Show-SubMenu-Power in console_manager.ps1). The app and host steps are NOT run here: the
# web server hands them to the console process (Send-AppCommandToMain), the console runs
# Invoke-HostShutdown / Invoke-AppShutdown itself.
# Functions only; auto-loaded by the module glob.

function ConvertTo-PowerOrder {
    <#
    .SYNOPSIS
    Validates a power order (the parsed JSON body of POST /api/power) without touching anything.
    .DESCRIPTION
    Input fields: action ('restart' | 'shutdown', required), headsets ('all' or a list of headset
    names - space or underscore form - or IDs), kiosks ('all' or a list of kiosk IDs), app (bool),
    host (bool, implies app), confirm (must be 'YES' when host is true), dryRun (bool).
    Returns @{ Ok; Error; Action; Headsets; Kiosks; App; Host; DryRun } where Headsets / Kiosks
    are 'all', or an array (empty = none). Pure: no registry read, no I/O.
    .EXAMPLE
    $o = ConvertTo-PowerOrder -Body ('{"action":"restart","headsets":"all"}' | ConvertFrom-Json)
    #>
    param($Body)
    $fail = { param($e) return @{ Ok = $false; Error = $e } }
    if ($null -eq $Body -or $Body -isnot [System.Management.Automation.PSCustomObject]) { return (& $fail 'a JSON object is required') }
    $names = @($Body.PSObject.Properties.Name)

    $action = ([string]$Body.action).Trim().ToLowerInvariant()
    if ($action -notin @('restart', 'shutdown')) { return (& $fail "action must be 'restart' or 'shutdown'") }

    $lists = @{}
    foreach ($kind in @('headsets', 'kiosks')) {
        $value = $null
        if ($names -contains $kind) { $value = $Body.$kind }
        if ($null -eq $value) { $lists[$kind] = @(); continue }
        if ($value -is [string]) {
            if ($value.Trim().ToLowerInvariant() -eq 'all') { $lists[$kind] = 'all'; continue }
            if ($value.Trim() -eq '') { $lists[$kind] = @(); continue }
            $value = @($value)
        }
        $items = @()
        foreach ($v in @($value)) {
            $t = ([string]$v).Trim()
            if ($kind -eq 'kiosks') {
                $n = 0
                if (-not [int]::TryParse($t, [ref]$n) -or $n -le 0) { return (& $fail "kiosks: '$t' is not a kiosk ID") }
                $items += $n
            } else {
                if ($t -notmatch '^[\w\- ]{1,64}$') { return (& $fail "headsets: '$t' is not a headset name or ID") }
                $items += $t
            }
        }
        if ($items.Count -gt 256) { return (& $fail "$kind`: too many entries") }
        $lists[$kind] = @($items | Select-Object -Unique)
    }

    $host_ = ($names -contains 'host') -and [bool]$Body.host
    $app   = $host_ -or (($names -contains 'app') -and [bool]$Body.app)
    if ($host_ -and ([string]$Body.confirm) -cne 'YES') { return (& $fail "host: send confirm 'YES' to restart or shut down the host PC") }
    $none = { param($l) ($l -isnot [string]) -and @($l).Count -eq 0 }
    if ((& $none $lists['headsets']) -and (& $none $lists['kiosks']) -and -not $app) {
        return (& $fail 'nothing to do: give headsets, kiosks, app or host')
    }
    return @{
        Ok = $true; Error = ''; Action = $action
        Headsets = $lists['headsets']; Kiosks = $lists['kiosks']
        App = $app; Host = $host_
        DryRun = ($names -contains 'dryRun') -and [bool]$Body.dryRun
    }
}

function Get-PowerTargetList {
    <#
    .SYNOPSIS
    Resolves the headsets and kiosk screens a power order applies to, from the registries.
    .DESCRIPTION
    -Headsets / -Kiosks: 'all', or a list (headset name in space or underscore form, or ID; kiosk
    ID). An empty list selects none. No kiosk is known while the feature is off. Returns @{ Headsets = @(rows); Kiosks = @(rows);
    UnknownHeadsets = @(); UnknownKiosks = @() }.
    .EXAMPLE
    $t = Get-PowerTargetList -Headsets 'all' -Kiosks @(1, 3)
    #>
    param($Headsets = @(), $Kiosks = @())
    $out = @{ Headsets = @(); Kiosks = @(); UnknownHeadsets = @(); UnknownKiosks = @() }

    $wantAllH = ($Headsets -is [string]) -and $Headsets -eq 'all'
    if ($wantAllH -or @($Headsets).Count -gt 0) {
        $rows = @(Get-KnownHeadsets)
        if ($wantAllH) { $out.Headsets = $rows }
        else {
            foreach ($h in @($Headsets)) {
                $key = ([string]$h).Trim()
                $row = $rows | Where-Object { ($_.Name -replace ' ', '_') -eq ($key -replace ' ', '_') } | Select-Object -First 1
                if (-not $row) { $row = $rows | Where-Object { [string]$_.ID -eq $key } | Select-Object -First 1 }
                if ($row) { if (@($out.Headsets | Where-Object { $_.ID -eq $row.ID }).Count -eq 0) { $out.Headsets += $row } }
                else { $out.UnknownHeadsets += $key }
            }
        }
    }

    $wantAllK = ($Kiosks -is [string]) -and $Kiosks -eq 'all'
    if ($wantAllK -or @($Kiosks).Count -gt 0) {
        $rows = @(if (Test-FeatureEnabled -Name kiosks) { Get-KnownKiosks })
        if ($wantAllK) { $out.Kiosks = $rows }
        else {
            foreach ($k in @($Kiosks)) {
                $row = $rows | Where-Object { [int]$_.ID -eq [int]$k } | Select-Object -First 1
                if ($row) { if (@($out.Kiosks | Where-Object { [int]$_.ID -eq [int]$row.ID }).Count -eq 0) { $out.Kiosks += $row } }
                else { $out.UnknownKiosks += [int]$k }
            }
        }
    }
    return $out
}

function Invoke-SitePowerAction {
    <#
    .SYNOPSIS
    Restarts or shuts down a set of headsets and kiosk screens, all at the same time.
    .DESCRIPTION
    Headsets: one bounded adb process each (Invoke-HeadsetShutdownBatch). Kiosks:
    Invoke-KioskPowerAction (agent queue, else the CDP sentinel page). With -WaitKiosks, waits
    up to 15 s for each agent to collect its order - use it when the app or the host goes down
    right after. The app / host steps are the caller's. Returns @{ Headsets = @(@{name; id; ok;
    error}); Kiosks = @([ordered]@{id; name; ok; method; delivered; error}) }.
    .EXAMPLE
    $r = Invoke-SitePowerAction -Action restart -Headsets (Get-KnownHeadsets) -Kiosks (Get-KnownKiosks)
    #>
    param(
        [Parameter(Mandatory = $true)][ValidateSet('restart', 'shutdown')][string]$Action,
        [AllowEmptyCollection()][object[]]$Headsets = @(),
        [AllowEmptyCollection()][object[]]$Kiosks = @(),
        [switch]$WaitKiosks,
        [string]$adb = $global:adbPath,
        [int]$AdbPort = 0,
        [string]$Source = 'power'
    )
    $deviceAction = if ($Action -eq 'restart') { 'reboot' } else { 'shutdown' }
    $result = @{ Headsets = @(); Kiosks = @() }

    $hs = @($Headsets | Where-Object { $_ })
    if ($hs.Count -gt 0) {
        foreach ($r in @(Invoke-HeadsetShutdownBatch -Headsets $hs -adb $adb -AdbPort $AdbPort -TimeoutSec 8 -Action $deviceAction)) {
            $result.Headsets += @{ name = ($r.Name -replace ' ', '_'); id = $r.ID; ok = [bool]$r.Ok; error = [string]$r.Error }
        }
    }

    $ks = @($Kiosks | Where-Object { $_ })
    if ($ks.Count -gt 0) {
        $agentNonces = @()
        foreach ($k in $ks) {
            $pr = Invoke-KioskPowerAction -IPAddress $k.IPAddress -Port ([int]$k.Port) -Action $deviceAction
            $lvl = if ($pr.Success) { 'SUCCESS' } else { 'ERROR' }
            Write-KioskLog "$Source id=$($k.ID) name=$($k.Name) ip=$($k.IPAddress) action=$deviceAction result=$(if ($pr.Success) { 'success' } else { 'failed' }) method=$($pr.Method) nonce=$($pr.Nonce) error=$($pr.Error)" -Level $lvl
            if ($pr.Success -and $pr.Method -eq 'agent' -and $pr.Nonce) { $agentNonces += [int64]$pr.Nonce }
            $result.Kiosks += [ordered]@{
                id = [int]$k.ID; name = [string]$k.Name; ok = [bool]$pr.Success; method = [string]$pr.Method
                delivered = ($pr.Success -and $pr.Method -ne 'agent'); error = $pr.Error; nonce = $pr.Nonce
            }
        }
        # The app or host goes down right after: give each agent the time to collect its
        # command first (it reports every few seconds).
        if ($WaitKiosks -and $agentNonces.Count -gt 0) {
            [void](Wait-KioskCommandsDelivered -Nonces $agentNonces -TimeoutSec 15)
            foreach ($kr in $result.Kiosks) {
                if ($kr.ok -and $kr.method -eq 'agent' -and $kr.nonce) {
                    $left = 1
                    try { $left = [int](Invoke-DbScalar -Name 'kiosk_commands.pending_count' -Parameters @{ nonce = [int64]$kr.nonce }) } catch {}
                    $kr.delivered = ($left -eq 0)
                }
            }
        }
        foreach ($kr in $result.Kiosks) { $kr.Remove('nonce') }
        Write-Log ("{0}: {1}/{2} kiosk computer(s) ordered to {3}." -f $Source, @($result.Kiosks | Where-Object { $_.ok }).Count, $result.Kiosks.Count, $deviceAction) -Level INFO
    }
    return $result
}
