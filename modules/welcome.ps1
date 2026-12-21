Add-Type -AssemblyName System.Security

function Show-WelcomeBanner {
    $line = "=" * 62
    Write-Host ""
    Write-Host "  $line" -ForegroundColor Cyan
    Write-Host "  ||                                                          ||" -ForegroundColor Cyan
    Write-Host "  ||           VR HEADSET MANAGER - Setup Wizard              ||" -ForegroundColor White
    Write-Host "  ||                    First-time setup                      ||" -ForegroundColor Yellow
    Write-Host "  ||                                                          ||" -ForegroundColor Cyan
    Write-Host "  $line" -ForegroundColor Cyan
    Write-Host ""
}

function Show-WizardStep {
    param([int]$Step, [int]$Total, [string]$Title)
    $separator = "-" * 50
    Write-Host ""
    Write-Host "  [$Step/$Total] $Title" -ForegroundColor Cyan
    Write-Host "  $separator" -ForegroundColor DarkCyan
}

function Read-WizardKey {
    param(
        [hashtable]$EchoMap,
        [string]$DefaultLabel
    )
    $k = [Console]::ReadKey($true).KeyChar
    $shown = "$k"
    if ([string]::IsNullOrWhiteSpace($shown)) { $shown = "<Enter>" }
    $label = $null
    if ($EchoMap) {
        if ($EchoMap.ContainsKey([string]$k)) { $label = $EchoMap[[string]$k] }
        elseif ($EchoMap.ContainsKey([string]([char]::ToLower($k)))) { $label = $EchoMap[[string]([char]::ToLower($k))] }
    }
    if (-not $label -and $DefaultLabel) { $label = $DefaultLabel }
    if ($label) {
        Write-Host ("  Pressed: [{0}] -> {1}" -f $shown, $label) -ForegroundColor Cyan
    } else {
        Write-Host ("  Pressed: [{0}]" -f $shown) -ForegroundColor Cyan
    }
    return $k
}

function Write-WizardAction {
    param([string]$Message)
    Write-Host ("  > " + $Message) -ForegroundColor DarkGray
}

function Get-DefaultRecordingFolder {
    return (Join-Path ([Environment]::GetFolderPath('MyVideos')) "VR_Records")
}

# Read-ValidPort lives in modules/utils.ps1 (dot-sourced at wizard startup).

function Start-WelcomeBrowserLauncher {
    # Fires a self-terminating background job that polls the web server port
    # until it responds, then opens the default browser. The web server is
    # not started by the wizard - it only comes up later via Start-VRMonitor
    # after main.ps1 finishes loading - so this cannot just call Start-Process
    # immediately, and must not block the wizard while it waits.
    param(
        [int]$Port,
        [string]$Page = "video_monitor.html",
        [int]$TimeoutSec = 30
    )
    $url = "http://localhost:$Port/$Page"
    $job = Start-Job -ScriptBlock {
        param($url, $port, $timeoutSec)
        $deadline = (Get-Date).AddSeconds($timeoutSec)
        while ((Get-Date) -lt $deadline) {
            try {
                $client = New-Object System.Net.Sockets.TcpClient
                $iar = $client.BeginConnect("127.0.0.1", $port, $null, $null)
                if ($iar.AsyncWaitHandle.WaitOne(500) -and $client.Connected) {
                    $client.Close()
                    Start-Process $url
                    return
                }
            } catch { } finally { if ($client) { try { $client.Close() } catch { } } }
            Start-Sleep -Milliseconds 500
        }
    } -ArgumentList $url, $Port, $TimeoutSec
    # Remove the job once it ends, so it does not stay in the session job table.
    try {
        Register-ObjectEvent -InputObject $job -EventName StateChanged -Action {
            if ($Sender.State -in @('Completed', 'Failed', 'Stopped')) {
                Remove-Job -Job $Sender -Force -ErrorAction SilentlyContinue
                Unregister-Event -SourceIdentifier $EventSubscriber.SourceIdentifier -ErrorAction SilentlyContinue
                Remove-Job -Name $EventSubscriber.SourceIdentifier -Force -ErrorAction SilentlyContinue
            }
        } | Out-Null
    } catch { }
}


function Invoke-FfmpegDownload {
    param([string]$SourcesFolder)

    # Full release package: the pinned ffmpeg is already in sources\, nothing to ask.
    $pins = Get-ReleaseBinaryPins -Root (Split-Path -Path $SourcesFolder -Parent)
    if ($pins -and $pins.ContainsKey('ffmpeg')) {
        $bundled = ([string]$pins['ffmpeg'].folder) -replace '/', '\'
        if (Test-Path -LiteralPath (Join-Path (Join-Path $SourcesFolder $bundled) 'ffmpeg.exe') -PathType Leaf) {
            Write-Host ("  ffmpeg {0} is included in this package: sources\{1}" -f $pins['ffmpeg'].version, $bundled) -ForegroundColor Green
            return $bundled
        }
    }

    Write-Host ""
    Write-Host "  [1] Download automatically from GitHub (recommended)" -ForegroundColor White
    Write-Host "  [2] Set path to an existing ffmpeg.exe" -ForegroundColor White
    Write-Host "  [3] Skip - configure later" -ForegroundColor White
    Write-Host ""
    Write-Host "  Choice [1]: " -ForegroundColor Yellow -NoNewline
    $key = Read-WizardKey -EchoMap @{
        '1' = 'Download ffmpeg automatically from GitHub'
        '2' = 'Use existing ffmpeg.exe'
        '3' = 'Skip ffmpeg configuration'
    } -DefaultLabel 'Download ffmpeg automatically from GitHub (default)'

    if ($key -eq '3') {
        Write-Host "  Skipped. Edit ffmpeg.folder in config\config.json to set it later." -ForegroundColor Yellow
        return "ffmpeg"
    } elseif ($key -eq '2') {
        Write-Host ""
        Write-Host "  Enter the full path to ffmpeg.exe:" -ForegroundColor White
        Write-Host "  > " -ForegroundColor Yellow -NoNewline
        $ffmpegExe = Read-Host
        if ((Test-Path -LiteralPath $ffmpegExe) -and $ffmpegExe -like "*.exe") {
            $folder = Split-Path $ffmpegExe -Parent
            Write-Host "  ffmpeg folder set to: $folder" -ForegroundColor Green
            return $folder
        } elseif ((Test-Path -LiteralPath $ffmpegExe -PathType Container) -and (Test-Path -LiteralPath (Join-Path $ffmpegExe "ffmpeg.exe"))) {
            Write-Host "  ffmpeg folder set to: $ffmpegExe" -ForegroundColor Green
            return $ffmpegExe
        } else {
            Write-Host "  Invalid path. Skipping." -ForegroundColor Red
            return "ffmpeg"
        }
    }

    Write-Host ""
    # A release downloads the ffmpeg it was tested with (release.json "binaries", SHA-256 checked);
    # a dev tree takes the latest GitHub release.
    Write-WizardAction "Downloading ffmpeg (this can take 1-2 minutes)..."
    $result = Install-ReleaseOrLatestBinary -Binary ffmpeg -SourcesFolder $SourcesFolder
    if ($result.Success) {
        Write-Host "  ffmpeg installed to: sources\$($result.Folder)" -ForegroundColor Green
        return $result.Folder
    } else {
        Write-Host "  Download failed: $($result.Error)" -ForegroundColor Red
        Write-Host "  Skipping. You can install ffmpeg manually later." -ForegroundColor Yellow
        return "ffmpeg"
    }
}

function Invoke-WelcomeSetup {
    param(
        [string]$ConfigTemplatePath,
        [string]$ConfigOutputPath
    )

    $totalSteps = 6

    # Early-load the modules needed for port-conflict resolution during the
    # port prompts (steps 3-4). The auth phase (step 6) re-uses the same
    # modules. Order matters: utils -> logging -> console_manager -> computer_setup.
    # port_tools (Resolve-PortConflict) and binary_updates (Invoke-FfmpegDownload ->
    # Update-FfmpegBinary) were split out of utils.ps1 by S9-1.
    . (Join-Path $global:ScriptPath "modules\utils.ps1")
    . (Join-Path $global:ScriptPath "modules\port_tools.ps1")
    . (Join-Path $global:ScriptPath "modules\binary_updates.ps1")
    . (Join-Path $global:ScriptPath "modules\logging.ps1")
    . (Join-Path $global:ScriptPath "modules\console_manager.ps1")
    . (Join-Path $global:ScriptPath "modules\computer_setup.ps1")

    # Default port pools used by Resolve-PortConflict in the wizard. Mirrors
    # the values set by Get-Config; declared here because Get-Config has not
    # run yet (config.json does not exist on first launch).
    if (-not $global:AppPortPools) {
        $global:AppPortPools = @{
            WebServer       = @{ Default = 8080;  Pool = (8080..8099);  Protocol = 'TCP';  AllowIncrement = $true  }
            MediaMtxRtsp    = @{ Default = 8554;  Pool = (8554..8574);  Protocol = 'Both'; AllowIncrement = $true  }
            MediaMtxHls     = @{ Default = 8888;  Pool = (8888..8908);  Protocol = 'TCP';  AllowIncrement = $true  }
            MediaMtxWebrtc  = @{ Default = 8889;  Pool = (8889..8909);  Protocol = 'Both'; AllowIncrement = $true  }
            MediaMtxApi     = @{ Default = 9997;  Pool = (9997..10017); Protocol = 'TCP';  AllowIncrement = $true  }
            AdbServer       = @{ Default = 5037;  Pool = @();           Protocol = 'TCP';  AllowIncrement = $false }
        }
    }

    Show-WelcomeBanner

    Write-Host "  Welcome! This wizard will configure VR Headset Manager." -ForegroundColor White
    Write-Host "  All settings can be changed later in config\config.json." -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  Press any key to begin..." -ForegroundColor Yellow
    [Console]::ReadKey($true) | Out-Null

    # Load template as base
    $templateRaw = Get-Content -LiteralPath $ConfigTemplatePath -Raw -Encoding UTF8
    $config = $templateRaw | ConvertFrom-Json

    # ------------------------------------------------------------------
    # Step 1 - Language
    # ------------------------------------------------------------------
    # HIDDEN FOR NOW - fr-FR not production-ready. Re-enable this block and
    # remove the hardcoded $config.language line below once French is ready.
    # Show-WizardStep -Step 1 -Total $totalSteps -Title "Language"
    # Write-Host "  [1] English (en-US)" -ForegroundColor White
    # Write-Host "  [2] Francais (fr-FR)" -ForegroundColor White
    # Write-Host ""
    # Write-Host "  Choice [1]: " -ForegroundColor Yellow -NoNewline
    # $key = Read-WizardKey -EchoMap @{
    #     '1' = 'English (en-US)'
    #     '2' = 'Francais (fr-FR)'
    # } -DefaultLabel 'English (en-US) (default)'
    # if ($key -eq '2') {
    #     $config.language = "fr-FR"
    #     Write-Host "  Language: fr-FR" -ForegroundColor Green
    # } else {
    #     $config.language = "en-US"
    #     Write-Host "  Language: en-US" -ForegroundColor Green
    # }
    $config.language = "en-US"

    # ------------------------------------------------------------------
    # Step 1 - Recording folder
    # ------------------------------------------------------------------
    Show-WizardStep -Step 1 -Total $totalSteps -Title "Recording Folder"
    $defaultFolder = Get-DefaultRecordingFolder
    Write-Host "  Where should scrcpy save screen recordings?" -ForegroundColor White
    Write-Host "  Default: $defaultFolder" -ForegroundColor DarkGray
    Write-Host "  Press Enter to use default, or type a custom path:" -ForegroundColor White
    Write-Host "  > " -ForegroundColor Yellow -NoNewline
    $recordFolder = Read-Host
    if ([string]::IsNullOrWhiteSpace($recordFolder)) {
        $recordFolder = $defaultFolder
    }
    if (-not (Test-Path -LiteralPath $recordFolder)) {
        try {
            Write-WizardAction "Creating folder $recordFolder ..."
            New-Item -ItemType Directory -Path $recordFolder -Force | Out-Null
            Write-Host "  Folder created: $recordFolder" -ForegroundColor Green
        } catch {
            Write-Host "  Could not create folder. Using default path (will be created on first recording)." -ForegroundColor Yellow
            $recordFolder = $defaultFolder
        }
    } else {
        Write-Host "  Folder set to: $recordFolder" -ForegroundColor Green
    }
    $config.scrcpy.recordFolder = $recordFolder

    # ------------------------------------------------------------------
    # Step 2 - Web server port
    # ------------------------------------------------------------------
    Show-WizardStep -Step 2 -Total $totalSteps -Title "Web Server Port"
    Write-Host "  The built-in web server shows headset status in your browser." -ForegroundColor White
    Write-Host "  Default 8080. Use 80 to browse without a port number (http://<pc-name>/)." -ForegroundColor DarkGray
    $wsPort = Read-ValidPort -Label "Web server port" -Default 8080 -Min 1
    $wsPool = $global:AppPortPools.WebServer
    $wsRes  = Resolve-PortConflict -Service 'WebServer' -CurrentPort $wsPort -Pool $wsPool.Pool -Protocol $wsPool.Protocol -AllowIncrement:$wsPool.AllowIncrement
    $wsPort = [int]$wsRes.NewPort
    $config.WebServer.port = $wsPort
    Write-Host "  Web server: http://localhost:$wsPort" -ForegroundColor Green

    # ------------------------------------------------------------------
    # Step 3 - MediaMTX ports
    # ------------------------------------------------------------------
    Show-WizardStep -Step 3 -Total $totalSteps -Title "MediaMTX Streaming Ports"
    Write-Host "  MediaMTX streams headset video to OBS and the web dashboard." -ForegroundColor White
    Write-Host "  Default ports: RTSP 8554 | HLS 8888 | WebRTC 8889 | API 9997" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  Customize ports? [Y/N, default N]: " -ForegroundColor Yellow -NoNewline
    $key = Read-WizardKey -EchoMap @{
        'y' = 'Customize MediaMTX ports'
        'n' = 'Keep default MediaMTX ports'
    } -DefaultLabel 'Keep default MediaMTX ports (default)'
    if ($key -eq 'Y' -or $key -eq 'y') {
        $config.mediamtx.rtsp_port   = Read-ValidPort -Label "RTSP port"   -Default 8554
        $config.mediamtx.hls_port    = Read-ValidPort -Label "HLS port"    -Default 8888
        $config.mediamtx.webrtc_port = Read-ValidPort -Label "WebRTC port" -Default 8889
        $config.mediamtx.api_port    = Read-ValidPort -Label "API port"    -Default 9997
        Write-Host "  MediaMTX ports configured." -ForegroundColor Green
    } else {
        Write-Host "  Keeping default MediaMTX ports." -ForegroundColor Yellow
    }

    # Validate every MediaMTX port (whether default or custom) against the
    # local port-availability check. Conflicts trigger Resolve-PortConflict.
    $mtxChecks = @(
        @{ Service='MediaMTX RTSP';   ConfigKey='rtsp_port';   PoolKey='MediaMtxRtsp'   }
        @{ Service='MediaMTX HLS';    ConfigKey='hls_port';    PoolKey='MediaMtxHls'    }
        @{ Service='MediaMTX WebRTC'; ConfigKey='webrtc_port'; PoolKey='MediaMtxWebrtc' }
        @{ Service='MediaMTX API';    ConfigKey='api_port';    PoolKey='MediaMtxApi'    }
    )
    foreach ($m in $mtxChecks) {
        $pool   = $global:AppPortPools[$m.PoolKey]
        $curVal = [int]$config.mediamtx.($m.ConfigKey)
        $res    = Resolve-PortConflict -Service $m.Service -CurrentPort $curVal -Pool $pool.Pool -Protocol $pool.Protocol -AllowIncrement:$pool.AllowIncrement
        $config.mediamtx.($m.ConfigKey) = [int]$res.NewPort
    }

    # ------------------------------------------------------------------
    # Step 4 - FFmpeg
    # ------------------------------------------------------------------
    Show-WizardStep -Step 4 -Total $totalSteps -Title "FFmpeg"
    Write-Host "  FFmpeg is used by MediaMTX to capture and re-encode streams." -ForegroundColor White
    $sourcesFolder = Join-Path $global:ScriptPath "sources"
    $ffmpegFolder = Invoke-FfmpegDownload -SourcesFolder $sourcesFolder
    $config.ffmpeg.folder = $ffmpegFolder

    # ------------------------------------------------------------------
    # Step 5 - Shortcuts (Desktop + Windows startup)
    # ------------------------------------------------------------------
    Show-WizardStep -Step 5 -Total $totalSteps -Title "Shortcuts"
    Write-Host "  Shortcuts are named 'VR Headset Manager v<version>'. They can be changed later" -ForegroundColor DarkGray
    Write-Host "  in the web configuration page (General) or the console Configuration menu." -ForegroundColor DarkGray
    Write-Host ""
    $shortcutSummary = @()
    Write-Host "  Create a shortcut on the Desktop? [Y/N, default Y]: " -ForegroundColor Yellow -NoNewline
    $key = Read-WizardKey -EchoMap @{
        'y' = 'Create a Desktop shortcut'
        'n' = 'No Desktop shortcut'
    } -DefaultLabel 'Create a Desktop shortcut (default)'
    if ($key -notin @('n', 'N')) {
        $r = New-AppShortcut -Location Desktop
        if ($r.Ok) { Write-Host "  Desktop shortcut created: $($r.Path)" -ForegroundColor Green; $shortcutSummary += 'Desktop' }
        else { Write-Host "  Could not create the Desktop shortcut: $($r.Error)" -ForegroundColor Yellow }
    }
    Write-Host ""
    Write-Host "  Start VR Headset Manager automatically when Windows starts?" -ForegroundColor White
    Write-Host "  (adds a shortcut to your Startup folder) [Y/N, default N]: " -ForegroundColor Yellow -NoNewline
    $key = Read-WizardKey -EchoMap @{
        'y' = 'Start with Windows'
        'n' = 'Do not start with Windows'
    } -DefaultLabel 'Do not start with Windows (default)'
    if ($key -in @('y', 'Y')) {
        $r = New-AppShortcut -Location Startup
        if ($r.Ok) { Write-Host "  Startup shortcut created: $($r.Path)" -ForegroundColor Green; $shortcutSummary += 'Windows startup' }
        else { Write-Host "  Could not create the Startup shortcut: $($r.Error)" -ForegroundColor Yellow }
    }

    # ------------------------------------------------------------------
    # Write config.json
    # ------------------------------------------------------------------
    Write-Host ""
    Write-WizardAction "Writing config\config.json ..."
    try {
        Write-ConfigJson -Object $config -Path $ConfigOutputPath -Depth 20
    } catch {
        $diag = Test-FolderWriteAccess -Path $ConfigOutputPath
        Write-Host "  Error: Could not write '$ConfigOutputPath'." -ForegroundColor Red
        Write-Host "  $($diag.Reason)" -ForegroundColor Red
        Write-Host "  Fix: move the app folder to a location you can write to (e.g. Documents or a dedicated D:\Apps\... folder), or run this app as Administrator." -ForegroundColor Yellow
        Read-Host "Press enter to exit"
        exit 1
    }

    # ------------------------------------------------------------------
    # Step 6 - System authorizations (firewall rules + URL ACL)
    # Bundled into ONE elevated console so the operator deals with admin
    # rights once before the app launches.
    # ------------------------------------------------------------------
    Show-WizardStep -Step 6 -Total $totalSteps -Title "System Authorizations"
    Write-Host "  The next step will request administrator rights once to register:" -ForegroundColor White
    Write-Host "    - ADB firewall rule" -ForegroundColor DarkGray
    Write-Host "    - MediaMTX firewall rules (RTSP/HLS/WebRTC ports)" -ForegroundColor DarkGray
    Write-Host "    - Web server firewall rule (port " -ForegroundColor DarkGray -NoNewline
    Write-Host "$($config.WebServer.port)" -ForegroundColor DarkGray -NoNewline
    Write-Host ")" -ForegroundColor DarkGray
    Write-Host "    - HTTP URL reservation (so the web server runs without admin)" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "  A Windows UAC prompt will appear, then a console window will" -ForegroundColor White
    Write-Host "  ask Y/N for each rule. Press any key to continue..." -ForegroundColor Yellow
    [Console]::ReadKey($true) | Out-Null

    try {
        Write-WizardAction "Loading setup modules..."
        . (Join-Path $global:ScriptPath "modules\logging.ps1")
        . (Join-Path $global:ScriptPath "modules\config_files_loader.ps1")
        . (Join-Path $global:ScriptPath "modules\computer_setup.ps1")

        Write-WizardAction "Loading translation strings..."
        $lang = $config.language
        $translationsFolder = Join-Path $global:ScriptPath "modules\translations"
        $langFile = Join-Path $translationsFolder "$lang.psd1"
        if (-not (Test-Path -LiteralPath $langFile)) {
            $langFile = Join-Path $translationsFolder "en-US.psd1"
        }
        if (Test-Path -LiteralPath $langFile) {
            $global:msg = Import-PowerShellDataFile -LiteralPath $langFile
        } else {
            $global:msg = @{}
        }

        Write-WizardAction "Loading config values into runtime globals..."
        $configLoaded = Get-Config -ConfigFilePath $ConfigOutputPath
        if (-not $configLoaded) {
            throw "Get-Config could not load '$ConfigOutputPath' (file missing or invalid JSON)."
        }

        Write-WizardAction "Requesting administrator rights and opening the batch authorization console..."
        Initialize-ComputerSetup
        # The database is not open yet here, so fw_state could not be stored. Re-arm the
        # once-per-process guard so scripts_init.ps1 runs the setup again after the database
        # opens: the rules just created are only verified (no new UAC) and fw_state is stored.
        $global:ComputerSetupDone = $false
        Write-Host "  System authorizations completed." -ForegroundColor Green
    } catch {
        Write-Host "  System authorizations step failed: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "  The app will retry at startup; you may see additional UAC prompts." -ForegroundColor Yellow
    }

    # Summary
    $line = "=" * 62
    Write-Host ""
    Write-Host "  $line" -ForegroundColor Cyan
    Write-Host "  Setup complete! Summary:" -ForegroundColor Green
    Write-Host ""
    Write-Host ("  Language    : " + $config.language) -ForegroundColor White
    Write-Host ("  Records     : " + $config.scrcpy.recordFolder) -ForegroundColor White
    Write-Host ("  Web server  : http://localhost:" + $config.WebServer.port) -ForegroundColor White
    Write-Host ("  RTSP stream : rtsp://localhost:" + $config.mediamtx.rtsp_port) -ForegroundColor White
    Write-Host ("  ffmpeg      : " + $config.ffmpeg.folder) -ForegroundColor White
    $scText = if ($shortcutSummary.Count -gt 0) { $shortcutSummary -join ', ' } else { 'none' }
    Write-Host ("  Shortcuts   : " + $scText) -ForegroundColor White
    Write-Host "  $line" -ForegroundColor Cyan
    Write-Host ""

    Write-WizardAction "The dashboard will open automatically in your default browser once the app has started..."

    # No keypress here (operator request): the summary stays readable for a few seconds and the
    # application starts by itself.
    Write-Host ""
    Write-Host "  Launching VR Headset Manager in " -ForegroundColor Yellow -NoNewline
    for ($i = 3; $i -ge 1; $i--) {
        Write-Host "$i " -ForegroundColor Cyan -NoNewline
        Start-Sleep -Seconds 1
    }
    Write-Host ""
}
