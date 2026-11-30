#################
# MANAGE KNOWN KIOSK SCREENS
#
# Backed by the `kiosks` table (was data\known_kiosks.csv). Every function
# keeps the signature, the return shape and the side effects it had as CSV
# code, so the console and the web routes did not have to change.
#
# ONE DELIBERATE BEHAVIOUR CHANGE: ids are PERMANENT now. Save-Kiosks used to
# resequence them 1..N on every write, using `Sort-Object ID` on values that
# Import-Csv had made strings - so with ten or more kiosks a save reordered
# the rows (1, 10, 11, 2, ...) and silently changed what every id meant. The
# web UI uses the id as its handle throughout (kiosk_screens.html reads `ID`
# 46 times), so an id that moves is a bug waiting to happen. Display order now
# lives in the `sort_order` column instead.
#################


# Retrieve every kiosk screen, in display order.
# Returns PSCustomObject rows with the legacy column names - ID, Name,
# IPAddress, Port, PushedURL, LastPushedAt - all as strings, exactly as
# Import-Csv used to hand them back.
# Example usage:
# $kiosks = Get-KnownKiosks
function Get-KnownKiosks {
    param (
        # Accepted and ignored: kept so existing callers keep compiling. The
        # CSV path is no longer the source of truth.
        [string]$knownKiosksFilePath = $global:knownKiosksFilePath
    )

    try {
        return @(Invoke-DbQuery -Name 'kiosks.list')
    }
    catch {
        Write-Log "Get-KnownKiosks: failed to read the kiosk list - $($_.Exception.Message)" -Level "ERROR"
        return @()
    }
} # OK


# Add-Kiosk -IPAddress "192.168.1.230"
function Add-Kiosk {
    param (
        # Advisory only: the duplicate check queries the table. Defaults to an
        # empty array so a caller that omits it does not pay for a wasted read.
        [array]$kiosks = @(),
        [Parameter(Mandatory = $true)][string]$IPAddress,
        [string]$Name = "",
        [int]$Port = 9222
    )

    # Check if a kiosk with the same IP does not already exist. Asked of the
    # table rather than the caller's snapshot, which may be stale - the web
    # server and the console both add kiosks, and an agent heartbeat can add
    # one at any moment.
    if ([int](Invoke-DbScalar -Name 'kiosks.exists_ip' -Parameters @{ ip_address = $IPAddress }) -gt 0) {
        Write-Log "Add-Kiosk: a kiosk with IP $IPAddress already exists." -Level "WARNING"
        return
    }

    # Default Name to the IP address when not provided (deliberate product decision)
    if ([string]::IsNullOrWhiteSpace($Name)) {
        $Name = $IPAddress
    }

    Write-Log "Add-Kiosk: adding kiosk '$Name' ($IPAddress)." -Level "INFO"

    try {
        Invoke-DbTransaction -Script {
            # max + 1, never a row count: ids are permanent, so a count would
            # collide with an existing row as soon as anything is deleted.
            $newId = [int](Invoke-DbScalar -Name 'kiosks.next_id')
            Invoke-DbNonQuery -Name 'kiosks.upsert' -Parameters @{
                id             = $newId
                name           = $Name
                ip_address     = $IPAddress
                port           = $Port
                pushed_url     = ''
                last_pushed_at = ''
                sort_order     = $newId
            } | Out-Null
        } | Out-Null
    } catch {
        Write-Log "Add-Kiosk: failed to add '$Name' ($IPAddress) - $($_.Exception.Message)" -Level "ERROR"
    }
} # OK


# Update-KioskField -ID 1 -Field "Name" -NewValue "Lobby screen"
#
# The field name reaches here straight from the request body of
# /api/kiosks/update, so it is resolved through a fixed map to a named query.
# It is never interpolated into SQL.
function Update-KioskField {
    param (
        [array]$kiosks = @(),  # advisory only, kept for the existing call signature
        [int]$ID,
        [string]$Field,
        [string]$NewValue
    )

    $setters = @{
        'Name'         = 'kiosks.set_name'
        'IPAddress'    = 'kiosks.set_ip'
        'Port'         = 'kiosks.set_port'
        'PushedURL'    = 'kiosks.set_pushed_url'
        'LastPushedAt' = 'kiosks.set_last_pushed_at'
    }

    if (-not $setters.ContainsKey($Field)) {
        Write-Log "Update-KioskField: field '$Field' does not exist on kiosk objects." -Level "ERROR"
        return
    }

    # Unlike the CSV version, a rejected update writes NOTHING. That code
    # called Save-Kiosks unconditionally, so a bogus id still rewrote the whole
    # file and resequenced every id.
    $affected = 0
    try {
        $affected = [int](Invoke-DbNonQuery -Name $setters[$Field] -Parameters @{ id = $ID; value = $NewValue })
    } catch {
        Write-Log "Update-KioskField: failed to update '$Field' for kiosk ID $ID - $($_.Exception.Message)" -Level "ERROR"
        return
    }

    if ($affected -lt 1) {
        Write-Log "Update-KioskField: kiosk ID $ID not found." -Level "ERROR"
        return
    }
    Write-Log "Update-KioskField: field '$Field' updated for kiosk ID $ID to '$NewValue'." -Level "INFO"
} # OK


# Remove-Kiosk -ID 1
function Remove-Kiosk {
    param (
        [array]$kiosks = @(),  # advisory only, kept for the existing call signature
        [int]$ID
    )

    $kioskToRemove = @(Invoke-DbQuery -Name 'kiosks.get_by_id' -Parameters @{ id = $ID }) | Select-Object -First 1
    if (-not $kioskToRemove) {
        Write-Log "Remove-Kiosk: kiosk ID $ID not found." -Level "ERROR"
        return
    }

    # The machine id is read BEFORE the delete: the denylist below needs it.
    $machineId = ''
    try {
        $full = @(Invoke-DbQuery -Name 'kiosks.get_by_ip' -Parameters @{ ip_address = [string]$kioskToRemove.IPAddress }) | Select-Object -First 1
        if ($full) { $machineId = [string]$full.MachineId }
    } catch { }

    try {
        Invoke-DbNonQuery -Name 'kiosks.delete' -Parameters @{ id = $ID } | Out-Null
    } catch {
        Write-Log "Remove-Kiosk: failed to remove kiosk ID $ID - $($_.Exception.Message)" -Level "ERROR"
        return
    }
    Write-Log "Remove-Kiosk: removed kiosk ID $ID ($($kioskToRemove.Name))." -Level "INFO"

    # If this kiosk has ever sent an advanced-agent report, denylist its IP AND
    # its machine id so a still-running agent does not silently re-add it on its
    # next heartbeat, even from another address after a DHCP change
    # (see Register-KioskFromAgentReport / Add-KioskAutoAddIgnore in kiosk_functions.ps1).
    # Kiosks that were only ever added manually have no agent history and need no entry.
    if ((Get-Command Get-KioskAgentInfo -ErrorAction SilentlyContinue) -and (Get-Command Add-KioskAutoAddIgnore -ErrorAction SilentlyContinue)) {
        $agent = Get-KioskAgentInfo -IPAddress $kioskToRemove.IPAddress
        if ($agent -or $machineId) {
            if (-not $machineId -and $agent -and $agent.MachineId) { $machineId = [string]$agent.MachineId }
            Add-KioskAutoAddIgnore -IPAddress $kioskToRemove.IPAddress -MachineId $machineId
        }
    }
} # OK


# Test-KioskMachineIdUsable -MachineId '4C4C4544-0042-...'   -> $true
function Test-KioskMachineIdUsable {
    <#
    .SYNOPSIS
    $true when a machine id reported by a kiosk agent can identify ONE PC. Refuses
    empty or too short values and the SMBIOS UUIDs that cheap boards and some VMs
    share (all zeros, all F, the 03000200-0400-0500-0006-000700080009 placeholder);
    a kiosk with such an id keeps the IP-only behaviour. Pure, never throws.
    .EXAMPLE
    Test-KioskMachineIdUsable -MachineId 'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF'   # $false
    #>
    param([string]$MachineId)

    if ([string]::IsNullOrWhiteSpace($MachineId)) { return $false }
    $id = $MachineId.Trim()
    if ($id.Length -lt 6) { return $false }
    $hex = ($id -replace '[^0-9A-Fa-f]', '')
    if ($hex.Length -ge 16 -and $hex -match '^(0+|[Ff]+)$') { return $false }
    if ($id -ieq '03000200-0400-0500-0006-000700080009') { return $false }
    return $true
}


# $script memo of recent moves per machine id, to detect two live PCs sharing one
# id (cloned disk image): their reports would move the row back and forth.
$script:KioskIdentityMoves  = @{}
$script:KioskIdentityFrozen = @{}

function Write-KioskIdentityLog {
    # Internal: Write-Log plus the kiosk log when kiosk_functions.ps1 is loaded.
    param([string]$Message, [string]$Level = 'INFO')
    Write-Log $Message -Level $Level
    if (Get-Command Write-KioskLog -ErrorAction SilentlyContinue) {
        try { Write-KioskLog $Message -Level $Level } catch { }
    }
}


# Set-KioskIdentity -MachineId '4C4C4544-...' -IPAddress '192.168.1.7' -Hostname 'VRHM-KIOSK-01' -AllowAdd
function Set-KioskIdentity {
    <#
    .SYNOPSIS
    THE writer that keeps one kiosk row per PC (ADR-0048). Called with the machine
    id an agent reported and the address its report came from:
      - the row of that machine id at another address is MOVED there (a squatting
        row with no machine id is merged into it, one with another machine id is
        released to a 127.0.0.N placeholder); a moved row forgets its pushed URL,
        its old agent report, and its pending commands follow it;
      - no row with that id but a row at the address with no machine id: adopted;
      - nothing: added (only with -AllowAdd and when not denylisted).
    One transaction. A machine id that moves 3 times in 2 minutes is frozen for
    10 minutes (two live PCs share it) and the caller falls back to IP behaviour.
    Returns @{Ok;Action;ID;Released;Removed;Error}; Action = added | moved | merged
    | adopted | unchanged | skipped | ignored | conflict. Never throws.
    .EXAMPLE
    Set-KioskIdentity -MachineId '4C4C4544-0042-3510-8051-B4C04F4B3633' -IPAddress '192.168.1.7' -AllowAdd
    #>
    param(
        [string]$MachineId,
        [Parameter(Mandatory)][string]$IPAddress,
        [string]$Hostname,
        [int]$Port = 9222,
        [switch]$AllowAdd
    )

    $result = @{ Ok = $false; Action = 'skipped'; ID = 0; Released = @(); Removed = @(); Error = '' }
    if (-not (Test-KioskMachineIdUsable -MachineId $MachineId)) { return $result }
    $mid = $MachineId.Trim()
    $now = Get-Date

    if ($script:KioskIdentityFrozen.ContainsKey($mid) -and $script:KioskIdentityFrozen[$mid] -gt $now) {
        $result.Action = 'conflict'
        return $result
    }

    try {
        Invoke-DbTransaction -Script {
            $own  = @(Invoke-DbQuery -Name 'kiosks.get_by_machine_id' -Parameters @{ machine_id = $mid }) | Select-Object -First 1
            $atIp = @(Invoke-DbQuery -Name 'kiosks.get_by_ip'         -Parameters @{ ip_address = $IPAddress }) | Select-Object -First 1

            if ($own) {
                $result.ID = [int]$own.ID
                if ([string]$own.IPAddress -eq $IPAddress) { $result.Action = 'unchanged'; return }

                # Flapping guard: count the moves of this id in the last 2 minutes.
                $recent = @(@($script:KioskIdentityMoves[$mid]) | Where-Object { $_ -and ($now - $_).TotalSeconds -lt 120 })
                if ($recent.Count -ge 3) {
                    $script:KioskIdentityFrozen[$mid] = $now.AddMinutes(10)
                    $result.Action = 'conflict'
                    Write-KioskIdentityLog ("Set-KioskIdentity: machine id $mid reports from both $($own.IPAddress) and $IPAddress - two PCs share it (cloned image?). Kiosk rows are no longer moved for this id for 10 minutes.") 'WARNING'
                    return
                }

                if ($atIp -and [string]$atIp.ID -ne [string]$own.ID) {
                    if ([string]::IsNullOrEmpty([string]$atIp.MachineId)) {
                        Invoke-DbNonQuery -Name 'kiosks.delete' -Parameters @{ id = [int]$atIp.ID } | Out-Null
                        $result.Removed += @{ ID = [int]$atIp.ID; Name = [string]$atIp.Name; IPAddress = $IPAddress }
                        Write-KioskIdentityLog ("Set-KioskIdentity: kiosk '$($atIp.Name)' (id $($atIp.ID), $IPAddress) merged into '$($own.Name)' (id $($own.ID)): same PC.") 'INFO'
                    } else {
                        $placeholder = Get-NextUnknownIp -Rows @(Get-KnownKiosks)
                        Invoke-DbNonQuery -Name 'kiosks.set_ip'       -Parameters @{ id = [int]$atIp.ID; value = $placeholder } | Out-Null
                        Invoke-DbNonQuery -Name 'kiosks.clear_pushed' -Parameters @{ id = [int]$atIp.ID } | Out-Null
                        $result.Released += @{ ID = [int]$atIp.ID; Name = [string]$atIp.Name; OldIP = $IPAddress; NewIP = $placeholder }
                        Write-KioskIdentityLog ("Set-KioskIdentity: kiosk '$($atIp.Name)' (id $($atIp.ID)) released $IPAddress (now $placeholder): another PC took that address.") 'INFO'
                    }
                }

                $oldIp = [string]$own.IPAddress
                Invoke-DbNonQuery -Name 'kiosks.set_ip'          -Parameters @{ id = [int]$own.ID; value = $IPAddress } | Out-Null
                Invoke-DbNonQuery -Name 'kiosks.clear_pushed'    -Parameters @{ id = [int]$own.ID } | Out-Null
                Invoke-DbNonQuery -Name 'agent.delete'           -Parameters @{ ip_address = $oldIp } | Out-Null
                Invoke-DbNonQuery -Name 'kiosk_commands.set_ip'  -Parameters @{ old_ip = $oldIp; new_ip = $IPAddress } | Out-Null
                $script:KioskIdentityMoves[$mid] = @($recent + $now)
                $result.Action = if ($result.Removed.Count -gt 0) { 'merged' } else { 'moved' }
                Write-KioskIdentityLog ("Set-KioskIdentity: kiosk '$($own.Name)' (id $($own.ID)) moved $oldIp -> $IPAddress (machine id $mid).") 'SUCCESS'
                return
            }

            if ($atIp -and [string]::IsNullOrEmpty([string]$atIp.MachineId)) {
                Invoke-DbNonQuery -Name 'kiosks.set_machine_id' -Parameters @{ id = [int]$atIp.ID; value = $mid } | Out-Null
                $result.ID     = [int]$atIp.ID
                $result.Action = 'adopted'
                Write-KioskIdentityLog ("Set-KioskIdentity: kiosk '$($atIp.Name)' ($IPAddress) identified by machine id $mid.") 'INFO'
                return
            }

            if (-not $AllowAdd) { return }
            if (Get-Command Test-KioskAutoAddIgnored -ErrorAction SilentlyContinue) {
                if (Test-KioskAutoAddIgnored -IPAddress $IPAddress -MachineId $mid) { $result.Action = 'ignored'; return }
            }

            if ($atIp) {
                # Another PC's row holds this address: that PC moved away and will
                # be found again by its own machine id.
                $placeholder = Get-NextUnknownIp -Rows @(Get-KnownKiosks)
                Invoke-DbNonQuery -Name 'kiosks.set_ip'       -Parameters @{ id = [int]$atIp.ID; value = $placeholder } | Out-Null
                Invoke-DbNonQuery -Name 'kiosks.clear_pushed' -Parameters @{ id = [int]$atIp.ID } | Out-Null
                $result.Released += @{ ID = [int]$atIp.ID; Name = [string]$atIp.Name; OldIP = $IPAddress; NewIP = $placeholder }
                Write-KioskIdentityLog ("Set-KioskIdentity: kiosk '$($atIp.Name)' (id $($atIp.ID)) released $IPAddress (now $placeholder): another PC took that address.") 'INFO'
            }

            $name = if ($Hostname) { $Hostname } else { $IPAddress }
            Add-Kiosk -IPAddress $IPAddress -Name $name -Port $Port
            $added = @(Invoke-DbQuery -Name 'kiosks.get_by_ip' -Parameters @{ ip_address = $IPAddress }) | Select-Object -First 1
            if (-not $added) { throw "the kiosk row was not created" }
            Invoke-DbNonQuery -Name 'kiosks.set_machine_id' -Parameters @{ id = [int]$added.ID; value = $mid } | Out-Null
            $result.ID     = [int]$added.ID
            $result.Action = 'added'
            Write-KioskIdentityLog ("Set-KioskIdentity: auto-added kiosk '$name' ($IPAddress, machine id $mid) from its first agent report.") 'SUCCESS'
        } | Out-Null
        $result.Ok = ($result.Action -ne 'conflict')
    } catch {
        $result.Ok     = $false
        $result.Action = 'skipped'
        $result.Error  = $_.Exception.Message
        Write-Log "Set-KioskIdentity: failed for $IPAddress ($mid) - $($_.Exception.Message)" -Level WARNING
    }
    return $result
}


# Persist a kiosk list in the given array order. The array order IS the display
# order, so it is written to sort_order; rows absent from the array are removed,
# which reproduces the old rewrite-the-whole-CSV semantics.
#
# Ids are NOT reassigned. See the note at the top of this file.
function Save-Kiosks {
    param (
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][array]$kiosks,
        # Accepted and ignored: kept so existing callers keep compiling.
        [string]$FilePath = $global:knownKiosksFilePath
    )

    try {
        $rows = @($kiosks)
        Invoke-DbTransaction -Script {
            $keptIds = @{}
            $order   = 0
            foreach ($k in $rows) {
                $id = 0
                if (-not [int]::TryParse([string]$k.ID, [ref]$id) -or $id -le 0) {
                    # A row with no usable id gets the next free one, mirroring
                    # how Save-Headsets treats an id-less row.
                    $id = [int](Invoke-DbScalar -Name 'kiosks.next_id')
                }
                $port = 9222
                [void][int]::TryParse([string]$k.Port, [ref]$port)

                Invoke-DbNonQuery -Name 'kiosks.upsert' -Parameters @{
                    id             = $id
                    name           = [string]$k.Name
                    ip_address     = [string]$k.IPAddress
                    port           = $port
                    pushed_url     = [string]$k.PushedURL
                    last_pushed_at = [string]$k.LastPushedAt
                    sort_order     = $order
                } | Out-Null
                $keptIds[[string]$id] = $true
                $order++
            }

            # Anything the caller left out is deleted. Computed here rather than
            # in SQL so no id list has to be interpolated into a statement.
            foreach ($existing in @(Invoke-DbQuery -Name 'kiosks.list')) {
                if (-not $keptIds.ContainsKey([string]$existing.ID)) {
                    Invoke-DbNonQuery -Name 'kiosks.delete' -Parameters @{ id = [int]$existing.ID } | Out-Null
                }
            }
        } | Out-Null
        Write-Log "Save-Kiosks: kiosk list saved ($($rows.Count) row(s))." -Level "INFO"
    } catch {
        Write-Log "Save-Kiosks: failed to save the kiosk list - $($_.Exception.Message)" -Level "ERROR"
    }
} #OK
