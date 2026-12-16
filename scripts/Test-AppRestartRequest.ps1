# Checks that a restart asked by the web server always reaches the console input loop: normal case,
# console paused by a text selection, and the typed "00" fallback on any keyboard layout. Opens a
# small console window of its own for about 40 s; never touches a running application.
# Usage: powershell -File scripts\Test-AppRestartRequest.ps1
param([string]$Role = 'launcher', [string]$Work = '')
$root = Split-Path -Parent $PSScriptRoot
function Get-FunctionText { param([string]$File, [string]$Name)
    $t = $null; $e = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $File), [ref]$t, [ref]$e)
    return $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true).Extent.Text
}

if ($Role -eq 'launcher') {
    # The driver detaches from its console, so it runs in a hidden process of its own.
    $Work = Join-Path $env:TEMP ('vrhm_restart_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $Work 'data') -Force | Out-Null
    try {
        $p = Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Role driver -Work "{1}"' -f $PSCommandPath, $Work) -WindowStyle Hidden -PassThru
        if (-not $p.WaitForExit(80000)) { $p.Kill() }
        $out = @(Get-Content -LiteralPath (Join-Path $Work 'result.txt') -Encoding UTF8 -ErrorAction SilentlyContinue)
    } finally { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
    $out
    if ($out.Count -ne 5 -or @($out | Where-Object { $_ -notmatch '^\[PASS\]' }).Count) { 'FAILED'; exit 1 }
    'All passed'
    exit 0
}

$global:ScriptPath = $Work
$childLog = Join-Path $Work 'child.log'
foreach ($f in 'Set-AppCommandRequest', 'Test-AppCommandPending', 'Get-AppCommandRequest', 'Write-RestartTrace') { . ([scriptblock]::Create((Get-FunctionText 'modules\utils.ps1' $f))) }

if ($Role -eq 'child') {
    # Stands for main.ps1: the real input loop in a try/finally that marks a closed application.
    $global:Console_live_refresh_sec = 1
    function Get-UiWidth { 80 }
    function Write-CockpitDynamic { param([int]$Width, [switch]$Pad) 1..6 | ForEach-Object { Write-Host ('live line {0} {1}   ' -f $_, (Get-Date -Format 'ss.fff')) }; 6 }
    function Invoke-VRMonitorSupervision { }
    . ([scriptblock]::Create((Get-FunctionText 'modules\console_manager.ps1' 'Read-CockpitInput')))
    [IO.File]::WriteAllText($childLog, "$PID`r`n")
    $state = @{ Top = 0; Width = 80; Lines = 6 }
    try {
        while ($true) {
            Clear-Host; [void](Write-CockpitDynamic -Width 80)
            $in = Read-CockpitInput -State $state
            if ($in.Kind -eq 'Line') { [IO.File]::AppendAllText($childLog, "line=$($in.Value)`r`n") }
        }
    } finally { [IO.File]::AppendAllText($childLog, "closed`r`n") }
    return
}

# Driver: stands for the web server.
$web = [IO.File]::ReadAllText((Join-Path $root 'modules\Pode_WebServer\web_server.ps1'))
$i = $web.IndexOf("Add-Type -TypeDefinition @'"); $i = $web.IndexOf("`n", $i) + 1
Add-Type -TypeDefinition $web.Substring($i, $web.IndexOf("`n'@", $i) - $i)
. ([scriptblock]::Create((Get-FunctionText 'modules\Pode_WebServer\routes\routes_system.ps1' 'Send-AppCommandToMain')))
$script:out = New-Object System.Collections.Generic.List[string]
function Add-Case { param([string]$Name, [bool]$Ok) $script:out.Add($(if ($Ok) { "[PASS] $Name" } else { "[FAIL] $Name" })) }
function Get-ChildLines { return @(Get-Content -LiteralPath $childLog -ErrorAction SilentlyContinue | Select-Object -Skip 1) }
$childPid = 0
try {
    $null = Start-Process conhost.exe -ArgumentList ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -Role child -Work "{1}"' -f $PSCommandPath, $Work)
    for ($n = 0; $n -lt 100 -and -not (Test-Path -LiteralPath $childLog); $n++) { Start-Sleep -Milliseconds 200 }
    Start-Sleep -Seconds 3
    $childPid = [uint32]@(Get-Content -LiteralPath $childLog)[0]

    $sent = Send-AppCommandToMain -Command restart -MainPid $childPid -InjectText '00'
    Start-Sleep -Seconds 1
    Add-Case 'normal: the request file is read' ($sent -and (Get-ChildLines) -contains 'line=00')

    [void][VrmConsoleInput]::FreeConsole(); [void][VrmConsoleInput]::AttachConsole($childPid)
    $hWnd = [VrmConsoleInput]::GetConsoleWindow(); [void][VrmConsoleInput]::FreeConsole()
    $before = @(Get-ChildLines).Count
    [void][VrmConsoleInput]::PostMessage($hWnd, 0x0112, [IntPtr]0xFFF5, [IntPtr]::Zero)   # Select all
    Start-Sleep -Seconds 3
    $sent = Send-AppCommandToMain -Command restart -MainPid $childPid -InjectText '00'
    Start-Sleep -Seconds 1
    $new = @(Get-ChildLines | Select-Object -Skip $before)
    $trace = [IO.File]::ReadAllText((Join-Path $Work 'data\restart_trace.log'))
    Add-Case 'paused by a text selection: the selection is ended' ($trace.Contains('selection ended'))
    Add-Case 'paused by a text selection: restart read once, nothing typed' ($sent -and $new.Count -eq 1 -and $new[0] -eq 'line=00' -and -not $trace.Contains('injecting'))

    $before = @(Get-ChildLines).Count
    [void][VrmConsoleInput]::InjectKeys($childPid, '00', $true)
    Start-Sleep -Seconds 1
    $new = @(Get-ChildLines | Select-Object -Skip $before)
    Add-Case 'typed fallback: 00 arrives as 00 on this keyboard layout' ($new.Count -eq 1 -and $new[0] -eq 'line=00')
    [void][VrmConsoleInput]::InjectKey($childPid, [char]'0', 0x130)
    Start-Sleep -Seconds 1
    Add-Case 'a malformed key does not close the application' ((Get-ChildLines) -notcontains 'closed' -and [bool](Get-Process -Id $childPid -ErrorAction SilentlyContinue))
} catch { $script:out.Add('[FAIL] ' + $_.Exception.Message) }
finally {
    if ($childPid) { Stop-Process -Id $childPid -Force -ErrorAction SilentlyContinue }
    [IO.File]::WriteAllLines((Join-Path $Work 'result.txt'), $script:out)
}
