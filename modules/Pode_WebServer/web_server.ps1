# VR Headset Manager - Static Web Server
# Serves all files under the /website folder over HTTP using System.Net.HttpListener.
# Does NOT require admin - relies on the URL ACL registered once by computer_setup.ps1:
#   netsh http add urlacl url=http://+:<port>/ user=Everyone
# Launched as a standalone PowerShell process (started by Start-WebServer, scripts_init.ps1).
#
# URL: http://<host-ip>:<port>/video_monitor.html

param(
    [string]$ScriptPath,
    [string]$ConfigFilePath,
    [string]$PidFile,
    [string]$LogFolder,
    [string]$LogFile
)

# Resolve project root: prefer passed -ScriptPath, otherwise navigate up from this script's location
if (-not $ScriptPath) {
    # This file is at modules\Pode_WebServer\web_server.ps1 -> go up 2 levels
    $ScriptPath = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
}

if (-not $ConfigFilePath) {
    $ConfigFilePath = Join-Path $ScriptPath "config\config.json"
}

# Set globals needed by Write-Log and other modules before dot-sourcing scripts_init
$global:ScriptPath      = $ScriptPath
$global:ConfigFilePath  = $ConfigFilePath
if ($LogFolder) { $global:logFolder = $LogFolder }
if ($LogFile)   { $global:logFile   = $LogFile   }

# Import all modules (same pattern as VRMonitor job in headsets_monitoring.ps1)
# Flag prevents scripts_init from launching another web server or running computer setup
$global:IsWebServerProcess = $true
$scripts_init = Join-Path $ScriptPath "modules\scripts_init.ps1"
if (Test-Path -LiteralPath $scripts_init) {
    . $scripts_init
} else {
    Write-Host "[WebServer] ERROR: scripts_init.ps1 not found at: $scripts_init" -ForegroundColor Red
    exit 1
}

$websitePath = Join-Path $ScriptPath "website"

# P/Invoke type for injecting keystrokes into the main process console (used by /api/app-shutdown)
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class VrmConsoleInput {
    [DllImport("kernel32.dll")] public static extern bool FreeConsole();
    [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint dwProcessId);
    [DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int nStdHandle);
    [DllImport("kernel32.dll")] public static extern bool WriteConsoleInput(
        IntPtr hConsoleInput, INPUT_RECORD[] lpBuffer, uint nLength, out uint lpNumberOfEventsWritten);
    [StructLayout(LayoutKind.Explicit, CharSet=CharSet.Unicode)]
    public struct INPUT_RECORD {
        [FieldOffset(0)] public short EventType;
        [FieldOffset(4)] public KEY_EVENT_RECORD KeyEvent;
    }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    public struct KEY_EVENT_RECORD {
        public int bKeyDown;
        public short wRepeatCount;
        public short wVirtualKeyCode;
        public short wVirtualScanCode;
        public char UnicodeChar;
        public int dwControlKeyState;
    }
    public static bool InjectKey(uint pid, char ch, short vk) {
        FreeConsole();
        if (!AttachConsole(pid)) return false;
        IntPtr hIn = GetStdHandle(-10);
        var records = new INPUT_RECORD[2];
        records[0].EventType = 1;
        records[0].KeyEvent.bKeyDown = 1;
        records[0].KeyEvent.wRepeatCount = 1;
        records[0].KeyEvent.wVirtualKeyCode = vk;
        records[0].KeyEvent.UnicodeChar = ch;
        records[1] = records[0];
        records[1].KeyEvent.bKeyDown = 0;
        uint written;
        bool ok = WriteConsoleInput(hIn, records, 2, out written);
        FreeConsole();
        return ok;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct CONSOLE_SELECTION_INFO { public uint dwFlags; public short X; public short Y; public short Left; public short Top; public short Right; public short Bottom; }
    [DllImport("kernel32.dll")] public static extern bool GetConsoleSelectionInfo(out CONSOLE_SELECTION_INFO info);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    // Text selected with the mouse in a console window pauses the program that writes to it.
    // Ends the selection (Esc to that window) and returns true when there was one.
    public static bool CancelSelection(uint pid) {
        FreeConsole();
        if (!AttachConsole(pid)) return false;
        CONSOLE_SELECTION_INFO info;
        bool selecting = GetConsoleSelectionInfo(out info) && (info.dwFlags & 1) != 0;
        IntPtr hWnd = GetConsoleWindow();
        FreeConsole();
        if (!selecting || hWnd == IntPtr.Zero) return false;
        return PostMessage(hWnd, 0x0100, (IntPtr)0x1B, (IntPtr)0x00010001)
            && PostMessage(hWnd, 0x0101, (IntPtr)0x1B, (IntPtr)unchecked((int)0xC0010001));
    }
    // Writes every character of "text" (each as a down+up pair) plus an optional
    // trailing Enter, as ONE WriteConsoleInput call within a SINGLE
    // AttachConsole/FreeConsole cycle. Doing this in one shot (instead of one
    // InjectKey call per character) avoids the race between repeated
    // attach/detach cycles that can drop or reorder keystrokes when several
    // characters must land together as one line (e.g. "00" + Enter).
    public static bool InjectKeys(uint pid, string text, bool withEnter) {
        FreeConsole();
        if (!AttachConsole(pid)) return false;
        IntPtr hIn = GetStdHandle(-10);
        int charCount = text.Length + (withEnter ? 1 : 0);
        var records = new INPUT_RECORD[charCount * 2];
        int idx = 0;
        for (int i = 0; i < text.Length; i++) {
            char ch = text[i];
            // Low byte only: the high byte is the shift state (0x0130 for '0' on an AZERTY keyboard),
            // and a key code above 255 makes [Console]::ReadKey throw in the target process.
            short vk = (short)(VkKeyScan(ch) & 0xFF);
            records[idx].EventType = 1;
            records[idx].KeyEvent.bKeyDown = 1;
            records[idx].KeyEvent.wRepeatCount = 1;
            records[idx].KeyEvent.wVirtualKeyCode = vk;
            records[idx].KeyEvent.UnicodeChar = ch;
            records[idx + 1] = records[idx];
            records[idx + 1].KeyEvent.bKeyDown = 0;
            idx += 2;
        }
        if (withEnter) {
            records[idx].EventType = 1;
            records[idx].KeyEvent.bKeyDown = 1;
            records[idx].KeyEvent.wRepeatCount = 1;
            records[idx].KeyEvent.wVirtualKeyCode = 0x0D;
            records[idx].KeyEvent.UnicodeChar = (char)13;
            records[idx + 1] = records[idx];
            records[idx + 1].KeyEvent.bKeyDown = 0;
        }
        uint written;
        bool ok = WriteConsoleInput(hIn, records, (uint)records.Length, out written);
        FreeConsole();
        return ok;
    }
    [DllImport("user32.dll")] public static extern short VkKeyScan(char ch);
}
'@

# Read port, enabled flag, and ADB settings from config.json
$port       = 8080
$enabled    = $true
$adbPath    = $null
# Classic WiFi ADB port (ADB.adbPort_default). This literal is ONLY the last-resort value for a
# config.json that cannot be read below: this file runs before Get-Config (and Get-ClassicAdbPort)
# is available, and the read right below replaces it in every normal start.
$adbPort    = 5555
$apkPath    = $null
$apkPackage = 'tdg.oculuswirelessadb'
try {
    $cfg = Get-Content -LiteralPath $ConfigFilePath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    if ($null -ne $cfg.WebServer.port)        { $port    = [int]$cfg.WebServer.port }
    if ($null -ne $cfg.WebServer.enabled)     { $enabled = [bool]$cfg.WebServer.enabled }
    if ($cfg.ADB.folder) {
        $adbPath = Join-Path (Join-Path $ScriptPath 'sources') $cfg.ADB.folder | Join-Path -ChildPath 'adb.exe'
    }
    if ($null -ne $cfg.ADB.adbPort_default)   { $adbPort = [int]$cfg.ADB.adbPort_default }
    if ($cfg.apk.adbWirelessActivatorFolder -and $cfg.apk.adbWirelessActivatorApk) {
        $apkPath = Join-Path (Join-Path $ScriptPath 'sources') $cfg.apk.adbWirelessActivatorFolder |
                   Join-Path -ChildPath $cfg.apk.adbWirelessActivatorApk
    }
    if ($cfg.apk.adbWirelessActivatorPackageName) { $apkPackage = $cfg.apk.adbWirelessActivatorPackageName }
} catch {
    Write-Log ($msg.WebServerConfigReadFailed -f $port) -Level WARNING
}

if (-not $enabled) {
    Write-Log $msg.WebServerDisabled -Level WARNING
    exit 0
}

if (-not (Test-Path -LiteralPath $websitePath)) {
    Write-Log ($msg.WebServerWebsiteFolderNotFound -f $websitePath) -Level ERROR
    exit 1
}

# MIME type map
$mimeTypes = @{
    '.html' = 'text/html; charset=utf-8'
    '.htm'  = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.png'  = 'image/png'
    '.jpg'  = 'image/jpeg'
    '.jpeg' = 'image/jpeg'
    '.gif'  = 'image/gif'
    '.svg'  = 'image/svg+xml'
    '.ico'  = 'image/x-icon'
    '.woff' = 'font/woff'
    '.woff2'= 'font/woff2'
    '.ttf'  = 'font/ttf'
    '.txt'  = 'text/plain; charset=utf-8'
    '.zip'  = 'application/zip'
    # The toolbox downloads: an exe, the Linux kiosk script, the basic Windows
    # kiosk script and its readme are all served straight off website\, so they
    # need a type here or they fall back to application/octet-stream.
    '.exe'  = 'application/octet-stream'
    '.ps1'  = 'text/plain; charset=utf-8'
    '.sh'   = 'text/plain; charset=utf-8'
    '.md'   = 'text/plain; charset=utf-8'
    '.apk'  = 'application/vnd.android.package-archive'
    '.mkv'  = 'video/x-matroska'
    '.mp4'  = 'video/mp4'
}

# The route surface (Invoke-HttpRoute, the response helpers, the lane tables). Dot-sourced here
# AND by the slow-lane worker runspace (ADR-0019): the same code runs on either lane.
$webRoutes = Join-Path $ScriptPath 'modules\Pode_WebServer\web_routes.ps1'
if (Test-Path -LiteralPath $webRoutes) {
    . $webRoutes
} else {
    Write-Host "[WebServer] ERROR: web_routes.ps1 not found at: $webRoutes" -ForegroundColor Red
    exit 1
}









# Show LAN URLs. Reuses Get-PrivateNetworks (network_scanner.ps1, already dot-sourced via
# scripts_init.ps1 above) so this startup log stays consistent with the console menu and
# Wait-ForValidNetwork - excludes APIPA, virtual/hypervisor adapters, and (critically) any
# adapter whose link is actually down, so a disconnected NIC's leftover static IP is never
# logged as a reachable URL.
$lanNetworks = @(Get-PrivateNetworks)

Write-Log ($msg.WebServerStartingOnPort -f $port) -Level INFO
Write-Log ($msg.WebServerServingFrom -f $websitePath) -Level DEBUG
if ($lanNetworks.Count -gt 0) {
    if ($global:MdnsResponder_enabled -and $global:MdnsResponder_hostname) {
        Write-Log ("  http://" + $global:MdnsResponder_hostname + ".local:" + $port + "/ [mDNS]") -Level INFO
    }
    foreach ($net in $lanNetworks) {
        $label = if ($net.IsWifi) { "[WiFi]" } else { "[LAN]" }
        Write-Log ($msg.WebServerLinkLine -f $net.IPAddress, $port, $label) -Level INFO
    }
} else {
    Write-Log $msg.WebServerNoLanAddress -Level WARNING
}

# Boost this process priority above Normal so the single-threaded request loop
# is not starved when scrcpy/ffmpeg/mediamtx saturate the host. AboveNormal (not
# High) preserves scheduling fairness for the streaming workload.
try { (Get-Process -Id $PID).PriorityClass = 'AboveNormal' } catch {}

# Start HttpListener
# Requires URL ACL pre-registered by computer_setup.ps1:
#   netsh http add urlacl url=http://+:<port>/ user=Everyone
$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://+:$port/")
try {
    $listener.Start()
} catch {
    Write-Log ($msg.WebServerListenerFailed -f $port) -Level ERROR
    Write-Log $msg.WebServerUrlAclHint -Level WARNING
    Write-Log ($msg.WebServerListenerError -f $_) -Level ERROR
    # Only release the lock if it is OURS. A losing racer must never delete the
    # winner's pid file - that used to leave the running server unclaimed and made
    # the watchdog spawn yet another competitor.
    if ($PidFile -and (Test-Path -LiteralPath $PidFile)) {
        $ownedRaw = Get-Content -LiteralPath $PidFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($ownedRaw -and $ownedRaw.Trim() -eq "$PID") {
            Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        }
    }
    exit 1
}

# Claim the lock file only once the port is actually bound, so data\webserver.pid
# never points at a process that failed to become the web server.
if ($PidFile) {
    try { Write-FileWithoutBom -Path $PidFile -Content ([string]$PID) } catch { }
}

Write-Log ($msg.WebServerListening -f $port) -Level SUCCESS

# The Talk page over HTTPS, in parallel on its own port (https_talk.ps1, ADR-0052). Its own threads;
# a failure is logged and never affects this HTTP server.
Sync-TalkHttpsServer -HttpPort $port | Out-Null

# Tracks active install background jobs by jobId
$script:installJobs = @{}

# mtime-based cache for known_headsets.csv (mirrors $script:headsetInfosCache pattern)
$script:knownHeadsetsCache      = $null
$script:knownHeadsetsCacheMtime = $null

# Live-status cache, keyed by headset ID. Invalidated by the headset_status
# change counter rather than a file mtime (the name of the second variable is
# kept so the two stay obviously paired).
$script:headsetInfosCache      = $null
$script:headsetInfosCacheMtime = $null





# Background job script block for async app installs.
# Runs in a NEW PowerShell process - no access to web server functions.
# Calls adb.exe directly and writes progress JSON to a temp file.
$installJobBlock = {
    param(
        [string]$adbExe,
        [string]$deviceId,
        [string]$installPath,
        [bool]$isFolder,
        [string]$obbPath,
        [string]$pkgName,
        [string]$progressFile,
        [bool]$cleanupApk
    )

    function Set-InstProg {
        param([string]$step, [int]$pct=0, [string]$file='', [string]$err='', [int]$pid2=0,
              [double]$obbMB=0, [double]$totalSec=0, [double]$obbSec=0, [double]$bwMBs=0)
        # ConvertTo-Json escapes quotes, backslashes (Windows paths) and newlines; the
        # interpolated string used to break on any of them, so the progress file went bad.
        $json = ConvertTo-Json -InputObject ([ordered]@{ step = $step; pct = $pct; file = $file; error = $err; adbPid = $pid2;
                obbMB = $obbMB; totalSec = $totalSec; obbSec = $obbSec; bwMBs = $bwMBs }) -Compress
        try { [System.IO.File]::WriteAllText($progressFile, $json) } catch {}
    }

    function Run-AdbExe {
        # $TimeoutSec bounds the wait. An unbounded WaitForExit() here meant a wedged
        # "adb install" or "shell mkdir" hung the whole install job with nothing able
        # to recover it - the operator saw a progress bar frozen at a step forever and
        # the only way out was /api/install-cancel. 15 minutes is generous enough for a
        # large install over WiFi ADB while still being finite.
        param([string]$args2, [int]$TimeoutSec = 900)
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName               = $adbExe
        $psi.Arguments              = $args2
        $psi.UseShellExecute        = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        $psi.CreateNoWindow         = $true
        $proc = [System.Diagnostics.Process]::new()
        $proc.StartInfo = $psi
        $proc.Start() | Out-Null
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
            try { $proc.Kill() } catch {}
            return @{ ExitCode = -2; Output = "adb timed out after $TimeoutSec s"; Ok = $false }
        }
        $out = $outTask.GetAwaiter().GetResult()
        $err = $errTask.GetAwaiter().GetResult()
        return @{ ExitCode = $proc.ExitCode; Output = "$out $err".Trim(); Ok = ($proc.ExitCode -eq 0) }
    }

    try {
        $installStart = [datetime]::UtcNow
        Set-InstProg 'apk_installing' 0

        # Resolve APK path
        $apkPath = if ($isFolder) {
            $apks = @(Get-ChildItem -LiteralPath $installPath -Filter '*.apk' -File -ErrorAction SilentlyContinue)
            if ($apks.Count -eq 0) { Set-InstProg 'error' 0 '' 'No APK file found in folder'; return }
            $apks[0].FullName
        } else { $installPath }

        # Install APK
        $r = Run-AdbExe "-s `"$deviceId`" install -r `"$apkPath`""
        if (-not $r.Ok -or $r.Output -match 'Failure|INSTALL_FAILED') {
            $detail = if ($r.Output -match '(INSTALL_FAILED_\S+)') { $Matches[1] } else { 'APK install failed' }
            Set-InstProg 'error' 0 '' $detail
            if ($cleanupApk -and (Test-Path -LiteralPath $installPath)) { Remove-Item -LiteralPath $installPath -Force -ErrorAction SilentlyContinue }
            return
        }
        if ($cleanupApk -and (Test-Path -LiteralPath $installPath)) { Remove-Item -LiteralPath $installPath -Force -ErrorAction SilentlyContinue }

        Set-InstProg 'apk_done' 100

        # OBB push (folder mode only, when OBB subfolder exists)
        $obbMB   = 0
        $obbSec  = 0
        $bwMBs   = 0
        if ($isFolder -and $obbPath -and (Test-Path -LiteralPath $obbPath -PathType Container)) {
            $obbSizeBytes = (Get-ChildItem -LiteralPath $obbPath -Recurse -File -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum).Sum
            $obbMB = [math]::Round($obbSizeBytes / 1MB, 1)

            Run-AdbExe "-s `"$deviceId`" shell mkdir -p /sdcard/Android/obb/$pkgName" | Out-Null

            $psi2 = [System.Diagnostics.ProcessStartInfo]::new()
            $psi2.FileName               = $adbExe
            $psi2.Arguments              = "-s `"$deviceId`" push `"$obbPath`" /sdcard/Android/obb/$pkgName"
            $psi2.UseShellExecute        = $false
            $psi2.RedirectStandardOutput = $true
            $psi2.RedirectStandardError  = $true
            $psi2.CreateNoWindow         = $true
            $pushProc = [System.Diagnostics.Process]::new()
            $pushProc.StartInfo = $psi2
            $pushProc.Start() | Out-Null

            $obbStart = [datetime]::UtcNow
            Set-InstProg 'obb_push' 0 '' '' $pushProc.Id -obbMB $obbMB

            $outTask2 = $pushProc.StandardOutput.ReadToEndAsync()
            $errTask2 = $pushProc.StandardError.ReadToEndAsync()
            $pushProc.WaitForExit()
            $outTask2.GetAwaiter().GetResult() | Out-Null
            $errTask2.GetAwaiter().GetResult() | Out-Null

            if ($pushProc.ExitCode -ne 0) {
                Set-InstProg 'error' 0 '' 'OBB data push failed'
                return
            }

            $obbSec = [math]::Round(([datetime]::UtcNow - $obbStart).TotalSeconds, 1)
            $bwMBs  = if ($obbSec -gt 0) { [math]::Round($obbMB / $obbSec, 1) } else { 0 }
        }

        $totalSec = [math]::Round(([datetime]::UtcNow - $installStart).TotalSeconds, 1)
        Set-InstProg 'done' 100 '' '' 0 -obbMB $obbMB -totalSec $totalSec -obbSec $obbSec -bwMBs $bwMBs

    } catch {
        Set-InstProg 'error' 0 '' ([string]$_.Exception.Message)
    }
}

# Background job for async online app name resolution (Update-AppCacheOnline).
# Runs in a NEW PowerShell process; dot-sources scripts_init to access module functions.
$resolveJobBlock = {
    param([string]$ScriptPath, [string]$ProgressFile, [string]$ConfigFilePath, [bool]$ForceOnline = $false)
    function Set-ResolveProg {
        param([string]$status)
        try { [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = $status }) -Compress)) } catch {}
    }
    Set-ResolveProg 'running'
    try {
        $global:ScriptPath         = $ScriptPath
        $global:ConfigFilePath     = $ConfigFilePath
        $global:IsWebServerProcess = $true
        . (Join-Path $ScriptPath 'modules\scripts_init.ps1')
        # No cache path to pass any more: the catalogue is a table. Dot-sourcing
        # scripts_init above with IsWebServerProcess set gives this process its own
        # Worker database connection, so the batch write at the end of the resolve
        # lands through the same retry path as every other writer.
        Update-AppCacheOnline -ProgressFile $ProgressFile -ForceOnline:$ForceOnline
        Set-ResolveProg 'done'
    } catch {
        $err = [string]$_
        try { [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; error = $err }) -Compress)) } catch {}
    }
}

# Background job for the "update versions" action (Update-AppCacheOnline).
# Same preamble as $resolveJobBlock: the role globals MUST be set before dot-sourcing
# scripts_init.ps1, otherwise the job runs the MAIN startup path (Main DB role, relay
# file deletion, VQA recovery, Start-WebServer...).
$updateVersionsJobBlock = {
    param([string]$ScriptPath, [string]$ProgressFile, [string]$ConfigFilePath)
    try {
        $global:ScriptPath         = $ScriptPath
        $global:ConfigFilePath     = $ConfigFilePath
        $global:IsWebServerProcess = $true
        . (Join-Path $ScriptPath 'modules\scripts_init.ps1')
        Update-AppCacheOnline -ProgressFile $ProgressFile
    } catch {
        $err = [string]$_
        try { [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; error = $err }) -Compress)) } catch {}
    }
}

# Active resolve job guard (only one at a time)
$script:resolveJob      = $null
$script:resolveProgFile = Get-JobFilePath -Name 'vrm_resolve.json'
# Reset stale progress file from a previous session (running/queued with no active job)
if (Test-Path -LiteralPath $script:resolveProgFile) {
    try {
        $stale = [System.IO.File]::ReadAllText($script:resolveProgFile) | ConvertFrom-Json
        if ($stale.status -in @('running', 'queued')) {
            [System.IO.File]::WriteAllText($script:resolveProgFile, '{"status":"idle"}')
        }
    } catch { Remove-Item -LiteralPath $script:resolveProgFile -Force -ErrorAction SilentlyContinue }
}

# Background job for the stream benchmark (Invoke-StreamBenchmark, stream_benchmark.ps1).
# A NEW PowerShell process, so it owns the test streams it starts; it writes its own
# progress JSON (Get-StreamBenchmarkProgressPath). The planned tests travel as one JSON string.
$benchmarkJobBlock = {
    param([string]$ScriptPath, [string]$ConfigFilePath, [int]$HeadsetId, [string]$TestsJson, [int]$MeasureSec)
    # Same file as Get-StreamBenchmarkProgressPath (utils.ps1 is not loaded yet at this point).
    $progFile = [System.IO.Path]::Combine($ScriptPath, 'data\jobs\vrm_benchmark.json')
    # A job's host calls go to this web server's host; with no usable console a coloured
    # Write-Host throws "get_BackgroundColor is not implemented" and ended the run. Nobody reads
    # this job's console output, so a failing console write is simply dropped.
    function global:Write-Host { try { Microsoft.PowerShell.Utility\Write-Host @args } catch { } }
    try {
        $global:ScriptPath         = $ScriptPath
        $global:ConfigFilePath     = $ConfigFilePath
        $global:IsWebServerProcess = $true
        . (Join-Path $ScriptPath 'modules\scripts_init.ps1')
        $benchHeadset = Get-HeadsetDiagTarget -Id $HeadsetId
        if (-not $benchHeadset) { throw ("Unknown headset id {0}" -f $HeadsetId) }
        # Assign BEFORE wrapping: in PS 5.1 ConvertFrom-Json emits a JSON array as ONE Object[], so
        # @($TestsJson | ConvertFrom-Json) is a one-element array holding the whole list.
        $benchTests = $TestsJson | ConvertFrom-Json
        Invoke-StreamBenchmark -Headset $benchHeadset -Tests @($benchTests) -MeasureSec $MeasureSec `
            -ProgressFile (Get-StreamBenchmarkProgressPath) | Out-Null
    } catch {
        $err = [string]$_
        try { [System.IO.File]::WriteAllText($progFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; error = $err }) -Compress)) } catch {}
    }
}
# Parallel check (Invoke-StreamBenchmarkParallel): the same settings streamed on several headsets at
# once. Same process model and progress file as the benchmark; ids travel as a comma string.
$benchmarkParallelJobBlock = {
    param([string]$ScriptPath, [string]$ConfigFilePath, [string]$IdsCsv, [string]$SettingsJson, [int]$MeasureSec)
    # Same file as Get-StreamBenchmarkProgressPath (utils.ps1 is not loaded yet at this point).
    $progFile = [System.IO.Path]::Combine($ScriptPath, 'data\jobs\vrm_benchmark.json')
    # Same guard as $benchmarkJobBlock: a console write must not end the run.
    function global:Write-Host { try { Microsoft.PowerShell.Utility\Write-Host @args } catch { } }
    try {
        $global:ScriptPath         = $ScriptPath
        $global:ConfigFilePath     = $ConfigFilePath
        $global:IsWebServerProcess = $true
        . (Join-Path $ScriptPath 'modules\scripts_init.ps1')
        $benchRows = @()
        foreach ($idText in ($IdsCsv -split ',')) {
            if ([string]::IsNullOrWhiteSpace($idText)) { continue }
            $row = Get-HeadsetDiagTarget -Id ([int]$idText)
            if (-not $row) { throw ("Unknown headset id {0}" -f $idText) }
            $benchRows += $row
        }
        # Assign BEFORE any wrapping (PS 5.1 ConvertFrom-Json trap, see $benchmarkJobBlock).
        $benchSet = $SettingsJson | ConvertFrom-Json
        Invoke-StreamBenchmarkParallel -Headsets @($benchRows) -Settings $benchSet -MeasureSec $MeasureSec `
            -ProgressFile (Get-StreamBenchmarkProgressPath) | Out-Null
    } catch {
        $err = [string]$_
        try { [System.IO.File]::WriteAllText($progFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; error = $err }) -Compress)) } catch {}
    }
}
$script:benchmarkJob = $null

# Background job for the application self-update staging (Start-AppUpdate, vrhm_update.ps1).
# Single slot, loop-bound handle (routes_update.ps1 keeps apply/progress/cancel on the accept loop).
# Start-AppUpdate writes its own progress file; the restart is triggered by the progress route.
$appUpdateJobBlock = {
    param([string]$ScriptPath, [string]$ConfigFilePath, [string]$Target, [string]$TempIdsCsv, [string]$ItemsCsv, [bool]$Force, [string]$ProgressFile)
    # A failing console write must not end the job (no usable console in a job host).
    function global:Write-Host { try { Microsoft.PowerShell.Utility\Write-Host @args } catch { } }
    try {
        $global:ScriptPath         = $ScriptPath
        $global:ConfigFilePath     = $ConfigFilePath
        $global:IsWebServerProcess = $true
        . (Join-Path $ScriptPath 'modules\scripts_init.ps1')
        $ids = @()
        if ($TempIdsCsv) { $ids = @($TempIdsCsv -split ',' | Where-Object { $_ }) }
        $items = @()
        if ($ItemsCsv) { $items = @($ItemsCsv -split ',' | Where-Object { $_ }) }
        if ($Force) {
            $res = Start-AppUpdate -Target $Target -TempIds $ids -ImportItems $items -ProgressFile $ProgressFile -Force
        } else {
            $res = Start-AppUpdate -Target $Target -TempIds $ids -ImportItems $items -ProgressFile $ProgressFile
        }
        if (-not $res.Ok) {
            $msgText = [string]$res.Error
            if (-not $msgText) { $msgText = [string]$res.Reason }
            [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; step = 'error'; percent = 0; message = $msgText; reason = [string]$res.Reason; hops = @($res.Hops); current = '' }) -Compress))
        } elseif ($res.Mode -eq 'major') {
            [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'staged'; step = 'staged'; percent = 100; message = 'Update staged'; hops = @($res.Hops); current = '' }) -Compress))
        }
    } catch {
        $err = [string]$_
        try { [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; step = 'error'; percent = 0; message = $err; hops = @(); current = '' }) -Compress)) } catch {}
    }
}
$script:appUpdateJob = $null
$script:appUpdateRestarting = $false
$script:appUpdateProgFile = Get-JobFilePath -Name 'vrm_app_update.json'

# Background job for the support log bundle (New-LogBundle, log_bundle.ps1): ONE job per
# request, so reading and compressing gigabytes of logs never holds the slow-lane worker.
# A light process: only the modules the bundle and its summary need, below-normal priority so
# the recordings and the database keep the CPU. Progress and cancel are files
# (Get-LogBundleJobPath); the handles are loop-bound, so the job routes are fast lane.
$logBundleJobBlock = {
    param([string]$ScriptPath, [string]$ConfigFilePath, [int]$Days, [string]$ProgressFile, [string]$CancelFile)
    # A failing console write must not end the job (no usable console in a job host).
    function global:Write-Host { try { Microsoft.PowerShell.Utility\Write-Host @args } catch { } }
    try {
        try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
        $global:ScriptPath         = $ScriptPath
        $global:ConfigFilePath     = $ConfigFilePath
        $global:IsWebServerProcess = $true
        $modPath = Join-Path $ScriptPath 'modules'
        foreach ($mod in @('logging.ps1', 'config_files_loader.ps1', 'utils.ps1', 'database.ps1', 'headsets_manager.ps1', 'log_bundle.ps1')) {
            . (Join-Path $modPath $mod)
        }
        Get-Config -ConfigFilePath $ConfigFilePath | Out-Null
        # The summary reads the headset registry and live status: a connection of its own.
        try { Initialize-Database -Role Worker | Out-Null } catch { }
        New-LogBundle -Days $Days -ProgressFile $ProgressFile -CancelFile $CancelFile | Out-Null
    } catch {
        $err = [string]$_
        try { [System.IO.File]::WriteAllText($ProgressFile, (ConvertTo-Json -InputObject ([ordered]@{ status = 'error'; step = 'error'; percent = 0; error = $err }) -Compress)) } catch {}
    } finally {
        try { if (Test-Path -LiteralPath $CancelFile) { Remove-Item -LiteralPath $CancelFile -Force -ErrorAction SilentlyContinue } } catch { }
        try { if (Get-Command Close-DbConnection -ErrorAction SilentlyContinue) { Close-DbConnection } } catch { }
    }
}
$script:logBundleJobs        = @{}   # jobId -> Job (released by Invoke-WebHousekeeping when finished)
$script:logBundleJobFinished = @{}   # jobId -> DateTime the finished job was released
# Bundle jobs running at once (each reads the whole log folder).
$script:LogBundleMaxJobs     = 2
# How long the progress file of a finished bundle is kept (the download link reads it).
$script:LogBundleFileKeepSec = 3600
# A progress file left "running" by a previous web server session is reported idle by the progress route.

# A progress file left "running" by a previous web server session is stale unless a
# benchmark still holds the pause flag (a console run, for instance).
$script:benchmarkProgFile = Get-JobFilePath -Name 'vrm_benchmark.json'

# Active update-versions job guard (only one at a time)
$script:updateVersionsJob          = $null
$script:updateVersionsProgFile     = Get-JobFilePath -Name 'vrm_update_versions.json'
$script:updateVersionsHeadsetName  = $null

# USB detection is NOT probed here any more.
#
# There used to be a persistent Start-Job at this point - a separate
# powershell.exe that dot-sourced the entire module set and re-ran the full USB
# detail probe every 3 seconds, forever, writing the result to a temp file. It
# cost a measured 137 MB of RAM plus a continuous stream of adb.exe launches
# that duplicated, and raced with, the VRMonitor's own USB probe against the
# same single adb server - all to answer "is a new headset plugged in?" for one
# blinking button on headsets_settings.html.
#
# VRMonitor is now the single USB owner and publishes its snapshot to the
# app_kv row 'usb_device' whenever it changes (ADR-0017). /api/usbdeviceinfo
# reads that row.
$script:usbInfoJob = $null



# ---------------------------------------------------------------------------
# SSE push channel (ADR-0020)
#
# Pages used to learn about a change only on their next poll (refresh_timer x load
# multiplier: 5 s, up to 25 s), which made the BROWSER the slowest hop: the database
# was always fresher than any page showing it.
#
# This pump holds the /api/events connections open and writes one frame whenever a
# database change counter moves. The frame is an INVALIDATION NUDGE, not data: the
# page reacts by running the fetch it already had, so no render path changes and the
# pump's cost is one indexed read per tick however many clients are attached.
#
# Only the push channel of the reverted commit 7e52019 is restored here - not its
# request-lane refactor. Two guards against what made that commit unusable:
#   - a browser allows only ~6 open connections per server address, shared by every
#     tab, iframe and OBS source. live_events.js therefore opens ONE stream per
#     browser (shared across tabs) and never from an iframe; overlays keep polling.
#   - a client that is gone is detected by the next write (frame or heartbeat) and
#     dropped, and the client count is capped by WebServer.sse.max_clients.
#
# It is a runspace, not a Start-Job: a job is a separate process and an
# HttpListenerContext cannot be serialized. It loads only the four modules it needs
# and opens its own database connection (ADR-0017).
# ---------------------------------------------------------------------------

$script:SseQueue = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))
$script:SseState = [hashtable]::Synchronized(@{ Stop = $false; Count = 0 })
$script:SsePump  = $null

$ssePumpBlock = {
    param($sp, $cp, $logFolder, $logFile, $queue, $state, $pollMs, $heartbeatSec)

    $global:ScriptPath         = $sp
    $global:ConfigFilePath     = $cp
    $global:IsWebServerProcess = $true
    if ($logFolder) { $global:logFolder = $logFolder }
    if ($logFile)   { $global:logFile   = $logFile }

    try {
        . (Join-Path $sp 'modules\logging.ps1')
        . (Join-Path $sp 'modules\utils.ps1')
        . (Join-Path $sp 'modules\config_files_loader.ps1')
        . (Join-Path $sp 'modules\database.ps1')
        Get-Config -ConfigFilePath $cp | Out-Null
        # Translations in EVERY runspace that calls module functions: without $global:msg
        # Write-Log throws on an empty string and would kill the pump on its first log line.
        $langFile = Join-Path $sp ('modules\translations\' + $global:SelectedLanguage + '.psd1')
        if (-not (Test-Path -LiteralPath $langFile)) { $langFile = Join-Path $sp 'modules\translations\en-US.psd1' }
        $global:msg = Import-PowerShellDataFile -LiteralPath $langFile
        Initialize-Database -Role Worker | Out-Null
    } catch {
        $state['Error'] = $_.Exception.Message
        $state['Stop']  = $true
        return
    }

    $utf8     = New-Object System.Text.UTF8Encoding($false)
    $clients  = New-Object System.Collections.ArrayList
    $lastMap  = @{}
    $lastBeat = [datetime]::UtcNow

    function Write-SseFrame {
        param($Client, [string]$Text)
        # $false when the socket is gone, so the caller can drop the client.
        try {
            $bytes = $utf8.GetBytes($Text)
            $Client.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $Client.Response.OutputStream.Flush()
            return $true
        } catch {
            return $false
        }
    }

    try {
        while (-not $state['Stop']) {
            # 1. Adopt newly handed-off connections. Held aside for this tick so they get
            #    exactly one baseline frame and not also the change broadcast.
            $fresh = New-Object System.Collections.ArrayList
            while ($queue.Count -gt 0) {
                $ctx = $null
                try { $ctx = $queue.Dequeue() } catch { $ctx = $null }
                if ($null -ne $ctx) { $null = $fresh.Add($ctx) }
            }

            # 2. Every counter in one round trip.
            $map       = Get-DbTableVersionMap
            $frameText = $null
            $changed   = $false
            if ($map.Count -gt 0) {
                $pairs     = foreach ($k in ($map.Keys | Sort-Object)) { '"' + $k + '":' + $map[$k] }
                $frameText = 'data: {"v":{' + ($pairs -join ',') + '}}' + "`n`n"
                foreach ($k in $map.Keys) {
                    if (-not $lastMap.ContainsKey($k) -or $lastMap[$k] -ne $map[$k]) { $changed = $true; break }
                }
                $lastMap = $map
            }

            # 3. Baseline for brand-new connections, so a (re)connecting page resyncs at
            #    once instead of waiting for some counter to move.
            foreach ($c in $fresh) {
                if ($frameText) {
                    if (Write-SseFrame -Client $c -Text $frameText) { $null = $clients.Add($c) }
                    else { try { $c.Response.Close() } catch { } }
                } else {
                    # Database not readable this tick: send a comment so the client knows
                    # the stream is open; the next good tick sends a real frame.
                    if (Write-SseFrame -Client $c -Text ": open`n`n") { $null = $clients.Add($c) }
                    else { try { $c.Response.Close() } catch { } }
                }
            }

            # 4. Heartbeat: keeps proxies from closing an idle stream, and its write is
            #    what detects a client that has gone away.
            $beat = $null
            if (([datetime]::UtcNow - $lastBeat).TotalSeconds -ge $heartbeatSec) {
                $lastBeat = [datetime]::UtcNow
                $beat = ": ping`n`n"
            }
            $frame = if ($changed) { $frameText } else { $null }

            if (($frame -or $beat) -and $clients.Count -gt 0) {
                $dead = New-Object System.Collections.ArrayList
                foreach ($c in $clients) {
                    $ok = $true
                    # A client adopted this tick already received this exact state as its baseline.
                    if ($frame -and -not $fresh.Contains($c)) { $ok = Write-SseFrame -Client $c -Text $frame }
                    if ($ok -and $beat) { $ok = Write-SseFrame -Client $c -Text $beat }
                    if (-not $ok) { $null = $dead.Add($c) }
                }
                foreach ($d in $dead) {
                    $clients.Remove($d)
                    try { $d.Response.Close() } catch { }
                }
            }

            $state['Count'] = $clients.Count
            Start-Sleep -Milliseconds $pollMs
        }
    } finally {
        foreach ($c in $clients) { try { $c.Response.Close() } catch { } }
        $state['Count'] = 0
        if (Get-Command Close-DbConnection -ErrorAction SilentlyContinue) {
            try { Close-DbConnection } catch { }
        }
    }
}

function Start-SsePumpRunspace {
    # Creates the SSE pump runspace. Returns @{PS;Runspace;Handle} or $null.
    # $null is a soft failure: /api/events then answers 404 and every page keeps the
    # polling cadence it already had.
    try {
        $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        $rs  = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
        $rs.ApartmentState = 'MTA'
        $rs.ThreadOptions  = 'ReuseThread'
        $rs.Open()

        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($ssePumpBlock)
        [void]$ps.AddArgument($ScriptPath)
        [void]$ps.AddArgument($ConfigFilePath)
        [void]$ps.AddArgument($global:logFolder)
        [void]$ps.AddArgument($global:logFile)
        [void]$ps.AddArgument($script:SseQueue)
        [void]$ps.AddArgument($script:SseState)
        [void]$ps.AddArgument([int]$global:WebServer_sse_poll_ms)
        [void]$ps.AddArgument([int]$global:WebServer_sse_heartbeat_sec)
        $handle = $ps.BeginInvoke()
        return @{ PS = $ps; Runspace = $rs; Handle = $handle }
    } catch {
        Write-Log ("Web server: SSE pump failed to start: " + $_.Exception.Message) -Level ERROR
        return $null
    }
}

function Stop-SsePumpRunspace {
    # Signals the pump to exit; its own finally closes every held connection, so
    # browsers see a clean disconnect (and fall back to polling) rather than a hang.
    if (-not $script:SsePump) { return }
    try { $script:SseState['Stop'] = $true } catch { }
    try {
        $deadline = (Get-Date).AddSeconds(5)
        while (-not $script:SsePump.Handle.IsCompleted -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 100
        }
    } catch { }
    while ($script:SseQueue.Count -gt 0) {
        try { $script:SseQueue.Dequeue().Response.Close() } catch { }
    }
    try { $script:SsePump.PS.Stop()          } catch { }
    try { $script:SsePump.PS.Dispose()       } catch { }
    try { $script:SsePump.Runspace.Close()   } catch { }
    try { $script:SsePump.Runspace.Dispose() } catch { }
    $script:SsePump = $null
}

if ($global:WebServer_sse_enabled) {
    $script:SsePump = Start-SsePumpRunspace
    if ($script:SsePump) {
        Write-Log ("Web server: SSE pump started (poll {0} ms, max {1} clients)" -f $global:WebServer_sse_poll_ms, $global:WebServer_sse_max_clients) -Level INFO
    } else {
        Write-Log "Web server: SSE pump unavailable - browsers will fall back to polling" -Level WARNING
    }
} else {
    Write-Log "Web server: SSE disabled by config - browsers will poll" -Level INFO
}

# Bodies off the accept loop (ADR-0049). The loop is single-threaded: a body written to a client
# that stopped reading (2026-11-29: a 290 KB overlay icon, ~20 s until TCP gave up with Win32
# error 121) or read from a client that stopped sending blocked every page and the Stream Deck.
#   $script:AsyncSends        replies sent off-thread by Write-HttpBody (web_routes.ps1):
#                             @{Task;Response;File;Deadline;Bytes}; closed here when sent,
#                             aborted past their Deadline (recording downloads have none).
#   $script:DeferredResponses the same responses: Close-HttpResponse leaves them alone.
#   $script:PendingBodies     requests whose body is still arriving: @{Task;Context;File;Started};
#                             dispatched by the loop once received, like a new request.
#   $script:RequestBodies     received bodies by RequestTraceIdentifier, shared with the slow-lane
#                             worker (SlowState.Bodies); read by Read-RequestBody and
#                             Save-RequestBodyToFile, removed by Invoke-HttpRouteGuarded.
$script:AsyncSends        = New-Object System.Collections.ArrayList
$script:DeferredResponses = New-Object 'System.Collections.Generic.HashSet[object]'
$script:PendingBodies     = New-Object System.Collections.ArrayList
$script:RequestBodies     = [hashtable]::Synchronized(@{})
# A body up to this size is received in memory; larger ones, and uploads (octet-stream / zip),
# are streamed to data\jobs\vrm_upload_<id>.part. Routes keep their own, smaller, caps.
$script:BodyMemoryMaxBytes = 4MB
$script:BodyFileMaxBytes   = 4GB
# How long the loop waits inline for a body that is already there (almost every request), before
# parking the request and serving others.
$script:BodyInlineWaitMs   = 20
# Longest wait of the loop when nothing happens; any accept, body or send completion wakes it.
$script:AcceptWakeMs       = 250
$script:AcceptTask         = $null

function Complete-PendingBodySends {
    # Closes the replies whose off-thread send ended, aborts those past their deadline (a client
    # that stopped reading). -All: everything, at shutdown.
    param([switch]$All)
    $nowUtc = [DateTime]::UtcNow
    for ($i = $script:AsyncSends.Count - 1; $i -ge 0; $i--) {
        $d = $script:AsyncSends[$i]
        $expired = ($nowUtc -ge $d.Deadline)
        if (-not $All -and -not $d.Task.IsCompleted -and -not $expired) { continue }
        if (-not $d.Task.IsCompleted) {
            if ($expired) { Write-Log ("Web server: send of " + $d.File + " to a stalled client aborted (" + $d.Bytes + " bytes)") -Level DEBUG }
            # Abort ends the write blocked on the thread-pool thread.
            try { $d.Response.Abort() } catch { }
        } elseif ($d.Task.IsFaulted) {
            # client went away mid-transfer
            try { $d.Response.Abort() } catch { }
        } else {
            try { $d.Response.Close() } catch { }
        }
        [void]$script:DeferredResponses.Remove($d.Response)
        $script:AsyncSends.RemoveAt($i)
    }
}

function Complete-PendingBody {
    # A body read finished (or failed): stores it for the route and returns the context to
    # dispatch, or $null when the client went away (the response is aborted).
    param([Parameter(Mandatory = $true)] $Pending)
    $t = $Pending.Task
    if ($t.IsFaulted -or $t.IsCanceled) {
        $why = 'canceled'
        try { $why = $t.Exception.GetBaseException().Message } catch { }
        $p = '?'
        try { $p = [string]$Pending.Context.Request.Url.LocalPath } catch { }
        Write-Log ("Web server: request body of $p not received: $why") -Level DEBUG
        if ($Pending.File -and [System.IO.File]::Exists($Pending.File)) { try { [System.IO.File]::Delete($Pending.File) } catch { } }
        try { $Pending.Context.Response.Abort() } catch { }
        return $null
    }
    $r = $t.Result
    $script:RequestBodies[$Pending.Context.Request.RequestTraceIdentifier] = @{ Data = $r.Data; File = $r.File; Length = [int64]$r.Length; Overflow = [bool]$r.Overflow }
    return $Pending.Context
}

function Start-RequestBodyRead {
    # Starts receiving the body of a new request off-thread. Returns the context when it can be
    # dispatched now (no body, body already there, or no helper: the route reads it itself, as
    # before), $null when the request is parked in $script:PendingBodies until its body arrives.
    param([Parameter(Mandatory = $true)] $Context)
    $req = $Context.Request
    $hasBody = $false
    try { $hasBody = [bool]$req.HasEntityBody } catch { }
    if (-not $hasBody) { return $Context }
    if (-not (Initialize-AsyncSendType)) { return $Context }
    $ct = ''
    try { $ct = [string]$req.ContentType } catch { }
    $toFile = ($ct -match '^\s*application/(octet-stream|zip|x-zip-compressed)') -or ($req.ContentLength64 -gt $script:BodyMemoryMaxBytes)
    $file = $null
    try {
        if ($toFile) {
            $file = Get-JobFilePath -Name ('vrm_upload_' + [guid]::NewGuid().ToString('N') + '.part')
            $task = [VrhmAsyncSend]::ReadToFile($req.InputStream, $file, $script:BodyFileMaxBytes)
        } else {
            $task = [VrhmAsyncSend]::ReadToMemory($req.InputStream, $script:BodyMemoryMaxBytes)
        }
    } catch {
        # Could not even start: the route reads the body itself, as before ADR-0049.
        Write-Log ("Web server: background body read not started: " + $_.Exception.Message) -Level WARNING
        return $Context
    }
    $pending = @{ Task = $task; Context = $Context; File = $file; Started = [DateTime]::UtcNow }
    $done = $false
    try { $done = $task.Wait($script:BodyInlineWaitMs) } catch { $done = $true }
    if ($done) { return (Complete-PendingBody -Pending $pending) }
    [void]$script:PendingBodies.Add($pending)
    return $null
}

# Housekeeping (S6-5): nothing a request leaves behind may accumulate. Install jobs are
# released (Receive-Job + Remove-Job) as soon as they finish, their progress file is kept
# $script:InstallFileKeepSec so the client can read the final status, and files older than a
# day are swept. Idle playback sessions and finished downloads are reaped here too, instead of
# waiting for the next /api/recordings request. Throttled by a Stopwatch; runs at the top of
# a loop iteration, so it needs one request per interval (any polling page provides it).
$script:InstallFileKeepSec     = 60
$script:InstallFileMaxAgeSec   = 86400
$script:HousekeepingIntervalMs = 10000
$script:HousekeepingWatch      = [System.Diagnostics.Stopwatch]::StartNew()
$script:installJobFinished     = @{}   # jobId -> DateTime the finished job was released

function Remove-FinishedWebJob {
    # Receives (discards) the output of a finished job and removes it. $true when removed.
    param($Job)
    if (-not $Job) { return $false }
    if ($Job.State -in @('Running', 'NotStarted')) { return $false }
    try { Receive-Job -Job $Job -ErrorAction SilentlyContinue | Out-Null } catch { }
    try { Remove-Job -Job $Job -Force -ErrorAction SilentlyContinue } catch { }
    return $true
}

function Invoke-WebHousekeeping {
    if ($script:HousekeepingWatch.ElapsedMilliseconds -lt $script:HousekeepingIntervalMs) { return }
    $script:HousekeepingWatch.Restart()
    $now = Get-Date
    try {
        # 1. install jobs: release finished ones, then their progress file after the keep window
        foreach ($id in @($script:installJobs.Keys)) {
            if (Remove-FinishedWebJob -Job $script:installJobs[$id]) {
                $script:installJobs.Remove($id)
                $script:installJobFinished[$id] = $now
            }
        }
        foreach ($id in @($script:installJobFinished.Keys)) {
            if (($now - $script:installJobFinished[$id]).TotalSeconds -ge $script:InstallFileKeepSec) {
                $f = Get-JobFilePath -Name "vrm_install_$id.json"
                try { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } } catch { }
                $script:installJobFinished.Remove($id)
            }
        }
        # orphan progress files (previous run, cancelled job) older than a day
        foreach ($f in @(Get-ChildItem -LiteralPath (Split-Path -Parent (Get-JobFilePath -Name 'x')) -Filter 'vrm_install_*.json' -File -ErrorAction SilentlyContinue)) {
            if (($now - $f.LastWriteTime).TotalSeconds -ge $script:InstallFileMaxAgeSec) {
                try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        # upload bodies left by a crash mid-upload (ADR-0049): a live one is written continuously
        foreach ($f in @(Get-ChildItem -LiteralPath (Split-Path -Parent (Get-JobFilePath -Name 'x')) -Filter 'vrm_upload_*.part' -File -ErrorAction SilentlyContinue)) {
            if (($now - $f.LastWriteTime).TotalSeconds -ge $script:InstallFileMaxAgeSec) {
                try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        # support log bundle jobs: release finished ones, drop their files after the keep window
        foreach ($id in @($script:logBundleJobs.Keys)) {
            if (Remove-FinishedWebJob -Job $script:logBundleJobs[$id]) {
                $script:logBundleJobs.Remove($id)
                $script:logBundleJobFinished[$id] = $now
            }
        }
        foreach ($id in @($script:logBundleJobFinished.Keys)) {
            if (($now - $script:logBundleJobFinished[$id]).TotalSeconds -ge $script:LogBundleFileKeepSec) {
                foreach ($k in @('progress', 'cancel')) {
                    $f = Get-LogBundleJobPath -JobId $id -Kind $k
                    try { if ($f -and (Test-Path -LiteralPath $f)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } } catch { }
                }
                $script:logBundleJobFinished.Remove($id)
            }
        }
        foreach ($f in @(Get-ChildItem -LiteralPath (Split-Path -Parent (Get-JobFilePath -Name 'x')) -Filter 'vrm_logbundle_*' -File -ErrorAction SilentlyContinue)) {
            if (($now - $f.LastWriteTime).TotalSeconds -ge $script:InstallFileMaxAgeSec) {
                try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        # 2. single-slot jobs: progress is file based, so a finished job holds nothing useful
        if (Remove-FinishedWebJob -Job $script:resolveJob)        { $script:resolveJob = $null }
        if (Remove-FinishedWebJob -Job $script:updateVersionsJob) { $script:updateVersionsJob = $null }
        if (Remove-FinishedWebJob -Job $script:benchmarkJob)      { $script:benchmarkJob = $null }
        if (Remove-FinishedWebJob -Job $script:appUpdateJob)      { $script:appUpdateJob = $null }
        # 3. recording playback sessions and finished downloads
        try { Remove-IdleRecordingPlayback | Out-Null } catch { }
        if ($script:AsyncSends.Count -gt 0) { Complete-PendingBodySends }
        # 4. Talk page over HTTPS: follow the settings, the PC addresses and the certificate end date
        Sync-TalkHttpsServer -HttpPort $port | Out-Null
    } catch {
        Write-Log ("Web server: housekeeping failed: " + $_.Exception.Message) -Level DEBUG
    }
}

# ---------------------------------------------------------------------------
# Slow-lane worker (ADR-0019, ADR-0033)
#
# ONE runspace inside this process runs every route in $script:SlowRoutes so a download, a
# subnet scan or a folder dialog can no longer stall the accept loop. One thread on purpose:
# slow work here is mostly ADB, and two concurrent ADB sessions on one transport contend for
# nothing. It mirrors Start-HeadsetRunspace (ADR-0001): the queue and state are injected by
# reference, only the HttpListenerContext crosses the boundary, and the worker opens its own
# database connection (ADR-0017) because it dot-sources scripts_init.ps1 itself.
#
# What makes it safe to rely on (the reverted version had none of this):
#   - $state.Ready is set only after the modules and web_routes.ps1 loaded. While the worker
#     loads, slow routes are queued (it drains them once ready); a request that waited more
#     than StaleMs gets 503 instead of being run (ADR-0050). Only when no worker exists at all
#     (restarts exhausted) do slow routes run INLINE on the accept loop.
#   - A worker that died is noticed through its Handle, its queue is answered 503, and it is
#     restarted (bounded: see Test-SlowLaneUsable).
#   - Config changes made by either lane are picked up by the other (Sync-WebRouteConfig).
#   - 'priority' routes (shutdown, kill, app stop) never enter this queue.
# ---------------------------------------------------------------------------
$script:SlowQueue        = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))
$script:SlowState        = [hashtable]::Synchronized(@{ Stop = $false; Ready = $false; Error = ''; ConfigGeneration = 0; ConfigWriter = '' })
# A queued slow request older than this is answered 503 by the worker instead of run: its
# page has given up long ago (VRHM.fetchJson times out at 10 s).
$script:SlowState['StaleMs'] = 60000
# Request bodies the accept loop received before queueing a slow route (ADR-0049): the worker
# reads them from the same synchronized table.
$script:SlowState['Bodies'] = $script:RequestBodies
$script:SlowMaxQueue     = 64
$script:SlowWorker       = $null
$script:SlowRestarts     = 0
$script:SlowMaxRestarts  = 3
$script:SlowRestartAfter = [datetime]::MinValue

$slowWorkerBlock = {
    param($sp, $cp, $queue, $state, $ctx)

    # What Write-Log and the modules read as globals (same as the web server process sets).
    $global:ScriptPath         = $sp
    $global:ConfigFilePath     = $cp
    $global:IsWebServerProcess = $true
    if ($ctx.LogFolder) { $global:logFolder = $ctx.LogFolder }
    if ($ctx.LogFile)   { $global:logFile   = $ctx.LogFile }

    # What the route handlers read from their caller's scope (list in Invoke-HttpRoute). $port
    # is not set here: its only reader, /api/appinfo, is a fast route and never runs in the worker.
    $ScriptPath     = $sp
    $ConfigFilePath = $cp
    $PidFile        = $ctx.PidFile
    $adbPath        = $ctx.AdbPath
    $adbPort        = $ctx.AdbPort
    $apkPath        = $ctx.ApkPath
    $apkPackage     = $ctx.ApkPackage
    $websitePath    = $ctx.WebsitePath
    $mimeTypes      = $ctx.MimeTypes
    $lanNetworks    = $ctx.LanNetworks

    try {
        . (Join-Path $sp 'modules\scripts_init.ps1')
        . (Join-Path $sp 'modules\Pode_WebServer\web_routes.ps1')
        # Bodies received by the accept loop (ADR-0049). No $script:AsyncSends here: replies
        # from the worker are written synchronously (a stalled client blocks only the worker).
        $script:RequestBodies = $state['Bodies']
        $state['Ready'] = $true
    } catch {
        $state['Error'] = [string]$_.Exception.Message
        return
    }

    try {
        while (-not $state['Stop']) {
            $item = $null
            if ($queue.Count -gt 0) {
                try { $item = $queue.Dequeue() } catch { $item = $null }
            }
            if ($null -eq $item) {
                Sync-DbConnection   # an idle worker must let go of a dead connection too
                Start-Sleep -Milliseconds 20
                continue
            }
            # Items are @{ Ctx; At } (At = Environment.TickCount when queued). A request that
            # waited longer than StaleMs was given up by its page (fetch timeout 10 s): answer
            # 503 instead of spending the worker on it (adb calls, scans).
            if ($item -is [hashtable] -and $item.ContainsKey('Ctx')) {
                $waitedMs = [Environment]::TickCount - [int]$item.At
                $item = $item.Ctx
                if ($waitedMs -gt [int]$state['StaleMs'] -or $waitedMs -lt 0) {
                    $stalePath = ''
                    try { $stalePath = [string]$item.Request.Url.LocalPath } catch { }
                    Write-Log ("Web server: slow lane request {0} dropped after waiting {1} ms in the queue" -f $stalePath, $waitedMs) -Level WARNING
                    try { Send-JsonResponse -Response $item.Response -StatusCode 503 -Body @{ ok = $false; error = 'server busy' } } catch { }
                    try { Close-HttpResponse -Response $item.Response } catch { }
                    try { Remove-RequestBodyEntry -Request $item.Request } catch { }
                    continue
                }
            }
            $itemPath = ''
            try { $itemPath = [string]$item.Request.Url.LocalPath } catch { }
            Sync-WebRouteConfig -State $state -Lane 'worker'
            Invoke-HttpRouteGuarded -Context $item -Lane 'worker'
            Set-WebRouteConfigWritten -State $state -Lane 'worker' -Path $itemPath
        }
    } finally {
        if (Get-Command Close-DbConnection -ErrorAction SilentlyContinue) {
            try { Close-DbConnection } catch { }
        }
    }
}

function Start-SlowLaneWorker {
    # Creates the slow-lane runspace. Returns @{PS;Runspace;Handle} or $null (the accept loop
    # then runs slow routes inline: degraded, not broken).
    try {
        $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        $rs  = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
        $rs.ApartmentState = 'MTA'
        $rs.ThreadOptions  = 'ReuseThread'
        $rs.Open()

        $ctx = @{
            LogFolder   = $global:logFolder
            LogFile     = $global:logFile
            PidFile     = $PidFile
            AdbPath     = $adbPath
            AdbPort     = $adbPort
            ApkPath     = $apkPath
            ApkPackage  = $apkPackage
            WebsitePath = $websitePath
            MimeTypes   = $mimeTypes
            LanNetworks = $lanNetworks
        }

        $script:SlowState['Ready'] = $false
        $script:SlowState['Error'] = ''
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($slowWorkerBlock)
        [void]$ps.AddArgument($ScriptPath)
        [void]$ps.AddArgument($ConfigFilePath)
        [void]$ps.AddArgument($script:SlowQueue)
        [void]$ps.AddArgument($script:SlowState)
        [void]$ps.AddArgument($ctx)
        $handle = $ps.BeginInvoke()
        return @{ PS = $ps; Runspace = $rs; Handle = $handle }
    } catch {
        Write-Log ("Web server: slow lane worker failed to start: " + $_.Exception.Message) -Level ERROR
        return $null
    }
}

function Remove-SlowLaneWorker {
    # Disposes the worker object. Does not touch the queue.
    if (-not $script:SlowWorker) { return }
    try { $script:SlowWorker.PS.Stop() }          catch { }
    try { $script:SlowWorker.PS.Dispose() }       catch { }
    try { $script:SlowWorker.Runspace.Close() }   catch { }
    try { $script:SlowWorker.Runspace.Dispose() } catch { }
    $script:SlowWorker = $null
}

function Stop-SlowLaneWorker {
    # Signals the worker to leave its loop, drains anything still queued with a 503 so no
    # client is left on a socket that will never be answered, then disposes it.
    if ($script:SlowWorker) {
        try { $script:SlowState['Stop'] = $true } catch { }
        try {
            $deadline = (Get-Date).AddSeconds(5)
            while (-not $script:SlowWorker.Handle.IsCompleted -and (Get-Date) -lt $deadline) {
                Start-Sleep -Milliseconds 100
            }
        } catch { }
    }
    while ($script:SlowQueue.Count -gt 0) {
        try {
            $pending = $script:SlowQueue.Dequeue()
            if ($pending -is [hashtable] -and $pending.ContainsKey('Ctx')) { $pending = $pending.Ctx }
            $pending.Response.StatusCode = 503
            $pending.Response.Close()
        } catch { }
    }
    Remove-SlowLaneWorker
}

function Test-SlowLaneUsable {
    # $true when a slow route may be queued. Cheap (a few property reads): called per slow
    # request on the accept loop. Notices a dead worker, answers what it left queued with 503 and
    # restarts it with a cooldown (3 restarts, 15 s apart) - after that the lane stays inline.
    if ($script:SlowWorker -and $script:SlowWorker.Handle.IsCompleted) {
        $why = [string]$script:SlowState['Error']
        if (-not $why) { $why = 'the worker runspace ended' }
        Write-Log ("Web server: slow lane worker stopped ($why) - slow routes run inline until it is restarted") -Level ERROR
        Remove-SlowLaneWorker
        $script:SlowState['Ready'] = $false
        $script:SlowRestartAfter = (Get-Date).AddSeconds(15)
        # Nobody is left to drain the queue: answer 503 (the page retries) rather than run up
        # to SlowMaxQueue slow routes in a row on this loop, which froze every page.
        while ($script:SlowQueue.Count -gt 0) {
            $stranded = $null
            try { $stranded = $script:SlowQueue.Dequeue() } catch { }
            if ($stranded -is [hashtable] -and $stranded.ContainsKey('Ctx')) { $stranded = $stranded.Ctx }
            if ($stranded) {
                try { Send-JsonResponse -Response $stranded.Response -StatusCode 503 -Body @{ ok = $false; error = 'server busy' } } catch { }
                try { Close-HttpResponse -Response $stranded.Response } catch { }
                try { Remove-RequestBodyEntry -Request $stranded.Request } catch { }
            }
        }
    }
    if (-not $script:SlowWorker) {
        if ($script:SlowRestarts -lt $script:SlowMaxRestarts -and (Get-Date) -ge $script:SlowRestartAfter -and -not $script:SlowState['Stop']) {
            $script:SlowRestarts++
            $script:SlowRestartAfter = (Get-Date).AddSeconds(15)
            $script:SlowWorker = Start-SlowLaneWorker
            if ($script:SlowWorker) {
                Write-Log ("Web server: slow lane worker restarted ({0}/{1})" -f $script:SlowRestarts, $script:SlowMaxRestarts) -Level WARNING
            }
        }
        return $false
    }
    # A worker that is still loading (about 20 s at start) gets the request queued too: it
    # drains the queue once ready, and the stale check answers what waited too long. Running
    # it here instead blocked every page for the length of the slow route.
    return $true
}

$script:SlowWorker = Start-SlowLaneWorker
if ($script:SlowWorker) {
    Write-Log "Web server: slow lane worker started" -Level INFO
} else {
    Write-Log "Web server: slow lane worker unavailable - slow routes run inline" -Level WARNING
}

try {
    while ($listener.IsListening) {
        # Wait for the next request to DISPATCH (ADR-0049). Guarded (S1-1): it throws when the
        # listener is stopped (leave the loop) and, rarely, on a transient socket error (log it
        # and keep listening). Never a blocking GetContext(): this thread waits on several
        # .NET tasks at once - the one outstanding accept, the request bodies still arriving
        # and the replies still being sent - and wakes as soon as any of them completes:
        #   - a request whose body finished arriving is dispatched first;
        #   - a new request starts receiving its body off-thread (Start-RequestBodyRead); if it
        #     is not already there it is parked and the loop serves the others meanwhile;
        #   - finished replies are closed, stalled ones aborted (Complete-PendingBodySends).
        $context  = $null
        $request  = $null
        $response = $null
        try {
            while ($true) {
                Sync-DbConnection   # an idle loop must let go of a dead connection too
                $ready = $null
                for ($pbi = 0; $pbi -lt $script:PendingBodies.Count; $pbi++) {
                    if ($script:PendingBodies[$pbi].Task.IsCompleted) {
                        $ready = $script:PendingBodies[$pbi]
                        $script:PendingBodies.RemoveAt($pbi)
                        break
                    }
                }
                if ($ready) {
                    $context = Complete-PendingBody -Pending $ready
                    if ($context) { break }
                    continue
                }
                if (-not $listener.IsListening) { break }
                if (-not $script:AcceptTask) { $script:AcceptTask = $listener.GetContextAsync() }
                if ($script:AcceptTask.IsCompleted) {
                    $acceptDone = $script:AcceptTask
                    $script:AcceptTask = $null
                    $context = Start-RequestBodyRead -Context ($acceptDone.GetAwaiter().GetResult())
                    if ($context) { break }
                    continue
                }
                if ($script:AsyncSends.Count -gt 0) { Complete-PendingBodySends }
                $waitTasks = New-Object 'System.Collections.Generic.List[System.Threading.Tasks.Task]'
                $waitTasks.Add($script:AcceptTask)
                foreach ($pb in $script:PendingBodies) { $waitTasks.Add($pb.Task) }
                foreach ($as in $script:AsyncSends) { $waitTasks.Add($as.Task) }
                [void][System.Threading.Tasks.Task]::WaitAny($waitTasks.ToArray(), $script:AcceptWakeMs)
            }
            if (-not $context) { break }
        } catch {
            $script:AcceptTask = $null
            if (-not $listener.IsListening) { break }
            Write-Log ("Web server: GetContext failed: " + $_.Exception.Message) -Level WARNING
            continue
        }

        # ---- per-request guard (S1-1) - closes at the end of the static-file fallback ----
        # One failed request must never stop the listener. Handlers leave their branch
        # with `continue`, which still targets this while loop from inside the try (and
        # is never intercepted by the catch below - verified on PS 5.1). The body below
        # keeps its original indentation on purpose, so this guard stays a small diff.
        try {
        $request  = $context.Request
        $response = $context.Response
        if ($script:AsyncSends.Count -gt 0) { Complete-PendingBodySends }
        Invoke-WebHousekeeping

        # API: GET /api/events - Server-Sent Events (ADR-0020). The ONLY route that does
        # not close its response: the context is handed to the pump runspace, which owns
        # it from then on. Holding the stream on this loop would freeze every other page.
        if ($request.HttpMethod -eq 'GET' -and $request.Url.LocalPath -eq '/api/events') {
            $pumpAlive = $script:SsePump -and -not $script:SsePump.Handle.IsCompleted -and -not $script:SseState['Stop']
            if (-not $pumpAlive) {
                # 404, not 500: the signal live_events.js uses to stop retrying and keep
                # the page on its polling cadence.
                try { $response.StatusCode = 404; $response.Close() } catch { }
                continue
            }
            # Capacity is checked BEFORE the headers are set, so a refusal is a plain 503
            # rather than a half-opened event stream.
            if ([int]$script:SseState['Count'] + $script:SseQueue.Count -ge [int]$global:WebServer_sse_max_clients) {
                try { $response.StatusCode = 503; $response.Close() } catch { }
                continue
            }
            try {
                $response.StatusCode  = 200
                $response.ContentType = 'text/event-stream; charset=utf-8'
                $response.Headers.Add('Cache-Control', 'no-cache')
                $response.Headers.Add('Access-Control-Allow-Origin', '*')
                # No ContentLength64: the body is an open-ended stream.
                $response.SendChunked = $true
                $response.KeepAlive   = $true
                # Enqueue LAST: the pump writes as soon as it dequeues, so the headers
                # must already be in place.
                $script:SseQueue.Enqueue($context)
            } catch {
                try { $response.Close() } catch { }
            }
            continue
        }

        # ---- route dispatch: lanes (ADR-0019) ----
        # fast / priority : run here, inline. A priority route (shutdown, kill, app stop) is
        #                   never queued, so it cannot wait behind a download or a scan.
        # slow            : queued for the worker runspace; this loop is back in GetContext()
        #                   within microseconds. Queued while the worker is starting too;
        #                   only when no worker exists at all does it run here (ADR-0050).
        $reqPath = [string]$request.Url.LocalPath
        Sync-WebRouteConfig -State $script:SlowState -Lane 'loop'

        $lane = 'fast'
        try { $lane = Get-WebRouteLane -Method $request.HttpMethod -Path $reqPath } catch { }

        if ($lane -eq 'slow' -and (Test-SlowLaneUsable)) {
            if ($script:SlowQueue.Count -ge $script:SlowMaxQueue) {
                # Backpressure: an explicit 503 beats an unbounded queue of sockets the
                # clients gave up on long ago.
                Send-JsonResponse -Response $response -StatusCode 503 -Body @{ ok = $false; error = 'server busy' }
                Close-HttpResponse -Response $response
                Remove-RequestBodyEntry -Request $request
            } else {
                $script:SlowQueue.Enqueue(@{ Ctx = $context; At = [Environment]::TickCount })
            }
            continue
        }

        Invoke-HttpRouteGuarded -Context $context -Lane 'loop'
        Set-WebRouteConfigWritten -State $script:SlowState -Lane 'loop' -Path $reqPath
        } catch {
            # ---- end of the per-request guard (S1-1) ----
            # A client abort (64/995/1229) is routine - OBS reload, tab closed mid-transfer.
            $reqMethod = if ($request) { $request.HttpMethod } else { '?' }
            $reqPath   = if ($request) { $request.Url.LocalPath } else { '?' }
            $reqLine   = "Web server: request failed ($reqMethod $reqPath): " + $_.Exception.Message
            if (Test-HttpClientAbort -Exception $_.Exception) {
                Write-Log $reqLine -Level DEBUG
            } else {
                Write-Log $reqLine -Level WARNING
            }
            # Abort, not Close: the response state is unknown at this point.
            if ($response) { try { $response.Abort() } catch {} }
        }
    }
} finally {
    # Before the listener goes: the pump's finally closes every held event stream, and the
    # slow lane answers whatever is still queued with a 503.
    try { Stop-TalkHttpsServer } catch {}
    Stop-SsePumpRunspace
    Stop-SlowLaneWorker
    try { Stop-RecordingPlayback -All | Out-Null } catch {}
    try { Complete-PendingBodySends -All } catch {}
    foreach ($pb in @($script:PendingBodies)) {
        try { $pb.Context.Response.Abort() } catch {}
        if ($pb.File) { try { Remove-Item -LiteralPath $pb.File -Force -ErrorAction SilentlyContinue } catch {} }
    }
    $listener.Stop()
    $listener.Close()
    # $script:usbInfoJob is retained as $null so this teardown stays harmless if
    # anything else ever sets it; the USB probe job itself is gone (see the note
    # where it used to be created).
    if ($script:usbInfoJob) {
        Stop-Job  $script:usbInfoJob -ErrorAction SilentlyContinue
        Remove-Job $script:usbInfoJob -Force -ErrorAction SilentlyContinue
    }
    # Release this process's database connection. Not checkpointed: the main
    # process owns that on its way out, and a worker doing it too would just
    # contend with the writers still running.
    if (Get-Command Close-DbConnection -ErrorAction SilentlyContinue) {
        try { Close-DbConnection } catch { }
    }
    # Release the lock only if it still points at us (see the bind-failure branch).
    if ($PidFile -and (Test-Path -LiteralPath $PidFile)) {
        $ownedRaw = Get-Content -LiteralPath $PidFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($ownedRaw -and $ownedRaw.Trim() -eq "$PID") {
            Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Log ($msg.WebServerStopped -f $PID) -Level INFO
}
