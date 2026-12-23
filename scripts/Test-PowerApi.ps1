<#
.SYNOPSIS
    Tests of the site-wide power order (POST /api/power, modules\power_actions.ps1), of the
    X-VRHM-Action: power guard on every power route, and of their console / web wiring.

.DESCRIPTION
    Never powers anything: the adb, kiosk and database calls are replaced by in-memory fakes.
    - ConvertTo-PowerOrder: valid orders, 'all' and lists, bad action, bad names / IDs, host
      without confirm, nothing to do, dryRun.
    - Get-PowerTargetList over fake registries: all, names (space and underscore form), IDs,
      duplicates, unknown entries.
    - Invoke-SitePowerAction: restart maps to reboot for headsets and kiosks, shutdown to
      shutdown, -WaitKiosks waits for the agents, result shape.
    - Test-VrhmActionRequestAllowed with the action 'power'.
    - Static: route row, priority lane, the guarded route table, the dispatcher guard before the
      handler, no CORS grant on the preflight, host shutdown through Send-AppCommandToMain, the
      console Power screen and the REBOOT answer of '000', translation keys in both languages,
      every page / plugin / harness call of a guarded route sends the header.
    - Live, only with -BaseUrl (a running app): refusals (no header, foreign Origin, bad order,
      host without confirm) and a dryRun order. Nothing is restarted or powered off.
    Prints PASS/FAIL per case; exit 1 when any case fails.

.EXAMPLE
    powershell.exe -NoProfile -File "<repo>\scripts\Test-PowerApi.ps1"
    powershell.exe -NoProfile -File "<repo>\scripts\Test-PowerApi.ps1" -BaseUrl http://localhost:8080
    powershell.exe -NoProfile -File "<repo>\scripts\Test-PowerApi.ps1" -BaseUrl https://localhost:8443
#>
param([string]$BaseUrl = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:fails = 0
$script:count = 0
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')   # Assert-Case
function Get-Text([string]$Rel) { return [System.IO.File]::ReadAllText((Join-Path $root $Rel), [System.Text.UTF8Encoding]::new($false)) }
function Get-FunctionText([string]$Text, [string]$Name) {
    return [regex]::Match($Text, '(?ms)^function ' + [regex]::Escape($Name) + ' \{.*?^\}').Value
}

# ------------------------------------------------------------------ fakes
function Write-Log { param($Message, $Level) }
function Write-KioskLog { param($Message, $Level) }
function Get-KnownHeadsets { return @(
    [PSCustomObject]@{ ID = 1; Name = 'Q3 RED' },
    [PSCustomObject]@{ ID = 2; Name = 'Q3_BLUE' },
    [PSCustomObject]@{ ID = 7; Name = 'PICO 4' }) }
function Get-KnownKiosks { return @(
    [PSCustomObject]@{ ID = 1; Name = 'Entrance'; IPAddress = '10.0.0.21'; Port = 9222 },
    [PSCustomObject]@{ ID = 3; Name = 'Bar'; IPAddress = '10.0.0.23'; Port = 9222 }) }
$script:kiosksOn = $true
function Test-FeatureEnabled { param($Name) return $script:kiosksOn }
$script:batchCalls = @(); $script:kioskCalls = @(); $script:waited = $false
function Invoke-HeadsetShutdownBatch {
    param($Headsets, $adb, $AdbPort, $TimeoutSec, $Action = 'shutdown')
    $script:batchCalls += @{ Action = $Action; Names = @($Headsets | ForEach-Object { $_.Name }) }
    return @($Headsets | ForEach-Object { [PSCustomObject]@{ ID = $_.ID; Name = $_.Name; Ok = ($_.Name -ne 'PICO 4'); Transport = 'wifi'; Error = $(if ($_.Name -eq 'PICO 4') { 'timeout' } else { '' }) } })
}
function Invoke-KioskPowerAction {
    param($IPAddress, $Port, $Action, $DelaySec)
    $script:kioskCalls += @{ IP = $IPAddress; Action = $Action }
    if ($IPAddress -eq '10.0.0.21') { return @{ Success = $true; Method = 'agent'; Error = $null; Nonce = 42 } }
    return @{ Success = $true; Method = 'sentinel'; Error = $null; Nonce = 43 }
}
function Wait-KioskCommandsDelivered { param($Nonces, $TimeoutSec) $script:waited = $true; return $true }
function Invoke-DbScalar { param($Name, $Parameters) return 0 }

. (Join-Path $root 'modules\power_actions.ps1')
. ([scriptblock]::Create((Get-FunctionText (Get-Text 'modules\Pode_WebServer\routes\routes_system.ps1') 'Test-VrhmActionRequestAllowed')))
. ([scriptblock]::Create((Get-FunctionText (Get-Text 'modules\Pode_WebServer\routes\routes_system.ps1') 'Get-RequestSiteHost')))
. ([scriptblock]::Create((Get-FunctionText (Get-Text 'modules\kiosk_functions.ps1') 'ConvertTo-KioskPageUrl')))

# ------------------------------------------------------------------ ConvertTo-PowerOrder
function Get-Order([string]$Json) { return (ConvertTo-PowerOrder -Body ($Json | ConvertFrom-Json)) }
$o = Get-Order '{"action":"restart","headsets":"all","kiosks":"all"}'
Assert-Case 'order: restart all headsets and kiosks' ($o.Ok -and $o.Action -eq 'restart' -and $o.Headsets -eq 'all' -and $o.Kiosks -eq 'all' -and -not $o.App -and -not $o.Host -and -not $o.DryRun)
$o = Get-Order '{"action":"SHUTDOWN","headsets":["Q3_RED","Q3 BLUE",2],"kiosks":[1,"3",3]}'
Assert-Case 'order: lists kept, kiosk IDs parsed and deduplicated, action case-insensitive' ($o.Ok -and $o.Action -eq 'shutdown' -and @($o.Headsets).Count -eq 3 -and (@($o.Kiosks) -join ',') -eq '1,3')
$o = Get-Order '{"action":"reboot","headsets":"all"}'
Assert-Case 'order: unknown action refused' ((-not $o.Ok) -and $o.Error -match 'action')
$o = Get-Order '{"action":"restart","headsets":["Q3;rm"]}'
Assert-Case 'order: headset name with forbidden characters refused' (-not $o.Ok)
$o = Get-Order '{"action":"restart","kiosks":["x"]}'
Assert-Case 'order: non-numeric kiosk ID refused' (-not $o.Ok)
$o = Get-Order '{"action":"restart","kiosks":[0]}'
Assert-Case 'order: kiosk ID 0 refused' (-not $o.Ok)
$o = Get-Order '{"action":"shutdown"}'
Assert-Case 'order: nothing to do refused' ((-not $o.Ok) -and $o.Error -match 'nothing')
$o = Get-Order '{"action":"shutdown","headsets":[],"kiosks":""}'
Assert-Case 'order: empty lists are nothing to do' (-not $o.Ok)
$o = Get-Order '{"action":"shutdown","host":true}'
Assert-Case 'order: host without confirm refused' ((-not $o.Ok) -and $o.Error -match 'confirm')
$o = Get-Order '{"action":"shutdown","host":true,"confirm":"yes"}'
Assert-Case 'order: host confirm is case-sensitive YES' (-not $o.Ok)
$o = Get-Order '{"action":"restart","host":true,"confirm":"YES","headsets":"all","kiosks":"all"}'
Assert-Case 'order: host implies app' ($o.Ok -and $o.Host -and $o.App)
$o = Get-Order '{"action":"restart","app":true,"dryRun":true}'
Assert-Case 'order: app only, dryRun' ($o.Ok -and $o.App -and -not $o.Host -and $o.DryRun)
Assert-Case 'order: not an object refused' ((-not (ConvertTo-PowerOrder -Body $null).Ok) -and (-not (ConvertTo-PowerOrder -Body ('[1]' | ConvertFrom-Json)).Ok) -and (-not (ConvertTo-PowerOrder -Body 'x').Ok))

# ------------------------------------------------------------------ Get-PowerTargetList
$t = Get-PowerTargetList -Headsets 'all' -Kiosks 'all'
Assert-Case 'targets: all = every registered headset and kiosk' (@($t.Headsets).Count -eq 3 -and @($t.Kiosks).Count -eq 2)
$t = Get-PowerTargetList -Headsets @('Q3_RED', 'Q3 BLUE', '7', '1', 'NOPE') -Kiosks @(3, 9)
Assert-Case 'targets: names in both forms and IDs, duplicates once' ((@($t.Headsets | ForEach-Object { $_.ID }) -join ',') -eq '1,2,7')
Assert-Case 'targets: unknown entries reported' ((@($t.UnknownHeadsets) -join ',') -eq 'NOPE' -and (@($t.UnknownKiosks) -join ',') -eq '9' -and (@($t.Kiosks | ForEach-Object { $_.ID }) -join ',') -eq '3')
$script:kiosksOn = $false
$t = Get-PowerTargetList -Headsets 'all' -Kiosks 'all'
Assert-Case "targets: no kiosk while the kiosk feature is off, headsets unchanged" ($t.Headsets.Count -eq 3 -and @($t.Kiosks).Count -eq 0)
$script:kiosksOn = $true
$t = Get-PowerTargetList -Headsets @() -Kiosks @()
Assert-Case 'targets: empty lists select none' (@($t.Headsets).Count -eq 0 -and @($t.Kiosks).Count -eq 0)

# ------------------------------------------------------------------ Invoke-SitePowerAction
$t = Get-PowerTargetList -Headsets 'all' -Kiosks 'all'
$r = Invoke-SitePowerAction -Action restart -Headsets @($t.Headsets) -Kiosks @($t.Kiosks) -adb 'adb.exe'
Assert-Case 'site: restart = adb reboot batch, kiosk reboot' ($script:batchCalls[-1].Action -eq 'reboot' -and @($script:kioskCalls | Where-Object { $_.Action -eq 'reboot' }).Count -eq 2 -and -not $script:waited)
Assert-Case 'site: one row per headset with name (underscore form), ok and error' (@($r.Headsets).Count -eq 3 -and $r.Headsets[0].name -eq 'Q3_RED' -and $r.Headsets[0].ok -and (-not $r.Headsets[2].ok) -and $r.Headsets[2].error -eq 'timeout')
Assert-Case 'site: kiosk rows without the internal nonce' (@($r.Kiosks).Count -eq 2 -and -not $r.Kiosks[0].Contains('nonce') -and $r.Kiosks[1].delivered -and -not $r.Kiosks[0].delivered)
$script:kioskCalls = @()
$r = Invoke-SitePowerAction -Action shutdown -Headsets @() -Kiosks @($t.Kiosks) -WaitKiosks -adb 'adb.exe'
Assert-Case 'site: shutdown + -WaitKiosks waits for the agents, delivered read back' ($script:waited -and @($script:kioskCalls | Where-Object { $_.Action -eq 'shutdown' }).Count -eq 2 -and $r.Kiosks[0].delivered -and @($r.Headsets).Count -eq 0)

# ------------------------------------------------------------------ guard
$h = New-Object System.Collections.Specialized.NameValueCollection
Assert-Case 'guard: no header -> refused' (-not (Test-VrhmActionRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080' -Action 'power').Allowed)
$h['X-VRHM-Action'] = 'power'
Assert-Case 'guard: header only (script, Stream Deck) -> allowed' ((Test-VrhmActionRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080' -Action 'power').Allowed)
Assert-Case 'guard: the power header does not open the firewall route' (-not (Test-VrhmActionRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080' -Action 'firewall-remove').Allowed)
$h['Sec-Fetch-Site'] = 'cross-site'
Assert-Case 'guard: cross-site -> refused' (-not (Test-VrhmActionRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080' -Action 'power').Allowed)
$h['Sec-Fetch-Site'] = 'same-origin'; $h['Origin'] = 'http://10.0.0.5:8080'
Assert-Case 'guard: same-origin page -> allowed' ((Test-VrhmActionRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080' -Action 'power').Allowed)
$h['Origin'] = 'http://evil.example'
Assert-Case 'guard: foreign Origin -> refused' (-not (Test-VrhmActionRequestAllowed -Headers $h -HostHeader '10.0.0.5:8080' -Action 'power').Allowed)

# ------------------------------------------------------------------ the same page over HTTPS
# A request as the web server sees it: Host is the HTTP port, X-Forwarded-* come from the HTTPS front.
function New-FakeRequest([string]$Peer, [hashtable]$Headers) {
    $c = New-Object System.Collections.Specialized.NameValueCollection
    $c['Host'] = '10.0.0.5:8080'; $c['X-VRHM-Action'] = 'power'; $c['Sec-Fetch-Site'] = 'same-origin'
    foreach ($k in $Headers.Keys) { $c[$k] = $Headers[$k] }
    return [PSCustomObject]@{ Headers = $c; RemoteEndPoint = [PSCustomObject]@{ Address = [System.Net.IPAddress]::Parse($Peer) } }
}
function Test-FakeRequest($Request) {
    return (Test-VrhmActionRequestAllowed -Headers $Request.Headers -HostHeader (Get-RequestSiteHost -Request $Request) -Action 'power').Allowed
}
$front = @{ 'X-Forwarded-Proto' = 'https'; 'X-Forwarded-Host' = '10.0.0.5:8443' }
Assert-Case 'https: page of the HTTPS port -> allowed' (Test-FakeRequest (New-FakeRequest '127.0.0.1' ($front + @{ Origin = 'https://10.0.0.5:8443' })))
Assert-Case 'https: foreign Origin -> refused' (-not (Test-FakeRequest (New-FakeRequest '127.0.0.1' ($front + @{ Origin = 'https://evil.example' }))))
Assert-Case 'https: same host, another port -> refused' (-not (Test-FakeRequest (New-FakeRequest '127.0.0.1' ($front + @{ Origin = 'https://10.0.0.5:9443' }))))
Assert-Case 'https: forwarded address from another PC is ignored' (-not (Test-FakeRequest (New-FakeRequest '10.0.0.66' @{ 'X-Forwarded-Proto' = 'https'; 'X-Forwarded-Host' = 'evil.example'; Origin = 'https://evil.example' })))

# ------------------------------------------------------------------ kiosk push from the HTTPS page
$kp = @{ SiteHost = '10.0.0.5'; HttpsPort = 8443; HttpPort = 8080 }
Assert-Case 'kiosk url: own HTTPS address -> HTTP one, rest untouched' ((ConvertTo-KioskPageUrl -Url 'https://10.0.0.5:8443/Q3_RED[video].html?nooverlay' @kp) -ceq 'http://10.0.0.5:8080/Q3_RED[video].html?nooverlay')
Assert-Case 'kiosk url: localhost over HTTPS too' ((ConvertTo-KioskPageUrl -Url 'https://localhost:8443/?hidetopbar' @kp) -ceq 'http://localhost:8080/?hidetopbar')
$other = @('https://example.com/a', 'https://example.com:8443/a', 'https://10.0.0.5/a', 'http://10.0.0.5:8080/a', 'about:blank')
$changed = @($other | Where-Object { (ConvertTo-KioskPageUrl -Url $_ @kp) -cne $_ })
Assert-Case 'kiosk url: other sites and HTTP unchanged' ($changed.Count -eq 0)

# ------------------------------------------------------------------ static checks
$web  = Get-Text 'modules\Pode_WebServer\web_routes.ps1'
$sys  = Get-Text 'modules\Pode_WebServer\routes\routes_system.ps1'
$hs   = Get-Text 'modules\Pode_WebServer\routes\routes_headsets.ps1'
$cons = Get-Text 'modules\console_manager.ps1'
$guarded = @('/api/power', '/api/app-shutdown', '/api/app-restart', '/api/host-shutdown', '/api/restartwebserver', '/api/shutdown-all', '/api/shutdown', '/api/reboot', '/api/kiosks/power')
$table = [regex]::Match($web, '(?s)\$script:PowerGuardedRoutes = @\{.*?\n\}').Value
Assert-Case 'routes: /api/power row and priority lane' (($web -match "(?m)^\s*,@\('POST',\s+'/api/power',\s+'Invoke-RoutePower'\)") -and ([regex]::Match($web, '(?s)\$script:PriorityRoutes = @\{.*?\n\}').Value -match "'/api/power'"))
Assert-Case 'routes: every power route is in the guarded table' (@($guarded | Where-Object { $table -notmatch ("'" + [regex]::Escape($_) + "'") }).Count -eq 0)
$dispatch = Get-FunctionText $web 'Invoke-HttpRoute'
Assert-Case 'routes: the dispatcher checks the guard before any handler and answers 403' (($dispatch -match "Test-VrhmActionRequestAllowed .*-Action 'power'") -and ($dispatch -match '-StatusCode 403') -and ($dispatch.IndexOf('PowerGuardedRoutes') -lt $dispatch.IndexOf('$script:RouteTable[')))
Assert-Case 'routes: the preflight grants nothing to a guarded route' ((Get-FunctionText $web 'Invoke-RouteCorsPreflight') -match 'PowerGuardedRoutes\.ContainsKey')
$hp = Get-FunctionText $sys 'Invoke-RoutePower'
Assert-Case 'route: /api/power validates with ConvertTo-PowerOrder, answers -NoCors, acts after the answer' (($hp -match 'ConvertTo-PowerOrder') -and ($hp -match 'Invoke-SitePowerAction') -and ($hp -notmatch 'Access-Control-Allow-Origin') -and ($hp -match '(?s)finally \{\s*Close-HttpResponse.*Send-AppCommandToMain'))
Assert-Case 'route: host restart / shutdown go through the console (host-restart + REBOOT, host-shutdown + YES)' (($hp -match "'host-restart'; Inject = @\('000', 'REBOOT'\)") -and ($hp -match "'host-shutdown'; Inject = @\('000', 'YES'\)"))
Assert-Case 'route: /api/host-shutdown uses Send-AppCommandToMain, not raw keystrokes' (((Get-FunctionText $sys 'Invoke-RouteHostShutdown') -match "Send-AppCommandToMain -Command 'host-shutdown'") -and ((Get-FunctionText $sys 'Invoke-RouteHostShutdown') -notmatch 'InjectKeys'))
Assert-Case 'route: shutdown-all reuses Invoke-SitePowerAction' (((Get-FunctionText $hs 'Invoke-RouteShutdownAll') -match 'Invoke-SitePowerAction') -and ((Get-FunctionText $hs 'Invoke-RouteShutdownAll') -notmatch 'Invoke-KioskPowerAction'))
Assert-Case 'console: X opens the Power screen, which runs Invoke-SitePowerAction' (($cons -match "Key = 'X'.*Show-SubMenu-Power") -and ((Get-FunctionText $cons 'Show-SubMenu-Power') -match 'Invoke-SitePowerAction'))
Assert-Case "console: '000' accepts REBOOT, a web host command carries its answer" (($cons -match "'host-restart'\s+\{ return @\{ Kind = 'Line'; Value = '000'; Answer = 'REBOOT' \}") -and ($cons -match 'Invoke-HostShutdown -DelaySec 30 -Restart:'))
Assert-Case 'utils: the app command file accepts the host commands' ((Get-Text 'modules\utils.ps1') -match "ValidateSet\('restart','shutdown','host-shutdown','host-restart'\)")
$keysOf = {
    param($rel)
    $txt = Get-Text $rel
    $block = [regex]::Match($txt, '(?s)\n    Power = @\{(.*?)\n    \}').Groups[1].Value
    return @([regex]::Matches($block, '(?m)^\s+(\w+)\s+=') | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
}
$en = & $keysOf 'modules\translations\en-US.psd1'; $fr = & $keysOf 'modules\translations\fr-FR.psd1'
$used = @(@([regex]::Matches(($cons + (Get-Text 'modules\computer_setup.ps1')), '\$msg\.Power\.(\w+)')) + @([regex]::Matches((Get-FunctionText $cons 'Show-SubMenu-Power'), '\$p\.(\w+)')) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
Assert-Case 'translations: same Power keys in en-US and fr-FR, every used key exists' ($en.Count -gt 10 -and (($en -join ',') -eq ($fr -join ',')) -and $used.Count -gt 10 -and @($used | Where-Object { $en -notcontains $_ }).Count -eq 0)

# Every literal call of a guarded route in the pages, the plugin and the harness sends the header.
$missing = @()
$files = @(Get-ChildItem -LiteralPath (Join-Path $root 'website') -Recurse -File | Where-Object { $_.Extension -in '.html', '.js' }) + @(Get-Item -LiteralPath (Join-Path $root 'scripts\nonRegressionTests\test_sandbox.ps1'))
foreach ($f in $files) {
    $txt = [System.IO.File]::ReadAllText($f.FullName)
    foreach ($m in [regex]::Matches($txt, "(?:fetch\(|-Uri \()['""]?(?:http[^'""]*)?(/api/[a-z/\-]+)")) {
        if ($guarded -notcontains $m.Groups[1].Value) { continue }
        $after = $txt.Substring($m.Index, [Math]::Min(400, $txt.Length - $m.Index))
        if ($after -notmatch 'X-VRHM-Action') { $missing += ('{0}: {1}' -f $f.Name, $m.Groups[1].Value) }
    }
}
$hsPage = Get-Text 'website\headsets_settings.html'
Assert-Case ("pages: every fetch of a power route sends X-VRHM-Action" + $(if ($missing) { ' (missing: ' + ($missing -join '; ') + ')' } else { '' })) ($missing.Count -eq 0)
Assert-Case "pages: the headset power modal ('/api/' + action) and TopBar.apiPost send it" (($hsPage -match "(?s)fetch\('/api/' \+ action, \{.{0,120}'X-VRHM-Action': 'power'") -and ((Get-Text 'website\assets\topbar.js') -match "TopBar\.apiPost = function(?s).{0,200}'X-VRHM-Action': 'power'"))
Assert-Case 'plugin and harness send the header' (((Get-Text 'StreamDeck\vrhm-plugin\src\api.ts') -match '"X-VRHM-Action": "power"') -and ((Get-Text 'scripts\nonRegressionTests\test_api.ps1') -match "\['X-VRHM-Action'\] = 'power'"))
Assert-Case 'static: new files are ASCII only' (@(('modules\power_actions.ps1', 'scripts\Test-PowerApi.ps1') | Where-Object { (Get-Text $_) -match '[^\x00-\x7F]' }).Count -eq 0)

# ------------------------------------------------------------------ live (optional)
if ($BaseUrl) {
    $base = $BaseUrl.TrimEnd('/')
    function Invoke-Live([string]$Path, [string]$Method = 'POST', [string]$Body = '', [hashtable]$Headers = @{}) {
        $req = [System.Net.HttpWebRequest]::Create($base + $Path)
        $req.Method = $Method; $req.Timeout = 15000
        # -BaseUrl https://...:8443 : the certificate comes from the local CA of the tested server.
        if ($base -like 'https:*') { $req.ServerCertificateValidationCallback = { $true } }
        foreach ($k in $Headers.Keys) { if ($k -eq 'Origin') { $req.Headers.Add('Origin', $Headers[$k]) } else { $req.Headers[$k] = $Headers[$k] } }
        if ($Method -eq 'POST') {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body); $req.ContentType = 'application/json'; $req.ContentLength = $bytes.Length
            $s = $req.GetRequestStream(); $s.Write($bytes, 0, $bytes.Length); $s.Close()
        }
        try { $resp = $req.GetResponse() } catch [System.Net.WebException] { $resp = $_.Exception.Response; if (-not $resp) { throw } }
        $text = (New-Object System.IO.StreamReader($resp.GetResponseStream())).ReadToEnd()
        $out = @{ Status = [int]$resp.StatusCode; Text = $text; Cors = [string]$resp.Headers['Access-Control-Allow-Origin']; Json = $null }
        try { $out.Json = $text | ConvertFrom-Json } catch { }
        $resp.Close()
        return $out
    }
    $dry = '{"action":"restart","headsets":"all","kiosks":"all","dryRun":true}'
    $r = Invoke-Live '/api/power' -Body $dry
    Assert-Case 'live: /api/power without the header -> 403' ($r.Status -eq 403)
    $r = Invoke-Live '/api/app-restart'
    Assert-Case 'live: /api/app-restart without the header -> 403 (the app keeps running)' ($r.Status -eq 403)
    $r = Invoke-Live '/api/reboot' -Body '{"name":"NO_SUCH_HEADSET"}'
    Assert-Case 'live: /api/reboot without the header -> 403' ($r.Status -eq 403)
    $r = Invoke-Live '/api/power' -Body $dry -Headers @{ 'X-VRHM-Action' = 'power'; 'Origin' = 'http://evil.example' }
    Assert-Case 'live: foreign Origin -> 403' ($r.Status -eq 403)
    $r = Invoke-Live '/api/power' -Body '{"action":"explode","headsets":"all"}' -Headers @{ 'X-VRHM-Action' = 'power' }
    Assert-Case 'live: bad action -> 400' ($r.Status -eq 400 -and -not $r.Json.ok)
    $r = Invoke-Live '/api/power' -Body '{"action":"shutdown","host":true,"dryRun":true}' -Headers @{ 'X-VRHM-Action' = 'power' }
    Assert-Case 'live: host without confirm -> 400' ($r.Status -eq 400)
    $r = Invoke-Live '/api/power' -Body $dry -Headers @{ 'X-VRHM-Action' = 'power' }
    Assert-Case ('live: dryRun -> 200, nothing done ({0} headset(s), {1} kiosk(s) listed)' -f @($r.Json.headsets).Count, @($r.Json.kiosks).Count) ($r.Status -eq 200 -and $r.Json.ok -and $r.Json.dryRun -and $r.Json.action -eq 'restart' -and -not $r.Cors)
    $r = Invoke-Live '/api/power' -Body $dry -Headers @{ 'X-VRHM-Action' = 'power'; 'Origin' = $base }
    Assert-Case 'live: dryRun from the page of this address -> 200' ($r.Status -eq 200 -and $r.Json.ok -and $r.Json.dryRun)
    $r = Invoke-Live '/api/power' -Method 'OPTIONS'
    # 204 from the web server; the HTTPS front refuses OPTIONS itself (403).
    Assert-Case 'live: preflight of /api/power grants no CORS' ($r.Status -eq $(if ($base -like 'https:*') { 403 } else { 204 }) -and -not $r.Cors)
}

Write-Host ''
if ($script:fails -gt 0) { Write-Host ("{0} of {1} case(s) FAILED" -f $script:fails, $script:count) -ForegroundColor Red; exit 1 }
Write-Host ("All {0} cases passed" -f $script:count) -ForegroundColor Green
exit 0
