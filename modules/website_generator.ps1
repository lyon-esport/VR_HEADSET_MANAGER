
#Update-HeadsetMonitoringFile -knownHeadsetsInfo $knownHeadsetsInfo -templatePath (Join-Path -Path $global:ScriptPath -ChildPath "\website\template\headset_status_v2.pshtml") # $global:Monitoring_headsetTemplate -outputPath $global:outputPath

# Per-file hash cache - avoids rewriting HTML when data has not changed since last render
$script:_monitoringHashes = @{}

# Computes MD5 hash of a UTF8 string. Used by all three overlay generators.
function Get-TextHash {
    param([string]$Text)
    $hashBytes = [System.Security.Cryptography.MD5]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
    ($hashBytes | ForEach-Object { $_.ToString('x2') }) -join ''
}

# Resolves the website/assets subfolder to use for a headset's hardware icons (Ctrl_Left/Right, Headset).
# Returns "" when Model is empty/"-" (hides icons, unchanged legacy behavior).
# Returns the URL-encoded Model name when website/assets/<Model>/ already exists.
# Otherwise falls back to the checked-in website/assets/default_headset_icons/ folder.
function Resolve-HeadsetIconAssetPath {
    param(
        [string]$Model
    )

    if (-not $Model -or $Model -eq "-") { return "" }

    $modelDir = Join-Path -Path $global:ScriptPath -ChildPath "website\assets\$Model"
    if (Test-Path -LiteralPath $modelDir) {
        return [System.Uri]::EscapeDataString($Model)
    }

    return "default_headset_icons"
}

function Update-HeadsetMonitoringFile {
    param(
        [System.Collections.ArrayList]$knownHeadsetsInfo = $null,

        #[string]$templatePath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\template\headset_status_v2.pshtml") ,
        [string]$templatePath = $global:Monitoring_headsetTemplate ,

        [string]$outputPath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\generated\")
    )

    if (-not (Test-Path -LiteralPath $templatePath)) {
        Write-Host "Error: The headset monitoring template file does not exist at path $templatePath" -ForegroundColor Red
        return
    }

    if ($null -eq $knownHeadsetsInfo) {
        # Called with $null by Save-Headsets, which has no live records in hand.
        # The monitor's fast path passes its in-memory records instead.
        $raw = @()
        try { $raw = @(Invoke-DbQuery -Name 'status.list') } catch { $raw = @() }
        $knownHeadsetsInfo = [System.Collections.ArrayList]$raw
    }

    # Identity (Name for the output filename, Model for the icon) lives in known_headsets.csv,
    # never in the info record (ADR-0016). Resolve it by ID, once, for both call paths - the
    # fast path passes live records in memory, Save-Headsets passes $null and we re-read above.
    $registryById = @{}
    foreach ($h in @(Get-KnownHeadsets)) {
        $rid = [string]$h.ID
        if (-not [string]::IsNullOrWhiteSpace($rid)) { $registryById[$rid] = $h }
    }

    # Generate the dynamic content for headsets
    foreach ($headset in $knownHeadsetsInfo) {

        # An info row whose ID is no longer in the registry belongs to a removed headset.
        $owner = $registryById[[string]$headset.ID]
        if (-not $owner) { continue }
        $ownerName  = $owner.Name
        $ownerModel = $owner.Model

        $deviceInfo = @{
            id              = $owner.ID
            name            = $ownerName
            ping            = [bool]$headset.Ping
            battery         = if ($headset.Battery -ne "-") { [convert]::ToInt32($($headset.Battery -replace ' %','') , 10) } else { $headset.Battery }
            battery_ctrl_left  = if ($headset.BatteryControllerLeft  -ne "-") { [convert]::ToInt32($($headset.BatteryControllerLeft  -replace ' %','') , 10) } else { $headset.BatteryControllerLeft }
            battery_ctrl_right = if ($headset.BatteryControllerRight -ne "-") { [convert]::ToInt32($($headset.BatteryControllerRight -replace ' %','') , 10) } else { $headset.BatteryControllerRight }
            charging        = [bool]$headset.Charging
            charging_wattage   = if ($headset.ChargingWattage -and $headset.ChargingWattage -ne "-") { ([string]$headset.ChargingWattage -replace ',','.') } else { "0" }
            fast_charge_wattage = ([string]$global:Monitoring_fast_charge_wattage -replace ',','.')
            temp            = if ($headset.Temp -ne "-"){ ([int]($headset.Temp -replace ',','.')) } else { $headset.Temp } # convert to int
            temperature_highLevel             = $global:Monitoring_temperature_highLevel
            model                            = if ($ownerModel -and $ownerModel -ne "-") { $ownerModel } else { "" }
            model_asset_folder               = Resolve-HeadsetIconAssetPath -Model $ownerModel
            headset_battery_warningLevel     = $global:Monitoring_headset_battery_warningLevel
            headset_battery_criticalLevel    = $global:Monitoring_headset_battery_criticalLevel
            controllers_battery_warningLevel  = $global:Monitoring_controllers_battery_warningLevel
            controllers_battery_criticalLevel = $global:Monitoring_controllers_battery_criticalLevel
            accessories_battery_warningLevel  = $global:Monitoring_accessories_battery_warningLevel
            accessories_battery_criticalLevel = $global:Monitoring_accessories_battery_criticalLevel
            running_app     = if ($headset.RunningApp) { $headset.RunningApp } else { "-" }
            running_app_icon = if ($headset.RunningAppIcon) { $headset.RunningAppIcon } else { "" }
            power_state     = if ($headset.PowerState -and $headset.PowerState -ne "-") { $headset.PowerState } else { "" }
            time_remaining_min = if ($headset.TimeRemainingMin -and $headset.TimeRemainingMin -ne "-") { $headset.TimeRemainingMin } else { "" }
        }
        $headsetsHtml = Invoke-EpsTemplate -Path $templatePath -Safe -binding $deviceInfo

        $outputFile = Join-Path -Path $outputPath -ChildPath ((Convert-Displayname($ownerName)) + "[monitoring].html")

        # Skip write if content has not changed
        $hashStr = Get-TextHash -Text $headsetsHtml
        if ($script:_monitoringHashes[$outputFile] -ne $hashStr) {
            Write-FileWithoutBom -Path $outputFile -Content $headsetsHtml
            $script:_monitoringHashes[$outputFile] = $hashStr
        }
    }

    # Generate a placeholder ("-" for all values) for every known headset that has no live data
    # row yet and no existing file. Prevents 404 on first startup or before the first poll cycle.
    # Covered set is keyed on ID, matching the loop above (ADR-0016).
    $coveredIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($h in $knownHeadsetsInfo) {
        if ($registryById.ContainsKey([string]$h.ID)) { [void]$coveredIds.Add([string]$h.ID) }
    }

    foreach ($headset in @(Get-KnownHeadsets)) {
        if ($coveredIds.Contains([string]$headset.ID)) { continue }
        $placeholderFile = Join-Path -Path $outputPath -ChildPath ((Convert-Displayname($headset.Name)) + "[monitoring].html")
        if (Test-Path -LiteralPath $placeholderFile) { continue }

        $placeholderInfo = @{
            id                 = $headset.ID
            name               = $headset.Name
            ping               = $false
            battery            = "-"
            battery_ctrl_left  = "-"
            battery_ctrl_right = "-"
            charging           = $false
            temp               = "-"
            temperature_highLevel             = $global:Monitoring_temperature_highLevel
            model                            = if ($headset.Model -and $headset.Model -ne "-") { $headset.Model } else { "" }
            model_asset_folder               = Resolve-HeadsetIconAssetPath -Model $headset.Model
            headset_battery_warningLevel     = $global:Monitoring_headset_battery_warningLevel
            headset_battery_criticalLevel    = $global:Monitoring_headset_battery_criticalLevel
            controllers_battery_warningLevel  = $global:Monitoring_controllers_battery_warningLevel
            controllers_battery_criticalLevel = $global:Monitoring_controllers_battery_criticalLevel
            accessories_battery_warningLevel  = $global:Monitoring_accessories_battery_warningLevel
            accessories_battery_criticalLevel = $global:Monitoring_accessories_battery_criticalLevel
            running_app        = "-"
            running_app_icon   = ""
            power_state        = ""
            time_remaining_min = ""
        }
        $placeholderHtml = Invoke-EpsTemplate -Path $templatePath -Safe -binding $placeholderInfo
        Write-FileWithoutBom -Path $placeholderFile -Content $placeholderHtml
    }
}

# Function Write-htmlMonitor $newHeadsets
function Write-htmlMonitor {
    param(
        [Parameter(Mandatory=$true)]
        [AllowEmptyCollection()]
        [System.Collections.ArrayList]$knownHeadsets,
        [string]$templatePath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\template\monitor.pshtml"),

        [string]$outputPath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\generated\monitor.html")
    )

    if (-not (Test-Path -LiteralPath $templatePath)) {
        Write-Host "Error: The monitor template file does not exist at path $templatePath" -ForegroundColor Red
        return
    }

    $TemplateVariables = @{
        headsets = $knownHeadsets | ForEach-Object { Convert-Displayname $_.Name }
    }
    $headsetsHtml = Invoke-EpsTemplate -Path $templatePath -Safe -binding $TemplateVariables
    Write-FileWithoutBom -Path $outputPath -Content $headsetsHtml
}

# Registry change counter for the page generators, or $null when the database is not
# available in this process (the guard is then simply off). Removing a headset drops its
# row and then deletes its pages; a generator that read the headset list just before that
# would write the page back. Test-HeadsetRegistryUnchanged is called right before each
# write and makes the pass stop when the registry moved meanwhile - the next pass
# regenerates from the fresh list (NR section 40, TEST20).
function Get-HeadsetRegistryVersion {
    if (-not (Get-Command Get-DbTableVersion -ErrorAction SilentlyContinue)) { return $null }
    try { return (Get-DbTableVersion -Name 'headsets') } catch { return $null }
}

function Test-HeadsetRegistryUnchanged {
    param($Version)
    if ($null -eq $Version) { return $true }
    $now = Get-HeadsetRegistryVersion
    return ($null -eq $now -or $now -eq $Version)
}
# Generates one [video].html per headset using the scrcpy WHEP video template.
# Each file embeds a WebRTC player (WHEP) that connects to the mediamtx stream
# on demand (mediamtx starts ffmpeg GDI capture of the scrcpy window when a viewer connects).
# Output file naming: <DisplayName>[video].html  e.g. Q3_BLUE[video].html
function Update-HeadsetVideoFile {
    param(
        [string]$templatePath = $global:Monitoring_videoTemplate,

        [string]$outputPath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\generated\")
    )

    if (-not (Test-Path -LiteralPath $templatePath)) {
        Write-Log ("Video template not found: $templatePath") -Level WARNING
        return
    }

    $regVersion = Get-HeadsetRegistryVersion
    $allKnown = Get-KnownHeadsets
    foreach ($headset in $allKnown) {
        # Compute the mediamtx stream path from the headset name.
        # Matches ConvertTo-RestreamPathName in restream.ps1:
        #   Convert-Displayname replaces spaces with underscores, then lowercase.
        $streamPath = (Convert-Displayname -displayName $headset.Name).ToLower()

        $videoInfo = @{
            name                  = $headset.Name
            display_name          = Convert-Displayname $headset.Name
            stream_path           = $streamPath
            mediamtx_webrtc_port  = $global:mediamtxWebrtcPort
            mediamtx_hls_port     = $global:mediamtxHlsPort
            headset_id            = [int]$headset.ID
            pause_when_hidden           = $global:VideoMonitor_pauseWhenHidden
            pause_when_hidden_delay_sec = $global:VideoMonitor_pauseWhenHiddenDelaySec
        }

        $videoHtml = Invoke-EpsTemplate -Path $templatePath -Safe -binding $videoInfo

        $outputFile = Join-Path -Path $outputPath -ChildPath ((Convert-Displayname $headset.Name) + "[video].html")

        # Skip write if content has not changed
        $hashStr = Get-TextHash -Text $videoHtml
        if ($script:_monitoringHashes[$outputFile] -ne $hashStr) {
            if (-not (Test-HeadsetRegistryUnchanged -Version $regVersion)) { return }
            Write-FileWithoutBom -Path $outputFile -Content $videoHtml
            $script:_monitoringHashes[$outputFile] = $hashStr
        }
    }
}

# Generates one [timer].html per headset: a standalone, transparent, self-refreshing
# timer overlay (polls /api/timer?id=<id>&action=status every second via JS) for use as
# an OBS Browser Source from a different computer than the VRHM server, where a static
# text-file read (website/timer/<DisplayName>[timer].txt) or a local GDI+ file source
# cannot be used.
# Output file naming: <DisplayName>[timer].html  e.g. Q3_BLUE[timer].html
function Update-HeadsetTimerFile {
    param(
        [string]$templatePath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\template\timer_overlay.pshtml"),

        [string]$outputPath = (Join-Path -Path $global:ScriptPath -ChildPath "\website\generated\")
    )

    if (-not (Test-Path -LiteralPath $templatePath)) {
        Write-Log ("Timer overlay template not found: $templatePath") -Level WARNING
        return
    }

    $regVersion = Get-HeadsetRegistryVersion
    $allKnown = Get-KnownHeadsets
    foreach ($headset in $allKnown) {
        $timerInfo = @{
            name        = $headset.Name
            headset_id  = [int]$headset.ID
        }

        $timerHtml = Invoke-EpsTemplate -Path $templatePath -Safe -binding $timerInfo

        $outputFile = Join-Path -Path $outputPath -ChildPath ((Convert-Displayname $headset.Name) + "[timer].html")

        # Skip write if content has not changed
        $hashStr = Get-TextHash -Text $timerHtml
        if ($script:_monitoringHashes[$outputFile] -ne $hashStr) {
            if (-not (Test-HeadsetRegistryUnchanged -Version $regVersion)) { return }
            Write-FileWithoutBom -Path $outputFile -Content $timerHtml
            $script:_monitoringHashes[$outputFile] = $hashStr
        }
    }
}

