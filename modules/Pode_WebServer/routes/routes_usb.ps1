# VR Headset Manager - web routes: usb (S9-3).
#
# Route handlers for USB onboarding and the remote toolbox downloads (ADR-0021, ADR-0022).
# Dot-sourced by ..\web_routes.ps1 on both lanes (accept loop and slow-lane worker, ADR-0019);
# functions only. Each handler is reached through $script:RouteTable / $script:RoutePrefixes
# in web_routes.ps1, owns $response.Close() and leaves with `return`, never `continue`.
# The lane of a route is decided in web_routes.ps1 ($script:SlowRoutes / $script:PriorityRoutes),
# not here: moving a handler between files never changes its lane.

# API: POST /api/headset-connection-check  body: {"name":"Q3_Blue"}
# Returns: {"usb":bool,"wifi":bool}
function Invoke-RouteHeadsetConnectionCheck {
    # POST /api/headset-connection-check
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response

    try {
        $body = Read-RequestBody -Request $request -Response $response -MaxBytes 65536
        $json = $body | ConvertFrom-Json
        $safeName = [regex]::Match(($json.name -replace ' ','_'), '^[\w\-]+$').Value
        if (-not $safeName) { throw "Invalid headset name" }

        $rows    = Get-KnownHeadsets
        $headset = $rows | Where-Object { ($_.Name -replace ' ','_') -eq $safeName } | Select-Object -First 1
        if (-not $headset) { throw "Headset not found" }

        # Read the published snapshot instead of shelling out. This route is
        # polled every 5 s per open apps page, and it used to spawn an
        # "adb devices" AND run Get-UsbDeviceSpeed - which walked the whole
        # PnP tree, unfiltered and uncached - on every one of those polls.
        $usbAvailable = $false
        $usbSpeed     = $null
        if ($headset.SerialNumber) {
            $snap = Get-PublishedUsbSnapshot
            if ($snap -and $snap.SerialNumber -eq $headset.SerialNumber) {
                $usbAvailable = $true
                $usbSpeed     = $snap.UsbSpeed
            }
        }

        # Either WiFi ADB mode (ADR-0034): classic port, or the published TLS endpoint answering.
        $wifiAvailable = $false
        if (Get-Command Test-HeadsetWifiAdbUp -ErrorAction SilentlyContinue) {
            $wifiAvailable = [bool](Test-HeadsetWifiAdbUp -Headset $headset -ClassicPort $adbPort).Up
        } elseif ($headset.IPAddress) {
            $wifiAvailable = (Test-Port -hostname $headset.IPAddress -port $adbPort).open
        }

        Send-JsonResponse -Response $response -Body @{ usb = $usbAvailable; usbSpeed = $usbSpeed; wifi = $wifiAvailable }
    } catch {
        Send-JsonResponse -Response $response -StatusCode 500 -Body @{ error = $_.Exception.Message }
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/detectusbheadset  - detects a USB-connected ADB device and returns its WiFi IP
function Invoke-RouteDetectusbheadset {
    # GET /api/detectusbheadset
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        # Published snapshot, not a live probe: the full detail probe took
        # ~450 ms and this listener loop is single-threaded, so running it
        # here stalled every other request for its duration.
        $usbInfo = Get-PublishedUsbSnapshot
        $result = if ($usbInfo -and $usbInfo.IP -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') {
            @{ found = $true; ip = $usbInfo.IP; model = $usbInfo.Model }
        } else {
            @{ found = $false; ip = ''; model = '' }
        }
        $jsonOut   = ConvertTo-Json $result -Compress
        $respBytes = [System.Text.Encoding]::UTF8.GetBytes($jsonOut)
        $response.StatusCode      = 200
        $response.ContentType     = 'application/json; charset=utf-8'
        $response.Headers.Add('Access-Control-Allow-Origin', '*')
        $response.ContentLength64 = $respBytes.Length
        Write-HttpBody -Response $response -Bytes $respBytes
    } catch {
        try {
            $errBytes = [System.Text.Encoding]::UTF8.GetBytes('{"found":false}')
            $response.StatusCode      = 500
            $response.ContentType     = 'application/json; charset=utf-8'
            $response.Headers.Add('Access-Control-Allow-Origin', '*')
            $response.ContentLength64 = $errBytes.Length
            Write-HttpBody -Response $response -Bytes $errBytes
        } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/enablewifiadb  - runs adb tcpip <classic port> on the USB-connected headset
function Invoke-RouteEnablewifiadb {
    # POST /api/enablewifiadb
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        # Claim USB: this runs adb tcpip, which re-enumerates the transport.
        Set-UsbBusy -Seconds 45
        $result = Enable-AdbTcpIp -AdbPort $adbPort -adb $adbPath
        $json   = ConvertTo-Json $result -Compress
        $respBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $response.StatusCode      = 200
        $response.ContentType     = 'application/json; charset=utf-8'
        $response.Headers.Add('Access-Control-Allow-Origin', '*')
        $response.ContentLength64 = $respBytes.Length
        Write-HttpBody -Response $response -Bytes $respBytes
    } catch {
        try {
            $errBytes = [System.Text.Encoding]::UTF8.GetBytes('{"ok":false,"error":"server error"}')
            $response.StatusCode      = 500
            $response.ContentType     = 'application/json; charset=utf-8'
            $response.ContentLength64 = $errBytes.Length
            Write-HttpBody -Response $response -Bytes $errBytes
        } catch {}
    } finally {
        # Shrink the USB claim (S9 follow-up, TEST23 section 30): it was left for its full
        # 45/60/180 s after the request ended, and the VRMonitor USB watcher yields for as
        # long as it is held - no detection, no IP heal. 10 s still covers the transport
        # re-enumeration that adb tcpip / adb usb cause.
        Set-UsbBusy -Seconds 10
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/installadbwifiapk  - installs the WiFi ADB APK on the USB-connected headset
function Invoke-RouteInstalladbwifiapk {
    # POST /api/installadbwifiapk
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        # Claim USB: Install-OculusWirelessAdbApk runs BOTH 'adb usb' and
        # 'adb tcpip', so it bounces the transport twice.
        Set-UsbBusy -Seconds 180
        $device = Get-AdbUsbDeviceDetails -adb $adbPath
        if (-not $device) {
            $respBytes = [System.Text.Encoding]::UTF8.GetBytes('{"ok":false,"error":"No USB headset detected"}')
            $response.StatusCode = 200
            $response.ContentType = 'application/json; charset=utf-8'
            $response.Headers.Add('Access-Control-Allow-Origin', '*')
            $response.ContentLength64 = $respBytes.Length
            Write-HttpBody -Response $response -Bytes $respBytes
        } else {
            $ok = Install-OculusWirelessAdbApk -Device $device -adb $adbPath
            # Retrieve IP after install (tcpip was run inside Install-OculusWirelessAdbApk)
            $ip    = ''
            $model = ''
            $portOpen = $false
            $ipOutput = Invoke-AdbCmd -Device $device -Command "shell ip -f inet addr show wlan0" -adb $adbPath
            foreach ($line in $ipOutput) {
                if ($line -match 'inet\s+(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})/') { $ip = $Matches[1]; break }
            }
            $model = ((Invoke-AdbCmd -Device $device -Command "shell getprop ro.product.model" -adb $adbPath) -join '').Trim()
            if ($ip) { $portOpen = (Test-Port -hostname $ip -port $adbPort).open }
            $resultObj = @{ ok = [bool]$ok; model = $model; ip = $ip; port = $adbPort; portOpen = $portOpen; reinstalled = $true }
            $json = ConvertTo-Json $resultObj -Compress
            $respBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
            $response.StatusCode      = 200
            $response.ContentType     = 'application/json; charset=utf-8'
            $response.Headers.Add('Access-Control-Allow-Origin', '*')
            $response.ContentLength64 = $respBytes.Length
            Write-HttpBody -Response $response -Bytes $respBytes
        }
    } catch {
        try {
            $errBytes = [System.Text.Encoding]::UTF8.GetBytes('{"ok":false,"error":"server error"}')
            $response.StatusCode      = 500
            $response.ContentType     = 'application/json; charset=utf-8'
            $response.ContentLength64 = $errBytes.Length
            Write-HttpBody -Response $response -Bytes $errBytes
        } catch {}
    } finally {
        # Shrink the USB claim (S9 follow-up, TEST23 section 30): it was left for its full
        # 45/60/180 s after the request ended, and the VRMonitor USB watcher yields for as
        # long as it is held - no detection, no IP heal. 10 s still covers the transport
        # re-enumeration that adb tcpip / adb usb cause.
        Set-UsbBusy -Seconds 10
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/installadbautoenable  body (optional): {"id":<headsetId>}  - installs and configures
# the ADB auto-enable app (S10-6). Retired (ADR-0054): answers ok=false unless apk.adbAutoEnableOffered is
# on, use /api/installvrhmcompanion. With an id it acts on that headset over its own ADB link; without
# one, on the USB-cabled headset. Mirrors /api/installvrhmcompanion (ADR-0043 per-headset targeting).
function Invoke-RouteInstalladbautoenable {
    # POST /api/installadbautoenable
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $claimed  = $false
    try {
        $hsId = 0
        try {
            $body = Read-RequestBody -Request $request -Response $response -MaxBytes 4096
            if ($body) { $json = $body | ConvertFrom-Json; [void][int]::TryParse([string]$json.id, [ref]$hsId) }
        } catch {}
        if (-not $global:ADBAutoEnableOffered) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = [string]$msg.AdbWifi.AutoEnableRetired }
            return
        }
        $r = Resolve-AdbToolsRouteDevice -Id $hsId
        if (-not $r.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $r.Error }
        } else {
            # Claim USB only for a cabled target: the final classic step runs 'adb tcpip',
            # which re-enumerates the USB transport. A WiFi target needs no claim.
            if ($r.Usb) { Set-UsbBusy -Seconds 180; $claimed = $true }
            $res = Install-AdbAutoEnableApk -Device $r.Device -adb $adbPath
            Send-JsonResponse -Response $response -Body @{
                ok          = [bool]$res.Ok
                model       = [string]$r.Model
                reinstalled = [bool]$res.Reinstalled
                steps       = @($res.Steps)
                error       = [string]$res.Error
            }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        # Same shrink as the other USB-mutating routes: the watcher yields while the claim is held.
        if ($claimed) { Set-UsbBusy -Seconds 10 }
        Close-HttpResponse -Response $response
    }
    return
}

# Resolves the ADB device the adb-tools routes act on. With a positive headset id it targets
# THAT registered headset over its own ADB link (USB when cabled, else WiFi; Resolve-HeadsetAdbDevice,
# ADR-0024); with id 0/absent it falls back to the USB-cabled device (the add-headset onboarding path).
# Returns @{Ok;Device;Model;Usb;Error}. Usb drives whether the caller must hold Set-UsbBusy
# (tcpip re-enumerates USB; a WiFi target needs no claim).
function Resolve-AdbToolsRouteDevice {
    param([int]$Id = 0)
    if ($Id -gt 0) {
        if (-not (Get-Command Get-HeadsetDiagTarget -ErrorAction SilentlyContinue)) {
            return @{ Ok = $false; Error = 'Headset lookup unavailable' }
        }
        $row = Get-HeadsetDiagTarget -Id $Id
        if (-not $row) { return @{ Ok = $false; Error = 'Unknown headset' } }
        $device = Resolve-HeadsetAdbDevice -Headset $row
        if (-not $device) { return @{ Ok = $false; Error = 'Headset not reachable over ADB' } }
        $model = if ($device.Model) { [string]$device.Model } else { [string]$row.Model }
        return @{ Ok = $true; Device = $device; Model = $model; Brand = [string]$row.Brand; Usb = ([string]$device.ConnectionType -eq 'USB') }
    }
    $device = Get-AdbUsbDeviceDetails -adb $adbPath
    if (-not $device) { return @{ Ok = $false; Error = 'No USB headset detected' } }
    return @{ Ok = $true; Device = $device; Model = [string]$device.Model; Usb = $true }
}

# API: POST /api/install-ohb  body (optional): {"id":<headsetId>}  - downloads the latest OpenHaptic Bridge
# release APK from GitHub (Internet required, never shipped with VRHM) and installs or updates it. Manual
# only, no auto-update (OHB updates itself). With an id it acts on that headset over its own ADB link;
# without one, on the USB-cabled headset (Resolve-AdbToolsRouteDevice).
function Invoke-RouteInstallohb {
    # POST /api/install-ohb
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $claimed  = $false
    try {
        $hsId = 0
        try {
            $body = Read-RequestBody -Request $request -Response $response -MaxBytes 4096
            if ($body) { $json = $body | ConvertFrom-Json; [void][int]::TryParse([string]$json.id, [ref]$hsId) }
        } catch {}
        $r = Resolve-AdbToolsRouteDevice -Id $hsId
        if (-not $r.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $r.Error }
        } else {
            # adb install over USB: keep the USB watcher off the transport while it runs.
            if ($r.Usb) { Set-UsbBusy -Seconds 240; $claimed = $true }
            $brand = [string]$r.Brand
            if (-not $brand) { try { if ($r.Device.PSObject.Properties['Brand']) { $brand = [string]$r.Device.Brand } } catch { } }
            $res = Install-OhbApp -Device $r.Device -Brand $brand -adb $adbPath
            Send-JsonResponse -Response $response -Body @{
                ok          = [bool]$res.Ok
                model       = [string]$r.Model
                reinstalled = [bool]$res.Reinstalled
                version     = [string]$res.Version
                steps       = @($res.Steps)
                error       = [string]$res.Error
            }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        if ($claimed) { Set-UsbBusy -Seconds 10 }
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/installvrhmcompanion  body (optional): {"id":<headsetId>}  - installs and provisions
# the VRHM Companion app (ADR-0042), the recommended cable-free-ADB-at-boot agent. With an id it acts on
# that headset over its own ADB link; without one, on the USB-cabled headset. Mirrors /api/installadbautoenable.
function Invoke-RouteInstallvrhmcompanion {
    # POST /api/installvrhmcompanion
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $claimed  = $false
    try {
        $hsId = 0
        try {
            $body = Read-RequestBody -Request $request -Response $response -MaxBytes 4096
            if ($body) { $json = $body | ConvertFrom-Json; [void][int]::TryParse([string]$json.id, [ref]$hsId) }
        } catch {}
        $r = Resolve-AdbToolsRouteDevice -Id $hsId
        if (-not $r.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $r.Error }
        } else {
            # Claim USB only for a cabled target: provisioning ends with 'adb tcpip' (classic),
            # which re-enumerates the USB transport. A WiFi target needs no claim.
            if ($r.Usb) { Set-UsbBusy -Seconds 180; $claimed = $true }
            $res = Install-VrhmCompanion -Device $r.Device -adb $adbPath
            # The worker reads the headset again: clears an earlier failure badge, removes ADB Auto Enable.
            if ($hsId -gt 0 -and $res.Ok) { Request-HeadsetCompanionUpdate -HeadsetId $hsId -Reason 'installed by hand' }
            Send-JsonResponse -Response $response -Body @{
                ok          = [bool]$res.Ok
                model       = [string]$r.Model
                reinstalled = [bool]$res.Reinstalled
                mode        = $(if ($res.ContainsKey('Mode')) { [string]$res.Mode } else { '' })
                steps       = @($res.Steps)
                error       = [string]$res.Error
            }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        if ($claimed) { Set-UsbBusy -Seconds 10 }
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/headset-adb-tools-status  [?id=<headsetId>]  - install state + versions of the two
# headset ADB-enabler apps (VRHM Companion, ADB Auto Enable). With an id, reads THAT headset over its
# ADB link; without one, the USB-cabled headset (ADR-0042).
function Invoke-RouteHeadsetadbtoolsstatus {
    # GET /api/headset-adb-tools-status
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $hsId = 0
        [void][int]::TryParse([string]$request.QueryString['id'], [ref]$hsId)
        $r = Resolve-AdbToolsRouteDevice -Id $hsId
        if (-not $r.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $r.Error }
        } else {
            $apps = @(Get-HeadsetAdbToolsStatus -Device $r.Device -adb $adbPath -Brand ([string]$r.Brand))
            # OpenHaptic Bridge: optional, downloaded from its GitHub release (modules\ohb_install.ps1).
            if (Get-Command Get-OhbToolStatus -ErrorAction SilentlyContinue) {
                try { $apps += Get-OhbToolStatus -Device $r.Device -adb $adbPath } catch { }
            }
            foreach ($a in $apps) {
                $a.versionState = Get-CompanionVersionState -Installed ([string]$a.installedVersion) -Available ([string]$a.availableVersion)
            }
            # Who the companion reports to (HTTP only), refreshed here because the operator is looking.
            $owner = $null
            if ($hsId -gt 0) {
                try {
                    $row = Get-HeadsetDiagTarget -Id $hsId
                    if ($row -and $row.IPAddress -and -not (Test-UnknownIp ([string]$row.IPAddress))) {
                        $o = Get-CompanionOwnership -IP ([string]$row.IPAddress)
                        [void](Set-CompanionOwnerState -HeadsetId $hsId -Ownership $o)
                        $owner = @{ state = [string]$o.State; reportUrl = [string]$o.ReportUrl; version = [string]$o.Version }
                    }
                } catch { $owner = $null }
            }
            Send-JsonResponse -Response $response -Body @{ ok = $true; model = [string]$r.Model; apps = $apps; owner = $owner }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/headset-companion-reattach  body: {"id":<headsetId>}  - OPERATOR action: makes the
# companion of that headset report to THIS server (token over ADB, then the report address). The
# server that owned it loses the headset. Never called automatically.
function Invoke-RouteHeadsetcompanionreattach {
    # POST /api/headset-companion-reattach
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $claimed  = $false
    try {
        $hsId = 0
        try {
            $body = Read-RequestBody -Request $request -Response $response -MaxBytes 4096
            if ($body) { $json = $body | ConvertFrom-Json; [void][int]::TryParse([string]$json.id, [ref]$hsId) }
        } catch {}
        if ($hsId -le 0) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'id required' } -StatusCode 400
        } else {
            $r = Resolve-AdbToolsRouteDevice -Id $hsId
            if (-not $r.Ok) {
                Send-JsonResponse -Response $response -Body @{ ok = $false; error = $r.Error }
            } else {
                if ($r.Usb) { Set-UsbBusy -Seconds 60; $claimed = $true }
                $row = Get-HeadsetDiagTarget -Id $hsId
                $res = Invoke-CompanionReattach -Headset $row -Device $r.Device -adb $adbPath
                Send-JsonResponse -Response $response -Body @{ ok = [bool]$res.Ok; state = [string]$res.State; error = [string]$res.Error }
            }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        if ($claimed) { Set-UsbBusy -Seconds 10 }
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/headset-companion-autoupdate  body: {"id":<headsetId>,"enabled":bool}  - switches the
# automatic install / update of the Companion for one headset (ADR-0054). Database only, the VRMonitor
# worker applies it within seconds.
function Invoke-RouteHeadsetcompanionautoupdate {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = (Read-RequestBody -Request $request -Response $response -MaxBytes 4096) | ConvertFrom-Json
        $hid = 0
        [void][int]::TryParse([string]$json.id, [ref]$hid)
        if ($hid -le 0 -or $json.enabled -isnot [bool]) { Send-JsonResponse -Response $response -StatusCode 400 -Body @{ ok = $false; error = 'id and enabled required' }; return }
        if (-not (@(Get-KnownHeadsetsCached) | Where-Object { [int]$_.ID -eq $hid })) { Send-JsonResponse -Response $response -StatusCode 400 -Body @{ ok = $false; error = 'unknown headset' }; return }
        $ok = Set-HeadsetCompanionAutoUpdate -HeadsetId $hid -Enabled $json.enabled
        Send-JsonResponse -Response $response -Body @{ ok = $ok; id = $hid; enabled = (Get-HeadsetCompanionAutoUpdate -HeadsetId $hid) }
    } catch {
        Send-JsonResponse -Response $response -StatusCode 500 -Body @{ ok = $false; error = 'server error' }
    } finally {
        Close-HttpResponse -Response $response
    }
}

# API: GET /api/headset-companion-approve?id=<n>  and  POST /api/headset-companion-approve
# body: {"id":<n>[,"enabled":bool][,"addThisPc":true][,"add":"<fp>"][,"remove":"<fp>"][,"clear":true]}
# T4.2. The companion's auto-approve of the "allow debugging" popup: its on/off switch and its list
# of trusted computer keys (Get-CompanionApproveState / Set-CompanionApproveState, companion HTTP,
# no ADB). Answers {ok,autoApprove,trusted,thisPc,thisPcTrusted,error}. Slow lane (headset HTTP).
function Invoke-RouteHeadsetcompanionapprove {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $hsId = 0
        $json = $null
        if ($request.HttpMethod -eq 'POST') {
            try {
                $body = Read-RequestBody -Request $request -Response $response -MaxBytes 4096
                if ($body) { $json = $body | ConvertFrom-Json }
            } catch [System.IO.InvalidDataException] { throw } catch { $json = $null }
            if ($json) { [void][int]::TryParse([string]$json.id, [ref]$hsId) }
        } else {
            [void][int]::TryParse([string]$request.QueryString['id'], [ref]$hsId)
        }
        if ($hsId -le 0) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'id required' } -StatusCode 400
            return
        }
        $row = Get-HeadsetDiagTarget -Id $hsId
        if (-not $row) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'unknown headset' } -StatusCode 404
            return
        }
        $ip = [string]$row.IPAddress
        if (-not $ip -or (Test-UnknownIp -IPAddress $ip)) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'headset address unknown' }
            return
        }
        if ($request.HttpMethod -eq 'POST') {
            $p = @{ IP = $ip }
            $props = $json.PSObject.Properties
            if ($props['enabled'] -and $null -ne $json.enabled) { $p.Enabled = [bool]$json.enabled }
            if ($props['addThisPc'] -and [bool]$json.addThisPc) { $p.AddThisPc = $true }
            if ($props['add'] -and $json.add) { $p.Add = ([string]$json.add).Substring(0, [Math]::Min(80, ([string]$json.add).Length)) }
            if ($props['remove'] -and $json.remove) { $p.Remove = ([string]$json.remove).Substring(0, [Math]::Min(80, ([string]$json.remove).Length)) }
            if ($props['clear'] -and [bool]$json.clear) { $p.Clear = $true }
            $st = Set-CompanionApproveState @p
            Write-Log ("Companion auto-approve change on {0}: {1}" -f $row.Name, $(if ($st.Ok) { 'ok' } else { $st.Error })) -Level INFO
        } else {
            $st = Get-CompanionApproveState -IP $ip
        }
        Send-JsonResponse -Response $response -Body @{
            ok = [bool]$st.Ok; error = [string]$st.Error
            autoApprove = $st.AutoApprove; trusted = @($st.Trusted)
            thisPc = [string]$st.ThisPc; thisPcTrusted = [bool]$st.ThisPcTrusted
        }
    } catch [System.IO.InvalidDataException] {
        # Read-RequestBody already answered (413).
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/uninstall-headset-app  body: {"pkg":"com.vrheadsetmanager.companion"[,"id":<headsetId>]}
# Uninstalls one of the two managed ADB-enabler apps. With an id, from THAT headset over its ADB link;
# without one, from the USB-cabled headset (ADR-0042).
function Invoke-RouteUninstallheadsetapp {
    # POST /api/uninstall-headset-app
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $claimed  = $false
    try {
        $json = (Read-RequestBody -Request $request -Response $response -MaxBytes 4096) | ConvertFrom-Json
        $pkg  = [string]$json.pkg
        $hsId = 0
        [void][int]::TryParse([string]$json.id, [ref]$hsId)
        $r = Resolve-AdbToolsRouteDevice -Id $hsId
        if (-not $r.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $r.Error }
        } else {
            if ($r.Usb) { Set-UsbBusy -Seconds 60; $claimed = $true }
            $res = Uninstall-HeadsetAdbTool -Device $r.Device -Pkg $pkg -adb $adbPath
            Send-JsonResponse -Response $response -Body @{ ok = [bool]$res.Ok; pkg = $pkg; error = [string]$res.Error }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        if ($claimed) { Set-UsbBusy -Seconds 10 }
        Close-HttpResponse -Response $response
    }
    return
}

# Constant-time, case-sensitive ordinal token compare. An empty expected token never matches.
function Test-CompanionTokenMatch {
    param([string]$Expected, [string]$Sent)
    if ([string]::IsNullOrEmpty($Expected) -or $null -eq $Sent) { return $false }
    if ($Expected.Length -ne $Sent.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $Expected.Length; $i++) { $diff = $diff -bor ([int][char]$Expected[$i] -bxor [int][char]$Sent[$i]) }
    return ($diff -eq 0)
}

# Registry row of the headset a companion push belongs to: serial first (the permanent identity,
# ADR-0016), else - an app never given its adb serial sends its ANDROID_ID ("aid-...") - the ONE row
# holding the sender's address (the token was already checked). Returns @{Row;Match='serial'|'address'|''}.
# -Known = @(Get-KnownHeadsetsCached). Example: Resolve-CompanionPushHeadset -Request $request -Serial $s -Known $known
function Resolve-CompanionPushHeadset {
    param($Request, [string]$Serial, $Known)
    $row = @($Known) | Where-Object { [string]$_.SerialNumber -eq $Serial } | Select-Object -First 1
    if ($row) { return @{ Row = $row; Match = 'serial' } }
    $sender = ''
    try {
        $addr = $Request.RemoteEndPoint.Address
        if ($addr.IsIPv4MappedToIPv6) { $addr = $addr.MapToIPv4() }
        $sender = $addr.ToString()
    } catch { $sender = '' }
    if ($sender) {
        $byIp = @(@($Known) | Where-Object { [string]$_.IPAddress -eq $sender })
        if ($byIp.Count -eq 1) {
            if (-not $script:CompanionSerialFallbackLogged) { $script:CompanionSerialFallbackLogged = @{} }
            if (-not $script:CompanionSerialFallbackLogged.ContainsKey($Serial)) {
                $script:CompanionSerialFallbackLogged[$Serial] = $true
                Write-Log ("Companion telemetry: serial '{0}' unknown, matched {1} by its address {2} (reinstall the companion to give it its adb serial)" -f $Serial, $byIp[0].Name, $sender) -Level INFO
            }
            return @{ Row = $byIp[0]; Match = 'address' }
        }
    }
    return @{ Row = $null; Match = '' }
}

# True while a capture or recording runs (or starts) for the headset: the "hot" flag of the push
# response, which lets the app keep its fast keepalive. Reads published state only. Never throws.
function Test-CompanionHeadsetHot {
    param([int]$HeadsetId)
    try {
        $st = Get-ScrcpyCaptureState
        if (@($st.Starting) -contains $HeadsetId -or @($st.Settling) -contains $HeadsetId) { return $true }
        $infos = Get-HeadsetInfosCache
        if ($infos) {
            $i = $infos[[string]$HeadsetId]
            if ($i -and ([string]$i.SCRCPY) -eq 'ok') { return $true }
        }
    } catch { }
    return $false
}

# API: POST /api/companion/telemetry - inbound telemetry push from the VRHM Companion app (ADR-0043,
# telemetry v2 = docs/improvement_plan/companion-hardening/telemetry-v2.md)
function Invoke-RouteCompaniontelemetry {
    # POST /api/companion/telemetry
    # Serial-keyed from the body (serial is the permanent identity, ADR-0016), token-gated with
    # X-VRHM-Token (the per-fleet companion token, Get-CompanionToken). Per-field merge into
    # app_kv companion_telemetry_<id> (full / new run = replace), apps only when appsSig changed
    # (full list or appsAdd/appsDel), ONE database transaction per push, 200 ms rate guard, and the
    # server config (intervalSec, keepaliveSec, staleSec, hot, requestFull, appsSig, tokenEpoch,
    # serverTime) in every 2xx. v1 apps (flat fields, no proto/seq) keep working. A 401 records the
    # rejection for VRMonitor's token heal and answers with tokenEpoch (no secret). Same LAN-trust
    # posture as /api/kiosks/agent-report. Fast lane - must stay O(1), never queue.
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $sw       = [System.Diagnostics.Stopwatch]::StartNew()
    $statId   = 0
    $kind     = 'error'
    $bytes    = 0
    try { $bytes = [int64]$request.ContentLength64; if ($bytes -lt 0) { $bytes = 0 } } catch { $bytes = 0 }
    try {
        # Token gate (the companion was provisioned with this token at install).
        $expected = Get-CompanionToken
        $sent     = [string]$request.Headers['X-VRHM-Token']
        if (-not (Test-CompanionTokenMatch -Expected $expected -Sent $sent)) {
            $kind = '401'
            $epoch = Get-CompanionTokenEpoch
            # Parse the (bounded) body only to know WHICH headset is being rejected, so the drift can
            # be healed over ADB. Anything unreadable is simply not recorded.
            try {
                $j0  = (Read-RequestBody -Request $request -Response $response -MaxBytes 262144) | ConvertFrom-Json
                $ser = ([string]$j0.serial).Trim()
                if ($ser) {
                    $res0 = Resolve-CompanionPushHeadset -Request $request -Serial $ser -Known @(Get-KnownHeadsetsCached)
                    if ($res0.Row) {
                        $statId = [int]$res0.Row.ID
                        $fail = Register-CompanionAuthFailure -HeadsetId $statId -SentEpoch ([string]$request.Headers['X-VRHM-Token-Epoch'])
                        if ($fail.Foreign) {
                            if (-not $script:CompanionForeignEpochLogged) { $script:CompanionForeignEpochLogged = @{} }
                            if (-not $script:CompanionForeignEpochLogged.ContainsKey($statId)) {
                                $script:CompanionForeignEpochLogged[$statId] = $true
                                Write-Log ((Get-CompanionText -Key 'TokenEpochForeign' -Fallback 'Companion on {0} uses token epoch {1}, newer than this server ({2}): it belongs to another VRHM database. Not healed automatically.') -f $res0.Row.Name, $fail.Sent, $fail.Ours) -Level WARNING
                            }
                        }
                    }
                }
            } catch [System.IO.InvalidDataException] { throw } catch { }
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'unauthorized'; tokenEpoch = $epoch } -StatusCode 401
            return
        }
        # 256 KB, not 8 KB: a full push carries the installed-apps list, which on a headset with a
        # few hundred third-party packages is ~20-30 KB (measured 223 pkgs). An 8 KB cap 413'd every
        # push, so nothing was ever stored and the reporter never advanced past its full+apps resend.
        $rawBody = Read-RequestBody -Request $request -Response $response -MaxBytes 262144
        $json = $rawBody | ConvertFrom-Json
        $serial = ([string]$json.serial).Trim()
        if (-not $serial) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'serial required' } -StatusCode 400
            return
        }
        $res = Resolve-CompanionPushHeadset -Request $request -Serial $serial -Known @(Get-KnownHeadsetsCached)
        $row = $res.Row
        if (-not $row) {
            # 404 so the companion keeps retrying a FULL push until the headset is registered.
            $kind = '404'
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'unknown serial' } -StatusCode 404
            return
        }
        $hid    = [int]$row.ID
        $statId = $hid
        $full   = [bool]$json.full

        $proto = 1
        $pp = $json.PSObject.Properties['proto']
        if ($pp -and $null -ne $pp.Value) { $pn = 0; if ([int]::TryParse([string]$pp.Value, [ref]$pn) -and $pn -ge 2) { $proto = 2 } }
        $run = ''; $seq = $null
        if ($json.PSObject.Properties['run'] -and $null -ne $json.run) { $run = ([string]$json.run); if ($run.Length -gt 64) { $run = $run.Substring(0, 64) } }
        if ($json.PSObject.Properties['seq'] -and $null -ne $json.seq) { $sn = [int64]0; if ([int64]::TryParse([string]$json.seq, [ref]$sn)) { $seq = $sn } }

        $hot = Test-CompanionHeadsetHot -HeadsetId $hid

        # Rate guard: a push right after the previous processed one is acknowledged, not stored.
        if (-not $full -and (Test-CompanionPushTooSoon -HeadsetId $hid)) {
            $kind = 'dropped'
            $cfg0 = Get-CompanionServerConfig -HeadsetId $hid -Hot $hot -AppsSig ([string](Get-CompanionTelemetryDoc -HeadsetId $hid).appsSig) -Slow
            Send-JsonResponse -Response $response -Body $cfg0
            return
        }

        $wireFields = Get-CompanionTelemetryFieldNames
        $fields = @{}
        foreach ($f in $wireFields) {
            $p = $json.PSObject.Properties[$f]
            if (-not $p) { continue }
            if ($f -eq 'accessories' -and $null -ne $p.Value) { $fields[$f] = @($p.Value) }
            elseif ($null -ne $p.Value) { $fields[$f] = $p.Value }
            # ConvertFrom-Json may turn an empty array into $null: [] (OHB running, nothing paired) must not
            # be stored as the explicit null (OHB unreachable) that the same field also uses.
            elseif ($f -eq 'accessories' -and $rawBody -match '"accessories"\s*:\s*\[') { $fields[$f] = @() }
            elseif ($proto -ge 2) { $fields[$f] = $null }      # explicit null = known absent (v2 only)
        }
        $ageMs = @{}
        $ap = $json.PSObject.Properties['age']
        if ($ap -and $ap.Value) { foreach ($q in $ap.Value.PSObject.Properties) { if ($null -ne $q.Value) { $ageMs[$q.Name] = $q.Value } } }
        $cap = $null
        if ($json.PSObject.Properties['cap'] -and $json.cap) { $cap = $json.cap }
        $rtt = $null
        if ($json.PSObject.Properties['rtt'] -and $null -ne $json.rtt) { $rv = 0; if ([int]::TryParse([string]$json.rtt, [ref]$rv)) { $rtt = $rv } }
        $pushSig = ''
        if ($json.PSObject.Properties['appsSig'] -and $json.appsSig) { $pushSig = [string]$json.appsSig; if ($pushSig.Length -gt 64) { $pushSig = $pushSig.Substring(0, 64) } }
        $appsProp = $json.PSObject.Properties['apps']
        $addProp  = $json.PSObject.Properties['appsAdd']
        $delProp  = $json.PSObject.Properties['appsDel']
        $key = "companion_telemetry_{0}" -f $hid

        # ONE transaction: the telemetry row and the apps ingest commit together.
        $out = Invoke-DbTransaction -Script {
            $prevDoc = $null
            try { $prevDoc = Get-DbKeyValue -Key $key } catch { $prevDoc = $null }
            $prevSig = if ($prevDoc -and $prevDoc.appsSig) { [string]$prevDoc.appsSig } else { '' }
            $stateOk = [bool]($prevDoc -and (([string]$prevDoc.run) -eq $run))
            $newSig = ''; $appCount = 0
            if ($proto -ge 2) {
                if ($pushSig -and $pushSig -ne $prevSig) {
                    if ($appsProp -and $appsProp.Value) {
                        $appCount = Update-InstalledAppsCacheFromList -HeadsetId $hid -Apps @($appsProp.Value)
                        if ($appCount -gt 0) { $newSig = $pushSig }
                    }
                    elseif (($addProp -or $delProp) -and $prevSig -and $stateOk) {
                        $adds = if ($addProp -and $addProp.Value) { @($addProp.Value) } else { @() }
                        $dels = if ($delProp -and $delProp.Value) { @(@($delProp.Value) | ForEach-Object { [string]$_ }) } else { @() }
                        $appCount = Update-InstalledAppsCacheDelta -HeadsetId $hid -Add $adds -Remove $dels
                        $newSig = $pushSig
                    }
                    # else: the delta cannot be applied on unknown state -> the response keeps the old
                    # signature and the app sends the full list.
                }
                elseif (-not $pushSig -and $appsProp -and $appsProp.Value) {
                    $appCount = Update-InstalledAppsCacheFromList -HeadsetId $hid -Apps @($appsProp.Value)
                    if ($appCount -gt 0) { $newSig = '*' }
                }
            }
            elseif ($appsProp -and $appsProp.Value) {
                $appCount = Update-InstalledAppsCacheFromList -HeadsetId $hid -Apps @($appsProp.Value)
                if ($appCount -gt 0) { $newSig = '*' }     # marks "a push carried apps" for the ADB fallback
            }
            $push = @{ Proto = $proto; Run = $run; Seq = $seq; Full = $full; Fields = $fields; AgeMs = $ageMs
                       Cap = $cap; StoreAppsSig = $newSig; IdMatch = $res.Match; Rtt = $rtt }
            $r = Update-CompanionTelemetryRow -HeadsetId $hid -Push $push
            return @{ Row = $r; Apps = $appCount }
        }
        if (-not $out -or -not $out.Row -or -not $out.Row.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'store failed' } -StatusCode 500
            return
        }
        $kind = 'ok'
        $cfg = Get-CompanionServerConfig -HeadsetId $hid -Hot $hot -RequestFull ([bool]$out.Row.RequestFull) -AppsSig ([string]$out.Row.AppsSig)
        $cfg['apps'] = [int]$out.Apps
        if (Get-Command Sync-HeadsetVoiceWish -ErrorAction SilentlyContinue) {
            $voiceWish = Sync-HeadsetVoiceWish -HeadsetId $hid
            if ($null -ne $voiceWish) { $cfg['voiceEnabled'] = [bool]$voiceWish }
        }
        # The app sends its microphone although nobody listens any more (a stop did not reach it).
        if ($json.PSObject.Properties['micOn'] -and [bool]$json.micOn -and -not (Test-VoiceMicWanted -HeadsetId $hid)) { $cfg['micOff'] = $true }
        Send-JsonResponse -Response $response -Body $cfg
    } catch [System.IO.InvalidDataException] {
        # Read-RequestBody already answered (413 body too large); nothing to send.
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        try { Add-CompanionPushStat -HeadsetId $statId -Kind $kind -Bytes $bytes -HandlerMs $sw.Elapsed.TotalMilliseconds } catch { }
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/usbdeviceinfo  - returns full details of USB-connected ADB device
function Invoke-RouteUsbdeviceinfo {
    # GET /api/usbdeviceinfo
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        # Last snapshot published by VRMonitor, the single USB owner.
        $details = Get-PublishedUsbSnapshot
        $result  = @{ found = $false; ip = ''; brand = ''; model = ''; serialNumber = ''; ssid = ''; expectedSsid = ''; ssidMatch = $false; wifiAdbOpen = $false; apkInstalled = $false; autoEnableInstalled = $false; alreadyRegistered = $false }
        if ($details) {
            $knownNetworks   = Get-WifiNetworks
            $preferredWifi   = $knownNetworks | Where-Object { $_.Preferred } | Select-Object -First 1
            if (-not $preferredWifi) { $preferredWifi = $knownNetworks | Select-Object -First 1 }
            $expectedSsidVal = if ($preferredWifi) { $preferredWifi.SSID } else { '' }
            $rows       = Get-KnownHeadsetsCached
            $alreadyReg = $false
            if ($details.SerialNumber) { $alreadyReg = [bool]($rows | Where-Object { $_.SerialNumber -eq $details.SerialNumber }) }
            if (-not $alreadyReg -and $details.IP) { $alreadyReg = [bool]($rows | Where-Object { $_.IPAddress -eq $details.IP }) }
            $result = @{
                found = $true; ip = $details.IP
                brand = if ($details.PSObject.Properties['Brand']) { $details.Brand } else { '' }
                model = $details.Model
                serialNumber = $details.SerialNumber; ssid = $details.WiFiSSID
                expectedSsid = $expectedSsidVal
                ssidMatch = (Test-SsidMatch -Reported $details.WiFiSSID -Expected $expectedSsidVal)
                wifiAdbOpen = $details.WifiAdbOpen
                apkInstalled = $details.ApkInstalled
                autoEnableInstalled = [bool]($details.PSObject.Properties['AutoEnableInstalled'] -and $details.AutoEnableInstalled)
                ohbInstalled = [bool]($details.PSObject.Properties['OhbInstalled'] -and $details.OhbInstalled)
                alreadyRegistered = $alreadyReg
            }
        }
        $jsonOut   = ConvertTo-Json $result -Compress
        $respBytes = [System.Text.Encoding]::UTF8.GetBytes($jsonOut)
        $response.StatusCode      = 200
        $response.ContentType     = 'application/json; charset=utf-8'
        $response.Headers.Add('Access-Control-Allow-Origin', '*')
        $response.ContentLength64 = $respBytes.Length
        Write-HttpBody -Response $response -Bytes $respBytes
    } catch {
        try {
            $errBytes = [System.Text.Encoding]::UTF8.GetBytes('{"found":false}')
            $response.StatusCode      = 500
            $response.ContentType     = 'application/json; charset=utf-8'
            $response.Headers.Add('Access-Control-Allow-Origin', '*')
            $response.ContentLength64 = $errBytes.Length
            Write-HttpBody -Response $response -Bytes $errBytes
        } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/adb-tools
#
# adb.exe plus its two Windows USB DLLs, zipped, taken from the ADB folder
# THIS server runs. The remote toolbox (VRHM-Headset-Toolbox.exe) does not
# embed adb: it downloads it here on first use, so it can never drift from
# the build this server manages headsets with, and the binary stays small.
function Invoke-RouteAdbTools {
    # GET /api/adb-tools
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        $zipPath = New-AdbToolsPackage
        if (-not $zipPath -or -not (Test-Path -LiteralPath $zipPath)) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'adb tools are not available on this server.' } -StatusCode 404
        } else {
            $zipInfo = Get-Item -LiteralPath $zipPath
            $response.StatusCode      = 200
            $response.ContentType     = 'application/zip'
            $response.AddHeader('Content-Disposition', 'attachment; filename="adb-tools.zip"')
            $response.ContentLength64 = $zipInfo.Length
            Write-HttpBody -Response $response -Path $zipPath
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = $_.Exception.Message } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/adb-wifi-apk/info
#
# What the APK download IS, without downloading it: the package name the
# remote toolbox needs to ask a headset "do you already have this?", plus
# the file name and size. Without it the toolbox would have to download
# ~14 MB just to find out the app is already installed, or hardcode a
# package name that config.apk.adbWirelessActivatorPackageName is free to
# change.
function Invoke-RouteAdbWifiApkInfo {
    # GET /api/adb-wifi-apk/info
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        $apkPresent = [bool]($apkPath -and (Test-Path -LiteralPath $apkPath))
        $payload = @{
            ok          = $true
            available   = $apkPresent
            packageName = $apkPackage
            fileName    = $(if ($apkPresent) { (Get-Item -LiteralPath $apkPath).Name } else { $null })
            sizeBytes   = $(if ($apkPresent) { (Get-Item -LiteralPath $apkPath).Length } else { 0 })
        }
        Send-JsonResponse -Response $response -Body $payload
    } catch {
        Send-JsonResponse -Response $response -Body @{ ok = $false; error = $_.Exception.Message } -StatusCode 500
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/adb-wifi-apk
#
# The WiFi ADB helper APK, streamed from sources\ (the folder and file
# name both come from config.apk.*). The remote toolbox downloads it and
# runs "adb install" itself, so the APK is never embedded in the toolbox
# binary and always matches what this server ships.
function Invoke-RouteAdbWifiApk {
    # GET /api/adb-wifi-apk
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        if (-not $apkPath -or -not (Test-Path -LiteralPath $apkPath)) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'The WiFi ADB APK is not present on this server.' } -StatusCode 404
        } else {
            $apkInfo = Get-Item -LiteralPath $apkPath
            $response.StatusCode      = 200
            $response.ContentType     = 'application/vnd.android.package-archive'
            $response.AddHeader('Content-Disposition', ('attachment; filename="{0}"' -f $apkInfo.Name))
            $response.ContentLength64 = $apkInfo.Length
            Write-HttpBody -Response $response -Path $apkPath
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = $_.Exception.Message } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}
