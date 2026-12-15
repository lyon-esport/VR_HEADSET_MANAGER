####################################
# MEDIAMTX RESTREAM SERVER        #
####################################

# Translations loaded centrally in scripts_init.ps1 into $global:msg
# Requires: scrcpy_launcher.ps1 (Convert-Displayname)


function ConvertTo-RestreamPathName {
    <#
    .SYNOPSIS
    Converts a headset name to a URL-safe mediamtx path identifier.
    Uses the same normalization as scrcpy window titles (spaces -> underscores), then lowercased.
    #>
    param (
        [Parameter(Mandatory=$true)]
        [string]$HeadsetName
    )
    return (Convert-Displayname -displayName $HeadsetName).ToLower()
}


function Write-MediaMtxYml {
    <#
    .SYNOPSIS
    Writes the base mediamtx YAML configuration file.
    Individual headset paths are added at runtime via the mediamtx REST API.
    #>
    param (
        [string]$YmlPath = $global:mediamtxYmlPath
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

    # Build the log file path inside the global log folder.
    # Use forward slashes: mediamtx (Go) handles them on Windows and they are
    # unambiguous in YAML without needing escaping.
    # The YAML is written as UTF-8 without BOM so non-ASCII chars (e.g. accented
    # letters in the path) are preserved correctly. PS5 Set-Content -Encoding UTF8
    # adds a BOM which breaks YAML parsers, so we use .NET directly.
    # The file name is date-stamped like every other log family (log_<date>.txt,
    # webserver_<date>_out.log): this function only runs from Start-MediaMtx, so the
    # stamp is the date the server was started, and Remove-OldLogFiles purges the
    # old ones. Without it mediamtx appends to one file forever (it reached 742 MB).
    $dateStamp       = Get-Date -Format "yyyy-MM-dd"
    $mediamtxLogFile = (Join-Path $global:logFolder "mediamtx_$dateStamp.log").Replace('\', '/')

    # In pipe capture modes the app pushes RTSP into mediamtx from per-headset ffmpeg
    # processes, so the YAML needs an "all_others" path that accepts publishers without
    # an explicit per-path entry. In LocalWindow mode no path is registered at all
    # (no streaming), so the empty hash is enough.
    $captureMode = if ($global:CaptureMode) { $global:CaptureMode } else { 'StreamAndLocalWindow' }
    $pathsBlock  = if ($captureMode -eq 'LocalWindow') { "paths: {}" } else { "paths:`n  all_others:" }

    $yaml = @"
# VR_HEADSET_MANAGER - mediamtx configuration
# Auto-generated: $timestamp - do not edit manually

logLevel: $($global:mediamtxLogLevel)
logDestinations: [stdout, file]
logFile: $mediamtxLogFile

rtsp: true
rtspAddress: :$($global:mediamtxRtspPort)

hls: true
hlsAddress: :$($global:mediamtxHlsPort)

webrtc: true
webrtcAddress: :$($global:mediamtxWebrtcPort)
webrtcICEUDPMuxAddress: :$($global:mediamtxWebrtcPort)

api: true
apiAddress: :$($global:mediamtxApiPort)

moq: false

srt: false

$pathsBlock
"@
    # Write UTF-8 without BOM - required for YAML and to preserve non-ASCII path chars.
    [System.IO.File]::WriteAllText($YmlPath, $yaml, [System.Text.UTF8Encoding]::new($false))
}


function Get-MediaMtxProcess {
    <#
    .SYNOPSIS
    Returns the mediamtx process owned by THIS install, or $null.

    .DESCRIPTION
    Never matches on the process name alone. Order: (1) the PID in data\mediamtx.pid when
    it is alive and its exe path equals the configured mediamtx exe; (2) the first mediamtx
    process whose exe path is under <ScriptPath>\sources\MediaMTX\ (any version folder of
    this install). A process whose Path cannot be read counts as "not ours".
    Example: $p = Get-MediaMtxProcess; if ($p) { Stop-Process -Id $p.Id }
    #>
    $pidFile = Join-Path $global:ScriptPath "data\mediamtx.pid"
    $exe     = $global:mediamtxFilePath
    if ((Test-Path -LiteralPath $pidFile) -and $exe) {
        try {
            $raw = (Get-Content -LiteralPath $pidFile -Raw -Encoding UTF8 -ErrorAction Stop)
            $storedPid = 0
            if ([int]::TryParse(($raw -split '\s+' | Where-Object { $_ } | Select-Object -First 1), [ref]$storedPid) -and $storedPid -gt 0) {
                $p = Get-Process -Id $storedPid -ErrorAction SilentlyContinue
                if ($p -and $p.Path -and ([string]::Equals($p.Path, $exe, [System.StringComparison]::OrdinalIgnoreCase))) {
                    return $p
                }
            }
        } catch { }
    }
    $root = (Join-Path $global:ScriptPath "sources\MediaMTX").TrimEnd('\') + '\'
    foreach ($p in @(Get-Process -Name "mediamtx" -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $p.Path } catch { }
        if ($path -and $path.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $p
        }
    }
    return $null
}


# Waits until the mediamtx owned by this install accepts TCP connections on its API port and,
# in pipe modes, its RTSP port (the port the ffmpeg pushers publish to): one loopback connect per
# port every -PollMs, at most -TimeoutMs. Replaces the fixed 1.5 s / 2 s sleeps of Start-MediaMtx
# and Sync-RestreamPaths (S3-5); a caller proceeds at the cap exactly as after the old sleep.
# Returns early ($false) when -Process exited. Returns $true when every port answered. Never throws.
function Wait-MediaMtxReady {
    param(
        [System.Diagnostics.Process]$Process = $null,
        [int]$TimeoutMs = 1500,
        [int]$PollMs = 100
    )
    $ports = @()
    foreach ($p in @($global:mediamtxApiPort, $global:mediamtxRtspPort)) {
        $n = 0
        if ($p -and [int]::TryParse([string]$p, [ref]$n) -and $n -gt 0 -and $n -le 65535) { $ports += $n }
    }
    if ($global:CaptureMode -eq 'LocalWindow' -and $ports.Count -gt 1) { $ports = @($ports[0]) }
    if ($ports.Count -eq 0) { return $false }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $pending = New-Object System.Collections.ArrayList
    foreach ($p in $ports) { [void]$pending.Add($p) }
    while ($true) {
        foreach ($p in @($pending)) {
            $client = $null
            try {
                $client = New-Object System.Net.Sockets.TcpClient
                $ar = $client.BeginConnect('127.0.0.1', $p, $null, $null)
                if ($ar.AsyncWaitHandle.WaitOne(50) -and $client.Connected) { [void]$pending.Remove($p) }
            } catch {
            } finally {
                if ($client) { try { $client.Close() } catch { } }
            }
        }
        if ($pending.Count -eq 0) { return $true }
        if ($Process) { try { if ($Process.HasExited) { return $false } } catch { } }
        if ($sw.ElapsedMilliseconds -ge $TimeoutMs) { return $false }
        Start-Sleep -Milliseconds $PollMs
    }
}


function Start-MediaMtx {
    <#
    .SYNOPSIS
    Starts the mediamtx restream server in the background if not already running.

    .DESCRIPTION
    Generates a fresh base YAML config then launches mediamtx.exe as a detached hidden
    background process. Safe to call multiple times - returns immediately if mediamtx
    is already running or if restream is disabled in config (mediamtx.enabled = false).
    #>
    if (-not $global:mediamtxEnabled) {
        Write-Log $msg.MediaMtxNotEnabled -Level DEBUG
        return
    }
    if (-not (Test-Path -LiteralPath $global:mediamtxFilePath)) {
        Write-Log ($msg.MediaMtxNotFound -f $global:mediamtxFilePath) -Level ERROR
        return
    }
    $mediamtxPidFile = Join-Path $global:ScriptPath "data\mediamtx.pid"
    $running = Get-MediaMtxProcess
    if ($running) {
        Write-Log ($msg.MediaMtxAlreadyRunning -f $running.Id) -Level DEBUG
        # Refresh stale PID file (e.g. crash + restart by user): exactly one PID
        try { Write-FileWithoutBom -Path $mediamtxPidFile -Content ([string]$running.Id) } catch { }
        return
    }
    Write-Log $msg.MediaMtxStarting -Level INFO
    try {
        Unblock-File -LiteralPath $global:mediamtxFilePath -ErrorAction SilentlyContinue
        Write-MediaMtxYml
        $proc = Start-Process -FilePath $global:mediamtxFilePath `
                              -ArgumentList "`"$($global:mediamtxYmlPath)`"" `
                              -WorkingDirectory $global:mediamtxFolder `
                              -WindowStyle Hidden `
                              -PassThru `
                              -ErrorAction Stop
        # Give mediamtx time to bind its ports: poll them (S3-5) instead of a fixed 1.5 s, same cap.
        $mtxWait = [System.Diagnostics.Stopwatch]::StartNew()
        $mtxReady = Wait-MediaMtxReady -Process $proc -TimeoutMs 1500
        Write-Log ("Start-MediaMtx: ports ready={0} after {1} ms" -f $mtxReady, $mtxWait.ElapsedMilliseconds) -Level DEBUG
        try { Write-FileWithoutBom -Path $mediamtxPidFile -Content ([string]$proc.Id) } catch { }
        Write-Log ($msg.MediaMtxStarted -f $proc.Id) -Level SUCCESS
    }
    catch {
        Write-Log ($msg.MediaMtxStartFailed -f $_) -Level ERROR
    }
}


function Stop-MediaMtx {
    <#
    .SYNOPSIS
    Stops the mediamtx process if it is running.
    #>
    try {
        $stopped = $false
        for ($i = 0; $i -lt 3; $i++) {
            $proc = Get-MediaMtxProcess
            if (-not $proc) { break }
            Stop-Process -Id $proc.Id -Force -ErrorAction Stop
            $proc.WaitForExit(3000) | Out-Null
            $stopped = $true
        }
        if ($stopped) {
            Write-Log $msg.MediaMtxStopped -Level INFO
        }
    }
    catch {
        Write-Log ($msg.MediaMtxStopFailed -f $_) -Level ERROR
    }
    finally {
        $mediamtxPidFile = Join-Path $global:ScriptPath "data\mediamtx.pid"
        if (Test-Path -LiteralPath $mediamtxPidFile) {
            Remove-Item -LiteralPath $mediamtxPidFile -Force -ErrorAction SilentlyContinue
        }
    }
}


function Add-RestreamPath {
    <#
    .SYNOPSIS
    Registers a mediamtx path for one headset via the mediamtx REST API.

    .DESCRIPTION
    In pipe modes (StreamOnly / StreamAndLocalWindow), start-screenCopy publishes
    the stream directly via ffmpeg -c copy. We only need mediamtx to accept the
    publisher on this path - an empty config body is enough.
    In LocalWindow mode, no streaming pipeline exists and this function exits early.

    .PARAMETER HeadsetName
    Headset name as stored in known_headsets.csv.

    .PARAMETER HeadsetIP
    IP address of the headset (used for logging only).
    #>
    param (
        [Parameter(Mandatory=$true)]
        [string]$HeadsetName,
        [Parameter(Mandatory=$true)]
        [string]$HeadsetIP
    )

    $captureMode = if ($global:CaptureMode) { $global:CaptureMode } else { 'StreamAndLocalWindow' }

    # LocalWindow mode: scrcpy window only, no streaming pipeline at all.
    if ($captureMode -eq 'LocalWindow') {
        Write-Log ("Add-RestreamPath: skipped for {0} (mode LocalWindow)" -f $HeadsetName) -Level DEBUG
        return
    }

    $pathName = ConvertTo-RestreamPathName -HeadsetName $HeadsetName
    $rtspUrl  = "rtsp://127.0.0.1:$($global:mediamtxRtspPort)/$pathName"
    # Pipe modes: start-screenCopy publishes the stream directly via ffmpeg -c copy.
    # We only need mediamtx to accept the publisher on this path - empty config is enough.
    $body = "{}"

    $apiUrl = "http://localhost:$($global:mediamtxApiPort)/v3/config/paths/add/$pathName"
    try {
        # Send as explicit UTF-8 bytes: PowerShell 5 Invoke-RestMethod defaults to
        # Windows-1252 for string bodies, which corrupts non-ASCII chars (e.g. accented
        # letters in the file path). Encoding the body manually guarantees correct UTF-8.
        $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($body)
        $null = Invoke-RestMethod -Uri $apiUrl -Method Post `
                                  -Body $bodyBytes -ContentType "application/json" `
                                  -ErrorAction Stop
        Write-Log ($msg.MediaMtxPathAdded -f $HeadsetName, $rtspUrl) -Level INFO
    }
    catch {
        Write-Log ($msg.MediaMtxPathSyncFailed -f $HeadsetName, $_) -Level WARNING
    }
}


function Remove-RestreamPath {
    <#
    .SYNOPSIS
    Removes a mediamtx path via the REST API.
    #>
    param (
        [Parameter(Mandatory=$true)]
        [string]$PathName
    )
    $apiUrl = "http://localhost:$($global:mediamtxApiPort)/v3/config/paths/delete/$PathName"
    try {
        $null = Invoke-RestMethod -Uri $apiUrl -Method Delete -ErrorAction Stop
        Write-Log ($msg.MediaMtxPathRemoved -f $PathName) -Level INFO
    }
    catch {
        Write-Log ($msg.MediaMtxPathSyncFailed -f $PathName, $_) -Level WARNING
    }
}


function Sync-RestreamPaths {
    <#
    .SYNOPSIS
    Synchronises mediamtx stream paths with the current known headsets list.

    .DESCRIPTION
    Called from the VRMonitor background job on every monitoring cycle.
    - Ensures mediamtx is running; starts it if not.
    - Queries the mediamtx REST API for currently configured paths.
    - Adds a runOnDemand path for each known headset that does not already have one.
    Stale paths for removed headsets are left in place by default (they fail silently
    when a viewer connects and the scrcpy window no longer exists). Uncomment the
    removal block below to enable automatic cleanup.
    #>
    if (-not $global:mediamtxEnabled) { return }

    # Ensure mediamtx is running
    if (-not (Get-MediaMtxProcess)) {
        Start-MediaMtx
        # Was a fixed 2 s on top of Start-MediaMtx's own wait: poll the ports, same cap (S3-5).
        [void](Wait-MediaMtxReady -Process (Get-MediaMtxProcess) -TimeoutMs 2000)
    }

    # Verify the REST API is responsive before attempting path sync
    $apiBase = "http://localhost:$($global:mediamtxApiPort)"
    try {
        $null = Invoke-RestMethod -Uri "$apiBase/v3/config/global/get" `
                                  -Method Get -ErrorAction Stop -TimeoutSec 3
    }
    catch {
        Write-Log ($msg.MediaMtxApiNotReachable -f $apiBase) -Level WARNING
        return
    }

    # Retrieve currently configured paths
    $currentPaths = @()
    try {
        $resp = Invoke-RestMethod -Uri "$apiBase/v3/config/paths/list" -Method Get -ErrorAction Stop
        $currentPaths = $resp.items | ForEach-Object { $_.name }
    }
    catch { }

    $headsets = @(Get-KnownHeadsets)
    if ($headsets.Count -eq 0) { return }

    # Add a path for every headset not yet registered in mediamtx
    foreach ($headset in $headsets) {
        $pathName = ConvertTo-RestreamPathName -HeadsetName $headset.Name
        if ($pathName -notin $currentPaths) {
            Add-RestreamPath -HeadsetName $headset.Name -HeadsetIP $headset.IPAddress
        }
    }

    # Remove paths for headsets that no longer exist in the known headsets list.
    # Never remove what this sync does not own: the YAML's catch-all ('all_others', or any
    # '~regex' path) and the recording preview paths (playback_<token>, ADR-0029), which
    # recordings_playback.ps1 adds and removes itself, and the push-to-talk audio paths (ptt/*, mic/*, voice_ptt.ps1). Deleting 'all_others' here made every
    # path that is not a headset name refused with "path is not configured".
    $expectedPaths = $headsets | ForEach-Object { ConvertTo-RestreamPathName -HeadsetName $_.Name }
    foreach ($path in $currentPaths) {
        if ($path -eq 'all_others' -or $path -eq 'all' -or $path -like '~*' -or $path -like 'playback_*' -or $path -like 'ptt/*' -or $path -like 'mic/*') { continue }
        if ($path -notin $expectedPaths) { Remove-RestreamPath -PathName $path }
    }
}


function Get-MediaMtxClientCount {
    <#
    .SYNOPSIS
    GET /v3/paths/list against the mediamtx HTTP API and sum readers across paths.

    .DESCRIPTION
    Returns the total active reader count, or 0 if mediamtx is disabled, the API
    is unreachable, or the response cannot be parsed.
    #>
    if (-not $global:mediamtxEnabled) { return 0 }
    $port = $global:mediamtxApiPort
    if (-not $port) { return 0 }
    $url = "http://localhost:$port/v3/paths/list"
    try {
        $resp = Invoke-RestMethod -Uri $url -Method GET -TimeoutSec 2 -ErrorAction Stop
    } catch {
        return 0
    }
    $count = 0
    if ($resp -and $resp.items) {
        foreach ($p in $resp.items) {
            if ($p.readers) { $count += @($p.readers).Count }
        }
    }
    return [int]$count
}


function Get-MediaMtxPathStates {
    <#
    .SYNOPSIS
    Publisher state of every mediamtx path from ONE GET /v3/paths/list: a hashtable
    path name -> @{ Ready; Source }, or $null when mediamtx is disabled or its API does not
    answer.

    .DESCRIPTION
    Read once per VRMonitor slow tick by the pipeline health check (Get-HeadsetPipelineFaults).
    $null means "unknown": the caller skips its publisher check for that tick instead of
    treating every path as missing. A response without an 'items' list is unknown too.
    Ready is the path's 'available' flag (mediamtx 1.20) or the older 'ready' one. Source is
    the publisher type ('rtspSession' for an ffmpeg push), '' when the path has no publisher.
    A path configured through the API but not published is listed with Ready = $false; a path
    of the 'all_others' catch-all disappears with its publisher.
    Sent with HttpWebRequest rather than Invoke-RestMethod: the timeout is in milliseconds
    (Invoke-RestMethod only takes whole seconds) and proxy detection is skipped. Never throws.

    .EXAMPLE
    $states = Get-MediaMtxPathStates
    if ($states -and $states['q3_red'] -and $states['q3_red'].Ready) { 'publishing' }
    #>
    param(
        [int]$TimeoutMs = 1500,
        # 0 = the configured mediamtx API port.
        [int]$ApiPort = 0
    )
    if (-not $global:mediamtxEnabled) { return $null }
    $port = if ($ApiPort -gt 0) { $ApiPort } else { [int]$global:mediamtxApiPort }
    if ($port -le 0) { return $null }
    $resp = $null
    $doc  = $null
    try {
        $req = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$port/v3/paths/list")
        $req.Method           = 'GET'
        $req.Timeout          = $TimeoutMs
        $req.ReadWriteTimeout = $TimeoutMs
        $req.Proxy            = $null
        $req.KeepAlive        = $false
        $resp   = $req.GetResponse()
        $reader = [System.IO.StreamReader]::new($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        try { $body = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $doc = $body | ConvertFrom-Json
    } catch {
        return $null
    } finally {
        if ($resp) { try { $resp.Close() } catch { } }
    }
    if (-not $doc -or -not ($doc.PSObject.Properties.Name -contains 'items')) { return $null }
    $states = @{}
    foreach ($item in @($doc.items)) {
        if (-not $item -or -not $item.name) { continue }
        $source = ''
        if ($item.source -and $item.source.type) { $source = [string]$item.source.type }
        # Readers / ReadyTime: used by the external stream list (Get-ExternalStreams).
        $readyTime = ''
        if ($item.PSObject.Properties.Name -contains 'availableTime' -and $item.availableTime) { $readyTime = [string]$item.availableTime }
        elseif ($item.PSObject.Properties.Name -contains 'readyTime' -and $item.readyTime) { $readyTime = [string]$item.readyTime }
        $readers = 0
        if ($item.PSObject.Properties.Name -contains 'readers' -and $item.readers) { $readers = @($item.readers).Count }
        $states[[string]$item.name] = @{
            Ready     = ([bool]$item.available -or [bool]$item.ready)
            Source    = $source
            Readers   = [int]$readers
            ReadyTime = $readyTime
        }
    }
    return $states
}


function Test-ExternalStreamName {
    <#
    .SYNOPSIS
    $true when a text is an acceptable external stream name (a mediamtx path a remote OBS
    publishes to over WHIP): letters, digits and _ . ~ - only, 1 to 64 characters.
    .EXAMPLE
    Test-ExternalStreamName -Name 'obs_stage'    # -> $true
    #>
    param([string]$Name)
    if ([string]::IsNullOrEmpty($Name)) { return $false }
    return ($Name -cmatch '^[A-Za-z0-9_.~-]{1,64}$')
}


function Get-ExternalStreamAvailability {
    <#
    .SYNOPSIS
    Whether this server can receive an external stream (OBS over WHIP) right now:
    @{ Available; Reason }. Reason is '' when available, else 'disabled' (mediamtx off),
    'localwindow' (capture mode LocalWindow: mediamtx has no catch-all path, so WHIP is
    refused) or 'down' (the mediamtx API does not answer). Pass -PathStates when a
    Get-MediaMtxPathStates result is already at hand. Never throws.
    .EXAMPLE
    (Get-ExternalStreamAvailability).Reason
    #>
    param(
        [object]$PathStates = $null,
        [switch]$HavePathStates
    )
    if (-not $global:mediamtxEnabled) { return @{ Available = $false; Reason = 'disabled' } }
    if ($global:CaptureMode -eq 'LocalWindow') { return @{ Available = $false; Reason = 'localwindow' } }
    $states = $PathStates
    if (-not $HavePathStates) { $states = Get-MediaMtxPathStates }
    if ($null -eq $states) { return @{ Available = $false; Reason = 'down' } }
    return @{ Available = $true; Reason = '' }
}


function Get-ExternalStreams {
    <#
    .SYNOPSIS
    The RUNNING external streams: mediamtx paths published by something other than VRHM
    (typically OBS over WHIP), as @(@{ Name; Source; Readers; ReadyTime }), sorted by name.

    .DESCRIPTION
    A path is external when it is ready and its name is not a headset stream name
    (ConvertTo-RestreamPathName of a registered headset), not a recording preview
    (playback_*) and not a catch-all entry (all, all_others, ~...). Reads ONE
    Get-MediaMtxPathStates unless -PathStates is given. @() when mediamtx is down or
    nothing external is published. Never throws. Wrap the call in @().

    .EXAMPLE
    @(Get-ExternalStreams) | ForEach-Object { $_.Name }
    #>
    param(
        [object]$PathStates = $null,
        [object[]]$KnownHeadsets = $null
    )
    try {
        $states = $PathStates
        if ($null -eq $states) { $states = Get-MediaMtxPathStates }
        if ($null -eq $states) { return @() }

        $headsetPaths = @{}
        $rows = $KnownHeadsets
        if ($null -eq $rows -and (Get-Command Get-KnownHeadsets -ErrorAction SilentlyContinue)) {
            $rows = @(Get-KnownHeadsets)
        }
        foreach ($h in @($rows)) {
            if (-not $h -or -not $h.Name) { continue }
            try { $headsetPaths[(ConvertTo-RestreamPathName -HeadsetName ([string]$h.Name))] = $true } catch { }
        }

        $list = New-Object System.Collections.Generic.List[object]
        foreach ($name in @($states.Keys)) {
            $n = [string]$name
            if ($headsetPaths.ContainsKey($n.ToLower())) { continue }
            if ($n -like 'playback_*' -or $n -like 'ptt/*' -or $n -like 'mic/*' -or $n -eq 'all' -or $n -eq 'all_others' -or $n.StartsWith('~')) { continue }
            $s = $states[$name]
            if (-not $s -or -not $s.Ready) { continue }
            $list.Add(@{
                Name      = $n
                Source    = [string]$s.Source
                Readers   = [int]$s.Readers
                ReadyTime = [string]$s.ReadyTime
            })
        }
        $sorted = @($list | Sort-Object { $_.Name })
        return $sorted
    } catch {
        return @()
    }
}


function Get-ExternalStreamUrls {
    <#
    .SYNOPSIS
    The URLs of one external stream: @{ Whip; Whep; Rtsp; Hls; Player }. Whip is where OBS
    publishes (Settings > Stream > Service WHIP), Whep the browser playback endpoint, Player
    the VRHM page that plays it full screen (what a kiosk is pushed to). -HostName is the
    address viewers use; default = this server's LAN address (Get-ServerLanUrl), else
    localhost. $null for an invalid name. Never throws.
    .EXAMPLE
    (Get-ExternalStreamUrls -Name 'obs_stage').Whip   # -> http://192.168.1.37:8889/obs_stage/whip
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$HostName = ''
    )
    if (-not (Test-ExternalStreamName -Name $Name)) { return $null }
    $h = $HostName
    if ([string]::IsNullOrWhiteSpace($h)) {
        $lan = $null
        try { if (Get-Command Get-ServerLanUrl -ErrorAction SilentlyContinue) { $lan = Get-ServerLanUrl } } catch { }
        if ($lan) { try { $h = ([Uri]$lan).Host } catch { $h = '' } }
        if ([string]::IsNullOrWhiteSpace($h)) { $h = 'localhost' }
    }
    $enc = [Uri]::EscapeDataString($Name)
    return @{
        Whip   = "http://${h}:$($global:mediamtxWebrtcPort)/$Name/whip"
        Whep   = "http://${h}:$($global:mediamtxWebrtcPort)/$Name/whep"
        Rtsp   = "rtsp://${h}:$($global:mediamtxRtspPort)/$Name"
        Hls    = "http://${h}:$($global:mediamtxHlsPort)/$Name/index.m3u8"
        Player = "http://${h}:$($global:WebServer_port)/stream_player.html?path=$enc"
    }
}


function Get-RestreamUrl {
    <#
    .SYNOPSIS
    Returns the URL a remote viewer should use to watch a headset restream.

    .DESCRIPTION
    Use rtsp:// for VLC or OBS. Use hls (http://...m3u8) for browser playback.
    Replace YOUR_PC_IP with the actual IP of this machine on the local network,
    or pass it via the -LocalIP parameter.

    .PARAMETER HeadsetName
    Headset name as stored in known_headsets.csv.

    .PARAMETER Protocol
    Output protocol: rtsp (default), hls, or webrtc.

    .PARAMETER LocalIP
    IP address of this PC on the LAN. Defaults to a placeholder.

    .EXAMPLE
    Get-RestreamUrl -HeadsetName "Quest 3 Manu" -Protocol rtsp -LocalIP "192.168.1.10"
    # -> rtsp://192.168.1.10:8554/quest_3_manu
    #>
    param (
        [Parameter(Mandatory=$true)]
        [string]$HeadsetName,
        [ValidateSet("rtsp","hls","webrtc")]
        [string]$Protocol = "rtsp",
        [string]$LocalIP = "YOUR_PC_IP"
    )
    $pathName = ConvertTo-RestreamPathName -HeadsetName $HeadsetName
    switch ($Protocol) {
        "rtsp"   { return "rtsp://${LocalIP}:$($global:mediamtxRtspPort)/$pathName" }
        "hls"    { return "http://${LocalIP}:$($global:mediamtxHlsPort)/$pathName/index.m3u8" }
        "webrtc" { return "http://${LocalIP}:$($global:mediamtxWebrtcPort)/$pathName" }
    }
}
