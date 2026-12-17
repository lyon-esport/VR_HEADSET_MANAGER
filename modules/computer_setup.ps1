##################################
# computer_setup.ps1
# Computer-level setup tasks required for the program to operate correctly.
# Called once at startup from scripts_init.ps1 via Initialize-ComputerSetup.
#
# Responsibilities:
#   - Invoke-AsAdmin              : run a script block elevated (UAC prompt if needed)
#   - Invoke-BatchAsAdmin         : run multiple tasks in a single elevated console
#   - Get-VrhmFirewallBlocks / Remove-VrhmFirewallBlocks : find and remove the Windows Block rules that override ours
#   - Unblock-ADBFirewallRule      : ensure adb.exe is allowed through Windows Firewall
#   - Unblock-MediaMtxFirewallRule : ensure mediamtx RTSP/HLS/WebRTC ports are open
#   - Initialize-ComputerSetup     : orchestrate all setup tasks; called at startup
##################################


function Invoke-AsAdmin {
    param (
        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock,

        [Parameter(ValueFromRemainingArguments = $true)]
        $Arguments
    )

    # Check if we are already running as administrator
    $isAdmin = Test-IsElevatedAdmin

    if ($isAdmin) {
        $namedParams = @{}
        for ($i = 0; $i -lt $Arguments.Count; $i += 2) {
            $paramName = $Arguments[$i].TrimStart('-')
            $paramValue = $Arguments[$i + 1]
            $namedParams[$paramName] = $paramValue
        }
        & $ScriptBlock @namedParams
    }
    else {
        # Not running as admin, relaunch PowerShell as admin
        $scriptBlockString = $ScriptBlock.ToString()

        # Build arguments string with proper escaping
        $argumentPairs = @()
        for ($i = 0; $i -lt $Arguments.Count; $i += 2) {
            $paramName = $Arguments[$i]
            $paramValue = $Arguments[$i + 1]

            # Escape single quotes and wrap value in single quotes
            $escapedValue = $paramValue -replace "'", "''"
            $argumentPairs += "$paramName '$escapedValue'"
        }
        $argumentsString = $argumentPairs -join ' '

        # Encode command as Base64 to avoid quoting/special-character issues
        # when the scriptblock content contains double quotes or newlines.
        $command = "& { $scriptBlockString } $argumentsString"
        $encodedCommand = [Convert]::ToBase64String(
            [System.Text.Encoding]::Unicode.GetBytes($command)
        )

        Start-Process -FilePath "powershell.exe" `
                      -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encodedCommand `
                      -Verb RunAs `
                      -Wait
    }
}


function Invoke-BatchAsAdmin {
    <#
    .SYNOPSIS
    Runs multiple firewall/setup tasks in a single elevated console.
    Each task is shown individually so the user can confirm or skip it.
    Tasks are passed as @{Title; Details; ActionLabel; Script; VerifyScript} hashtables.
    Returns an array of @{Title; Approved; Error; Verified} - one per task - so the
    caller can log a WARNING for anything approved but not actually confirmed.
    #>
    param([array]$Tasks)
    if (-not $Tasks -or $Tasks.Count -eq 0) { return @() }

    $isAdmin = Test-IsElevatedAdmin

    # Serialize tasks to a temp JSON file to avoid Base64/quoting limits
    $tasksFile   = Join-Path $env:TEMP ("vrm_fw_tasks_"   + [System.Guid]::NewGuid().ToString("N") + ".json")
    $resultsFile = Join-Path $env:TEMP ("vrm_fw_results_" + [System.Guid]::NewGuid().ToString("N") + ".json")
    $json = $Tasks | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($tasksFile, $json, [System.Text.UTF8Encoding]::new($false))

    # The elevated block deletes the task file itself; when the UAC prompt is cancelled (Start-Process
    # throws) or anything else fails, it would stay in %TEMP%, so it is always removed here.
    try {
        if ($isAdmin) {
            & $script:fwBatchBlock -TasksFile $tasksFile -ResultsFile $resultsFile
        } else {
            $scriptBlockString = $script:fwBatchBlock.ToString()
            $tasksFileEsc   = $tasksFile -replace "'", "''"
            $resultsFileEsc = $resultsFile -replace "'", "''"
            $command = "& { $scriptBlockString } -TasksFile '$tasksFileEsc' -ResultsFile '$resultsFileEsc'"
            $encodedCommand = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
            Start-Process -FilePath "powershell.exe" `
                          -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encodedCommand `
                          -Verb RunAs `
                          -Wait
        }
    } finally {
        Remove-Item -LiteralPath $tasksFile -Force -ErrorAction SilentlyContinue
    }

    $results = @()
    if (Test-Path -LiteralPath $resultsFile) {
        try {
            $raw = [System.IO.File]::ReadAllText($resultsFile, [System.Text.UTF8Encoding]::new($false))
            $results = @($raw | ConvertFrom-Json -ErrorAction Stop)
        } catch {
            Write-Log ("Invoke-BatchAsAdmin: failed to read setup results: " + $_.Exception.Message) -Level WARNING
        }
        Remove-Item -LiteralPath $resultsFile -Force -ErrorAction SilentlyContinue
    }
    return $results
}


# ---------------------------------------------------------------------------
# Shared elevated helper: Show-SetupBox
# Defined as a string so it can be prepended to any elevated scriptblock.
# Elevated scriptblocks run in a new process when UAC is needed - they cannot
# call functions defined in the parent module. This string is concatenated with
# each specific scriptblock via [scriptblock]::Create() so Show-SetupBox is
# always available regardless of elevation context.
# ---------------------------------------------------------------------------
$script:SetupPromptFn = @'
function Show-SetupBox {
    param([string]$Title, [string]$Details, [string]$ActionLabel, [switch]$NoAutoApprove)
    Write-Host ""
    Write-Host "  +------------------------------------------+" -ForegroundColor Cyan
    Write-Host ("  | {0,-42}|" -f $Title) -ForegroundColor Cyan
    Write-Host "  +------------------------------------------+" -ForegroundColor Cyan
    foreach ($line in ($Details -split "[\r\n]+")) { if ($line.Trim()) { Write-Host "  $line" } }
    Write-Host ""
    # Non-regression harness (-AutoApproveSetup) exports this env var so a first boot needs no
    # keypress. An env var, not a global: this block can run in a fresh elevated process.
    # Destructive boxes (kill a process) pass -NoAutoApprove and always ask.
    # The same applies to the [A] key (approve this box and every later one of this elevated
    # console) and to the -AutoApprove launch option of main.ps1, which sets the env var.
    if (-not $NoAutoApprove -and ($env:VRHM_AUTO_APPROVE_SETUP -eq "1" -or $global:VrhmSetupApproveAll)) {
        Write-Host "  Auto-approved." -ForegroundColor Green
        return $true
    }
    if ($NoAutoApprove) {
        Write-Host "  [Y or Enter] $ActionLabel    [any key] Skip" -ForegroundColor Yellow
    } else {
        Write-Host "  [Y or Enter] $ActionLabel    [A] Approve all    [any key] Skip" -ForegroundColor Yellow
    }
    $k = [Console]::ReadKey($true)
    if (-not $NoAutoApprove -and ($k.KeyChar -eq "a" -or $k.KeyChar -eq "A")) {
        $global:VrhmSetupApproveAll = $true
        return $true
    }
    return ($k.KeyChar -eq "y" -or $k.KeyChar -eq "Y" -or $k.Key -eq [ConsoleKey]::Enter)
}
'@

# Elevated scriptblock used by Invoke-BatchAsAdmin.
# Reads a JSON task file, prompts for each task, runs approved ones in sequence.
# Each task may carry a VerifyScript (a self-contained expression string, no module
# functions available here) - if present, it is evaluated right after Script runs so
# the operator sees whether the rule actually took effect BEFORE the next box shows,
# instead of a blanket "success" regardless of what New-NetFirewallRule/netsh/etc. did.
# Per-task outcomes are written to ResultsFile so the non-elevated caller can log a
# real WARNING for anything approved but not confirmed (a stray keypress, a GPO
# blocking local firewall rules, etc. would otherwise be silently invisible).
$script:fwBatchBlock = [scriptblock]::Create(@'
param($TasksFile, $ResultsFile)
'@ + $script:SetupPromptFn + @'
$utf8 = [System.Text.UTF8Encoding]::new($false)
$json = [System.IO.File]::ReadAllText($TasksFile, $utf8)
$tasks = $json | ConvertFrom-Json
$results = @()
foreach ($task in $tasks) {
    if (Show-SetupBox -Title $task.Title -Details $task.Details -ActionLabel $task.ActionLabel) {
        $taskErr = $null
        try { Invoke-Expression $task.Script } catch { $taskErr = $_ }
        $verified = $null
        if ($task.VerifyScript) {
            try { $verified = [bool](Invoke-Expression $task.VerifyScript) } catch { $verified = $false }
        }
        if ($taskErr) {
            Write-Host ("  FAILED: " + $taskErr.Exception.Message) -ForegroundColor Red
        } elseif ($verified -eq $false) {
            Write-Host "  WARNING: could not confirm this rule was actually applied." -ForegroundColor Red
        } else {
            Write-Host "  Rule confirmed." -ForegroundColor Green
        }
        $results += [PSCustomObject]@{
            Title    = $task.Title
            Approved = $true
            Error    = $(if ($taskErr) { $taskErr.Exception.Message } else { $null })
            Verified = $verified
        }
        Start-Sleep -Milliseconds 800
    } else {
        $results += [PSCustomObject]@{ Title = $task.Title; Approved = $false; Error = $null; Verified = $null }
    }
}
Remove-Item -LiteralPath $TasksFile -Force -ErrorAction SilentlyContinue
if ($ResultsFile) {
    [System.IO.File]::WriteAllText($ResultsFile, ($results | ConvertTo-Json -Depth 3), $utf8)
}
'@)

# Generic elevated scriptblock: creates inbound firewall port rules.
# Params: RuleName (display name base), Title (box header), Details (description lines),
#         RuleSpec (newline-separated "DisplaySuffix|Protocol|Port" entries)
$script:fwPortRuleBlock = [scriptblock]::Create(@'
param($RuleName, $Title, $Details, $RuleSpec)
'@ + $script:SetupPromptFn + @'
if (-not (Show-SetupBox -Title $Title -Details $Details -ActionLabel "Create rules")) {
    return
}
foreach ($spec in ($RuleSpec -split "[\r\n]+" | Where-Object { $_.Trim() })) {
    $parts = $spec -split "\|"
    New-NetFirewallRule -DisplayName ($RuleName + " " + $parts[0]) `
                        -Direction Inbound -Protocol $parts[1] -LocalPort ([int]$parts[2]) `
                        -Action Allow -Profile Any -ErrorAction Continue | Out-Null
}
Write-Host "  Rules created successfully." -ForegroundColor Green
Start-Sleep -Seconds 1
'@)

# Generic elevated scriptblock: creates inbound + outbound program-based firewall rules.
# Removes existing VR_HEADSET_MANAGER rules first to clear any stale paths.
# Params: RuleName, Program (full exe path), Title, Details
$script:fwProgramRuleBlock = [scriptblock]::Create(@'
param($RuleName, $Program, $Title, $Details)
'@ + $script:SetupPromptFn + @'
if (-not (Show-SetupBox -Title $Title -Details $Details -ActionLabel "Create rules")) {
    return
}
Get-NetFirewallRule | Where-Object DisplayName -ilike "*VR_HEADSET_MANAGER*" | Remove-NetFirewallRule -ErrorAction Continue
New-NetFirewallRule -DisplayName ($RuleName + " [OUT]") -Direction Outbound -Program $Program `
                    -Action Allow -Profile Any -Description "Allow VR Headset Manager ADB connections" `
                    -ErrorAction Continue | Out-Null
New-NetFirewallRule -DisplayName ($RuleName + " [IN]")  -Direction Inbound  -Program $Program `
                    -Action Allow -Description "Allow VR Headset Manager ADB connections" `
                    -ErrorAction Continue | Out-Null
Write-Host "  Rules created successfully." -ForegroundColor Green
Start-Sleep -Seconds 1
'@)

# Elevated scriptblock for MediaMTX: creates inbound port rules (RTSP/HLS/WebRTC)
# AND a program-based inbound+outbound rule for mediamtx.exe in one elevation.
# Params: RuleName, Program (full exe path), Title, Details, RuleSpec
$script:fwMediaMtxBlock = [scriptblock]::Create(@'
param($RuleName, $Program, $Title, $Details, $RuleSpec)
'@ + $script:SetupPromptFn + @'
if (-not (Show-SetupBox -Title $Title -Details $Details -ActionLabel "Create rules")) {
    return
}
foreach ($spec in ($RuleSpec -split "[\r\n]+" | Where-Object { $_.Trim() })) {
    $parts = $spec -split "\|"
    New-NetFirewallRule -DisplayName ($RuleName + " " + $parts[0]) `
                        -Direction Inbound -Protocol $parts[1] -LocalPort ([int]$parts[2]) `
                        -Action Allow -Profile Any -ErrorAction Continue | Out-Null
}
New-NetFirewallRule -DisplayName ($RuleName + " [PROG-OUT]") -Direction Outbound -Program $Program `
                    -Action Allow -Profile Any -Description "Allow MediaMTX outbound" `
                    -ErrorAction Continue | Out-Null
New-NetFirewallRule -DisplayName ($RuleName + " [PROG-IN]")  -Direction Inbound  -Program $Program `
                    -Action Allow -Profile Any -Description "Allow MediaMTX inbound" `
                    -ErrorAction Continue | Out-Null
Write-Host "  Rules created successfully." -ForegroundColor Green
Start-Sleep -Seconds 1
'@)

# Elevated scriptblock used by Resolve-PortConflict when the operator picks
# the "Kill" option and the in-process Stop-Process call returns access-denied.
# Shows a confirmation box in the admin console (Y/Enter = kill, any other key
# = skip) and runs Stop-Process -Force inside the elevated session.
# Params: ProcPid, ProcName, ProcPath, Port, Protocol, Service
$script:killPidBlock = [scriptblock]::Create(@'
param($ProcPid, $ProcName, $ProcPath, $Port, $Protocol, $Service)
'@ + $script:SetupPromptFn + @'
$details = "PID    : $ProcPid`nProcess: $ProcName`nPath   : $ProcPath`nPort   : $Port/$Protocol"
$title   = "KILL PROCESS - $Service"
if (-not (Show-SetupBox -Title $title -Details $details -ActionLabel "Kill process" -NoAutoApprove)) {
    return
}
try {
    Stop-Process -Id ([int]$ProcPid) -Force -ErrorAction Stop
    Write-Host "  Process PID $ProcPid terminated." -ForegroundColor Green
} catch {
    Write-Host ("  Failed to kill PID {0}: {1}" -f $ProcPid, $_.Exception.Message) -ForegroundColor Red
}
Start-Sleep -Seconds 1
'@)

# Generic elevated scriptblock: registers an HTTP URL ACL via netsh.
# Uses SID S-1-1-0 (Everyone) to avoid locale issues (e.g. French Windows).
# Params: Url
$script:urlAclBlock = [scriptblock]::Create(@'
param($Url)
'@ + $script:SetupPromptFn + @'
$details = @"
Allows the web server to run without admin rights.
URL  : $Url
User : Everyone (locale-independent SID S-1-1-0)
"@
if (-not (Show-SetupBox -Title "HTTP URL RESERVATION REQUIRED" -Details $details -ActionLabel "Register")) {
    return
}
$result = netsh http add urlacl url=$Url sddl="D:(A;;GX;;;S-1-1-0)" 2>&1
Write-Host "  $result" -ForegroundColor Green
Start-Sleep -Seconds 1
'@)


# Public wrapper around $script:killPidBlock so callers outside this module
# (e.g. Resolve-PortConflict in console_manager.ps1) do not need to know
# about the script-scope variable. Opens one elevated console, shows the
# confirmation box, then Stop-Process -Force.
function Invoke-KillProcessElevated {
    param(
        [Parameter(Mandatory=$true)][int]$ProcPid,
        [Parameter(Mandatory=$true)][string]$ProcName,
        [string]$ProcPath = "",
        [Parameter(Mandatory=$true)][int]$Port,
        [string]$Protocol = "TCP",
        [string]$Service  = ""
    )
    Invoke-AsAdmin -ScriptBlock $script:killPidBlock `
        -ProcPid   $ProcPid `
        -ProcName  $ProcName `
        -ProcPath  $ProcPath `
        -Port      $Port `
        -Protocol  $Protocol `
        -Service   $Service
}


function Unblock-ADBFirewallRule {
    param(
        [Parameter(Mandatory=$true)]
        [string]$AdbPath,
        # When set, returns a task hashtable instead of opening an admin console directly.
        # Used by Initialize-ComputerSetup to batch all tasks into one elevation.
        [switch]$ReturnTask
    )
    $ruleName = "_[VR_HEADSET_MANAGER]ADB_Allowed"
    if (-not (Test-Path -LiteralPath $AdbPath)) {
        Write-Log ($msg.ADBExecutableNotFound -f $AdbPath) -Level ERROR
        return $false
    }
    try {
        $currentNetworkProfile = (Get-NetConnectionProfile).NetworkCategory
        Write-Log ($msg.NetworkProfileCurrent -f $currentNetworkProfile) -Level DEBUG
    } catch {
        Write-Log ($msg.NetworkProfileFailed -f $_) -Level WARNING
    }
    # Reading firewall rules requires admin on some Win10 SKUs (CIM access denied
    # for standard users). Treat any read failure as "cannot determine state"
    # and emit the task so the elevated batch handles it. The elevated script
    # already removes stale *VR_HEADSET_MANAGER* rules first, so re-emitting is safe.
    $rules         = $null
    $existingPaths = $null
    $invalidPaths  = $null
    try {
        $rules = Get-NetFirewallRule -ErrorAction Stop | Where-Object DisplayName -ilike "*VR_HEADSET_MANAGER*"
        $existingPaths = ($rules | Where-Object DisplayName -ilike "*ADB*" | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue).Program
        $invalidPaths  = $existingPaths | Where-Object { $_ -ne $AdbPath }
    } catch {
        Write-Log ("Unblock-ADBFirewallRule: cannot read firewall state ({0}) - will request rule creation via elevation." -f $_.Exception.Message) -Level DEBUG
        $rules = $null
    }
    try {
        if ((-not $rules) -or $invalidPaths) {
            Write-Log $msg.FirewallRuleCreating -Level INFO
            # Resolve canonical path so Defender's running-process matcher hits the rule
            # even when the on-disk path contains non-ASCII characters (e.g. "partages").
            $adbResolved = try { (Get-Item -LiteralPath $AdbPath -ErrorAction Stop).FullName } catch { $AdbPath }
            $title   = "FIREWALL RULE REQUIRED - ADB"
            $details = "Allowing ADB traffic (inbound + outbound)`nProgram : $adbResolved`nProfile : All (Domain, Private, Public)"
            if ($ReturnTask) {
                $adbEsc = $adbResolved -replace "'", "''"
                return @{
                    Title       = $title
                    Details     = $details
                    ActionLabel = "Create rules"
                    Script      = @"
Get-NetFirewallRule | Where-Object DisplayName -ilike '*VR_HEADSET_MANAGER*ADB*' | Remove-NetFirewallRule -ErrorAction Continue
New-NetFirewallRule -DisplayName '_[VR_HEADSET_MANAGER]ADB_Allowed [OUT]' -Direction Outbound -Program '$adbEsc' -Action Allow -Profile Any -Description 'Allow VR Headset Manager ADB connections' -ErrorAction Continue | Out-Null
New-NetFirewallRule -DisplayName '_[VR_HEADSET_MANAGER]ADB_Allowed [IN]'  -Direction Inbound  -Program '$adbEsc' -Action Allow -Profile Any -Description 'Allow VR Headset Manager ADB connections' -ErrorAction Continue | Out-Null
"@
                    VerifyScript = @"
`$r = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*ADB*' -and `$_.Enabled -eq 'True' })
`$paths = (`$r | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue).Program
(`$r.Count -ge 2) -and (`$paths -contains '$adbEsc')
"@
                }
            } else {
                Invoke-AsAdmin -ScriptBlock $script:fwProgramRuleBlock -RuleName $ruleName -Program $adbResolved -Title $title -Details $details
                return $true
            }
        } else {
            Write-Log $msg.FirewallRuleExists -Level DEBUG
            return $true
        }
    } catch {
        Write-Log ($msg.FirewallRuleFailed -f $_) -Level ERROR
        return $false
    }
}



# ---------------------------------------------------------------------------
# Persistent firewall state (app_kv key 'fw_state')
# Records the values we last successfully applied so a future run can detect
# drift (e.g. user changed WebServer.port) and clean up the previous entries.
#
# Was data\fw_state.json until the database migration. That file is the reason
# ADR-0006 exists: read back without an explicit encoding, its accented
# DefenderExclusionPath degraded a little further on every startup until it
# never matched $global:ScriptPath again and the Defender prompt reappeared
# every run. The database stores text as UTF-8 natively, so that whole class
# of failure is gone.
# ---------------------------------------------------------------------------

# Get-FwStatePath was removed here. The state is the app_kv row 'fw_state'; the
# importer and the test harness both name the old file directly, so nothing
# called this.

function Get-FwState {
    # The first-run wizard calls Initialize-ComputerSetup before the database module is loaded.
    if (-not (Get-Command Get-DbKeyValue -ErrorAction SilentlyContinue)) { return $null }
    try {
        return (Get-DbKeyValue -Key 'fw_state')
    } catch {
        try { Write-Log ("Get-FwState: " + $_.Exception.Message) -Level WARNING } catch {}
        return $null
    }
}

function Set-FwState {
    param([Parameter(Mandatory=$true)] $State)
    if (-not (Get-Command Set-DbKeyValue -ErrorAction SilentlyContinue)) { return }
    try {
        Set-DbKeyValue -Key 'fw_state' -Value $State -Depth 4
    } catch {
        try { Write-Log ("Set-FwState: failed to store the firewall state: " + $_.Exception.Message) -Level WARNING } catch {}
    }
}

# Full firewall verification is forced again when the last one is older than this.
# The fast path only checks that the rules exist and are enabled (not their ports or
# programs, which fw_state vouches for), so a rule edited in place under the same
# name is caught by this periodic full pass.
$script:FwFullVerifyDays = 7

# The inputs the firewall / URL ACL setup depends on, as one hashtable. THE single
# source for both what Set-FwState stores and what Test-FwFastPath compares, so the
# two cannot drift apart.
function Get-FwStateInputs {
    param([string]$HostExe)
    return @{
        AdbPath         = $global:adbPath
        WebServerPort   = $global:WebServer_port
        WebServerEnabled = $global:WebServer_enabled
        TalkHttpsPort   = Get-TalkHttpsFirewallPort
        MediaMtxRtsp    = $global:mediamtxRtspPort
        MediaMtxHls     = $global:mediamtxHlsPort
        MediaMtxWebrtc  = $global:mediamtxWebrtcPort
        MediaMtxApi     = $global:mediamtxApiPort
        MediaMtxProgram = $global:mediamtxFilePath
        MediaMtxEnabled = $global:mediamtxEnabled
        MdnsEnabled     = $global:MdnsResponder_enabled
        HostExe         = $HostExe
        ScriptPath      = $global:ScriptPath
    }
}

# Decides whether the per-rule firewall queries of Initialize-ComputerSetup can be
# skipped (measured 12-18 s per start: each check re-enumerates every firewall rule).
# Returns @{Eligible; Reason}. All of these must hold, otherwise the full path runs
# exactly as before:
#   1. fw_state exists and every input of Get-FwStateInputs equals the stored value
#      (a state written before this feature has no HostExe, so it never matches once);
#   2. the last full verification (FwVerifiedAt) is younger than $script:FwFullVerifyDays;
#   3. adb.exe still exists;
#   4. ONE enumeration of the VR_HEADSET_MANAGER rules shows enough enabled rules per
#      feature (ADB 2, MediaMtx 8, WebServer 1, TalkHttps 1, Companion 1, mDNS 1 - the same minimums
#      the elevated VerifyScripts use). A deleted or disabled rule fails here.
# Never throws; any read failure is "not eligible".
function Test-FwFastPath {
    param($PriorState, [string]$HostExe)
    try {
        if (-not $PriorState) { return @{ Eligible = $false; Reason = 'no stored state' } }
        if ([string]::IsNullOrWhiteSpace($HostExe)) { return @{ Eligible = $false; Reason = 'PowerShell host path unknown' } }
        $props = @($PriorState.PSObject.Properties.Name)
        $current = Get-FwStateInputs -HostExe $HostExe
        foreach ($k in $current.Keys) {
            if ($props -notcontains $k) { return @{ Eligible = $false; Reason = "state has no $k" } }
            if (([string]$PriorState.$k) -ine ([string]$current[$k])) { return @{ Eligible = $false; Reason = "$k changed" } }
        }
        $verified = [datetime]::MinValue
        $rawVerified = $PriorState.FwVerifiedAt
        if ($rawVerified -is [datetime]) {
            $verified = $rawVerified
        } elseif (-not $rawVerified -or -not [datetime]::TryParse([string]$rawVerified, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$verified)) {
            return @{ Eligible = $false; Reason = 'never fully verified' }
        }
        if (([datetime]::UtcNow - $verified.ToUniversalTime()).TotalDays -ge $script:FwFullVerifyDays) {
            return @{ Eligible = $false; Reason = ("full verification older than {0} days" -f $script:FwFullVerifyDays) }
        }
        if (-not (Test-Path -LiteralPath $global:adbPath)) { return @{ Eligible = $false; Reason = 'adb.exe missing' } }

        $rules = @(Get-NetFirewallRule -DisplayName '*VR_HEADSET_MANAGER*' -ErrorAction Stop |
                   Where-Object { $_.Enabled -eq 'True' })
        $need = @(
            @{ Pattern = '*ADB*';       Min = 2; On = $true }
            @{ Pattern = '*MediaMtx*';  Min = 8; On = [bool]$global:mediamtxEnabled }
            @{ Pattern = '*WebServer*'; Min = 1; On = [bool]$global:WebServer_enabled }
            @{ Pattern = '*TalkHttps*'; Min = 1; On = ((Get-TalkHttpsFirewallPort) -gt 0) }
            @{ Pattern = '*Companion*'; Min = 1; On = $true }
            @{ Pattern = '*mDNS*';      Min = 1; On = [bool]$global:MdnsResponder_enabled }
        )
        foreach ($n in $need) {
            if (-not $n.On) { continue }
            $count = @($rules | Where-Object { $_.DisplayName -ilike $n.Pattern }).Count
            if ($count -lt $n.Min) { return @{ Eligible = $false; Reason = ("rules {0}: {1} enabled, {2} expected" -f $n.Pattern, $count, $n.Min) } }
        }
        return @{ Eligible = $true; Reason = 'state matches and rules present' }
    } catch {
        return @{ Eligible = $false; Reason = ("check failed: " + $_.Exception.Message) }
    }
}

# Returns $true if the WebServer firewall rule(s) exist AND every matching
# rule's LocalPort matches the current $global:WebServer_port.
# Mirror of Test-MediaMtxFirewallCurrent.
function Test-WebServerFirewallCurrent {
    $port = if ($global:WebServer_port) { [string]$global:WebServer_port } else { "8080" }
    try {
        $rules = Get-NetFirewallRule -ErrorAction SilentlyContinue |
                 Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*WebServer*" }
        if (-not $rules) { return $false }
        $ports = $rules | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue |
                          Select-Object -ExpandProperty LocalPort
        if (-not $ports) { return $false }
        foreach ($p in @($ports)) {
            if ([string]$p -ne $port) { return $false }
        }
        return $true
    } catch {
        return $false
    }
}

# TCP port of the HTTPS Talk page (https_talk.ps1), 0 when that feature is off or not loaded.
# Example: Get-TalkHttpsFirewallPort   # -> 8443
function Get-TalkHttpsFirewallPort {
    if (-not (Get-Command Get-TalkHttpsSetting -ErrorAction SilentlyContinue)) { return 0 }
    $s = Get-TalkHttpsSetting
    if ($s.Enabled) { return [int]$s.Port }
    return 0
}

# Returns $true iff a URL ACL is registered for the current WebServer port.
function Test-WebServerUrlAclCurrent {
    $port = if ($global:WebServer_port) { $global:WebServer_port } else { 8080 }
    $url  = "http://+:$port/"
    try {
        $existing = netsh http show urlacl url=$url 2>&1
        return ($existing -match [regex]::Escape($url))
    } catch {
        return $false
    }
}

# Returns $true if the mDNS responder firewall rule exists (UDP 5353 inbound).
# Port 5353 is fixed by the mDNS standard so there is no drift to detect.
function Test-MdnsFirewallCurrent {
    try {
        $rules = Get-NetFirewallRule -ErrorAction SilentlyContinue |
                 Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*mDNS*" }
        if (-not $rules) { return $false }
        $filters = $rules | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
        if (-not $filters) { return $false }
        foreach ($f in @($filters)) {
            if ([string]$f.Protocol -ieq 'UDP' -and [string]$f.LocalPort -eq '5353') { return $true }
        }
        return $false
    } catch {
        return $false
    }
}

# Full path of the PowerShell host running this process (the exe Windows Firewall
# attributes our sockets to). Every VRHM process - console, VRMonitor job, web
# server, poll runspaces - is the same exe, so one rule covers them all.
# $null when it cannot be resolved; callers then skip the rule rather than
# creating an unscoped one.
function Get-PowerShellHostPath {
    try {
        $p = (Get-Process -Id $PID -ErrorAction Stop).Path
        if (-not [string]::IsNullOrWhiteSpace($p)) { return $p }
    } catch { }
    try {
        return [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    } catch {
        return $null
    }
}

# Inbound BLOCK rules whose Program filter is $HostExe - i.e. what Windows writes
# when someone answers Cancel to its own "allow this app?" popup. A Deny rule takes
# precedence over every Allow rule, so one of these silently defeats the companion
# discovery rule below. Returns @() when there is none (or on any read failure -
# this is advisory only and must never fail startup). Reads through the shared,
# cached Get-FirewallInboundBlockTable (see the "Blocking firewall rules" section below).
function Get-HostExeBlockRule {
    param([string]$HostExe)
    if ([string]::IsNullOrWhiteSpace($HostExe)) { return @() }
    try {
        $table = Get-FirewallInboundBlockTable
        if (-not $table.Ok) { return @() }
        $hostKey = ConvertTo-FirewallPathKey -Path $HostExe
        return @($table.Rows | Where-Object {
                     $_.Program -and ((ConvertTo-FirewallPathKey -Path $_.Program) -ceq $hostKey)
                 })
    } catch {
        return @()
    }
}

# Logs the WARNING for a BLOCK rule on the PowerShell host (see Get-HostExeBlockRule).
# Shared by Unblock-CompanionDiscoveryFirewallRule (full path) and the fast path of
# Initialize-ComputerSetup, which does not call that function. Never throws.
function Write-HostExeBlockRuleWarning {
    param([string]$HostExe)
    try {
        $blockers = @(Get-HostExeBlockRule -HostExe $HostExe)
        if ($blockers.Count -gt 0) {
            Write-Log ("A firewall BLOCK rule exists for '{0}' ({1}) - it overrides any allow rule, so companion discovery will stay blocked. Remove it with: Get-NetFirewallRule -DisplayName '{2}' | Remove-NetFirewallRule" -f `
                        $HostExe, (($blockers | ForEach-Object { $_.DisplayName }) -join ', '), $blockers[0].DisplayName) -Level WARNING
        }
    } catch { }
}


# ---------------------------------------------------------------------------
# Blocking firewall rules
#
# Windows writes an inbound BLOCK rule ("Query User{GUID}<program path>", TCP and UDP,
# Private and Public) when someone answers Cancel to its "allow this app?" popup. A Block
# rule overrides every Allow rule, so VRHM's own rules cannot help: headsets then cannot
# reach MediaMTX (restream, push to talk) or adb over WiFi. This section detects those
# rules (this install only, plus - on request - VRHM-looking programs elsewhere) and
# removes them. Consumers: GET/POST /api/firewall/blocks (routes_system.ps1), the topbar
# banner (website\assets\topbar.js) and the console (cockpit line + Services menu).
#   Get-VrhmFirewallBlocks            detection, cached 60 s
#   Get-VrhmFirewallBlockStatus       detection + texts + elevation, the one object the UIs use
#   Remove-VrhmFirewallBlocks         removal in THIS process (admin only)
#   Invoke-VrhmFirewallBlockRemoval   removal for the console (elevates through Invoke-BatchAsAdmin)
# Pure matching (testable with fake rows): ConvertTo-FirewallPathKey, Test-FirewallPortSpecMatch,
# Test-FirewallProtocolMatch, Select-VrhmFirewallBlock.
# ---------------------------------------------------------------------------

# UDP port the VRHM Companion DiscoveryServer listens on (fixed by the app protocol, not a
# config key). Shared with Unblock-CompanionDiscoveryFirewallRule so there is one literal.
$script:FwCompanionDiscoveryPort = 5556
# How long one read of the inbound Block rules stays valid. The table is polled (web banner
# every 60 s, console cockpit), and one bulk read costs 1-2 s of CIM.
$script:FwBlockCacheTtlSec = 60
$script:FwBlockTableCache  = $null

# $true when this process runs elevated. Invoke-AsAdmin / Invoke-BatchAsAdmin and the
# firewall block removal all ask the same question.
function Test-IsElevatedAdmin {
    try {
        return ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

# Operator text from $msg.Firewall.<Key> with an English fallback (same shape as Get-VoiceText).
function Get-FirewallText {
    param([Parameter(Mandatory)][string]$Key, [string]$Fallback = '')
    if (-not (Get-Command Get-MessageString -ErrorAction SilentlyContinue)) { return $Fallback }
    return [string](Get-MessageString -Key ("Firewall.{0}" -f $Key) -Fallback $Fallback)
}

# Comparable form of a path as written in a firewall rule: environment variables expanded,
# quotes dropped, full path, Unicode composed (an accent can be stored as one character or as
# letter + combining mark), lower case (rules store the program lower-cased; Windows paths are
# case-insensitive) and no trailing backslash. '' for a blank or 'Any'.
# Example: ConvertTo-FirewallPathKey -Path 'L:\Drive Partag<e acute>s\X\'  -> 'l:\drive partag<e acute>s\x'
function ConvertTo-FirewallPathKey {
    param([AllowNull()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path.Trim().Trim('"')
    if ($p -ieq 'Any') { return '' }
    $p = [Environment]::ExpandEnvironmentVariables($p)
    try { $p = [System.IO.Path]::GetFullPath($p) } catch { }
    try { $p = $p.Normalize([System.Text.NormalizationForm]::FormC) } catch { }
    return $p.TrimEnd('\', '/').ToLowerInvariant()
}

# $true when -Spec (a rule's LocalPort text: '8554', '8000-9000', '80,443', 'Any', 'RPC') covers
# -Port. 'Any' and blank return $false: a rule on every port is not "a rule on our port".
function Test-FirewallPortSpecMatch {
    param([AllowNull()][string]$Spec, [int]$Port)
    if ([string]::IsNullOrWhiteSpace($Spec) -or $Spec -ieq 'Any') { return $false }
    foreach ($part in ($Spec -split '[,\s]+')) {
        if ($part -match '^\d+$') {
            if ([int]$part -eq $Port) { return $true }
        } elseif ($part -match '^(\d+)-(\d+)$') {
            if ($Port -ge [int]$Matches[1] -and $Port -le [int]$Matches[2]) { return $true }
        }
    }
    return $false
}

# $true when a rule's Protocol ('TCP', 'UDP', 'Any', '6', '17', blank) covers -Wanted ('TCP'/'UDP').
function Test-FirewallProtocolMatch {
    param([AllowNull()][string]$RuleProtocol, [string]$Wanted)
    if ([string]::IsNullOrWhiteSpace($RuleProtocol) -or $RuleProtocol -ieq 'Any') { return $true }
    switch ($RuleProtocol.Trim()) {
        '6'  { return ($Wanted -ieq 'TCP') }
        '17' { return ($Wanted -ieq 'UDP') }
        default { return ($RuleProtocol.Trim() -ieq $Wanted) }
    }
}

# UNCACHED bulk read of the enabled inbound Block rules, joined with their program and port
# filters. Bulk reads joined on the rule id, NOT one Get-NetFirewallApplicationFilter per rule
# (see Get-HostExeBlockRule history: 11 s against 0.8 s). A filter's InstanceID is the Name of
# its rule. Returns @{ Ok; Rows; Error; PortDataIncomplete }; a row is [PSCustomObject]@{ Name;
# DisplayName; Program; Protocol; LocalPort; Profile; PortKnown } with Program '' when the rule has
# no program filter and Protocol/LocalPort '' (PortKnown $false) when its port filter could not be
# read. PortDataIncomplete is $true when such a gap hits a rule without program (a port rule that
# could not be judged). Read-only: never changes a rule. A read failure is Ok = $false.
function Read-FirewallInboundBlockRaw {
    $prevProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $blocks = @(Get-NetFirewallRule -Direction Inbound -Action Block -Enabled True -ErrorAction Stop)
        if ($blocks.Count -eq 0) { return @{ Ok = $true; Rows = @(); Error = ''; PortDataIncomplete = $false } }
        $progByRule = @{}
        foreach ($f in @(Get-NetFirewallApplicationFilter -All -ErrorAction Stop)) {
            $progByRule[[string]$f.InstanceID] = [string]$f.Program
        }
        # Not -ErrorAction Stop: run without administrator rights, the bulk port-filter read hits
        # one filter it may not read ("Access denied") and the enumeration ends there (measured:
        # 620 of 904 filters, 11 of 79 Block rules without one). The missing ones are completed
        # per rule below, only when they matter.
        $portByRule = @{}
        foreach ($f in @(Get-NetFirewallPortFilter -All -ErrorAction SilentlyContinue)) {
            $portByRule[[string]$f.InstanceID] = @{ Protocol = [string]$f.Protocol; LocalPort = (@($f.LocalPort) -join ',') }
        }
        $missing = @($blocks | Where-Object { -not $portByRule.ContainsKey([string]$_.Name) })
        if ($missing.Count -gt 0) {
            # Per-rule association costs ~0.14 s, so only for the rules whose ports decide a match (no
            # program filter) or that are VRHM programs (the protocol is shown), at most 40.
            $targets = $null
            try { $targets = Get-VrhmFirewallTargets } catch { }
            $need = @($missing | Where-Object {
                    $pk = ConvertTo-FirewallPathKey -Path ([string]$progByRule[[string]$_.Name])
                    (-not $pk) -or ($targets -and (Resolve-FirewallProgramMatch -ProgKey $pk -Targets $targets).Matched)
                } | Select-Object -First 40)
            foreach ($r in $need) {
                $pf = @(Get-NetFirewallPortFilter -AssociatedNetFirewallRule $r -ErrorAction SilentlyContinue) | Select-Object -First 1
                if ($pf) { $portByRule[[string]$r.Name] = @{ Protocol = [string]$pf.Protocol; LocalPort = (@($pf.LocalPort) -join ',') } }
            }
        }
        $rows = New-Object System.Collections.Generic.List[object]
        $incomplete = $false
        foreach ($r in $blocks) {
            $key  = [string]$r.Name
            $prog = [string]$progByRule[$key]
            if ($prog -ieq 'Any') { $prog = '' }
            $pf = $portByRule[$key]
            if (-not $pf -and -not $prog) { $incomplete = $true }
            $rows.Add([PSCustomObject]@{
                Name        = $key
                DisplayName = [string]$r.DisplayName
                Program     = $prog
                Protocol    = $(if ($pf) { [string]$pf.Protocol } else { '' })
                LocalPort   = $(if ($pf) { [string]$pf.LocalPort } else { '' })
                Profile     = [string]$r.Profile
                PortKnown   = [bool]$pf
            })
        }
        return @{ Ok = $true; Rows = $rows.ToArray(); Error = ''; PortDataIncomplete = $incomplete }
    } catch {
        return @{ Ok = $false; Rows = @(); Error = $_.Exception.Message; PortDataIncomplete = $false }
    } finally {
        $ProgressPreference = $prevProgress
    }
}

# Cached view of Read-FirewallInboundBlockRaw: valid -CacheSec (default 60 s), refreshed by the
# first caller after it. -Force re-reads now; -CacheOnly never reads (Ok = $false, Error
# 'no cache' when nothing was read yet) - for a screen that must not block, e.g. the cockpit.
# Failures are cached too, so a machine without the NetSecurity module is not retried every poll.
# The cache is per runspace/process: after a removal the web runspace drops its own copy
# (Clear-FirewallInboundBlockCache); another process (the console) sees the change within
# 60 s at most, or at once with -Force (the Services menu always forces).
# Returns @{ Ok; Rows; Error; At; FromCache; PortDataIncomplete }.
function Get-FirewallInboundBlockTable {
    param([switch]$Force, [switch]$CacheOnly, [int]$CacheSec = $script:FwBlockCacheTtlSec)
    $cache = $script:FwBlockTableCache
    if ($cache -and -not $Force) {
        if ($CacheOnly -or (((Get-Date) - $cache.At).TotalSeconds -lt $CacheSec)) {
            return @{ Ok = $cache.Ok; Rows = @($cache.Rows); Error = $cache.Error; At = $cache.At; FromCache = $true; PortDataIncomplete = $cache.PortDataIncomplete }
        }
    }
    if ($CacheOnly) { return @{ Ok = $false; Rows = @(); Error = 'no cache'; At = $null; FromCache = $true; PortDataIncomplete = $false } }
    $raw = Read-FirewallInboundBlockRaw
    $script:FwBlockTableCache = @{ Ok = [bool]$raw.Ok; Rows = @($raw.Rows); Error = [string]$raw.Error; At = (Get-Date); PortDataIncomplete = [bool]$raw.PortDataIncomplete }
    return @{ Ok = [bool]$raw.Ok; Rows = @($raw.Rows); Error = [string]$raw.Error; At = $script:FwBlockTableCache.At; FromCache = $false; PortDataIncomplete = [bool]$raw.PortDataIncomplete }
}

# Drops the cached table (after a removal, so the next read sees the real state).
function Clear-FirewallInboundBlockCache {
    $script:FwBlockTableCache = $null
}

# UNC target of a mapped network drive ('L:' -> '\\server\share'), '' for a local drive or when it
# cannot be read. One cheap CIM query; callers cache it (Get-FirewallPathAliasKeys).
function Get-FirewallDriveProviderName {
    param([string]$DriveLetter)
    try {
        $d = Get-CimInstance -ClassName Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $DriveLetter) -ErrorAction Stop
        if ($d -and [int]$d.DriveType -eq 4 -and $d.ProviderName) { return [string]$d.ProviderName }
    } catch { }
    return ''
}

# Comparable keys of one path: its own key, plus the UNC spelling when its drive is a mapped network
# drive (a rule may have been written with either). The drive lookup is cached per drive letter
# for the life of the process.
function Get-FirewallPathAliasKeys {
    param([string]$Path)
    $key = ConvertTo-FirewallPathKey -Path $Path
    if (-not $key) { return @() }
    $keys = @($key)
    if ($key -match '^([a-z]:)(\\.*)?$') {
        $drive = $Matches[1].ToUpperInvariant()
        $rest  = [string]$Matches[2]
        if (-not $script:FwDriveUncCache.ContainsKey($drive)) { $script:FwDriveUncCache[$drive] = (Get-FirewallDriveProviderName -DriveLetter $drive) }
        $unc = [string]$script:FwDriveUncCache[$drive]
        if ($unc) { $keys += (ConvertTo-FirewallPathKey -Path ($unc.TrimEnd('\') + $rest)) }
    }
    return $keys
}
$script:FwDriveUncCache = @{}

# What a Block rule must match to matter to THIS install, read from the loaded configuration
# (never hard-coded ports): the install root (and its UNC alias on a mapped drive), the exact
# configured binaries (they can live outside the root), the PowerShell host, the VRHM binary file
# names, and the inbound ports with their protocols. Returns @{ Root; Roots; ExactPaths (key ->
# role); Names (name -> role); Ports }.
function Get-VrhmFirewallTargets {
    $exact = @{}
    $add = {
        param($p, $role)
        foreach ($k in @(Get-FirewallPathAliasKeys -Path $p)) {
            if ($k -and -not $exact.ContainsKey($k)) { $exact[$k] = $role }
        }
    }
    & $add $global:mediamtxFilePath 'mediamtx'
    & $add $global:adbPath          'adb'
    & $add $global:scrcpyFilePath   'scrcpy'
    & $add $global:ffmpegFilePath   'ffmpeg'
    & $add (Get-PowerShellHostPath) 'host'

    $ports = New-Object System.Collections.Generic.List[object]
    $webPort = if ($global:WebServer_port) { [int]$global:WebServer_port } else { 8080 }
    $ports.Add(@{ Port = $webPort; Protocols = @('TCP'); Role = 'web-port'; Label = 'web server' })
    $talkPort = Get-TalkHttpsFirewallPort
    if ($talkPort -gt 0) { $ports.Add(@{ Port = $talkPort; Protocols = @('TCP'); Role = 'talk-https-port'; Label = 'Talk page (HTTPS)' }) }
    if ($global:mediamtxEnabled) {
        $rtsp   = if ($global:mediamtxRtspPort)   { [int]$global:mediamtxRtspPort   } else { 8554 }
        $hls    = if ($global:mediamtxHlsPort)    { [int]$global:mediamtxHlsPort    } else { 8888 }
        $webrtc = if ($global:mediamtxWebrtcPort) { [int]$global:mediamtxWebrtcPort } else { 8889 }
        $api    = if ($global:mediamtxApiPort)    { [int]$global:mediamtxApiPort    } else { 9997 }
        $ports.Add(@{ Port = $rtsp;   Protocols = @('TCP', 'UDP'); Role = 'mediamtx-port'; Label = 'MediaMTX RTSP' })
        $ports.Add(@{ Port = $hls;    Protocols = @('TCP');        Role = 'mediamtx-port'; Label = 'MediaMTX HLS' })
        $ports.Add(@{ Port = $webrtc; Protocols = @('TCP', 'UDP'); Role = 'mediamtx-port'; Label = 'MediaMTX WebRTC' })
        $ports.Add(@{ Port = $api;    Protocols = @('TCP');        Role = 'mediamtx-port'; Label = 'MediaMTX API' })
    }
    $ports.Add(@{ Port = [int]$script:FwCompanionDiscoveryPort; Protocols = @('UDP'); Role = 'companion-port'; Label = 'Companion discovery' })

    $roots = @(Get-FirewallPathAliasKeys -Path $global:ScriptPath)
    return @{
        Root       = $(if ($roots.Count) { [string]$roots[0] } else { '' })
        Roots      = $roots
        ExactPaths = $exact
        Names      = @{ 'mediamtx.exe' = 'mediamtx'; 'adb.exe' = 'adb'; 'scrcpy.exe' = 'scrcpy'; 'ffmpeg.exe' = 'ffmpeg'; 'scrcpy-server' = 'scrcpy' }
        Ports      = $ports.ToArray()
    }
}

# PURE: does a program path (already a ConvertTo-FirewallPathKey key) concern this install?
#   exact configured binary or under the install root -> Matched, Mine, Role (the binary kind, or 'install')
#   a VRHM binary NAME at some other path (another copy) -> Matched, NOT Mine
# Returns @{ Matched; Mine; Role }.
function Resolve-FirewallProgramMatch {
    param([string]$ProgKey, [Parameter(Mandatory)][hashtable]$Targets)
    $none = @{ Matched = $false; Mine = $false; Role = '' }
    if (-not $ProgKey) { return $none }
    $roots = @(if ($Targets.Roots) { $Targets.Roots } else { $Targets.Root }) | Where-Object { $_ }
    $leaf = $ProgKey.Substring($ProgKey.LastIndexOf('\') + 1)
    if ($Targets.ExactPaths.ContainsKey($ProgKey)) {
        return @{ Matched = $true; Mine = $true; Role = [string]$Targets.ExactPaths[$ProgKey] }
    }
    foreach ($root in $roots) {
        if ($ProgKey -ceq $root -or $ProgKey.StartsWith($root + '\', [System.StringComparison]::Ordinal)) {
            $role = if ($Targets.Names.ContainsKey($leaf)) { [string]$Targets.Names[$leaf] } else { 'install' }
            return @{ Matched = $true; Mine = $true; Role = $role }
        }
    }
    if ($Targets.Names.ContainsKey($leaf)) {
        return @{ Matched = $true; Mine = $false; Role = [string]$Targets.Names[$leaf] }
    }
    return $none
}

# PURE: may VRHM remove this block? Only a rule that (1) points at a VRHM program of this install
# (binary rule of this install, not the PowerShell host) AND (2) looks created by the Windows popup
# (Name 'TCP Query User{...' / 'UDP Query User{...', or DisplayName equal to the exe file name)
# AND (3) has a name that can be matched exactly (no typographic single quote). Port rules and
# PowerShell-host rules are informational: an administrator may have set them on purpose.
function Test-FirewallBlockRemovable {
    param([string]$Reason, [bool]$Mine, [string]$Role, [string]$Name, [string]$DisplayName, [string]$Program)
    if ($Reason -ne 'binary' -or -not $Mine -or $Role -eq 'host') { return $false }
    if ($Name -match '[\u2018-\u201B]') { return $false }
    $leaf = [System.IO.Path]::GetFileName(($Program.TrimEnd('\', '/')))
    $popup = ($Name -match '^(?i)(TCP|UDP) Query User\{') -or ($leaf -and ($DisplayName -ieq $leaf))
    return [bool]$popup
}

# PURE matching: which of -Rows (see Read-FirewallInboundBlockRaw) hit -Targets (see
# Get-VrhmFirewallTargets). No firewall access, so tests feed fake rows and targets.
#   program rule: under the install root, or an exact configured binary  -> Reason 'binary', this install
#                 a VRHM binary NAME elsewhere (another copy)             -> Reason 'binary', NOT this install
#                 (returned only with -IncludeOtherInstalls)
#   rule with no program: on a configured port + protocol                 -> Reason 'port', this install
# A rule scoped to some unrelated program is ignored even on our port: it does not stop us.
# Returns objects: Name, DisplayName, Program, Protocol, LocalPort, Profile, Reason, InThisInstall,
# Role (mediamtx|adb|scrcpy|ffmpeg|host|install|web-port|talk-https-port|mediamtx-port|companion-port), Detail,
# Removable (see Test-FirewallBlockRemovable: only these may ever be removed by VRHM).
function Select-VrhmFirewallBlock {
    param([array]$Rows = @(), [Parameter(Mandatory)][hashtable]$Targets, [switch]$IncludeOtherInstalls)
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($row in @($Rows)) {
        if (-not $row) { continue }
        $reason = $null; $mine = $false; $role = ''; $detail = ''
        $progKey = ConvertTo-FirewallPathKey -Path ([string]$row.Program)
        if ($progKey) {
            $pm = Resolve-FirewallProgramMatch -ProgKey $progKey -Targets $Targets
            if ($pm.Matched) { $reason = 'binary'; $mine = [bool]$pm.Mine; $role = [string]$pm.Role; $detail = [string]$row.Program }
        } else {
            :ports foreach ($p in @($Targets.Ports)) {
                if (-not (Test-FirewallPortSpecMatch -Spec ([string]$row.LocalPort) -Port ([int]$p.Port))) { continue }
                foreach ($proto in @($p.Protocols)) {
                    if (Test-FirewallProtocolMatch -RuleProtocol ([string]$row.Protocol) -Wanted $proto) {
                        $reason = 'port'; $mine = $true; $role = [string]$p.Role
                        $detail = '{0} {1}/{2}' -f $p.Label, $p.Port, $proto
                        break ports
                    }
                }
            }
        }
        if (-not $reason) { continue }
        if (-not $mine -and -not $IncludeOtherInstalls) { continue }
        $out.Add([PSCustomObject]@{
            Name          = [string]$row.Name
            DisplayName   = [string]$row.DisplayName
            Program       = [string]$row.Program
            Protocol      = [string]$row.Protocol
            LocalPort     = [string]$row.LocalPort
            Profile       = [string]$row.Profile
            Reason        = $reason
            InThisInstall = [bool]$mine
            Role          = $role
            Detail        = $detail
            Removable     = (Test-FirewallBlockRemovable -Reason $reason -Mine $mine -Role $role -Name ([string]$row.Name) -DisplayName ([string]$row.DisplayName) -Program ([string]$row.Program))
        })
    }
    return $out.ToArray()
}

# The enabled inbound Block rules that stop THIS install (see Select-VrhmFirewallBlock), cached
# 60 s. -Force re-reads now, -CacheOnly never blocks (returns what the last read found, @() when
# nothing was read), -CacheSec changes how old a cached read may be, -IncludeOtherInstalls adds
# VRHM-looking programs of other copies (not a problem for this install; for information).
# ADVISORY: returns @() on a read failure, so it cannot tell "no rule" from "could not read" -
# anything that acts on the result (removal, the API) uses Get-VrhmFirewallBlockStatus, which
# carries Ok / Error.
# Example: $blocks = @(Get-VrhmFirewallBlocks); if ($blocks.Count) { ... }
function Get-VrhmFirewallBlocks {
    param([switch]$Force, [switch]$CacheOnly, [switch]$IncludeOtherInstalls, [int]$CacheSec = $script:FwBlockCacheTtlSec)
    try {
        $table = Get-FirewallInboundBlockTable -Force:$Force -CacheOnly:$CacheOnly -CacheSec $CacheSec
        if (-not $table.Ok) { return @() }
        return @(Select-VrhmFirewallBlock -Rows $table.Rows -Targets (Get-VrhmFirewallTargets) -IncludeOtherInstalls:$IncludeOtherInstalls)
    } catch {
        return @()
    }
}

# Command an operator runs in an ADMINISTRATOR PowerShell to remove the REMOVABLE blocks among
# -Blocks. Exact, case-sensitive match on the rule Name (no wildcard: Remove-NetFirewallRule -Name
# accepts wildcards, and these names embed a path); ASCII apostrophes are doubled. Informational
# blocks are never part of it. '' when there is nothing removable.
function Get-VrhmFirewallBlockRemoveCommand {
    param([array]$Blocks = @())
    $names = @($Blocks | Where-Object { $_.Removable -eq $true } | ForEach-Object { "'" + ([string]$_.Name -replace "'", "''") + "'" })
    if ($names.Count -eq 0) { return '' }
    return ('Get-NetFirewallRule -Direction Inbound -Action Block | Where-Object {{ @({0}) -ccontains $_.Name }} | Remove-NetFirewallRule' -f ($names -join ','))
}

# One-line label of a block for lists: the program path (binary rules) or "Label port/proto".
function Get-VrhmFirewallBlockLabel {
    param([Parameter(Mandatory)]$Block)
    if ($Block.Reason -eq 'binary') { return [string]$Block.Program }
    return [string]$Block.Detail
}

# Why a blocked role matters, in the server language ($msg.Firewall.Impact*).
function Get-VrhmFirewallImpactText {
    param([string]$Role)
    switch ($Role) {
        'mediamtx'       { return (Get-FirewallText -Key 'ImpactMediaMtx' -Fallback 'Headsets cannot reach MediaMTX: push to talk and restreaming fail.') }
        'adb'            { return (Get-FirewallText -Key 'ImpactAdb' -Fallback 'ADB over WiFi cannot connect to the headsets.') }
        'scrcpy'         { return (Get-FirewallText -Key 'ImpactTools' -Fallback 'Video capture tools cannot receive data from the headsets.') }
        'ffmpeg'         { return (Get-FirewallText -Key 'ImpactTools' -Fallback 'Video capture tools cannot receive data from the headsets.') }
        'host'           { return (Get-FirewallText -Key 'ImpactHost' -Fallback 'The PowerShell host is blocked: the web server and companion discovery cannot be reached.') }
        'install'        { return (Get-FirewallText -Key 'ImpactInstall' -Fallback 'A program of this installation is blocked from receiving connections.') }
        'web-port'       { return (Get-FirewallText -Key 'ImpactPortWeb' -Fallback 'The web interface cannot be opened from other devices.') }
        'talk-https-port' { return (Get-FirewallText -Key 'ImpactPortTalk' -Fallback 'Tablets and phones cannot open the HTTPS Talk page: no microphone for push to talk.') }
        'mediamtx-port'  { return (Get-FirewallText -Key 'ImpactPortMediaMtx' -Fallback 'Headsets cannot reach MediaMTX: push to talk and restreaming fail.') }
        'companion-port' { return (Get-FirewallText -Key 'ImpactPortCompanion' -Fallback 'Companion discovery replies are blocked.') }
        default          { return '' }
    }
}

# Groups blocks for display: one entry per program or port and per removable/informational class
# (Windows writes one rule per protocol and profile, so 4 rules for one Cancel click). Each entry:
# @{ Kind (binary|port); Target; Role; Impact; Removable; Count; Names }. Impact of an
# informational entry is the "set by an administrator - review manually" text plus the role impact.
function Group-VrhmFirewallBlocks {
    param([array]$Blocks = @())
    $groups = [ordered]@{}
    foreach ($b in @($Blocks)) {
        $label = Get-VrhmFirewallBlockLabel -Block $b
        $rem = ($b.Removable -eq $true)
        $key = ('{0}|{1}|{2}' -f $b.Reason, $label, $rem).ToLowerInvariant()
        if (-not $groups.Contains($key)) {
            $impact = Get-VrhmFirewallImpactText -Role ([string]$b.Role)
            if (-not $rem) {
                $impact = ((Get-FirewallText -Key 'InfoManual' -Fallback 'Blocking rule on {0}, set by an administrator - review manually (VRHM does not remove it).') -f $label) + ' ' + $impact
            }
            $groups[$key] = @{ Kind = [string]$b.Reason; Target = $label; Role = [string]$b.Role
                               Impact = $impact; Removable = $rem; Count = 0; Names = @() }
        }
        $groups[$key].Count++
        $groups[$key].Names += [string]$b.Name
    }
    return @($groups.Values)
}

# Everything a UI needs in one object: @{ Ok; Error; CheckedAt (UTC text or ''); Elevated; Count (all
# blocks of this install); RemovableCount; InformationalCount; PortDataIncomplete; Blocks (rows, each with
# Removable); Groups; Title; Why; Command (removable only); CommandIntro; NeedsAdminText; IncompleteText }.
# -Force / -CacheOnly as Get-VrhmFirewallBlocks. Ok is $false when the firewall could not be read
# (Error says why): callers must not read that as "no blocking rule".
function Get-VrhmFirewallBlockStatus {
    param([switch]$Force, [switch]$CacheOnly)
    $table = Get-FirewallInboundBlockTable -Force:$Force -CacheOnly:$CacheOnly
    $blocks = @()
    if ($table.Ok) {
        try { $blocks = @(Select-VrhmFirewallBlock -Rows $table.Rows -Targets (Get-VrhmFirewallTargets)) } catch { $blocks = @(); $table.Ok = $false; $table.Error = $_.Exception.Message }
    }
    $count = $blocks.Count
    $removable = @($blocks | Where-Object { $_.Removable -eq $true })
    return @{
        Ok                 = [bool]$table.Ok
        Error              = [string]$table.Error
        CheckedAt          = $(if ($table.At) { ([datetime]$table.At).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { '' })
        Elevated           = (Test-IsElevatedAdmin)
        Count              = $count
        RemovableCount     = $removable.Count
        InformationalCount = ($count - $removable.Count)
        PortDataIncomplete = [bool]$table.PortDataIncomplete
        Blocks             = $blocks
        Groups             = @(Group-VrhmFirewallBlocks -Blocks $blocks)
        Title              = ((Get-FirewallText -Key 'BannerTitle' -Fallback 'Windows Firewall is blocking VR Headset Manager ({0} rule(s))') -f $count)
        Why                = (Get-FirewallText -Key 'BannerWhy' -Fallback 'A Block rule overrides every Allow rule, so headsets cannot reach this PC. It is created when Cancel is chosen in the Windows firewall popup.')
        Command            = (Get-VrhmFirewallBlockRemoveCommand -Blocks $blocks)
        CommandIntro       = (Get-FirewallText -Key 'FixCommandIntro' -Fallback 'Open PowerShell as administrator and run:')
        NeedsAdminText     = (Get-FirewallText -Key 'NeedsAdmin' -Fallback 'This process is not running as administrator, so it cannot remove the rules itself.')
        IncompleteText     = (Get-FirewallText -Key 'PortDataIncomplete' -Fallback 'Some port rules could not be read without administrator rights: the list may be incomplete.')
    }
}

# Removes blocking rules IN THIS PROCESS (administrator only). Only REMOVABLE rules that the
# detection finds right now (fresh read) are removed - VRHM programs of this install with a
# Windows-popup rule; port rules and PowerShell-host rules are never touched. -Name narrows the
# set (a name that is not removable or not detected goes to Skipped); no -Name = all removable.
# The match is exact and case-sensitive (-ceq on Name) and the rule object is passed to
# Remove-NetFirewallRule -InputObject, never a -Name pattern. A firewall that cannot be read is
# an error (Ok = $false, Error), not "nothing to remove". Not elevated: nothing is touched,
# NeedsElevation is $true and Command holds the text for the operator. Returns @{ Ok;
# NeedsElevation; Elevated; Removed; Failed (@{Name;Error}); Skipped; Command; Message; Error }.
# Example: $r = Remove-VrhmFirewallBlocks
function Remove-VrhmFirewallBlocks {
    param([string[]]$Name = @())
    $elevated = Test-IsElevatedAdmin
    $result = @{ Ok = $true; NeedsElevation = $false; Elevated = $elevated; Removed = @(); Failed = @(); Skipped = @(); Command = ''; Message = ''; Error = '' }
    $status = Get-VrhmFirewallBlockStatus -Force
    if (-not $status.Ok) {
        $result.Ok = $false
        $result.Error = [string]$status.Error
        $result.Message = ((Get-FirewallText -Key 'CliCheckFailed' -Fallback 'The firewall could not be read: {0}') -f $status.Error)
        return $result
    }
    $current = @($status.Blocks | Where-Object { $_.Removable -eq $true })
    $wanted = @($Name | Where-Object { $_ })
    $targets = $current
    if ($wanted.Count -gt 0) {
        $known = @($current | ForEach-Object { [string]$_.Name })
        $targets = @($current | Where-Object { $wanted -ccontains [string]$_.Name })
        $result.Skipped = @($wanted | Where-Object { $known -cnotcontains $_ })
    }
    $result.Command = Get-VrhmFirewallBlockRemoveCommand -Blocks $targets
    if ($targets.Count -eq 0) {
        $result.Message = (Get-FirewallText -Key 'NothingToRemove' -Fallback 'No blocking rule to remove.')
        return $result
    }
    if (-not $elevated) {
        $result.Ok = $false
        $result.NeedsElevation = $true
        $result.Message = (Get-FirewallText -Key 'NeedsAdmin' -Fallback 'This process is not running as administrator, so it cannot remove the rules itself.')
        return $result
    }
    $all = $null
    try { $all = @(Get-NetFirewallRule -Direction Inbound -Action Block -ErrorAction Stop) }
    catch {
        $result.Ok = $false
        $result.Error = $_.Exception.Message
        $result.Message = ((Get-FirewallText -Key 'CliCheckFailed' -Fallback 'The firewall could not be read: {0}') -f $_.Exception.Message)
        return $result
    }
    $removed = @(); $failed = @()
    foreach ($t in $targets) {
        $n = [string]$t.Name
        $hit = @($all | Where-Object { [string]$_.Name -ceq $n })
        if ($hit.Count -ne 1) { $failed += @{ Name = $n; Error = ('{0} exact match(es)' -f $hit.Count) }; continue }
        try {
            Remove-NetFirewallRule -InputObject $hit[0] -ErrorAction Stop
            $removed += $n
        } catch {
            $failed += @{ Name = $n; Error = $_.Exception.Message }
        }
    }
    Clear-FirewallInboundBlockCache
    $result.Removed = $removed
    $result.Failed = $failed
    $result.Ok = ($failed.Count -eq 0)
    $result.Message = ((Get-FirewallText -Key 'Removed' -Fallback '{0} rule(s) removed.') -f $removed.Count)
    return $result
}

# Task for Invoke-BatchAsAdmin that removes the removable -Blocks (the console path: one UAC prompt,
# the elevated console shows the list and asks for confirmation). The names travel in the JSON task
# file (property Names); Script and VerifyScript are FIXED text, run in the elevated process, that
# match each rule with -ceq on Name and pass the rule object to Remove-NetFirewallRule -InputObject.
# No generated text is ever evaluated.
function New-VrhmFirewallBlockRemoveTask {
    param([Parameter(Mandatory)][array]$Blocks)
    $rem = @($Blocks | Where-Object { $_.Removable -eq $true })
    $lines = @($rem | ForEach-Object { '  ' + (Get-VrhmFirewallBlockLabel -Block $_) + '  [' + $_.Protocol + ' ' + $_.Profile + ']' })
    $details = ((Get-FirewallText -Key 'TaskDetails' -Fallback 'Deleting these inbound Block rules (they override every Allow rule):') + "`n" + ($lines -join "`n"))
    return @{
        Title        = (Get-FirewallText -Key 'TaskTitle' -Fallback 'REMOVE BLOCKING FIREWALL RULES')
        Details      = $details
        ActionLabel  = (Get-FirewallText -Key 'TaskAction' -Fallback 'Remove rules')
        Names        = @($rem | ForEach-Object { [string]$_.Name })
        Script       = '$fwAll = @(Get-NetFirewallRule -Direction Inbound -Action Block -ErrorAction Stop); foreach ($fwName in @($task.Names)) { $fwHit = @($fwAll | Where-Object { $_.Name -ceq $fwName }); if ($fwHit.Count -eq 1) { Remove-NetFirewallRule -InputObject $fwHit[0] -ErrorAction Stop } }'
        VerifyScript = '@(Get-NetFirewallRule -Direction Inbound -Action Block -ErrorAction SilentlyContinue | Where-Object { @($task.Names) -ccontains $_.Name }).Count -eq 0'
    }
}

# Console removal: in this process when already elevated, else through Invoke-BatchAsAdmin (the
# existing UAC pattern; a cancelled UAC prompt or any failure there is a "declined" result, never an
# exception). Re-reads the firewall afterwards and reports what is left. Same result shape as
# Remove-VrhmFirewallBlocks. Example: $r = Invoke-VrhmFirewallBlockRemoval
function Invoke-VrhmFirewallBlockRemoval {
    if (Test-IsElevatedAdmin) { return (Remove-VrhmFirewallBlocks) }
    $result = @{ Ok = $true; NeedsElevation = $false; Elevated = $false; Removed = @(); Failed = @(); Skipped = @(); Command = ''; Message = ''; Error = '' }
    $status = Get-VrhmFirewallBlockStatus -Force
    if (-not $status.Ok) {
        $result.Ok = $false
        $result.Error = [string]$status.Error
        $result.Message = ((Get-FirewallText -Key 'CliCheckFailed' -Fallback 'The firewall could not be read: {0}') -f $status.Error)
        return $result
    }
    $before = @($status.Blocks | Where-Object { $_.Removable -eq $true })
    $result.Command = Get-VrhmFirewallBlockRemoveCommand -Blocks $before
    if ($before.Count -eq 0) {
        $result.Message = (Get-FirewallText -Key 'NothingToRemove' -Fallback 'No blocking rule to remove.')
        return $result
    }
    $declined = $false
    $batch = @()
    try {
        $batch = @(Invoke-BatchAsAdmin -Tasks @(New-VrhmFirewallBlockRemoveTask -Blocks $before))
    } catch {
        $declined = $true
        $result.Error = $_.Exception.Message
        Write-Log ("Firewall block removal: the administrator window could not be opened ({0})" -f $_.Exception.Message) -Level WARNING
    }
    if (-not $declined) { $declined = ($batch.Count -eq 0) -or (@($batch | Where-Object { -not $_.Approved }).Count -gt 0) }
    $after = Get-VrhmFirewallBlockStatus -Force
    if (-not $after.Ok) {
        $result.Ok = $false
        $result.Error = [string]$after.Error
        $result.Message = ((Get-FirewallText -Key 'CliCheckFailed' -Fallback 'The firewall could not be read: {0}') -f $after.Error)
        return $result
    }
    $left = @($after.Blocks | ForEach-Object { [string]$_.Name })
    $result.Removed = @($before | ForEach-Object { [string]$_.Name } | Where-Object { $left -cnotcontains $_ })
    $result.Failed = @($before | Where-Object { $left -ccontains [string]$_.Name } | ForEach-Object { @{ Name = [string]$_.Name; Error = 'still present' } })
    $result.Ok = ($result.Failed.Count -eq 0)
    $result.Message = if ($declined -and $result.Removed.Count -eq 0) { (Get-FirewallText -Key 'CliDeclined' -Fallback 'Nothing was removed (declined or cancelled).') }
                      else { ((Get-FirewallText -Key 'Removed' -Fallback '{0} rule(s) removed.') -f $result.Removed.Count) }
    return $result
}

# Returns $true if an enabled companion-discovery rule exists whose Program filter
# matches the PowerShell host currently running the app.
#
# Why a PROGRAM rule and not a port rule: Invoke-CompanionDiscovery BINDS UDP 5556
# (network_scanner.ps1) inside powershell.exe. Windows' own "allow this app?"
# notification is app-scoped, so a port-only rule does not suppress it - the
# operator gets a native popup whose Cancel button writes a BLOCK rule for
# powershell.exe, silently killing companion discovery from then on. Scoping the
# rule to Program + UDP 5556 answers Windows at bind time without opening the
# PowerShell host to anything else.
#
# The Program path is part of the check: a release extracted to a new folder still
# runs the same system powershell.exe, but a switch between Windows PowerShell and
# another host would drift, and the rule is rebuilt then.
function Test-CompanionFirewallCurrent {
    param([string]$HostExe)
    if ([string]::IsNullOrWhiteSpace($HostExe)) { return $true }
    try {
        $rules = @(Get-NetFirewallRule -ErrorAction Stop |
                   Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*Companion*" -and $_.Enabled -eq 'True' })
        if ($rules.Count -eq 0) { return $false }
        $paths = @($rules | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue |
                            Select-Object -ExpandProperty Program)
        foreach ($p in $paths) {
            if ($p -ieq $HostExe) { return $true }
        }
        return $false
    } catch {
        # Same posture as Unblock-ADBFirewallRule: a read failure means "cannot
        # determine state", so emit the task and let the elevated batch settle it.
        return $false
    }
}

# Returns $true if MediaMTX firewall rules exist AND their ports match current config.
# Used to detect port changes in config.json that require rule recreation.
function Test-MediaMtxFirewallCurrent {
    $rtspPort   = if ($global:mediamtxRtspPort)   { $global:mediamtxRtspPort   } else { 8554 }
    $hlsPort    = if ($global:mediamtxHlsPort)    { $global:mediamtxHlsPort    } else { 8888 }
    $webrtcPort = if ($global:mediamtxWebrtcPort) { $global:mediamtxWebrtcPort } else { 8889 }
    $apiPort    = if ($global:mediamtxApiPort)    { $global:mediamtxApiPort    } else { 9997 }
    try {
        $rules = Get-NetFirewallRule -ErrorAction SilentlyContinue |
                 Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*MediaMtx*" }
        if (-not $rules) { return $false }
        $ports = $rules | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue |
                          Select-Object -ExpandProperty LocalPort
        $needed = @([string]$rtspPort, [string]$hlsPort, [string]$webrtcPort, [string]$apiPort)
        foreach ($p in $needed) {
            if ($ports -notcontains $p) { return $false }
        }
        # Also require the program-based rule so mediamtx.exe is not prompted by Windows
        $progRules = $rules | Where-Object { $_.DisplayName -ilike "*PROG*" }
        if (-not $progRules) { return $false }
        $progPaths = $progRules | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue |
                                  Select-Object -ExpandProperty Program
        if ($progPaths -notcontains $global:mediamtxFilePath) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Unblock-MediaMtxFirewallRule {
    param(
        [switch]$Force,
        # When set, returns a task hashtable instead of opening an admin console directly.
        # Used by Initialize-ComputerSetup to batch all tasks into one elevation.
        [switch]$ReturnTask
    )
    if (-not $global:mediamtxEnabled) { Write-Log $msg.MediaMtxNotEnabled -Level DEBUG; return }
    $ruleName   = "_[VR_HEADSET_MANAGER]MediaMtx_Allowed"
    $rtspPort   = if ($global:mediamtxRtspPort)   { $global:mediamtxRtspPort   } else { 8554 }
    $hlsPort    = if ($global:mediamtxHlsPort)    { $global:mediamtxHlsPort    } else { 8888 }
    $webrtcPort = if ($global:mediamtxWebrtcPort) { $global:mediamtxWebrtcPort } else { 8889 }
    $apiPort    = if ($global:mediamtxApiPort)    { $global:mediamtxApiPort    } else { 9997 }
    $progPath   = $global:mediamtxFilePath
    # Resolve canonical path so Defender's running-process matcher hits the rule
    # even when the on-disk path contains non-ASCII characters (e.g. "partages").
    $progResolved = try { (Get-Item -LiteralPath $progPath -ErrorAction Stop).FullName } catch { $progPath }
    try {
        if ($ReturnTask) {
            # Caller already determined rules need updating; return task for batch elevation.
            # Script includes removal of stale rules so the elevated process handles everything.
            Write-Log ($msg.MediaMtxFirewallRuleCreating -f $rtspPort, $hlsPort) -Level INFO
            $title   = "FIREWALL RULE REQUIRED - MediaMTX"
            $details = "Allowing inbound streaming ports:`nRTSP   : port $rtspPort  (TCP + UDP)`nHLS    : port $hlsPort  (TCP)`nWebRTC : port $webrtcPort (TCP + UDP)`nAPI    : port $apiPort  (TCP)`nProgram: $progResolved`nProfile: All (Domain, Private, Public)"
            $progEsc = $progResolved -replace "'", "''"
            return @{
                Title       = $title
                Details     = $details
                ActionLabel = "Create rules"
                Script      = @"
Get-NetFirewallRule | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*MediaMtx*' } | Remove-NetFirewallRule -ErrorAction Continue
`$rn = '_[VR_HEADSET_MANAGER]MediaMtx_Allowed'
foreach (`$spec in @('RTSP-TCP [IN]|TCP|$rtspPort','RTSP-UDP [IN]|UDP|$rtspPort','HLS-TCP [IN]|TCP|$hlsPort','WebRTC-TCP [IN]|TCP|$webrtcPort','WebRTC-UDP [IN]|UDP|$webrtcPort','API-TCP [IN]|TCP|$apiPort')) {
    `$parts = `$spec -split '\|'
    New-NetFirewallRule -DisplayName (`$rn + ' ' + `$parts[0]) -Direction Inbound -Protocol `$parts[1] -LocalPort ([int]`$parts[2]) -Action Allow -Profile Any -ErrorAction Continue | Out-Null
}
New-NetFirewallRule -DisplayName (`$rn + ' [PROG-OUT]') -Direction Outbound -Program '$progEsc' -Action Allow -Profile Any -Description 'Allow MediaMTX outbound' -ErrorAction Continue | Out-Null
New-NetFirewallRule -DisplayName (`$rn + ' [PROG-IN]')  -Direction Inbound  -Program '$progEsc' -Action Allow -Profile Any -Description 'Allow MediaMTX inbound'  -ErrorAction Continue | Out-Null
"@
                VerifyScript = @"
`$r = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*MediaMtx*' -and `$_.Enabled -eq 'True' })
`$progPaths = (`$r | Where-Object { `$_.DisplayName -ilike '*PROG*' } | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue).Program
(`$r.Count -ge 8) -and (`$progPaths -contains '$progEsc')
"@
            }
        }

        # Standalone path (called directly from menus, not via batch)
        $existing = Get-NetFirewallRule -ErrorAction SilentlyContinue |
                    Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*MediaMtx*" }
        if ($existing -and $Force) {
            Write-Log $msg.MediaMtxFirewallRuleUpdating -Level INFO
            $existing | Remove-NetFirewallRule -ErrorAction SilentlyContinue
            $existing = $null
        }
        if (-not $existing) {
            Write-Log ($msg.MediaMtxFirewallRuleCreating -f $rtspPort, $hlsPort) -Level INFO
            $title   = "FIREWALL RULE REQUIRED - MediaMTX"
            $details = "Allowing inbound streaming ports:`nRTSP   : port $rtspPort  (TCP + UDP)`nHLS    : port $hlsPort  (TCP)`nWebRTC : port $webrtcPort (TCP + UDP)`nAPI    : port $apiPort  (TCP)`nProgram: $progResolved`nProfile: All (Domain, Private, Public)"
            $specs   = "RTSP-TCP [IN]|TCP|$rtspPort`nRTSP-UDP [IN]|UDP|$rtspPort`nHLS-TCP [IN]|TCP|$hlsPort`nWebRTC-TCP [IN]|TCP|$webrtcPort`nWebRTC-UDP [IN]|UDP|$webrtcPort`nAPI-TCP [IN]|TCP|$apiPort"
            Invoke-AsAdmin -ScriptBlock $script:fwMediaMtxBlock -RuleName $ruleName -Program $progResolved -Title $title -Details $details -RuleSpec $specs
        } else {
            Write-Log $msg.MediaMtxFirewallRuleExists -Level DEBUG
        }
    } catch {
        Write-Log ($msg.MediaMtxFirewallRuleFailed -f $_) -Level ERROR
    }
}


function Unblock-WebServerFirewallRule {
    param(
        # When set, returns a task hashtable instead of opening an admin console directly.
        # Used by Initialize-ComputerSetup to batch all tasks into one elevation.
        [switch]$ReturnTask
    )
    if (-not $global:WebServer_enabled) { return }
    $port     = if ($global:WebServer_port) { $global:WebServer_port } else { 8080 }
    $ruleName = "_[VR_HEADSET_MANAGER]WebServer_Allowed"
    try {
        if (Test-WebServerFirewallCurrent) {
            Write-Log $msg.WebServerFirewallRuleExists -Level DEBUG
            return
        }
        # Drift detected (no rule OR LocalPort != current $port) - rebuild.
        Write-Log ($msg.WebServerFirewallRuleCreating -f $port) -Level INFO
        $title   = "FIREWALL RULE REQUIRED - Web Server"
        $details = "Allowing inbound web server connections:`nTCP port : $port (inbound)`nProfile  : All (Domain, Private, Public)`n(Any previous VR_HEADSET_MANAGER WebServer rule will be removed first.)"
        if ($ReturnTask) {
            return @{
                Title       = $title
                Details     = $details
                ActionLabel = "Create rules"
                Script      = @"
Get-NetFirewallRule | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*WebServer*' } | Remove-NetFirewallRule -ErrorAction Continue
New-NetFirewallRule -DisplayName '_[VR_HEADSET_MANAGER]WebServer_Allowed TCP [IN]' -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow -Profile Any -ErrorAction Continue | Out-Null
"@
                VerifyScript = @"
[bool](Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*WebServer*' -and `$_.Enabled -eq 'True' } | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue | Where-Object { [string]`$_.LocalPort -eq '$port' })
"@
            }
        } else {
            # Standalone (non-batch) path: drop stale rules first, then create the new one.
            Get-NetFirewallRule -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*WebServer*" } |
                Remove-NetFirewallRule -ErrorAction SilentlyContinue
            $specs = "TCP [IN]|TCP|$port"
            Invoke-AsAdmin -ScriptBlock $script:fwPortRuleBlock -RuleName $ruleName -Title $title -Details $details -RuleSpec $specs
        }
    } catch {
        Write-Log ($msg.WebServerFirewallRuleFailed -f $_) -Level ERROR
    }
}

# Setup task (hashtable for Invoke-BatchAsAdmin) that opens the port of the HTTPS Talk page, or
# nothing when the feature is off or its rule already fits. One rule of its own: the WebServer
# checks require every *WebServer* rule to be on the HTTP port.
# Example: $t = Unblock-TalkHttpsFirewallRule; if ($t) { Invoke-BatchAsAdmin -Tasks @($t) }
function Unblock-TalkHttpsFirewallRule {
    $port = Get-TalkHttpsFirewallPort
    if ($port -le 0) { return }
    $ports = @()
    try {
        $ports = @(Get-NetFirewallRule -DisplayName '*VR_HEADSET_MANAGER*TalkHttps*' -ErrorAction SilentlyContinue |
                   Where-Object { $_.Enabled -eq 'True' } |
                   Get-NetFirewallPortFilter -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.LocalPort })
    } catch { }
    if ($ports.Count -eq 1 -and $ports[0] -eq [string]$port) { return }
    return @{
        Title        = 'FIREWALL RULE REQUIRED - Talk page HTTPS'
        Details      = "Tablets and phones need HTTPS to use their microphone (push to talk).`nTCP port : $port (inbound)`nProfile  : All (Domain, Private, Public)"
        ActionLabel  = 'Create rules'
        Script       = @"
Get-NetFirewallRule | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*TalkHttps*' } | Remove-NetFirewallRule -ErrorAction Continue
New-NetFirewallRule -DisplayName '_[VR_HEADSET_MANAGER]TalkHttps_Allowed TCP [IN]' -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow -Profile Any -ErrorAction Continue | Out-Null
"@
        VerifyScript = @"
[bool](Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*TalkHttps*' -and `$_.Enabled -eq 'True' } | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue | Where-Object { [string]`$_.LocalPort -eq '$port' })
"@
    }
}


function Unblock-CompanionDiscoveryFirewallRule {
    param(
        # When set, returns a task hashtable instead of opening an admin console directly.
        # Used by Initialize-ComputerSetup to batch all tasks into one elevation.
        [switch]$ReturnTask
    )
    # 5556 is fixed by the VRHM Companion protocol (the Android app's DiscoveryServer
    # listens on it), exactly as 5353 is fixed by mDNS - same reason neither is a
    # config key. It is the default of Invoke-CompanionDiscovery -UdpPort.
    $port     = [int]$script:FwCompanionDiscoveryPort
    $ruleName = "_[VR_HEADSET_MANAGER]Companion_Discovery"
    try {
        $hostExe = Get-PowerShellHostPath
        if (-not $hostExe) {
            Write-Log "Unblock-CompanionDiscoveryFirewallRule: cannot resolve the PowerShell host path - skipping." -Level DEBUG
            return
        }
        # A Deny rule BEATS an Allow rule in Windows Firewall, so our rule is
        # powerless against the block rule Windows writes when someone answers
        # Cancel to its own popup. We do not delete rules we did not create -
        # naming them and the one-line cleanup is the useful thing to do here.
        Write-HostExeBlockRuleWarning -HostExe $hostExe

        if (Test-CompanionFirewallCurrent -HostExe $hostExe) {
            Write-Log "Companion discovery firewall rule already present" -Level DEBUG
            return
        }
        Write-Log ("Companion discovery firewall rule missing - requesting creation (UDP {0}, {1})" -f $port, $hostExe) -Level INFO
        $title   = "FIREWALL RULE REQUIRED - Companion App"
        $details = "Allowing headset companion-app discovery:`nUDP port : $port (inbound)`nProgram  : $hostExe`nProfile  : All (Domain, Private, Public)`n`nWithout this rule Windows shows its own popup on every`nlaunch, and its Cancel button BLOCKS PowerShell for good.`n(Any previous VR_HEADSET_MANAGER Companion rule will be removed first.)"
        $exeEsc  = $hostExe -replace "'", "''"
        if ($ReturnTask) {
            return @{
                Title       = $title
                Details     = $details
                ActionLabel = "Create rule"
                Script      = @"
Get-NetFirewallRule | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*Companion*' } | Remove-NetFirewallRule -ErrorAction Continue
New-NetFirewallRule -DisplayName '$ruleName UDP [IN]' -Direction Inbound -Program '$exeEsc' -Protocol UDP -LocalPort $port -Action Allow -Profile Any -Description 'Allow VR Headset Manager companion-app discovery' -ErrorAction Continue | Out-Null
"@
                VerifyScript = @"
`$r = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*Companion*' -and `$_.Enabled -eq 'True' })
`$paths = (`$r | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue).Program
(`$r.Count -ge 1) -and (`$paths -contains '$exeEsc')
"@
            }
        } else {
            # Standalone (non-batch) path: drop stale rules first, then create the new one.
            Get-NetFirewallRule -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*Companion*" } |
                Remove-NetFirewallRule -ErrorAction SilentlyContinue
            Invoke-AsAdmin -ScriptBlock {
                param($N, $P, $Port)
                New-NetFirewallRule -DisplayName "$N UDP [IN]" -Direction Inbound -Program $P `
                    -Protocol UDP -LocalPort $Port -Action Allow -Profile Any `
                    -Description 'Allow VR Headset Manager companion-app discovery' -ErrorAction Continue | Out-Null
            } -N $ruleName -P $hostExe -Port $port
        }
    } catch {
        Write-Log ("Failed to manage the companion discovery firewall rule: " + $_) -Level ERROR
    }
}


function Unblock-MdnsFirewallRule {
    param([switch]$ReturnTask)
    if (-not $global:MdnsResponder_enabled) { return }
    try {
        if (Test-MdnsFirewallCurrent) {
            Write-Log $msg.MdnsFirewallRuleExists -Level DEBUG
            return
        }
        $title   = "FIREWALL RULE REQUIRED - mDNS Responder"
        $details = "Allowing inbound mDNS traffic:`nUDP port : 5353 (inbound)`nProfile  : All (Domain, Private, Public)`n(Any previous VR_HEADSET_MANAGER mDNS rule will be removed first.)"
        if ($ReturnTask) {
            return @{
                Title       = $title
                Details     = $details
                ActionLabel = "Create rule"
                Script      = @"
Get-NetFirewallRule | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*mDNS*' } | Remove-NetFirewallRule -ErrorAction Continue
New-NetFirewallRule -DisplayName '_[VR_HEADSET_MANAGER]mDNS_Responder UDP [IN]' -Direction Inbound -Protocol UDP -LocalPort 5353 -Action Allow -Profile Any -ErrorAction Continue | Out-Null
"@
                VerifyScript = @"
[bool](Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { `$_.DisplayName -ilike '*VR_HEADSET_MANAGER*mDNS*' -and `$_.Enabled -eq 'True' } | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue | Where-Object { `$_.Protocol -ieq 'UDP' -and [string]`$_.LocalPort -eq '5353' })
"@
            }
        } else {
            Get-NetFirewallRule -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -ilike "*VR_HEADSET_MANAGER*mDNS*" } |
                Remove-NetFirewallRule -ErrorAction SilentlyContinue
            $specs = "UDP [IN]|UDP|5353"
            Invoke-AsAdmin -ScriptBlock $script:fwPortRuleBlock -RuleName "_[VR_HEADSET_MANAGER]mDNS_Responder" `
                -Title $title -Details $details -RuleSpec $specs
        }
    } catch {
        Write-Log ("Failed to manage mDNS firewall rule: " + $_) -Level ERROR
    }
}


# Returns $true if the Windows DNS Client has mDNS resolution enabled
# (HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters\EnableMDNS = 1 or absent).
function Test-MdnsClientEnabled {
    try {
        $val = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' `
            -Name 'EnableMDNS' -ErrorAction SilentlyContinue).EnableMDNS
        # $null means key absent -> default is enabled; 1 = explicitly enabled; 0 = disabled
        return ($null -eq $val -or $val -eq 1)
    } catch {
        return $true  # assume enabled if registry unreadable
    }
}

# Returns a batch task hashtable to enable mDNS in Windows DNS Client (requires elevation).
# Sets EnableMDNS = 1 and restarts the DNS Client service so the change takes effect.
function Enable-WindowsMdnsClient {
    param([switch]$ReturnTask)
    if (-not $global:MdnsResponder_enabled) { return }
    try {
        if (Test-MdnsClientEnabled) {
            Write-Log "Windows mDNS client already enabled" -Level DEBUG
            return
        }
        Write-Log "Windows mDNS client is disabled - will enable it" -Level INFO
        $title   = "WINDOWS mDNS CLIENT REQUIRED"
        $details = "The Windows DNS Client has mDNS disabled (EnableMDNS=0).`nThis prevents .local name resolution (vrhm.local) on the LAN.`nThe following registry change will be applied:`n  HKLM:\...\Dnscache\Parameters\EnableMDNS = 1`nA REBOOT IS REQUIRED for the change to take effect.`n(The DNS Client service is protected and cannot be restarted at runtime.)"
        if ($ReturnTask) {
            return @{
                Title       = $title
                Details     = $details
                ActionLabel = "Enable mDNS (reboot needed)"
                Script      = @"
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' -Name 'EnableMDNS' -Value 1 -Type DWord -Force
Write-Host 'mDNS enabled in registry. A reboot is required for vrhm.local resolution to work.' -ForegroundColor Yellow
"@
                VerifyScript = "[bool]((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' -Name 'EnableMDNS' -ErrorAction SilentlyContinue).EnableMDNS -eq 1)"
            }
        } else {
            Invoke-AsAdmin -ScriptBlock {
                Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' -Name 'EnableMDNS' -Value 1 -Type DWord -Force
            }
        }
    } catch {
        Write-Log ("Failed to enable Windows mDNS client: " + $_) -Level ERROR
    }
}


function Register-WebServerUrlAcl {
    param(
        # When set, returns a task hashtable instead of opening an admin console directly.
        # Used by Initialize-ComputerSetup to batch all tasks into one elevation.
        [switch]$ReturnTask,
        # Optional persisted state from a previous run. Used to know which old
        # port's URL ACL must be cleaned up when the port has changed.
        $PriorState = $null
    )
    if (-not $global:WebServer_enabled) { return }
    $port = if ($global:WebServer_port) { $global:WebServer_port } else { 8080 }
    $url  = "http://+:$port/"
    try {
        if (Test-WebServerUrlAclCurrent) {
            Write-Log ($msg.WebServerUrlAclExists -f $port) -Level DEBUG
            return
        }
        Write-Log ($msg.WebServerUrlAclRegistering -f $port) -Level INFO

        $priorPort = $null
        if ($PriorState -and $PriorState.WebServerPort -and ([int]$PriorState.WebServerPort -ne [int]$port)) {
            $priorPort = [int]$PriorState.WebServerPort
        }

        if ($ReturnTask) {
            $cleanupLine = ""
            $details     = "Allows the web server to run without admin rights.`nURL  : $url`nUser : Everyone (locale-independent SID S-1-1-0)"
            if ($priorPort) {
                $cleanupLine = "netsh http delete urlacl url=http://+:$priorPort/ | Out-Null`r`n"
                $details    += "`n(The previous reservation on port $priorPort will be removed first.)"
            }
            return @{
                Title        = "HTTP URL RESERVATION REQUIRED"
                Details      = $details
                ActionLabel  = "Register"
                Script       = $cleanupLine + "netsh http add urlacl url=$url sddl=`"D:(A;;GX;;;S-1-1-0)`" | Out-Null"
                VerifyScript = "[bool](netsh http show urlacl url=$url 2>&1 | Select-String -SimpleMatch '$url')"
            }
        } else {
            if ($priorPort) {
                try { netsh http delete urlacl url=("http://+:" + $priorPort + "/") 2>&1 | Out-Null } catch {}
            }
            Invoke-AsAdmin -ScriptBlock $script:urlAclBlock -Url $url
        }
    } catch {
        Write-Log ($msg.WebServerUrlAclFailed -f $_) -Level ERROR
    }
}


# Keep Windows awake (no sleep, no screensaver, no screen lock) while the app is running.
# Uses the official SetThreadExecutionState Win32 API via P/Invoke.
# Guarded: this file is dot-sourced again on every scripts_init reload, and a type
# cannot be redefined in the same process (S5-5).
if (-not ([System.Management.Automation.PSTypeName]'AwakeMode').Type) {
Add-Type -TypeDefinition @"
    using System;
    using System.Runtime.InteropServices;
    public class AwakeMode {
        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        public static extern uint SetThreadExecutionState(uint esFlags);
        public const uint ES_CONTINUOUS       = 0x80000000;
        public const uint ES_SYSTEM_REQUIRED  = 0x00000001;
        public const uint ES_DISPLAY_REQUIRED = 0x00000002;
    }
"@ -ErrorAction SilentlyContinue
}

function Set-AwakeMode {
    # Prevents sleep, screensaver and screen lock
    [AwakeMode]::SetThreadExecutionState(
        [AwakeMode]::ES_CONTINUOUS -bor
        [AwakeMode]::ES_SYSTEM_REQUIRED -bor
        [AwakeMode]::ES_DISPLAY_REQUIRED
    ) | Out-Null
    Write-Log $msg.AwakeModeActivated -Level DEBUG
}

function Reset-AwakeMode {
    # Restores normal Windows sleep/lock behaviour
    [AwakeMode]::SetThreadExecutionState([AwakeMode]::ES_CONTINUOUS) | Out-Null
    Write-Log $msg.AwakeModeDeactivated -Level DEBUG
}

function Invoke-HostShutdown {
    # Schedules an OS-level shutdown (or, with -Restart, a reboot) of the physical PC running
    # VR HEADSET MANAGER. Non-blocking: only queues shutdown.exe's own countdown. Callers should
    # also run Invoke-AppShutdown so the app tears down its services well before the delay elapses.
    # Example: Invoke-HostShutdown -DelaySec 30 -Restart
    param([int]$DelaySec = 30, [switch]$Restart)
    if ($Restart) {
        Write-Log ($msg.Power.HostRestartScheduled -f $DelaySec) -Level WARNING
        & shutdown.exe /r /t $DelaySec /c "VR HEADSET MANAGER: host restart requested by operator"
    } else {
        Write-Log ($msg.HostShutdownScheduled -f $DelaySec) -Level WARNING
        & shutdown.exe /s /t $DelaySec /c "VR HEADSET MANAGER: host shutdown requested by operator"
    }
}


function Register-WindowsDefenderExclusion {
    param(
        [string]$ExclusionPath = $global:ScriptPath,
        # Pass $priorState from Initialize-ComputerSetup to skip live check when
        # fw_state.json already records that the exclusion was confirmed for this path.
        $PriorState = $null,
        [switch]$ReturnTask
    )
    try {
        # If fw_state.json records ANY prior DefenderExclusionPath, the operator has
        # already been prompted at least once - never re-prompt for Defender exclusion.
        # We deliberately do NOT compare paths here: a mismatch can mean (a) the persisted
        # value was corrupted by an old encoding bug, or (b) the app folder was moved.
        # Re-prompting on move would also be wrong - per product rule, ask once ever.
        # The caller (Initialize-ComputerSetup) heals the persisted value by overwriting
        # with the current $global:ScriptPath when this sentinel returns.
        if ($PriorState -and $PriorState.DefenderExclusionPath) {
            Write-Log $msg.DefenderExclusionSkipped -Level DEBUG
            return @{ AlreadyApplied = $true }
        }
        # The setup wizard runs this BEFORE the database is open, so its answer cannot be stored in
        # fw_state: it leaves data\defender_asked.flag instead. Asked once ever, whatever the answer
        # (also when the elevated Add-MpPreference was refused, e.g. by tamper protection).
        if (Test-Path -LiteralPath (Join-Path $global:ScriptPath 'data\defender_asked.flag')) {
            Write-Log $msg.DefenderExclusionSkipped -Level DEBUG
            return @{ AlreadyApplied = $true }
        }
        $mpStatus = Get-MpComputerStatus -ErrorAction SilentlyContinue
        if (-not ($mpStatus -and $mpStatus.AntivirusEnabled -and $mpStatus.RealTimeProtectionEnabled)) {
            Write-Log $msg.DefenderExclusionSkipped -Level DEBUG
            return $null
        }
        $mpPref = Get-MpPreference -ErrorAction SilentlyContinue
        $normalizedPath = $ExclusionPath.TrimEnd('\')
        # Also resolve UNC equivalent for mapped network drives: Defender may store
        # \\server\share\... even when we passed L:\... to Add-MpPreference.
        $uncPath = $null
        if ($ExclusionPath -match '^[A-Za-z]:') {
            $drv = Get-PSDrive ($ExclusionPath.Substring(0, 1)) -ErrorAction SilentlyContinue
            if ($drv -and $drv.DisplayRoot -match '^\\\\') {
                $uncPath = ($drv.DisplayRoot.TrimEnd('\') + $ExclusionPath.Substring(2)).TrimEnd('\')
            }
        }
        $alreadyExcluded = $mpPref -and ($mpPref.ExclusionPath | Where-Object {
            $p = $_.TrimEnd('\')
            $p -ieq $normalizedPath -or ($uncPath -and $p -ieq $uncPath)
        })
        if ($alreadyExcluded) {
            Write-Log $msg.DefenderExclusionSkipped -Level DEBUG
            # Sentinel: live check confirmed the exclusion exists. Initialize-ComputerSetup
            # persists this into fw_state.json so the next run's PriorState short-circuit
            # fires and we never hit the brittle path-normalization comparison again.
            return @{ AlreadyApplied = $true }
        }
        Write-Log ($msg.DefenderExclusionPending -f $ExclusionPath) -Level INFO
        $title       = "WINDOWS DEFENDER EXCLUSION"
        $details     = "Windows Defender real-time scanning may cause high CPU usage`nwhile scrcpy, ffmpeg and ADB processes are running.`n`nExcluding the application folder is strongly recommended.`n`nFolder : $ExclusionPath"
        $actionLabel = "Add exclusion for this folder"
        $pathEsc     = $ExclusionPath -replace "'", "''"
        if ($ReturnTask) {
            return @{
                Title        = $title
                Details      = $details
                ActionLabel  = $actionLabel
                Script       = "Add-MpPreference -ExclusionPath '$pathEsc' -ErrorAction SilentlyContinue"
                VerifyScript = "[bool]((Get-MpPreference -ErrorAction SilentlyContinue).ExclusionPath | Where-Object { `$_.TrimEnd('\') -ieq '$pathEsc'.TrimEnd('\') })"
            }
        } else {
            Invoke-AsAdmin -ScriptBlock { param($P) Add-MpPreference -ExclusionPath $P -ErrorAction SilentlyContinue } -P $ExclusionPath
        }
    } catch {
        Write-Log ("Register-WindowsDefenderExclusion: {0}" -f $_.Exception.Message) -Level DEBUG
        return $null
    }
}


function Initialize-ComputerSetup {
    <#
    .SYNOPSIS
    Runs all computer-level setup tasks required for the program to operate.
    Called once at startup from scripts_init.ps1.
    #>

    # Guard: scripts_init.ps1 is dot-sourced on every module reload. Only run setup
    # tasks once per PowerShell process to avoid duplicate firewall prompts and UAC windows.
    if ($global:ComputerSetupDone) { return }
    $global:ComputerSetupDone = $true

    # The NetSecurity cmdlets (Get-NetFirewallPortFilter on a full check) write progress records;
    # the console host leaves that progress box painted over the cockpit banner. Function scope only.
    $ProgressPreference = 'SilentlyContinue'


    # Load the persisted state from the previous successful run so per-rule
    # drift detection (port changed, program path changed) can also clean up
    # the previously-applied entries instead of leaking them.
    $priorState = Get-FwState

    # Collect all pending firewall/ACL tasks, then open a single admin console for all of them.
    $pendingTasks = @()

    # Fast path: every per-rule firewall query below re-enumerates all the firewall rules
    # (about 0.6 s each plus filter lookups; 12-18 s in total), yet on a restart nothing
    # has changed. Test-FwFastPath skips them when the stored fw_state matches the current
    # inputs and one enumeration shows the rules still present. Any drift runs the full
    # path below, unchanged. The URL ACL, Defender and mDNS client checks always run
    # (each is cheap or already short-circuits on the stored state).
    $hostExe  = Get-PowerShellHostPath
    $fastPath = Test-FwFastPath -PriorState $priorState -HostExe $hostExe
    $fwFast   = [bool]$fastPath.Eligible

    if ($fwFast) {
        Write-Log ("Firewall setup: fast path ({0})" -f $fastPath.Reason) -Level DEBUG
        # Still advisory, still cheap now (bulk join): a BLOCK rule can appear at any time.
        Write-HostExeBlockRuleWarning -HostExe $hostExe
    } else {
        Write-Log ("Firewall setup: full check ({0})" -f $fastPath.Reason) -Level DEBUG
        $adbTask = Unblock-ADBFirewallRule -AdbPath $global:adbPath -ReturnTask
        if ($adbTask -is [hashtable]) {
            $pendingTasks += $adbTask
        } elseif ($adbTask -eq $false) {
            Write-Log $msg.FirewallConfigSkipped -Level WARNING
        }

        if (Test-MediaMtxFirewallCurrent) {
            Write-Log $msg.MediaMtxFirewallRuleExists -Level DEBUG
        } else {
            $mtxTask = Unblock-MediaMtxFirewallRule -ReturnTask
            if ($mtxTask -is [hashtable]) { $pendingTasks += $mtxTask }
        }

        $wsTask = Unblock-WebServerFirewallRule -ReturnTask
        if ($wsTask -is [hashtable]) { $pendingTasks += $wsTask }

        $talkTask = Unblock-TalkHttpsFirewallRule
        if ($talkTask -is [hashtable]) { $pendingTasks += $talkTask }

        # Must be part of THIS batch, not left to Windows: Invoke-CompanionDiscovery
        # binds UDP 5556 from the VRMonitor slow path seconds after startup, and with
        # no matching program rule Windows raises its own notification - whose Cancel
        # writes a lasting BLOCK rule for the PowerShell host.
        $companionTask = Unblock-CompanionDiscoveryFirewallRule -ReturnTask
        if ($companionTask -is [hashtable]) { $pendingTasks += $companionTask }

        if ($global:MdnsResponder_enabled) {
            if (Test-MdnsFirewallCurrent) {
                Write-Log $msg.MdnsFirewallRuleExists -Level DEBUG
            } else {
                $mdnsTask = Unblock-MdnsFirewallRule -ReturnTask
                if ($mdnsTask -is [hashtable]) { $pendingTasks += $mdnsTask }
            }
        }
    }

    if ($global:MdnsResponder_enabled) {
        $mdnsClientTask = Enable-WindowsMdnsClient -ReturnTask
        if ($mdnsClientTask -is [hashtable]) { $pendingTasks += $mdnsClientTask }
    }

    $aclTask = Register-WebServerUrlAcl -ReturnTask -PriorState $priorState
    if ($aclTask -is [hashtable]) { $pendingTasks += $aclTask }

    $defenderTask = Register-WindowsDefenderExclusion -ReturnTask -PriorState $priorState
    # Only append actual tasks (with a Script payload). The AlreadyApplied sentinel is a
    # hashtable too but carries no Script - it just signals the live check found the exclusion.
    if ($defenderTask -is [hashtable] -and $defenderTask.Script) { $pendingTasks += $defenderTask }

    # Open one admin console for all pending tasks (zero UAC prompts if nothing to do)
    $unconfirmed = @()
    $setupNotDone = $false
    if ($pendingTasks.Count -gt 0) {
        $setupResults = Invoke-BatchAsAdmin -Tasks $pendingTasks
        $unconfirmed  = @($setupResults | Where-Object { $_.Approved -and $_.Verified -eq $false })
        # A declined or errored task leaves its rule missing: do not mark the setup verified.
        $setupNotDone = (@($setupResults | Where-Object { -not $_.Approved -or $_.Error }).Count -gt 0)
        if ($unconfirmed.Count -gt 0) {
            Write-Log ($msg.FirewallSetupIncomplete -f (($unconfirmed | ForEach-Object { $_.Title }) -join ', ')) -Level WARNING
        }
    }

    # Persist Defender exclusion state. We record the path the moment the task was
    # generated (not after the batch) to avoid a race where Get-MpPreference does
    # not reflect the new exclusion immediately after the elevated process exits.
    # The user has been shown the recommendation; we do not re-prompt on restarts.
    # Always persist the CURRENT $global:ScriptPath when we have any indication the
    # exclusion has been applied (prior state recorded it, or this run presented/confirmed
    # the task). Never carry the prior raw string forward - it may be mojibake from the
    # old UTF-8 encoding bug, and the operator should not be re-prompted to heal it.
    if ($defenderTask -is [hashtable] -and $defenderTask.Script) {
        # The operator has now been shown the Defender box: never ask again (see the flag check in
        # Register-WindowsDefenderExclusion).
        try {
            $askedDir = Join-Path $global:ScriptPath 'data'
            if (-not (Test-Path -LiteralPath $askedDir)) { New-Item -ItemType Directory -Path $askedDir -Force | Out-Null }
            [System.IO.File]::WriteAllText((Join-Path $askedDir 'defender_asked.flag'), [datetime]::UtcNow.ToString('o'), [System.Text.UTF8Encoding]::new($false))
        } catch { }
    }
    $defenderApplied = ($priorState -and $priorState.DefenderExclusionPath) -or
                       ($defenderTask -is [hashtable] -and ($defenderTask.Script -or $defenderTask.AlreadyApplied))
    $defenderExclusionPath = if ($defenderApplied) { $global:ScriptPath } else { $null }

    # Persist what we just (re)applied so the next run can detect drift.
    # Written even when no tasks ran - the values still describe the live OS state.
    # FwVerifiedAt = when the firewall rules were last checked in FULL: kept from the
    # prior state on the fast path (so the periodic full pass still comes due), now
    # after a full pass, and cleared when the operator left a task unconfirmed so the
    # next start runs the full path again.
    $fwState = Get-FwStateInputs -HostExe $hostExe
    $fwState.DefenderExclusionPath = $defenderExclusionPath
    $fwState.FwVerifiedAt = if ($fwFast) { $priorState.FwVerifiedAt }
                            elseif ($unconfirmed.Count -gt 0 -or $setupNotDone) { $null }
                            else { [datetime]::UtcNow.ToString('o') }
    Set-FwState -State $fwState


    # Keep the PC awake for the duration of the session
    Set-AwakeMode
}


# ---------------------------------------------------------------------------
# Desktop / Windows-startup shortcuts
# One implementation shared by the first-run wizard (welcome.ps1), the web config page
# (/api/shortcuts) and the console Config menu (Show-SubMenu-Shortcuts).
# ---------------------------------------------------------------------------

function Get-AppShortcutFolder {
    <#
    .SYNOPSIS
        Folder that holds the shortcut of a location: the user's Desktop, or the user's Startup folder
        (programs there start at Windows logon). $null when Windows cannot give it.
    .EXAMPLE
        Get-AppShortcutFolder -Location Startup
        Get-AppShortcutFolder -Location Startup -Scope Common   # C:\ProgramData\...\Startup (all users)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Desktop', 'Startup')][string]$Location,
        [ValidateSet('User', 'Common')][string]$Scope = 'User'
    )
    try {
        $special = $Location
        if ($Scope -eq 'Common') {
            if ($Location -ne 'Startup') { return $null }
            $special = 'CommonStartup'
        }
        $f = [Environment]::GetFolderPath($special)
        if ([string]::IsNullOrWhiteSpace($f)) { return $null }
        return $f
    } catch { return $null }
}

function Test-AppShortcutFolderWritable {
    <#
    .SYNOPSIS
        $true when a file can really be created and deleted in -Folder (real probe, ACLs included);
        $false otherwise. Never throws.
    .EXAMPLE
        Test-AppShortcutFolderWritable -Folder (Get-AppShortcutFolder -Location Startup -Scope Common)
    #>
    [CmdletBinding()]
    param([string]$Folder)
    try {
        if ([string]::IsNullOrWhiteSpace($Folder) -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return $false }
        $probe = Join-Path $Folder ('.vrhm_write_probe_{0}.tmp' -f ([guid]::NewGuid().ToString('N')))
        [System.IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch { return $false }
}

function Get-VrhmStartupShortcuts {
    <#
    .SYNOPSIS
        Every VRHM boot shortcut of the user Startup AND the all-users Startup folder, whatever install
        or version it points to: "VR Headset Manager v*.lnk" (any target) plus any .lnk whose target
        file name starts with START_VR_HEADSET_MANAGER. Returns @(@{Path;Target;Scope}); never throws.
    .EXAMPLE
        @(Get-VrhmStartupShortcuts) | ForEach-Object { $_.Path }
    #>
    [CmdletBinding()]
    param()
    $found = @()
    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($scope in @('User', 'Common')) {
            $folder = Get-AppShortcutFolder -Location Startup -Scope $scope
            if (-not $folder -or -not (Test-Path -LiteralPath $folder -PathType Container)) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $folder -Filter '*.lnk' -File -ErrorAction SilentlyContinue)) {
                try {
                    $t = ''
                    try { $t = [string]$shell.CreateShortcut($f.FullName).TargetPath } catch { }
                    $leaf = ''
                    if ($t) { $leaf = [System.IO.Path]::GetFileName($t) }
                    if ($f.Name -like 'VR Headset Manager v*.lnk' -or $leaf -like 'START_VR_HEADSET_MANAGER*') {
                        $found += @{ Path = $f.FullName; Target = $t; Scope = $scope }
                    }
                } catch { }
            }
        }
    } catch { }
    return $found
}

function Get-AppShortcutFiles {
    <#
    .SYNOPSIS
        The "VR Headset Manager v*.lnk" files of a location that start THIS install (target or start
        folder under -Root). Returns @(@{Path;Target}); never throws.
    .EXAMPLE
        @(Get-AppShortcutFiles -Location Desktop)
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('Desktop', 'Startup')][string]$Location, [string]$Root = $global:ScriptPath)
    $found = @()
    try {
        if (-not $Root) { return @() }
        $rootNorm = $Root.TrimEnd('\')
        $shell = New-Object -ComObject WScript.Shell
        # Startup: the user folder AND the all-users folder (the shortcut lives in either).
        $folders = @(Get-AppShortcutFolder -Location $Location)
        if ($Location -eq 'Startup') { $folders += Get-AppShortcutFolder -Location Startup -Scope Common }
        foreach ($folder in $folders) {
            if (-not $folder -or -not (Test-Path -LiteralPath $folder -PathType Container)) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $folder -Filter 'VR Headset Manager v*.lnk' -File -ErrorAction SilentlyContinue)) {
                try {
                    $s = $shell.CreateShortcut($f.FullName)
                    $t = [string]$s.TargetPath; $w = [string]$s.WorkingDirectory
                    if ($t.StartsWith($rootNorm + '\', [StringComparison]::OrdinalIgnoreCase) -or $w.TrimEnd('\') -ieq $rootNorm) {
                        $found += @{ Path = $f.FullName; Target = $t }
                    }
                } catch { }
            }
        }
    } catch { }
    return $found
}

function Get-AppShortcutState {
    <#
    .SYNOPSIS
        @{Desktop;Startup} booleans: whether a shortcut of this install exists in each location.
    .EXAMPLE
        (Get-AppShortcutState).Startup
    #>
    [CmdletBinding()]
    param([string]$Root = $global:ScriptPath)
    return @{
        Desktop = (@(Get-AppShortcutFiles -Location Desktop -Root $Root).Count -gt 0)
        Startup = (@(Get-AppShortcutFiles -Location Startup -Root $Root).Count -gt 0)
    }
}

function New-AppShortcut {
    <#
    .SYNOPSIS
        Creates "VR Headset Manager v<version>.lnk" in the Desktop or Startup folder of the current user
        (no admin needed). The version is the content of version.txt without a leading V. Older
        "VR Headset Manager v*.lnk" of this install in that folder are removed first, so an update
        does not leave a stale-named duplicate. Target is START_VR_HEADSET_MANAGER.exe (the .cmd in
        sources\ when the exe is missing). Returns @{Ok;Path;Error}; never throws.
    .EXAMPLE
        $r = New-AppShortcut -Location Startup; if (-not $r.Ok) { $r.Error }
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('Desktop', 'Startup')][string]$Location, [string]$Root = $global:ScriptPath)
    try {
        $scope = 'User'
        $folder = Get-AppShortcutFolder -Location $Location
        if ($Location -eq 'Startup') {
            # All-users Startup when this process can write there, else the user's own Startup folder.
            $common = Get-AppShortcutFolder -Location Startup -Scope Common
            if ($common -and (Test-AppShortcutFolderWritable -Folder $common)) {
                $folder = $common; $scope = 'Common'
            } else {
                Write-Log "All-users Startup folder is not writable (not elevated?) - using the user Startup folder." -Level INFO
            }
        }
        if (-not $folder) { return @{ Ok = $false; Path = ''; Error = "Windows folder '$Location' not found." } }
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }

        $target = Join-Path $Root 'START_VR_HEADSET_MANAGER.exe'
        if (-not (Test-Path -LiteralPath $target)) { $target = Join-Path $Root 'sources\START_VR_HEADSET_MANAGER.cmd' }
        if (-not (Test-Path -LiteralPath $target)) { return @{ Ok = $false; Path = ''; Error = 'START_VR_HEADSET_MANAGER launcher not found.' } }

        $version = 'unknown'
        $vf = Join-Path $Root 'version.txt'
        if (Test-Path -LiteralPath $vf) {
            $v = (Get-Content -LiteralPath $vf -Raw -Encoding UTF8).Trim() -replace '^[vV]', ''
            if ($v) { $version = $v }
        }
        $safeVersion = ($version -replace '[\/:*?"<>|]', '_')
        $lnkPath = Join-Path $folder ("VR Headset Manager v{0}.lnk" -f $safeVersion)

        $removed = 0
        $olds = @(Get-AppShortcutFiles -Location $Location -Root $Root)
        if ($Location -eq 'Startup') {
            # Any other VRHM boot shortcut (other install or version) in either Startup folder goes too.
            $olds += @(Get-VrhmStartupShortcuts)
        }
        foreach ($old in $olds) {
            if (-not (Test-Path -LiteralPath $old.Path)) { continue }
            Remove-Item -LiteralPath $old.Path -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $old.Path) {
                Write-Log "Could not remove startup shortcut '$($old.Path)' (access denied?)." -Level WARNING
            } else {
                $removed++
                if ($Location -eq 'Startup') { Write-Log "Removed previous startup shortcut '$($old.Path)'." -Level INFO }
            }
        }

        $shell = New-Object -ComObject WScript.Shell
        $s = $shell.CreateShortcut($lnkPath)
        $s.TargetPath       = $target
        $s.WorkingDirectory = $Root
        $s.IconLocation     = $target + ',0'
        $s.Description      = 'VR Headset Manager'
        $s.Save()
        if (-not (Test-Path -LiteralPath $lnkPath)) { return @{ Ok = $false; Path = $lnkPath; Error = 'The shortcut file was not created.' } }
        return @{ Ok = $true; Path = $lnkPath; Error = ''; Scope = $scope; Removed = $removed }
    } catch {
        return @{ Ok = $false; Path = ''; Error = $_.Exception.Message }
    }
}

function Remove-AppShortcut {
    <#
    .SYNOPSIS
        Deletes the shortcut(s) of this install from the Desktop or Startup folder. Returns
        @{Ok;Removed;Error} (Removed = number of files deleted, 0 is not an error); never throws.
    .EXAMPLE
        Remove-AppShortcut -Location Startup
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('Desktop', 'Startup')][string]$Location, [string]$Root = $global:ScriptPath)
    $removed = 0
    try {
        foreach ($f in @(Get-AppShortcutFiles -Location $Location -Root $Root)) {
            Remove-Item -LiteralPath $f.Path -Force -ErrorAction Stop
            $removed++
        }
        return @{ Ok = $true; Removed = $removed; Error = '' }
    } catch {
        return @{ Ok = $false; Removed = $removed; Error = $_.Exception.Message }
    }
}
