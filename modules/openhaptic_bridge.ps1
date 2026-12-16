###############################################################
# openhaptic_bridge.ps1
# Haptic accessories (bHaptics vest and sleeves, ProTube ProVolver...) paired to a
# headset, read from the OpenHaptic Bridge (OHB) app running on it: normalisation,
# ADB-forwarded read (fallback when the companion push does not carry them),
# storage in headset_accessory (migration 013) and the web-facing lists.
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
# Returns [PSCustomObject]@{ id; ohbId; brand; type; name; model; serial; connected; battery; zones }.
# type is never empty ('unknown'), serial is '' when absent, battery is $null or 0-100, zones an array.
# ohbId is the id OHB itself uses (what its API takes, shared by two vests); '' when it is not a valid id.
# It is only returned live (panel of the Advanced Settings), never stored.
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
    $ohbId = $(if ($id -match $script:OhbIdPattern) { $id } else { '' })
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
        ohbId     = $ohbId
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

# The adb serial of a poll device object (DeviceId) or of an adb serial / "IP:port" string; '' when none.
function Get-OpenHapticDeviceId {
    param($Device)
    if ($Device -is [string]) { return $Device.Trim() }
    if ($Device -and $Device.PSObject.Properties['DeviceId']) { return ([string]$Device.DeviceId).Trim() }
    return ''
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

# GET <Path> (default /v1/devices, which needs no token) through a forwarded local port; the response body
# text. -Token is sent as X-OHB-Token when given. Throws on refusal, timeout or a non-2xx answer.
function Invoke-OpenHapticGet {
    param([Parameter(Mandatory = $true)][int]$Port, [int]$TimeoutMs = 2000, [string]$Path = '/v1/devices', [string]$Token = '')
    $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create(('http://127.0.0.1:{0}{1}' -f $Port, $Path))
    $req.Method = 'GET'
    if ($Token) { $req.Headers.Add('X-OHB-Token', $Token) }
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
        $id = Get-OpenHapticDeviceId -Device $Device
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

# ---------------------------------------------------------------------------------------------
# Advanced Settings "Haptic devices" tab: live panel and test effect, over ADB only.
# Commands need OHB's API token, which the app writes to a file readable over adb.
# ---------------------------------------------------------------------------------------------

# Adb serial -> OHB API token (memory only, never written to disk or returned to the web).
$script:OhbTokens = @{}
$script:OhbTokenPath = '/sdcard/Android/data/fr.lyonesport.openhaptic/files/api_token'

# The OHB API token of a headset, read over adb and cached per headset. -Refresh re-reads it (after a 401).
# '' when it cannot be read. Never throws.
# Example: $tok = Get-OpenHapticToken -Device 'SERIAL123' -Refresh
function Get-OpenHapticToken {
    param([Parameter(Mandatory = $true)]$Device, [switch]$Refresh, [string]$Adb = $global:adbPath)
    try {
        $id = Get-OpenHapticDeviceId -Device $Device
        if (-not $id) { return '' }
        if (-not $Refresh -and $script:OhbTokens.ContainsKey($id)) { return [string]$script:OhbTokens[$id] }
        $r = Invoke-Adb -Arguments @('-s', $id, 'shell', 'cat', $script:OhbTokenPath) -Adb $Adb -TimeoutSeconds 4
        if (-not $r.Ok) { return '' }
        $tok = ((@($r.StdOut) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Select-Object -First 1) -as [string])
        # No whitespace and no control characters: the value goes into an HTTP header.
        if (-not $tok -or $tok -notmatch '^[\x21-\x7E]{1,256}$') { return '' }
        $script:OhbTokens[$id] = $tok
        return $tok
    } catch {
        return ''
    }
}

# One POST through a forwarded local port. Returns @{ Ok; Status; Error } (Status 0 = no HTTP answer).
function Send-OpenHapticPostOnce {
    param([Parameter(Mandatory = $true)][int]$Port, [Parameter(Mandatory = $true)][string]$Path, [string]$Body = '', [string]$Token = '', [int]$TimeoutMs = 3000)
    $resp = $null
    try {
        $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create(('http://127.0.0.1:{0}{1}' -f $Port, $Path))
        $req.Method = 'POST'
        $req.Timeout = $TimeoutMs
        $req.ReadWriteTimeout = $TimeoutMs
        $req.Proxy = $null
        $req.KeepAlive = $false
        $req.ContentType = 'application/json'
        if ($Token) { $req.Headers.Add('X-OHB-Token', $Token) }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
        $req.ContentLength = $bytes.Length
        $stream = $req.GetRequestStream()
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        $resp = $req.GetResponse()
        return @{ Ok = $true; Status = [int]$resp.StatusCode; Error = '' }
    } catch [System.Net.WebException] {
        $we = $_.Exception
        if ($we.Response) {
            $code = [int]([System.Net.HttpWebResponse]$we.Response).StatusCode
            try { $we.Response.Close() } catch { }
            return @{ Ok = $false; Status = $code; Error = ('HTTP {0}' -f $code) }
        }
        return @{ Ok = $false; Status = 0; Error = $we.Message }
    } catch {
        return @{ Ok = $false; Status = 0; Error = $_.Exception.Message }
    } finally {
        if ($resp) { $resp.Close() }
    }
}

# POST <Path> with a JSON body to OHB on a headset, through the adb forward and with the API token.
# One retry on a stale forward (no HTTP answer on a cached forward) and one on a 401 (token re-read).
# -Device is the poll device object or an adb serial. Returns @{ Ok; Status; Error }. Never throws.
# Example: Invoke-OpenHapticPost -Device $dev -Path '/v1/test' -Body '{"device":"protube:100000001"}'
function Invoke-OpenHapticPost {
    param([Parameter(Mandatory = $true)]$Device, [Parameter(Mandatory = $true)][string]$Path, [string]$Body = '', [string]$Adb = $global:adbPath)
    try {
        $id = Get-OpenHapticDeviceId -Device $Device
        if (-not $id) { return @{ Ok = $false; Status = 0; Error = 'No ADB device' } }
        $token = Get-OpenHapticToken -Device $id -Adb $Adb
        if (-not $token) { return @{ Ok = $false; Status = 0; Error = 'OHB API token not readable over ADB (is OpenHaptic Bridge installed and started?)' } }
        $fresh = $false
        $port = 0
        if ($script:OhbForwards.ContainsKey($id)) { $port = [int]$script:OhbForwards[$id] }
        if ($port -le 0) { $port = New-OpenHapticForward -DeviceId $id -Adb $Adb; $fresh = $true }
        if ($port -le 0) { return @{ Ok = $false; Status = 0; Error = 'OHB not reachable over ADB' } }
        $r = Send-OpenHapticPostOnce -Port $port -Path $Path -Body $Body -Token $token
        if ($r.Status -eq 0 -and -not $fresh) {
            Remove-OpenHapticForward -DeviceId $id -Adb $Adb
            $port = New-OpenHapticForward -DeviceId $id -Adb $Adb
            if ($port -gt 0) { $r = Send-OpenHapticPostOnce -Port $port -Path $Path -Body $Body -Token $token }
        }
        if ($r.Status -eq 401) {
            $token = Get-OpenHapticToken -Device $id -Refresh -Adb $Adb
            if ($token -and $script:OhbForwards.ContainsKey($id)) {
                $r = Send-OpenHapticPostOnce -Port ([int]$script:OhbForwards[$id]) -Path $Path -Body $Body -Token $token
            }
        }
        return $r
    } catch {
        return @{ Ok = $false; Status = 0; Error = $_.Exception.Message }
    }
}

# The JSON body of OHB POST /v1/test. -Duplicate (the OHB id is shared by several devices, e.g. two TactSuits
# both 'bhaptics:vest') adds the OHB name so OHB can tell them apart; otherwise only the device id is sent.
# Example: New-OpenHapticPingBody -OhbId 'bhaptics:vest' -Name 'Vest 1' -Duplicate   # {"device":"bhaptics:vest","name":"Vest 1"}
function New-OpenHapticPingBody {
    param([Parameter(Mandatory = $true)][string]$OhbId, [string]$Name = '', [switch]$Duplicate)
    $o = [ordered]@{ device = $OhbId }
    if ($Duplicate -and $Name) { $o['name'] = $Name }
    return (ConvertTo-Json -InputObject $o -Compress)
}

# Plays OHB's test effect on one device (POST /v1/test). -OhbId is the raw OHB id of the accessory; pass -Name
# (the OHB name) when several devices share that id. Returns @{ ok; error }. Never throws.
# Example: Invoke-OpenHapticPing -Device $dev -OhbId 'bhaptics:vest' -Name 'Vest 1'
function Invoke-OpenHapticPing {
    param([Parameter(Mandatory = $true)]$Device, [Parameter(Mandatory = $true)][string]$OhbId, [string]$Name = '', [string]$Adb = $global:adbPath)
    $cleanName = ([string]$Name).Trim()
    if ($OhbId -notmatch $script:OhbIdPattern) { return @{ ok = $false; error = 'invalid device id' } }
    if ($cleanName.Length -gt 64) { return @{ ok = $false; error = 'name longer than 64 characters' } }
    if ($cleanName -match '[\x00-\x1F\x7F]') { return @{ ok = $false; error = 'invalid characters in name' } }
    $body = New-OpenHapticPingBody -OhbId $OhbId -Name $cleanName -Duplicate:([bool]$cleanName)
    $r = Invoke-OpenHapticPost -Device $Device -Path '/v1/test' -Body $body -Adb $Adb
    if ($r.Ok) { return @{ ok = $true; error = '' } }
    $msg = switch ([int]$r.Status) {
        400 { 'OHB rejected the request' }
        401 { 'OHB refused the API token' }
        404 { 'OHB does not know this device' }
        429 { 'Too many test requests, wait a moment' }
        default { [string]$r.Error }
    }
    return @{ ok = $false; error = $msg }
}

# What the "Haptic devices" tab shows: @{ ok; status; devices }. ok is $false when OHB is unreachable (the tab
# stays hidden). status is OHB's GET /v1/status object, or $null when it could not be read. devices is one
# object per paired device: @{ id; ohbId; brand; type; name (friendly name of the registry, else the OHB name);
# ohbName; model; serial; connected; battery; zones }. Read over adb (Get-OpenHapticAccessories). Never throws.
# Example: Get-OpenHapticPanel -Device $dev
function Get-OpenHapticPanel {
    param([Parameter(Mandatory = $true)]$Device, [string]$Adb = $global:adbPath)
    try {
        $id = Get-OpenHapticDeviceId -Device $Device
        if (-not $id) { return @{ ok = $false; status = $null; devices = @() } }
        $acc = Get-OpenHapticAccessories -Device $id -Adb $Adb
        if ($null -eq $acc) { return @{ ok = $false; status = $null; devices = @() } }
        $status = $null
        try {
            if ($script:OhbForwards.ContainsKey($id)) {
                $port = [int]$script:OhbForwards[$id]
                $token = Get-OpenHapticToken -Device $id -Adb $Adb
                $body = $null
                try { $body = Invoke-OpenHapticGet -Port $port -Path '/v1/status' -Token $token }
                catch {
                    # A stale cached token answers 401: re-read it once.
                    $token = Get-OpenHapticToken -Device $id -Refresh -Adb $Adb
                    if ($token) { $body = Invoke-OpenHapticGet -Port $port -Path '/v1/status' -Token $token }
                }
                if (-not [string]::IsNullOrWhiteSpace($body)) { $status = $body | ConvertFrom-Json }
            }
        } catch { $status = $null }
        $friendly = @{}
        foreach ($r in @(Get-AccessoryRegistry)) { $friendly[[string]$r.id] = [string]$r.name }
        $devices = @(@($acc) | ForEach-Object {
            $shown = if ($friendly.ContainsKey([string]$_.id) -and $friendly[[string]$_.id]) { $friendly[[string]$_.id] } else { [string]$_.name }
            @{
                id        = [string]$_.id
                ohbId     = [string]$_.ohbId
                brand     = [string]$_.brand
                type      = [string]$_.type
                name      = $shown
                ohbName   = [string]$_.name
                model     = [string]$_.model
                serial    = [string]$_.serial
                connected = [bool]$_.connected
                battery   = $_.battery
                zones     = @($_.zones)
            }
        })
        return @{ ok = $true; status = $status; devices = $devices }
    } catch {
        return @{ ok = $false; status = $null; devices = @() }
    }
}

# Replaces a headset's live accessory links by the given set (upsert listed, delete unlisted) in one
# transaction, and records every listed accessory in the device registry (keyed by hardware id, so a
# device moved to another headset keeps one row, its friendly name and its battery history). The name
# OHB reports updates the friendly name only when it differs from the last OHB name (a name edited in
# VRHM stays until then). $null or an empty list deletes all the links of that headset; the registry
# and the history stay. -Source is 'companion' or 'adb'.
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
        foreach ($old in @(Invoke-DbQuery -Name 'accessory.links')) {
            if ([int]$old.HeadsetId -eq $accHeadsetId -and -not $accKeep.ContainsKey([string]$old.Id)) {
                Invoke-DbNonQuery -Name 'accessory.delete' -Parameters @{ headset_id = $accHeadsetId; accessory_id = [string]$old.Id } | Out-Null
            }
        }
        foreach ($a in $accList) {
            $connected = $(if ($a.connected) { 1 } else { 0 })
            Invoke-DbNonQuery -Name 'accessory.upsert' -Parameters @{
                accessory_id = [string]$a.id
                brand        = [string]$a.brand
                type         = [string]$a.type
                model        = [string]$a.model
                serial       = [string]$a.serial
                ohb_name     = ([string]$a.name).Trim()
                headset_id   = $accHeadsetId
                connected    = $connected
                last_seen    = $accNow
            } | Out-Null
            Invoke-DbNonQuery -Name 'accessory.link_upsert' -Parameters @{
                headset_id   = $accHeadsetId
                accessory_id = [string]$a.id
                connected    = $connected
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

# Accessories of all headsets as web JSON objects, by headset id (string): @{ '3' = @( @{id;brand;type;name;ohbName;
# model;serial;connected;battery;zones} ) } (name = the friendly name of the registry, ohbName = the last OHB name). Cached on the 'headset_status' change counter (accessory writes bump it).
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
                    ohbName   = [string]$r.OhbName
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

# The display name of an accessory (its friendly name in the registry, else its id) for the history
# graph label. Device-centric: the same label whatever headset reports it. -HeadsetId is kept for the
# callers and ignored.
function Get-HeadsetAccessoryLabel {
    param([int]$HeadsetId = 0, [Parameter(Mandatory = $true)][string]$AccessoryId)
    $a = Get-AccessoryRegistry -AccessoryId $AccessoryId
    if ($a -and $a.name) { return [string]$a.name }
    return $AccessoryId
}

<#
.SYNOPSIS
    The haptic accessory device registry: every accessory ever seen, keyed by hardware id.
.DESCRIPTION
    One object per device @{ id; brand; type; model; serial; name; ohbName; renamed; firstSeen;
    lastSeen; lastHeadsetId; live; lastBattery }. name is the friendly name (from OHB, editable in
    VRHM with Set-AccessoryName), ohbName the last name OHB reported, renamed is $true when they
    differ. lastHeadsetId is the headset the device was last connected to (0 when unknown or that
    headset was removed), live the number of headsets that report it now. With -AccessoryId, that
    one device or $null. Always an array otherwise. Never throws.
.EXAMPLE
    Get-AccessoryRegistry | Format-Table id, name, ohbName, lastHeadsetId, lastBattery
.EXAMPLE
    (Get-AccessoryRegistry -AccessoryId 'bhaptics:AA:BB:CC:DD:EE:FF').name
#>
function Get-AccessoryRegistry {
    param([string]$AccessoryId = '')
    $out = New-Object System.Collections.ArrayList
    try {
        foreach ($r in @(Invoke-DbQuery -Name 'accessory.registry')) {
            if ($AccessoryId -and [string]$r.Id -ne $AccessoryId) { continue }
            [void]$out.Add(@{
                id            = [string]$r.Id
                brand         = [string]$r.Brand
                type          = [string]$r.Type
                model         = [string]$r.Model
                serial        = [string]$r.Serial
                name          = [string]$r.Name
                ohbName       = [string]$r.OhbName
                renamed       = [bool]([string]$r.Name -ne [string]$r.OhbName)
                firstSeen     = [string]$r.FirstSeen
                lastSeen      = [string]$r.LastSeen
                lastHeadsetId = $(if ($null -ne $r.LastHeadsetId) { [int]$r.LastHeadsetId } else { 0 })
                live          = [int]$r.LiveCount
                lastBattery   = $(if ($null -ne $r.LastBattery) { [int][double]$r.LastBattery } else { $null })
            })
        }
    } catch {
        Write-Log ("Get-AccessoryRegistry failed: {0}" -f $_.Exception.Message) -Level DEBUG
    }
    if ($AccessoryId) { if ($out.Count -gt 0) { return $out[0] } else { return $null } }
    return ,@($out)
}

<#
.SYNOPSIS
    Sets the friendly name of a haptic accessory in VRHM.
.DESCRIPTION
    The name is kept until OHB reports a name different from the last one it reported (last change
    wins). An empty -Name goes back to the name OHB reported last. Trimmed, at most 64 characters,
    control characters refused. Returns @{ Ok; Name; Error }. Never throws.
.EXAMPLE
    Set-AccessoryName -AccessoryId 'bhaptics:AA:BB:CC:DD:EE:FF' -Name 'Vest 1'
.EXAMPLE
    Set-AccessoryName -AccessoryId 'protube:557300238' -Name ''   # back to the OHB name
#>
function Set-AccessoryName {
    param([Parameter(Mandatory = $true)][string]$AccessoryId, [AllowEmptyString()][string]$Name = '')
    $clean = ([string]$Name).Trim()
    if ($AccessoryId -notmatch '^[a-z]+:[A-Za-z0-9:._-]{1,64}$') { return @{ Ok = $false; Name = ''; Error = 'invalid accessory id' } }
    if ($clean.Length -gt 64) { return @{ Ok = $false; Name = ''; Error = 'name longer than 64 characters' } }
    if ($clean -match '[\x00-\x1F\x7F]') { return @{ Ok = $false; Name = ''; Error = 'invalid characters in name' } }
    try {
        $n = Invoke-DbNonQuery -Name 'accessory.rename' -Parameters @{ accessory_id = $AccessoryId; name = $clean }
        if ([int]$n -le 0) { return @{ Ok = $false; Name = ''; Error = 'unknown accessory' } }
        $a = Get-AccessoryRegistry -AccessoryId $AccessoryId
        return @{ Ok = $true; Name = $(if ($a) { [string]$a.name } else { $clean }); Error = '' }
    } catch {
        return @{ Ok = $false; Name = ''; Error = $_.Exception.Message }
    }
}

<#
.SYNOPSIS
    Battery samples of one haptic accessory since a time, oldest first, across every headset.
.DESCRIPTION
    Reads accessory_history (named query accessory.history_window): the history follows the device,
    so samples reported by different headsets form one series. The first row is the last sample
    before -Since when there is one (step-function seed, as Get-MetricHistory). Rows carry ts, value
    and headset_id (the reporting headset, $null once removed). Never throws (@() on failure).
.EXAMPLE
    Get-AccessoryHistory -AccessoryId 'protube:557300238' -Since ([datetime]::UtcNow.AddHours(-1))
#>
function Get-AccessoryHistory {
    param([Parameter(Mandatory = $true)][string]$AccessoryId, [datetime]$Since = ([datetime]::UtcNow.AddHours(-24)))
    try {
        return @(Invoke-DbQuery -Name 'accessory.history_window' -Parameters @{
            accessory_id = $AccessoryId
            since        = $Since.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        })
    } catch {
        Write-Log ("Get-AccessoryHistory failed for {0}: {1}" -f $AccessoryId, $_.Exception.Message) -Level DEBUG
        return @()
    }
}
