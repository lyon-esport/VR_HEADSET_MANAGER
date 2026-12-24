<#
.SYNOPSIS
    Tests of the feature switches (Kiosks, Talk, VQA, Applications): config_files_loader.ps1, the web gate
    (web_routes.ps1), the console menus and the kiosk runspaces.

.DESCRIPTION
    Offline: works on a temporary config.json, real functions, in-memory fakes for the network and the database.
    The running application and its config.json are not touched.
    - defaults of a config.json written before the switches existed, explicit values.
    - Sync-FeatureSwitches follows a change written by another process.
    - the route gate: which paths a disabled feature takes, quiet answers, redirect of a page, everything on = no gate.
    - console: tiles, headset panel and Features menu; Sync-KioskRunspaces starts nothing and stops all when off.
    - static: template keys, every gated route exists, every page loads features.js.
    Live, only with -BaseUrl (a running app): GET /api/features and the routes of the enabled features. Read only.
    Prints PASS/FAIL per case; exit 1 when any case fails.

.EXAMPLE
    powershell.exe -NoProfile -File "<repo>\scripts\Test-Features.ps1"
    powershell.exe -NoProfile -File "<repo>\scripts\Test-Features.ps1" -BaseUrl https://localhost:8443
#>
param([string]$BaseUrl = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:count = 0; $script:fails = 0
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')   # Assert-Case

function Get-Text([string]$Rel) { return [System.IO.File]::ReadAllText((Join-Path $root $Rel), [System.Text.Encoding]::UTF8) }
function Get-FunctionText([string]$Text, [string]$Name) {
    return [regex]::Match($Text, '(?ms)^function ' + [regex]::Escape($Name) + ' \{.*?^\}').Value
}
function Write-Log { param($Message, $Level) }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('vrhm_features_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    . (Join-Path $root 'modules\config_files_loader.ps1')
    $names = 'kiosks', 'talk', 'vqa', 'apps'

    # ------------------------------------------------------------------ values
    $old = '{"language":"en-US","Kiosks":{"screenshot_interval_sec":60},"VideoQualityAutomation":{"enabled":true}}' | ConvertFrom-Json
    Assert-Case 'config without the new keys: every feature is on (no breaking change)' (@($names | Where-Object { -not (Get-FeatureSwitchValue -Config $old -Name $_) }).Count -eq 0)
    Assert-Case 'VQA stays off when its section is missing, as before' (-not (Get-FeatureSwitchValue -Config ('{}' | ConvertFrom-Json) -Name vqa))
    $off = '{"Kiosks":{"enabled":false},"PTT":{"enabled":false},"VideoQualityAutomation":{"enabled":false},"Apps":{"enabled":false}}'
    Assert-Case 'explicit false turns each one off' (@($names | Where-Object { Get-FeatureSwitchValue -Config ($off | ConvertFrom-Json) -Name $_ }).Count -eq 0)

    # ------------------------------------------------------------------ change made by another process
    $global:ConfigFilePath = Join-Path $tmp 'config.json'
    function Set-TestConfig([string]$Json) {
        [System.IO.File]::WriteAllText($global:ConfigFilePath, $Json)
        $script:FeatureCheckAt = $null   # the once-a-second limit is not what is tested here
    }
    $on = $off -replace 'false', 'true'
    Set-TestConfig $on
    foreach ($g in 'Kiosks_enabled', 'PTT_enabled', 'VQA_Enabled', 'Apps_enabled') { Set-Variable -Scope Global -Name $g -Value $true }
    Assert-Case 'all on' (@((Get-FeatureStates).Values | Where-Object { -not $_ }).Count -eq 0)
    Set-TestConfig $off
    Assert-Case 'switched off by another process: followed without a reload' (@((Get-FeatureStates).Values | Where-Object { $_ }).Count -eq 0)
    Assert-Case 'the globals follow too' (-not $global:Kiosks_enabled -and -not $global:PTT_enabled -and -not $global:VQA_Enabled -and -not $global:Apps_enabled)
    Set-TestConfig '{ broken'
    Assert-Case 'an unreadable file changes nothing' (-not (Test-FeatureEnabled -Name kiosks))
    Set-TestConfig $on
    Assert-Case 'and on again' (Test-FeatureEnabled -Name kiosks)

    # ------------------------------------------------------------------ web gate
    $web = Get-Text 'modules\Pode_WebServer\web_routes.ps1'
    $gateBlock = [regex]::Match($web, '(?ms)^\$script:FeatureGates = @\{.*?^Remove-Variable -Name gateName, gatePath').Value
    . ([scriptblock]::Create(($gateBlock -replace 'Remove-Variable -Name gateName, gatePath$', '')))
    foreach ($fn in 'Get-DisabledFeatureOfPath', 'Send-FeatureDisabledResponse') { . ([scriptblock]::Create((Get-FunctionText $web $fn))) }
    $kioskPaths = '/api/kiosks', '/api/kiosks/push', '/api/kiosks/agent-report', '/kiosk_screens.html'
    $appPaths   = '/api/launchapp', '/api/installapk', '/api/install-upload/chunk', '/api/appnames/save', '/headsets_apps_manager.html', '/known_apps_manager.html'
    $freePaths  = '/', '/video_monitor.html', '/headsets_monitoring.html', '/vrhm_config.html', '/api/config', '/api/config/save', '/api/features', '/api/headsets-status',
                  '/api/power', '/api/vqa/status', '/api/voice/config', '/api/installvrhmcompanion', '/api/install-ohb', '/api/installadbwifiapk', '/api/uninstall-headset-app',
                  '/api/app-update/status', '/api/appinfo', '/api/computer-monitoring', '/feature_disabled.html'
    Assert-Case 'gate: nothing is refused while everything is on' (@($kioskPaths + $appPaths + $freePaths + '/vrhm_talk.html' | Where-Object { Get-DisabledFeatureOfPath -Path $_ }).Count -eq 0)
    Set-TestConfig $off
    Assert-Case 'gate: kiosk paths' (@($kioskPaths | Where-Object { (Get-DisabledFeatureOfPath -Path $_) -ne 'kiosks' }).Count -eq 0)
    Assert-Case 'gate: application paths' (@($appPaths | Where-Object { (Get-DisabledFeatureOfPath -Path $_) -ne 'apps' }).Count -eq 0)
    Assert-Case 'gate: Talk pages, any letter case' ((Get-DisabledFeatureOfPath -Path '/VRHM_Talk.html') -eq 'talk' -and (Get-DisabledFeatureOfPath -Path '/talk_trust.html') -eq 'talk')
    $hit = @($freePaths | Where-Object { Get-DisabledFeatureOfPath -Path $_ })
    Assert-Case 'gate: the rest still answers with everything off' ($hit.Count -eq 0) ($hit -join ', ')

    function Send-JsonResponse { param($Response, $Body, [int]$StatusCode = 200, [string]$Raw) $Response.StatusCode = $StatusCode; $Response.Sent = if ($Raw) { $Raw } else { $Body | ConvertTo-Json -Compress } }
    function Close-HttpResponse { param($Response) $Response.Closed = $true }
    function Get-GateAnswer([string]$Path, [string]$Feature) {
        $resp = [PSCustomObject]@{ StatusCode = 200; Sent = ''; Closed = $false; Headers = (New-Object System.Net.WebHeaderCollection) }
        Send-FeatureDisabledResponse -Context ([PSCustomObject]@{ Response = $resp; Request = [PSCustomObject]@{ Url = [uri]('http://localhost' + $Path) } }) -Feature $Feature
        return $resp
    }
    $a = Get-GateAnswer '/api/kiosks/agent-report' 'kiosks'
    Assert-Case 'a kiosk agent gets a normal answer without a command' ($a.StatusCode -eq 200 -and ($a.Sent | ConvertFrom-Json).ok -and $null -eq ($a.Sent | ConvertFrom-Json).command -and $a.Closed)
    $a = Get-GateAnswer '/api/kiosks/push' 'kiosks'
    Assert-Case 'an action is refused with JSON 404' ($a.StatusCode -eq 404 -and ($a.Sent | ConvertFrom-Json).featureDisabled -eq 'kiosks' -and $a.Closed)
    $a = Get-GateAnswer '/headsets_apps_manager.html' 'apps'
    Assert-Case 'a page goes to feature_disabled.html, relative so it works over HTTPS too' ($a.StatusCode -eq 302 -and $a.Headers['Location'] -eq '/feature_disabled.html?feature=apps' -and $a.Closed)
    Assert-Case 'favourites stay an array (Stream Deck)' ((Get-GateAnswer '/api/favoriteapps' 'apps').Sent -eq '[]')

    $orphans = @($script:FeatureOfPath.Keys | Where-Object { $_ -like '/api/*' -and $web -notmatch ("'" + [regex]::Escape($_) + "',\s+'Invoke-Route") })
    Assert-Case 'every gated route is in the route table' ($orphans.Count -eq 0) ($orphans -join ', ')
    $dispatch = Get-FunctionText $web 'Invoke-HttpRoute'
    Assert-Case 'the dispatcher asks the gate before the handler' ($dispatch.IndexOf('Get-DisabledFeatureOfPath') -gt 0 -and $dispatch.IndexOf('Get-DisabledFeatureOfPath') -lt $dispatch.IndexOf('$script:RouteTable['))

    # ------------------------------------------------------------------ console
    $cons = Get-Text 'modules\console_manager.ps1'
    $global:msg = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'modules\translations\en-US.psd1')
    function Get-VoiceText { param($Key, $Fallback) return $Fallback }
    foreach ($fn in 'Get-CockpitKeymap', 'Get-HeadsetPanelKeymap') { . ([scriptblock]::Create((Get-FunctionText $cons $fn))) }
    $tiles = @(Get-CockpitKeymap | ForEach-Object { $_.Key })
    Assert-Case 'console: no Apps, Talk, Kiosks, Quality tile while off, Config stays' (@($tiles | Where-Object { $_ -in 'A', 'T', 'K', 'Q' }).Count -eq 0 -and $tiles -contains 'C') ($tiles -join '')
    Assert-Case 'console: no launch entry in the headset panel while off' (@(Get-HeadsetPanelKeymap | Where-Object { $_.Key -eq '7' }).Count -eq 0)
    Set-TestConfig $on
    $tiles = @(Get-CockpitKeymap | ForEach-Object { $_.Key })
    Assert-Case 'console: every tile while on' (@('A', 'T', 'K', 'Q' | Where-Object { $tiles -notcontains $_ }).Count -eq 0) ($tiles -join '')
    Assert-Case 'console: launch entry back in the headset panel' (@(Get-HeadsetPanelKeymap | Where-Object { $_.Key -eq '7' }).Count -eq 1)
    Assert-Case 'console: Config > F opens the Features menu' ($cons -match "'F' \{ Show-SubMenu-Features \}")

    # ------------------------------------------------------------------ kiosk runspaces
    . ([scriptblock]::Create((Get-FunctionText (Get-Text 'modules\headsets_monitoring.ps1') 'Sync-KioskRunspaces')))
    function Get-KnownKiosks { return @([PSCustomObject]@{ ID = 1; Name = 'Bar'; IPAddress = '10.0.0.21'; Port = 9222 }, [PSCustomObject]@{ ID = 2; Name = 'Hall'; IPAddress = '10.0.0.22'; Port = 9222 }) }
    function Test-UnknownIp { param($Ip) return $false }
    function Start-KioskRunspace {
        param($IPAddress, $Port, $sharedState, $scriptPath, $configFilePath, $pollBlock)
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript('param($s, $k) while (-not $s[$k]) { Start-Sleep -Milliseconds 50 }').AddArgument($sharedState).AddArgument("_stop_kiosk_$IPAddress")
        return @{ PS = $ps; Runspace = $rs; Handle = $ps.BeginInvoke() }
    }
    $reg = @{}; $shared = [hashtable]::Synchronized(@{}); $sync = @{ sharedState = $shared; scriptPath = ''; configFilePath = ''; pollBlock = {} }
    Sync-KioskRunspaces -runspaceRegistry ([ref]$reg) @sync
    Assert-Case 'kiosk checks run while on' ($reg.Count -eq 2)
    Set-TestConfig $off
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Sync-KioskRunspaces -runspaceRegistry ([ref]$reg) @sync
    Assert-Case 'kiosk checks all stop when turned off' ($reg.Count -eq 0 -and $shared.Count -eq 0 -and $sw.ElapsedMilliseconds -lt 3000) ("{0} left, {1} ms" -f $reg.Count, $sw.ElapsedMilliseconds)
    Sync-KioskRunspaces -runspaceRegistry ([ref]$reg) @sync
    Assert-Case 'and none starts again while off' ($reg.Count -eq 0)

    # ------------------------------------------------------------------ static
    $tpl = Get-Text 'templates\config\config.json' | ConvertFrom-Json
    Assert-Case 'template: the four switches are there and on' ($tpl.Kiosks.enabled -and $tpl.PTT.enabled -and $tpl.VideoQualityAutomation.enabled -and $tpl.Apps.enabled)
    $noJs = @(Get-ChildItem -LiteralPath (Join-Path $root 'website') -Filter '*.html' -File | Where-Object { $t = [System.IO.File]::ReadAllText($_.FullName); $t -match 'assets/topbar\.js"' -and $t -notmatch 'assets/features\.js"' } | ForEach-Object { $_.Name })
    Assert-Case 'every page with the top bar loads features.js' ($noJs.Count -eq 0) ($noJs -join ', ')

    $closers = @(Get-ChildItem -LiteralPath (Join-Path $root 'modules\Pode_WebServer\routes') -Filter '*.ps1' | Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match 'finally \{\s*try \{ \$response\.Close\(\)' } | ForEach-Object { $_.Name })
    Assert-Case 'no route closes a response that may still be sending (Close-HttpResponse)' ($closers.Count -eq 0) ($closers -join ', ')

    # ------------------------------------------------------------------ live
    if ($BaseUrl) {
        function Get-Live([string]$Path) {
            $req = [System.Net.HttpWebRequest]::Create($BaseUrl.TrimEnd('/') + $Path); $req.Timeout = 15000
            # The HTTPS front uses its own CA. Set per request: PowerShell 5.1 cannot run the global callback.
            if ($BaseUrl -like 'https:*') { $req.ServerCertificateValidationCallback = { $true } }
            $resp = $req.GetResponse()
            try {
                $text = (New-Object System.IO.StreamReader($resp.GetResponseStream())).ReadToEnd()
                return @{ Status = [int]$resp.StatusCode; Path = $resp.ResponseUri.AbsolutePath; Text = $text }
            } finally { $resp.Close() }
        }
        $live = (Get-Live '/api/features').Text | ConvertFrom-Json
        Assert-Case 'live: /api/features gives the four states' ($live.ok -and @($names | Where-Object { $live.features.$_ -isnot [bool] }).Count -eq 0) ($live.features | ConvertTo-Json -Compress)
        $pages = @{ kiosks = '/kiosk_screens.html'; apps = '/headsets_apps_manager.html' }
        foreach ($n in $pages.Keys) {
            $r = Get-Live $pages[$n]
            $sentAway = $r.Path -eq '/feature_disabled.html'
            Assert-Case ("live: page of '{0}' matches its switch" -f $n) ($r.Status -eq 200 -and $sentAway -eq (-not $live.features.$n))
        }
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("{0} checks, {1} failed" -f $script:count, $script:fails)
if ($script:fails -gt 0) { exit 1 }
