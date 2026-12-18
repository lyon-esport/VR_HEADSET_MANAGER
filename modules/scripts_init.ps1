#Execute everything on the global scope
# Import of module files (must be executed at the global level, and cannot start in a function!)
# Following code should be added in any script that needs to import all modules :
<#
$scripts_init = Join-Path -Path $global:ScriptPath -ChildPath "\modules\scripts_init.ps1"
if (Test-Path -LiteralPath $scripts_init) {
    . $scripts_init
} else {
    Write-Host "Error: The module initialization script was not found!" -ForegroundColor Red
    exit
}

#>


# Get the base path
$global:ScriptPath = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }

# Check whether we are in the modules folder and move up one level if necessary
if ((Split-Path $global:ScriptPath -Leaf) -eq "modules") {
    $global:ScriptPath = Split-Path $global:ScriptPath -Parent
}

# Check we are in VR_HEADSET_MANAGER folder
if ((Split-Path $global:ScriptPath -Leaf) -ne "VR_HEADSET_MANAGER") {
    Write-Host "Error: Please run this script from the 'VR_HEADSET_MANAGER' folder." -ForegroundColor Red
    exit 1
}


$ModulesPath = Join-Path -Path $global:ScriptPath -ChildPath "modules"
    if (-not (Test-Path -LiteralPath $ModulesPath -PathType Container)) {
            Write-Warning "The script cannot continue without the modules folder $ModulesPath."
            return
    }

# Load EPS from bundled local copy (no NuGet / internet required)
if (-not (Get-Module -Name EPS)) {
    $_epsManifest = Join-Path $ModulesPath "EPS\EPS.psd1"
    if (Test-Path -LiteralPath $_epsManifest) {
        Import-Module -Name $_epsManifest -Global
    } else {
        Write-Host "[ERROR] EPS module not found at $_epsManifest" -ForegroundColor Red
        exit 1
    }
}

# Pre-read config.json (cheap, no globals) to decide whether to load the VQA
# module. When VideoQualityAutomation.enabled is false we skip
# video_quality_automation.ps1 entirely so its functions, sub-menu and
# background work cost zero.
$vqaPreEnabled = $false
$vqaPreConfigPath = if ($global:custom_config) { $global:custom_config } else { Join-Path $global:ScriptPath "config\config.json" }
if (Test-Path -LiteralPath $vqaPreConfigPath) {
    # Retried: a read landing on a Write-ConfigJson swap gets a sharing violation.
    for ($vqaPreTry = 1; $vqaPreTry -le 4; $vqaPreTry++) {
        try {
            $vqaPreCfg = Get-Content -LiteralPath $vqaPreConfigPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            if ($vqaPreCfg.VideoQualityAutomation -and $vqaPreCfg.VideoQualityAutomation.enabled) { $vqaPreEnabled = $true }
            break
        } catch { Start-Sleep -Milliseconds 100 }
    }
}

$moduleFiles = Get-ChildItem -LiteralPath $ModulesPath -Filter "*.ps1" -File | Sort-Object Name |
    Where-Object {
        $_.Name -notlike "*_init.ps1" -and

        $_.Name -notlike "reaper.ps1" -and
        $_.Name -notlike "updater.ps1" -and
        $_.Name -notlike "*_test.ps1" -and
        ($vqaPreEnabled -or $_.Name -ne "video_quality_automation.ps1")
    }

    if (-not $global:moduleSnapshots) { $global:moduleSnapshots = @{} }

    foreach ($file in $moduleFiles) {
        try {
            # Skip if already loaded and not modified since last load
            $lastWrite = $file.LastWriteTime
            if ($global:moduleSnapshots.ContainsKey($file.FullName) -and
                $global:moduleSnapshots[$file.FullName] -eq $lastWrite) {
                Write-Host "[SKIP] Module $($file.Name) unchanged" -ForegroundColor DarkGray
                continue
            }
            # Dot-source the file so its functions become available
            . $file.FullName
            
            $global:moduleSnapshots[$file.FullName] = $lastWrite
            if ($global:debugLevelToConsole -in @('DEBUG','INFO','SUCCESS')) {
                Write-Host "[OK] Module $($file.Name) loaded" -ForegroundColor Green
            }
        }
        catch {
            if ($global:debugLevelToConsole -ne 'NONE') {
                Write-Host "[ERROR] Unable to load module $($file.Name)" -BackgroundColor Red -ForegroundColor White
            }
        }
    }
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'module load' }

#TODO IDEA : install all config files in mydocuments or in local or roaming if they do not exist : [environment]::GetFolderPath('MyDocuments')



# Load configuration file
    if ($global:custom_config) {
        $ConfigFilePath = $global:custom_config
        write-Host "WARNING: Using configuration file: $ConfigFilePath" -ForegroundColor Yellow
        pause
    } else {
        $ConfigFilePath = "$ScriptPath\config\config.json"
    }


# check if config file exists and load it
    if ( -not (Test-Path -LiteralPath $ConfigFilePath)) {
        Write-Host ""
        Write-Host "  *** Configuration file not found! ***" -ForegroundColor Red -BackgroundColor Black
        Write-Host "  Expected : $ConfigFilePath" -ForegroundColor Yellow
        Write-Host ""
        $templatePath = Join-Path -Path $global:ScriptPath -ChildPath "templates\config\config.json"
        if (Test-Path -LiteralPath $templatePath) {
            # Ensure the destination directory exists
            $configDir = Split-Path $ConfigFilePath -Parent
            if (-not (Test-Path -LiteralPath $configDir)) {
                New-Item -Path $configDir -ItemType Directory -Force | Out-Null
            }
            Copy-Item -LiteralPath $templatePath -Destination $ConfigFilePath -Force
            Write-Host "  A default configuration file has been created from the template." -ForegroundColor Green
            Write-Host "  Please fill in your settings, save and restart the script." -ForegroundColor Yellow
            Write-Host ""
            Start-Sleep -Seconds 2
            notepad $ConfigFilePath
        }
        else {
            Write-Host "  Template not found at '$templatePath'." -ForegroundColor Red
            Write-Host "  Please create '$ConfigFilePath' manually, then restart." -ForegroundColor Yellow
        }
        exit 1

    } else {
        # Only the main console process may prompt on an invalid file ([R]/[T]/[Q]); the web
        # server, the VRMonitor job, its runspaces and the dashboard read non-interactively.
        # A Start-Job child ('ServerRemoteHost') or a bare runspace ('Default Host') is never
        # interactive either, whatever role flags it was given.
        $configInteractive = ($Host.Name -eq 'ConsoleHost') -and
                             -not ($global:IsVRMonitorJob -or $global:IsDashboardProcess -or $global:IsWebServerProcess)
        Get-Config -ConfigFilePath $ConfigFilePath -Interactive:$configInteractive | Out-Null
        Write-Log "Configuration file $ConfigFilePath loaded successfully" -Level DEBUG
        Write-Host "DEBUG global:knownHeadsetsFile = $($global:knownHeadsetsFile)" -ForegroundColor Magenta
        Write-Host "DEBUG global:knownHeadsetsFilePath = $($global:knownHeadsetsFilePath)" -ForegroundColor Magenta

        # Log files retention purge - main process only, once per startup.
        if (-not $global:IsVRMonitorJob -and -not $global:IsDashboardProcess -and -not $global:IsWebServerProcess) {
            if (Get-Command Remove-OldLogFiles -ErrorAction SilentlyContinue) {
                try { Remove-OldLogFiles } catch { Write-Log ("Log retention purge failed: " + $_.Exception.Message) -Level WARNING }
            }
            # Stale scrcpy relay files from a previous (crashed) run
            try {
                Get-ChildItem -LiteralPath (Join-Path $global:ScriptPath "data") -Filter "vrm_relay_*.mkv" -ErrorAction SilentlyContinue |
                    Remove-Item -Force -ErrorAction SilentlyContinue
            } catch { }
            # Stale job progress/cancel files (data\jobs\), older than 1 day
            try {
                $jobsDir = Join-Path $global:ScriptPath 'data\jobs'
                if (Test-Path -LiteralPath $jobsDir) {
                    $jobsCutoff = (Get-Date).AddDays(-1)
                    Get-ChildItem -LiteralPath $jobsDir -File -ErrorAction SilentlyContinue |
                        Where-Object { $_.LastWriteTime -lt $jobsCutoff } |
                        Remove-Item -Force -ErrorAction SilentlyContinue
                }
            } catch { }
        }
    }

    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'Get-Config + housekeeping' }

    # Load centralized translations based on selected language.
    # Runs after the config if/else so it also applies when the config file was
    # missing (no language set) - falls back to English in that case.
    $translationsFolder = Join-Path $modulesPath "translations"
    $translationsEn     = Join-Path $translationsFolder "en-US.psd1"
    $translationsLang   = if ($global:SelectedLanguage) {
                              Join-Path $translationsFolder "$($global:SelectedLanguage).psd1"
                          } else { $null }

    if ($translationsLang -and (Test-Path -LiteralPath $translationsLang)) {
        $global:msg = Import-PowerShellDataFile -LiteralPath $translationsLang
    } elseif (Test-Path -LiteralPath $translationsEn) {
        if ($global:SelectedLanguage -and $global:SelectedLanguage -ne 'en-US') {
            Write-Host "Translations for '$($global:SelectedLanguage)' not found, falling back to English." -ForegroundColor Yellow
        }
        $global:msg = Import-PowerShellDataFile -LiteralPath $translationsEn
    } else {
        Write-Host "[ERROR] No translation file found in $translationsFolder" -ForegroundColor Red
        Write-Host "[ERROR] a default translation file en-US.psd1 is required for the application to run." -ForegroundColor Red
        Read-Host 'Press Enter to stop the application...'
        exit
    }
    Write-Log ($msg.TranslationsLoaded -f $global:SelectedLanguage) -Level DEBUG
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'translations' }

# ---------------------------------------------------------------------------
# Embedded database
#
# Opened here, right after the config and translations and BEFORE anything
# reads a registry. Two roles:
#   Main   - the console process: creates or migrates the schema, verifies
#            integrity (restoring the newest good backup if the file is
#            damaged) and takes a startup backup.
#   Worker - every other context (VRMonitor job, web server, dashboard, the
#            poll runspaces, child jobs): opens a connection of its own and
#            asserts the schema matches this module set. Never migrates, so a
#            stale process cannot half-migrate a live database.
#
# Each process and each runspace owns its connection; they are never shared
# (see the header of modules\database.ps1).
# ---------------------------------------------------------------------------
if (Get-Command Initialize-Database -ErrorAction SilentlyContinue) {
    $dbRole = if ($global:IsVRMonitorJob -or $global:IsWebServerProcess -or $global:IsDashboardProcess) { 'Worker' } else { 'Main' }
    try {
        $dbInit = Initialize-Database -Role $dbRole
        Write-Log ((Get-MessageString -Key 'Database.Ready') -f $dbRole, $dbInit.SchemaVersion) -Level DEBUG
        if ($dbInit.Restored) {
            Write-Log (Get-MessageString -Key 'Database.NoBackupAvailable') -Level WARNING
        }

        # NO legacy import runs here.
        #
        # The cut-over from the flat data\ files was a ONE-TIME operation and it
        # has been done: the originals were imported and deleted. Re-checking for
        # them on every startup would only add work to a path that can never find
        # anything, and it would silently re-import a file an operator dropped
        # into data\ by hand - overwriting live rows with stale ones.
        #
        # Import-LegacyDataFiles still exists in modules\database.ps1, and its
        # test layer still covers it. It is now an operator tool, to be called
        # deliberately when migrating some other installation, never automatic.
        if ($dbRole -eq 'Main') {
            # Live kiosk reachability does not survive a restart, exactly as the
            # JSON snapshot it replaces did not: the monitor refills it within a
            # second, and stale rows would otherwise show dead kiosks as up.
            try { Invoke-DbNonQuery -Name 'kiosk_status.truncate' | Out-Null }
            catch { Write-Log ("Could not clear the kiosk status table: " + $_.Exception.Message) -Level WARNING }

            # Same rule for headset live status (ADR-0016): reset it, then give
            # every headset a default row so the UI renders the full list at once
            # instead of waiting out the first poll cycle - 10 to 20 seconds with
            # several headsets. The defaults come from the table definition, so
            # this seed cannot drift from the shape the monitor writes moments
            # later, which a hand-built seed row could and did.
            try {
                Invoke-DbTransaction -Script {
                    Invoke-DbNonQuery -Name 'status.truncate'     | Out-Null
                    Invoke-DbNonQuery -Name 'status.seed_missing' | Out-Null
                } | Out-Null
            }
            catch { Write-Log ("Could not reset the headset status table: " + $_.Exception.Message) -Level WARNING }

            # The published set of cabled USB headsets is live state too. A row left over from
            # the previous run would make the first scrcpy launch after startup believe a cable
            # is still plugged in and capture over a USB transport that no longer exists; the
            # monitor republishes it within its first slow tick.
            try { Set-DbKeyValue -Key 'usb_devices' -Value '[]' }
            catch { Write-Log ("Could not clear the published USB device set: " + $_.Exception.Message) -Level WARNING }

            # A conference opens the microphones of the players: never by itself at a start.
            try { [void](Clear-VoiceConference); Remove-DbKeyValue -Key 'voice_conference_live' }
            catch { Write-Log ("Could not clear the voice conferences: " + $_.Exception.Message) -Level WARNING }

            # Same for the published ADB-over-TLS endpoints (ADR-0034): the TLS port changes at every
            # adbd restart, so a port from the previous run is never trusted; discovery republishes.
            try { Set-DbKeyValue -Key 'adb_tls_endpoints' -Value '[]' }
            catch { Write-Log ("Could not clear the published ADB TLS endpoints: " + $_.Exception.Message) -Level WARNING }

            # Recordings catalogue (ADR-0029): bring the database in line with the record folder at every start -
            # imports new files, closes sessions a crash left open, drops rows whose file was deleted.
            if (Get-Command Sync-RecordingCatalog -ErrorAction SilentlyContinue) {
                try { [void](Sync-RecordingCatalog -Force) } catch { Write-Log ("Recordings catalogue sync failed: {0}" -f $_.Exception.Message) -Level WARNING }
            }
        }
    } catch {
        $dbError = (Get-MessageString -Key 'Database.InitFailed') -f $_.Exception.Message
        Write-Log $dbError -Level ERROR
        # Without persistence nothing downstream can work, so fail loudly in the
        # main process instead of letting every later call throw in turn. Child
        # processes just exit; the main process supervises them.
        if ($dbRole -eq 'Main') {
            Write-Host ""
            Write-Host "=================================================================" -ForegroundColor Red
            Write-Host " $dbError" -ForegroundColor Red
            Write-Host "=================================================================" -ForegroundColor Red
            Read-Host " $($msg.PressEnterToExit)"
        }
        exit 1
    }
}

if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'database init/migrate' }

# Seed the app catalogue from templates\data\known_apps.csv on a fresh install.
#
# Runs unconditionally rather than behind a "does the file exist" test, because
# the catalogue is a table now and Initialize-AppNamesCache self-guards on the
# row count: it no-ops the moment the catalogue holds anything, so an operator's
# resolved metadata is never overwritten by template values.
#
# Main process only. A worker seeding at startup would race the main process
# through the same rows for no benefit.
if ($dbRole -eq 'Main' -and (Get-Command Initialize-AppNamesCache -ErrorAction SilentlyContinue)) {
    try { Initialize-AppNamesCache }
    catch { Write-Log ("App catalogue seed failed: " + $_.Exception.Message) -Level WARNING }
}

# Config changes (ADR-0047): every start, before the upgrade steps - retire / rename keys and apply the
# operator's set / choose decisions from templates\config\config_changes.json, then add missing template
# keys (also after a dev-mode update, which the version-gated upgrade steps skip). Cheap when nothing is due.
if ($dbRole -eq 'Main' -and (Get-Command Invoke-AppConfigChanges -ErrorAction SilentlyContinue)) {
    try {
        $cfgChangesResult = Invoke-AppConfigChanges
        if ($cfgChangesResult.Error) { Write-Log ("Config changes reported: " + $cfgChangesResult.Error) -Level WARNING }
    } catch { Write-Log ("Config changes failed: " + $_.Exception.Message) -Level WARNING }
}

# App self-update (ADR-0041, spec S9): first start of a new version - merge new template config keys,
# switch pinned binaries, run modules\upgrade steps. Main process only, before any service starts.
if ($dbRole -eq 'Main' -and (Get-Command Invoke-AppUpgradeSteps -ErrorAction SilentlyContinue)) {
    try {
        $upgradeResult = Invoke-AppUpgradeSteps
        if ($upgradeResult.Error) { Write-Log ("Upgrade steps reported: " + $upgradeResult.Error) -Level WARNING }
    } catch { Write-Log ("Upgrade steps failed: " + $_.Exception.Message) -Level WARNING }
}

# Major update (ADR-0041, spec S11): phase 2 of the import of a previous installation (headsets, kiosks, apps...)
# when data\update\import_from.json is present. Main process only, database open; failures are reported, never fatal.
if ($dbRole -eq 'Main' -and (Get-Command Invoke-PreviousInstallDataStartup -ErrorAction SilentlyContinue)) {
    try { Invoke-PreviousInstallDataStartup | Out-Null }
    catch { Write-Log ("Previous installation import failed: " + $_.Exception.Message) -Level WARNING }
}

# Video Quality Automation startup: crash-recovery + history truncation.
# Skipped inside the VRMonitor job and the dashboard process (they only need
# the runtime functions, not the per-session reset).
if ($global:VQA_Enabled -and -not $global:IsVRMonitorJob -and -not $global:IsDashboardProcess -and -not $global:IsWebServerProcess) {
    if (Get-Command Initialize-VideoQualityAutomation -ErrorAction SilentlyContinue) {
        try { Initialize-VideoQualityAutomation } catch { Write-Log ("VQA init failed: " + $_.Exception.Message) -Level WARNING }
    }
}

# Pre-build the adb tools zip the remote toolbox downloads (GET /api/adb-tools).
# Cheap and lazy - New-AdbToolsPackage reuses an existing zip unless the active
# adb.exe is newer - but doing it here means a technician's first download is
# instant instead of waiting on a zip being built inside the request.
# Main process only; the child processes would just duplicate the work.
# (The toolbox zip that used to be rebuilt here is gone: the toolbox is now one
# committed exe, VRHM-Headset-Toolbox.exe, served straight off website\.)
if (-not $global:IsVRMonitorJob -and -not $global:IsDashboardProcess -and -not $global:IsWebServerProcess) {
    if (Get-Command New-AdbToolsPackage -ErrorAction SilentlyContinue) {
        try { New-AdbToolsPackage | Out-Null }
        catch { Write-Log ("adb tools package build failed: " + $_.Exception.Message) -Level WARNING }
    }
}

# Returns the path of the web server PID lock file.
function Get-WebServerPidPath {
    return (Join-Path $global:ScriptPath "data\webserver.pid")
}

# Reads data\webserver.pid and returns the stored PID as [int], or $null when the
# file is missing / empty / unparsable.
function Get-WebServerStoredPid {
    $pidFile = Get-WebServerPidPath
    if (-not (Test-Path -LiteralPath $pidFile)) { return $null }
    $raw = Get-Content -LiteralPath $pidFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if (-not $raw) { return $null }
    $parsed = 0
    if ([int]::TryParse($raw.Trim(), [ref]$parsed) -and $parsed -gt 0) { return $parsed }
    return $null
}

function Get-WebServerProcess {
    <#
    .SYNOPSIS
    Returns the live web server process object, or $null when it is not running.

    .DESCRIPTION
    Single source of truth for "is the web server up". Three checks, cheapest first:

      1. PID alive    - the PID stored in data\webserver.pid still exists.
      2. IDENTITY     - that PID is a powershell.exe whose command line references
                        web_server.ps1. A bare PID liveness test is NOT enough: the
                        pid file can transiently hold a launcher PID, and latching
                        onto it (main.ps1, the VRMonitor job host, ...) makes the
                        watchdog believe the server is alive forever - the process
                        never exits, so the server is never relaunched.
      3. SERVING      - a TCP connect to 127.0.0.1:<WebServer_port> succeeds.
                        Skipped while the process is younger than $StartupGraceSec:
                        the server binds only once its modules are loaded, which took about
                        21 s on a PC running from a Google Drive volume (2026-11-30): the old
                        20 s grace killed every new instance just before it listened, and the
                        watchdog relaunched it in a loop. 60 s leaves a wide margin.

    Deliberately a TCP connect and NOT an HTTP request: the web server request loop
    is single-threaded and some endpoints are synchronous and slow (ffmpeg / scrcpy /
    mediamtx updates). An HTTP probe would time out during those and kill a healthy
    but busy server. A TCP connect succeeds as long as HTTP.sys still holds the URL
    reservation for a live process.

    Get-NetTCPConnection cannot be used to identify the owner - HttpListener runs on
    HTTP.sys, which always reports PID 4 (System), never the powershell.exe process.

    .EXAMPLE
    $ws = Get-WebServerProcess
    if ($ws) { "running as PID $($ws.Id)" } else { "not running" }
    #>
    param(
        [int]$StartupGraceSec = 60
    )

    $storedPid = Get-WebServerStoredPid
    if (-not $storedPid) { return $null }

    # 1. PID alive
    $proc = Get-Process -Id $storedPid -ErrorAction SilentlyContinue
    if (-not $proc) { return $null }

    # 2. Identity - is this PID actually OUR web server?
    # A blank result means the CIM query itself was unavailable, NOT that the PID is
    # foreign: in that case skip this check and let the port probe decide, rather than
    # declaring a healthy server dead and restart-looping it.
    # Memo (S3-4): once a PID was confirmed as web_server.ps1, the same PID with the same
    # StartTime is the same process, so the CIM query is skipped (it ran on every slow tick).
    $cmdLine   = $null
    $startTime = $null
    try { $startTime = $proc.StartTime } catch { }
    $memo = $script:WebServerIdentityMemo
    if ($memo -and $memo.Pid -eq $storedPid -and $null -ne $startTime -and $memo.StartTime -eq $startTime) {
        $cmdLine = $memo.CommandLine
    } else {
        try {
            $cmdLine = (Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $storedPid" -ErrorAction SilentlyContinue).CommandLine
        } catch { }
        if ($cmdLine -and $cmdLine -match 'web_server\.ps1' -and $null -ne $startTime) {
            $script:WebServerIdentityMemo = @{ Pid = $storedPid; StartTime = $startTime; CommandLine = $cmdLine }
        }
    }
    if ($cmdLine -and $cmdLine -notmatch 'web_server\.ps1') { return $null }

    # 3. Serving - skipped during the startup grace window
    $age = $null
    try { $age = ((Get-Date) - $proc.StartTime).TotalSeconds } catch { }
    if ($null -ne $age -and $age -lt $StartupGraceSec) { return $proc }

    if ($global:WebServer_port -and (Get-Command Test-Port -ErrorAction SilentlyContinue)) {
        $probe = $null
        try { $probe = Test-Port -hostname "127.0.0.1" -port ([int]$global:WebServer_port) -timeout 300 } catch { }
        if ($probe -and -not $probe.open) { return $null }
    } elseif (-not $cmdLine) {
        # No identity AND no port probe available - nothing actually confirmed it.
        return $null
    }

    return $proc
}


function Stop-WebServer {
    $webServerPidFile = Get-WebServerPidPath
    $ws    = Get-WebServerProcess
    $wsPid = if ($ws) { $ws.Id } else { $null }

    # Fall back to the raw stored PID: the server may be alive but no longer
    # serving (failed bind, hung listener) - it still has to be killed.
    if (-not $wsPid) {
        $storedPid = Get-WebServerStoredPid
        if ($storedPid -and (Get-Process -Id $storedPid -ErrorAction SilentlyContinue)) { $wsPid = $storedPid }
    }

    if ($wsPid) {
        Stop-Process -Id $wsPid -Force -ErrorAction SilentlyContinue
        $deadline = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $deadline -and (Get-Process -Id $wsPid -ErrorAction SilentlyContinue)) {
            Start-Sleep -Milliseconds 100
        }
        try { Write-Log ($msg.WebServerStopped -f $wsPid) -Level INFO } catch { Write-Host "[App] Web server stopped (PID $wsPid)." }
    }
    Remove-Item -LiteralPath $webServerPidFile -Force -ErrorAction SilentlyContinue
    $global:WebServerProcess = $null
}


function Invoke-AppShutdown {
    <#
    .SYNOPSIS
    Gracefully shuts down all app services.

    .DESCRIPTION
    Race-free shutdown:
      1. Writes data\shutdown.flag so Start-VRMonitor exits cooperatively at the
         top of its next loop iteration (no more service restarts).
      2. Waits up to ~VRMonitor refresh interval + 2s for the job to leave Running
         state, then proceeds with ordered teardown.
      3. Stops scrcpy, web server, mediamtx, dashboard.
      4. Drops data\reaper_exit.flag so the standalone reaper exits without doing
         anything (services are already cleanly stopped).

    Idempotent: safe to call more than once in the same process (e.g. the
    normal '0' menu choice calls this directly, and main.ps1 also calls it
    from a try/finally around the menu loop so Ctrl+C - which stops the
    pipeline outside the menu's own switch statement - still shuts down
    cleanly instead of leaving the reaper to kill orphaned services).
    #>
    if ($global:AppShutdownInProgress) { return }
    $global:AppShutdownInProgress = $true

    $shutdownFlagPath   = Join-Path $global:ScriptPath "data\shutdown.flag"
    $reaperExitFlagPath = Join-Path $global:ScriptPath "data\reaper_exit.flag"

    # 0. Restore VQA-applied parameters FIRST, without restarting any service:
    #    a restart after Stop-MediaMtx would leave an orphan mediamtx behind.
    if ($global:VQA_Enabled -and (Get-Command Restore-VqaOriginals -ErrorAction SilentlyContinue)) {
        try { Restore-VqaOriginals -NoServiceRestart | Out-Null } catch { }
    }

    # 1. Signal VRMonitor to exit its loop before we tear down services.
    try { New-Item -ItemType File -Path $shutdownFlagPath -Force | Out-Null } catch { }

    # 2. Wait for the job to leave Running. Refresh-timer + a small grace period, plus
    #    20 s because VRMonitor now tears its own pipelines down on the flag (S4-5) and a
    #    recording ffmpeg gets up to 15 s to finalise its file. This is a ceiling only:
    #    the loop ends as soon as the job stops.
    try {
        $job = Get-Job -Name "VRMonitor" -ErrorAction SilentlyContinue
        if ($job) {
            $waitSec  = [int]$global:VRMonitor_refresh_timer + 2 + 20
            if ($waitSec -lt 4) { $waitSec = 4 }
            $deadline = (Get-Date).AddSeconds($waitSec)
            while ((Get-Date) -lt $deadline) {
                $state = (Get-Job -Name "VRMonitor" -ErrorAction SilentlyContinue).State
                if (-not $state -or $state -ne 'Running') { break }
                Start-Sleep -Milliseconds 250
            }
        }
    } catch { }

    try { Stop-VRMonitor }            catch { }
    try { Stop-Scrcpy }               catch { }
    try { Reset-AwakeMode }           catch { }
    try { Disconnect-ADBConnections } catch { }
    try { Stop-AdbServer }            catch { }


    try { Stop-VoiceConferenceHost } catch { }
    try { Stop-WebServer    } catch { }
    try { Stop-MdnsResponder } catch { }
    try { Stop-MediaMtx    } catch { }

    # Close the database last, after every service that might still write to it.
    # -Checkpoint folds the WAL back into the .db so the folder is left with a
    # single clean file: an open handle here is what makes a release or test
    # folder undeletable afterwards.
    if (Get-Command Close-DbConnection -ErrorAction SilentlyContinue) {
        try { Close-DbConnection -Checkpoint } catch { }
    }

    # 4. Tell the reaper graceful shutdown is done so it exits without acting.
    try { New-Item -ItemType File -Path $reaperExitFlagPath -Force | Out-Null } catch { }

    # Clean up our own signaling flag.
    if (Test-Path -LiteralPath $shutdownFlagPath) {
        Remove-Item -LiteralPath $shutdownFlagPath -Force -ErrorAction SilentlyContinue
    }

    Remove-Variable moduleSnapshots -Scope Global -ErrorAction SilentlyContinue
    if (Get-Command Write-RestartTrace -ErrorAction SilentlyContinue) { Write-RestartTrace -Step 'Invoke-AppShutdown: finished, exiting' }
    exit 0
}





# Verify that no other process is holding the ports we are about to bind
# (mediamtx RTSP/HLS/WebRTC/API, the built-in WebServer, the ADB server).
# Must run BEFORE Initialize-ComputerSetup so firewall rules see the final ports.
function Confirm-AppPortsAvailable {
    <#
    .SYNOPSIS
    Pre-flight port-availability check at every startup.

    For each port the app intends to bind, calls Resolve-PortConflict to surface
    the offender and let the operator pick increment / manual / kill. When a
    port changes, the new value is written back to config.json and the affected
    $global:* variables are refreshed via Get-Config.
    #>
    # Guard: scripts_init.ps1 is dot-sourced on every module reload (the main
    # menu loop re-runs the auto-reload check). Only run the check once per
    # PowerShell process - the app would otherwise detect ITS OWN listening
    # WebServer / mediamtx as a conflict and re-prompt forever.
    if ($global:PortsConfirmedDone) { return }
    $global:PortsConfirmedDone = $true

    if (-not $global:AppPortPools) {
        Write-Log "Confirm-AppPortsAvailable: \$global:AppPortPools not set - skipping." -Level DEBUG
        return
    }

    $checks = @()

    if ($global:WebServer_enabled -and $global:WebServer_port) {
        $checks += @{
            Service    = 'WebServer'
            Port       = [int]$global:WebServer_port
            PoolKey    = 'WebServer'
            ConfigPath = 'WebServer.port'
        }
    }
    if ($global:mediamtxEnabled) {
        if ($global:mediamtxRtspPort)   { $checks += @{ Service='MediaMTX RTSP';   Port=[int]$global:mediamtxRtspPort;   PoolKey='MediaMtxRtsp';   ConfigPath='mediamtx.rtsp_port'   } }
        if ($global:mediamtxHlsPort)    { $checks += @{ Service='MediaMTX HLS';    Port=[int]$global:mediamtxHlsPort;    PoolKey='MediaMtxHls';    ConfigPath='mediamtx.hls_port'    } }
        if ($global:mediamtxWebrtcPort) { $checks += @{ Service='MediaMTX WebRTC'; Port=[int]$global:mediamtxWebrtcPort; PoolKey='MediaMtxWebrtc'; ConfigPath='mediamtx.webrtc_port' } }
        if ($global:mediamtxApiPort)    { $checks += @{ Service='MediaMTX API';    Port=[int]$global:mediamtxApiPort;    PoolKey='MediaMtxApi';    ConfigPath='mediamtx.api_port'    } }
    }
    # ADB server (port 5037) is intentionally NOT pre-checked: `adb start-server`
    # is idempotent - if another adb.exe (Android Studio, a previous session,
    # etc.) is already running on 5037, our adb client just talks to that
    # existing server. Pre-checking would surface a fake conflict every launch.

    $changes = @{}
    $anyConflict = $false
    foreach ($c in $checks) {
        $poolDef = $global:AppPortPools[$c.PoolKey]
        if (-not $poolDef) { continue }
        $result = Resolve-PortConflict -Service $c.Service `
                                       -CurrentPort $c.Port `
                                       -Pool        $poolDef.Pool `
                                       -Protocol    $poolDef.Protocol `
                                       -AllowIncrement:$poolDef.AllowIncrement
        if ($result.Action -ne 'None') { $anyConflict = $true }
        if ($result.NewPort -ne $c.Port -and $c.ConfigPath) {
            $changes[$c.ConfigPath] = $result.NewPort
            Write-Log ("Confirm-AppPortsAvailable: {0} port {1} -> {2} (Action={3})" -f $c.Service, $c.Port, $result.NewPort, $result.Action) -Level INFO
        }
        if (-not $result.Resolved) {
            Write-Log ("Confirm-AppPortsAvailable: {0} port {1} left unresolved (operator chose Skip)." -f $c.Service, $c.Port) -Level WARNING
        }
    }

    # If any port changed, persist the new values to config.json then refresh
    # the in-process globals so the rest of startup (firewall rules, mediamtx
    # YAML, web server bind) sees the final ports.
    if ($changes.Count -gt 0) {
        $cfgLock = Enter-VqaLock -TimeoutMs 5000
        try {
            $cfg = Read-ConfigJson -ConfigFilePath $global:configFilePath -NonInteractive
            if ($null -eq $cfg) {
                Write-Log "Confirm-AppPortsAvailable: cannot reload config.json - changes not persisted." -Level ERROR
                return
            }
            foreach ($k in $changes.Keys) {
                $parts = $k -split '\.'
                $node  = $cfg
                for ($i = 0; $i -lt $parts.Count - 1; $i++) {
                    $node = $node.($parts[$i])
                    if ($null -eq $node) { break }
                }
                if ($null -ne $node) {
                    $node.($parts[-1]) = [int]$changes[$k]
                }
            }
            Write-ConfigJson -Object $cfg -Path $global:configFilePath -Depth 20
            Write-Log ("Confirm-AppPortsAvailable: {0} port(s) updated in config.json." -f $changes.Count) -Level SUCCESS
            # Refresh $global:* ports
            Get-Config -ConfigFilePath $global:configFilePath | Out-Null
        } catch {
            Write-Log ("Confirm-AppPortsAvailable: failed to persist port changes: " + $_.Exception.Message) -Level ERROR
        } finally {
            if ($cfgLock) { Exit-VqaLock -Stream $cfgLock }
        }
    } elseif (-not $anyConflict) {
        $msgTxt = if ($global:msg -and $global:msg.PortAllClear) { $global:msg.PortAllClear } else { "All required ports are available." }
        Write-Log $msgTxt -Level DEBUG
    }
}


# Run all computer-level setup tasks (firewall rules, service auto-starts, etc.)
if (-not $global:IsWebServerProcess -and -not $global:IsDashboardProcess -and -not $global:IsVRMonitorJob) {
    # Pause startup here if no network interface has a valid IP yet (e.g. DHCP
    # not assigned on boot). Waits and re-checks periodically; the operator
    # can press any key to bypass. No-op when already connected or disabled.
    Wait-ForValidNetwork

    # Fail fast if a required binary (adb/scrcpy always, mediamtx/ffmpeg only when
    # restreaming is enabled) is missing - continuing would just fail later with a
    # confusing error deep inside firewall setup, ADB, or scrcpy launch.
    # Net release package (ADR-0058): first download the scrcpy / MediaMTX / ffmpeg builds this
    # release pins in release.json when their folder is missing. No-op in a dev tree or a full package.
    if (Get-Command Install-ReleaseBinaries -ErrorAction SilentlyContinue) {
        try {
            $relBin = Install-ReleaseBinaries -ConfigPath $global:configFilePath
            if (@($relBin.Installed).Count -gt 0) {
                Write-Log ("Release binaries installed: {0}" -f (@($relBin.Installed) -join ', ')) -Level SUCCESS
                Get-Config -ConfigFilePath $global:configFilePath | Out-Null
            }
        } catch { Write-Log ("Release binaries check failed: " + $_.Exception.Message) -Level WARNING }
    }
    $binaryCheck = Test-RequiredBinaries
    if (-not $binaryCheck.Ok) {
        # S8-7: offer download / select path / stop for each missing binary instead of exiting.
        # Needs a real console: redirected input (harness, scheduled start) keeps the old exit,
        # and VRHM_AUTO_APPROVE_SETUP deliberately does NOT auto-download.
        $interactive = $false
        try { $interactive = (-not [Console]::IsInputRedirected) -and ($Host.Name -eq 'ConsoleHost') } catch { }
        if ($interactive -and (Get-Command Resolve-MissingBinary -ErrorAction SilentlyContinue)) {
            $units = @($binaryCheck.Missing | ForEach-Object {
                switch -Regex ($_.ExeName) {
                    '^(adb|scrcpy)\.exe$' { 'scrcpy' }
                    '^mediamtx\.exe$'     { 'mediamtx' }
                    '^ffmpeg\.exe$'       { 'ffmpeg' }
                    default               { 'sqlite' }
                }
            } | Select-Object -Unique)
            $stopped = $false
            foreach ($unit in $units) {
                $r = Resolve-MissingBinary -Binary $unit
                if ($r.Action -eq 'stop') { $stopped = $true; Write-Log (Get-MessageString -Key 'Binaries.Stopping') -Level ERROR; break }
            }
            if (-not $stopped) { $binaryCheck = Test-RequiredBinaries }
        } else {
            Write-Log (Get-MessageString -Key 'Binaries.NonInteractive') -Level ERROR
        }
    }
    if (-not $binaryCheck.Ok) {
        Write-Host ""
        Write-Host "=================================================================" -ForegroundColor Red
        Write-Host " $($msg.CriticalBinariesMissingTitle)" -ForegroundColor Red
        Write-Host "=================================================================" -ForegroundColor Red
        foreach ($item in $binaryCheck.Missing) {
            # Get-MessageString, not $msg.(...): MessageKey may be a dotted path
            # into a nested translation group (e.g. Database.AssemblyNotFound).
            $line = (Get-MessageString -Key $item.MessageKey) -f $item.Path
            Write-Host " - $line" -ForegroundColor Red
            Write-Log $line -Level ERROR
        }
        Write-Host ""
        Write-Host " $($msg.CriticalBinariesMissingHint)" -ForegroundColor Yellow
        Write-Host "=================================================================" -ForegroundColor Red
        Read-Host " $($msg.PressEnterToExit)"
        exit 1
    }

    if ($global:mediamtxEnabled -and $global:ffmpegFolder -and -not (Test-Path -LiteralPath (Join-Path $global:ffmpegFolder 'ffprobe.exe'))) {
        Write-Log ((Get-MessageString -Key 'Binaries.FfprobeMissing') -f $global:ffmpegFolder) -Level WARNING
    }
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'catalog/VQA/adb tools + network/binaries check' }
    Confirm-AppPortsAvailable
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'port check' }
    Initialize-ComputerSetup
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'computer setup' }
}

function Start-WebServer {
    param(
        [switch]$Restart
    )

    if (-not $global:WebServer_enabled) { return }

    $webServerPidFile = Get-WebServerPidPath

    # -- Stop phase (only when -Restart is requested) -------------------------
    if ($Restart) {
        Stop-WebServer


    }

    # -- Start phase ----------------------------------------------------------
    # PID-file lock: data\webserver.pid records the running server PID. Liveness is
    # decided by Get-WebServerProcess, which verifies PID + process IDENTITY + port,
    # never "some process with that PID exists" - see its comment block for why.
    $ws = Get-WebServerProcess
    if ($ws) {
        $global:WebServerProcess = $ws
        Write-Log ($msg.WebServerAlreadyRunning -f $global:WebServer_port, $ws.Id) -Level DEBUG
        return
    }

    # Not running (or dead / foreign / no longer serving): clean up before relaunching.
    $stalePid = Get-WebServerStoredPid
    if ($stalePid) {
        Write-Log ($msg.WebServerStale -f $stalePid, $global:WebServer_port) -Level WARNING
        # Kill a leftover web server that is alive but no longer serving. Guarded by
        # the same identity check so we never kill an unrelated process.
        $staleProc = Get-Process -Id $stalePid -ErrorAction SilentlyContinue
        if ($staleProc) {
            $staleCmd = $null
            try {
                $staleCmd = (Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $stalePid" -ErrorAction SilentlyContinue).CommandLine
            } catch { }
            if ($staleCmd -match 'web_server\.ps1') {
                Stop-Process -Id $stalePid -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Remove-Item -LiteralPath $webServerPidFile -Force -ErrorAction SilentlyContinue

    $web_server_script = Join-Path $global:ScriptPath "modules\Pode_WebServer\web_server.ps1"

    $dateStamp      = Get-Date -Format 'yyyy-MM-dd'
    $wsOutLog       = Join-Path $global:logFolder "webserver_${dateStamp}_out.log"
    $wsErrLog       = Join-Path $global:logFolder "webserver_${dateStamp}_err.log"

    # -NoProfile: the operator's PowerShell profile must not run inside the web server (S5-5).
    $global:WebServerProcess = Start-Process powershell.exe -ArgumentList @(
        "-NoProfile",
        "-File",
        "`"$web_server_script`"",
        "-ScriptPath",
        "`"$global:ScriptPath`"",
        "-ConfigFilePath",
        "`"$ConfigFilePath`"",
        "-PidFile",
        "`"$webServerPidFile`"",
        "-LogFolder",
        "`"$global:logFolder`"",
        "-LogFile",
        "`"$global:logFile`""
    ) -WindowStyle Hidden -PassThru `
      -RedirectStandardOutput $wsOutLog `
      -RedirectStandardError  $wsErrLog

    # Claim the lock with the REAL child PID (valid the instant CreateProcess returns),
    # never with the launcher's own $PID: a launcher PID in this file is a poison pill -
    # any concurrent caller reading it would latch onto an immortal process and never
    # relaunch the server again. web_server.ps1 rewrites the same value once it has
    # successfully bound the port.
    if ($global:WebServerProcess) {
        try { Write-FileWithoutBom -Path $webServerPidFile -Content ([string]$global:WebServerProcess.Id) } catch { }
        Write-Log ($msg.WebServerStarted -f $global:WebServer_port, $global:WebServerProcess.Id) -Level INFO
    }
}

# Only run at startup (main process or web server), never inside VRMonitor job loop or dashboard
if (-not $global:IsVRMonitorJob -and -not $global:IsDashboardProcess) {
    Initialize-TimerFiles
    if (-not $global:IsWebServerProcess) {
        # Main process only: timer jobs run in the web server, so it must not reset their tokens
        Reset-TimerRunTokens
        Update-HeadsetMonitoringFile
        Update-HeadsetVideoFile
        Update-HeadsetTimerFile
    }
}

# Start the Pode web server in a separate PowerShell window (guarded: skip if already running).
# The VRMonitor job is excluded on purpose: it fires its own eager Start-WebServer once it has
# finished bootstrapping (headsets_monitoring.ps1), and calling it here at dot-source time only
# made the job race the main process' launcher.
if (-not $global:IsWebServerProcess -and -not $global:IsDashboardProcess -and -not $global:IsVRMonitorJob) {
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'overlay files' }
    Start-WebServer
    Start-MdnsResponder
    if (Get-Command Add-StartupStage -ErrorAction SilentlyContinue) { Add-StartupStage -Name 'web server + mdns launch' }
}

# Auto-open the default browser to the dashboard on startup (operator-configurable via WebServer.openBrowserOnStartup)
if (-not $global:IsVRMonitorJob -and -not $global:IsWebServerProcess -and -not $global:IsDashboardProcess) {
    if ($global:WebServer_enabled -and $global:WebServer_openBrowserOnStartup -and -not $global:WebBrowserAutoOpened) {
        Start-WelcomeBrowserLauncher -Port $global:WebServer_port
        $global:WebBrowserAutoOpened = $true
    }
}





