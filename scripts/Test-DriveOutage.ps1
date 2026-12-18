# Checks the main console screen and Write-Log while the drive of the application is away (Google
# Drive restart, network drive): the last known headset list stays on screen with a notice instead
# of "No headset registered yet", and the log lines are written once the drive is back.
# A throwaway folder is mounted as a free drive letter with subst, then unmounted and remounted.
# Nothing of the real data is opened. Usage: powershell -File scripts\Test-DriveOutage.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $root ('.dev\test_drive_outage_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work -Force | Out-Null
$letter = @([char[]](90..68) | Where-Object { -not (Test-Path -LiteralPath ("{0}:\" -f $_)) })[0] + ':'
$script:fail = 0
function Assert-Case { param([string]$Name, [bool]$Ok) if ($Ok) { "[PASS] $Name" } else { $script:fail++; "[FAIL] $Name" } }
function Get-ScreenText { return ((Write-CockpitDynamic -Width 120 6>&1 3>&1 | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n") }

try {
    & subst.exe $letter $work
    $global:ScriptPath           = $root
    $global:databaseFilePath     = "$letter\vrhm.db"
    $sqlite = @(Get-ChildItem -LiteralPath (Join-Path $root 'sources\sqlite') -Directory | Sort-Object Name)[-1].FullName
    $global:databaseAssemblyPath = Join-Path $sqlite 'System.Data.SQLite.dll'
    $global:databaseInteropPath  = Join-Path $sqlite 'x64\SQLite.Interop.dll'
    $global:logFile              = "$letter\test.log"
    $global:debugLevelToFile     = 'INFO'
    $global:debugLevelToConsole  = 'ERROR'
    $global:msg = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'modules\translations\en-US.psd1')
    foreach ($m in 'logging', 'utils', 'database', 'headsets_manager', 'console_ui', 'console_manager') { . (Join-Path $root "modules\$m.ps1") }
    # Parts of the screen that read the PC or other services.
    function Get-CockpitHeaderRows { param([int]$Width) return , @(, @((New-UiSegment 'VRHM'))) }
    function Get-CockpitFirewallRow { param([int]$Width) return $null }
    function Get-ScrcpyStartingIds { return @() }
    function Get-CockpitCompanionAlert { return '' }

    [void](Initialize-Database -Role Main)
    Assert-Case 'empty registry: "No headset registered yet" is still shown' ((Get-ScreenText).Contains($msg.Console.NoHeadsets))
    $i = 0
    foreach ($n in 'Q3 TEST', 'P4U TEST') {
        $i++
        [void](Invoke-DbNonQuery -Name 'headsets.upsert' -Parameters @{ id = $i; name = $n; ip_address = "10.0.0.$i"; scrcpy_auto_restart = 1; record = 0; scrcpy_profile = ''; brand = ''; model = ''; serial_number = "S$i"; sort_order = $i })
    }
    $text = Get-ScreenText
    Assert-Case 'drive present: both headsets, no notice' ($text.Contains('Q3 TEST') -and $text.Contains('P4U TEST') -and -not $text.Contains('not reachable'))
    Write-Log 'before the cut' -Level INFO

    Reset-DbConnection                       # the open handles die with the real drive
    & subst.exe $letter /d
    $text = Get-ScreenText
    Assert-Case 'drive away: both headsets stay on screen' ($text.Contains('Q3 TEST') -and $text.Contains('P4U TEST'))
    Assert-Case 'drive away: the notice names the drive' ($text.Contains("$letter\") -and $text.Contains('not reachable'))
    Assert-Case 'drive away: no "No headset registered yet", no error line' (-not $text.Contains($msg.Console.NoHeadsets) -and -not $text.Contains('[ERROR]'))
    $warn = @(1..3 | ForEach-Object { Write-Log "during the cut $_" -Level INFO 3>&1 })
    $again = Get-ScreenText
    Assert-Case 'drive away: the second redraw prints no log warning' ($warn.Count -eq 0 -and -not $again.Contains('Failed to write'))

    & subst.exe $letter $work
    $text = Get-ScreenText
    Assert-Case 'drive back: live list again, notice gone' ($text.Contains('Q3 TEST') -and -not $text.Contains('not reachable'))
    Write-Log 'after the cut' -Level INFO
    $log = [System.IO.File]::ReadAllText((Join-Path $work 'test.log'))
    $order = @('before the cut', 'last known headset list kept', 'during the cut 1', 'during the cut 3', 'reachable again', 'after the cut' | ForEach-Object { $log.IndexOf($_) })
    Assert-Case 'drive back: the lines of the cut are in the log file, in order' ($order -notcontains -1 -and (($order | Sort-Object) -join ',') -eq ($order -join ','))
    Assert-Case 'drive back: no line twice' (([regex]::Matches($log, 'during the cut 1')).Count -eq 1)
} finally {
    try { Close-DbConnection } catch { }
    & subst.exe $letter /d 2>$null | Out-Null
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:fail) { "$($script:fail) failed"; exit 1 }
'All passed'
exit 0
