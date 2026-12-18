<#
.SYNOPSIS
    Installs the VRHM Stream Deck plugin on this PC and points it at the VRHM server.

.DESCRIPTION
    Dot-sourced by Start-VrhmToolbox.ps1 (menu option [4], switch -streamdeck). Run on its own,
    it only starts Start-VrhmToolbox.ps1 -streamdeck (see the end of the file).

    For a PC that has only the Elgato Stream Deck app: no VRHM, no Node.js, no admin rights.
      1. Checks that Stream Deck 7.1 or newer is installed (the plugin's minimum).
      2. Downloads the packed plugin from the server
         (GET /headset-toolbox/VRHM-StreamDeck.streamDeckPlugin, the Help page link).
      3. When the installed plugin already has that version, skips the install. Otherwise opens
         the package with Stream Deck, which shows its own Install window, and waits for the
         installed folder to carry the new version.
      4. Sends the server address to the plugin with the deep link
         streamdeck://plugins/message/com.lyonesport.vrhm/server?url=<server>
         The plugin checks that address answers GET /api/version as VRHM, saves it as the
         global setting serverUrl and logs "VRHM server set by deep link"; that log line is the
         confirmation waited for here.
#>

$script:VrhmSdUuid        = 'com.lyonesport.vrhm'
$script:VrhmSdMinVersion  = [version]'7.1'
$script:VrhmSdPackagePath = '/headset-toolbox/VRHM-StreamDeck.streamDeckPlugin'

function Get-VrhmStreamDeckApp {
    <#
    .SYNOPSIS
    Returns @{Installed;Version;Exe} for the Elgato Stream Deck app (uninstall registry keys).
    .EXAMPLE
    (Get-VrhmStreamDeckApp).Version
    #>
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $entry = Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match '^(Elgato )?Stream Deck$' } | Select-Object -First 1
    $exe = Join-Path $env:ProgramFiles 'Elgato\StreamDeck\StreamDeck.exe'
    if (-not $entry) {
        return @{ Installed = (Test-Path -LiteralPath $exe); Version = $null; Exe = $exe }
    }
    $ver = $null
    $m = [regex]::Match([string]$entry.DisplayVersion, '^\d+(\.\d+){1,3}')
    if ($m.Success) { $ver = [version]$m.Value }
    return @{ Installed = $true; Version = $ver; Exe = $exe }
}

function Get-VrhmStreamDeckPluginFolder {
    return (Join-Path $env:APPDATA ("Elgato\StreamDeck\Plugins\{0}.sdPlugin" -f $script:VrhmSdUuid))
}

function Get-VrhmInstalledPluginVersion {
    <#
    .SYNOPSIS
    Version of the installed VRHM plugin (its manifest.json), or $null when not installed.
    #>
    $manifest = Join-Path (Get-VrhmStreamDeckPluginFolder) 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifest)) { return $null }
    try {
        return [string]((Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json).Version)
    } catch { return $null }
}

function Get-VrhmPackagePluginVersion {
    <#
    .SYNOPSIS
    Version written in the manifest.json inside a .streamDeckPlugin package (a zip), or $null.
    #>
    param([Parameter(Mandatory = $true)][string]$PackagePath)
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $zip = $null
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($PackagePath)
        $entry = $zip.Entries | Where-Object { $_.FullName -match '^[^/\\]+\.sdPlugin[/\\]manifest\.json$' } | Select-Object -First 1
        if (-not $entry) { return $null }
        $reader = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8)
        try { $json = $reader.ReadToEnd() } finally { $reader.Dispose() }
        return [string](($json | ConvertFrom-Json).Version)
    } catch {
        return $null
    } finally {
        if ($zip) { $zip.Dispose() }
    }
}

function Get-VrhmPluginLogText {
    # Text of the plugin's log files (logs\com.lyonesport.vrhm.*.log), newest first.
    $logDir = Join-Path (Get-VrhmStreamDeckPluginFolder) 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) { return '' }
    $text = ''
    foreach ($f in @(Get-ChildItem -LiteralPath $logDir -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        try {
            # FileShare ReadWrite: the plugin keeps the log open.
            $fs = [System.IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
            try { $text += (New-Object System.IO.StreamReader($fs)).ReadToEnd() + "`n" } finally { $fs.Dispose() }
        } catch { }
    }
    return $text
}

function Test-VrhmPluginRunning {
    $pattern = [regex]::Escape((Get-VrhmStreamDeckPluginFolder))
    return [bool](Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match $pattern } | Select-Object -First 1)
}

function Set-VrhmStreamDeckServer {
    <#
    .SYNOPSIS
    Sends the server address to the installed plugin (deep link) and waits for its log line.
    Returns $true when the plugin confirmed it.
    .EXAMPLE
    Set-VrhmStreamDeckServer -ServerUrl 'http://192.168.1.37:8080'
    #>
    param([Parameter(Mandatory = $true)][string]$ServerUrl)

    $base = $ServerUrl.TrimEnd('/')
    $marker = "VRHM server set by deep link: $base"

    # The plugin must be running to receive the link: Stream Deck starts it with the app.
    $deadline = (Get-Date).AddSeconds(30)
    while (-not (Test-VrhmPluginRunning) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }

    $link = "streamdeck://plugins/message/{0}/server?url={1}&streamdeck=hidden" -f $script:VrhmSdUuid, [uri]::EscapeDataString($base)
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $before = ([regex]::Matches((Get-VrhmPluginLogText), [regex]::Escape($marker))).Count
        try { Start-Process -FilePath $link -ErrorAction Stop | Out-Null } catch {
            Write-Host "Could not send the address to Stream Deck: $($_.Exception.Message)" -ForegroundColor Red
            return $false
        }
        $wait = (Get-Date).AddSeconds(8)
        while ((Get-Date) -lt $wait) {
            Start-Sleep -Milliseconds 500
            if (([regex]::Matches((Get-VrhmPluginLogText), [regex]::Escape($marker))).Count -gt $before) { return $true }
        }
    }
    return $false
}

function Get-VrhmStreamDeckInstallEvent {
    <#
    .SYNOPSIS
    Outcome of the last local install of the VRHM plugin that Stream Deck logged after -Since:
    'ok', 'already' (same version installed, no window shown), 'cancelled', 'failed', or ''
    when none yet.
    .DESCRIPTION
    Reads the Stream Deck app log (%APPDATA%\Elgato\StreamDeck\logs\StreamDeck*.log), where each
    install of a package ends with a task line such as
      [installLocal:requestPermission] (AbortedByUser) Plugin 'VR Headset Manager' [?][com.lyonesport.vrhm]
      [installLocal:finished] (AllOk) Plugin 'VR Headset Manager' [?][com.lyonesport.vrhm]
    The format is Stream Deck's own (seen on 7.6): when it changes, this returns '' and the caller
    falls back on the installed version and its timeout.
    .EXAMPLE
    Get-VrhmStreamDeckInstallEvent -Since (Get-Date).AddMinutes(-5)
    #>
    param([Parameter(Mandatory = $true)][datetime]$Since)
    $logDir = Join-Path $env:APPDATA 'Elgato\StreamDeck\logs'
    if (-not (Test-Path -LiteralPath $logDir)) { return '' }
    # The live log is StreamDeck.log (older ones are renamed StreamDeck.1.log...). Its
    # LastWriteTime is NOT a usable filter: Windows only updates it when Stream Deck closes the
    # file, so a fresh line sits in a file dated hours ago. Only the last 512 KB are read.
    $live = Join-Path $logDir 'StreamDeck.log'
    if (-not (Test-Path -LiteralPath $live)) { return '' }
    try {
        $fs = [System.IO.File]::Open($live, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -gt 524288) { [void]$fs.Seek(-524288, 'End') }
            $text = (New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)).ReadToEnd()
        } finally { $fs.Dispose() }
    } catch { return '' }
    $outcome = ''
    $escUuid = [regex]::Escape($script:VrhmSdUuid)
    foreach ($m in [regex]::Matches($text, "(?m)^(\S+)\s.*\[installLocal:([^\]]+)\]\s*\(([^)]+)\).*\[$escUuid\]")) {
        $at = [datetimeoffset]::MinValue
        if (-not [datetimeoffset]::TryParse($m.Groups[1].Value, [ref]$at)) { continue }
        if ($at.LocalDateTime -lt $Since) { continue }
        $status = $m.Groups[3].Value
        $outcome = if ($status -eq 'AllOk') { 'ok' }
                   elseif ($status -eq 'AlreadyInstalled') { 'already' }
                   elseif ($status -match 'Abort|Cancel') { 'cancelled' }
                   else { 'failed' }
    }
    return $outcome
}

function Wait-VrhmStreamDeckInstall {
    <#
    .SYNOPSIS
    Opens the package with Stream Deck and waits for the operator's answer in its install window.
    Returns 'installed', 'cancelled', 'failed', 'timeout', 'stopped' (Esc pressed) or 'noopen'.
    .EXAMPLE
    Wait-VrhmStreamDeckInstall -PackagePath $pkg -ExpectedVersion '1.1.1.0'
    #>
    param(
        [Parameter(Mandatory = $true)][string]$PackagePath,
        [string]$ExpectedVersion = '',
        [int]$TimeoutSec = 180
    )
    Write-Host ""
    Write-Host "Stream Deck now opens its install window: click INSTALL there." -ForegroundColor Yellow
    $since = (Get-Date).AddSeconds(-1)
    try { Start-Process -FilePath $PackagePath -ErrorAction Stop | Out-Null } catch {
        Write-Host "Could not open the package with Stream Deck: $($_.Exception.Message)" -ForegroundColor Red
        return 'noopen'
    }
    Write-Host "Waiting for the install (up to $([int]($TimeoutSec / 60)) minutes, Esc to stop waiting)..." -ForegroundColor Cyan
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 700
        $cur = Get-VrhmInstalledPluginVersion
        if ($cur -and (-not $ExpectedVersion -or $cur -eq $ExpectedVersion)) { return 'installed' }
        $ev = Get-VrhmStreamDeckInstallEvent -Since $since
        if ($ev -eq 'cancelled' -or $ev -eq 'failed') { return $ev }
        # Stream Deck already has this version (no window shown): nothing to install.
        if ($ev -eq 'already') { return 'installed' }
        # 'ok' logged but the manifest not yet rewritten: keep polling the version.
        try {
            while ([Console]::KeyAvailable) {
                if ([Console]::ReadKey($true).Key -eq 'Escape') { return 'stopped' }
            }
        } catch { }
    }
    return 'timeout'
}

function Update-VrhmStreamDeckPluginFiles {
    <#
    .SYNOPSIS
    Reinstalls the SAME plugin version over the installed copy (Stream Deck refuses it with
    "AlreadyInstalled" and shows no window), keeping its settings and keys. Returns $true on success.
    .DESCRIPTION
    Extracts the package next to the toolbox, copies the files over
    %APPDATA%\Elgato\StreamDeck\Plugins\com.lyonesport.vrhm.sdPlugin (its logs\ kept), then stops
    the plugin process: Stream Deck relaunches it from the refreshed folder. Same method as
    scripts\Build-StreamDeckPlugin.ps1 -Deploy. No admin rights needed.
    .EXAMPLE
    Update-VrhmStreamDeckPluginFiles -PackagePath "$PSScriptRoot\VRHM-StreamDeck.streamDeckPlugin"
    #>
    param([Parameter(Mandatory = $true)][string]$PackagePath)
    $installed = Get-VrhmStreamDeckPluginFolder
    if (-not (Test-Path -LiteralPath $installed)) { return $false }
    $tmp = Join-Path (Split-Path -Parent $PackagePath) ('sd_reinstall_' + [guid]::NewGuid().ToString('N'))
    try {
        Write-Host "Reinstalling the plugin files..." -ForegroundColor Cyan
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        [System.IO.Compression.ZipFile]::ExtractToDirectory($PackagePath, $tmp)
        $built = Get-ChildItem -LiteralPath $tmp -Directory | Where-Object { $_.Name -like '*.sdPlugin' } | Select-Object -First 1
        if (-not $built) { throw 'no .sdPlugin folder in the package' }
        foreach ($item in @(Get-ChildItem -LiteralPath $built.FullName)) {
            if ($item.Name -eq 'logs') { continue }
            $dest = Join-Path $installed $item.Name
            if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction Stop }
            Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse -Force -ErrorAction Stop
        }
        # Stream Deck relaunches the plugin from the refreshed folder once its process ends.
        $pattern = [regex]::Escape($installed)
        $old = @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match $pattern })
        foreach ($p in $old) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
        $oldIds = @($old | ForEach-Object { $_.ProcessId })
        $deadline = (Get-Date).AddSeconds(30)
        $new = $null
        while (-not $new -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
            $new = Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue |
                Where-Object { $_.CommandLine -match $pattern -and $oldIds -notcontains $_.ProcessId } | Select-Object -First 1
        }
        if ($new) { Write-Host "Plugin reinstalled and restarted." -ForegroundColor Green }
        else { Write-Host "Plugin files reinstalled; restart the Stream Deck app if the keys stay blank." -ForegroundColor Yellow }
        return $true
    } catch {
        Write-Host "Could not reinstall the plugin files: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Install-VrhmStreamDeckPlugin {
    <#
    .SYNOPSIS
    Menu option [4]: installs or updates the VRHM Stream Deck plugin, then sets its server.
    .EXAMPLE
    Install-VrhmStreamDeckPlugin -ServerUrl 'http://192.168.1.37:8080' -ToolFolder $PSScriptRoot
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ServerUrl,
        [Parameter(Mandatory = $true)][string]$ToolFolder
    )

    Write-Host ""
    Write-Host "--- Stream Deck plugin ---" -ForegroundColor Cyan

    $app = Get-VrhmStreamDeckApp
    if (-not $app.Installed) {
        Write-Host "The Elgato Stream Deck app is not installed on this PC." -ForegroundColor Red
        Write-Host "Install it from https://www.elgato.com/downloads (version $($script:VrhmSdMinVersion) or newer), then run this option again." -ForegroundColor Yellow
        return
    }
    if ($app.Version -and $app.Version -lt $script:VrhmSdMinVersion) {
        Write-Host "Stream Deck $($app.Version) is too old: the plugin needs $($script:VrhmSdMinVersion) or newer. Update it from https://www.elgato.com/downloads." -ForegroundColor Red
        return
    }
    $appVer = if ($app.Version) { $app.Version } else { 'unknown' }
    Write-Host "Stream Deck app   $appVer"

    $package = Join-Path $ToolFolder 'VRHM-StreamDeck.streamDeckPlugin'
    try {
        Write-Host "Downloading the plugin from the VR HEADSET MANAGER server..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri ($ServerUrl.TrimEnd('/') + $script:VrhmSdPackagePath) -OutFile $package `
                          -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
    } catch {
        Write-Host "Could not download the plugin: $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    $newVer = Get-VrhmPackagePluginVersion -PackagePath $package
    $oldVer = Get-VrhmInstalledPluginVersion
    Write-Host ("Plugin on server  {0}" -f $(if ($newVer) { $newVer } else { 'unknown' }))
    Write-Host ("Plugin installed  {0}" -f $(if ($oldVer) { $oldVer } else { 'none' }))

    if ($newVer -and $oldVer -eq $newVer) {
        Write-Host "The plugin is already up to date." -ForegroundColor Green
        $answer = Read-Host "[R] Reinstall it   [Enter] Keep it and only set the server"
        if ($answer -match '^\s*r') {
            if (-not (Update-VrhmStreamDeckPluginFiles -PackagePath $package)) {
                Write-Host "Reinstall failed. Quit Stream Deck, then run this option again." -ForegroundColor Red
                return
            }
        }
    } else {
        while ($true) {
            $result = Wait-VrhmStreamDeckInstall -PackagePath $package -ExpectedVersion $newVer
            if ($result -eq 'installed') { break }
            $why = switch ($result) {
                'cancelled' { 'The install was cancelled in Stream Deck.' }
                'failed'    { 'Stream Deck could not install the plugin (see its log).' }
                'stopped'   { 'Waiting stopped.' }
                'noopen'    { 'The package could not be opened with Stream Deck.' }
                default     { 'The plugin was not installed within 3 minutes.' }
            }
            Write-Host $why -ForegroundColor Red
            $answer = Read-Host "[R] Retry   [C] Cancel (back to the menu)"
            if ($answer -notmatch '^\s*r') {
                Write-Host "Plugin not installed. The package stays here: $package" -ForegroundColor Yellow
                return
            }
        }
        Write-Host "Plugin $newVer installed." -ForegroundColor Green
    }

    Write-Host "Setting the VRHM server of the plugin to $ServerUrl ..." -ForegroundColor Cyan
    if (Set-VrhmStreamDeckServer -ServerUrl $ServerUrl) {
        Write-Host "Done: the Stream Deck keys now use $ServerUrl." -ForegroundColor Green
    } else {
        Write-Host "The plugin did not confirm the server address." -ForegroundColor Yellow
        Write-Host "Set it by hand: select any VRHM key, and in its settings type $ServerUrl in 'VRHM server'." -ForegroundColor Yellow
    }
}

if (-not $global:VrhmToolboxLoadingLibraries) {
    $vrhmHere  = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
    $vrhmEntry = Join-Path $vrhmHere 'Start-VrhmToolbox.ps1'
    Write-Host "This file is a part of the toolbox, not its entry point. Starting Start-VrhmToolbox.ps1 -streamdeck" -ForegroundColor Yellow
    Write-Host "(VRHM-Headset-Toolbox.exe does the same - see HOWTO.txt.)" -ForegroundColor Yellow
    if (-not (Test-Path -LiteralPath $vrhmEntry)) {
        Write-Host "Start-VrhmToolbox.ps1 was not found next to this file: $vrhmEntry" -ForegroundColor Red
        return
    }
    & $vrhmEntry -streamdeck @args
}
