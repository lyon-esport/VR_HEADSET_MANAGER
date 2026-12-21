# Stubs shared by the DB layer tests (Test-DbApps, Test-DbHeadsets, Test-DbPerf, Test-DbStatus).
# Dot-source it AFTER scrcpy_launcher.ps1 and BEFORE headsets_manager.ps1 / timer.ps1: the stubs
# then replace the scrcpy helpers, and any real module loaded later wins over them.
# They stand in for side effects of Save-Headsets / Add-Headset that belong to modules the
# DB tests do not load. Example: . (Join-Path $PSScriptRoot 'db_test_stubs.ps1')

# The real one indexes $global:scrcpyParameters by model, which the strict-mode harness rejects
# for a model with no entry. This is its documented fallback for an unknown model.
function Get-ScrcpyDefaultView { param([string]$Model) return 'square' }

function Write-htmlMonitor            { param($h) }
function Update-HeadsetMonitoringFile { }
function Update-HeadsetVideoFile      { }
function Update-HeadsetTimerFile      { }
function Initialize-TimerFiles        { }
function Get-ScrcpyProcess            { param($displayName, $headsetIP) return $null }
function Convert-Displayname          { param($Name) return ($Name -replace ' ', '_') }
function Stop-HeadsetTimer            { param($headsetId) }
function Get-TimerFilePath            { param($headsetId) return (Join-Path $global:ScriptPath "website\timer\$headsetId.txt") }
function Get-TimerRunFilePath         { param($headsetId) return (Join-Path $global:ScriptPath "website\timer\$headsetId.run") }
function Get-HeadsetSitePath          { param($Name, $Kind) return (Join-Path $global:ScriptPath "website\generated\$Name[$Kind].html") }
