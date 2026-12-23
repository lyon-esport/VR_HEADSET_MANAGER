#Load-Config -ConfigFilePath $ConfigFilePath

# Whole text of a config file, UTF-8 (a BOM is honoured), literal path. The file is opened with
# ReadWrite + Delete sharing so a reader never blocks Write-ConfigJson's File.Replace. Throws on
# an I/O error (Read-ConfigJson retries).
function Read-ConfigFileText {
    param([Parameter(Mandatory = $true)][string]$Path)
    $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
    $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
    try {
        $sr = [System.IO.StreamReader]::new($fs, [System.Text.UTF8Encoding]::new($false), $true)
        try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally {
        $fs.Dispose()
    }
}

# Full path of the live config.json. One place for the path every module used to build itself.
# Example: $cfgPath = Get-ConfigFilePath
function Get-ConfigFilePath {
    return (Join-Path -Path $global:ScriptPath -ChildPath 'config\config.json')
}

# Parsed content of any JSON file (UTF-8, BOM tolerated, literal path), read with ReadWrite +
# Delete sharing like the config reader. A sharing violation (a writer swapping the file in) is
# retried up to -Retries times, 50..250 ms apart. An empty file gives $null. Throws when the file
# is missing, unreadable after the retries, or not valid JSON - a drop-in for
# "Get-Content -Raw | ConvertFrom-Json" inside an existing try/catch. A JSON array is returned
# as one array (not unrolled), as ConvertFrom-Json gives it.
# Example: $meta = Read-JsonFile -Path $metaPath
function Read-JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int]$Retries = 5
    )
    $text = $null
    for ($attempt = 1; ; $attempt++) {
        try {
            $text = Read-ConfigFileText -Path $Path
            break
        } catch {
            $ex = $_.Exception
            if ($ex -is [System.Management.Automation.MethodInvocationException] -and $ex.InnerException) { $ex = $ex.InnerException }
            $notFound = ($ex -is [System.IO.FileNotFoundException]) -or ($ex -is [System.IO.DirectoryNotFoundException])
            $ioError  = ($ex -is [System.IO.IOException]) -or ($ex -is [System.UnauthorizedAccessException])
            if ($notFound -or -not $ioError -or $attempt -gt $Retries) { throw }
            Start-Sleep -Milliseconds (50 * $attempt)
        }
    }
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $obj = $text | ConvertFrom-Json -ErrorAction Stop
    if ($obj -is [array]) { return ,$obj }
    return $obj
}

function Read-ConfigJson {
    <#
    .SYNOPSIS
    Reads and validates a JSON config file interactively.

    .DESCRIPTION
    Attempts to parse the file as JSON. On failure, shows the parse error,
    opens an online validator, and prompts the user to [R]eload, restore
    the [T]emplate, or [Q]uit. Loops until valid JSON is obtained.
    Returns the parsed object on success.

    .PARAMETER NonInteractive
    When set, returns $null on parse failure instead of prompting. Use for
    callers that cannot block on console input (web request handlers, jobs).
    A read that fails with an I/O error is retried up to 5 times (50..250 ms
    apart, ~750 ms in all) first: Write-ConfigJson swaps the file in with
    File.Replace, and a reader opening it at that exact moment can get a
    sharing violation. A parse error is not retried here.
    #>
    param (
        [string]$ConfigFilePath,
        [switch]$NonInteractive
    )

    $configContent = $null
    $jsonValid = $false
    $attempt = 0
    while (-not $jsonValid) {
        $attempt++
        try {
            # Literal path, UTF-8 (a BOM is still honoured). Opened with Delete sharing so this
            # read never blocks Write-ConfigJson's File.Replace, and vice versa as far as Windows
            # allows (Get-Content opens without it and collided with the swap).
            $jsonRaw = Read-ConfigFileText -Path $ConfigFilePath
            # An empty or whitespace-only file parses to $null without an error; treat it as a
            # failure, otherwise the caller would load defaults into every global.
            if ([string]::IsNullOrWhiteSpace($jsonRaw)) { throw "the file is empty" }
            $configContent = $jsonRaw | ConvertFrom-Json -ErrorAction Stop
            if ($null -eq $configContent) { throw "the file holds no JSON object" }
            $jsonValid = $true
        }
        catch {
            if ($NonInteractive) {
                # Only an I/O error (sharing violation during a swap) is worth retrying; a parse
                # error means the file really is broken and Get-Config's own retry covers it.
                $ex = $_.Exception
                $ioError = ($ex -is [System.IO.IOException]) -or ($ex -is [System.UnauthorizedAccessException]) -or
                           ($ex.InnerException -is [System.IO.IOException]) -or ($ex.InnerException -is [System.UnauthorizedAccessException])
                if ($ioError -and $attempt -lt 6) { Start-Sleep -Milliseconds (50 * $attempt); continue }
                try { Write-Log ("Read-ConfigJson: parse failed in non-interactive mode: " + $_.Exception.Message) -Level WARNING } catch { }
                return $null
            }
            Write-Host ""
            Write-Host "  *** INVALID JSON: The configuration file contains a syntax error! ***" -ForegroundColor Red -BackgroundColor Black
            Write-Host "  File  : $ConfigFilePath" -ForegroundColor Yellow
            Write-Host "  Error : $($_.Exception.Message)" -ForegroundColor Yellow
            Write-Host ""
            Write-Host "  Opening an online JSON validator in your default browser..." -ForegroundColor Cyan
            Start-Process "https://jsonlint.com"
            Write-Host ""
            Write-Host "  What do you want to do?" -ForegroundColor White
            Write-Host "    [R] Reload   - Edit and save the file, then press R to retry" -ForegroundColor White
            Write-Host "    [T] Template - Overwrite config.json with the default template" -ForegroundColor White
            Write-Host "                   (WARNING: your current config will be lost!)" -ForegroundColor DarkYellow
            Write-Host "    [Q] Quit     - Exit the application" -ForegroundColor White
            Write-Host ""
            $choice = (Read-Host "  Your choice [R/T/Q]").Trim().ToUpper()
            switch ($choice) {
                'R' {
                    Write-Host "  Retrying to load '$ConfigFilePath'..." -ForegroundColor Cyan
                    # Loop will re-read the file on the next iteration
                }
                'T' {
                    $templatePath = Join-Path -Path $global:ScriptPath -ChildPath "templates\config\config.json"
                    if (Test-Path -LiteralPath $templatePath) {
                        Copy-Item -LiteralPath $templatePath -Destination $ConfigFilePath -Force
                        Write-Host "  Default template restored to '$ConfigFilePath'." -ForegroundColor Green
                        Write-Host "  Opening the file in Notepad - please fill in your settings, then restart." -ForegroundColor Yellow
                        notepad $ConfigFilePath
                        Start-Sleep -Seconds 3
                    }
                    else {
                        Write-Host "  Template not found at '$templatePath'. Cannot restore." -ForegroundColor Red
                        Write-Host "  Please fix '$ConfigFilePath' manually, then restart." -ForegroundColor Yellow
                    }
                    exit 1
                }
                'Q' {
                    Write-Host "  Exiting..." -ForegroundColor Yellow
                    exit 1
                }
                default {
                    Write-Host "  Unknown option '$choice'. Please enter R, T or Q." -ForegroundColor Yellow
                    # Loop again without counting it as a new attempt
                }
            }
        }
    }
    return $configContent
}

# Function to load configuration variables from a JSON file
#
# -Interactive: only the main console process at startup passes it (scripts_init.ps1). Every
# other caller - the VRMonitor job, its runspaces, the web server, a reload after a config
# write - reads non-interactively: an invalid file must never open a browser or wait on
# Read-Host in a process nobody is looking at.
# Once a config has been loaded ($global:ConfigLoadedOnce), a read that fails (invalid JSON,
# empty file, a writer mid-replace) is retried once after 200 ms, then the call returns
# $false WITHOUT touching any global, so the process keeps running on its previous values.
function Get-Config {
    param (
        [string]$ConfigFilePath = $global:ConfigFilePath,
        [switch]$Interactive
    )
    if ([string]::IsNullOrWhiteSpace($ConfigFilePath)) {
        $ConfigFilePath = Join-Path -Path $global:ScriptPath -ChildPath "config\config.json"
    }

    # Check whether the file exists
    if (-not (Test-Path -LiteralPath $ConfigFilePath)) {
        Write-Host "Configuration file does not exist..." -ForegroundColor Red
        return $false
    }

    $statBeforeRead = $null
    try {
        $statItem = Get-Item -LiteralPath $ConfigFilePath -ErrorAction Stop
        $statBeforeRead = '{0}|{1}|{2}' -f $ConfigFilePath, $statItem.LastWriteTimeUtc.Ticks, $statItem.Length
    } catch { }

    # Read and validate the JSON file content
    if ($Interactive -and -not $global:ConfigLoadedOnce) {
        $configContent = Read-ConfigJson -ConfigFilePath $ConfigFilePath
    } else {
        $configContent = $null
        try { $configContent = Read-ConfigJson -ConfigFilePath $ConfigFilePath -NonInteractive } catch { $configContent = $null }
        if ($null -eq $configContent) {
            Start-Sleep -Milliseconds 200
            try { $configContent = Read-ConfigJson -ConfigFilePath $ConfigFilePath -NonInteractive } catch { $configContent = $null }
        }
        if ($null -eq $configContent) {
            $keepMsg = "Get-Config: '$ConfigFilePath' could not be read or parsed"
            if ($global:ConfigLoadedOnce) {
                $keepMsg += " - keeping the previously loaded values"
            } else {
                $keepMsg += " - no configuration loaded"
            }
            if ($global:logFile -and (Get-Command Write-Log -ErrorAction SilentlyContinue)) {
                try { Write-Log $keepMsg -Level WARNING } catch { Write-Host $keepMsg -ForegroundColor Yellow }
            } else {
                Write-Host $keepMsg -ForegroundColor Yellow
            }
            return $false
        }
    }
    $sourcesPath = Join-Path -Path $global:ScriptPath -ChildPath "sources"


    # Load mandatory global variables from the JSON file
    $global:SelectedLanguage = $configContent.language
    $global:knownHeadsetsFile = $configContent.Paths.knownHeadsetsFile
    # Was three Write-Host lines on every call. Get-Config runs on every VRMonitor slow tick,
    # and inside a background job Write-Host records pile up in the parent process. Logged
    # at DEBUG once logging is set up (a later call); silent on the first load.
    if ($global:logFile -and $global:debugLevelToFile -and (Get-Command Write-Log -ErrorAction SilentlyContinue)) {
        Write-Log ("Config: {0} (language {1}, headsets file {2})" -f $ConfigFilePath, $global:SelectedLanguage, $global:knownHeadsetsFile) -Level DEBUG
    }
    
    $global:knownHeadsetsFilePath       = Join-Path -Path $(Join-Path -Path $global:ScriptPath -ChildPath "data") -ChildPath $global:knownHeadsetsFile
    $global:knownKiosksFilePath = Join-Path -Path $global:ScriptPath -ChildPath "data\known_kiosks.csv"

    $global:AppCacheFileName = $configContent.Paths.AppCacheFileName
    $global:AppCacheFilePath = Join-Path -Path $(Join-Path -Path $global:ScriptPath -ChildPath "data") -ChildPath $global:AppCacheFileName

    # Migrate app_names.csv -> known_apps.csv automatically
    if ($global:AppCacheFilePath -like "*app_names.csv") {
        $newPath = $global:AppCacheFilePath -replace 'app_names\.csv$', 'known_apps.csv'
        if ((Test-Path -LiteralPath $global:AppCacheFilePath) -and -not (Test-Path -LiteralPath $newPath)) {
            Rename-Item -LiteralPath $global:AppCacheFilePath -NewName (Split-Path $newPath -Leaf) -ErrorAction SilentlyContinue
        }
        $configContent.Paths.AppCacheFileName = 'known_apps.csv'
        # Re-read under the config lock and change only this field, so a write made by another
        # process since our read is not overwritten.
        try {
            $migLock = Enter-VqaLock -TimeoutMs 5000
            try {
                $fresh = Read-ConfigJson -ConfigFilePath $ConfigFilePath -NonInteractive
                if ($fresh -and $fresh.Paths) {
                    $fresh.Paths.AppCacheFileName = 'known_apps.csv'
                    Write-ConfigJson -Object $fresh -Path $ConfigFilePath -Depth 20
                }
            } finally { if ($migLock) { Exit-VqaLock -Stream $migLock } }
        } catch {}
        $global:AppCacheFileName = 'known_apps.csv'
        $global:AppCacheFilePath = $newPath
        Write-Host "Config: migrated app_names.csv to known_apps.csv"
    }


    $global:knownHeadsetsSCRCPYFilePath = Join-Path -Path $(Join-Path -Path $global:ScriptPath -ChildPath "data") -ChildPath $($global:knownHeadsetsFile).Replace(".csv","_SCRCPY.csv")
    $global:scrcpyFolder = Join-Path -Path $sourcesPath -ChildPath $configContent.scrcpy.folder
    $global:scrcpyFilePath = Join-Path -Path $global:scrcpyFolder -ChildPath "scrcpy.exe" 
    [PSCustomObject]$global:scrcpyParameters = @($configContent.scrcpy.parameters)
    if ($configContent.scrcpy.recordFolder) {
        $repairedRecordFolder = Repair-MojibakeUtf8String -Value $configContent.scrcpy.recordFolder
        if ($repairedRecordFolder -ne $configContent.scrcpy.recordFolder) {
            Write-Log ("Repaired mojibake in scrcpy.recordFolder: '{0}' -> '{1}'" -f $configContent.scrcpy.recordFolder, $repairedRecordFolder) -Level WARNING
            $configContent.scrcpy.recordFolder = $repairedRecordFolder
            # Same as above: re-read under the lock, change only this field.
            try {
                $repLock = Enter-VqaLock -TimeoutMs 5000
                try {
                    $fresh = Read-ConfigJson -ConfigFilePath $ConfigFilePath -NonInteractive
                    if ($fresh -and $fresh.scrcpy) {
                        $fresh.scrcpy.recordFolder = $repairedRecordFolder
                        Write-ConfigJson -Object $fresh -Path $ConfigFilePath -Depth 20
                    }
                } finally { if ($repLock) { Exit-VqaLock -Stream $repLock } }
            } catch {}
        }
    }
    # Absolute (C:\...) and UNC (\\nas\...) paths are used as they are; a relative path is taken from
    # the application folder. (The old test, `-contains "\" -or "/"`, was always true, so a relative
    # path silently resolved against whatever the process working directory happened to be.)
    $recordFolderCfg = [string]$configContent.scrcpy.recordFolder
    if ([string]::IsNullOrWhiteSpace($recordFolderCfg) -or [System.IO.Path]::IsPathRooted($recordFolderCfg)) {
        $global:scrcpyRecordFolder = $recordFolderCfg
    } else {
        $global:scrcpyRecordFolder = Join-Path -Path $global:ScriptPath -ChildPath $recordFolderCfg
    }
    $global:scrcpyRecordMinFreeSpaceGB = if ($null -ne $configContent.scrcpy.recordMinFreeSpaceGB) { [int]$configContent.scrcpy.recordMinFreeSpaceGB } else { 5 }
    $global:scrcpyDefaultFps = if ($null -ne $configContent.scrcpy.defaultFps) { [int]$configContent.scrcpy.defaultFps } else { 30 }
    $global:scrcpyDefaultBitrateMbps = if ($null -ne $configContent.scrcpy.defaultBitrateMbps) { [int]$configContent.scrcpy.defaultBitrateMbps } else { 8 }
    # How a RUNNING scrcpy session moves to USB once the headset is cabled: 'stable' waits
    # usb_switch_stable_sec of continuous presence (and no recording), 'immediate' switches on
    # detection, 'next_start' never interrupts a session. Anything else falls back to 'stable'.
    $usbSwitchMode = if ($configContent.scrcpy.usb_switch_mode) { ([string]$configContent.scrcpy.usb_switch_mode).ToLowerInvariant() } else { 'stable' }
    if (@('stable','immediate','next_start') -notcontains $usbSwitchMode) { $usbSwitchMode = 'stable' }
    $global:scrcpyUsbSwitchMode      = $usbSwitchMode
    $global:scrcpyUsbSwitchStableSec = if ($null -ne $configContent.scrcpy.usb_switch_stable_sec) { [Math]::Max(1, [int]$configContent.scrcpy.usb_switch_stable_sec) } else { 10 }
    # A capture resolved over the non-preferred WiFi ADB mode waits up to this many seconds for the
    # preferred one before starting, so the watchdog does not move it (and freeze it) right after. 0 = never wait.
    # Captures send no input to the headset (scrcpy --no-control) unless this is true: only for tests
    # that need to drive the headset from the capture. true also brings back the models' stay_awake.
    $global:scrcpyAllowControl = ($configContent.scrcpy.allow_control -eq $true)
    $global:scrcpyPreferredWifiWaitSec = if ($null -ne $configContent.scrcpy.preferred_wifi_wait_sec) { [Math]::Max(0, [Math]::Min(30, [int]$configContent.scrcpy.preferred_wifi_wait_sec)) } else { 8 }
    # A capture started while the headset is still booting records black frames (the compositor is
    # not up yet). start-screenCopy waits until the headset uptime reaches this many seconds
    # (Wait-HeadsetBootSettled). 0 = never wait.
    $global:scrcpyBootSettleSec = if ($null -ne $configContent.scrcpy.boot_settle_sec) { [Math]::Max(0, [int]$configContent.scrcpy.boot_settle_sec) } else { 15 }


    $global:ADBWirelessActivatorAPK = Join-Path -Path $(Join-Path -Path $sourcesPath -ChildPath $configContent.apk.adbWirelessActivatorFolder) -ChildPath $configContent.apk.adbWirelessActivatorApk
    $global:ADBWirelessActivatorPackageName = $configContent.apk.adbWirelessActivatorPackageName

    # ADB auto-enable app (S10-6). Null guards: a config.json written before S10-6 has no such keys.
    $autoEnableFolder = if ($configContent.apk.adbAutoEnableFolder) { [string]$configContent.apk.adbAutoEnableFolder } else { [string]$configContent.apk.adbWirelessActivatorFolder }
    $autoEnableApk    = if ($configContent.apk.adbAutoEnableApk) { [string]$configContent.apk.adbAutoEnableApk } else { "eu.project_simple.adbautoenable-3.0.0.apk" }
    $global:ADBAutoEnableAPK = Join-Path -Path (Join-Path -Path $sourcesPath -ChildPath $autoEnableFolder) -ChildPath $autoEnableApk
    $global:ADBAutoEnablePackageName = if ($configContent.apk.adbAutoEnablePackageName) { [string]$configContent.apk.adbAutoEnablePackageName } else { "eu.project_simple.adbautoenable" }

    # Retired (ADR-0054): the VRHM Companion replaces it. true offers its install again in the web UI and the console.
    $global:ADBAutoEnableOffered = if ($null -ne $configContent.apk.adbAutoEnableOffered) { [bool]$configContent.apk.adbAutoEnableOffered } else { $false }

    # VRHM Companion app (ADR-0042). Null guards: a config.json written before it has no such keys.
    $companionFolder = if ($configContent.apk.companionFolder) { [string]$configContent.apk.companionFolder } else { "VRHM Companion" }
    $companionApk    = if ($configContent.apk.companionApk) { [string]$configContent.apk.companionApk } else { "VRHM-Companion.apk" }
    $global:CompanionAPK = Join-Path -Path (Join-Path -Path $sourcesPath -ChildPath $companionFolder) -ChildPath $companionApk
    $global:CompanionPackageName = if ($configContent.apk.companionPackageName) { [string]$configContent.apk.companionPackageName } else { "com.vrheadsetmanager.companion" }
    $global:CompanionApproveService = "$($global:CompanionPackageName)/$($global:CompanionPackageName).ApproveService"
    # Legacy fallback only: the bundled companion version is read from the APK itself
    # (Get-CompanionBundledVersion). apk.companionVersion is retired (templates\config\config_changes.json,
    # ADR-0047) and removed from config.json at the next start; read here only while it is still there.
    $global:CompanionVersion = if ($configContent.apk.companionVersion) { [string]$configContent.apk.companionVersion } else { '' }

    # Companion telemetry push (ADR-0043). telemetry_stale_sec: how long a pushed snapshot stays
    # trusted before the ADB telemetry poll resumes as fallback (floor 2 s). report_interval_sec:
    # the tick period the companion app is asked to use (floor 1 s). Null guards: a config.json
    # written before this feature has no 'companion' section.
    $compStale = if ($null -ne $configContent.companion.telemetry_stale_sec) { try { [int]$configContent.companion.telemetry_stale_sec } catch { 10 } } else { 10 }
    $compInterval = if ($null -ne $configContent.companion.report_interval_sec) { try { [int]$configContent.companion.report_interval_sec } catch { 1 } } else { 1 }
    if ($compInterval -lt 1) { $compInterval = 1 }
    # Stale window must cover at least two report intervals (and never under 6 s), or a healthy push looks stale.
    $compStaleFloor = [Math]::Max(6, 2 * $compInterval)
    if ($compStale -lt $compStaleFloor) { $compStale = $compStaleFloor }
    $global:Companion_telemetry_stale_sec = $compStale
    $global:Companion_report_interval_sec = $compInterval
    # Periodic full resend (E4, local-probes 7) in minutes (floor 1, cap 60) and the per-probe overrides
    # sent back to the companion (id -> @{enabled;everySec}); both optional in an older config.json.
    $compFullMin = if ($null -ne $configContent.companion.full_resend_min) { try { [int]$configContent.companion.full_resend_min } catch { 5 } } else { 5 }
    if ($compFullMin -lt 1) { $compFullMin = 1 }
    if ($compFullMin -gt 60) { $compFullMin = 60 }
    $global:Companion_full_resend_min = $compFullMin
    # Automatic install / update of the Companion on the headsets (ADR-0054): off, update, install_update (default).
    $compAutoMode = ([string]$configContent.companion.auto_update_mode).Trim().ToLowerInvariant()
    $global:Companion_auto_update_mode = if ($compAutoMode -in @('off', 'update', 'install_update')) { $compAutoMode } else { 'install_update' }
    $global:Companion_probe_overrides = if ($null -ne $configContent.companion.probe_overrides) { $configContent.companion.probe_overrides } else { $null }

    # Push to talk (modules\voice_ptt.ps1, docs\talk-technical.md). Every value has a default so a
    # config.json written before the "PTT" section existed still loads. duck_level is only a
    # request (percent): the Companion app decides the real ducking depth on the headset.
    $pttCfg = $configContent.PTT
    $global:PTT_enabled  = if ($pttCfg -and $null -ne $pttCfg.enabled) { [bool]$pttCfg.enabled } else { $true }
    $global:PTT_chime    = if ($pttCfg -and $null -ne $pttCfg.chime) { [bool]$pttCfg.chime } else { $true }
    $global:PTT_duck     = if ($pttCfg -and $null -ne $pttCfg.duck) { [bool]$pttCfg.duck } else { $true }
    $pttDuckLevel = if ($pttCfg -and $null -ne $pttCfg.duck_level) { try { [int]$pttCfg.duck_level } catch { 30 } } else { 30 }
    $global:PTT_duck_level = [Math]::Min(100, [Math]::Max(0, $pttDuckLevel))
    $global:PTT_operator_voice_in_stream = if ($pttCfg -and $null -ne $pttCfg.operator_voice_in_stream) { [bool]$pttCfg.operator_voice_in_stream } else { $false }
    $global:PTT_record_player_answers    = if ($pttCfg -and $null -ne $pttCfg.record_player_answers) { [bool]$pttCfg.record_player_answers } else { $false }
    $global:PTT_latch_mode = if ($pttCfg -and $null -ne $pttCfg.latch_mode) { [bool]$pttCfg.latch_mode } else { $false }
    # How the headset microphone reaches the PC: auto (headset app, scrcpy when it cannot), companion or scrcpy.
    $pttMicSrc = if ($pttCfg -and $null -ne $pttCfg.headset_mic_source) { ([string]$pttCfg.headset_mic_source).Trim().ToLowerInvariant() } else { 'auto' }
    $global:PTT_headset_mic_source = if ($pttMicSrc -in @('auto', 'companion', 'scrcpy')) { $pttMicSrc } else { 'auto' }
    # Codec of a headset microphone sent by the headset app for a Listen: g722 (no codec delay, the shortest) or
    # opus (smaller). Both in 20 ms packets.
    $pttListenCodec = if ($pttCfg -and $null -ne $pttCfg.listen_codec) { ([string]$pttCfg.listen_codec).Trim().ToLowerInvariant() } else { 'g722' }
    $global:PTT_listen_codec = if ($pttListenCodec -in @('g722', 'opus')) { $pttListenCodec } else { 'g722' }
    $pttHotkey = if ($pttCfg -and $null -ne $pttCfg.hotkey) { ([string]$pttCfg.hotkey).Trim() } else { 'Space' }
    $global:PTT_hotkey = if ($pttHotkey) { $pttHotkey } else { 'Space' }
    # A headset next to the operator plays their voice more quietly (no echo, no howl).
    $global:PTT_near_voice_reduction = if ($pttCfg -and $null -ne $pttCfg.near_voice_reduction) { [bool]$pttCfg.near_voice_reduction } else { $true }
    # The PC levels a quiet headset microphone (Listen, conference, Talk button answers), up to +20 dB.
    $global:PTT_listen_agc = if ($pttCfg -and $null -ne $pttCfg.listen_agc) { [bool]$pttCfg.listen_agc } else { $true }
    # Talk button of the capture pages: seconds the player is still heard after the operator stopped talking.
    $pttTail = if ($pttCfg -and $null -ne $pttCfg.answer_tail_sec) { try { [int]$pttCfg.answer_tail_sec } catch { 0 } } else { 0 }
    $global:PTT_answer_tail_sec = [Math]::Min(60, [Math]::Max(0, $pttTail))
    # Announce: the microphone opens once the announcement sound ended (false: at once, voice and sound together).
    $global:PTT_announce_wait_chime = if ($pttCfg -and $null -ne $pttCfg.announce_wait_chime) { [bool]$pttCfg.announce_wait_chime } else { $false }
    # Players' microphones kept ready (unheard) while a voice link is ready, headset app 1.8+ only (ADR-0059).
    $global:PTT_ready_player_mics = if ($pttCfg -and $null -ne $pttCfg.ready_player_mics) { [bool]$pttCfg.ready_player_mics } else { $true }
    # Players heard at the same time in a conference (the loudest ones).
    $pttMaxSpk = if ($pttCfg -and $null -ne $pttCfg.conference_max_speakers) { try { [int]$pttCfg.conference_max_speakers } catch { 4 } } else { 4 }
    $global:PTT_conference_max_speakers = [Math]::Min(8, [Math]::Max(1, $pttMaxSpk))
    # The operator voice is never quieter than this on the headset (0 = it follows the game volume).
    # Voice levels of the headsets (Talk page sliders): headset_speaker_pct was min_voice_volume_pct (read while an
    # old config still has it), headset_mic_pct = how loud the players are heard (100 = as received).
    $pttSpk = 50
    if ($pttCfg -and $null -ne $pttCfg.headset_speaker_pct) { try { $pttSpk = [int]$pttCfg.headset_speaker_pct } catch { $pttSpk = 50 } }
    elseif ($pttCfg -and $null -ne $pttCfg.min_voice_volume_pct) { try { $pttSpk = [int]$pttCfg.min_voice_volume_pct } catch { $pttSpk = 50 } }
    $global:PTT_headset_speaker_pct = [Math]::Min(100, [Math]::Max(0, $pttSpk))
    $pttMic = 100
    if ($pttCfg -and $null -ne $pttCfg.headset_mic_pct) { try { $pttMic = [int]$pttCfg.headset_mic_pct } catch { $pttMic = 100 } }
    $global:PTT_headset_mic_pct = [Math]::Min(200, [Math]::Max(0, $pttMic))
    $pttTransport = if ($pttCfg -and $null -ne $pttCfg.transport) { ([string]$pttCfg.transport).Trim().ToLowerInvariant() } else { 'tcp' }
    if ($pttTransport -notin @('tcp', 'udp')) { $pttTransport = 'tcp' }
    $global:PTT_transport = $pttTransport
    $pttJitter = if ($pttCfg -and $null -ne $pttCfg.jitter_ms) { try { [int]$pttCfg.jitter_ms } catch { 40 } } else { 40 }
    $global:PTT_jitter_ms = [Math]::Min(300, [Math]::Max(20, $pttJitter))
    $pttTimeout = if ($pttCfg -and $null -ne $pttCfg.companion_timeout_ms) { try { [int]$pttCfg.companion_timeout_ms } catch { 1500 } } else { 1500 }
    $global:PTT_companion_timeout_ms = [Math]::Min(5000, [Math]::Max(300, $pttTimeout))
    # The Talk page over HTTPS, in parallel of the HTTP web server (https_talk.ps1, ADR-0052).
    $global:PTT_https_enabled = if ($pttCfg -and $null -ne $pttCfg.https_enabled) { [bool]$pttCfg.https_enabled } else { $true }
    $pttHttpsPort = if ($pttCfg -and $null -ne $pttCfg.https_port) { try { [int]$pttCfg.https_port } catch { 8443 } } else { 8443 }
    if ($pttHttpsPort -lt 1024 -or $pttHttpsPort -gt 65535) { $pttHttpsPort = 8443 }
    $global:PTT_https_port = $pttHttpsPort

    $global:VRMonitor_refresh_timer = $configContent.VRMonitor.refresh_timer

    # Background LAN discovery of headsets (VRMonitor.networkDiscovery).
    # Optional section: absent on a config predating the feature, hence the null guards.
    $global:HeadsetDiscovery_enabled = if ($null -ne $configContent.VRMonitor.networkDiscovery.enabled) { [bool]$configContent.VRMonitor.networkDiscovery.enabled } else { $true }
    # Floor of 10s enforced here, not only in the UI: a shorter interval would keep an ADB
    # scan of the whole subnet permanently in flight.
    $discoveryInterval = if ($null -ne $configContent.VRMonitor.networkDiscovery.interval_sec) { [int]$configContent.VRMonitor.networkDiscovery.interval_sec } else { 60 }
    if ($discoveryInterval -lt 10) { $discoveryInterval = 10 }
    $global:HeadsetDiscovery_interval_sec = $discoveryInterval

    # ComputerMonitoring
    $global:ComputerMonitoring_refresh_timer_sec = if ($null -ne $configContent.ComputerMonitoring.refresh_timer_sec) { [int]$configContent.ComputerMonitoring.refresh_timer_sec } else { 60 }
    $computerMonitoringFileName = if ($configContent.ComputerMonitoring.file_name) { $configContent.ComputerMonitoring.file_name } else { "computer_monitoring.json" }
    $global:computerMonitoringFilePath = Join-Path -Path $global:ScriptPath -ChildPath "data\$computerMonitoringFileName"

    # VideoQualityAutomation (VQA) - master switch + VQO sub-flag + thresholds
    if ($null -ne $configContent.VideoQualityAutomation) {
        $vqa = $configContent.VideoQualityAutomation
        $global:VQA_Enabled                = [bool]$vqa.enabled
        # Per-section auto-apply flags (replace legacy enabled_VQO). When the legacy
        # field is still present and a per-section flag is missing, the legacy value
        # is mirrored - keeps behaviour identical on upgrade.
        $legacyVqo = if ($null -ne $vqa.enabled_VQO) { [bool]$vqa.enabled_VQO } else { $null }
        $global:VQA_AutoApplyProfiles = if ($null -ne $vqa.auto_apply_profiles) { [bool]$vqa.auto_apply_profiles } elseif ($null -ne $legacyVqo) { $legacyVqo } else { $false }
        $global:VQA_AutoApplyHeadsets = if ($null -ne $vqa.auto_apply_headsets) { [bool]$vqa.auto_apply_headsets } elseif ($null -ne $legacyVqo) { $legacyVqo } else { $false }
        $global:VQA_AutoApplyMediaMtx = if ($null -ne $vqa.auto_apply_mediamtx) { [bool]$vqa.auto_apply_mediamtx } elseif ($null -ne $legacyVqo) { $legacyVqo } else { $false }
        $global:VQA_CooldownCycles    = if ($null -ne $vqa.cooldown_cycles) { [int]$vqa.cooldown_cycles } else { 5 }
        $global:VQA_CooldownFilePath  = Join-Path -Path $global:ScriptPath -ChildPath "data\vqa_cooldown.json"
        # Derived OR for any old call site still reading the legacy global.
        $global:VQA_EnabledVQO        = ($global:VQA_AutoApplyProfiles -or $global:VQA_AutoApplyHeadsets -or $global:VQA_AutoApplyMediaMtx)
        $global:VQA_CpuMaxThreshold        = if ($null -ne $vqa.cpu_max_threshold_percent) { [int]$vqa.cpu_max_threshold_percent } else { 80 }
        $global:VQA_GpuMaxThreshold        = if ($null -ne $vqa.gpu_max_threshold_percent) { [int]$vqa.gpu_max_threshold_percent } else { 80 }
        $global:VQA_CpuMitigationThreshold = if ($null -ne $vqa.cpu_mitigation_threshold_percent) { [int]$vqa.cpu_mitigation_threshold_percent } else { 60 }
        $global:VQA_GpuMitigationThreshold = if ($null -ne $vqa.gpu_mitigation_threshold_percent) { [int]$vqa.gpu_mitigation_threshold_percent } else { 60 }
        $global:VQA_DownscaleStepPercent   = if ($null -ne $vqa.downscale_step_percent) { [int]$vqa.downscale_step_percent } else { 20 }
        $global:VQA_FpsRoundStep           = if ($null -ne $vqa.fps_round_step) { [int]$vqa.fps_round_step } else { 5 }
        $global:VQA_MinMaxSize             = if ($null -ne $vqa.min_max_size_px) { [int]$vqa.min_max_size_px } else { 480 }
        $global:VQA_MinFps                 = if ($null -ne $vqa.min_fps) { [int]$vqa.min_fps } else { 15 }
        $global:VQA_MinBitrateMbps         = if ($null -ne $vqa.min_bitrate_mbps) { [int]$vqa.min_bitrate_mbps } else { 2 }
        $global:VQA_DefaultUncappedMaxSize = if ($null -ne $vqa.default_uncapped_max_size_px) { [int]$vqa.default_uncapped_max_size_px } else { 1800 }
        $global:VQA_VqoConsecutiveCount    = if ($null -ne $vqa.vqo_consecutive_count) { [int]$vqa.vqo_consecutive_count } else { 5 }
        $historyName        = if ($vqa.history_file_name)        { $vqa.history_file_name }        else { "vqa_history.csv" }
        $recommendationName = if ($vqa.recommendation_file_name) { $vqa.recommendation_file_name } else { "vqa_recommendation.json" }
        $originalsName      = if ($vqa.originals_file_name)      { $vqa.originals_file_name }      else { "vqa_originals.json" }
        $appliedName        = if ($vqa.applied_file_name)        { $vqa.applied_file_name }        else { "vqa_applied.json" }
        $global:VQA_HistoryFilePath        = Join-Path -Path $global:ScriptPath -ChildPath "data\$historyName"
        $global:VQA_RecommendationFilePath = Join-Path -Path $global:ScriptPath -ChildPath "data\$recommendationName"
        $global:VQA_OriginalsFilePath      = Join-Path -Path $global:ScriptPath -ChildPath "data\$originalsName"
        $global:VQA_AppliedFilePath        = Join-Path -Path $global:ScriptPath -ChildPath "data\$appliedName"
    } else {
        $global:VQA_Enabled           = $false
        $global:VQA_EnabledVQO        = $false
        $global:VQA_AutoApplyProfiles = $false
        $global:VQA_AutoApplyHeadsets = $false
        $global:VQA_AutoApplyMediaMtx = $false
        $global:VQA_CooldownCycles    = 5
        $global:VQA_CooldownFilePath  = Join-Path -Path $global:ScriptPath -ChildPath "data\vqa_cooldown.json"
    }

    $global:adbFolder = Join-Path -Path $sourcesPath -ChildPath $configContent.ADB.folder
    $global:adbPath = Join-Path -Path $global:adbFolder -ChildPath "adb.exe"
    # Classic WiFi ADB port. It had no guard: a missing or out-of-range value reached every adb connect.
    $adbPortDefault = 5555
    if ($null -ne $configContent.ADB.adbPort_default) {
        try { $adbPortDefault = [int]$configContent.ADB.adbPort_default } catch { $adbPortDefault = 5555 }
    }
    if ($adbPortDefault -lt 1 -or $adbPortDefault -gt 65535) { $adbPortDefault = 5555 }
    $global:adbPort_default = $adbPortDefault
    # USB-first transport: when a known headset is cabled to THIS PC, every ADB call and the
    # scrcpy capture prefer the USB transport and fall back to WiFi when the cable drops.
    $global:ADB_prefer_usb = if ($null -ne $configContent.ADB.prefer_usb) { [bool]$configContent.ADB.prefer_usb } else { $true }

    # WiFi ADB modes (ADR-0034): classic "adb tcpip" (port adbPort_default) and ADB over TLS
    # (Wireless debugging). Both can be searched; one is preferred and the other is the fallback.
    # Applied on the next config reload (slow tick), no restart.
    $global:ADB_wifi_classic_enabled = if ($null -ne $configContent.ADB.wifi_classic_enabled) { [bool]$configContent.ADB.wifi_classic_enabled } else { $true }
    $global:ADB_wifi_tls_enabled     = if ($null -ne $configContent.ADB.wifi_tls_enabled)     { [bool]$configContent.ADB.wifi_tls_enabled }     else { $true }
    # 'tls' (default) or 'classic' = the mode headsets are switched to (S10-5). There is no "no
    # preference" value any more: a missing, legacy ('auto') or unknown value reads as 'tls'.
    $wifiPreferred = if ($configContent.ADB.wifi_preferred_mode) { ([string]$configContent.ADB.wifi_preferred_mode).Trim().ToLowerInvariant() } else { 'tls' }
    if ($wifiPreferred -notin @('classic', 'tls')) { $wifiPreferred = 'tls' }
    $global:ADB_wifi_preferred_mode = $wifiPreferred
    if (-not $global:ADB_wifi_classic_enabled -and -not $global:ADB_wifi_tls_enabled) {
        # Both off would leave no way to reach a headset over WiFi: classic is forced back on.
        $global:ADB_wifi_classic_enabled = $true
        Write-Log "ADB.wifi_classic_enabled and ADB.wifi_tls_enabled are both false - classic WiFi ADB forced on" -Level WARNING
    }
    # With only one mode enabled there is nothing to switch to: the effective mode is that one. A
    # preferred mode that is disabled therefore yields to the other one, without any switching.
    $global:ADB_wifi_effective_preferred = $wifiPreferred
    if (-not ($global:ADB_wifi_classic_enabled -and $global:ADB_wifi_tls_enabled)) {
        $global:ADB_wifi_effective_preferred = if ($global:ADB_wifi_tls_enabled) { 'tls' } else { 'classic' }
    }

    # Preferred information source (ADR-0043 telemetry push). 'companion' (default) = the VRHM
    # Companion app pushes battery/temperature/apps (POST /api/companion/telemetry) and the per-cycle
    # ADB telemetry reads are paused for that headset; a headset with no companion app (so no push)
    # simply falls back to ADB in the poll runspace. 'adb' = VRHM always polls over ADB each cycle
    # (transport per wifi_preferred_mode). This is the GLOBAL default; a per-headset override lives
    # in app_kv headset_info_source_<id> (Resolve-HeadsetInfoSource). An unknown value reads as 'companion'.
    # Default 'companion' (the fleet default is the VRHM Companion push); a headset without the
    # app or push simply falls back to ADB in the poll runspace, so this is safe as a default.
    $infoSource = if ($configContent.ADB.info_source) { ([string]$configContent.ADB.info_source).Trim().ToLowerInvariant() } else { 'companion' }
    if ($infoSource -notin @('adb', 'companion')) { $infoSource = 'companion' }
    $global:ADB_info_source = $infoSource


    $global:Monitoring_headsetTemplate = Join-Path -Path $global:ScriptPath -ChildPath ("\website\template\"+$configContent.Monitoring.HeadsetTemplate)
    $videoTemplateName = if ($configContent.Monitoring.VideoTemplate) { $configContent.Monitoring.VideoTemplate } else { "headset_scrcpy.pshtml" }
    $global:Monitoring_videoTemplate    = Join-Path -Path $global:ScriptPath -ChildPath ("\website\template\"+$videoTemplateName)
    # Guarded and cast like every other threshold. It was not, and a missing key
    # landed here as $null, which website_generator.ps1 then baked into every
    # overlay as "var _TEMP_HIGH = ;" - a syntax error taking the whole overlay
    # script down, from one absent config value.
    $global:Monitoring_fast_charge_wattage              = if ($null -ne $configContent.Monitoring.thresholds.fast_charge_wattage)              { [double]$configContent.Monitoring.thresholds.fast_charge_wattage            } else { 15 }
    $global:Monitoring_temperature_highLevel            = if ($null -ne $configContent.Monitoring.thresholds.temperature_highLevel)            { [int]$configContent.Monitoring.thresholds.temperature_highLevel            } else { 50 }
    $global:Monitoring_temperature_warningLevel         = if ($null -ne $configContent.Monitoring.thresholds.temperature_warningLevel)         { [int]$configContent.Monitoring.thresholds.temperature_warningLevel         } else { 42 }
    # CPU and GPU run much hotter than the battery under load (a Quest 3 sits at 60-65 C while
    # streaming), so they have bands of their own. Reusing the battery bands painted a perfectly
    # normal 65 C red. Skin and battery keep using temperature_*Level above.
    $global:Monitoring_cpu_temperature_highLevel        = if ($null -ne $configContent.Monitoring.thresholds.cpu_temperature_highLevel)        { [int]$configContent.Monitoring.thresholds.cpu_temperature_highLevel        } else { 85 }
    $global:Monitoring_cpu_temperature_warningLevel     = if ($null -ne $configContent.Monitoring.thresholds.cpu_temperature_warningLevel)     { [int]$configContent.Monitoring.thresholds.cpu_temperature_warningLevel     } else { 75 }
    $global:Monitoring_gpu_temperature_highLevel        = if ($null -ne $configContent.Monitoring.thresholds.gpu_temperature_highLevel)        { [int]$configContent.Monitoring.thresholds.gpu_temperature_highLevel        } else { 85 }
    $global:Monitoring_gpu_temperature_warningLevel     = if ($null -ne $configContent.Monitoring.thresholds.gpu_temperature_warningLevel)     { [int]$configContent.Monitoring.thresholds.gpu_temperature_warningLevel     } else { 75 }
    $global:Monitoring_headset_battery_warningLevel      = if ($null -ne $configContent.Monitoring.thresholds.headset_battery_warningLevel)      { [int]$configContent.Monitoring.thresholds.headset_battery_warningLevel      } else { 40 }
    $global:Monitoring_headset_battery_criticalLevel     = if ($null -ne $configContent.Monitoring.thresholds.headset_battery_criticalLevel)     { [int]$configContent.Monitoring.thresholds.headset_battery_criticalLevel     } else { 30 }
    $global:Monitoring_controllers_battery_warningLevel  = if ($null -ne $configContent.Monitoring.thresholds.controllers_battery_warningLevel)  { [int]$configContent.Monitoring.thresholds.controllers_battery_warningLevel  } else { 30 }
    $global:Monitoring_controllers_battery_criticalLevel = if ($null -ne $configContent.Monitoring.thresholds.controllers_battery_criticalLevel) { [int]$configContent.Monitoring.thresholds.controllers_battery_criticalLevel } else { 20 }
    # Bluetooth haptic accessories (vest, sleeves...) reported by OpenHaptic Bridge.
    $global:Monitoring_accessories_battery_warningLevel  = if ($null -ne $configContent.Monitoring.thresholds.accessories_battery_warningLevel)  { [int]$configContent.Monitoring.thresholds.accessories_battery_warningLevel  } else { 50 }
    $global:Monitoring_accessories_battery_criticalLevel = if ($null -ne $configContent.Monitoring.thresholds.accessories_battery_criticalLevel) { [int]$configContent.Monitoring.thresholds.accessories_battery_criticalLevel } else { 20 }

    # mediamtx restream server
    if ($configContent.mediamtx) {
        $global:mediamtxEnabled      = [bool]$configContent.mediamtx.enabled
        $global:mediamtxLogLevel     = if ($configContent.mediamtx.log_level) { $configContent.mediamtx.log_level } else { 'info' }
        $global:mediamtxFolder       = Join-Path -Path $sourcesPath -ChildPath $configContent.mediamtx.folder
        $global:mediamtxFilePath     = Join-Path -Path $global:mediamtxFolder -ChildPath "mediamtx.exe"
        # Resilience: the configured version folder can go stale (package shipped a
        # different mediamtx build than the config references, or the operator moved
        # /renamed a version folder). Without this, Start-MediaMtx just logs
        # "mediamtx.exe not found" every cycle and every stream silently stays black
        # because nothing ever publishes RTSP. Fall back to any other installed
        # version under sources\MediaMTX so streaming still comes up.
        if (-not (Test-Path -LiteralPath $global:mediamtxFilePath)) {
            $mtxParent = Join-Path -Path $sourcesPath -ChildPath "MediaMTX"
            $fallback  = $null
            if (Test-Path -LiteralPath $mtxParent) {
                $fallback = Get-ChildItem -LiteralPath $mtxParent -Directory -ErrorAction SilentlyContinue |
                    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "mediamtx.exe") } |
                    Sort-Object Name -Descending | Select-Object -First 1
            }
            if ($fallback) {
                Write-Log ("mediamtx.exe missing at '{0}' (config mediamtx.folder = '{1}') - falling back to installed version '{2}'" -f `
                    $global:mediamtxFilePath, $configContent.mediamtx.folder, $fallback.Name) -Level WARNING
                $global:mediamtxFolder   = $fallback.FullName
                $global:mediamtxFilePath = Join-Path -Path $global:mediamtxFolder -ChildPath "mediamtx.exe"
            } else {
                Write-Log ("mediamtx.exe missing at '{0}' and no other version found under '{1}' - restreaming will not start" -f `
                    $global:mediamtxFilePath, $mtxParent) -Level ERROR
            }
        }
        $global:mediamtxYmlPath      = Join-Path -Path $global:ScriptPath -ChildPath "config\mediamtx_headsets.yml"
        $global:mediamtxRtspPort     = $configContent.mediamtx.rtsp_port
        $global:mediamtxHlsPort      = $configContent.mediamtx.hls_port
        $global:mediamtxWebrtcPort   = $configContent.mediamtx.webrtc_port
        $global:mediamtxApiPort      = $configContent.mediamtx.api_port
        $global:mediamtxFramerate    = $configContent.mediamtx.stream_framerate
        $global:mediamtxBitrate      = $configContent.mediamtx.stream_bitrate
        $global:mediamtxReencode     = [bool]$configContent.mediamtx.reencode_in_ffmpeg
        $global:mediamtxCodec        = if ($configContent.mediamtx.codec) { $configContent.mediamtx.codec } else { 'h264' }
    } else {
        $global:mediamtxEnabled = $false
    }
    # Video monitor pages: pause WHEP stream when browser tab is hidden
    $global:VideoMonitor_pauseWhenHidden = if ($null -ne $configContent.VideoMonitor.pauseWhenHidden) { [bool]$configContent.VideoMonitor.pauseWhenHidden } else { $true }
    $global:VideoMonitor_pauseWhenHiddenDelaySec = if ($null -ne $configContent.VideoMonitor.pauseWhenHiddenDelay_sec) { [int]$configContent.VideoMonitor.pauseWhenHiddenDelay_sec } else { 10 }
    # ffmpeg.exe
    $ffmpegFolder = if ($configContent.ffmpeg) { $configContent.ffmpeg.folder } else { "ffmpeg" }
    $global:ffmpegFolder = Join-Path -Path $sourcesPath -ChildPath $ffmpegFolder
    $global:ffmpegFilePath = Join-Path -Path $global:ffmpegFolder -ChildPath "ffmpeg.exe"

    # Log verbosity of the two capture child processes (their per-session stderr files
    # in the log folder). Validated against each tool's own level names; anything else
    # falls back to the previous fixed behaviour (ffmpeg 'warning', scrcpy 'info').
    # Raised to 'debug' by the non-regression harness so a failing run can be analysed.
    $ffLevels = @('quiet','panic','fatal','error','warning','info','verbose','debug','trace')
    $ffLevel  = if ($configContent.ffmpeg -and $configContent.ffmpeg.log_level) { ([string]$configContent.ffmpeg.log_level).ToLowerInvariant() } else { 'warning' }
    $global:ffmpegLogLevel = if ($ffLevels -contains $ffLevel) { $ffLevel } else { 'warning' }
    $scLevels = @('verbose','debug','info','warn','error')
    $scLevel  = if ($configContent.scrcpy -and $configContent.scrcpy.log_level) { ([string]$configContent.scrcpy.log_level).ToLowerInvariant() } else { 'info' }
    $global:scrcpyLogLevel = if ($scLevels -contains $scLevel) { $scLevel } else { 'info' }

    # Embedded SQLite database (System.Data.SQLite, x64). One folder per version under
    # sources\sqlite\ (same rule as scrcpy/mediamtx/ffmpeg). Every value has a default so a
    # config.json written before the "database" section existed still loads.
    $dbCfg = $configContent.database
    $dbFolderRel = if ($dbCfg -and $dbCfg.folder) { [string]$dbCfg.folder } else { "sqlite\System.Data.SQLite-1.0.119" }
    $dbFileRel   = if ($dbCfg -and $dbCfg.file)   { [string]$dbCfg.file }   else { "data\vrhm.db" }
    $global:databaseFolder        = Join-Path -Path $sourcesPath -ChildPath $dbFolderRel
    $global:databaseAssemblyPath  = Join-Path -Path $global:databaseFolder -ChildPath "System.Data.SQLite.dll"
    $global:databaseInteropPath   = Join-Path -Path (Join-Path -Path $global:databaseFolder -ChildPath "x64") -ChildPath "SQLite.Interop.dll"
    $global:databaseFilePath      = Join-Path -Path $global:ScriptPath -ChildPath $dbFileRel
    $global:databaseBusyTimeoutMs = if ($dbCfg -and $dbCfg.busy_timeout_ms) { [int]$dbCfg.busy_timeout_ms } else { 5000 }
    $global:databaseRetryMax      = if ($dbCfg -and $null -ne $dbCfg.retry_max) { [int]$dbCfg.retry_max } else { 6 }
    $global:databaseIntegrityCheck = if ($dbCfg -and $dbCfg.integrity_check) { [string]$dbCfg.integrity_check } else { "quick" }
    # Metric history retention, in hours, and how often the maintenance sweep that
    # enforces it is allowed to run. The sweep is deliberately NOT on the insert
    # path: sampling happens on every reading change, and making each sample pay
    # for a prune would put a DELETE inside the monitor's hot write.
    #
    # Named battery_history_hours before migration 006 generalised the table to
    # every metric. The old key is still honoured as a fallback so an operator's
    # existing config.json keeps working untouched - it is their file, and a
    # rename we chose should not silently reset their retention to the default.
    $global:databaseMetricHistoryHours = if ($dbCfg -and $null -ne $dbCfg.metric_history_hours) { [int]$dbCfg.metric_history_hours }
                                         elseif ($dbCfg -and $null -ne $dbCfg.battery_history_hours) { [int]$dbCfg.battery_history_hours }
                                         else { 24 }
    # Kept as an alias: web_server.ps1's legacy /api/battery-history still reads it.
    $global:databaseBatteryHistoryHours = $global:databaseMetricHistoryHours
    $global:databaseMaintenanceIntervalMin = if ($dbCfg -and $null -ne $dbCfg.maintenance_interval_min) { [int]$dbCfg.maintenance_interval_min } else { 60 }
    $global:databaseBackupKeep    = if ($dbCfg -and $dbCfg.backup -and $null -ne $dbCfg.backup.keep) { [int]$dbCfg.backup.keep } else { 5 }
    $global:databaseBackupOnStartup = if ($dbCfg -and $dbCfg.backup -and $null -ne $dbCfg.backup.on_startup) { [bool]$dbCfg.backup.on_startup } else { $true }

    # Console main screen (Show-MainMenu): how often the header and headset table redraw while
    # the operator has typed nothing. 0 turns the live refresh off; otherwise floor 2 s (each
    # redraw reads the status table and the process list).
    $consoleCfg = $configContent.Console
    $global:Console_live_refresh_sec = 5
    if ($consoleCfg -and $null -ne $consoleCfg.live_refresh_sec) {
        $consoleRefresh = [int]$consoleCfg.live_refresh_sec
        $global:Console_live_refresh_sec = if ($consoleRefresh -le 0) { 0 } else { [Math]::Max(2, $consoleRefresh) }
    }

    # Headset DIAG page (headset_diag.html). Every value has a default so a config.json written
    # before the "Diag" section existed still loads. command_presets is kept as an array of
    # @{ name; command } objects exactly as the page renders them.
    $diagCfg = $configContent.Diag
    $global:Diag_auto_refresh_sec  = if ($diagCfg -and $null -ne $diagCfg.auto_refresh_sec)  { [Math]::Max(5, [int]$diagCfg.auto_refresh_sec) } else { 30 }
    $global:Diag_cable_test_passes = if ($diagCfg -and $null -ne $diagCfg.cable_test_passes) { [Math]::Min(10, [Math]::Max(1, [int]$diagCfg.cable_test_passes)) } else { 3 }
    $global:Diag_command_presets   = @()
    if ($diagCfg -and $diagCfg.command_presets) {
        $global:Diag_command_presets = @($diagCfg.command_presets | Where-Object { $_.name -and $_.command } |
            ForEach-Object { [PSCustomObject]@{ name = [string]$_.name; command = [string]$_.command } })
    }

    # Application self-update (ADR-0041). Every value has a default so a config.json written before
    # the "Update" section existed still loads.
    $updCfg = $configContent.Update
    $global:Update_github_repo = 'lyon-esport/VR_HEADSET_MANAGER'
    if ($updCfg -and $updCfg.github_repo -and ([string]$updCfg.github_repo) -match '^[\w.-]+/[\w.-]+$') { $global:Update_github_repo = [string]$updCfg.github_repo }
    $global:Update_dev_branch = 'main'
    if ($updCfg -and $updCfg.dev_branch -and ([string]$updCfg.dev_branch) -match '^[\w./-]+$') { $global:Update_dev_branch = [string]$updCfg.dev_branch }
    $global:Update_health_timeout_sec = if ($updCfg -and $null -ne $updCfg.health_timeout_sec) { [Math]::Max(60, [int]$updCfg.health_timeout_sec) } else { 300 }
    $global:Update_catalog_cache_min  = if ($updCfg -and $null -ne $updCfg.catalog_cache_min)  { [Math]::Max(1, [int]$updCfg.catalog_cache_min)  } else { 10 }

    # Kiosk screenshots: how often the kiosk runspace captures each screen (0 = off,
    # otherwise floor 15 s; a capture is a Chrome DevTools round trip to the kiosk).
    $kioskCfg = $configContent.Kiosks
    # Kiosks.enabled / Apps.enabled: feature switches (see $script:FeatureSwitches). On when absent.
    $global:Kiosks_enabled = Get-FeatureSwitchValue -Config $configContent -Name kiosks
    $global:Apps_enabled   = Get-FeatureSwitchValue -Config $configContent -Name apps
    $global:Kiosks_screenshot_interval_sec = 60
    if ($kioskCfg -and $null -ne $kioskCfg.screenshot_interval_sec) {
        $kv = [int]$kioskCfg.screenshot_interval_sec
        $global:Kiosks_screenshot_interval_sec = if ($kv -le 0) { 0 } else { [Math]::Max(15, $kv) }
    }

    # Recordings catalogue and playback (ADR-0029). Every value has a default so a config.json written
    # before the "Recordings" section existed still loads.
    $recCfg = $configContent.Recordings
    $global:Recordings_rescan_interval_min    = if ($recCfg -and $null -ne $recCfg.rescan_interval_min)    { [Math]::Max(1, [int]$recCfg.rescan_interval_min)    } else { 10 }
    $playbackCfg = if ($recCfg) { $recCfg.playback } else { $null }
    $global:Recordings_playback_max_height    = if ($playbackCfg -and $null -ne $playbackCfg.max_height)    { [Math]::Max(144, [int]$playbackCfg.max_height)    } else { 720 }
    $global:Recordings_playback_fps           = if ($playbackCfg -and $null -ne $playbackCfg.fps)           { [Math]::Max(5, [int]$playbackCfg.fps)           } else { 30 }
    $global:Recordings_playback_bitrate_kbps  = if ($playbackCfg -and $null -ne $playbackCfg.bitrate_kbps)  { [Math]::Max(200, [int]$playbackCfg.bitrate_kbps)  } else { 2000 }
    $global:Recordings_playback_max_sessions  = if ($playbackCfg -and $null -ne $playbackCfg.max_sessions)  { [Math]::Max(1, [int]$playbackCfg.max_sessions)  } else { 2 }
    $global:Recordings_playback_idle_timeout_sec = if ($playbackCfg -and $null -ne $playbackCfg.idle_timeout_sec) { [Math]::Max(10, [int]$playbackCfg.idle_timeout_sec) } else { 30 }

    # Web server
    $global:WebServer_enabled = if ($null -ne $configContent.WebServer.enabled) { [bool]$configContent.WebServer.enabled } else { $false }
    $global:WebServer_port    = if ($configContent.WebServer.port)               { [int]$configContent.WebServer.port }    else { 8080 }
    $global:WebServer_openBrowserOnStartup = if ($null -ne $configContent.WebServer.openBrowserOnStartup) { [bool]$configContent.WebServer.openBrowserOnStartup } else { $true }
    # SSE push channel (ADR-0020). The web server's pump compares the database change
    # counters and nudges connected browsers, so a page re-fetches on a real change
    # instead of waiting for its poll timer. Disabled -> /api/events answers 404, the
    # signal live_events.js uses to stay on the old polling cadence.
    # poll_ms has a 100 ms floor clamped HERE, not only in the UI: the pump is a
    # database read loop, and a value like 5 would spin a runspace for no benefit.
    $global:WebServer_sse_enabled       = if ($null -ne $configContent.WebServer.sse.enabled) { [bool]$configContent.WebServer.sse.enabled } else { $true }
    $global:WebServer_sse_poll_ms       = if ($configContent.WebServer.sse.poll_ms)       { [Math]::Max(100, [int]$configContent.WebServer.sse.poll_ms) } else { 250 }
    $global:WebServer_sse_max_clients   = if ($configContent.WebServer.sse.max_clients)   { [Math]::Max(1, [int]$configContent.WebServer.sse.max_clients) } else { 32 }
    $global:WebServer_sse_heartbeat_sec = if ($configContent.WebServer.sse.heartbeat_sec) { [Math]::Max(5, [int]$configContent.WebServer.sse.heartbeat_sec) } else { 15 }
    # GET /api/debug/webserver (request counts per route, memory, in-memory collection sizes) answers
    # only when this is on, and only to this PC. Off by default.
    $global:WebServer_debug_report      = if ($null -ne $configContent.WebServer.debug_report) { [bool]$configContent.WebServer.debug_report } else { $false }

    # mDNS responder
    $mdnsEnabledRaw = if ($null -ne $configContent.MdnsResponder.enabled) { $configContent.MdnsResponder.enabled } else { $false }
    $global:MdnsResponder_enabled  = ConvertTo-BoolField $mdnsEnabledRaw
    $global:MdnsResponder_hostname = if ($configContent.MdnsResponder.hostname) { $configContent.MdnsResponder.hostname } else { "vrhm" }

    # Network readiness gate (pauses startup until a valid, non-APIPA IP is assigned)
    $global:Network_WaitForValidNetwork  = if ($null -ne $configContent.Network.waitForValidNetwork) { [bool]$configContent.Network.waitForValidNetwork } else { $true }
    $global:Network_CheckIntervalSeconds = if ($configContent.Network.checkIntervalSeconds)          { [int]$configContent.Network.checkIntervalSeconds } else { 5 }

    # Port pools used by Resolve-PortConflict (console_manager.ps1) and the
    # startup orchestrator Confirm-AppPortsAvailable. Each pool is the range
    # the "[1] Increment" option walks when the default port is taken.
    # AllowIncrement = $false (ADB) means the per-call -P override is not wired
    # through the app yet, so increment is not offered; operator can only kill
    # the foreign process or skip.
    $global:AppPortPools = @{
        WebServer       = @{ Default = 8080;  Pool = (8080..8099);  Protocol = 'TCP';  AllowIncrement = $true  }
        MediaMtxRtsp    = @{ Default = 8554;  Pool = (8554..8574);  Protocol = 'Both'; AllowIncrement = $true  }
        MediaMtxHls     = @{ Default = 8888;  Pool = (8888..8908);  Protocol = 'TCP';  AllowIncrement = $true  }
        MediaMtxWebrtc  = @{ Default = 8889;  Pool = (8889..8909);  Protocol = 'Both'; AllowIncrement = $true  }
        MediaMtxApi     = @{ Default = 9997;  Pool = (9997..10017); Protocol = 'TCP';  AllowIncrement = $true  }
        AdbServer       = @{ Default = 5037;  Pool = @();           Protocol = 'TCP';  AllowIncrement = $false }
    }

    # VR Monitor console visibility


   
    # Charge of logging configuration variables with validation and default values
    #get computer name
    $global:computerName = $env:COMPUTERNAME
    $global:logFolder = $(Join-Path -Path $global:ScriptPath -ChildPath "Logs\$($global:computerName)")
    #create log folder if it does not exist
    if (-not (Test-Path -LiteralPath $global:logFolder)) {
        [void][System.IO.Directory]::CreateDirectory($global:logFolder)
    }
    # Generate log file name with current date
    $dateString = Get-Date -Format "yyyy-MM-dd"
    $global:logFile = Join-Path -Path $global:logFolder -ChildPath "log_$dateString.txt"
    
    $global:debugLevelToFile = $configContent.Logging.debugLevelToFile

    # Log files retention policy (days). Default 30; clamp invalid values.
    $parsedRetention = $null
    if ($null -ne $configContent.Logging.logRetentionDays) {
        $parsedRetention = $configContent.Logging.logRetentionDays -as [int]
    }
    if ($null -eq $parsedRetention -or $parsedRetention -lt 1) {
        if ($null -ne $configContent.Logging.logRetentionDays) {
            Write-Host "Invalid Logging.logRetentionDays value: '$($configContent.Logging.logRetentionDays)'. Using default of 30 days." -ForegroundColor Yellow
        }
        $global:logRetentionDays = 30
    } else {
        $global:logRetentionDays = [int]$parsedRetention
    }



    $validLogLevels = @("DEBUG", "INFO", "SUCCESS", "WARNING", "ERROR", "NONE")
    if ($global:debugLevelToFile -notin $validLogLevels) {
        Write-Host "Unknown log level: $global:debugLevelToFile. Set 'DEBUG' as default." -ForegroundColor Yellow
        $global:debugLevelToFile = "DEBUG"
    }
    # The console follows the file level (no separate config setting).
    $global:debugLevelToConsole = $global:debugLevelToFile


    # Verify the loaded variables
    Write-Log "ScriptFolder: $global:ScriptPath" -Level DEBUG
    Write-Log "adbPort_default: $global:adbPort_default" -Level DEBUG
    Write-Log "adbFolder: $global:adbFolder" -Level DEBUG
    Write-Log "scrcpyFolder: $global:scrcpyFolder" -Level DEBUG
    Write-Log "ADBWirelessActivator APK path  $global:ADBWirelessActivator" -Level DEBUG
    Write-Log "debugLevelToFile: $global:debugLevelToFile" -Level DEBUG
    Write-Log "debugLevelToConsole: $global:debugLevelToConsole" -Level DEBUG
    Write-Log "logFolder: $global:logFolder" -Level DEBUG
    Write-Log "logFile: $global:logFile" -Level DEBUG

    $requiredVars = @("knownHeadsetsFile", "adbPort_default", "adbFolder", "scrcpyFolder","logFolder", "logFile")
   
    foreach ($var in $requiredVars) {
        if (-not (Get-Variable -Name $var -ErrorAction SilentlyContinue)) {
            Write-Host "Error : Variable $var is incorrectly set in the configuration file !" -ForegroundColor Red
        }
    }

    # Battery config
    $global:headset_charging_power_W = 13
    if ($null -ne $configContent.Battery.headset_charging_power_W) {
        $global:headset_charging_power_W = [double]$configContent.Battery.headset_charging_power_W
    }

    # Performance / GPU acceleration
    if ($null -ne $configContent.Performance) {
        $perf = $configContent.Performance
        $global:GPU_Acceleration       = if ($null -ne $perf.GPU_Acceleration) { [bool]$perf.GPU_Acceleration } else { $true }
        $global:GPU_Index              = if ($null -ne $perf.GPU_Index) { [int]$perf.GPU_Index } else { 0 }
        $validCaptureModes             = @('StreamOnly','StreamAndLocalWindow','LocalWindow','Headless','WindowHeadless','WindowOnly','LocalOnly')
        $cm                            = if ($perf.Capture_Mode) { [string]$perf.Capture_Mode } else { 'StreamOnly' }
        if ($cm -notin $validCaptureModes) { $cm = 'StreamOnly' }
        $cm                            = switch ($cm) {
            'Headless'       { 'StreamOnly' }
            'WindowHeadless' { 'StreamAndLocalWindow' }
            'WindowOnly'     { 'StreamAndLocalWindow' }
            'LocalOnly'      { 'LocalWindow' }
            default          { $cm }
        }
        $global:CaptureMode            = $cm
        $global:AdaptiveMonitoring_Enabled = if ($null -ne $perf.Adaptive_Monitoring.enabled) { [bool]$perf.Adaptive_Monitoring.enabled } else { $true }
    } else {
        $global:GPU_Acceleration           = $true
        $global:GPU_Index                  = 0
        $global:CaptureMode                = 'StreamOnly'
        $global:AdaptiveMonitoring_Enabled = $true
    }
    # Session cache for the resolved GPU encoder, populated lazily by Get-GpuEncoder.
    # Created once, NEVER reset here: VRMonitor re-runs Get-Config on every slow tick, and
    # wiping the cache made every scrcpy start re-probe the encoders (~11 s before the
    # stream could publish). Get-GpuEncoder invalidates it itself when codec / GPU /
    # acceleration / ffmpeg binary change.
    if (-not (Get-Variable -Name GpuEncoder -Scope Global -ErrorAction SilentlyContinue)) {
        $global:GpuEncoder = $null
    }

    # GLOBAL VARIABLES FOR SCRCPY PROCESS TRACKING AND AUTO-RESTART
    $global:scrcpyProcesses = @() #will keep track of launched scrcpy processes
    $global:scrcpyRestartAuto = $true
    
    Write-Log "Configuration variables successfully loaded" -Level DEBUG
    $global:ConfigLoadedOnce = $true
    # Memo for Test-ConfigChanged: the stat taken BEFORE the read, so a write landing during
    # the read leaves a different stamp and is picked up on the next check.
    if ($null -ne $statBeforeRead) { $script:ConfigStamp = $statBeforeRead }
    $script:FeatureStamp = $null   # the switches are as fresh as the file just read
    return $true
} # OK

# $true when config.json differs (last-write time or length) from what the last successful
# Get-Config in THIS process/runspace loaded, or when nothing was loaded yet. Read-only: only
# Get-Config updates the memo, so a failed parse is retried on the next check. Length is
# compared too, to cover two writes inside one timestamp tick. Example:
#   if (Test-ConfigChanged) { Get-Config | Out-Null }
function Test-ConfigChanged {
    param ([string]$ConfigFilePath = $global:ConfigFilePath)
    if ([string]::IsNullOrWhiteSpace($ConfigFilePath)) { return $true }
    $stamp = $null
    try {
        $item  = Get-Item -LiteralPath $ConfigFilePath -ErrorAction Stop
        $stamp = '{0}|{1}|{2}' -f $ConfigFilePath, $item.LastWriteTimeUtc.Ticks, $item.Length
    } catch { return $true }
    return ($stamp -ne $script:ConfigStamp)
}

# ---- feature switches -----------------------------------------------------------------------------------
# The features an operator can turn off as a whole. A disabled feature runs no background job, answers no web
# route and shows no menu or button; its stored data (kiosk list, favourites...) is kept. -Default is the value
# of a config.json written before the switch existed.
$script:FeatureSwitches = @{
    kiosks = @{ Section = 'Kiosks';                 Global = 'Kiosks_enabled'; Default = $true }
    talk   = @{ Section = 'PTT';                    Global = 'PTT_enabled';    Default = $true }
    vqa    = @{ Section = 'VideoQualityAutomation'; Global = 'VQA_Enabled';    Default = $false }
    apps   = @{ Section = 'Apps';                   Global = 'Apps_enabled';   Default = $true }
}

# Pure. The switch of one feature in a parsed config.json, or its default when the key is absent.
# Example: Get-FeatureSwitchValue -Config $cfg -Name kiosks
function Get-FeatureSwitchValue {
    param($Config, [Parameter(Mandatory)][ValidateSet('kiosks', 'talk', 'vqa', 'apps')][string]$Name)
    $def = $script:FeatureSwitches[$Name]
    $section = if ($Config) { $Config.($def.Section) } else { $null }
    if ($section -and $null -ne $section.enabled) { return [bool]$section.enabled }
    return [bool]$def.Default
}

# The switches are changed from another process too (console, web page): every process follows config.json within a
# second instead of at its next config reload. One file stat per second at most; the file is read only when its stamp
# changed. Sets the $global: of each switch. Never throws. Example: Sync-FeatureSwitches
function Sync-FeatureSwitches {
    try {
        $path = [string]$global:ConfigFilePath
        if (-not $path) { return }
        $now = [datetime]::UtcNow
        if ($script:FeatureCheckAt -and ($now - $script:FeatureCheckAt).TotalMilliseconds -lt 1000) { return }
        $script:FeatureCheckAt = $now
        $fi = [System.IO.FileInfo]::new($path)
        if (-not $fi.Exists) { return }
        $stamp = '{0}|{1}|{2}' -f $path, $fi.LastWriteTimeUtc.Ticks, $fi.Length
        $known = if ($script:FeatureStamp) { $script:FeatureStamp } else { $script:ConfigStamp }
        if (-not $known) { $script:FeatureStamp = $stamp; return }   # nothing loaded here yet: the current values stand
        if ($stamp -eq $known) { return }
        $cfg = (Read-ConfigFileText -Path $path) | ConvertFrom-Json
        if (-not $cfg) { return }
        $script:FeatureStamp = $stamp
        foreach ($name in @($script:FeatureSwitches.Keys)) {
            $varName = $script:FeatureSwitches[$name].Global
            $new = Get-FeatureSwitchValue -Config $cfg -Name $name
            $old = Get-Variable -Name $varName -Scope Global -ValueOnly -ErrorAction SilentlyContinue
            if ($null -ne $old -and [bool]$old -eq $new) { continue }
            Set-Variable -Name $varName -Scope Global -Value $new
            Write-Log ("Feature '{0}' {1} in config.json, applied in this process" -f $name, $(if ($new) { 'enabled' } else { 'disabled' })) -Level INFO
        }
    } catch { }
}

# $true when the feature is on. Example: if (Test-FeatureEnabled -Name kiosks) { Sync-Kiosks }
function Test-FeatureEnabled {
    param([Parameter(Mandatory)][ValidateSet('kiosks', 'talk', 'vqa', 'apps')][string]$Name)
    Sync-FeatureSwitches
    $def = $script:FeatureSwitches[$Name]
    $v = Get-Variable -Name $def.Global -Scope Global -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $v) { return [bool]$def.Default }
    return [bool]$v
}

# Every switch at once, in a fixed order. Example: (Get-FeatureStates).kiosks
function Get-FeatureStates {
    $states = [ordered]@{}
    foreach ($name in 'kiosks', 'talk', 'vqa', 'apps') { $states[$name] = Test-FeatureEnabled -Name $name }
    return $states
}

# Turns a feature on or off: writes config.json and applies it to this process, the others follow within a second.
# Turning Talk off also ends every communication (Set-VoiceEnabled). Returns @{ Ok; Error }.
# Example: Set-FeatureEnabled -Name kiosks -Enabled $false
function Set-FeatureEnabled {
    param(
        [Parameter(Mandatory)][ValidateSet('kiosks', 'talk', 'vqa', 'apps')][string]$Name,
        [Parameter(Mandatory)][bool]$Enabled
    )
    if ($Name -eq 'talk') { return (Set-VoiceEnabled -Enabled $Enabled) }
    $def = $script:FeatureSwitches[$Name]
    try {
        $path = if ($global:ConfigFilePath) { $global:ConfigFilePath } else { Get-ConfigFilePath }
        $lock = Enter-VqaLock -TimeoutMs 5000
        try {
            $cfg = Read-ConfigJson -ConfigFilePath $path -NonInteractive
            if (-not $cfg) { throw 'config.json cannot be read' }
            if (-not $cfg.PSObject.Properties[$def.Section]) { $cfg | Add-Member -NotePropertyName $def.Section -NotePropertyValue ([PSCustomObject]@{}) }
            $cfg.($def.Section) | Add-Member -NotePropertyName enabled -NotePropertyValue $Enabled -Force
            Write-ConfigJson -Object $cfg -Path $path -Depth 20
        } finally { if ($lock) { Exit-VqaLock -Stream $lock } }
        Get-Config -ConfigFilePath $path | Out-Null
        Write-Log ("Feature '{0}' {1}" -f $Name, $(if ($Enabled) { 'enabled' } else { 'disabled' })) -Level INFO
        return @{ Ok = $true; Error = '' }
    } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } }
}

# RETIRED - the headset registry is a table now, validated by the schema and by
# Test-DatabaseIntegrity rather than by re-parsing a CSV header on every start.
# The function is gone rather than left as a stub because its only honest answer
# would have been "yes", and a caller reading that as proof of anything would be
# wrong. Removed callers: main.ps1's pre-boot check.
