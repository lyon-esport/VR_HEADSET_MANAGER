<#
.SYNOPSIS
    Tests of the blocking-firewall-rule detection (modules\computer_setup.ps1, section
    "Blocking firewall rules") and of its web / console wiring.

.DESCRIPTION
    Never reads or changes the real firewall: Read-FirewallInboundBlockRaw, Remove-NetFirewallRule
    and Test-IsElevatedAdmin are replaced by in-memory fakes.
    - Path normalisation: accents (the install path of the field PCs contains 'e acute'), case,
      composed/decomposed Unicode, trailing backslash, quotes, environment variables, 'Any'.
    - Port specs ('8554', '8000-9000', '80,443', 'Any') and protocol matching.
    - Select-VrhmFirewallBlock over fake rows: binary under the install root, exact configured
      binary outside the root, host exe, another copy (excluded, or listed with
      -IncludeOtherInstalls and InThisInstall = false), sibling folder with the same prefix,
      port rules (right / wrong protocol, ranges), a rule scoped to an unrelated program, a
      block-everything rule, an unrelated program.
    - Get-VrhmFirewallTargets reads the ports from the configuration (changed port, MediaMTX off).
    - Cache: one read for two calls, -Force, expiry, -CacheOnly, a failure is cached too.
    - Removal: not elevated touches nothing and returns the command; elevated removes only the
      detected rules, -Name narrows, an unknown name is skipped, a failing rule is reported, the
      cache is dropped.
    - Static checks: the two routes (table, slow lane, handlers, 409, finally/Close-HttpResponse,
      no elevation in the route), the topbar banner, the console entry, translation keys in both
      languages, no raw firewall write outside the removal functions.
    Prints PASS/FAIL per case; exit 1 when any case fails.

.EXAMPLE
    powershell.exe -NoProfile -File "<repo>\scripts\Test-FirewallBlocks.ps1"
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'modules\computer_setup.ps1')

$script:fails = 0
$script:count = 0
function Assert-Case([string]$Name, [bool]$Condition, [string]$Detail = '') {
    $script:count++
    if ($Condition) { Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fails++; Write-Host ("[FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

# ------------------------------------------------------------------ fakes
function Write-Log { param($Message, $Level) }
$script:rawCalls = 0
$script:rawResult = @{ Ok = $true; Rows = @(); Error = '' }
function Read-FirewallInboundBlockRaw { $script:rawCalls++; return $script:rawResult }
$script:elevated = $false
function Test-IsElevatedAdmin { return $script:elevated }
$script:removeCalls = New-Object System.Collections.Generic.List[string]
$script:removeFailName = ''
$script:removeNamePatternUsed = $false
function Get-NetFirewallRule {
    param($Direction, $Action, $Enabled, $ErrorAction)
    return @($script:rawResult.Rows | ForEach-Object { [PSCustomObject]@{ Name = $_.Name } })
}
function Remove-NetFirewallRule {
    param($InputObject, [string]$Name, $ErrorAction)
    if ($PSBoundParameters.ContainsKey('Name')) { $script:removeNamePatternUsed = $true; throw 'forbidden: -Name pattern' }
    if ([string]$InputObject.Name -eq $script:removeFailName) { throw 'Access denied (fake)' }
    $script:removeCalls.Add([string]$InputObject.Name)
}
$script:batchMode = 'ok'
function Invoke-BatchAsAdmin { param($Tasks) if ($script:batchMode -eq 'throw') { throw 'The operation was canceled by the user (fake UAC)' } return @() }
$script:fakeUnc = @{}
function Get-FirewallDriveProviderName { param([string]$DriveLetter) if ($script:fakeUnc.ContainsKey($DriveLetter)) { return $script:fakeUnc[$DriveLetter] } return '' }

$quote2019 = [string][char]0x2019
# E acute built from its code point so this file stays ASCII.
$e = [string][char]0x00E9
$eUpper = [string][char]0x00C9
$combining = [string][char]0x0301
$install = 'L:\Drive partag' + $e + 's\04 Equipe Technique\20 VR\VR_HEADSET_MANAGER\DEV_VERSION\VR_HEADSET_MANAGER'
$installRule = 'l:\drive partag' + $e + 's\04 equipe technique\20 vr\vr_headset_manager\dev_version\vr_headset_manager'

function New-Row([string]$Name, [string]$Program, [string]$Proto = 'TCP', [string]$Port = 'Any', [string]$Profile = 'Private, Public', [string]$Display = '') {
    return [PSCustomObject]@{ Name = $Name; DisplayName = $(if ($Display) { $Display } elseif ($Program) { Split-Path -Leaf $Program } else { $Name }); Program = $Program; Protocol = $Proto; LocalPort = $Port; Profile = $Profile }
}

# ------------------------------------------------------------------ path normalisation
Assert-Case 'path key: lower case + accent kept' ((ConvertTo-FirewallPathKey -Path ('C:\Users\' + $eUpper + 'ric\X.EXE')) -ceq ('c:\users\' + $e + 'ric\x.exe'))
Assert-Case 'path key: install path equals the lower-cased rule path' ((ConvertTo-FirewallPathKey -Path $install) -ceq (ConvertTo-FirewallPathKey -Path $installRule))
Assert-Case 'path key: decomposed accent (e + combining acute) equals composed' ((ConvertTo-FirewallPathKey -Path ('C:\partag' + 'e' + $combining + 's\a.exe')) -ceq (ConvertTo-FirewallPathKey -Path ('C:\partag' + $e + 's\a.exe')))
Assert-Case 'path key: trailing backslash dropped' ((ConvertTo-FirewallPathKey -Path 'C:\Tools\') -ceq 'c:\tools')
Assert-Case 'path key: quotes and spaces dropped' ((ConvertTo-FirewallPathKey -Path '  "C:\Tools\a.exe" ') -ceq 'c:\tools\a.exe')
Assert-Case "path key: 'Any' and blank are empty" (((ConvertTo-FirewallPathKey -Path 'Any') -eq '') -and ((ConvertTo-FirewallPathKey -Path '') -eq '') -and ((ConvertTo-FirewallPathKey -Path $null) -eq ''))
Assert-Case 'path key: environment variable expanded' ((ConvertTo-FirewallPathKey -Path '%SystemRoot%\System32\x.exe') -ceq ($env:SystemRoot.ToLowerInvariant() + '\system32\x.exe'))
Assert-Case 'path key: forward slashes become backslashes' ((ConvertTo-FirewallPathKey -Path 'C:/Tools/a.exe') -ceq 'c:\tools\a.exe')

# ------------------------------------------------------------------ port / protocol
Assert-Case 'port spec: single' (Test-FirewallPortSpecMatch -Spec '8554' -Port 8554)
Assert-Case 'port spec: other single' (-not (Test-FirewallPortSpecMatch -Spec '8555' -Port 8554))
Assert-Case 'port spec: range inside' (Test-FirewallPortSpecMatch -Spec '8000-9000' -Port 8554)
Assert-Case 'port spec: range edge' ((Test-FirewallPortSpecMatch -Spec '8000-9000' -Port 9000) -and (Test-FirewallPortSpecMatch -Spec '8000-9000' -Port 8000))
Assert-Case 'port spec: range outside' (-not (Test-FirewallPortSpecMatch -Spec '8000-9000' -Port 9001))
Assert-Case 'port spec: list' (Test-FirewallPortSpecMatch -Spec '80, 8554,443' -Port 8554)
Assert-Case "port spec: 'Any' blank and keywords never match" ((-not (Test-FirewallPortSpecMatch -Spec 'Any' -Port 80)) -and (-not (Test-FirewallPortSpecMatch -Spec '' -Port 80)) -and (-not (Test-FirewallPortSpecMatch -Spec 'RPC' -Port 80)))
Assert-Case 'protocol: Any covers both, name equal, number forms' ((Test-FirewallProtocolMatch -RuleProtocol 'Any' -Wanted 'UDP') -and (Test-FirewallProtocolMatch -RuleProtocol 'tcp' -Wanted 'TCP') -and (Test-FirewallProtocolMatch -RuleProtocol '17' -Wanted 'UDP') -and (-not (Test-FirewallProtocolMatch -RuleProtocol '6' -Wanted 'UDP')) -and (-not (Test-FirewallProtocolMatch -RuleProtocol 'UDP' -Wanted 'TCP')))

# ------------------------------------------------------------------ configuration -> targets
function Set-FakeConfig {
    $global:ScriptPath = $install
    $global:mediamtxFilePath = Join-Path $install 'sources\mediamtx\mediamtx_v1.20.1_windows_amd64\mediamtx.exe'
    $global:adbPath = 'D:\Tools\platform-tools\adb.exe'    # configured OUTSIDE the install root
    $global:scrcpyFilePath = Join-Path $install 'sources\scrcpy\scrcpy-win64-v4.1\scrcpy.exe'
    $global:ffmpegFilePath = Join-Path $install 'sources\ffmpeg\bin\ffmpeg.exe'
    $global:mediamtxEnabled = $true
    $global:mediamtxRtspPort = 8554; $global:mediamtxHlsPort = 8888; $global:mediamtxWebrtcPort = 8889; $global:mediamtxApiPort = 9997
    $global:WebServer_port = 8080
}
Set-FakeConfig
$targets = Get-VrhmFirewallTargets
$portNumbers = @($targets.Ports | ForEach-Object { $_.Port })
Assert-Case 'targets: ports come from the configuration' (($portNumbers -contains 8080) -and ($portNumbers -contains 8554) -and ($portNumbers -contains 8888) -and ($portNumbers -contains 8889) -and ($portNumbers -contains 9997) -and ($portNumbers -contains 5556))
Assert-Case 'targets: root is the normalised install root' ($targets.Root -ceq $installRule)
Assert-Case 'targets: configured adb outside the root is an exact path' ($targets.ExactPaths.ContainsKey('d:\tools\platform-tools\adb.exe'))
$global:mediamtxRtspPort = 18554; $global:WebServer_port = 9090
$t2 = Get-VrhmFirewallTargets
$p2 = @($t2.Ports | ForEach-Object { $_.Port })
Assert-Case 'targets: a changed port follows the configuration (nothing hard-coded)' (($p2 -contains 18554) -and ($p2 -contains 9090) -and (-not ($p2 -contains 8554)) -and (-not ($p2 -contains 8080)))
$global:mediamtxEnabled = $false
$p3 = @((Get-VrhmFirewallTargets).Ports | ForEach-Object { $_.Port })
Assert-Case 'targets: MediaMTX disabled drops its ports' ((-not ($p3 -contains 18554)) -and ($p3 -contains 9090))
Set-FakeConfig

# ------------------------------------------------------------------ matching
$mtxPath = 'l:\drive partag' + $e + 's\04 equipe technique\20 vr\vr_headset_manager\dev_version\vr_headset_manager\sources\mediamtx\mediamtx_v1.20.1_windows_amd64\mediamtx.exe'
$otherCopy = 'l:\drive partag' + $e + 's\04 equipe technique\20 vr\vr_headset_manager\stable_version\vr_headset_manager.v0test\vr_headset_manager\sources\mediamtx\mediamtx_v1.18.2_windows_amd64\mediamtx.exe'
$sibling = $installRule + '_backup\sources\mediamtx\mediamtx.exe'
$rows = @(
    (New-Row 'R-mtx-tcp' $mtxPath 'TCP')
    (New-Row 'R-mtx-udp' $mtxPath 'UDP')
    (New-Row 'R-adb-ext' 'D:\Tools\platform-tools\adb.exe')
    (New-Row 'R-anyprog-in-root' ($installRule + '\sources\tools\helper.exe'))
    (New-Row 'R-scrcpy-server' ($installRule + '\sources\scrcpy\scrcpy-server'))
    (New-Row 'R-other-copy' $otherCopy)
    (New-Row 'R-sibling-prefix' $sibling)
    (New-Row 'R-unrelated-prog' 'C:\Program Files\Adobe\armsvc.exe')
    (New-Row 'R-unrelated-prog-on-our-port' 'C:\Program Files\Other\x.exe' 'TCP' '8080')
    (New-Row 'R-web-port' '' 'TCP' '8080')
    (New-Row 'R-web-port-udp' '' 'UDP' '8080')
    (New-Row 'R-rtsp-udp' '' 'UDP' '8554')
    (New-Row 'R-range-covers-hls' '' 'TCP' '8800-8900')
    (New-Row 'R-companion-udp' '' 'UDP' '5556')
    (New-Row 'R-companion-tcp' '' 'TCP' '5556')
    (New-Row 'R-any-any' '' 'Any' 'Any')
    (New-Row 'R-other-port' '' 'TCP' '12345')
    (New-Row 'R-admin-adb' ($installRule + '\sources\scrcpy\scrcpy-win64-v4.1\adb.exe') 'TCP' 'Any' 'Public' 'Block adb (admin)')
    (New-Row 'UDP Query User{AAAA-1}popup' ($installRule + '\sources\tools\other.exe') 'UDP' 'Any' 'Private, Public' 'whatever')
    (New-Row ('R-curly' + $quote2019) ($installRule + '\sources\tools\curly.exe'))
)
$sel = @(Select-VrhmFirewallBlock -Rows $rows -Targets $targets)
$names = @($sel | ForEach-Object { $_.Name })
function Get-Sel([string]$n) { return @($sel | Where-Object { $_.Name -eq $n }) | Select-Object -First 1 }
Assert-Case 'match: mediamtx of this install (accented, lower-case rule) TCP and UDP' (($names -contains 'R-mtx-tcp') -and ($names -contains 'R-mtx-udp'))
Assert-Case 'match: binary row fields' ((Get-Sel 'R-mtx-tcp').Reason -eq 'binary' -and (Get-Sel 'R-mtx-tcp').InThisInstall -and (Get-Sel 'R-mtx-tcp').Role -eq 'mediamtx' -and (Get-Sel 'R-mtx-udp').Protocol -eq 'UDP' -and (Get-Sel 'R-mtx-tcp').Profile -eq 'Private, Public')
Assert-Case 'match: configured adb outside the root' ($names -contains 'R-adb-ext' -and (Get-Sel 'R-adb-ext').Role -eq 'adb')
Assert-Case 'match: any program under the install root' ($names -contains 'R-anyprog-in-root' -and (Get-Sel 'R-anyprog-in-root').Role -eq 'install')
Assert-Case 'match: scrcpy-server under the root' ($names -contains 'R-scrcpy-server' -and (Get-Sel 'R-scrcpy-server').Role -eq 'scrcpy')
Assert-Case 'other copy excluded by default' (-not ($names -contains 'R-other-copy'))
Assert-Case 'sibling folder sharing the root prefix is NOT this install' (-not ($names -contains 'R-sibling-prefix'))
Assert-Case 'unrelated program ignored' (-not ($names -contains 'R-unrelated-prog'))
Assert-Case 'rule scoped to an unrelated program is ignored even on our port' (-not ($names -contains 'R-unrelated-prog-on-our-port'))
Assert-Case 'port rule: web server port TCP' ($names -contains 'R-web-port' -and (Get-Sel 'R-web-port').Reason -eq 'port' -and (Get-Sel 'R-web-port').Role -eq 'web-port')
Assert-Case 'port rule: wrong protocol (web port is TCP only)' (-not ($names -contains 'R-web-port-udp'))
Assert-Case 'port rule: MediaMTX RTSP UDP' ($names -contains 'R-rtsp-udp' -and (Get-Sel 'R-rtsp-udp').Role -eq 'mediamtx-port')
Assert-Case 'port rule: range covering the HLS port' ($names -contains 'R-range-covers-hls')
Assert-Case 'port rule: companion discovery UDP' ($names -contains 'R-companion-udp' -and (Get-Sel 'R-companion-udp').Role -eq 'companion-port')
Assert-Case 'port rule: companion discovery wrong protocol' (-not ($names -contains 'R-companion-tcp'))
Assert-Case 'block-everything rule (Any/Any) ignored' (-not ($names -contains 'R-any-any'))
Assert-Case 'unrelated port ignored' (-not ($names -contains 'R-other-port'))
Assert-Case 'every default result is InThisInstall' (@($sel | Where-Object { -not $_.InThisInstall }).Count -eq 0)
$selAll = @(Select-VrhmFirewallBlock -Rows $rows -Targets $targets -IncludeOtherInstalls)
$oc = @($selAll | Where-Object { $_.Name -eq 'R-other-copy' }) | Select-Object -First 1
Assert-Case '-IncludeOtherInstalls lists the other copy with InThisInstall = false' ($oc -and (-not $oc.InThisInstall) -and $oc.Reason -eq 'binary')
$sib = @($selAll | Where-Object { $_.Name -eq 'R-sibling-prefix' }) | Select-Object -First 1
Assert-Case '-IncludeOtherInstalls: the sibling folder is an OTHER copy (InThisInstall false); unrelated programs stay out' ($sib -and (-not $sib.InThisInstall) -and (@($selAll | Where-Object { $_.Name -eq 'R-unrelated-prog' }).Count -eq 0))
Assert-Case 'result objects carry the documented fields' (($sel[0].PSObject.Properties.Name -join ',') -eq 'Name,DisplayName,Program,Protocol,LocalPort,Profile,Reason,InThisInstall,Role,Detail,Removable')
Assert-Case 'empty / null rows give an empty result' ((@(Select-VrhmFirewallBlock -Rows @() -Targets $targets).Count -eq 0) -and (@(Select-VrhmFirewallBlock -Rows @($null) -Targets $targets).Count -eq 0))

# host exe
$hostExe = Get-PowerShellHostPath
if ($hostExe) {
    $hr = @(Select-VrhmFirewallBlock -Rows @((New-Row 'R-host' $hostExe.ToLowerInvariant())) -Targets $targets)
    Assert-Case 'match: the PowerShell host running the app (rule path lower-cased)' ($hr.Count -eq 1 -and $hr[0].Role -eq 'host' -and $hr[0].InThisInstall)
}


# --- UNC alias of a mapped drive, installs on other drives
$script:fakeUnc = @{ 'L:' = '\\fileserver\vrhm' }
$script:FwDriveUncCache = @{}
$mapped = 'L:\Share\VRHM'
$tm = Get-VrhmFirewallTargets   # uses $install (L:\...)
Assert-Case 'unc: a mapped drive adds the UNC spelling of the install root' ((@($tm.Roots).Count -eq 2) -and (@($tm.Roots) -ccontains ('\\fileserver\vrhm\drive partag' + $e + 's\04 equipe technique\20 vr\vr_headset_manager\dev_version\vr_headset_manager')))
$global:ScriptPath = $mapped
$script:FwDriveUncCache = @{}
$tu = Get-VrhmFirewallTargets
$uncRow = New-Row 'R-unc' '\\FILESERVER\vrhm\share\vrhm\sources\mediamtx\mediamtx.exe'
$selUnc = @(Select-VrhmFirewallBlock -Rows @($uncRow) -Targets $tu)
Assert-Case 'unc: a rule written with the UNC spelling matches the install on the mapped drive' ($selUnc.Count -eq 1 -and $selUnc[0].InThisInstall -and $selUnc[0].Role -eq 'mediamtx')
Assert-Case 'unc: the drive lookup is cached per drive letter' ($script:FwDriveUncCache.ContainsKey('L:'))
$script:fakeUnc = @{}; $script:FwDriveUncCache = @{}
$tl = Get-VrhmFirewallTargets
Assert-Case 'unc: a local drive has no alias (one root)' (@($tl.Roots).Count -eq 1)
Set-FakeConfig
$script:FwDriveUncCache = @{}
# ------------------------------------------------------------------ groups, command, texts
$grp = @(Group-VrhmFirewallBlocks -Blocks @($sel | Where-Object { $_.Role -eq 'mediamtx' }))
Assert-Case 'groups: TCP + UDP of one program are one entry with Count 2' ($grp.Count -eq 1 -and $grp[0].Count -eq 2 -and $grp[0].Names.Count -eq 2 -and $grp[0].Impact -ne '')
$remBlocks = @($sel | Where-Object { $_.Removable })
$cmd = Get-VrhmFirewallBlockRemoveCommand -Blocks @([PSCustomObject]@{ Name = "TCP Query User{X}C:\o'brien\a.exe"; Removable = $true }, [PSCustomObject]@{ Name = 'B'; Removable = $true }, [PSCustomObject]@{ Name = 'INFO'; Removable = $false })
Assert-Case 'remove command: exact -ccontains match, quoted, apostrophes doubled, informational rule left out' ($cmd -ceq "Get-NetFirewallRule -Direction Inbound -Action Block | Where-Object { @('TCP Query User{X}C:\o''brien\a.exe','B') -ccontains `$_.Name } | Remove-NetFirewallRule")
Assert-Case 'remove command: never uses -Name (wildcards)' ($cmd -notmatch 'Remove-NetFirewallRule -Name')
Assert-Case 'remove command: empty when nothing removable' (((Get-VrhmFirewallBlockRemoveCommand -Blocks @()) -eq '') -and ((Get-VrhmFirewallBlockRemoveCommand -Blocks @([PSCustomObject]@{ Name = 'I'; Removable = $false })) -eq ''))
$task = New-VrhmFirewallBlockRemoveTask -Blocks $sel
Assert-Case 'batch task: fixed Script/VerifyScript, names only in the Names property, removable only' (($task.Title) -and ($task.Details -like '*mediamtx.exe*') -and $task.ActionLabel -and (@($task.Names).Count -eq $remBlocks.Count) -and (@($task.Names | Where-Object { $names -cnotcontains $_ }).Count -eq 0) -and ($task.Script -match '-ceq \$fwName') -and ($task.Script -match '-InputObject') -and ($task.Script -notmatch 'Remove-NetFirewallRule -Name') -and ($task.Script -notmatch 'R-mtx|Query User') -and ($task.VerifyScript -match '-ccontains') -and (-not ($task.Names -contains 'R-admin-adb')))
$taskJson = (@($task) | ConvertTo-Json -Depth 3) | ConvertFrom-Json
Assert-Case 'batch task: Names survive the JSON task file' (@($taskJson.Names).Count -eq $remBlocks.Count)

# ------------------------------------------------------------------ cache
Clear-FirewallInboundBlockCache
$script:rawCalls = 0
$script:rawResult = @{ Ok = $true; Rows = $rows; Error = '' }
$c0 = Get-FirewallInboundBlockTable -CacheOnly
Assert-Case 'cache: -CacheOnly with nothing read does not read' ((-not $c0.Ok) -and $script:rawCalls -eq 0)
[void](Get-VrhmFirewallBlocks); [void](Get-VrhmFirewallBlocks); [void](Get-VrhmFirewallBlockStatus)
Assert-Case 'cache: three calls inside the TTL read the firewall once' ($script:rawCalls -eq 1)
$c1 = Get-FirewallInboundBlockTable
Assert-Case 'cache: FromCache flag' ($c1.FromCache -and $script:rawCalls -eq 1)
Assert-Case 'cache: -CacheOnly returns the cached rows' (@(Get-VrhmFirewallBlocks -CacheOnly).Count -eq $sel.Count)
[void](Get-VrhmFirewallBlocks -Force)
Assert-Case 'cache: -Force reads again' ($script:rawCalls -eq 2)
[void](Get-VrhmFirewallBlocks -CacheSec 0)
Assert-Case 'cache: an expired entry (-CacheSec 0) reads again' ($script:rawCalls -eq 3)
$script:FwBlockTableCache.At = (Get-Date).AddSeconds(-61)
[void](Get-VrhmFirewallBlocks)
Assert-Case 'cache: an entry older than 60 s reads again' ($script:rawCalls -eq 4)
Clear-FirewallInboundBlockCache
$script:rawCalls = 0
$script:rawResult = @{ Ok = $false; Rows = @(); Error = 'NetSecurity missing' }
$f1 = @(Get-VrhmFirewallBlocks); $f2 = @(Get-VrhmFirewallBlocks)
Assert-Case 'cache: a failed read gives no blocks and is not retried inside the TTL' ($f1.Count -eq 0 -and $f2.Count -eq 0 -and $script:rawCalls -eq 1)
$st = Get-VrhmFirewallBlockStatus
Assert-Case 'status: read failure -> Ok false with the error, Count 0' ((-not $st.Ok) -and $st.Error -eq 'NetSecurity missing' -and $st.Count -eq 0)
Assert-Case 'cache: the age is 60 s by default' ($script:FwBlockCacheTtlSec -eq 60)

# ------------------------------------------------------------------ status object
Clear-FirewallInboundBlockCache
$script:rawResult = @{ Ok = $true; Rows = $rows; Error = ''; PortDataIncomplete = $true }
$script:elevated = $false
$s = Get-VrhmFirewallBlockStatus
Assert-Case 'status: count, removable split, title with the count, why, command, not elevated' ($s.Ok -and $s.Count -eq $sel.Count -and $s.RemovableCount -eq $remBlocks.Count -and $s.InformationalCount -eq ($sel.Count - $remBlocks.Count) -and $s.Title -like "*($($sel.Count) *" -and $s.Why -and $s.Command -like 'Get-NetFirewallRule -Direction Inbound*' -and (-not $s.Elevated))
Assert-Case 'status: groups have an impact text; informational groups say review manually' (@($s.Groups | Where-Object { -not $_.Impact }).Count -eq 0 -and @($s.Groups | Where-Object { -not $_.Removable -and $_.Impact -like '*review manually*' }).Count -ge 1)
Assert-Case 'status: PortDataIncomplete is passed through (not defaulted to Any)' ($s.PortDataIncomplete -and $s.IncompleteText)

# ------------------------------------------------------------------ removal scope (removable vs informational)
$byName = @{}; foreach ($b in $sel) { $byName[$b.Name] = $b }
Assert-Case 'scope: program of this install + popup-style rule is removable' ($byName['R-mtx-tcp'].Removable -and $byName['R-anyprog-in-root'].Removable -and $byName['UDP Query User{AAAA-1}popup'].Removable)
Assert-Case 'scope: admin-made rule on a VRHM program (own name, own display name) is informational' ((-not $byName['R-admin-adb'].Removable) -and $byName['R-admin-adb'].InThisInstall)
Assert-Case 'scope: port rules are informational' ((-not $byName['R-web-port'].Removable) -and (-not $byName['R-rtsp-udp'].Removable) -and (-not $byName['R-companion-udp'].Removable))
if ($hostExe) { Assert-Case 'scope: PowerShell host rule is informational' (-not $hr[0].Removable) }
Assert-Case 'scope: a name with a typographic single quote is never removable' ((-not $byName['R-curly' + $quote2019].Removable) -and $byName['R-curly' + $quote2019].InThisInstall)
Assert-Case 'scope: other-copy rules are not removable' (-not (@(Select-VrhmFirewallBlock -Rows $rows -Targets $targets -IncludeOtherInstalls | Where-Object { -not $_.InThisInstall -and $_.Removable }).Count))

# ------------------------------------------------------------------ removal
$script:removeCalls.Clear()
$r = Remove-VrhmFirewallBlocks
Assert-Case 'remove: not elevated touches nothing, says so and returns the command' ((-not $r.Ok) -and $r.NeedsElevation -and $script:removeCalls.Count -eq 0 -and $r.Command -like 'Get-NetFirewallRule -Direction Inbound*')
$script:elevated = $true
$script:rawCalls = 0
$r = Remove-VrhmFirewallBlocks
$remNames = @($remBlocks | ForEach-Object { $_.Name })
Assert-Case 'remove: elevated removes exactly the removable rules' ($r.Ok -and $script:removeCalls.Count -eq $remBlocks.Count -and (@($script:removeCalls | Where-Object { $remNames -cnotcontains $_ }).Count -eq 0))
Assert-Case 'remove: informational, port, host, other-copy and unreported rules are never removed' (-not ($script:removeCalls -contains 'R-admin-adb') -and -not ($script:removeCalls -contains 'R-web-port') -and -not ($script:removeCalls -contains 'R-rtsp-udp') -and -not ($script:removeCalls -contains 'R-other-copy') -and -not ($script:removeCalls -contains 'R-unrelated-prog') -and -not ($script:removeCalls -contains 'R-any-any') -and -not ($script:removeCalls -contains ('R-curly' + $quote2019)))
Assert-Case 'remove: re-reads the firewall first and drops the cache after' ($script:rawCalls -ge 1 -and $null -eq $script:FwBlockTableCache)
Assert-Case 'remove: exact match - uses -InputObject, never a -Name pattern' ($script:removeNamePatternUsed -eq $false)
$script:removeCalls.Clear()
$r = Remove-VrhmFirewallBlocks -Name @('R-mtx-tcp', 'R-other-copy', 'R-not-there', 'R-web-port', 'R-admin-adb')
Assert-Case '-Name narrows the set; undetected, port and informational names are skipped, not removed' ($script:removeCalls.Count -eq 1 -and $script:removeCalls[0] -eq 'R-mtx-tcp' -and ($r.Skipped -contains 'R-other-copy') -and ($r.Skipped -contains 'R-not-there') -and ($r.Skipped -contains 'R-web-port') -and ($r.Skipped -contains 'R-admin-adb'))
$script:removeCalls.Clear()
$r = Remove-VrhmFirewallBlocks -Name @('r-mtx-tcp')
Assert-Case '-Name is case-sensitive (exact match only)' ($script:removeCalls.Count -eq 0 -and ($r.Skipped -contains 'r-mtx-tcp'))
$script:removeCalls.Clear()
$script:removeFailName = 'R-mtx-udp'
$r = Remove-VrhmFirewallBlocks -Name @('R-mtx-tcp', 'R-mtx-udp')
Assert-Case 'remove: a failing rule is reported, the others still go' ((-not $r.Ok) -and $r.Failed.Count -eq 1 -and $r.Failed[0].Name -eq 'R-mtx-udp' -and $r.Removed.Count -eq 1)
$script:removeFailName = ''
$script:rawResult = @{ Ok = $true; Rows = @(); Error = ''; PortDataIncomplete = $false }
Clear-FirewallInboundBlockCache
$r = Remove-VrhmFirewallBlocks
Assert-Case 'remove: nothing detected -> Ok, nothing removed' ($r.Ok -and $r.Removed.Count -eq 0)
# read failure must not look like "no rule"
Clear-FirewallInboundBlockCache
$script:rawResult = @{ Ok = $false; Rows = @(); Error = 'boom'; PortDataIncomplete = $false }
$script:removeCalls.Clear()
$r = Remove-VrhmFirewallBlocks
Assert-Case 'remove: an unreadable firewall is an error (Ok false, Error), not "nothing to remove"' ((-not $r.Ok) -and $r.Error -eq 'boom' -and $script:removeCalls.Count -eq 0)
$script:elevated = $false
Clear-FirewallInboundBlockCache
$r = Invoke-VrhmFirewallBlockRemoval
Assert-Case 'console removal: an unreadable firewall is an error too' ((-not $r.Ok) -and $r.Error -eq 'boom')

# UAC cancelled / elevated window failed: a declined result, no exception
Clear-FirewallInboundBlockCache
$script:rawResult = @{ Ok = $true; Rows = $rows; Error = ''; PortDataIncomplete = $false }
$script:batchMode = 'throw'
$threw = $false; $r = $null
try { $r = Invoke-VrhmFirewallBlockRemoval } catch { $threw = $true }
Assert-Case 'console removal: a cancelled UAC prompt (Invoke-BatchAsAdmin throws) gives a declined result' ((-not $threw) -and $r.Removed.Count -eq 0 -and $r.Message -like '*declined*' -and $r.Error)
$script:batchMode = 'ok'
$script:elevated = $true

# ------------------------------------------------------------------ API body (route helpers, no HTTP)
. (Join-Path $root 'modules\Pode_WebServer\routes\routes_system.ps1')
Clear-FirewallInboundBlockCache
$script:rawResult = @{ Ok = $true; Rows = $rows; Error = ''; PortDataIncomplete = $true }
$script:elevated = $false
$body = Get-FirewallBlocksResponseBody -Force -IncludeOthers
$json = ConvertTo-Json -InputObject $body -Compress -Depth 6
$back = $json | ConvertFrom-Json
Assert-Case 'api body: JSON round trip with counts, command, groups, blocks, texts, others, portDataIncomplete' ($back.ok -and $back.readOk -and $back.count -eq $sel.Count -and $back.removableCount -eq $remBlocks.Count -and $back.informationalCount -eq ($sel.Count - $remBlocks.Count) -and $back.blocks.Count -eq $sel.Count -and $back.groups.Count -ge 1 -and $back.command -like 'Get-NetFirewallRule -Direction Inbound*' -and $back.texts.fixButton -and @($back.others).Count -ge 1 -and (-not $back.elevated) -and $back.portDataIncomplete)
Assert-Case 'api body: camelCase block fields incl. removable' ((($back.blocks[0].PSObject.Properties.Name) -join ',') -eq 'name,displayName,program,protocol,localPort,profile,reason,inThisInstall,role,detail,removable')
Assert-Case 'api body: others holds only rules NOT in this install' (@($back.others | Where-Object { $_.inThisInstall }).Count -eq 0)
Clear-FirewallInboundBlockCache
$script:rawResult = @{ Ok = $false; Rows = @(); Error = 'boom'; PortDataIncomplete = $false }
$bad = Get-FirewallBlocksResponseBody -Force
Assert-Case 'api body: a firewall read failure is ok:false with the error (not an empty list)' ((-not $bad.ok) -and $bad.error -eq 'boom' -and $bad.count -eq 0)

# CSRF guard of the POST
$h = New-Object System.Collections.Specialized.NameValueCollection
$g = Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080'
Assert-Case 'csrf: no action header -> refused' (-not $g.Allowed)
$h['X-VRHM-Action'] = 'firewall-remove'
Assert-Case 'csrf: action header only (no Origin / Sec-Fetch-Site, e.g. a script) -> allowed' ((Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed)
$h['X-VRHM-Action'] = 'other'
Assert-Case 'csrf: wrong action value -> refused' (-not (Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed)
$h['X-VRHM-Action'] = 'firewall-remove'; $h['Sec-Fetch-Site'] = 'cross-site'
Assert-Case 'csrf: Sec-Fetch-Site cross-site / same-site -> refused' ((-not (Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed) -and ($h['Sec-Fetch-Site'] = 'same-site') -and (-not (Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed))
$h['Sec-Fetch-Site'] = 'same-origin'; $h['Origin'] = 'http://10.0.0.5:8080'
Assert-Case 'csrf: same-origin + own Origin -> allowed' ((Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed)
$h['Sec-Fetch-Site'] = 'none'
Assert-Case "csrf: Sec-Fetch-Site 'none' -> allowed" ((Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed)
$h['Origin'] = 'http://evil.example'
Assert-Case 'csrf: foreign Origin -> refused' (-not (Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed)
$h['Origin'] = 'http://10.0.0.5:8080.evil.example'
Assert-Case 'csrf: Origin that only starts like ours -> refused' (-not (Test-FirewallRemoveRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080').Allowed)

# ------------------------------------------------------------------ static checks
function Get-Text([string]$Rel) { return [System.IO.File]::ReadAllText((Join-Path $root $Rel), [System.Text.UTF8Encoding]::new($false)) }
function Get-FunctionText([string]$Text, [string]$Name) {
    $m = [regex]::Match($Text, '(?ms)^function ' + [regex]::Escape($Name) + ' \{.*?^\}')
    return $m.Value
}
$web  = Get-Text 'modules\Pode_WebServer\web_routes.ps1'
$sys  = Get-Text 'modules\Pode_WebServer\routes\routes_system.ps1'
$setup = Get-Text 'modules\computer_setup.ps1'
$cons = Get-Text 'modules\console_manager.ps1'
$bar  = Get-Text 'website\assets\topbar.js'

Assert-Case 'routes: GET and POST rows in the route table' (($web -match "(?m)^\s*,@\('GET',\s+'/api/firewall/blocks',\s+'Invoke-RouteFirewallBlocksGet'\)") -and ($web -match "(?m)^\s*,@\('POST',\s+'/api/firewall/blocks/remove',\s+'Invoke-RouteFirewallBlocksRemove'\)"))
Assert-Case 'routes: both paths are in the slow lane' (($web -match "(?m)^\s*'/api/firewall/blocks'\s+= \`$true") -and ($web -match "(?m)^\s*'/api/firewall/blocks/remove'\s+= \`$true"))
$slowBlock = [regex]::Match($web, '(?ms)\$script:SlowRoutes = @\{.*?^\}').Value
$prioBlock = [regex]::Match($web, '(?ms)\$script:PriorityRoutes = @\{.*?^\}').Value
Assert-Case 'routes: slow table holds them, priority table does not' (($slowBlock -like '*/api/firewall/blocks/remove*') -and ($prioBlock -notlike '*firewall*'))
$hGet = Get-FunctionText $sys 'Invoke-RouteFirewallBlocksGet'
$hPost = Get-FunctionText $sys 'Invoke-RouteFirewallBlocksRemove'
Assert-Case 'routes: both handlers defined' ($hGet -and $hPost)
Assert-Case 'routes: handlers close the response in finally' (($hGet -match '(?s)finally \{\s*Close-HttpResponse -Response \$response') -and ($hPost -match '(?s)finally \{\s*Close-HttpResponse -Response \$response'))
Assert-Case 'routes: POST answers 409 with the command when not elevated and never elevates' (($hPost -match 'Test-IsElevatedAdmin') -and ($hPost -match '-StatusCode 409') -and ($hPost -match 'command') -and ($hPost -notmatch 'Invoke-AsAdmin|Invoke-BatchAsAdmin|Start-Process|RunAs'))
Assert-Case 'routes: GET never removes anything' ($hGet -notmatch 'Remove-')
Assert-Case 'routes: the route file never elevates' ($sys -notmatch 'Invoke-AsAdmin|Invoke-BatchAsAdmin|-Verb RunAs')
Assert-Case 'banner: polls the API every 60 s through VRHM.poll' (($bar -match "fetch\('/api/firewall/blocks'\)") -and ($bar -match 'intervalMs: 60000'))
Assert-Case 'banner: removal button posts to the remove route, copyable command otherwise' (($bar -match "fetch\('/api/firewall/blocks/remove', \{ method: 'POST', headers: \{ 'X-VRHM-Action': 'firewall-remove' \} \}\)") -and ($bar -match 'blocks\?force=1') -and ($bar -match '_copy'))
$bannerJs = [regex]::Match($bar, '(?s)TopBar\.firewallBanner = \{.*?TopBar\.firewallBanner\.init\(\);').Value
Assert-Case 'banner: server text only through textContent (no innerHTML in the banner code)' ($bannerJs -and ($bannerJs -notmatch 'innerHTML'))
Assert-Case 'console: Services entry F and the sub menu, cockpit row from the cache only' (($cons -match "'F' \{ Show-SubMenu-FirewallBlocks \}") -and ($cons -match 'function Show-SubMenu-FirewallBlocks') -and ($cons -match 'Get-VrhmFirewallBlocks -CacheOnly') -and ($cons -match 'Get-CockpitFirewallRow'))
Assert-Case 'console: removal goes through Invoke-VrhmFirewallBlockRemoval after a Y/N prompt' (($cons -match 'Invoke-VrhmFirewallBlockRemoval') -and ($cons -match 'CliConfirmRemove'))

Assert-Case 'routes: both routes answer without Access-Control-Allow-Origin (-NoCors), preflight sends none' (($hGet -match '-NoCors') -and ($hPost -match '-NoCors') -and ($hPost -notmatch 'Access-Control-Allow-Origin') -and ($web -match 'switch\]\$NoCors') -and ($web -match "-notlike '/api/firewall/\*'") -and ($web -match 'PowerGuardedRoutes\.ContainsKey\(\$Context\.Request\.Url\.LocalPath\)'))
Assert-Case 'routes: POST checks the CSRF guard first and answers 403' (($hPost -match 'Test-FirewallRemoveRequestAllowed') -and ($hPost -match '-StatusCode 403') -and ($hPost.IndexOf('Test-FirewallRemoveRequestAllowed') -lt $hPost.IndexOf('Test-IsElevatedAdmin')))
$guardFn = Get-FunctionText $sys 'Test-VrhmActionRequestAllowed'
Assert-Case 'routes: the firewall guard is the shared action guard with firewall-remove' ((Get-FunctionText $sys 'Test-FirewallRemoveRequestAllowed') -match "Test-VrhmActionRequestAllowed .*-Action 'firewall-remove'")
Assert-Case 'routes: the guard needs the X-VRHM-Action header and checks Sec-Fetch-Site and Origin' (($guardFn -match "X-VRHM-Action") -and ($guardFn -match 'Sec-Fetch-Site') -and ($guardFn -match "Headers\['Origin'\]"))
$section2 = [regex]::Match($setup, '(?s)# Blocking firewall rules.*?# Returns \$true if an enabled companion-discovery rule').Value
Assert-Case 'static: nothing in the section runs generated text (no Invoke-Expression / iex)' ($section2.Length -gt 1000 -and $section2 -notmatch '(?im)^[^#\r\n]*(Invoke-Expression|\biex\b)')
Assert-Case 'static: Invoke-BatchAsAdmin always deletes its temp task file (finally)' ((Get-FunctionText $setup 'Invoke-BatchAsAdmin') -match '(?s)finally \{\s*Remove-Item -LiteralPath \$tasksFile')
$idle = [regex]::Match($cons, '(?s)function Read-CockpitInput \{.*?\r?\n\}\r?\n').Value
Assert-Case 'console: the input idle loop never reads the firewall (cache only)' ($idle.Length -gt 500 -and $idle -notmatch 'Get-VrhmFirewall|Get-FirewallInbound')
Assert-Case 'console: the firewall menu removes only when something is removable' ((Get-FunctionText $cons 'Show-SubMenu-FirewallBlocks') -match 'RemovableCount')
# Raw firewall writes live only in the removal path (and the pre-existing setup tasks).
$section = [regex]::Match($setup, '(?s)# Blocking firewall rules.*?# Returns \$true if an enabled companion-discovery rule').Value
$removeFn = Get-FunctionText $setup 'Remove-VrhmFirewallBlocks'
$rest = $section
foreach ($fnName in 'Remove-VrhmFirewallBlocks', 'New-VrhmFirewallBlockRemoveTask', 'Get-VrhmFirewallBlockRemoveCommand') { $rest = $rest.Replace((Get-FunctionText $setup $fnName), '') }
$restCode = @($rest -split "`n" | Where-Object { $_ -notmatch '^\s*#' })
$strayWrites = @($restCode | Where-Object { $_ -match 'Remove-NetFirewallRule|New-NetFirewallRule|Set-NetFirewallRule|Disable-NetFirewallRule|netsh' })
Assert-Case 'static: no firewall write in the detection section outside the removal functions' ($section.Length -gt 1000 -and $strayWrites.Count -eq 0) ($strayWrites -join ' | ')
Assert-Case 'static: the removal function itself is the only direct Remove-NetFirewallRule call' (($removeFn -match 'Remove-NetFirewallRule -InputObject') -and ((Get-FunctionText $setup 'Invoke-VrhmFirewallBlockRemoval') -notmatch 'Remove-NetFirewallRule'))
# Translation keys used in code exist in both languages, same set.
$keysInCode = @([regex]::Matches($setup + $sys, "Get-FirewallText -Key '([A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$cliKeys = @([regex]::Matches((Get-FunctionText $cons 'Show-SubMenu-FirewallBlocks'), '\$f\.([A-Za-z]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$cockpitKeys = @([regex]::Matches((Get-FunctionText $cons 'Get-CockpitFirewallRow'), '\$msg\.Firewall\.([A-Za-z]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$need = @($keysInCode + $cliKeys + $cockpitKeys | Sort-Object -Unique)
Assert-Case 'translations: the key scan found the console and code keys' ($need -contains 'CliTitle' -and $need -contains 'CliCockpit' -and $need -contains 'BannerTitle' -and $need -contains 'FixButton')
foreach ($lang in 'en-US', 'fr-FR') {
    $d = Import-PowerShellDataFile -LiteralPath (Join-Path $root ('modules\translations\' + $lang + '.psd1'))
    $have = @($d.Firewall.Keys)
    $missing = @($need | Where-Object { $have -notcontains $_ })
    Assert-Case ("translations {0}: every Firewall key used in code exists" -f $lang) ($missing.Count -eq 0) ($missing -join ',')
    Assert-Case ("translations {0}: Console.SvcFirewall exists" -f $lang) ([bool]$d.Console.SvcFirewall)
}

Write-Host ''
Write-Host ("{0} case(s), {1} failure(s)" -f $script:count, $script:fails) -ForegroundColor $(if ($script:fails) { 'Red' } else { 'Green' })
if ($script:fails -gt 0) { exit 1 }
exit 0
