# VR Headset Manager - web route surface (ADR-0019).
#
# The whole HTTP route surface lives here so the SAME code can run either inline on the accept
# loop (web_server.ps1) or in the slow-lane worker runspace. Dot-sourced by both; it holds
# functions only - nothing here runs at dot-source time except the lane and route tables,
# which are plain data.
#
# Layout (S9-3): Invoke-HttpRoute is a dispatcher, not a condition chain. Each route is its own
# function Invoke-Route<Name> -Context, found through $script:RouteTable ("<METHOD> <path>" ->
# function name, exact match, checked first), then $script:RoutePrefixes (ordered prefix and
# regex routes), then Invoke-RouteStaticFile. A new route = a new Invoke-Route* function + one
# table line, plus a lane decision in $script:SlowRoutes / $script:PriorityRoutes.
#
# Why a dot-sourced FILE and not a table of scriptblock handlers: a scriptblock carries the
# SessionState it was created in, so passing one across a runspace boundary in PS 5.1 either
# throws or silently binds to the wrong scope. Only the HttpListenerContext (a plain .NET
# object) crosses the boundary; the code is dot-sourced into each runspace independently.
#
# Rules for everything below (see docs\adr\0019-tiered-request-lanes.md and ADR-0033):
#   - A route function leaves with `return`, never `continue`: there is no loop around it,
#     and a stray `continue` would unwind into the CALLER's loop and leave the response
#     unclosed.
#   - Anything a slow route reads must exist in the worker too. The accept loop owns every
#     piece of state that is bound to its own runspace: Start-Job handles ($script:installJobs,
#     resolveJob, updateVersionsJob, benchmarkJob - Receive-Job/Remove-Job only work in the
#     runspace that started the job), the recording download list and the SSE queue. Routes
#     that touch them are therefore FAST, whatever they cost.
#   - $global: state is per runspace too ($global:HeadsetPipelines, $global:DirectRecordings):
#     a route that starts or stops a capture stays on the accept loop.
#   - Request and response bodies never block the accept loop (ADR-0049): the loop receives a
#     request body off-thread BEFORE dispatching the route (Read-RequestBody and
#     Save-RequestBodyToFile then read what arrived), and a large reply goes out off-thread
#     through Write-HttpBody. Never write $response.OutputStream or read $request.InputStream
#     directly in a route.

# --- request / response bodies off the accept loop (ADR-0049) -------------------------------
# Field freeze 2026-11-29: the accept loop is single-threaded, and a body written to (or read
# from) a client that stopped reading (or sending) blocked it until TCP gave up (~20 s, Win32
# error 121): every page and the Stream Deck froze. The fix moves the blocking I/O itself to a
# .NET thread-pool thread (no new runspace, ADR-0019 unchanged):
#   - VrhmAsyncSend.CopyFile / WriteBytes: reply bodies. Stream.CopyToAsync / WriteAsync are
#     not enough on an HttpListener response, their first writes run on the caller's thread.
#   - VrhmAsyncSend.ReadToMemory / ReadToFile: request bodies, read in full before the route.
# The accept loop only polls Task.IsCompleted (web_server.ps1); the slow-lane worker has no
# async list and keeps the synchronous behaviour (it blocks only itself).

# Replies at least this large are sent off-thread on the accept loop: EVERY non-empty reply.
# Measured on the dev PC: a 24 KB /api/config written synchronously to a client that stopped
# reading held the loop 167 s (HTTP.sys does not buffer the body: a synchronous write waits for
# the client's TCP window), so no size is small enough to be safe.
$script:BodyAsyncMinBytes = 1

$script:AsyncSendCsharp = @'
using System;
using System.IO;
using System.Threading.Tasks;

public sealed class VrhmBodyResult
{
    public byte[] Data;
    public string File;
    public long Length;
    public bool Overflow;
}

public static class VrhmAsyncSend
{
    public static Task CopyFile(string path, Stream destination)
    {
        return Task.Run(() =>
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 81920))
            {
                fs.CopyTo(destination, 81920);
            }
        });
    }

    public static Task WriteBytes(byte[] data, Stream destination)
    {
        return Task.Run(() => destination.Write(data, 0, data.Length));
    }

    // Reads a request body into memory, at most max bytes (Overflow = more was sent; the rest
    // is left unread and the route answers 413).
    public static Task<VrhmBodyResult> ReadToMemory(Stream source, long max)
    {
        return Task.Run(() =>
        {
            var r = new VrhmBodyResult();
            using (var ms = new MemoryStream())
            {
                var buf = new byte[65536];
                int n;
                while ((n = source.Read(buf, 0, buf.Length)) > 0)
                {
                    r.Length += n;
                    if (r.Length > max) { r.Overflow = true; break; }
                    ms.Write(buf, 0, n);
                }
                if (!r.Overflow) { r.Data = ms.ToArray(); }
            }
            return r;
        });
    }

    // Streams a request body (an upload) to a file, at most max bytes. On overflow or error the
    // partial file is removed.
    public static Task<VrhmBodyResult> ReadToFile(Stream source, string path, long max)
    {
        return Task.Run(() =>
        {
            var r = new VrhmBodyResult();
            r.File = path;
            try
            {
                using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None, 1048576))
                {
                    var buf = new byte[1048576];
                    int n;
                    while ((n = source.Read(buf, 0, buf.Length)) > 0)
                    {
                        r.Length += n;
                        if (r.Length > max) { r.Overflow = true; break; }
                        fs.Write(buf, 0, n);
                    }
                }
            }
            catch
            {
                try { System.IO.File.Delete(path); } catch { }
                throw;
            }
            if (r.Overflow)
            {
                try { System.IO.File.Delete(path); } catch { }
                r.File = null;
            }
            return r;
        });
    }
}
'@

function Initialize-AsyncSendType {
    # Compiles VrhmAsyncSend / VrhmBodyResult once per process. $true when available; a compile
    # failure logs one WARNING and bodies are then read and written synchronously (as before).
    # Example: if (Initialize-AsyncSendType) { $t = [VrhmAsyncSend]::CopyFile($path, $response.OutputStream) }
    if ('VrhmAsyncSend' -as [type]) { return $true }
    if ($script:AsyncSendFailed) { return $false }
    try {
        Add-Type -TypeDefinition $script:AsyncSendCsharp -Language CSharp -ErrorAction Stop
        return $true
    } catch {
        $script:AsyncSendFailed = $true
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
            Write-Log ("Web server: async body helper unavailable, bodies are read and written synchronously: " + $_.Exception.Message) -Level WARNING
        }
        return $false
    }
}

function Write-HttpBody {
    # Writes a reply body (bytes, or a file with -Path). On the accept loop a body of at least
    # $script:BodyAsyncMinBytes is sent off-thread and registered in $script:AsyncSends; the loop
    # closes the response when the send ends (Close-HttpResponse leaves it alone until then) and
    # aborts one still running after 60 s + 1 s per 256 KB (-NoTimeout: never, for recording
    # downloads). Elsewhere (worker, small body, no helper) it writes synchronously, as before.
    # The caller sets StatusCode / ContentType / ContentLength64 first.
    # Example: Write-HttpBody -Response $response -Bytes $respBytes
    param(
        [Parameter(Mandatory = $true)] $Response,
        [byte[]]$Bytes = $null,
        [string]$Path = '',
        [switch]$NoTimeout
    )
    $sends = $script:AsyncSends
    $canAsync = ($sends -is [System.Collections.ArrayList]) -and ($script:DeferredResponses -is [System.Collections.Generic.HashSet[object]])
    $length = 0
    if ($Path) { $length = (New-Object System.IO.FileInfo($Path)).Length } elseif ($null -ne $Bytes) { $length = $Bytes.Length } else { return }
    if ($canAsync -and $length -ge $script:BodyAsyncMinBytes -and (Initialize-AsyncSendType)) {
        if ($Path) { $task = [VrhmAsyncSend]::CopyFile($Path, $Response.OutputStream) }
        else       { $task = [VrhmAsyncSend]::WriteBytes($Bytes, $Response.OutputStream) }
        $deadline = [DateTime]::MaxValue
        if (-not $NoTimeout) { $deadline = [DateTime]::UtcNow.AddSeconds(60 + [Math]::Ceiling($length / 256KB)) }
        $label = $Path
        if (-not $label) { try { $label = [string]$Response.ContentType } catch { $label = 'body' } }
        [void]$sends.Add(@{ Task = $task; Response = $Response; File = $label; Deadline = $deadline; Bytes = $length })
        [void]$script:DeferredResponses.Add($Response)
        return
    }
    if ($Path) {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
        try { $fs.CopyTo($Response.OutputStream, 81920) } finally { $fs.Dispose() }
    } else {
        $Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    }
}

function Get-RequestBodyEntry {
    # The body the accept loop received for this request before dispatching it, as
    # @{Data;File;Length;Overflow}, or $null (no body, or read by the route itself).
    param([Parameter(Mandatory = $true)] $Request)
    $store = $script:RequestBodies
    if ($null -eq $store) { return $null }
    try { return $store[$Request.RequestTraceIdentifier] } catch { return $null }
}

function Remove-RequestBodyEntry {
    # Forgets the received body of a finished request and deletes its upload file when the
    # route did not take it. Called by Invoke-HttpRouteGuarded; never throws.
    param([Parameter(Mandatory = $true)] $Request)
    $store = $script:RequestBodies
    if ($null -eq $store) { return }
    try {
        $id = $Request.RequestTraceIdentifier
        $entry = $store[$id]
        if ($null -eq $entry) { return }
        $store.Remove($id)
        if ($entry.File -and [System.IO.File]::Exists($entry.File)) {
            try { [System.IO.File]::Delete($entry.File) } catch { }
        }
    } catch { }
}

function Save-RequestBodyToFile {
    # Puts the request body (an upload) in -Path, at most -MaxBytes. Uses the body the accept
    # loop already received (moved, not copied, when it was streamed to a file); without one
    # (slow-lane worker before ADR-0049, helper unavailable) it streams the request itself.
    # Returns @{Ok;TooBig;Length}; on TooBig nothing is left at -Path.
    # Example: $r = Save-RequestBodyToFile -Request $request -Path $p -MaxBytes 2GB
    param(
        [Parameter(Mandatory = $true)] $Request,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][int64]$MaxBytes
    )
    $entry = Get-RequestBodyEntry -Request $Request
    if ($entry) {
        if ($entry.Overflow -or [int64]$entry.Length -gt $MaxBytes) { return @{ Ok = $false; TooBig = $true; Length = [int64]$entry.Length } }
        if ([System.IO.File]::Exists($Path)) { [System.IO.File]::Delete($Path) }
        if ($entry.File) {
            [System.IO.File]::Move($entry.File, $Path)
            $entry.File = $null
        } else {
            $data = $entry.Data
            if ($null -eq $data) { $data = [byte[]]@() }
            [System.IO.File]::WriteAllBytes($Path, $data)
        }
        return @{ Ok = $true; TooBig = $false; Length = [int64]$entry.Length }
    }
    $received = [int64]0
    $tooBig = $false
    $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 1048576)
    try {
        $buf = [byte[]]::new(1048576)
        $in  = $Request.InputStream
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $received += $n
            if ($received -gt $MaxBytes) { $tooBig = $true; break }
            $fs.Write($buf, 0, $n)
        }
    } catch {
        $fs.Dispose(); $fs = $null
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        throw
    } finally {
        if ($fs) { $fs.Dispose() }
    }
    if ($tooBig) {
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        return @{ Ok = $false; TooBig = $true; Length = $received }
    }
    return @{ Ok = $true; TooBig = $false; Length = $received }
}

# --- helpers shared by both lanes (moved verbatim from web_server.ps1) ---------------------
# Helper: send a JSON response with proper status code, content-type and length.
# Replaces dozens of hand-built '{"ok":true,...}' string concatenations.
# - $Response is the [System.Net.HttpListenerResponse].
# - $Body can be a hashtable, PSCustomObject, array, or any ConvertTo-Json target.
#   Use $Raw if you have a pre-built JSON string.
function Send-JsonResponse {
    param(
        [Parameter(Mandatory = $true)]
        $Response,
        $Body = $null,
        [int]$StatusCode = 200,
        [string]$Raw = $null,
        [int]$Depth = 6,
        # Leave Access-Control-Allow-Origin out (the firewall routes: no other site may read them).
        [switch]$NoCors
    )
    try {
        $json = if ($Raw) { $Raw } else { ConvertTo-Json -InputObject $Body -Compress -Depth $Depth }
        if ($null -eq $json) { $json = 'null' }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)

        $Response.StatusCode      = $StatusCode
        $Response.ContentType     = 'application/json; charset=utf-8'
        if (-not $NoCors) { $Response.Headers.Add('Access-Control-Allow-Origin', '*') }
        $Response.ContentLength64 = $bytes.Length
        Write-HttpBody -Response $Response -Bytes $bytes
    } catch {
        # last-resort: try to set 500 if headers not yet sent
        try { $Response.StatusCode = 500 } catch {}
    }
}

# Helper: close a response without letting the close throw (S1-1).
# HttpListenerResponse.Close() raises HttpListenerException when the client has
# already gone (tab closed, OBS source reloaded mid-transfer). Inside the accept
# loop that exception used to unwind out of the while loop and stop the listener.
function Close-HttpResponse {
    param([Parameter(Mandatory = $true)] $Response)
    # A body still being sent off-thread (Write-HttpBody) is closed by the accept loop when the
    # send ends: closing it here would cut the transfer.
    if ($script:DeferredResponses -is [System.Collections.Generic.HashSet[object]] -and $script:DeferredResponses.Contains($Response)) { return }
    try { $Response.Close() } catch {}
}

# Helper: $true when an exception (or any exception it wraps) is a client abort -
# HttpListenerException 64 (network name no longer available), 995 (operation
# aborted) or 1229 (connection reset/closed). PowerShell wraps .NET method errors
# in MethodInvocationException, hence the walk down InnerException.
function Test-HttpClientAbort {
    param($Exception)
    $e = $Exception
    while ($e) {
        if ($e -is [System.Net.HttpListenerException] -and @(64, 995, 1229) -contains $e.ErrorCode) { return $true }
        $e = $e.InnerException
    }
    return $false
}

# Helper: read a request body as UTF-8 text with a hard size cap (S6-2). A cap is robustness,
# not auth (ADR-0014): an unbounded ReadToEnd() on the accept loop let one oversized or
# endless POST pin the loop and the memory. ContentLength64 is checked first; a chunked
# body (length -1) is counted while it is read, in 8 KB blocks. When the cap is exceeded
# and -Response is given, the 413 {"ok":false,"error":"body too large"} answer is sent and
# the response closed here, then an InvalidDataException('BODY_TOO_LARGE') is thrown so the
# route stops (its own catch finds the response already closed and stays silent).
# Example: $body = Read-RequestBody -Request $request -Response $response -MaxBytes 65536
function Read-RequestBody {
    param(
        [Parameter(Mandatory = $true)] $Request,
        [int]$MaxBytes = 65536,
        $Response = $null
    )
    $reject = {
        if ($Response) {
            Send-JsonResponse -Response $Response -StatusCode 413 -Body @{ ok = $false; error = 'body too large' }
            Close-HttpResponse -Response $Response
        }
        throw [System.IO.InvalidDataException]::new('BODY_TOO_LARGE')
    }
    if ($Request.ContentLength64 -gt $MaxBytes) { & $reject }
    $entry = Get-RequestBodyEntry -Request $Request
    if ($entry) {
        # Received off the accept loop before dispatch (ADR-0049).
        if ($entry.Overflow -or [int64]$entry.Length -gt $MaxBytes) { & $reject }
        if ($entry.File) { $bytes = [System.IO.File]::ReadAllBytes($entry.File) } else { $bytes = $entry.Data }
        if ($null -eq $bytes) { $bytes = [byte[]]@() }
    } else {
        $ms = [System.IO.MemoryStream]::new()
        try {
            $buf = [byte[]]::new(8192)
            $in  = $Request.InputStream
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                if (($ms.Length + $n) -gt $MaxBytes) { & $reject }
                $ms.Write($buf, 0, $n)
            }
            $bytes = $ms.ToArray()
        } finally { $ms.Dispose() }
    }
    $skip = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $skip = 3 }
    return [System.Text.Encoding]::UTF8.GetString($bytes, $skip, $bytes.Length - $skip)
}

function Get-KnownHeadsetsCached {
    # Cached @(Get-KnownHeadsets). Kept as an ORDERED ARRAY (not a hashtable) so the
    # registry's own row order - the drag-and-drop display order set by Set-HeadsetsOrder -
    # is preserved. ID is a stable identity, not a position, so it must not re-derive that
    # order. Cached because the status endpoints resolve every request through the registry
    # now that live status carries no identity columns (ADR-0016), and each headset overlay
    # polls continuously.
    #
    # Keyed on the headsets change counter, NOT on a file mtime. This used to stat
    # data\known_headsets.csv, and after the registry moved into the database
    # (ADR-0017) that was wrong twice over: the mtime never changed again because
    # nothing writes the file, so the cache could never refresh - and once the file
    # stopped being created at all, the existence guard returned an empty list on
    # every call, so the web UI showed no headsets whatsoever.
    try {
        $version = Get-DbTableVersion -Name 'headsets'
    }
    catch {
        return @()
    }

    if (-not $script:knownHeadsetsCache -or $script:knownHeadsetsCacheMtime -ne $version) {
        $script:knownHeadsetsCache      = @(Get-KnownHeadsets)
        $script:knownHeadsetsCacheMtime = $version
    }
    return $script:knownHeadsetsCache
}

function Get-HeadsetInfosCache {
    # Returns a hashtable of live-status rows keyed by headset ID as a string
    # ($null when the status table cannot be read).
    #
    # Keyed on ID, never on Name (ADR-0016): status rows carry no identity columns, and a
    # display name is a mutable label - joining on it made a rename or a DHCP address swap
    # attach one headset's live status to another row until the next write cycle.
    #
    # The cache key is the table's change counter instead of a file mtime. Same purpose:
    # every headset monitoring overlay polls at 1Hz, and the request loop is
    # single-threaded, so without this it would spend most of its time re-reading rows
    # that did not change. Get-DbTableVersion is one indexed scalar read, and the counter
    # only moves when a trigger fires on an actual write.
    try {
        $version = Get-DbTableVersion -Name 'headset_status'
    }
    catch {
        return $null
    }

    if (-not $script:headsetInfosCache -or $script:headsetInfosCacheMtime -ne $version) {
        try {
            $rows = @(Invoke-DbQuery -Name 'status.list')
        }
        catch {
            return $null
        }
        $cache = @{}
        foreach ($r in $rows) {
            $key = [string]$r.ID
            if (-not [string]::IsNullOrWhiteSpace($key)) { $cache[$key] = $r }
        }
        $script:headsetInfosCache      = $cache
        $script:headsetInfosCacheMtime = $version
    }
    return $script:headsetInfosCache
}

function Get-PublishedUsbSnapshot {
    # Returns the last USB snapshot VRMonitor published, or $null when nothing is
    # cabled / nothing has been published yet. Never throws: a USB read must not
    # be able to take down a request handler.
    try {
        $raw = Get-DbKeyValue -Key 'usb_device'
        if (-not $raw) { return $null }
        if ($raw -is [string]) {
            if ($raw -eq 'null' -or [string]::IsNullOrWhiteSpace($raw)) { return $null }
            return ($raw | ConvertFrom-Json)
        }
        return $raw
    } catch {
        return $null
    }
}


# --- lane tables ---------------------------------------------------------------------------
# 'slow'     : handed to the single worker runspace. Everything here touches ADB, the LAN, the
#              internet, a child process or a human, and none of it keeps loop-bound state.
# 'priority' : an operator "stop / kill / shutdown" command. NEVER queued behind slow work: it
#              runs inline on the accept loop, and its handler must stay short (no waits on a
#              human, no unbounded adb call).
# anything else is 'fast' (inline). The default is deliberately fast, so a route added without
# thinking about it keeps the pre-lane behaviour instead of queueing behind a download.
$script:SlowRoutes = @{
    '/api/voice/listen'                  = $true   # starts scrcpy + ffmpeg (about 5 s to first audio)
    '/api/voice/conference'              = $true   # starts a process
    '/api/voice/sounds'                  = $true   # ffmpeg converts an upload / makes a built-in sound
    '/api/voice/sound-file'              = $true   # may make a built-in sound with ffmpeg
    '/api/voice/sound'                   = $true   # ffmpeg push + companion HTTP
    '/api/voice/reduce'                  = $true   # companion HTTP to the headsets
    '/api/voice/enabled'                 = $true   # companion HTTP to the headset
    '/api/voice/levels'                  = $true   # a speaker change is sent to the headsets playing now
    '/api/voice/ready'                   = $true   # companion HTTP to the headsets kept ready (instant press)
    '/api/voice/delivery'                = $true   # GET /voice/status of each target headset (parallel, <= 800 ms)
    '/api/firewall/blocks'               = $true   # GET: bulk read of the firewall rules through CIM (1-2 s on a cache miss)
    '/api/firewall/blocks/remove'        = $true   # POST: Remove-NetFirewallRule per rule + a fresh read
    '/api/browse-folder'                 = $true   # FolderBrowserDialog: waits for a human
    '/api/ffmpeg-update'                 = $true   # GitHub download + unzip
    '/api/mediamtx-update'               = $true
    '/api/scrcpy-update'                 = $true
    '/api/ffmpeg-check-update'           = $true   # GitHub API
    '/api/mediamtx-check-update'         = $true
    '/api/scrcpy-check-update'           = $true
    '/api/gpu-list'                      = $true   # WMI + perf counters
    '/api/wifi-detect'                   = $true   # netsh
    '/api/logs/bundle'                   = $true   # zip of the recent logs, seconds
    '/api/logs/search'                   = $true   # scans a whole log file, bounded 45 s
    '/api/kiosks/scan'                   = $true   # subnet sweep
    '/api/kiosks/push'                   = $true   # CDP over HTTP
    '/api/kiosks/kill-browser'           = $true
    '/api/kiosks/cdp-info'               = $true
    '/api/kiosks/screenshot'             = $true   # Chrome DevTools screenshot, up to 10 s
    '/api/kiosks/power'                  = $true
    '/api/companion-info'                = $true   # HTTP to the headset
    '/api/companion-settings'            = $true
    '/api/headset-keep-awake'            = $true   # companion HTTP or ADB to the headset
    '/api/headset-screen-frame'          = $true   # scrcpy capture, 3-5 s
    '/api/headset-snapshot'              = $true   # ffmpeg RTSP frame or scrcpy capture, up to ~10 s
    '/api/eye-merge/frame'               = $true
    '/api/eye-merge/calibrate'           = $true
    '/api/headset-diag'                  = $true   # adb sections, up to 7 s
    '/api/headset-diag/action'           = $true
    '/api/headset-diag/command'          = $true   # up to 20 s
    '/api/headset-ipd'                   = $true   # may capture a frame
    '/api/headset-settings'              = $true   # GET: adb reads, up to ~45 s when adb hangs
    '/api/headset-settings/apply'        = $true
    '/api/headset-firmware'              = $true
    '/api/headset-storage'               = $true
    '/api/foregroundapp'                 = $true
    '/api/launchapp'                     = $true
    '/api/stopapp'                       = $true
    '/api/uninstallapp'                  = $true
    '/api/update-app'                    = $true
    '/api/installedapps'                 = $true   # ?refresh=1 pulls the package list over adb
    '/api/refresh-headset-apps-cache'    = $true
    '/api/reboot'                        = $true
    '/api/connectwifi'                   = $true
    '/api/enablewifiadb'                 = $true   # adb tcpip re-enumerates USB, ~10 s
    '/api/installadbwifiapk'             = $true
    '/api/installadbautoenable'          = $true   # adb install + grants + tcpip, ~15 s
    '/api/installvrhmcompanion'          = $true   # adb install + grants + provision + tcpip, ~20 s
    '/api/install-ohb'                   = $true   # GitHub download + adb install + grants
    '/api/headset-adb-tools-status'      = $true   # 2x dumpsys package over adb
    '/api/headset-companion-reattach'    = $true   # adb settoken + companion /settings
    '/api/headset-companion-approve'     = $true   # companion HTTP /status + /approve/trust (T4.2)
    '/api/headset-haptics'               = $true   # adb forward + OHB GET
    '/api/headset-haptics/ping'          = $true   # adb token read + OHB POST
    '/api/uninstall-headset-app'         = $true   # adb uninstall
    '/api/headsets/push-wifi'            = $true
    '/api/app-update/check'              = $true   # GitHub API
    '/api/app-update/dev-diff'           = $true   # GitHub compare + raw
    '/api/app-update/import'             = $true   # reads another install's database, copies icons
    '/api/app-update/config-changes'     = $true   # target config_changes.json from GitHub raw
}

$script:PriorityRoutes = @{
    '/api/shutdown-all'    = $true   # power off the headsets (parallel adb, bounded)
    '/api/shutdown'        = $true   # power off one headset
    '/api/power'           = $true   # site-wide restart / shutdown (headsets, kiosks, app, host)
    '/api/app-shutdown'    = $true   # -> Invoke-AppShutdown in the main process
    '/api/app-restart'     = $true
    '/api/host-shutdown'   = $true
    '/api/restartwebserver' = $true
    '/api/stop-scrcpy'     = $true   # the kill button
    '/api/stop-scrcpy-all' = $true
    '/api/voice/ptt/start' = $true   # operator push to talk: must not queue behind slow work
    '/api/voice/ptt/stop'  = $true
    '/api/voice/remote-ptt' = $true  # Stream Deck key down / up for a Talk page (one small kv write)
    '/api/voice/stop-all'  = $true   # emergency stop of every voice session
}

# Routes that restart or power off something (a headset, a kiosk PC, the app, the web server, the
# host PC). A POST to one of them must carry the header X-VRHM-Action: power and come from this
# server's own pages or from a script (Test-VrhmActionRequestAllowed, routes_system.ps1), so a page
# of another site open in the operator's browser cannot fire them; their CORS preflight grants
# nothing. Checked once, by Invoke-HttpRoute, before the handler runs. Answers 403 otherwise.
$script:PowerGuardedRoutes = @{
    '/api/power'           = $true
    '/api/app-shutdown'    = $true
    '/api/app-restart'     = $true
    '/api/host-shutdown'   = $true
    '/api/restartwebserver' = $true
    '/api/shutdown-all'    = $true
    '/api/shutdown'        = $true
    '/api/reboot'          = $true
    '/api/kiosks/power'    = $true
}

# Paths after which config\config.json may have changed and Get-Config re-ran in the runspace
# that served them. The OTHER runspace's $global: values are then stale (adb path after a
# scrcpy update, streaming settings after a save): see Set-WebRouteConfigWritten.
$script:ConfigWriterPattern = '^/api/(config/|[a-z]+-update$|[a-z]+-switch-version$|vqa/|eye-merge/|capture-mode$|benchmark/apply$|appnames/clear$|app-update/import$|app-update/config-decide$)'

function Get-MainProcessList {
    # The main.ps1 console process(es): the one whose menu loop owns Invoke-AppShutdown, and
    # the target of the keystroke injection behind /api/app-shutdown, /api/app-restart,
    # /api/host-shutdown and shutdown-all's "also stop the app".
    #
    # It used to be a full Win32_Process table scan on EVERY such request (1-3 s of the accept
    # loop, right when the operator asked to stop the app). The match is now done by WMI
    # (a LIKE filter), and the answer is cached for the life of this runspace and re-validated
    # by process id + start time, so the second call costs a Get-Process.
    # Returns objects with a ProcessId property, oldest first. Never throws.
    try {
        if ($script:MainProcCache) {
            $alive = $true
            $p = Get-Process -Id $script:MainProcCache.ProcessId -ErrorAction SilentlyContinue
            if (-not $p) { $alive = $false }
            else { try { if ($p.StartTime -ne $script:MainProcCache.StartTime) { $alive = $false } } catch { $alive = $false } }
            if ($alive) { return $script:MainProcCache }
            $script:MainProcCache = $null
        }
        $found = @(Get-WmiObject Win32_Process -Filter "CommandLine LIKE '%main.ps1%'" -ErrorAction Stop |
                   Where-Object { $_.CommandLine -match 'main\.ps1' -and [int]$_.ProcessId -ne $PID } |
                   Sort-Object { $_.CreationDate })
        if ($found.Count -gt 0) {
            $st = $null
            try { $st = (Get-Process -Id $found[0].ProcessId -ErrorAction Stop).StartTime } catch { }
            if ($st) { $script:MainProcCache = [PSCustomObject]@{ ProcessId = [int]$found[0].ProcessId; StartTime = $st } }
        }
        return $found
    } catch {
        return @()
    }
}

function Get-WebRouteLane {
    # 'fast' | 'slow' | 'priority' for one request. Method is not part of the key - no path in
    # the tables is fast under one verb and slow under another. A CORS preflight is always fast.
    param(
        [string]$Method,
        [string]$Path
    )
    if ($Method -eq 'OPTIONS') { return 'fast' }
    if ($script:PriorityRoutes.ContainsKey($Path)) { return 'priority' }
    if ($script:SlowRoutes.ContainsKey($Path)) { return 'slow' }
    return 'fast'
}

function Sync-WebRouteConfig {
    # Called by a lane BEFORE it runs a request. Re-runs Get-Config when the OTHER lane changed
    # the config since this one last looked. -State is the synchronized hashtable both lanes
    # share (keys ConfigGeneration, ConfigWriter); -Lane is 'loop' or 'worker'.
    param(
        [Parameter(Mandatory = $true)] $State,
        [Parameter(Mandatory = $true)] [string]$Lane
    )
    try {
        $gen = [int]$State['ConfigGeneration']
        if ($gen -eq [int]$script:WebRouteConfigSeen) { return }
        $script:WebRouteConfigSeen = $gen
        if ([string]$State['ConfigWriter'] -eq $Lane) { return }
        Get-Config -ConfigFilePath $global:ConfigFilePath | Out-Null
    } catch { }
}

function Set-WebRouteConfigWritten {
    # Called by a lane AFTER a request: when the path can write config, bump the shared
    # generation and record who did, so the other lane refreshes and this one does not.
    param(
        [Parameter(Mandatory = $true)] $State,
        [Parameter(Mandatory = $true)] [string]$Lane,
        [string]$Path
    )
    try {
        if ($Path -and $Path -match $script:ConfigWriterPattern) {
            $State['ConfigWriter']     = $Lane
            $State['ConfigGeneration'] = [int]$State['ConfigGeneration'] + 1
            $script:WebRouteConfigSeen = [int]$State['ConfigGeneration']
        }
    } catch { }
}

# A request that holds its lane at least this long is logged at WARNING ("slow request").
# Diagnostic for the web UI freezes seen on a dedicated server (2026-11-29): the accept loop
# is single-threaded, so one long request (e.g. a response write blocked by a client that
# stopped reading) freezes every page. 1000 ms is far above a normal request (a few ms).
$script:SlowRequestWarnMs = 1000

# Request counters of GET /api/debug/webserver (WebServer.debug_report on): per lane and "METHOD path"
# (static files folded into two keys), count and total / max milliseconds since the server started.
# One per runspace (loop and slow-lane worker each count their own). Never throws.
# Example: Add-WebRequestStat -Context $ctx -Lane 'loop' -Ms 12.5
function Add-WebRequestStat {
    param($Context, [string]$Lane = 'loop', [double]$Ms = 0)
    try {
        if (-not $script:WebRequestStats) { $script:WebRequestStats = @{}; $script:WebRequestStatsSince = [datetime]::UtcNow }
        $p = [string]$Context.Request.Url.LocalPath
        if ($p -match '\.(js|css|png|gif|jpe?g|svg|ico|woff2?|ttf|mp3|wav)$') { $p = '(static asset)' }
        elseif ($p -match '\.html?$' -or $p -eq '/') { $p = '(static page)' }
        $key = $Lane + ' ' + [string]$Context.Request.HttpMethod + ' ' + $p
        $s = $script:WebRequestStats[$key]
        if (-not $s) {
            if ($script:WebRequestStats.Count -ge 400) { return }
            $s = @{ N = [int64]0; Ms = 0.0; Max = 0.0 }; $script:WebRequestStats[$key] = $s
        }
        $s.N++; $s.Ms += $Ms; if ($Ms -gt $s.Max) { $s.Max = $Ms }
    } catch { }
}

function Invoke-HttpRouteGuarded {
    # Per-request guard (S1-1) for BOTH lanes: one failed request must never stop the listener
    # or the worker. A client abort (64/995/1229) is routine and logged at DEBUG.
    # -Lane only labels the slow-request line: 'loop' (accept loop), 'worker' (slow-lane
    # worker runspace) or 'inline' (stranded slow-lane queue served by the accept loop).
    param(
        [Parameter(Mandatory = $true)] $Context,
        [string]$Lane = 'loop'
    )
    $reqWatch = [System.Diagnostics.Stopwatch]::StartNew()
    # The client address is read BEFORE the route: once the response is closed,
    # RemoteEndPoint answers $null and the slow-request line showed "client ,".
    $reqClient = '?'
    try { $reqClient = [string]$Context.Request.RemoteEndPoint.Address } catch { }
    try {
        Invoke-HttpRoute -Context $Context
    } catch {
        $reqMethod = '?'
        $reqPath   = '?'
        try { $reqMethod = $Context.Request.HttpMethod; $reqPath = $Context.Request.Url.LocalPath } catch { }
        $reqLine = "Web server: request failed ($reqMethod $reqPath) after " + $reqWatch.ElapsedMilliseconds + " ms: " + $_.Exception.Message
        if ($_.Exception -is [System.IO.InvalidDataException] -and $_.Exception.Message -eq 'BODY_TOO_LARGE') {
            # Read-RequestBody already answered 413 and closed the response.
            Write-Log $reqLine -Level DEBUG
            return
        }
        if (Test-HttpClientAbort -Exception $_.Exception) {
            Write-Log $reqLine -Level DEBUG
        } else {
            Write-Log $reqLine -Level WARNING
        }
        # Abort, not Close: the response state is unknown at this point.
        try { $Context.Response.Abort() } catch { }
    } finally {
        $reqWatch.Stop()
        Remove-RequestBodyEntry -Request $Context.Request
        $reqMs = $reqWatch.ElapsedMilliseconds
        if ($global:WebServer_debug_report) { Add-WebRequestStat -Context $Context -Lane $Lane -Ms $reqWatch.Elapsed.TotalMilliseconds }
        # Fallback guards a runspace where the script variable is not visible: -ge $null
        # would be true for every request and flood the log.
        $warnMs = 1000
        if ($script:SlowRequestWarnMs -gt 0) { $warnMs = [int]$script:SlowRequestWarnMs }
        if ($reqMs -ge $warnMs) {
            # Every read is guarded: the response may already be closed or aborted.
            $slowMethod = '?'; $slowPath = '?'; $slowStatus = '?'; $slowBytes = '?'
            $slowClient = $reqClient
            if (-not $slowClient) { $slowClient = '?' }
            try { $slowMethod = $Context.Request.HttpMethod } catch { }
            try { $slowPath   = $Context.Request.Url.LocalPath } catch { }
            try { $slowStatus = [string]$Context.Response.StatusCode } catch { }
            try { $slowBytes  = [string]$Context.Response.ContentLength64 } catch { }
            Write-Log ("Web server: slow request $slowMethod $slowPath took $reqMs ms (lane $Lane, client $slowClient, status $slowStatus, $slowBytes bytes)") -Level WARNING
        }
    }
}

# --- route table (S9-3) ------------------------------------------------------------------
# Exact routes, one row per (method, path, handler), folded into "<METHOD> <path>" -> handler
# function and checked first. The @{} literal is case-insensitive, as the -eq comparisons of
# the former if-chain were. Keep the path a quoted literal: the S0-3 route census searches
# the router source for it. A route answering several verbs or paths has one row per pair.
# Lanes are NOT decided here: web_server.ps1 picks the lane from the path
# ($script:SlowRoutes / $script:PriorityRoutes) before dispatch.
$script:RouteTable = @{}
foreach ($routeRow in @(
    ,@('POST',  '/api/renameheadset',                     'Invoke-RouteRenameheadset')
    ,@('POST',  '/api/reorderheadsets',                   'Invoke-RouteReorderheadsets')
    ,@('POST',  '/api/updateip',                          'Invoke-RouteUpdateip')
    ,@('POST',  '/api/recording',                         'Invoke-RouteRecording')
    ,@('GET',   '/api/recording-drive',                   'Invoke-RouteRecordingDrive')
    ,@('GET',   '/api/load-tier',                         'Invoke-RouteLoadTier')
    ,@('GET',   '/api/capture-mode',                      'Invoke-RouteCaptureModeGet')
    ,@('POST',  '/api/capture-mode',                      'Invoke-RouteCaptureModePost')
    ,@('POST',  '/api/removeheadset',                     'Invoke-RouteRemoveheadset')
    ,@('POST',  '/api/reboot',                            'Invoke-RouteReboot')
    ,@('POST',  '/api/shutdown',                          'Invoke-RouteShutdown')
    ,@('POST',  '/api/shutdown-all',                      'Invoke-RouteShutdownAll')
    ,@('GET',   '/api/headset-status',                    'Invoke-RouteHeadsetStatus')
    ,@('GET',   '/api/headset-settings',                  'Invoke-RouteHeadsetSettings')
    ,@('GET',   '/api/headset-firmware',                  'Invoke-RouteHeadsetFirmware')
    ,@('GET',   '/api/headset-diag',                      'Invoke-RouteHeadsetDiag')
    ,@('POST',  '/api/headset-screen-frame',              'Invoke-RouteHeadsetScreenFrame')
    ,@('POST',  '/api/headset-snapshot',                  'Invoke-RouteHeadsetSnapshot')
    ,@('GET',   '/api/eye-merge',                         'Invoke-RouteEyeMerge')
    ,@('GET',   '/api/stream-mask',                       'Invoke-RouteStreamMask')
    ,@('POST',  '/api/eye-merge/frame',                   'Invoke-RouteEyeMergeFrameOrCalibrate')
    ,@('POST',  '/api/eye-merge/calibrate',               'Invoke-RouteEyeMergeFrameOrCalibrate')
    ,@('POST',  '/api/eye-merge/import',                  'Invoke-RouteEyeMergeImportOrEnable')
    ,@('POST',  '/api/eye-merge/enable',                  'Invoke-RouteEyeMergeImportOrEnable')
    ,@('GET',   '/api/headset-ipd',                       'Invoke-RouteHeadsetIpd')
    ,@('POST',  '/api/headset-ipd',                       'Invoke-RouteHeadsetIpd')
    ,@('POST',  '/api/headset-diag/action',               'Invoke-RouteHeadsetDiagAction')
    ,@('POST',  '/api/headset-diag/command',              'Invoke-RouteHeadsetDiagCommand')
    ,@('GET',   '/api/headset-diag/presets',              'Invoke-RouteHeadsetDiagPresets')
    ,@('GET',   '/api/companion-info',                    'Invoke-RouteCompanionInfo')
    ,@('POST',  '/api/companion-settings',                'Invoke-RouteCompanionSettings')
    ,@('GET',   '/api/kiosks',                            'Invoke-RouteKiosks')
    ,@('POST',  '/api/kiosks/add-manual',                 'Invoke-RouteKiosksAddManual')
    ,@('POST',  '/api/kiosks/scan',                       'Invoke-RouteKiosksScan')
    ,@('GET',   '/api/kiosks/networks',                   'Invoke-RouteKiosksNetworks')
    ,@('POST',  '/api/kiosks/update',                     'Invoke-RouteKiosksUpdate')
    ,@('POST',  '/api/kiosks/remove',                     'Invoke-RouteKiosksRemove')
    ,@('POST',  '/api/kiosks/push',                       'Invoke-RouteKiosksPush')
    ,@('POST',  '/api/kiosks/kill-browser',               'Invoke-RouteKiosksKillBrowser')
    ,@('GET',   '/api/kiosks/cdp-info',                   'Invoke-RouteKiosksCdpInfo')
    ,@('POST',  '/api/kiosks/screenshot',                 'Invoke-RouteKiosksScreenshot')
    ,@('POST',  '/api/kiosks/agent-report',               'Invoke-RouteKiosksAgentReport')
    ,@('POST',  '/api/kiosks/power',                      'Invoke-RouteKiosksPower')
    ,@('GET',   '/api/headset-storage',                   'Invoke-RouteHeadsetStorage')
    ,@('POST',  '/api/headset-settings/apply',            'Invoke-RouteHeadsetSettingsApply')
    ,@('POST',  '/api/headset-keep-awake',                'Invoke-RouteHeadsetkeepawake')    # keep headset awake, default ON (T2.1b)
    ,@('POST',  '/api/headset-info-source',              'Invoke-RouteHeadsetinfosource')   # per-headset info source (ADR-0043)
    ,@('POST',  '/api/updateprofile',                     'Invoke-RouteUpdateprofile')
    ,@('GET',   '/api/scrcpyviews',                       'Invoke-RouteScrcpyviews')
    ,@('POST',  '/api/autorestart',                       'Invoke-RouteAutorestart')
    ,@('POST',  '/api/stop-scrcpy',                       'Invoke-RouteStopScrcpy')
    ,@('POST',  '/api/start-scrcpy-all',                  'Invoke-RouteStartScrcpyAll')
    ,@('POST',  '/api/stop-scrcpy-all',                   'Invoke-RouteStopScrcpyAll')
    ,@('GET',   '/api/headsets',                          'Invoke-RouteHeadsets')
    ,@('GET',   '/api/headsets-status',                   'Invoke-RouteHeadsetsStatus')
    ,@('GET',   '/api/battery-history',                   'Invoke-RouteBatteryHistory')
    ,@('GET',   '/api/metric-history',                    'Invoke-RouteMetricHistory')
    ,@('GET',   '/api/accessories',                       'Invoke-RouteAccessories')         # haptic accessory registry (DB only)
    ,@('POST',  '/api/accessory/rename',                  'Invoke-RouteAccessoryRename')     # friendly name edit (DB only)
    ,@('GET',   '/api/headset-haptics',                   'Invoke-RouteHeadsetHaptics')      # OHB status + paired devices, over ADB
    ,@('POST',  '/api/headset-haptics/ping',              'Invoke-RouteHeadsetHapticsPing')  # OHB test effect on one device, over ADB
    ,@('GET',   '/api/favoriteapps',                      'Invoke-RouteFavoriteapps')
    ,@('GET',   '/api/installedapps',                     'Invoke-RouteInstalledapps')
    ,@('POST',  '/api/uninstallapp',                      'Invoke-RouteUninstallapp')
    ,@('POST',  '/api/update-app',                        'Invoke-RouteUpdateApp')
    ,@('POST',  '/api/headset-connection-check',          'Invoke-RouteHeadsetConnectionCheck')
    ,@('GET',   '/api/install-progress',                  'Invoke-RouteInstallProgress')
    ,@('POST',  '/api/install-cancel',                    'Invoke-RouteInstallCancel')
    ,@('POST',  '/api/resolve-app-names',                 'Invoke-RouteResolveAppNames')
    ,@('GET',   '/api/resolve-progress',                  'Invoke-RouteResolveProgress')
    ,@('GET',   '/api/app-update/status',                 'Invoke-RouteAppUpdateStatus')
    ,@('POST',  '/api/app-update/check',                  'Invoke-RouteAppUpdateCheck')
    ,@('POST',  '/api/app-update/dev-diff',               'Invoke-RouteAppUpdateDevDiff')
    ,@('POST',  '/api/app-update/import',                 'Invoke-RouteAppUpdateImport')
    ,@('POST',  '/api/app-update/upload',                 'Invoke-RouteAppUpdateUpload')
    ,@('POST',  '/api/app-update/apply',                  'Invoke-RouteAppUpdateApply')
    ,@('GET',   '/api/app-update/progress',               'Invoke-RouteAppUpdateProgress')
    ,@('POST',  '/api/app-update/cancel',                 'Invoke-RouteAppUpdateCancel')
    ,@('POST',  '/api/app-update/config-changes',         'Invoke-RouteAppUpdateConfigChanges')
    ,@('GET',   '/api/app-update/config-pending',         'Invoke-RouteAppUpdateConfigPending')
    ,@('POST',  '/api/app-update/config-decide',          'Invoke-RouteAppUpdateConfigDecide')
    ,@('GET',   '/api/benchmark/options',                 'Invoke-RouteBenchmarkOptions')
    ,@('POST',  '/api/benchmark/plan',                    'Invoke-RouteBenchmarkPlan')
    ,@('POST',  '/api/benchmark/start',                   'Invoke-RouteBenchmarkStart')
    ,@('POST',  '/api/benchmark/parallel',                'Invoke-RouteBenchmarkParallel')
    ,@('GET',   '/api/benchmark/parallel/result',         'Invoke-RouteBenchmarkParallelResult')
    ,@('GET',   '/api/benchmark/progress',                'Invoke-RouteBenchmarkProgress')
    ,@('POST',  '/api/benchmark/cancel',                  'Invoke-RouteBenchmarkCancel')
    ,@('GET',   '/api/benchmark/result',                  'Invoke-RouteBenchmarkResult')
    ,@('GET',   '/api/benchmark/result.csv',              'Invoke-RouteBenchmarkResultCsv')
    ,@('POST',  '/api/benchmark/clear',                   'Invoke-RouteBenchmarkClear')
    ,@('POST',  '/api/benchmark/recommend',               'Invoke-RouteBenchmarkRecommend')
    ,@('POST',  '/api/benchmark/apply',                   'Invoke-RouteBenchmarkApply')
    ,@('POST',  '/api/update-app-versions',               'Invoke-RouteUpdateAppVersions')
    ,@('GET',   '/api/update-app-versions-progress',      'Invoke-RouteUpdateAppVersionsProgress')
    ,@('POST',  '/api/refresh-headset-apps-cache',        'Invoke-RouteRefreshHeadsetAppsCache')
    ,@('POST',  '/api/installapk',                        'Invoke-RouteInstallapk')
    ,@('POST',  '/api/install-upload',                    'Invoke-RouteInstallUpload')        # opens an upload (file list)
    ,@('POST',  '/api/install-upload/chunk',              'Invoke-RouteInstallUploadChunk')   # one piece of one file
    ,@('GET',   '/api/foregroundapp',                     'Invoke-RouteForegroundapp')
    ,@('POST',  '/api/launchapp',                         'Invoke-RouteLaunchapp')
    ,@('POST',  '/api/stopapp',                           'Invoke-RouteStopapp')
    ,@('POST',  '/api/togglefavorite',                    'Invoke-RouteTogglefavorite')
    ,@('GET',   '/api/detectusbheadset',                  'Invoke-RouteDetectusbheadset')
    ,@('POST',  '/api/enablewifiadb',                     'Invoke-RouteEnablewifiadb')
    ,@('POST',  '/api/installadbwifiapk',                 'Invoke-RouteInstalladbwifiapk')
    ,@('POST',  '/api/installadbautoenable',              'Invoke-RouteInstalladbautoenable')
    ,@('POST',  '/api/installvrhmcompanion',              'Invoke-RouteInstallvrhmcompanion')
    ,@('POST',  '/api/install-ohb',                       'Invoke-RouteInstallohb')
    ,@('GET',   '/api/headset-adb-tools-status',          'Invoke-RouteHeadsetadbtoolsstatus')
    ,@('POST',  '/api/headset-companion-reattach',        'Invoke-RouteHeadsetcompanionreattach')
    ,@('POST',  '/api/headset-companion-autoupdate',      'Invoke-RouteHeadsetcompanionautoupdate')   # per-headset switch (ADR-0054), database only
    ,@('GET',   '/api/headset-companion-approve',         'Invoke-RouteHeadsetcompanionapprove')   # auto-approve state (T4.2)
    ,@('POST',  '/api/headset-companion-approve',         'Invoke-RouteHeadsetcompanionapprove')
    ,@('POST',  '/api/uninstall-headset-app',             'Invoke-RouteUninstallheadsetapp')
    ,@('POST',  '/api/companion/telemetry',               'Invoke-RouteCompaniontelemetry')   # inbound push, fast lane (ADR-0043)
    ,@('POST',  '/api/connectwifi',                       'Invoke-RouteConnectwifi')
    ,@('GET',   '/api/wifi-detect',                       'Invoke-RouteWifiDetect')
    ,@('GET',   '/api/wifi-networks',                     'Invoke-RouteWifiNetworks')
    ,@('POST',  '/api/wifi-networks/upsert',              'Invoke-RouteWifiNetworksUpsert')
    ,@('POST',  '/api/wifi-networks/delete',              'Invoke-RouteWifiNetworksDelete')
    ,@('POST',  '/api/wifi-networks/set-preferred',       'Invoke-RouteWifiNetworksSetPreferred')
    ,@('GET',   '/api/usbdeviceinfo',                     'Invoke-RouteUsbdeviceinfo')
    ,@('POST',  '/api/addheadset',                        'Invoke-RouteAddheadset')
    ,@('POST',  '/api/headsets/register-by-serial',       'Invoke-RouteHeadsetsRegisterBySerial')
    ,@('POST',  '/api/headsets/push-wifi',                'Invoke-RouteHeadsetsPushWifi')
    ,@('GET',   '/api/adb-tools',                         'Invoke-RouteAdbTools')
    ,@('GET',   '/api/adb-wifi-apk/info',                 'Invoke-RouteAdbWifiApkInfo')
    ,@('GET',   '/api/adb-wifi-apk',                      'Invoke-RouteAdbWifiApk')
    ,@('GET',   '/api/headsets/discovered',               'Invoke-RouteHeadsetsDiscovered')
    ,@('POST',  '/api/headsets/discovered/forget',        'Invoke-RouteHeadsetsDiscoveredForget')
    ,@('POST',  '/api/restartmediamtx',                   'Invoke-RouteRestartmediamtx')
    ,@('GET',   '/api/external-streams',                  'Invoke-RouteExternalStreams')
    ,@('POST',  '/api/app-shutdown',                      'Invoke-RouteAppShutdown')
    ,@('POST',  '/api/app-restart',                       'Invoke-RouteAppRestart')
    ,@('POST',  '/api/host-shutdown',                     'Invoke-RouteHostShutdown')
    ,@('POST',  '/api/power',                             'Invoke-RoutePower')
    ,@('POST',  '/api/restartwebserver',                  'Invoke-RouteRestartwebserver')
    ,@('GET',   '/api/vqa/status',                        'Invoke-RouteVqaStatus')
    ,@('POST',  '/api/vqa/apply',                         'Invoke-RouteVqaApply')
    ,@('POST',  '/api/vqa/restore',                       'Invoke-RouteVqaRestore')
    ,@('POST',  '/api/vqa/toggle-auto-apply',             'Invoke-RouteVqaToggleAutoApply')
    ,@('POST',  '/api/vqa/toggle-vqo',                    'Invoke-RouteVqaToggleVqo')
    ,@('GET',   '/api/computer-monitoring',               'Invoke-RouteComputerMonitoring')
    ,@('GET',   '/api/vqa/recommendation',                'Invoke-RouteVqaRecommendation')
    ,@('POST',  '/api/computer-monitoring/force-refresh', 'Invoke-RouteComputerMonitoringForceRefresh')
    ,@('GET',   '/api/openconfig',                        'Invoke-RouteOpenconfig')
    ,@('GET',   '/api/openfolder',                        'Invoke-RouteOpenfolder')
    ,@('POST',  '/api/browse-folder',                     'Invoke-RouteBrowseFolder')
    ,@('GET',   '/api/logs/sources',                      'Invoke-RouteLogsSources')
    ,@('GET',   '/api/logs/bundle',                       'Invoke-RouteLogsBundle')
    ,@('POST',  '/api/logs/bundle/start',                 'Invoke-RouteLogsBundleStart')
    ,@('GET',   '/api/logs/bundle/progress',              'Invoke-RouteLogsBundleProgress')
    ,@('POST',  '/api/logs/bundle/cancel',                'Invoke-RouteLogsBundleCancel')
    ,@('GET',   '/api/logs/bundle/file',                  'Invoke-RouteLogsBundleFile')
    ,@('GET',   '/api/logs/search',                       'Invoke-RouteLogsSearch')
    ,@('GET',   '/api/logs',                              'Invoke-RouteLogs')
    ,@('GET',   '/api/firewall/blocks',                   'Invoke-RouteFirewallBlocksGet')
    ,@('POST',  '/api/firewall/blocks/remove',            'Invoke-RouteFirewallBlocksRemove')
    ,@('GET',   '/api/version',                           'Invoke-RouteVersion')
    ,@('GET',   '/api/debug/webserver',                   'Invoke-RouteWebServerDebug')   # WebServer.debug_report only, this PC only
    ,@('GET',   '/api/appinfo',                           'Invoke-RouteAppinfo')
    ,@('GET',   '/api/appnames',                          'Invoke-RouteAppnames')
    ,@('POST',  '/api/appnames/save',                     'Invoke-RouteAppnamesSave')
    ,@('POST',  '/api/appnames/delete',                   'Invoke-RouteAppnamesDelete')
    ,@('POST',  '/api/appnames/clear',                    'Invoke-RouteAppnamesClear')
    ,@('GET',   '/api/defaultfavorites',                  'Invoke-RouteDefaultfavorites')
    ,@('POST',  '/api/defaultfavorites/toggle',           'Invoke-RouteDefaultfavoritesToggle')
    ,@('POST',  '/api/defaultfavorites/reorder',          'Invoke-RouteDefaultfavoritesReorder')
    ,@('POST',  '/api/favorites/reorder',                 'Invoke-RouteFavoritesReorder')
    ,@('GET',   '/api/config',                            'Invoke-RouteConfig')
    ,@('GET',   '/api/config/defaults',                   'Invoke-RouteConfigDefaults')
    ,@('GET',   '/api/features',                          'Invoke-RouteFeatures')            # which features are on
    ,@('GET',   '/api/shortcuts',                         'Invoke-RouteShortcuts')
    ,@('POST',  '/api/shortcuts',                         'Invoke-RouteShortcutsSet')
    ,@('GET',   '/api/server-info',                       'Invoke-RouteServerInfo')
    ,@('GET',   '/api/gpu-list',                          'Invoke-RouteGpuList')
    ,@('POST',  '/api/config/save',                       'Invoke-RouteConfigSave')
    ,@('POST',  '/api/config/reset',                      'Invoke-RouteConfigReset')
    ,@('GET',   '/api/ffmpeg-version',                    'Invoke-RouteFfmpegVersion')
    ,@('POST',  '/api/ffmpeg-check-update',               'Invoke-RouteFfmpegCheckUpdate')
    ,@('POST',  '/api/ffmpeg-update',                     'Invoke-RouteFfmpegUpdate')
    ,@('GET',   '/api/ffmpeg-list-versions',              'Invoke-RouteFfmpegListVersions')
    ,@('POST',  '/api/ffmpeg-switch-version',             'Invoke-RouteFfmpegSwitchVersion')
    ,@('GET',   '/api/mediamtx-version',                  'Invoke-RouteMediamtxVersion')
    ,@('POST',  '/api/mediamtx-check-update',             'Invoke-RouteMediamtxCheckUpdate')
    ,@('GET',   '/api/mediamtx-list-versions',            'Invoke-RouteMediamtxListVersions')
    ,@('POST',  '/api/mediamtx-switch-version',           'Invoke-RouteMediamtxSwitchVersion')
    ,@('POST',  '/api/mediamtx-update',                   'Invoke-RouteMediamtxUpdate')
    ,@('GET',   '/api/scrcpy-version',                    'Invoke-RouteScrcpyVersion')
    ,@('POST',  '/api/scrcpy-check-update',               'Invoke-RouteScrcpyCheckUpdate')
    ,@('GET',   '/api/scrcpy-list-versions',              'Invoke-RouteScrcpyListVersions')
    ,@('POST',  '/api/scrcpy-switch-version',             'Invoke-RouteScrcpySwitchVersion')
    ,@('POST',  '/api/scrcpy-update',                     'Invoke-RouteScrcpyUpdate')
    ,@('GET',   '/api/timer',                             'Invoke-RouteTimer')
    ,@('GET',   '/api/voice/groups',                      'Invoke-RouteVoiceGroupsGet')
    ,@('POST',  '/api/voice/groups',                      'Invoke-RouteVoiceGroupsPost')
    ,@('POST',  '/api/voice/groups/delete',               'Invoke-RouteVoiceGroupsDelete')
    ,@('POST',  '/api/voice/groups/members',              'Invoke-RouteVoiceGroupsMembers')
    ,@('POST',  '/api/voice/groups/member',               'Invoke-RouteVoiceGroupsMember')
    ,@('POST',  '/api/voice/ptt/start',                   'Invoke-RouteVoicePttStart')
    ,@('POST',  '/api/voice/ptt/stop',                    'Invoke-RouteVoicePttStop')
    ,@('POST',  '/api/voice/ready',                       'Invoke-RouteVoiceReady')
    ,@('POST',  '/api/voice/remote-ptt',                  'Invoke-RouteVoiceRemotePttPost')
    ,@('GET',   '/api/voice/remote-ptt',                  'Invoke-RouteVoiceRemotePttGet')
    ,@('POST',  '/api/voice/stop-all',                    'Invoke-RouteVoiceStopAll')
    ,@('POST',  '/api/voice/enabled',                     'Invoke-RouteVoiceEnabled')        # push to talk on / off for one headset
    ,@('POST',  '/api/voice/listen',                      'Invoke-RouteVoiceListen')
    ,@('POST',  '/api/voice/operator',                    'Invoke-RouteVoiceOperator')       # operator name of a device (unique random name)
    ,@('GET',   '/api/voice/operator-names',              'Invoke-RouteVoiceOperatorNamesGet')    # random operator names (dice)
    ,@('POST',  '/api/voice/operator-names',              'Invoke-RouteVoiceOperatorNamesAdd')
    ,@('POST',  '/api/voice/operator-names/delete',       'Invoke-RouteVoiceOperatorNamesDelete')
    ,@('POST',  '/api/voice/operator-names/reset',        'Invoke-RouteVoiceOperatorNamesReset')  # back to the built-in list
    ,@('POST',  '/api/voice/operator/scope',              'Invoke-RouteVoiceOperatorScope')  # limits an operator to one group
    ,@('POST',  '/api/voice/conference',                  'Invoke-RouteVoiceConference')     # players of a group (or all) hear each other
    ,@('GET',   '/api/voice/my-operator',                 'Invoke-RouteVoiceMyOperator')     # operator of the Talk page of the calling PC
    ,@('GET',   '/api/voice/sounds',                      'Invoke-RouteVoiceSounds')         # sounds: built-in, uploaded, chosen
    ,@('POST',  '/api/voice/sounds',                      'Invoke-RouteVoiceSoundAdd')       # upload a sound (converted by ffmpeg)
    ,@('POST',  '/api/voice/sounds/delete',               'Invoke-RouteVoiceSoundDelete')
    ,@('GET',   '/api/voice/sound-file',                  'Invoke-RouteVoiceSoundFile')      # the WAV of a sound (preview)
    ,@('POST',  '/api/voice/sound',                       'Invoke-RouteVoiceSoundPlay')      # announcement sound in the headsets
    ,@('GET',   '/api/voice/listen-target',               'Invoke-RouteVoiceListenTarget')
    ,@('GET',   '/api/voice/state',                       'Invoke-RouteVoiceState')
    ,@('GET',   '/api/voice/levels',                      'Invoke-RouteVoiceLevels')         # voice levels of the headsets (Talk page sliders)
    ,@('POST',  '/api/voice/levels',                      'Invoke-RouteVoiceLevelsSet')
    ,@('POST',  '/api/voice/reduce',                      'Invoke-RouteVoiceReduce')         # voice quieter on the headset next to the operator
    ,@('GET',   '/api/voice/delivery',                    'Invoke-RouteVoiceDelivery')
    ,@('GET',   '/api/voice/config',                      'Invoke-RouteVoiceConfig')
    ,@('GET',   '/api/voice/ca.crt',                      'Invoke-RouteVoiceCaCertificate')
)) { $script:RouteTable[$routeRow[0] + ' ' + $routeRow[1]] = $routeRow[2] }

# Prefix routes, tried in this order after an exact miss. Method '' = any verb. Each entry
# carries either Like (a -like pattern) or Match (a -match regex), the operator the former
# chain used for it. Anything still unmatched is a static file (Invoke-RouteStaticFile).
$script:RoutePrefixes = @(
    @{ Method = '';    Like = '/api/recordings/*';      Handler = 'Invoke-RouteRecordings' }
    @{ Method = 'GET'; Match = '^/proxy/mediamtx(/.*)$'; Handler = 'Invoke-RouteMediaMtxProxy' }
)

# What a disabled feature takes away from the web server (Test-FeatureEnabled). Routes: exact paths, or a
# prefix ending with '/'. Pages: sent to feature_disabled.html. Quiet: routes polled by things that are not a
# page (Stream Deck, kiosk agents) keep their shape with an empty answer, so nothing retries or fails.
# The voice and VQA routes refuse by themselves (their status / config routes must keep answering).
$script:FeatureGates = @{
    kiosks = @{
        Routes = @('/api/kiosks', '/api/kiosks/')
        Pages  = @('/kiosk_screens.html')
        Quiet  = @{ '/api/kiosks' = '{"ok":true,"kiosks":[]}'; '/api/kiosks/agent-report' = '{"ok":true,"command":null}' }
    }
    talk   = @{ Routes = @(); Pages = @('/vrhm_talk.html', '/talk_trust.html'); Quiet = @{} }
    apps   = @{
        Routes = @('/api/favoriteapps', '/api/togglefavorite', '/api/favorites/reorder', '/api/defaultfavorites', '/api/defaultfavorites/',
                   '/api/appnames', '/api/appnames/', '/api/installedapps', '/api/refresh-headset-apps-cache', '/api/uninstallapp',
                   '/api/update-app', '/api/update-app-versions', '/api/update-app-versions-progress', '/api/resolve-app-names', '/api/resolve-progress',
                   '/api/installapk', '/api/install-upload', '/api/install-upload/', '/api/install-progress', '/api/install-cancel',
                   '/api/launchapp', '/api/stopapp', '/api/foregroundapp')
        Pages  = @('/headsets_apps_manager.html', '/known_apps_manager.html')
        Quiet  = @{ '/api/favoriteapps' = '[]'; '/api/installedapps' = '[]' }
    }
}
# The same table by path, for one lookup per request.
$script:FeatureOfPath = @{}
$script:FeatureOfPrefix = @{}
foreach ($gateName in @($script:FeatureGates.Keys)) {
    foreach ($gatePath in @($script:FeatureGates[$gateName].Routes) + @($script:FeatureGates[$gateName].Pages)) {
        if ($gatePath.EndsWith('/')) { $script:FeatureOfPrefix[$gatePath] = $gateName } else { $script:FeatureOfPath[$gatePath] = $gateName }
    }
}
Remove-Variable -Name gateName, gatePath -ErrorAction SilentlyContinue

function Get-DisabledFeatureOfPath {
    # Name of the disabled feature a request path belongs to, '' when the request may go on.
    # Example: Get-DisabledFeatureOfPath -Path '/api/kiosks/push'   # -> kiosks while Kiosks.enabled is false
    param([string]$Path)
    $name = $script:FeatureOfPath[$Path]
    if (-not $name) {
        foreach ($prefix in $script:FeatureOfPrefix.Keys) {
            if ($Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { $name = $script:FeatureOfPrefix[$prefix]; break }
        }
    }
    if ($name -and -not (Test-FeatureEnabled -Name $name)) { return $name }
    return ''
}

function Send-FeatureDisabledResponse {
    # Answer of a request that belongs to a disabled feature: the quiet body, a redirect for a page, else 404 JSON.
    param([Parameter(Mandatory = $true)] $Context, [Parameter(Mandatory = $true)][string]$Feature)
    $response = $Context.Response
    $path = $Context.Request.Url.LocalPath
    $gate = $script:FeatureGates[$Feature]
    try {
        if ($gate.Quiet.ContainsKey($path)) {
            Send-JsonResponse -Response $response -Raw $gate.Quiet[$path]
        } elseif ($gate.Pages -contains $path) {
            $response.StatusCode = 302
            $response.Headers.Add('Location', '/feature_disabled.html?feature=' + $Feature)
            $response.Headers.Add('Cache-Control', 'no-store')
        } else {
            Send-JsonResponse -Response $response -StatusCode 404 -Body @{ ok = $false; error = ("The feature '{0}' is disabled in the configuration" -f $Feature); featureDisabled = $Feature }
        }
    } catch { } finally { Close-HttpResponse -Response $response }
}

function Invoke-HttpRoute {
    # Dispatch one request (S9-3): CORS preflight, then the exact table, then the prefix list,
    # then the static files. Each handler owns $response.Close() and leaves with `return`.
    # Handlers read these from the caller's scope (web_server.ps1's script scope on the accept
    # loop, the worker block's locals in the slow lane), never through a parameter:
    #   $adbPath $adbPort $apkPath $apkPackage $websitePath $mimeTypes $lanNetworks $PidFile
    #   $ScriptPath $ConfigFilePath $port (web server port, /api/appinfo only), and - for the
    #   fast-only job routes - $installJobBlock $resolveJobBlock $updateVersionsJobBlock
    #   $benchmarkJobBlock $benchmarkParallelJobBlock $logBundleJobBlock.
    # Script-scope state they own (loop-bound, hence fast routes): $script:installJobs,
    #   resolveJob/resolveProgFile, updateVersionsJob/ProgFile/HeadsetName, benchmarkJob/
    #   benchmarkProgFile, logBundleJobs, AsyncSends, DeferredResponses, PendingBodies; per-runspace caches: appInfoCache/At,
    #   HeadsetIpdMemo, timerStatusMemo.
    param([Parameter(Mandatory = $true)] $Context)

    # Locals are $route* on purpose: handlers see this scope (dynamic scoping), so a plain
    # $path or $method here could leak into a handler that reads one before assigning it.
    $routeMethod = $Context.Request.HttpMethod
    $routePath   = $Context.Request.Url.LocalPath
    if ($routeMethod -eq 'OPTIONS') { Invoke-RouteCorsPreflight -Context $Context; return }

    # Power routes: CSRF guard first (see $script:PowerGuardedRoutes).
    if ($routeMethod -eq 'POST' -and $script:PowerGuardedRoutes.ContainsKey($routePath)) {
        $routeGuard = Test-VrhmActionRequestAllowed -Headers $Context.Request.Headers -HostHeader (Get-RequestSiteHost -Request $Context.Request) -Action 'power'
        if (-not $routeGuard.Allowed) {
            $routeClient = ''
            try { $routeClient = [string]$Context.Request.RemoteEndPoint.Address } catch { }
            Write-Log ("{0} refused ({1}, origin '{2}') from {3}" -f $routePath, $routeGuard.Reason, [string]$Context.Request.Headers['Origin'], $routeClient) -Level WARNING
            $routeHint = if ($routeGuard.Reason -eq 'missing action header') { " (send the header 'X-VRHM-Action: power')" } else { '' }
            try { Send-JsonResponse -Response $Context.Response -StatusCode 403 -NoCors -Body @{ ok = $false; error = ('forbidden: ' + $routeGuard.Reason + $routeHint) } } catch { }
            Close-HttpResponse -Response $Context.Response
            return
        }
    }

    # Voice routes: refuse a request another site's page made the browser send (Test-VoiceRequestAllowed).
    if ($routeMethod -eq 'POST' -and $routePath -like '/api/voice/*') {
        $voiceGuard = Test-VoiceRequestAllowed -Headers $Context.Request.Headers -HostHeader (Get-RequestSiteHost -Request $Context.Request)
        if (-not $voiceGuard.Allowed) {
            $routeClient = ''
            try { $routeClient = [string]$Context.Request.RemoteEndPoint.Address } catch { }
            Write-Log ("{0} refused ({1}, origin '{2}') from {3}" -f $routePath, $voiceGuard.Reason, [string]$Context.Request.Headers['Origin'], $routeClient) -Level WARNING
            try { Send-JsonResponse -Response $Context.Response -StatusCode 403 -NoCors -Body @{ ok = $false; error = ('forbidden: ' + $voiceGuard.Reason) } } catch { }
            Close-HttpResponse -Response $Context.Response
            return
        }
    }

    $routeOff = Get-DisabledFeatureOfPath -Path $routePath
    if ($routeOff) { Send-FeatureDisabledResponse -Context $Context -Feature $routeOff; return }

    $routeHandler = $script:RouteTable[$routeMethod + ' ' + $routePath]
    if (-not $routeHandler) {
        foreach ($routeEntry in $script:RoutePrefixes) {
            if ($routeEntry.Method -and $routeMethod -ne $routeEntry.Method) { continue }
            if ($routeEntry.Like) { $routeHit = $routePath -like $routeEntry.Like } else { $routeHit = $routePath -match $routeEntry.Match }
            if ($routeHit) { $routeHandler = $routeEntry.Handler; break }
        }
    }
    if (-not $routeHandler) { $routeHandler = 'Invoke-RouteStaticFile' }
    & $routeHandler -Context $Context
}

function Invoke-RouteCorsPreflight {
    # OPTIONS on any path (CORS preflight)
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response

    # The firewall and power routes grant no cross-origin access at all: a bare 204, no CORS headers.
    if ($Context.Request.Url.LocalPath -notlike '/api/firewall/*' -and -not $script:PowerGuardedRoutes.ContainsKey($Context.Request.Url.LocalPath)) {
        $response.Headers.Add('Access-Control-Allow-Origin', '*')
        $response.Headers.Add('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        $response.Headers.Add('Access-Control-Allow-Headers', 'Content-Type')
    }
    $response.StatusCode = 204
    Close-HttpResponse -Response $response
    return
}

# --- route handlers (S9-3) -----------------------------------------------------------------
# The Invoke-Route* handlers live in per-domain files under routes\, dot-sourced HERE so they
# land in the same scope as the dispatcher on either lane (web_server.ps1 and the slow-lane
# worker both dot-source this file). Dot-sourcing adds no scope: a handler still reads the
# $script:* state and the caller's $adbPath / $PidFile / ... exactly as before the split.
# An explicit list, not a glob: a missing file must fail the load loudly (web_server.ps1 stops,
# the worker reports $state.Error and slow routes run inline) rather than answer 404s. The
# S0-3 route census (20_webpages.ps1) reads every .ps1 under modules\Pode_WebServer.
foreach ($routeFileName in @(
    'routes_headsets.ps1'
    'routes_streams.ps1'
    'routes_diag.ps1'
    'routes_eye_merge.ps1'
    'routes_kiosks.ps1'
    'routes_apps.ps1'
    'routes_usb.ps1'
    'routes_wifi.ps1'
    'routes_benchmark.ps1'
    'routes_update.ps1'
    'routes_recordings.ps1'
    'routes_vqa.ps1'
    'routes_config.ps1'
    'routes_binaries.ps1'
    'routes_timer.ps1'
    'routes_system.ps1'
    'routes_voice.ps1'
    'routes_static.ps1'
)) {
    $routeFilePath = Join-Path (Join-Path $PSScriptRoot 'routes') $routeFileName
    if (-not (Test-Path -LiteralPath $routeFilePath)) { throw "Web route file not found: $routeFilePath" }
    . $routeFilePath
}
# Every handler the tables name must exist now, or a request would fail at dispatch time.
foreach ($routeHandlerName in @(@($script:RouteTable.Values) + @($script:RoutePrefixes | ForEach-Object { $_.Handler }) + 'Invoke-RouteStaticFile')) {
    if (-not (Test-Path -LiteralPath ('function:' + $routeHandlerName))) { throw "Web route handler not defined: $routeHandlerName" }
}
Remove-Variable -Name routeFileName, routeFilePath, routeHandlerName -ErrorAction SilentlyContinue
