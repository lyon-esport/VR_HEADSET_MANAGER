# VR Headset Manager - web routes: system (S9-3).
#
# Route handlers for the application itself: shutdown/restart (app, host, web server), the site-wide
# power order (/api/power), version, app info and logs.
# Dot-sourced by ..\web_routes.ps1 on both lanes (accept loop and slow-lane worker, ADR-0019);
# functions only. Each handler is reached through $script:RouteTable / $script:RoutePrefixes
# in web_routes.ps1, owns $response.Close() and leaves with `return`, never `continue`.
# The lane of a route is decided in web_routes.ps1 ($script:SlowRoutes / $script:PriorityRoutes),
# not here: moving a handler between files never changes its lane.

# Delivers 'restart' / 'shutdown' / 'host-shutdown' / 'host-restart' to the main console process.
# First choice: the request file data\app_command.flag, picked up by the console input loop within
# about a second (no dependency on the console host). When nothing consumed it within 8 s (the
# console is inside a sub-menu), the request is withdrawn and the old way is used: each line of
# -InjectText typed into the console with WriteConsoleInput, in order. Returns $true when one of
# the two was delivered. Never throws.
# Example: Send-AppCommandToMain -Command 'restart' -MainPid 1234 -InjectText '00'
# Example: Send-AppCommandToMain -Command 'host-shutdown' -MainPid 1234 -InjectText @('000', 'YES')
function Send-AppCommandToMain {
    param([string]$Command, [uint32]$MainPid, [string[]]$InjectText)
    try {
        if (Set-AppCommandRequest -Command $Command) {
            $start = Get-Date
            $checked = $false
            while (((Get-Date) - $start).TotalSeconds -lt 8) {
                if (-not (Test-AppCommandPending)) { Write-RestartTrace -Step "web: '$Command' consumed by the console loop"; return $true }
                if (-not $checked -and ((Get-Date) - $start).TotalSeconds -ge 2) {
                    # A text selection in the console window pauses main.ps1: end it.
                    $checked = $true
                    if ([VrmConsoleInput]::CancelSelection($MainPid)) { Write-RestartTrace -Step 'web: the console was paused by a text selection, selection ended' }
                }
                Start-Sleep -Milliseconds 100
            }
            Get-AppCommandRequest | Out-Null
        }
        Write-RestartTrace -Step ("web: '{0}' not consumed in 8 s, injecting '{1}' into the console" -f $Command, ($InjectText -join "' + '"))
        $sent = $true
        foreach ($text in @($InjectText)) { if (-not [VrmConsoleInput]::InjectKeys($MainPid, $text, $true)) { $sent = $false } }
        return $sent
    } catch { return $false }
}

# API: POST /api/app-shutdown
# Injects '0' + Enter into the main process console input so Show-MainMenu triggers Invoke-AppShutdown.
function Invoke-RouteAppShutdown {
    # POST /api/app-shutdown
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        $mainProcs = @(Get-MainProcessList)
        if ($mainProcs.Count -eq 0) { throw 'Main process not found' }
        if ($mainProcs.Count -gt 1) { Write-Log "app-shutdown: multiple main.ps1 processes found ($($mainProcs.Count)), using first" -Level WARNING }
        $mainPid = [uint32]$mainProcs[0].ProcessId
        if (-not (Send-AppCommandToMain -Command 'shutdown' -MainPid $mainPid -InjectText '0')) { throw "Could not reach main.ps1 (PID $mainPid)" }
        Send-JsonResponse -Response $response -Raw '{"ok":true}'
    } catch {
        try { Send-JsonResponse -Response $response -Raw '{"ok":false,"error":"server error"}' -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/app-restart
# Injects '00' + Enter into the main process console input so Show-MainMenu
# triggers the '00' case (relaunch main.ps1, then Invoke-AppShutdown on the old instance).
function Invoke-RouteAppRestart {
    # POST /api/app-restart
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        $mainProcs = @(Get-MainProcessList)
        if ($mainProcs.Count -eq 0) { throw 'Main process not found' }
        if ($mainProcs.Count -gt 1) { Write-Log "app-restart: multiple main.ps1 processes found ($($mainProcs.Count)), using first" -Level WARNING }
        $mainPid = [uint32]$mainProcs[0].ProcessId
        Write-RestartTrace -Step "web app-restart: asking main.ps1 (PID $mainPid) to restart"
        $sent = Send-AppCommandToMain -Command 'restart' -MainPid $mainPid -InjectText '00'
        Write-RestartTrace -Step "web app-restart: request delivered = $sent"
        if (-not $sent) { throw "Could not reach main.ps1 (PID $mainPid)" }
        Write-Log "app-restart: '00' injected into main.ps1 console (PID $mainPid)" -Level INFO
        Send-JsonResponse -Response $response -Raw '{"ok":true}'
    } catch {
        Write-Log ("app-restart failed: " + $_.Exception.Message) -Level ERROR
        try { Send-JsonResponse -Response $response -Raw '{"ok":false,"error":"server error"}' -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/host-shutdown
# Asks the main process to run the console's '000' case: schedule shutdown.exe on the host PC,
# then Invoke-AppShutdown. Delivered like /api/app-restart (data\app_command.flag 'host-shutdown',
# else '000' + 'YES' typed into the console, the YES answering that case's own prompt). The
# browser-side modal already collected an explicit, dedicated confirmation before calling this
# endpoint. Guarded by the X-VRHM-Action: power header (web_routes.ps1, $script:PowerGuardedRoutes).
function Invoke-RouteHostShutdown {
    # POST /api/host-shutdown
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        $mainProcs = @(Get-MainProcessList)
        if ($mainProcs.Count -eq 0) { throw 'Main process not found' }
        if ($mainProcs.Count -gt 1) { Write-Log "host-shutdown: multiple main.ps1 processes found ($($mainProcs.Count)), using first" -Level WARNING }
        $mainPid = [uint32]$mainProcs[0].ProcessId
        Write-Log "host-shutdown: requested via web API" -Level WARNING
        if (-not (Send-AppCommandToMain -Command 'host-shutdown' -MainPid $mainPid -InjectText @('000', 'YES'))) { throw "Could not reach main.ps1 (PID $mainPid)" }
        Send-JsonResponse -Response $response -Raw '{"ok":true}'
    } catch {
        try { Send-JsonResponse -Response $response -Raw '{"ok":false,"error":"server error"}' -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/power   (header X-VRHM-Action: power, checked by the dispatcher in web_routes.ps1)
# One call for every power order of the site:
#   {"action":"restart"|"shutdown", "headsets":"all"|[names or IDs], "kiosks":"all"|[IDs],
#    "app":bool, "host":bool, "confirm":"YES", "dryRun":bool}
# Headsets and kiosks are ordered at the same time (Invoke-SitePowerAction). When the app or the
# host goes down too, the kiosk agents get up to 15 s to collect their order first, the answer is
# sent, and only then is the app / host step handed to the console process (Send-AppCommandToMain:
# 'restart' / 'shutdown', or 'host-restart' / 'host-shutdown' = shutdown.exe in 30 s + app stop).
# host needs "confirm":"YES". dryRun answers what would be done and touches nothing.
# 400 {ok:false,error} on a bad order. 200 {ok:true, action, dryRun, headsets:[{name,id,ok,error}],
# kiosks:[{id,name,ok,method,delivered,error}], unknownHeadsets, unknownKiosks, app, host} where
# app / host are '' or the action applied.
function Invoke-RoutePower {
    # POST /api/power
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $appStep  = $null

    try {
        $bodyStr = Read-RequestBody -Request $request -Response $response -MaxBytes 65536
        $parsedBody = $null
        try { if ($bodyStr) { $parsedBody = $bodyStr | ConvertFrom-Json } } catch { }
        $order = ConvertTo-PowerOrder -Body $parsedBody
        if (-not $order.Ok) {
            Send-JsonResponse -Response $response -StatusCode 400 -NoCors -Body @{ ok = $false; error = $order.Error }
            return
        }
        $targets = Get-PowerTargetList -Headsets $order.Headsets -Kiosks $order.Kiosks
        $hostStep = if ($order.Host) { $order.Action } else { '' }
        $appOnly  = if ($order.App -and -not $order.Host) { $order.Action } else { '' }
        $body = [ordered]@{
            ok = $true; action = $order.Action; dryRun = [bool]$order.DryRun
            headsets = @(); kiosks = @()
            unknownHeadsets = @($targets.UnknownHeadsets); unknownKiosks = @($targets.UnknownKiosks)
            app = $(if ($order.App) { $order.Action } else { '' }); host = $hostStep
        }
        Write-Log ("power: {0} headsets={1} kiosks={2} app={3} host={4} dryRun={5}" -f $order.Action, @($targets.Headsets).Count, @($targets.Kiosks).Count, $order.App, $order.Host, $order.DryRun) -Level $(if ($order.DryRun) { 'INFO' } else { 'WARNING' })
        if ($order.DryRun) {
            $body.headsets = @($targets.Headsets | ForEach-Object { [ordered]@{ name = ($_.Name -replace ' ', '_'); id = $_.ID; ok = $true; error = '' } })
            $body.kiosks   = @($targets.Kiosks | ForEach-Object { [ordered]@{ id = [int]$_.ID; name = [string]$_.Name; ok = $true; method = ''; delivered = $false; error = '' } })
        } else {
            $power = Invoke-SitePowerAction -Action $order.Action -Headsets @($targets.Headsets) -Kiosks @($targets.Kiosks) -WaitKiosks:([bool]$order.App) -adb $adbPath -AdbPort $adbPort -Source 'api-power'
            $body.headsets = @($power.Headsets)
            $body.kiosks   = @($power.Kiosks)
            if ($hostStep) {
                $appStep = if ($hostStep -eq 'restart') { @{ Command = 'host-restart'; Inject = @('000', 'REBOOT') } } else { @{ Command = 'host-shutdown'; Inject = @('000', 'YES') } }
            } elseif ($appOnly) {
                $appStep = if ($appOnly -eq 'restart') { @{ Command = 'restart'; Inject = @('00') } } else { @{ Command = 'shutdown'; Inject = @('0') } }
            }
        }
        Send-JsonResponse -Response $response -NoCors -Depth 4 -Body $body
    } catch {
        $appStep = $null
        if ($_.Exception.Message -ne 'BODY_TOO_LARGE') {
            Write-Log ("power failed: " + $_.Exception.Message) -Level ERROR
            try { Send-JsonResponse -Response $response -StatusCode 500 -NoCors -Body @{ ok = $false; error = 'server error' } } catch {}
        }
    } finally {
        Close-HttpResponse -Response $response
        # App / host step AFTER the answer is flushed, so the caller gets the JSON before the
        # web server begins its own teardown.
        if ($appStep) {
            try {
                $mainProc = @(Get-MainProcessList) | Select-Object -First 1
                if (-not $mainProc) { throw 'Main process not found' }
                $sent = Send-AppCommandToMain -Command $appStep.Command -MainPid ([uint32]$mainProc.ProcessId) -InjectText $appStep.Inject
                Write-RestartTrace -Step ("web power: '{0}' delivered = {1}" -f $appStep.Command, $sent)
                if (-not $sent) { Write-Log ("power: could not hand '{0}' to main.ps1" -f $appStep.Command) -Level ERROR }
            } catch { Write-Log ("power: " + $_.Exception.Message) -Level ERROR }
        }
    }
    return
}

# API: POST /api/restartwebserver
# Sends a success response then kills this server process after a short delay.
# Does NOT relaunch itself: Start-VRMonitor's watchdog already calls Start-WebServer
# on every slow-path tick (modules/headsets_monitoring.ps1) and detects/relaunches a
# dead server through its own single, already-guarded code path (the same mechanism
# that makes the server come back after a main-menu reload). Having this endpoint also
# relaunch directly used to race that watchdog: both sides could see the pid file as
# dead at the same time and each spawn a competing process, and the loser's
# HttpListener.Start() would fail while deleting the pid file behind the winner,
# causing the watchdog to spawn yet another competitor in a loop that never settled.
# Killing only, and letting the watchdog be the sole relauncher, removes that race.
function Invoke-RouteRestartwebserver {
    # POST /api/restartwebserver
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        Send-JsonResponse -Response $response -Raw '{"ok":true}'
        Close-HttpResponse -Response $response

        # The killer also releases data\webserver.pid once the process is gone:
        # Stop-Process -Force skips our finally block, so nobody else would.
        # A stale lock is no longer fatal (Start-WebServer identity-checks it),
        # but clearing it lets the watchdog relaunch on its very next tick
        # without logging a stale-PID warning.
        $killCmd = "Start-Sleep -Milliseconds 800; " +
                   "Stop-Process -Id $PID -Force -ErrorAction SilentlyContinue"
        if ($PidFile) {
            $killCmd += "; Start-Sleep -Milliseconds 200; " +
                        "if (-not (Get-Process -Id $PID -ErrorAction SilentlyContinue)) { " +
                        "Remove-Item -LiteralPath '$PidFile' -Force -ErrorAction SilentlyContinue }"
        }
        Start-Process powershell.exe -ArgumentList @(
            '-NoProfile', '-Command', $killCmd
        ) -WindowStyle Hidden
        return
    } catch {
        try { $response.Close() } catch {}
    }
    return
}

# API: GET /api/logs/sources - every log file in the log folder, classified by
# family (main program / mediamtx / web server / scrcpy / ffmpeg push / kiosk).
# Feeds the log-type and log-file dropdowns on help.html. Sorted by family, then
# newest first, so the first entry of a type is the one to select by default.
function Invoke-RouteLogsSources {
    # GET /api/logs/sources
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        $sourceRows = @(Get-LogSources | ForEach-Object {
            @{
                id        = $_.Id
                type      = $_.Type
                typeLabel = $_.TypeLabel
                label     = $_.Label
                size      = $_.SizeBytes
                lastWrite = $_.LastWrite
            }
        })
        Send-JsonResponse -Response $response -Body @{ ok = $true; sources = $sourceRows }
    } catch {
        Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/logs?file=<name>&n=200
# Returns the last N lines of one log file as a bare JSON array (the shape
# help.html and the non-regression suite already expect).
# 'file' is a source id from /api/logs/sources; without it the newest main
# program log is served, which is the original file-less behaviour.
# Get-LogTail reads from the END of the file - the log folder holds files of
# hundreds of MB and this request loop is single-threaded.
function Invoke-RouteLogs {
    # GET /api/logs
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response

    try {
        $logQuery = [System.Web.HttpUtility]::ParseQueryString($request.Url.Query)
        $qn       = $logQuery['n']
        $maxLines = if ($qn -and $qn -match '^\d+$') { [int]$qn } else { 200 }
        if ($maxLines -gt 2000) { $maxLines = 2000 }

        $logSources = @(Get-LogSources)
        $logSource  = $null
        $qFile      = $logQuery['file']
        if ($qFile) {
            # Only ids the enumerator itself produced are accepted, so an
            # arbitrary path can never reach Get-LogTail.
            $logSource = $(@($logSources).Where({ $_.Id -eq $qFile }, 'First'))
        }
        if (-not $logSource) {
            $logSource = $(@($logSources).Where({ $_.Type -eq 'main' }, 'First'))
        }

        # NOT '$lines = if (...) { @(...) }': an if-block unrolls its output, so a
        # single-line result would arrive as a bare string and $lines[0] would be
        # its first character. Assign the wrapped call directly.
        $lines = @()
        if ($logSource) {
            $lines = @(Get-LogTail -Name $logSource.Id -MaxLines $maxLines -Encoding $logSource.Encoding)
        }

        # ConvertTo-Json emits a bare string for a one-element array, and
        # help.html requires Array.isArray - so wrap that case by hand.
        $rawJson = if ($lines.Count -eq 0) { '[]' }
                   elseif ($lines.Count -eq 1) { '[' + (ConvertTo-Json -InputObject $lines[0] -Compress) + ']' }
                   else { ConvertTo-Json -InputObject $lines -Compress }
        Send-JsonResponse -Response $response -Raw $rawJson
    } catch {
        Send-JsonResponse -Response $response -Raw '[]' -StatusCode 500
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/logs/search?file=<id>&q=<text>&regex=1&from=HH:mm&to=HH:mm&max=500
# Lines of ONE log file containing a text and/or inside a time window (Find-LogLines,
# logging.ps1). /api/logs only sees the end of a file; this reaches any time of the day.
# 'file' must be an id from /api/logs/sources (default: newest main log). Slow lane: a
# large file takes seconds to scan (bounded at 45 s, 'partial' then true).
function Invoke-RouteLogsSearch {
    # GET /api/logs/search
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response

    try {
        $q       = [System.Web.HttpUtility]::ParseQueryString($request.Url.Query)
        $sources = @(Get-LogSources)
        $source  = $null
        if ($q['file']) { $source = $sources | Where-Object { $_.Id -eq $q['file'] } | Select-Object -First 1 }
        else { $source = $sources | Where-Object { $_.Type -eq 'main' } | Select-Object -First 1 }
        if (-not $source) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'unknown file' } -StatusCode 404
            return
        }
        $max = 500
        if ($q['max'] -and $q['max'] -match '^\d{1,4}$') { $max = [int]$q['max'] }
        $text = [string]$q['q']
        if ($text.Length -gt 200) { $text = $text.Substring(0, 200) }

        $r = Find-LogLines -Name $source.Id -Text $text -Regex:($q['regex'] -eq '1') `
                -From ([string]$q['from']) -To ([string]$q['to']) -MaxLines $max -Encoding $source.Encoding
        $status = if ($r.Ok) { 200 } else { 400 }
        Send-JsonResponse -Response $response -StatusCode $status -Body @{
            ok = $r.Ok; error = $r.Error; file = $source.Id; scanned = $r.Scanned
            matched = $r.Matched; partial = $r.Partial; lines = @($r.Lines)
        }
    } catch {
        Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/logs/bundle?days=2  (1..30 days, or days=all = every file, full content)
# Builds a support zip of the recent logs (New-LogBundle, log_bundle.ps1) and sends it as a
# download. Slow lane: reading and compressing tens of MB takes seconds. LEGACY: it holds the
# slow-lane worker for the whole build and send; help.html uses the background job routes
# below (/api/logs/bundle/start, /progress, /cancel, /file). Kept for scripts that call it.
function Invoke-RouteLogsBundle {
    # GET /api/logs/bundle
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    $aborted  = $false

    try {
        $q    = [System.Web.HttpUtility]::ParseQueryString($request.Url.Query)
        $days = 2
        # days=all (or 0): every log file of the folder, full content (can be large).
        if ($q['days'] -eq 'all') { $days = 0 }
        elseif ($q['days'] -and $q['days'] -match '^\d{1,2}$') { $days = [int]$q['days'] }
        if ($days -lt 0) { $days = 0 }
        if ($days -gt 30) { $days = 30 }

        $bundle = New-LogBundle -Days $days
        if (-not $bundle.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $bundle.Error } -StatusCode 500
            return
        }
        $response.StatusCode      = 200
        $response.ContentType     = 'application/zip'
        $response.ContentLength64 = [long]$bundle.SizeBytes
        $response.Headers.Add('Content-Disposition', 'attachment; filename="' + $bundle.Name + '"')
        $response.Headers.Add('Cache-Control', 'no-store')
        Write-HttpBody -Response $response -Path $bundle.Path
    } catch {
        if (Test-HttpClientAbort -Exception $_.Exception) {
            Write-Log ("Web server: log bundle download aborted by the client") -Level DEBUG
        } else {
            Write-Log ("Web server: log bundle failed: " + $_.Exception.Message) -Level WARNING
        }
        $aborted = $true
        try { $response.Abort() } catch {}
    } finally {
        if (-not $aborted) { Close-HttpResponse -Response $response }
    }
    return
}

# Support bundle as a background job (help.html "Download logs for support"). One Start-Job
# per request ($logBundleJobBlock, web_server.ps1), at most $script:LogBundleMaxJobs at once.
# FAST lane on purpose: the job handles are loop-bound ($script:logBundleJobs, reaped by
# Invoke-WebHousekeeping), each route only reads or writes a small file, and the download is
# sent off-thread by Write-HttpBody, so neither the accept loop nor the slow-lane worker waits.
function Get-LogBundleJobIdParam {
    # Internal. The jobId of a request (query string, else a JSON body), validated, or ''.
    param($Request, [switch]$FromBody)
    $id = ''
    try {
        if ($FromBody) {
            $raw = Read-RequestBody -Request $Request -MaxBytes 1024
            if ($raw) { $id = [string](($raw | ConvertFrom-Json).jobId) }
        } else {
            $q  = [System.Web.HttpUtility]::ParseQueryString($Request.Url.Query)
            $id = [string]$q['jobId']
        }
    } catch { $id = '' }
    if ($id -notmatch '^[a-f0-9]{12}$') { return '' }
    return $id
}

# API: POST /api/logs/bundle/start  body {days: 1..30 | "all"}  -> {ok, jobId, days}
function Invoke-RouteLogsBundleStart {
    # POST /api/logs/bundle/start
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $days = 2
        $raw  = Read-RequestBody -Request $request -Response $response -MaxBytes 1024
        if ($raw) {
            $b = $raw | ConvertFrom-Json
            if ([string]$b.days -eq 'all') { $days = 0 }
            elseif ([string]$b.days -match '^\d{1,2}$') { $days = [int]$b.days }
        }
        if ($days -lt 0) { $days = 0 }
        if ($days -gt 30) { $days = 30 }

        $running = @($script:logBundleJobs.Values | Where-Object { $_.State -in @('Running', 'NotStarted') }).Count
        if ($running -ge $script:LogBundleMaxJobs) {
            Send-JsonResponse -Response $response -StatusCode 409 -Body @{ ok = $false; error = 'busy'; running = $running }
            return
        }
        $jobId = ([guid]::NewGuid().ToString('N')).Substring(0, 12)
        $pf    = Get-LogBundleJobPath -JobId $jobId -Kind progress
        $cf    = Get-LogBundleJobPath -JobId $jobId -Kind cancel
        Write-LogBundleProgress -Path $pf -State ([ordered]@{
            status = 'queued'; step = 'start'; percent = 0; filesDone = 0; filesTotal = 0
            bytesDone = 0; bytesTotal = 0; zipBytes = 0; days = $days; name = ''; sizeBytes = 0; error = ''
            startedAt = [DateTime]::UtcNow.ToString('o'); updatedAt = [DateTime]::UtcNow.ToString('o')
        })
        $job = Start-Job -ScriptBlock $logBundleJobBlock -ArgumentList $global:ScriptPath, $global:ConfigFilePath, $days, $pf, $cf
        $script:logBundleJobs[$jobId] = $job
        Write-Log ("Web server: support log bundle job {0} started (days {1})" -f $jobId, $(if ($days -eq 0) { 'all' } else { $days })) -Level INFO
        Send-JsonResponse -Response $response -Body @{ ok = $true; jobId = $jobId; days = $days }
    } catch {
        if ($_.Exception.Message -eq 'BODY_TOO_LARGE') { return }
        Write-Log ("Web server: log bundle start failed: " + $_.Exception.Message) -Level WARNING
        Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/logs/bundle/progress?jobId=<id>
#   -> {ok, jobId, status (queued|building|done|error|cancelled), step, percent, filesDone,
#       filesTotal, bytesDone, bytesTotal, zipBytes, days, name, sizeBytes, error, startedAt}
function Invoke-RouteLogsBundleProgress {
    # GET /api/logs/bundle/progress
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $jobId = Get-LogBundleJobIdParam -Request $Context.Request
        $p = $null
        if ($jobId) { $p = Read-LogBundleProgress -JobId $jobId }
        if (-not $p) {
            Send-JsonResponse -Response $response -StatusCode 404 -Body @{ ok = $false; error = 'unknown job' }
            return
        }
        $status = [string]$p.status
        $err    = [string]$p.error
        if ($status -in @('queued', 'building')) {
            # A job that ended without writing its last state (killed, crashed, web server restarted).
            $j = $script:logBundleJobs[$jobId]
            if (-not ($j -and $j.State -in @('Running', 'NotStarted'))) {
                $p2 = Read-LogBundleProgress -JobId $jobId
                if ($p2) { $p = $p2; $status = [string]$p.status; $err = [string]$p.error }
                if ($status -in @('queued', 'building')) { $status = 'error'; $err = 'the bundle job ended unexpectedly' }
            }
        }
        Send-JsonResponse -Response $response -Body ([ordered]@{
            ok = $true; jobId = $jobId; status = $status; step = [string]$p.step; percent = [int]$p.percent
            filesDone = [int]$p.filesDone; filesTotal = [int]$p.filesTotal
            bytesDone = [long]$p.bytesDone; bytesTotal = [long]$p.bytesTotal; zipBytes = [long]$p.zipBytes
            days = [int]$p.days; name = [string]$p.name; sizeBytes = [long]$p.sizeBytes; error = $err
            startedAt = [string]$p.startedAt
        })
    } catch {
        Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/logs/bundle/cancel  body {jobId}  -> {ok}
function Invoke-RouteLogsBundleCancel {
    # POST /api/logs/bundle/cancel
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $jobId = Get-LogBundleJobIdParam -Request $Context.Request -FromBody
        $cf = $null
        if ($jobId) { $cf = Get-LogBundleJobPath -JobId $jobId -Kind cancel }
        if (-not $cf -or -not (Read-LogBundleProgress -JobId $jobId)) {
            Send-JsonResponse -Response $response -StatusCode 404 -Body @{ ok = $false; error = 'unknown job' }
            return
        }
        # The job checks this file about twice a second and stops (status cancelled).
        [System.IO.File]::WriteAllText($cf, 'cancel')
        Send-JsonResponse -Response $response -Body @{ ok = $true }
    } catch {
        Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/logs/bundle/file?jobId=<id>  - the finished zip as an attachment, with its
# Content-Length (the page shows the download percentage). Sent off-thread, no deadline.
function Invoke-RouteLogsBundleFile {
    # GET /api/logs/bundle/file
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    $aborted  = $false
    try {
        $jobId = Get-LogBundleJobIdParam -Request $Context.Request
        $p = $null
        if ($jobId) { $p = Read-LogBundleProgress -JobId $jobId }
        $path = ''
        $name = ''
        if ($p -and [string]$p.status -eq 'done') {
            $path = [string]$p.path
            $name = [string]$p.name
        }
        # Only a bundle of data\support, named as New-LogBundle names it.
        $ok = $false
        if ($path -and $name -match '^VRHM-logs_[A-Za-z0-9_.-]+\.zip$' -and
            ([System.IO.Path]::GetFileName($path) -eq $name) -and
            ([System.IO.Path]::GetDirectoryName($path) -eq (Get-LogBundleFolder)) -and
            [System.IO.File]::Exists($path)) { $ok = $true }
        if (-not $ok) {
            Send-JsonResponse -Response $response -StatusCode 404 -Body @{ ok = $false; error = 'bundle not available' }
            return
        }
        $response.StatusCode      = 200
        $response.ContentType     = 'application/zip'
        $response.ContentLength64 = [long](New-Object System.IO.FileInfo($path)).Length
        $response.Headers.Add('Content-Disposition', 'attachment; filename="' + $name + '"')
        $response.Headers.Add('Cache-Control', 'no-store')
        Write-HttpBody -Response $response -Path $path -NoTimeout
    } catch {
        if (Test-HttpClientAbort -Exception $_.Exception) {
            Write-Log ("Web server: log bundle download aborted by the client") -Level DEBUG
        } else {
            Write-Log ("Web server: log bundle download failed: " + $_.Exception.Message) -Level WARNING
        }
        $aborted = $true
        try { $response.Abort() } catch {}
    } finally {
        if (-not $aborted) { Close-HttpResponse -Response $response }
    }
    return
}

# API: GET /api/debug/webserver - diagnostics of the web server process, for load and memory work: request
# counts per route (rate, average and max ms since start, Add-WebRequestStat), process memory and CPU, GC
# counts, and the size of every collection held in the web server's script and global scopes (a growing one
# is a leak). 404 unless WebServer.debug_report is on; 403 for any caller but this PC (also through the
# HTTPS front). ?reset=1 restarts the request counters. ?gc=1 runs a full garbage collection first (live memory
# only). ?deep=1 also counts the nested items of every script / global variable (4 levels, slow: diagnostics only).

# Nested item count of a value (hashtables, lists, arrays, objects), at most -Depth levels and -Budget items.
function Get-WebDebugItemCount {
    param($Value, [int]$Depth = 4, [ref]$Budget)
    if ($null -eq $Value -or $Depth -le 0 -or $Budget.Value -le 0) { return 0 }
    if ($Value -is [string] -or $Value -is [ValueType]) { return 0 }
    $n = 0
    try {
        if ($Value -is [System.Collections.IDictionary]) {
            foreach ($v in @($Value.Values)) { $n++; $Budget.Value--; if ($Budget.Value -le 0) { break }; $n += Get-WebDebugItemCount -Value $v -Depth ($Depth - 1) -Budget $Budget }
        } elseif ($Value -is [System.Collections.IEnumerable] -and $Value -is [System.Collections.ICollection]) {
            foreach ($v in $Value) { $n++; $Budget.Value--; if ($Budget.Value -le 0) { break }; $n += Get-WebDebugItemCount -Value $v -Depth ($Depth - 1) -Budget $Budget }
        } elseif ($Value -is [System.Management.Automation.PSCustomObject]) {
            foreach ($p in $Value.PSObject.Properties) { $n++; $Budget.Value--; if ($Budget.Value -le 0) { break }; $n += Get-WebDebugItemCount -Value $p.Value -Depth ($Depth - 1) -Budget $Budget }
        }
    } catch { }
    return $n
}

function Invoke-RouteWebServerDebug {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        if (-not $global:WebServer_debug_report) { Send-JsonResponse -Response $response -StatusCode 404 -Body @{ ok = $false; error = 'WebServer.debug_report is off' }; return }
        $peer = ''
        try { $peer = [string]$request.RemoteEndPoint.Address } catch { }
        if (-not ($peer -eq '127.0.0.1' -or $peer -eq '::1') -or $request.Headers['X-Forwarded-For']) {
            Send-JsonResponse -Response $response -StatusCode 403 -NoCors -Body @{ ok = $false; error = 'this PC only' }; return
        }
        $since = if ($script:WebRequestStatsSince) { $script:WebRequestStatsSince } else { [datetime]::UtcNow }
        $el = [Math]::Max(1.0, ([datetime]::UtcNow - $since).TotalSeconds)
        $routes = @()
        if ($script:WebRequestStats) {
            $routes = @($script:WebRequestStats.GetEnumerator() | Sort-Object { $_.Value.Ms } -Descending | ForEach-Object {
                [ordered]@{ route = $_.Key; count = $_.Value.N; perSec = [Math]::Round($_.Value.N / $el, 3)
                            avgMs = [Math]::Round($_.Value.Ms / [Math]::Max(1, $_.Value.N), 1); maxMs = [Math]::Round($_.Value.Max, 0)
                            busyPct = [Math]::Round($_.Value.Ms / $el / 10, 2) }
            })
        }
        $collections = @()
        foreach ($scopeName in @('Script', 'Global')) {
            foreach ($v in @(Get-Variable -Scope $scopeName -ErrorAction SilentlyContinue)) {
                $val = $v.Value
                if ($val -is [System.Collections.ICollection] -and -not ($val -is [string])) {
                    $n = 0
                    try { $n = [int]$val.Count } catch { }
                    if ($n -ge 20) { $collections += [ordered]@{ name = ($scopeName.ToLower() + ':' + $v.Name); count = $n } }
                }
            }
        }
        $collections = @($collections | Sort-Object { $_.count } -Descending | Select-Object -First 40)
        $deep = @()
        if ([string]$request.QueryString['deep'] -eq '1') {
            $seen = @{}
            foreach ($scopeName in @('Script', 'Global')) {
                foreach ($v in @(Get-Variable -Scope $scopeName -ErrorAction SilentlyContinue)) {
                    if ($seen.ContainsKey($v.Name) -or $v.Name -in @('Error', 'msg', 'RouteTable')) { continue }
                    $seen[$v.Name] = 1
                    $budget = 200000
                    $n = Get-WebDebugItemCount -Value $v.Value -Depth 4 -Budget ([ref]$budget)
                    if ($n -ge 50) { $deep += [ordered]@{ name = $v.Name; items = $n; type = $(if ($null -ne $v.Value) { $v.Value.GetType().Name } else { '' }) } }
                }
            }
            $deep = @($deep | Sort-Object { $_.items } -Descending | Select-Object -First 30)
        }
        if ([string]$request.QueryString['gc'] -eq '1') { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect() }
        $runspaces = @()
        try { $runspaces = @(Get-Runspace | ForEach-Object { '{0}:{1}:{2}' -f $_.Id, $_.Name, $_.RunspaceAvailability }) } catch { }
        $proc = Get-Process -Id $PID
        $body = [ordered]@{
            ok = $true; sinceUtc = $since.ToString('o'); seconds = [int]$el
            process = [ordered]@{ privateMB = [int]($proc.PrivateMemorySize64 / 1MB); workingSetMB = [int]($proc.WorkingSet64 / 1MB)
                                  cpuSec = [int]$proc.TotalProcessorTime.TotalSeconds; threads = $proc.Threads.Count; handles = $proc.HandleCount
                                  gcHeapMB = [int]([GC]::GetTotalMemory($false) / 1MB); gc0 = [GC]::CollectionCount(0); gc1 = [GC]::CollectionCount(1); gc2 = [GC]::CollectionCount(2)
                                  errors = $global:Error.Count; assemblies = [AppDomain]::CurrentDomain.GetAssemblies().Count
                                  dynamicAssemblies = @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.IsDynamic }).Count
                                  runspaces = $runspaces.Count; eventSubscribers = @(Get-EventSubscriber -ErrorAction SilentlyContinue).Count
                                  functions = @(Get-ChildItem function: -ErrorAction SilentlyContinue).Count }
            runspaceList = $runspaces
            deep = $deep
            sse = [ordered]@{ clients = [int]$script:SseState['Count']; queued = $(if ($script:SseQueue) { $script:SseQueue.Count } else { 0 }) }
            routes = $routes
            collections = $collections
        }
        if ([string]$request.QueryString['reset'] -eq '1') { $script:WebRequestStats = @{}; $script:WebRequestStatsSince = [datetime]::UtcNow }
        Send-JsonResponse -Response $response -NoCors -Body $body -Depth 5
    } catch {
        Send-JsonResponse -Response $response -StatusCode 500 -Body @{ ok = $false; error = $_.Exception.Message }
    } finally { Close-HttpResponse -Response $response }
}

# API: GET /api/version  - returns the application version string from version.txt
function Invoke-RouteVersion {
    # GET /api/version
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        # Polled by every open page every 5 s (offline_guard.js): read version.txt at most every
        # 30 s. A disk stall (measured 10 s on a Google Drive volume while the slow-lane worker
        # loaded its modules) then cannot hold the accept loop on this route.
        $nowMs = [Environment]::TickCount
        if ($script:versionMemo -and ($nowMs - $script:versionMemo.At) -ge 0 -and ($nowMs - $script:versionMemo.At) -lt 30000) {
            $versionStr = $script:versionMemo.Text
        } else {
            $versionFile = Join-Path $global:ScriptPath 'version.txt'
            $versionStr  = if (Test-Path -LiteralPath $versionFile) {
                (Get-Content -LiteralPath $versionFile -Raw -Encoding UTF8).Trim()
            } else { 'unknown' }
            $script:versionMemo = @{ At = [Environment]::TickCount; Text = $versionStr }
        }
        Send-JsonResponse -Response $response -Body @{ app = 'VRHM'; version = $versionStr }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ app = 'VRHM'; version = 'unknown' } } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/appinfo  - returns port info and useful URLs for the topbar Help section
function Invoke-RouteAppinfo {
    # GET /api/appinfo
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    try {
        # Cache for 10s - Get-Process is slow under high CPU load and this
        # endpoint is polled by the topbar from every open page.
        if (-not $script:appInfoCache -or
            ((Get-Date) - $script:appInfoCacheAt).TotalSeconds -gt 10) {
            $script:appInfoCache = @{
                webServerPort      = $port
                mediamtxHlsPort    = if ($global:mediamtxHlsPort)    { $global:mediamtxHlsPort }    else { 8888 }
                mediamtxRtspPort   = if ($global:mediamtxRtspPort)   { $global:mediamtxRtspPort }   else { 8554 }
                mediamtxWebrtcPort = if ($global:mediamtxWebrtcPort) { $global:mediamtxWebrtcPort } else { 8889 }
                mediamtxApiPort    = if ($global:mediamtxApiPort)    { $global:mediamtxApiPort }    else { 9997 }
                webServerPid       = $PID
                mediamtxPid        = (Get-MediaMtxProcess | Select-Object -First 1 -ExpandProperty Id)
            }
            $script:appInfoCacheAt = Get-Date
        }
        $info      = $script:appInfoCache
        $jsonOut   = ConvertTo-Json $info -Compress
        Send-JsonResponse -Response $response -Raw $jsonOut
    } catch {
        Send-JsonResponse -Response $response -StatusCode 500 -Raw '{}' -NoCors
    } finally { Close-HttpResponse -Response $response }
    return
}

# --- Windows Firewall Block rules (computer_setup.ps1, "Blocking firewall rules") --------------
# Windows writes an inbound Block rule when someone answers Cancel to its firewall popup; it
# overrides every Allow rule, so headsets cannot reach MediaMTX / adb. The topbar banner
# (website\assets\topbar.js) polls the GET; the POST removes the REMOVABLE rules (VRHM programs of
# this install with a Windows-popup rule; port and PowerShell-host rules are informational only)
# when this process is elevated, else answers 409 with the command for the operator. Both are slow
# lane (a cache miss reads the firewall through CIM, 1-3 s). Neither route sends
# Access-Control-Allow-Origin (-NoCors): no other site may read the answer or call the POST.

# One detected rule as the camelCase JSON of the API. Example: ConvertTo-FirewallBlockJson -Block $b
function ConvertTo-FirewallBlockJson {
    param([Parameter(Mandatory = $true)] $Block)
    return [ordered]@{
        name          = [string]$Block.Name
        displayName   = [string]$Block.DisplayName
        program       = [string]$Block.Program
        protocol      = [string]$Block.Protocol
        localPort     = [string]$Block.LocalPort
        profile       = [string]$Block.Profile
        reason        = [string]$Block.Reason
        inThisInstall = [bool]$Block.InThisInstall
        role          = [string]$Block.Role
        detail        = [string]$Block.Detail
        removable     = [bool]($Block.Removable -eq $true)
    }
}

# The status object of GET /api/firewall/blocks (also embedded in the POST answer): ok is $false
# (with error) when the firewall could not be read - never "no rules". -Force re-reads.
# Example: Send-JsonResponse -Response $r -Body (Get-FirewallBlocksResponseBody -Force) -NoCors -Depth 6
function Get-FirewallBlocksResponseBody {
    param([switch]$Force, [switch]$IncludeOthers)
    $s = Get-VrhmFirewallBlockStatus -Force:$Force
    $body = [ordered]@{
        ok                 = [bool]$s.Ok
        readOk             = [bool]$s.Ok
        error              = [string]$s.Error
        checkedAt          = [string]$s.CheckedAt
        elevated           = [bool]$s.Elevated
        count              = [int]$s.Count
        removableCount     = [int]$s.RemovableCount
        informationalCount = [int]$s.InformationalCount
        portDataIncomplete = [bool]$s.PortDataIncomplete
        title              = [string]$s.Title
        why                = [string]$s.Why
        commandIntro       = [string]$s.CommandIntro
        needsAdminText     = [string]$s.NeedsAdminText
        incompleteText     = [string]$s.IncompleteText
        command            = [string]$s.Command
        blocks             = @($s.Blocks | ForEach-Object { ConvertTo-FirewallBlockJson -Block $_ })
        groups             = @($s.Groups | ForEach-Object {
                [ordered]@{ kind = [string]$_.Kind; target = [string]$_.Target; role = [string]$_.Role
                            impact = [string]$_.Impact; removable = [bool]$_.Removable; count = [int]$_.Count; names = @($_.Names) } })
        texts              = [ordered]@{
            fixButton    = (Get-FirewallText -Key 'FixButton'    -Fallback 'Remove these rules')
            fixConfirm   = (Get-FirewallText -Key 'FixConfirm'   -Fallback 'Remove {0} blocking firewall rule(s)? Only the rules listed here are deleted.')
            copyButton   = (Get-FirewallText -Key 'CopyButton'   -Fallback 'Copy command')
            copied       = (Get-FirewallText -Key 'Copied'       -Fallback 'Copied')
            removeFailed = (Get-FirewallText -Key 'RemoveFailed' -Fallback 'Some rules could not be removed.')
        }
    }
    if ($IncludeOthers) {
        $others = @(Get-VrhmFirewallBlocks -IncludeOtherInstalls | Where-Object { -not $_.InThisInstall })
        $body['others'] = @($others | ForEach-Object { ConvertTo-FirewallBlockJson -Block $_ })
    }
    return $body
}

# The address (host[:port]) the browser used to reach the site. Over HTTPS our own front rewrites Host
# to the HTTP port, so Host no longer matches the browser's Origin: the front passes the original one in
# X-Forwarded-Host (it drops a client-sent copy). That header is read only from the front itself: a
# loopback caller with X-Forwarded-Proto https. Every same-site check must use this, never Host.
# Example: Get-RequestSiteHost -Request $Context.Request   # -> 192.168.1.37:8443
function Get-RequestSiteHost {
    param([Parameter(Mandatory = $true)] $Request)
    $siteHost = [string]$Request.Headers['X-Forwarded-Host']
    if ($siteHost -and ([string]$Request.Headers['X-Forwarded-Proto'] -eq 'https')) {
        $loopback = $false
        try { $loopback = [System.Net.IPAddress]::IsLoopback($Request.RemoteEndPoint.Address) } catch { }
        if ($loopback) { return $siteHost }
    }
    return [string]$Request.Headers['Host']
}

# CSRF guard of the routes that act on the site (a page of another site must not be able to make
# the operator's browser delete firewall rules or power devices off). Pure: -Headers is the
# request's header collection, -HostHeader the address the browser used (Get-RequestSiteHost), -Action the value
# the X-VRHM-Action header must carry ('firewall-remove', 'power'). Allowed only when ALL of:
#   - header X-VRHM-Action is exactly -Action (a custom header cannot be sent cross-site
#     without a CORS preflight, which these routes never grant);
#   - Sec-Fetch-Site, when present, is 'same-origin' or 'none';
#   - Origin, when present, is this server's own origin (http://<Host> or https://<Host>).
# A script or the Stream Deck plugin sends neither Sec-Fetch-Site nor Origin: the header is enough.
# Returns @{ Allowed; Reason }.
# Example: Test-VrhmActionRequestAllowed -Headers $req.Headers -HostHeader (Get-RequestSiteHost -Request $req) -Action power
function Test-VrhmActionRequestAllowed {
    param([Parameter(Mandatory = $true)] $Headers, [string]$HostHeader = '', [Parameter(Mandatory = $true)][string]$Action)
    if ([string]$Headers['X-VRHM-Action'] -cne $Action) { return @{ Allowed = $false; Reason = 'missing action header' } }
    $site = [string]$Headers['Sec-Fetch-Site']
    if ($site -and ($site -ne 'same-origin') -and ($site -ne 'none')) { return @{ Allowed = $false; Reason = 'cross-site request' } }
    $origin = [string]$Headers['Origin']
    if ($origin) {
        $o = $origin.TrimEnd('/').ToLowerInvariant()
        $h = $HostHeader.Trim().ToLowerInvariant()
        if (-not $h -or (($o -ne ('http://' + $h)) -and ($o -ne ('https://' + $h)))) { return @{ Allowed = $false; Reason = 'foreign origin' } }
    }
    return @{ Allowed = $true; Reason = '' }
}

# CSRF guard of the POST /api/voice/* routes (a page of another site must not start a talk, a
# listen or a stop all in the operator's browser). No header is required, so the Stream Deck plugin,
# scripts and the page beacons keep working. Refused only when the browser says the request is
# cross-site: Sec-Fetch-Site 'cross-site', or an Origin whose host name is not the one the request
# was addressed to (any port and scheme of that host is accepted: the HTTPS Talk front on 8443 and
# the HTTP site on 8080 are the same server). Pure. Returns @{ Allowed; Reason }.
# Example: Test-VoiceRequestAllowed -Headers $req.Headers -HostHeader (Get-RequestSiteHost -Request $req)
function Test-VoiceRequestAllowed {
    param([Parameter(Mandatory = $true)] $Headers, [string]$HostHeader = '')
    $site = [string]$Headers['Sec-Fetch-Site']
    $origin = [string]$Headers['Origin']
    $h = $HostHeader.Trim().ToLowerInvariant()
    if ($h -match '^\[([^\]]+)\](:\d+)?$') { $h = $Matches[1] } else { $h = $h -replace ':\d+$', '' }
    if ($origin -and $origin -ne 'null') {
        $oh = ''
        try { $oh = ([uri]$origin).Host.ToLowerInvariant().Trim('[', ']') } catch { $oh = '' }
        $ip = $null
        if ($oh -and [System.Net.IPAddress]::TryParse($oh, [ref]$ip)) { $oh = $ip.ToString().ToLowerInvariant() }
        if ($h -and [System.Net.IPAddress]::TryParse($h, [ref]$ip)) { $h = $ip.ToString().ToLowerInvariant() }
        if (-not $oh -or -not $h -or $oh -ne $h) { return @{ Allowed = $false; Reason = 'foreign origin' } }
        return @{ Allowed = $true; Reason = '' }
    }
    if ($origin -eq 'null' -or $site -eq 'cross-site') { return @{ Allowed = $false; Reason = 'cross-site request' } }
    return @{ Allowed = $true; Reason = '' }
}

# CSRF guard of POST /api/firewall/blocks/remove: Test-VrhmActionRequestAllowed with the action
# 'firewall-remove'. Returns @{ Allowed; Reason }.
function Test-FirewallRemoveRequestAllowed {
    param([Parameter(Mandatory = $true)] $Headers, [string]$HostHeader = '')
    return (Test-VrhmActionRequestAllowed -Headers $Headers -HostHeader $HostHeader -Action 'firewall-remove')
}

# API: GET /api/firewall/blocks[?force=1][&others=1]
# -> {ok, readOk, error, checkedAt, elevated, count, removableCount, informationalCount, portDataIncomplete,
#     title, why, commandIntro, needsAdminText, incompleteText, command,
#     blocks:[{name,displayName,program,protocol,localPort,profile,reason,inThisInstall,role,detail,removable}],
#     groups:[{kind,target,role,impact,removable,count,names}], texts:{...}, others?:[...]}.
# ok is false (with error) when the firewall could not be read. Cached 60 s server side; force=1
# re-reads. others=1 also lists VRHM-looking programs of other copies (information only, never
# part of count). command only names removable rules. Read-only: never changes the firewall.
function Invoke-RouteFirewallBlocksGet {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $force  = ([string]$Context.Request.QueryString['force'] -in @('1', 'true'))
        $others = ([string]$Context.Request.QueryString['others'] -in @('1', 'true'))
        Send-JsonResponse -Response $response -Body (Get-FirewallBlocksResponseBody -Force:$force -IncludeOthers:$others) -Depth 6 -NoCors
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 -NoCors } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/firewall/blocks/remove (no body; header X-VRHM-Action: firewall-remove required)
# 403 when the CSRF guard refuses (see Test-FirewallRemoveRequestAllowed). Removes the REMOVABLE rules
# the detection reports for this install - only when THIS process runs as administrator (this route
# never elevates). Not elevated: 409 {ok:false, needsElevation:true, command, commandIntro, error} and
# nothing is touched. Firewall unreadable: 503 {ok:false, error}. Elevated: 200 {ok, removed, failed,
# message, status:<the GET body after a fresh read>}; some rules failing answers 200 with ok false.
function Invoke-RouteFirewallBlocksRemove {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $guard = Test-FirewallRemoveRequestAllowed -Headers $Context.Request.Headers -HostHeader (Get-RequestSiteHost -Request $Context.Request)
        if (-not $guard.Allowed) {
            Send-JsonResponse -Response $response -StatusCode 403 -NoCors -Body @{ ok = $false; error = ('forbidden: ' + $guard.Reason) }
        } elseif (-not (Test-IsElevatedAdmin)) {
            $status = Get-FirewallBlocksResponseBody
            Send-JsonResponse -Response $response -StatusCode 409 -Depth 6 -NoCors -Body ([ordered]@{
                ok = $false; needsElevation = $true; error = [string]$status.needsAdminText
                command = [string]$status.command; commandIntro = [string]$status.commandIntro
            })
        } else {
            $r = Remove-VrhmFirewallBlocks
            if ($r.Error -and -not $r.Removed.Count -and -not $r.Failed.Count) {
                Send-JsonResponse -Response $response -StatusCode 503 -NoCors -Body @{ ok = $false; error = [string]$r.Error }
            } else {
                Send-JsonResponse -Response $response -Depth 6 -NoCors -Body ([ordered]@{
                    ok      = [bool]$r.Ok
                    removed = @($r.Removed)
                    failed  = @($r.Failed | ForEach-Object { [ordered]@{ name = [string]$_.Name; error = [string]$_.Error } })
                    message = [string]$r.Message
                    status  = (Get-FirewallBlocksResponseBody -Force)
                })
            }
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 -NoCors } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}
