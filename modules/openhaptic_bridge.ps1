###############################################################
# openhaptic_bridge.ps1
# Haptic accessories (bHaptics vest and sleeves, ProTube ProVolver...) paired to a
# headset, read from the OpenHaptic Bridge (OHB) app running on it: normalisation,
# ADB-forwarded read (fallback when the companion push does not carry them),
# storage in headset_accessory (migration 012) and the web-facing lists.
# OHB listens on 127.0.0.1:47812 of the headset; GET /v1/devices needs no token.
# Semantics per headset: $null = OHB unreachable (not installed / not running),
# @() = OHB running with nothing paired, list = one entry per accessory.
# Auto-loaded by scripts_init.ps1; also loaded by the poll runspace.
# ASCII only (no em dashes, no curly quotes, no accents).
###############################################################

$script:OhbPort = 47812
# DeviceId -> local TCP port of the adb forward this process created for it.
$script:OhbForwards = @{}

# The accessory id shape accepted everywhere (DB key, metric key 'acc:<id>', URLs).
$script:OhbIdPattern = '^[a-z]+:[A-Za-z0-9:._-]{1,64}$'

# Memo of Get-HeadsetAccessoryMap (declared here so a StrictMode caller can read it before the first fill).
$script:HeadsetAccessoryCache        = $null
$script:HeadsetAccessoryCacheVersion = $null

# The accessory id of a metric key 'acc:<id>', or $null when the key is not one.
# Example: Test-AccessoryMetricKey -Metric 'acc:protube:557300238' -> 'protube:557300238'
function Test-AccessoryMetricKey {
    param([string]$Metric)
    if ($Metric -and $Metric -match '^acc:([a-z]+:[A-Za-z0-9:._-]{1,64})$') { return $Matches[1] }
    return $null
}

# One OHB / companion device object to the VRHM accessory object, or $null when it has no usable id.
# Returns [PSCustomObject]@{ id; brand; type; name; model; serial; connected; battery; zones }.
# type is never empty ('unknown'), serial is '' when absent, battery is $null or 0-100, zones an array.
# Example: ConvertTo-HeadsetAccessory -Raw ($json.devices[0])
function ConvertTo-HeadsetAccessory {
    param($Raw)
    if ($null -eq $Raw) { return $null }
    $get = {
        param($n)
        if ($Raw -is [System.Collections.IDictionary]) { if ($Raw.Contains($n)) { return $Raw[$n] }; return $null }
        $p = $Raw.PSObject.Properties[$n]
        if ($p) { return $p.Value }
        return $null
    }
    $text = { param($n, $max) $v = (& $get $n); if ($null -eq $v) { return '' }; $s = ([string]$v).Trim(); if ($s.Length -gt $max) { $s = $s.Substring(0, $max) }; return $s }
    $brand = (& $text 'brand' 32).ToLowerInvariant()
    $id = ([string](& $get 'id')).Trim()
    # OHB ids bHaptics devices by body position ('bhaptics:vest'), so two vests share one id. The
    # Bluetooth address is the hardware identity: it keys the row and the history when OHB gives it.
    $addr = (& $text 'address' 32).ToUpperInvariant()
    if ($brand -match '^[a-z]+$' -and $addr -match '^([0-9A-F]{2}:){5}[0-9A-F]{2}$') { $id = '{0}:{1}' -f $brand, $addr }
    if ($id -notmatch $script:OhbIdPattern) { return $null }
    $type = (([string](& $get 'type')).Trim()).ToLowerInvariant()
    if ($type -notmatch '^[a-z]{1,16}$') { $type = 'unknown' }
    # Aliases onto the icon set: Tactal / TactVisor report 'face', OWO and others may say 'jacket', gloves 'glove'.
    $typeAlias = @{ face = 'head'; jacket = 'vest'; glove = 'hand'; forearm = 'arm' }
    if ($typeAlias.ContainsKey($type)) { $type = $typeAlias[$type] }
    $cv = & $get 'connected'
    $connected = (($cv -is [bool]) -and $cv) -or (($cv -is [string]) -and $cv -eq 'true')
    $battery = $null
    $bv = & $get 'battery'
    if ($null -ne $bv) {
        $bn = 0
        if ([int]::TryParse(([string]$bv), [ref]$bn)) { $battery = [Math]::Max(0, [Math]::Min(100, $bn)) }
    }
    $zv = & $get 'zones'
    $zones = @()
    if ($null -ne $zv) {
        $zones = @(@($zv) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -and $_ -notmatch ',' } | Select-Object -First 16)
    }
    return [PSCustomObject]@{
        id        = $id
        brand     = $brand
        type      = $type
        name      = (& $text 'name' 64)
        model     = (& $text 'model' 64)
        serial    = (& $text 'serial' 64)
        connected = [bool]$connected
        battery   = $battery
        zones     = $zones
    }
}

# A raw device list (OHB `devices`, companion `accessories`) to a sorted, de-duplicated array of accessory
# objects. Always an array (the unary comma keeps an empty one from turning into $null at the caller).
# Example: $list = ConvertTo-HeadsetAccessoryList -Raw $json.devices
function ConvertTo-HeadsetAccessoryList {
    param($Raw)
    $seen = @{}
    $out = New-Object System.Collections.ArrayList
    foreach ($r in @($Raw)) {
        $a = ConvertTo-HeadsetAccessory -Raw $r
        if (-not $a -or $seen.ContainsKey($a.id)) { continue }
        $seen[$a.id] = $true
        [void]$out.Add($a)
    }
    return ,@($out | Sort-Object id)
}

# One-line signature of an accessory list: changes when anything shown or stored changes ('' for $null / empty).
# Example: Get-HeadsetAccessorySignature -Accessories $info.Accessories
function Get-HeadsetAccessorySignature {
    param($Accessories, [string]$Source = '')
    if ($null -eq $Accessories) { return '' }
    $parts = @(@($Accessories) | ForEach-Object { '{0}:{1}:{2}:{3}:{4}:{5}:{6}:{7}:{8}' -f $_.id, $_.brand, $_.type, $_.name, $_.model, $_.serial, $_.connected, $_.battery, ($_.zones -join ',') })
    if ($parts.Count -eq 0) { return '' }
    return ($parts -join ';') + '@' + $Source
}

# Creates an adb forward of the headset's OHB port on a free local port; returns the port, 0 on failure.
function New-OpenHapticForward {
    param([Parameter(Mandatory = $true)][string]$DeviceId, [string]$Adb = $global:adbPath)
    $r = Invoke-Adb -Arguments @('-s', $DeviceId, 'forward', 'tcp:0', ('tcp:{0}' -f $script:OhbPort)) -Adb $Adb -TimeoutSeconds 2
    if (-not $r.Ok) { return 0 }
    $port = 0
    foreach ($line in @($r.StdOut)) {
        if (([string]$line).Trim() -match '^\d+$') { $port = [int]([string]$line).Trim(); break }
    }
    if ($port -gt 0) { $script:OhbForwards[$DeviceId] = $port }
    return $port
}

# Removes the adb forward this process created for a device (no-op when none).
function Remove-OpenHapticForward {
    param([Parameter(Mandatory = $true)][string]$DeviceId, [string]$Adb = $global:adbPath)
    if (-not $script:OhbForwards.ContainsKey($DeviceId)) { return }
    $port = [int]$script:OhbForwards[$DeviceId]
    $script:OhbForwards.Remove($DeviceId)
    try { [void](Invoke-Adb -Arguments @('-s', $DeviceId, 'forward', '--remove', ('tcp:{0}' -f $port)) -Adb $Adb -TimeoutSeconds 2) } catch { }
}

# Removes every forward this process created (poll runspace shutdown: headset removed or monitor stopped).
function Clear-OpenHapticForwards {
    param([string]$Adb = $global:adbPath)
    foreach ($id in @($script:OhbForwards.Keys)) { Remove-OpenHapticForward -DeviceId $id -Adb $Adb }
}

# GET /v1/devices through a forwarded local port; the response body text. Throws on refusal or timeout.
function Invoke-OpenHapticGet {
    param([Parameter(Mandatory = $true)][int]$Port, [int]$TimeoutMs = 2000)
    $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create(('http://127.0.0.1:{0}/v1/devices' -f $Port))
    $req.Method = 'GET'
    $req.Timeout = $TimeoutMs
    $req.ReadWriteTimeout = $TimeoutMs
    $req.Proxy = $null
    $req.KeepAlive = $false
    $resp = $null; $reader = $null
    try {
        $resp = $req.GetResponse()
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        return $reader.ReadToEnd()
    } finally {
        if ($reader) { $reader.Dispose() }
        if ($resp) { $resp.Close() }
    }
}

# The accessories OHB reports on a headset, read through an adb forward (2 s timeout per step). -Device is the
# poll device object (DeviceId) or an adb serial / "IP:port" string. The forward is cached per device; when a
# call fails on a cached forward it is recreated once. Returns $null when OHB is unreachable (not installed,
# not running, adb down), else an array (possibly empty) of accessory objects. Call at most once per 5 s per
# headset. Never throws.
# Example: $acc = Get-OpenHapticAccessories -Device $device
function Get-OpenHapticAccessories {
    param([Parameter(Mandatory = $true)]$Device, [string]$Adb = $global:adbPath)
    try {
        $id = if ($Device -is [string]) { $Device.Trim() } elseif ($Device -and $Device.PSObject.Properties['DeviceId']) { [string]$Device.DeviceId } else { '' }
        if (-not $id) { return $null }
        $fresh = $false
        $port = 0
        if ($script:OhbForwards.ContainsKey($id)) { $port = [int]$script:OhbForwards[$id] }
        if ($port -le 0) { $port = New-OpenHapticForward -DeviceId $id -Adb $Adb; $fresh = $true }
        if ($port -le 0) { return $null }
        $body = $null
        try { $body = Invoke-OpenHapticGet -Port $port }
        catch {
            $body = $null
            if (-not $fresh) {
                Remove-OpenHapticForward -DeviceId $id -Adb $Adb
                $port = New-OpenHapticForward -DeviceId $id -Adb $Adb
                if ($port -gt 0) { try { $body = Invoke-OpenHapticGet -Port $port } catch { $body = $null } }
            }
        }
        if ([string]::IsNullOrWhiteSpace($body)) { return $null }
        $obj = $body | ConvertFrom-Json
        if (-not $obj -or -not $obj.PSObject.Properties['devices']) { return $null }
        return ConvertTo-HeadsetAccessoryList -Raw $obj.devices
    } catch {
        return $null
    }
}

# Replaces a headset's accessory rows by the given set (upsert listed, delete unlisted) in one transaction.
# $null or an empty list deletes them all (the metric history stays). -Source is 'companion' or 'adb'.
# Example: Set-HeadsetAccessories -HeadsetId 3 -Accessories $acc -Source 'adb'
function Set-HeadsetAccessories {
    param([Parameter(Mandatory = $true)][int]$HeadsetId, $Accessories, [string]$Source = '')
    if ($HeadsetId -le 0) { return }
    $accHeadsetId = $HeadsetId
    $accSource    = $Source
    $accList      = if ($null -eq $Accessories) { @() } else { @($Accessories) }
    $accNow       = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $accKeep      = @{}
    foreach ($a in $accList) { $accKeep[[string]$a.id] = $true }
    Invoke-DbTransaction -Script {
        foreach ($old in @(Invoke-DbQuery -Name 'accessory.list')) {
            if ([int]$old.HeadsetId -eq $accHeadsetId -and -not $accKeep.ContainsKey([string]$old.Id)) {
                Invoke-DbNonQuery -Name 'accessory.delete' -Parameters @{ headset_id = $accHeadsetId; accessory_id = [string]$old.Id } | Out-Null
            }
        }
        foreach ($a in $accList) {
            Invoke-DbNonQuery -Name 'accessory.upsert' -Parameters @{
                headset_id   = $accHeadsetId
                accessory_id = [string]$a.id
                brand        = [string]$a.brand
                type         = [string]$a.type
                name         = [string]$a.name
                model        = [string]$a.model
                serial       = [string]$a.serial
                connected    = $(if ($a.connected) { 1 } else { 0 })
                battery      = $(if ($null -ne $a.battery) { [int]$a.battery } else { $null })
                zones        = (@($a.zones) -join ',')
                source       = $accSource
                last_seen    = $accNow
            } | Out-Null
        }
    } | Out-Null
}

# Writes the accessories carried by the live info records (Accessories / AccessoriesSource) to the database,
# only for the headsets whose set changed since the last call (memo per headset id; the first call writes
# once, which also clears rows left by a previous run). Called by VRMonitor behind its status fingerprint.
# Never throws.
# Example: Sync-HeadsetAccessories -Infos $knownHeadsetsInfo
function Sync-HeadsetAccessories {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()]$Infos)
    if (-not $script:AccessorySyncMemo) { $script:AccessorySyncMemo = @{} }
    foreach ($info in @($Infos)) {
        try {
            $hid = [int]$info.ID
            if ($hid -le 0) { continue }
            $acc = $null; $src = ''
            if ($info.PSObject.Properties['Accessories']) { $acc = $info.Accessories }
            if ($info.PSObject.Properties['AccessoriesSource'] -and $info.AccessoriesSource) { $src = [string]$info.AccessoriesSource }
            $sig = Get-HeadsetAccessorySignature -Accessories $acc -Source $src
            if ($script:AccessorySyncMemo.ContainsKey($hid) -and $script:AccessorySyncMemo[$hid] -eq $sig) { continue }
            Set-HeadsetAccessories -HeadsetId $hid -Accessories $acc -Source $src
            $script:AccessorySyncMemo[$hid] = $sig
        } catch {
            Write-Log ("Sync-HeadsetAccessories failed for headset {0}: {1}" -f $info.ID, $_.Exception.Message) -Level DEBUG
        }
    }
}

# Accessories of all headsets as web JSON objects, by headset id (string): @{ '3' = @( @{id;brand;type;name;model;
# serial;connected;battery;zones} ) }. Cached on the 'headset_status' change counter (accessory writes bump it).
# Never throws (empty map on failure).
function Get-HeadsetAccessoryMap {
    try { $version = Get-DbTableVersion -Name 'headset_status' } catch { return @{} }
    if (-not $script:HeadsetAccessoryCache -or $script:HeadsetAccessoryCacheVersion -ne $version) {
        $map = @{}
        try {
            foreach ($r in @(Invoke-DbQuery -Name 'accessory.list')) {
                $key = [string]$r.HeadsetId
                if (-not $map.ContainsKey($key)) { $map[$key] = New-Object System.Collections.ArrayList }
                [void]$map[$key].Add(@{
                    id        = [string]$r.Id
                    brand     = [string]$r.Brand
                    type      = [string]$r.Type
                    name      = [string]$r.Name
                    model     = [string]$r.Model
                    serial    = [string]$r.Serial
                    connected = [bool]([int]$r.Connected -eq 1)
                    battery   = $(if ($null -ne $r.Battery) { [int]$r.Battery } else { $null })
                    zones     = @(([string]$r.Zones -split ',') | Where-Object { $_ })
                })
            }
        } catch { return @{} }
        $script:HeadsetAccessoryCache        = $map
        $script:HeadsetAccessoryCacheVersion = $version
    }
    return $script:HeadsetAccessoryCache
}

# One headset's accessories for the web (always an array, empty when none).
# Example: $acc = Get-HeadsetAccessories -HeadsetId 3; @{ accessories = $acc }
function Get-HeadsetAccessories {
    param([Parameter(Mandatory = $true)][int]$HeadsetId)
    $map = Get-HeadsetAccessoryMap
    $key = [string]$HeadsetId
    if ($map.ContainsKey($key)) { return ,@($map[$key]) }
    return ,@()
}

# The display name of an accessory (its name, else its id) for the history graph label.
function Get-HeadsetAccessoryLabel {
    param([Parameter(Mandatory = $true)][int]$HeadsetId, [Parameter(Mandatory = $true)][string]$AccessoryId)
    $acc = Get-HeadsetAccessories -HeadsetId $HeadsetId
    foreach ($a in $acc) { if ($a.id -eq $AccessoryId -and $a.name) { return [string]$a.name } }
    return $AccessoryId
}
