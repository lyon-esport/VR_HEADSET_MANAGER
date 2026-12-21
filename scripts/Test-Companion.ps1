<#
.SYNOPSIS
    Headset-free tests of the VRHM Companion server side (companion-hardening T5.1).

.DESCRIPTION
    Every database and network call is replaced by an in-memory fake, so nothing here needs a
    headset, a database or a running app:
    - token: created once, race-safe (another runspace inserting first wins), constant-time compare.
    - POST /api/companion/telemetry handler (Invoke-RouteCompaniontelemetry) driven with a fake
      request: 401 without / with a wrong token (tokenEpoch returned, failure recorded), 400 with no
      serial, 404 for an unknown serial, the address fallback for an "aid-" serial, per-field merge,
      explicit null = known absent, requestFull on a new run / seq gap, the 200 ms rate guard.
    - telemetry row and freshness: merge, withdraw ('unknown'), stale window, keepalive-only document.
    - 401 records (count window, foreign epoch), push counters and token drift, server config.
    - Set-HeadsetInfoFromCompanion string formats, version compare, ownership mapping.
    - OpenHaptic Bridge accessories: list / [] / null through the push route and the info record, normalisation.
    - Install-VrhmCompanion step list with a fake device (Meta TLS, Pico forced CLASSIC, WiFi target,
      failed install, failed grant, auto-approve, allowlist reset).
    - Auto-approve backend (T4.2): fingerprint parsing, read and change of the allowlist against a
      fake companion, and the default token of Invoke-CompanionPost.
    - Automatic install / update (ADR-0054): Get-CompanionAutoUpdateDecision, the parser of the headset
      state, the install lock, the silent install, and Update-HeadsetCompanion against a fake headset.
    - Config: Test-AdbWifiModeConfig info_source, and the telemetry_stale_sec floor of Get-Config.
    Prints PASS/FAIL per case; exit 1 when any case fails.

.EXAMPLE
    .\scripts\Test-Companion.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'modules\utils.ps1')
. (Join-Path $root 'modules\adb_wifi_modes.ps1')
. (Join-Path $root 'modules\adb_transport.ps1')
. (Join-Path $root 'modules\companion_api.ps1')
. (Join-Path $root 'modules\companion_update.ps1')
. (Join-Path $root 'modules\openhaptic_bridge.ps1')
. (Join-Path $root 'modules\Pode_WebServer\routes\routes_usb.ps1')

$script:fails = 0
$script:count = 0
function Assert-Case([string]$Name, [bool]$Condition, [string]$Detail = '') {
    $script:count++
    if ($Condition) { Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fails++; Write-Host ("[FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

# ------------------------------------------------------------------ fakes
function Write-Log { param($Message, $Level) }
function Get-MessageString { param([string]$Key, [string]$Fallback = '') return $Fallback }

$script:kv = @{}
function Set-DbKeyValue { param([string]$Key, $Value) $script:kv[$Key] = (ConvertTo-Json -InputObject $Value -Depth 12 -Compress) }
function Get-DbKeyValue { param([string]$Key, $Default = $null) if ($script:kv.ContainsKey($Key)) { return ($script:kv[$Key] | ConvertFrom-Json) } else { return $Default } }
function Remove-DbKeyValue { param([string]$Key) [void]$script:kv.Remove($Key) }
$script:raceToken = ''
function Invoke-DbNonQuery {
    param([string]$Name, [hashtable]$Parameters)
    if ($Name -ne 'kv.insert_if_absent') { throw "unexpected query $Name" }
    # Simulates another runspace inserting the row between our read and our insert.
    if ($script:raceToken -and $Parameters.key -eq 'companion_token') {
        $script:kv['companion_token'] = (ConvertTo-Json -Compress -InputObject ([PSCustomObject]@{ token = $script:raceToken; at = 'x' }))
        $script:raceToken = ''
    }
    if (-not $script:kv.ContainsKey($Parameters.key)) { $script:kv[$Parameters.key] = [string]$Parameters.value_json; return 1 }
    return 0
}
function Invoke-DbTransaction { param([scriptblock]$Script) return (& $Script) }
function Reset-CompanionMemo {
    $script:CompanionTokenCache = $null; $script:CompanionEpochMemo = $null
    $script:CompanionTelemetryMemo = $null; $script:CompanionPushStats = $null; $script:CompanionBootUrl = $null
}

# ------------------------------------------------------------------ token
$script:kv = @{}; Reset-CompanionMemo
$t1 = Get-CompanionToken
Assert-Case 'token: created as 32 hex chars' ($t1 -match '^[0-9a-f]{32}$') ("got '{0}'" -f $t1)
$script:CompanionTokenCache = $null
Assert-Case 'token: re-read from the store, not re-created' ((Get-CompanionToken) -eq $t1)
$script:kv = @{}; Reset-CompanionMemo
$script:raceToken = 'ffffffffffffffffffffffffffffffff'
Assert-Case 'token: another runspace inserting first wins (race-safe)' ((Get-CompanionToken) -eq 'ffffffffffffffffffffffffffffffff')
Assert-Case 'token compare: equal' (Test-CompanionTokenMatch -Expected 'abc' -Sent 'abc')
Assert-Case 'token compare: different' (-not (Test-CompanionTokenMatch -Expected 'abc' -Sent 'abd'))
Assert-Case 'token compare: case-sensitive' (-not (Test-CompanionTokenMatch -Expected 'abc' -Sent 'ABC'))
Assert-Case 'token compare: other length' (-not (Test-CompanionTokenMatch -Expected 'abc' -Sent 'abcd'))
Assert-Case 'token compare: empty expected never matches' (-not (Test-CompanionTokenMatch -Expected '' -Sent ''))
Assert-Case 'token compare: no token sent' (-not (Test-CompanionTokenMatch -Expected 'abc' -Sent $null))

# ------------------------------------------------------------------ telemetry route (fake request)
$script:known = @(
    [PSCustomObject]@{ ID = 3; Name = 'Q3 RED'; SerialNumber = '2G0YC5ZG1W00ZJ'; IPAddress = '192.168.1.244'; Brand = 'Oculus' },
    [PSCustomObject]@{ ID = 4; Name = 'P4U'; SerialNumber = 'PA9410MGG2190063W'; IPAddress = '192.168.1.239'; Brand = 'Pico' }
)
function Get-KnownHeadsetsCached { return $script:known }
function Test-CompanionHeadsetHot { param([int]$HeadsetId) return $false }
function Close-HttpResponse { param($Response) }
$script:sent = $null
function Send-JsonResponse { param($Response, $Body, [int]$StatusCode = 200) $script:sent = @{ Code = $StatusCode; Body = $Body } }
$script:body = ''
function Read-RequestBody { param($Request, $Response, [int]$MaxBytes = 65536) return $script:body }
$script:appsIngest = 0
function Update-InstalledAppsCacheFromList { param([int]$HeadsetId, $Apps) $script:appsIngest++; return @($Apps).Count }
function Update-InstalledAppsCacheDelta { param([int]$HeadsetId, $Add, $Remove) return 1 }

function Invoke-FakeTelemetryPush {
    param([hashtable]$Body, [string]$Token, [string]$From = '192.168.1.244', [string]$Epoch = '')
    $h = @{}
    if ($Token) { $h['X-VRHM-Token'] = $Token }
    if ($Epoch) { $h['X-VRHM-Token-Epoch'] = $Epoch }
    $script:body = (ConvertTo-Json -InputObject $Body -Depth 8 -Compress)
    $req = [PSCustomObject]@{
        Headers = $h; ContentLength64 = $script:body.Length
        RemoteEndPoint = [PSCustomObject]@{ Address = [System.Net.IPAddress]::Parse($From) }
    }
    $script:sent = $null
    Invoke-RouteCompaniontelemetry -Context ([PSCustomObject]@{ Request = $req; Response = [PSCustomObject]@{} })
    return $script:sent
}

$script:kv = @{}; Reset-CompanionMemo
$tok = Get-CompanionToken
$global:Companion_report_interval_sec = 1
$global:Companion_telemetry_stale_sec = 10

$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; battery = 80 } -Token ''
Assert-Case 'route: no token -> 401' ($r -and $r.Code -eq 401) ("got {0}" -f $(if ($r) { $r.Code } else { 'nothing' }))
Assert-Case 'route: 401 carries tokenEpoch, no secret' ($r.Body.tokenEpoch -eq 1 -and -not $r.Body.ContainsKey('token'))
Assert-Case 'route: 401 recorded for the headset' ((Get-DbKeyValue -Key 'companion_auth_fail_3').count -eq 1)
$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; battery = 80 } -Token 'wrongwrongwrongwrongwrongwrong12'
Assert-Case 'route: wrong token -> 401' ($r.Code -eq 401)
Assert-Case 'route: second 401 counted in the window' ((Get-DbKeyValue -Key 'companion_auth_fail_3').count -eq 2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ' } -Token 'x' -Epoch '7'
Assert-Case 'route: newer sent epoch -> marked foreign' ([bool](Get-DbKeyValue -Key 'companion_auth_fail_3').foreign)
$r = Invoke-FakeTelemetryPush -Body @{ battery = 80 } -Token $tok
Assert-Case 'route: no serial -> 400' ($r.Code -eq 400)
$r = Invoke-FakeTelemetryPush -Body @{ serial = 'UNKNOWN123'; battery = 80 } -Token $tok -From '10.9.9.9'
Assert-Case 'route: unknown serial -> 404' ($r.Code -eq 404 -and $r.Body.error -eq 'unknown serial')

$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; proto = 2; run = 'r1'; seq = 1; full = $true; battery = 81; charging = $true; temp = 31.5; cap = @{ brand = 'Oculus'; family = 'meta'; hasTls = $true; keepaliveSec = 5 } } -Token $tok
Assert-Case 'route: valid full push -> 200 with server config' ($r.Code -eq 200 -and $r.Body.ok -and $r.Body.proto -eq 2 -and $r.Body.id -eq 3)
Assert-Case 'route: full push does not ask for a full' (-not $r.Body.requestFull)
$doc = Get-DbKeyValue -Key 'companion_telemetry_3'
Assert-Case 'route: row stored with fields and cap' ($doc.battery -eq 81 -and $doc.temp -eq 31.5 -and $doc.cap.family -eq 'meta' -and $doc.idMatch -eq 'serial')

$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; proto = 2; run = 'r1'; seq = 2; battery = 79 } -Token $tok
Assert-Case 'route: push within 200 ms is rate-guarded (not stored)' ($r.Code -eq 200 -and (Get-DbKeyValue -Key 'companion_telemetry_3').battery -eq 81 -and $r.Body.intervalSec -ge 2)
$script:CompanionPushStats[3].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; proto = 2; run = 'r1'; seq = 2; battery = 79; temp = $null } -Token $tok
$doc = Get-DbKeyValue -Key 'companion_telemetry_3'
Assert-Case 'route: partial push merges (charging kept)' ($doc.battery -eq 79 -and $doc.charging -eq $true)
Assert-Case 'route: explicit null = known absent' (@($doc.absent) -contains 'temp' -and $null -eq $doc.temp)
$script:CompanionPushStats[3].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; proto = 2; run = 'r1'; seq = 9; battery = 78 } -Token $tok
Assert-Case 'route: seq gap -> requestFull' ([bool]$r.Body.requestFull)
$script:CompanionPushStats[3].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = '2G0YC5ZG1W00ZJ'; proto = 2; run = 'r2'; seq = 1; battery = 77 } -Token $tok
Assert-Case 'route: new run, partial push -> requestFull' ([bool]$r.Body.requestFull)
Assert-Case 'route: new run replaces the field set' ($null -eq (Get-DbKeyValue -Key 'companion_telemetry_3').charging)

$r = Invoke-FakeTelemetryPush -Body @{ serial = 'aid-1234abcd'; proto = 2; run = 'p1'; seq = 1; full = $true; battery = 55 } -Token $tok -From '192.168.1.239'
Assert-Case 'route: aid- serial matched by sender address' ($r.Code -eq 200 -and $r.Body.id -eq 4 -and (Get-DbKeyValue -Key 'companion_telemetry_4').idMatch -eq 'address')
$script:CompanionPushStats[4].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$before = $script:appsIngest
$r = Invoke-FakeTelemetryPush -Body @{ serial = 'PA9410MGG2190063W'; proto = 2; run = 'p1'; seq = 2; appsSig = 'sig1'; apps = @(@{ pkg = 'com.x'; version = '1' }) } -Token $tok -From '192.168.1.239'
Assert-Case 'route: apps list ingested once, signature returned' ($script:appsIngest -eq $before + 1 -and $r.Body.appsSig -eq 'sig1' -and $r.Body.apps -eq 1)

# OpenHaptic Bridge accessories: a list, [] (OHB running, nothing paired) and null (OHB unreachable) stay distinct.
$accOne = @(@{ id = 'protube:100000001'; brand = 'protube'; type = 'gun'; name = 'ProVolver'; model = 'ProVolver'; serial = $null; connected = $true; battery = 64; zones = @('gun.right') })
$script:CompanionPushStats[4].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = 'PA9410MGG2190063W'; proto = 2; run = 'p1'; seq = 3; accessories = $accOne } -Token $tok -From '192.168.1.239'
$doc = Get-DbKeyValue -Key 'companion_telemetry_4'
Assert-Case 'accessories: a one-element list is stored as an array' ($r.Code -eq 200 -and @($doc.accessories).Count -eq 1 -and $doc.accessories[0].id -eq 'protube:100000001' -and @($doc.accessories[0].zones).Count -eq 1)
$ct = Get-CompanionTelemetry -HeadsetId 4
# Full info shape: the stored document still carries battery = 55 from an earlier push, and a record
# without Battery makes Set-HeadsetInfoFromCompanion throw (swallowed) before it reaches accessories.
$info = [PSCustomObject]@{ Battery = '-'; Charging = $false; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '-'; GpuTemp = '-'; SkinTemp = '-'; BatteryControllerLeft = '-'; BatteryControllerRight = '-'; Accessories = $null; AccessoriesSource = '' }
Set-HeadsetInfoFromCompanion -Info $info -Telemetry $ct
Assert-Case 'accessories: record carries the normalised list' (@($info.Accessories).Count -eq 1 -and $info.Accessories[0].type -eq 'gun' -and $info.Accessories[0].battery -eq 64 -and $info.Accessories[0].serial -eq '' -and $info.AccessoriesSource -eq 'companion')
$script:CompanionPushStats[4].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = 'PA9410MGG2190063W'; proto = 2; run = 'p1'; seq = 4; accessories = @() } -Token $tok -From '192.168.1.239'
$doc = Get-DbKeyValue -Key 'companion_telemetry_4'
Assert-Case 'accessories: [] is stored as present and empty, not absent' (@($doc.absent) -notcontains 'accessories' -and $null -ne $doc.accessories -and @($doc.accessories).Count -eq 0)
$ct = Get-CompanionTelemetry -HeadsetId 4
Set-HeadsetInfoFromCompanion -Info $info -Telemetry $ct
Assert-Case 'accessories: [] gives an empty list on the record' ($null -ne $info.Accessories -and @($info.Accessories).Count -eq 0 -and (@($ct._fresh) -contains 'accessories'))
$script:CompanionPushStats[4].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = 'PA9410MGG2190063W'; proto = 2; run = 'p1'; seq = 5; accessories = $null } -Token $tok -From '192.168.1.239'
$doc = Get-DbKeyValue -Key 'companion_telemetry_4'
$ct = Get-CompanionTelemetry -HeadsetId 4
Set-HeadsetInfoFromCompanion -Info $info -Telemetry $ct
Assert-Case 'accessories: null = known absent, record list is $null' (@($doc.absent) -contains 'accessories' -and $null -eq $info.Accessories)

# Normalisation of OHB devices (fake ids and serials only).
$norm = ConvertTo-HeadsetAccessoryList -Raw @(
    [PSCustomObject]@{ id = 'bhaptics:AA:BB:CC:00:00:01'; brand = 'bhaptics'; type = 'vest'; name = 'Vest'; model = 'X40'; serial = 'S1'; address = 'AA'; connected = $true; battery = 130; maxPower = 5; zones = @('vest.front', 'vest.back') },
    [PSCustomObject]@{ id = 'bhaptics:AA:BB:CC:00:00:02'; brand = 'bhaptics'; type = $null; name = $null; model = 'Tactosy'; serial = $null; connected = $false; battery = $null; zones = $null },
    [PSCustomObject]@{ id = 'bad id with spaces'; brand = 'x' },
    $null
)
Assert-Case 'accessories: invalid ids and nulls dropped, list sorted' (@($norm).Count -eq 2 -and $norm[0].id -eq 'bhaptics:AA:BB:CC:00:00:01')
Assert-Case 'accessories: battery clamped, type unknown, zones array' ($norm[0].battery -eq 100 -and $norm[1].type -eq 'unknown' -and $null -eq $norm[1].battery -and @($norm[1].zones).Count -eq 0 -and @($norm[0].zones).Count -eq 2)
# Real OHB shape: bHaptics ids by body position ('bhaptics:vest', 'bhaptics:arm.left'), two vests sharing one id.
$pos = ConvertTo-HeadsetAccessoryList -Raw @(
    [PSCustomObject]@{ id = 'bhaptics:vest'; brand = 'bhaptics'; type = 'vest'; name = 'X40'; address = 'aa:bb:cc:00:00:01'; connected = $true; battery = 95 },
    [PSCustomObject]@{ id = 'bhaptics:vest'; brand = 'bhaptics'; type = 'vest'; name = 'X16'; address = 'AA:BB:CC:00:00:03'; connected = $false; battery = $null },
    [PSCustomObject]@{ id = 'bhaptics:arm.left'; brand = 'bhaptics'; type = 'arm'; name = 'Sleeve L'; address = $null; connected = $false; battery = $null }
)
Assert-Case 'accessories: two vests with one OHB id are keyed by address, dotted ids kept' (@($pos).Count -eq 3 -and $pos[0].id -eq 'bhaptics:AA:BB:CC:00:00:01' -and $pos[1].id -eq 'bhaptics:AA:BB:CC:00:00:03' -and $pos[2].id -eq 'bhaptics:arm.left')
Assert-Case 'accessories: a dotted id is a valid metric key' ((Test-AccessoryMetricKey -Metric 'acc:bhaptics:arm.left') -eq 'bhaptics:arm.left')
# ohbId is OHB's own id (shared by the two vests), whatever the VRHM id is re-keyed to; '' when OHB's id is not valid.
Assert-Case 'accessories: ohbId keeps the raw OHB id when the id is re-keyed by address' ($pos[0].ohbId -eq 'bhaptics:vest' -and $pos[1].ohbId -eq 'bhaptics:vest' -and $pos[0].id -ne $pos[1].id -and $pos[2].ohbId -eq 'bhaptics:arm.left')
$badRaw = ConvertTo-HeadsetAccessory -Raw ([PSCustomObject]@{ id = 'vest'; brand = 'bhaptics'; type = 'vest'; name = 'X'; address = 'AA:BB:CC:00:00:21'; connected = $true })
Assert-Case 'accessories: an invalid OHB id gives an empty ohbId (no Ping) but the address key still works' ($badRaw.id -eq 'bhaptics:AA:BB:CC:00:00:21' -and $badRaw.ohbId -eq '')
# Ping body: the OHB name is added only for an OHB id shared by several devices.
$b1 = New-OpenHapticPingBody -OhbId 'protube:100000001' -Name 'ProVolver' | ConvertFrom-Json
Assert-Case 'ping body: unique OHB id sends the device only' ($b1.device -eq 'protube:100000001' -and -not $b1.PSObject.Properties['name'])
$b2 = New-OpenHapticPingBody -OhbId 'bhaptics:vest' -Name 'Vest 1' -Duplicate | ConvertFrom-Json
Assert-Case 'ping body: duplicated OHB id sends device and OHB name' ($b2.device -eq 'bhaptics:vest' -and $b2.name -eq 'Vest 1')
$b3 = New-OpenHapticPingBody -OhbId 'bhaptics:vest' -Duplicate | ConvertFrom-Json
Assert-Case 'ping body: duplicated id without a name sends the device only' ($b3.device -eq 'bhaptics:vest' -and -not $b3.PSObject.Properties['name'])
$pg = Invoke-OpenHapticPing -Device 'FAKESERIAL1' -OhbId 'bad id'
Assert-Case 'ping: an invalid OHB id is refused before any adb call' (-not $pg.ok -and $pg.error -eq 'invalid device id')
# Devices untested on hardware (Tactosy hands/feet/arms, Tactal, OWO): synthetic OHB shapes, type aliases.
$untested = ConvertTo-HeadsetAccessoryList -Raw @(
    [PSCustomObject]@{ id = 'bhaptics:hand.left'; brand = 'bhaptics'; type = 'hand'; name = 'Tactosy for Hands L'; address = 'AA:BB:CC:00:00:11'; connected = $true; battery = 77 },
    [PSCustomObject]@{ id = 'bhaptics:foot.right'; brand = 'bhaptics'; type = 'foot'; name = 'Tactosy for Feet R'; address = 'AA:BB:CC:00:00:12'; connected = $true; battery = 12 },
    [PSCustomObject]@{ id = 'bhaptics:head'; brand = 'bhaptics'; type = 'face'; name = 'Tactal'; address = 'AA:BB:CC:00:00:14'; connected = $true; battery = 55 },
    [PSCustomObject]@{ id = 'owo:jacket'; brand = 'owo'; type = 'jacket'; name = 'OWO Skin'; address = $null; connected = $true; battery = $null }
)
$byName = @{}; foreach ($a in $untested) { $byName[$a.name] = $a }
Assert-Case 'accessories: Tactosy hands/feet keep their type and are keyed by address' ($byName['Tactosy for Hands L'].type -eq 'hand' -and $byName['Tactosy for Hands L'].id -eq 'bhaptics:AA:BB:CC:00:00:11' -and $byName['Tactosy for Feet R'].type -eq 'foot')
Assert-Case 'accessories: Tactal face -> head, OWO jacket -> vest with no battery' ($byName['Tactal'].type -eq 'head' -and $byName['OWO Skin'].type -eq 'vest' -and $byName['OWO Skin'].id -eq 'owo:jacket' -and $null -eq $byName['OWO Skin'].battery -and $byName['OWO Skin'].connected)
$none = ConvertTo-HeadsetAccessoryList -Raw @()
Assert-Case 'accessories: an empty list stays an array, not $null' ($null -ne $none -and @($none).Count -eq 0)
Assert-Case 'accessories: metric key check' ((Test-AccessoryMetricKey -Metric 'acc:protube:100000001') -eq 'protube:100000001' -and -not (Test-AccessoryMetricKey -Metric 'acc:../x') -and -not (Test-AccessoryMetricKey -Metric 'battery'))
$norm2 = ConvertTo-HeadsetAccessoryList -Raw @([PSCustomObject]@{ id = 'bhaptics:AA:BB:CC:00:00:01'; brand = 'bhaptics'; type = 'vest'; name = 'Vest'; model = 'X40'; serial = 'S1'; connected = $true; battery = 50; zones = @('vest.front', 'vest.back') })
Assert-Case 'accessories: signature changes with the battery, empty for $null' ((Get-HeadsetAccessorySignature -Accessories $norm) -ne (Get-HeadsetAccessorySignature -Accessories $norm2) -and (Get-HeadsetAccessorySignature -Accessories $null) -eq '')
$script:CompanionPushStats[4].LastProcessedUtc = [datetime]::UtcNow.AddSeconds(-2)
$r = Invoke-FakeTelemetryPush -Body @{ serial = 'PA9410MGG2190063W'; proto = 2; run = 'p1'; seq = 3; appsSig = 'sig1'; apps = @(@{ pkg = 'com.x'; version = '1' }) } -Token $tok -From '192.168.1.239'
Assert-Case 'route: same apps signature -> no second ingest' ($script:appsIngest -eq $before + 1)
$st = Get-CompanionPushStats -HeadsetId 3
Assert-Case 'route: push counters (ok + dropped + 401)' ($st.Count -ge 4 -and $st.Dropped -eq 1 -and $st.N401 -eq 3) ("count={0} dropped={1} 401={2}" -f $st.Count, $st.Dropped, $st.N401)

# ------------------------------------------------------------------ freshness
$script:kv = @{}; Reset-CompanionMemo
[void](Update-CompanionTelemetryRow -HeadsetId 5 -Push @{ Proto = 2; Run = 'a'; Seq = 1; Full = $true; Fields = @{ battery = 50; cpuTemp = 40.2; ctrlLeft = $null } })
$t = Get-CompanionTelemetry -HeadsetId 5
Assert-Case 'fresh: values and _fresh list' ($t -and $t.battery -eq 50 -and @($t._fresh) -contains 'cpuTemp' -and @($t._fresh) -contains 'ctrlLeft')
Assert-Case 'fresh: known-absent listed in _absent' (@($t._absent) -contains 'ctrlLeft')
[void](Update-CompanionTelemetryRow -HeadsetId 5 -Push @{ Proto = 2; Run = 'a'; Seq = 2; Full = $false; Fields = @{}; Unknown = @('cpuTemp') })
$script:CompanionTelemetryMemo = $null
$t = Get-CompanionTelemetry -HeadsetId 5
Assert-Case 'fresh: withdrawn field no longer fresh' (@($t._fresh) -notcontains 'cpuTemp' -and $t.battery -eq 50)
$d = Get-DbKeyValue -Key 'companion_telemetry_5'; $d.at = [datetime]::UtcNow.AddSeconds(-30).ToString('o'); Set-DbKeyValue -Key 'companion_telemetry_5' -Value $d
$script:CompanionTelemetryMemo = $null
Assert-Case 'fresh: push older than stale window -> $null' ($null -eq (Get-CompanionTelemetry -HeadsetId 5))
Assert-Case 'fresh: -MaxAgeSec widens the window' ($null -ne (Get-CompanionTelemetry -HeadsetId 5 -MaxAgeSec 60))
$script:kv['companion_telemetry_6'] = (ConvertTo-Json -Compress -InputObject ([PSCustomObject]@{ proto = 2; run = 'k'; seq = 1; absent = @(); at = [datetime]::UtcNow.ToString('o') }))
$script:CompanionTelemetryMemo = $null
Assert-Case 'fresh: keepalive-only document is not fresh' ($null -eq (Get-CompanionTelemetry -HeadsetId 6))
$d = Get-DbKeyValue -Key 'companion_telemetry_5'; $d.at = [datetime]::UtcNow.AddSeconds(-15).ToString('o'); $d | Add-Member -NotePropertyName cap -NotePropertyValue ([PSCustomObject]@{ keepaliveSec = 8 }) -Force; Set-DbKeyValue -Key 'companion_telemetry_5' -Value $d
$script:CompanionTelemetryMemo = $null
Assert-Case 'fresh: window stretched to 2.5 x keepaliveSec' ($null -ne (Get-CompanionTelemetry -HeadsetId 5))

# ------------------------------------------------------------------ auth failures / drift / config
$script:kv = @{}; Reset-CompanionMemo
$a = Register-CompanionAuthFailure -HeadsetId 7 -SentEpoch '1'
Assert-Case 'auth: first failure counted, not foreign' ($a.Count -eq 1 -and -not $a.Foreign)
$row = Get-DbKeyValue -Key 'companion_auth_fail_7'; $row.firstAt = [datetime]::UtcNow.AddMinutes(-3).ToString('o'); Set-DbKeyValue -Key 'companion_auth_fail_7' -Value $row
Assert-Case 'auth: count restarts after 2 min' ((Register-CompanionAuthFailure -HeadsetId 7).Count -eq 1)
1..3 | ForEach-Object { Add-CompanionPushStat -HeadsetId 8 -Kind '401' }
Assert-Case 'drift: 3 rejected pushes in 2 min -> TokenDrift' ((Get-CompanionPushStats -HeadsetId 8).TokenDrift)
Add-CompanionPushStat -HeadsetId 8 -Kind ok -HandlerMs 3
Assert-Case 'drift: an accepted push clears it' (-not (Get-CompanionPushStats -HeadsetId 8).TokenDrift)
Assert-Case 'rate guard: right after a push' (Test-CompanionPushTooSoon -HeadsetId 8)
Assert-Case 'rate guard: unknown headset never too soon' (-not (Test-CompanionPushTooSoon -HeadsetId 99))
$global:Companion_report_interval_sec = 3; $global:Companion_full_resend_min = 500
$c = Get-CompanionServerConfig -HeadsetId 8 -Slow
Assert-Case 'server config: -Slow doubles the interval' ($c.intervalSec -eq 6)
Assert-Case 'server config: full resend clamped to 60 min' ($c.fullResendMin -eq 60)
$global:Companion_full_resend_min = 0
Assert-Case 'server config: full resend floor 1 min' ((Get-CompanionServerConfig -HeadsetId 8).fullResendMin -eq 1)
Remove-Variable -Name Companion_full_resend_min -Scope Global
$global:Companion_report_interval_sec = 1

$script:kv = @{}; Reset-CompanionMemo
Assert-Case 'bootstrap: never pushed -> needed' (Test-CompanionBootstrapNeeded -HeadsetId 9 -IP '10.0.0.9' -ReportUrl 'http://a/x')
Set-DbKeyValue -Key 'companion_telemetry_9' -Value ([PSCustomObject]@{ proto = 2; at = [datetime]::UtcNow.ToString('o') })
$script:CompanionTelemetryMemo = $null
Assert-Case 'bootstrap: proto 2 recent push -> not needed' (-not (Test-CompanionBootstrapNeeded -HeadsetId 9 -IP '10.0.0.9' -ReportUrl 'http://a/x'))
Assert-Case 'bootstrap: server URL changed -> needed' (Test-CompanionBootstrapNeeded -HeadsetId 9 -IP '10.0.0.9' -ReportUrl 'http://b/x')

# ------------------------------------------------------------------ record formats, versions, ownership
$info = [PSCustomObject]@{ Battery = '-'; Charging = $false; ChargingWattage = '-'; BatteryPower = '-'; Temp = '-'; CpuTemp = '-'; GpuTemp = '-'; SkinTemp = '-'; BatteryControllerLeft = '-'; BatteryControllerRight = '-' }
Set-HeadsetInfoFromCompanion -Info $info -Telemetry ([PSCustomObject]@{ battery = 87; charging = $true; sourceW = 15.04; battW = 250; temp = 36.42; ctrlLeft = 90; ctrlRight = $null; _absent = @('ctrlRight') })
Assert-Case 'record: battery "87 %"' ($info.Battery -eq '87 %')
Assert-Case 'record: temperature invariant "36.4"' ($info.Temp -eq '36.4')
Assert-Case 'record: power source "15"' ($info.ChargingWattage -eq '15') ("got '{0}'" -f $info.ChargingWattage)
Assert-Case 'record: battery power clamped to 100.0' ($info.BatteryPower -eq '100.0')
Assert-Case 'record: controller "90 %", absent one "-"' ($info.BatteryControllerLeft -eq '90 %' -and $info.BatteryControllerRight -eq '-')
Set-HeadsetInfoFromCompanion -Info $info -Telemetry ([PSCustomObject]@{ charging = $false; wattage = 4.5 })
Assert-Case 'record: unplugged -> source 0, legacy wattage signed negative' ($info.ChargingWattage -eq '0' -and $info.BatteryPower -eq '-4.5')
Assert-Case 'version: older' ((Get-CompanionVersionState -Installed '1.4.2' -Available '1.4.10') -eq 'older')
Assert-Case 'version: newer' ((Get-CompanionVersionState -Installed 'v1.5' -Available '1.4.9') -eq 'newer')
Assert-Case 'version: unknown side -> ok' ((Get-CompanionVersionState -Installed '' -Available '1.4.9') -eq 'ok')
$h = [PSCustomObject]@{ ok = $true; version = '1.4.5'; versionCode = 17; reportHost = '10.0.0.1:8080' }
Assert-Case 'owner: no /health -> unreachable' ((ConvertTo-CompanionOwnership -HealthCode 0).State -eq 'unreachable')
Assert-Case 'owner: 401 with our token -> foreign' ((ConvertTo-CompanionOwnership -HealthCode 200 -StatusCode 401 -Health $h).State -eq 'foreign')
$o = ConvertTo-CompanionOwnership -HealthCode 200 -StatusCode 200 -Health $h -Status ([PSCustomObject]@{ reportUrl = 'http://10.0.0.2:8080/api/companion/telemetry' }) -OurUrl 'http://10.0.0.1:8080/api/companion/telemetry'
Assert-Case 'owner: 200 -> ours (stale address noted)' ($o.State -eq 'ours' -and $o.Reason -match 'stale' -and $o.VersionCode -eq 17)

# ------------------------------------------------------------------ Install-VrhmCompanion (fake device)
$tmpApk = Join-Path $env:TEMP ('vrhm_test_companion_{0}.apk' -f $PID)
[IO.File]::WriteAllText($tmpApk, 'x')
$global:adbPath = $PSCommandPath
$global:CompanionAPK = $tmpApk
$global:CompanionPackageName = 'com.vrheadsetmanager.companion'
$global:CompanionApproveService = 'com.vrheadsetmanager.companion/com.vrheadsetmanager.companion.ApproveService'
$global:ADB_wifi_classic_enabled = $true; $global:ADB_wifi_tls_enabled = $true; $global:ADB_wifi_preferred_mode = 'tls'
$script:adbCalls = New-Object System.Collections.ArrayList
$script:cmdCalls = New-Object System.Collections.ArrayList
$script:failAdb = ''
$script:fakeBrand = 'Oculus'
function Invoke-AdbCmd {
    param($Device, [string]$Command, [switch]$ShellScript, [string]$adb, [int]$TimeoutSeconds = 0, [switch]$SilentOnFail)
    [void]$script:adbCalls.Add($Command)
    if ($Command -like 'dumpsys activity services *') { return @('  * ServiceRecord{1 u0 com.vrheadsetmanager.companion/.CompanionService}') }
    if ($script:failAdb -and $Command -match $script:failAdb) { return $false }
    if ($Command -like 'install *') { return @('Performing Streamed Install', 'Success') }
    if ($Command -like 'settings get secure enabled_accessibility_services') { return @('null') }
    return @('ok')
}
function Invoke-CompanionCmd { param($Device, [string]$Cmd, [string[]]$Extra = @(), [string]$adb) [void]$script:cmdCalls.Add(($Cmd + ' ' + ($Extra -join ' ')).Trim()); return $true }
function Get-HeadsetBrandModel { param($Device, [string]$adb, [switch]$IncludeSerial) return @{ Brand = $script:fakeBrand; Model = 'Quest 3'; Serial = '2G0YC5ZG1W00ZJ' } }
function Get-VrhmAdbKeyFingerprint { return '4B:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB' }
function ConvertTo-DiagShellQuoted { param([string]$Text) return "'" + $Text + "'" }
function Reset-InstallFakes { $script:adbCalls.Clear(); $script:cmdCalls.Clear(); $script:failAdb = '' }
$usbDev  = [PSCustomObject]@{ DeviceId = '2G0YC5ZG1W00ZJ'; ConnectionType = 'USB' }
$wifiDev = [PSCustomObject]@{ DeviceId = '192.168.1.244:5555'; ConnectionType = 'WiFi' }
$script:kv = @{}; Reset-CompanionMemo

Reset-InstallFakes
$i = Install-VrhmCompanion -Device $usbDev -Mode TLS
$names = @($i.Steps | ForEach-Object { $_.Name })
Assert-Case 'install Meta TLS: all steps ok' ($i.Ok) ("error: {0}" -f $i.Error)
Assert-Case 'install Meta TLS: step list' (($names -join ',') -eq 'install,grant WRITE_SECURE_SETTINGS,grant POST_NOTIFICATIONS,grant RECORD_AUDIO,grant GET_USAGE_STATS,battery allowlist,accessibility,token,serial,allowlist,mode,a11y bind,start,verify') ($names -join ',')
Assert-Case 'install Meta TLS: fleet token provisioned' (@($script:cmdCalls) -contains ('settoken --es token ' + (Get-CompanionToken)))
Assert-Case 'install Meta TLS: adb serial provisioned' (@($script:cmdCalls) -contains 'setserial --es serial 2G0YC5ZG1W00ZJ')
Assert-Case 'install Meta TLS: this PC key trusted' (@($script:cmdCalls) -contains 'trust_add --es fp 4B:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB')
Assert-Case 'install Meta TLS: mode TLS, no tcpip' (@($script:cmdCalls) -contains 'setmode --es mode TLS' -and @($script:cmdCalls) -notcontains 'forceclassic')
Assert-Case 'install Meta TLS: accessibility appended' (@($script:adbCalls | Where-Object { $_ -like 'settings put secure enabled_accessibility_services*ApproveService*' }).Count -eq 1)

Reset-InstallFakes; $script:fakeBrand = 'Pico'
$i = Install-VrhmCompanion -Device $usbDev
Assert-Case 'install Pico: TLS refused, CLASSIC forced' ($i.Mode -eq 'CLASSIC' -and @($i.Steps | Where-Object { $_.Name -eq 'mode forced' }).Count -eq 1)
Assert-Case 'install Pico USB: tcpip opened (forceclassic)' (@($script:cmdCalls) -contains 'forceclassic')
Reset-InstallFakes
$i = Install-VrhmCompanion -Device $wifiDev -Mode CLASSIC
$tcp = @($i.Steps | Where-Object { $_.Name -eq 'classic tcpip' })[0]
Assert-Case 'install over WiFi: tcpip skipped (step ok)' ($tcp -and $tcp.Ok -and @($script:cmdCalls) -notcontains 'forceclassic')
$script:fakeBrand = 'Oculus'

Reset-InstallFakes; $script:failAdb = '^install '
$i = Install-VrhmCompanion -Device $usbDev -Mode TLS
Assert-Case 'install fails: stops after the install step' (-not $i.Ok -and @($i.Steps).Count -eq 1 -and @($script:cmdCalls).Count -eq 0)
Reset-InstallFakes; $script:failAdb = 'POST_NOTIFICATIONS'
$i = Install-VrhmCompanion -Device $usbDev -Mode TLS
Assert-Case 'grant fails: other steps still run, error names it' (-not $i.Ok -and @($i.Steps).Count -ge 12 -and $i.Error -match 'grant POST_NOTIFICATIONS')
Reset-InstallFakes
$i = Install-VrhmCompanion -Device $usbDev -Mode TLS -AutoApprove -ResetAllowlist
$clearAt = [array]::IndexOf(@($script:cmdCalls), 'trust_clear')
$addAt = [array]::IndexOf(@($script:cmdCalls), 'trust_add --es fp 4B:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB')
Assert-Case 'install -ResetAllowlist: clear before add' ($clearAt -ge 0 -and $addAt -gt $clearAt)
Assert-Case 'install -AutoApprove: approve_on sent' (@($script:cmdCalls) -contains 'approve_on')

# ------------------------------------------------------------------ automatic install / update (ADR-0054)
function Invoke-DbTransaction { param([scriptblock]$Script) & $Script }
function Get-Decision([hashtable]$With = @{}) {
    $base = @{ Installed = $true; InstalledCode = 22; BundledCode = 23; Owner = 'ours'; Healthy = $true }
    foreach ($k in $With.Keys) { $base[$k] = $With[$k] }
    return (Get-CompanionAutoUpdateDecision @base)
}
$now = [datetime]::UtcNow
$cases = @(
    @('missing -> install', @{ Installed = $false; InstalledCode = 0; Owner = 'unknown' }, 'install'),
    @('missing, update only -> none', @{ Installed = $false; Mode = 'update' }, 'none'),
    @('missing, opted out -> none', @{ Installed = $false; Enabled = $false }, 'none'),
    @('missing, opted out, registered -> none', @{ Installed = $false; Enabled = $false; Forced = $true }, 'none'),
    @('older -> update', @{}, 'update'),
    @('older, update only -> update', @{ Mode = 'update' }, 'update'),
    @('older, mode off -> none', @{ Mode = 'off' }, 'none'),
    @('older, opted out -> none', @{ Enabled = $false }, 'none'),
    @('older, opted out, adopted -> update', @{ Enabled = $false; Forced = $true }, 'update'),
    @('same -> none', @{ InstalledCode = 23 }, 'none'),
    @('newer (dev build) -> none', @{ InstalledCode = 99 }, 'none'),
    @('newer, adopted -> none', @{ InstalledCode = 99; Forced = $true }, 'none'),
    @('foreign -> blocked', @{ Owner = 'foreign' }, 'blocked'),
    @('foreign, registered -> blocked', @{ Owner = 'foreign'; Forced = $true }, 'blocked'),
    @('foreign with ADB Auto Enable -> blocked', @{ Owner = 'foreign'; InstalledCode = 23; AutoEnable = $true }, 'blocked'),
    @('owner unknown -> wait', @{ Owner = 'unknown'; Healthy = $false }, 'wait'),
    @('PTT live -> wait', @{ VoiceLive = $true }, 'wait'),
    @('PTT live, up to date -> none', @{ VoiceLive = $true; InstalledCode = 23 }, 'none'),
    @('hold -> wait', @{ Hold = 'USB is busy' }, 'wait'),
    @('1 failure, before the next try -> wait', @{ Failures = 1; FailCode = 23; NextAt = $now.AddMinutes(2); Now = $now }, 'wait'),
    @('1 failure, next try due -> update', @{ Failures = 1; FailCode = 23; NextAt = $now.AddMinutes(-1); Now = $now }, 'update'),
    @('3 failures -> failed', @{ Failures = 3; FailCode = 23 }, 'failed'),
    @('3 failures of an earlier APK -> update', @{ Failures = 3; FailCode = 22 }, 'update'),
    @('ADB Auto Enable, Companion healthy -> removed', @{ InstalledCode = 23; AutoEnable = $true }, 'remove_autoenable'),
    @('ADB Auto Enable, Companion silent -> wait', @{ InstalledCode = 23; AutoEnable = $true; Healthy = $false }, 'wait'),
    @('ADB Auto Enable, offered again -> none', @{ InstalledCode = 23; AutoEnable = $true; AutoEnableOffered = $true }, 'none'),
    @('ADB Auto Enable, opted out -> none', @{ InstalledCode = 23; AutoEnable = $true; Enabled = $false }, 'none'),
    @('ADB Auto Enable, Companion missing -> install first', @{ Installed = $false; AutoEnable = $true }, 'install'),
    @('bundled APK unreadable -> none', @{ BundledCode = 0 }, 'none')
)
foreach ($case in $cases) { $d = Get-Decision $case[1]; Assert-Case ('auto-update: ' + $case[0]) ($d.Action -eq $case[2]) ("got {0} ({1})" -f $d.Action, $d.Reason) }

$p = ConvertFrom-CompanionDeviceState -Pkg 'a.b' -AutoEnablePkg 'e.f' -Lines @('VRHM_SERIAL=S1', 'VRHM_BOOT=1', 'package:android', 'package:a.b.other', 'package:a.b', 'package:e.f', '    versionCode=22 minSdk=29', '    versionName=1.7.0', '    versionCode=3 minSdk=29', 'VRHM_END')
Assert-Case 'device state: parsed' ($p.Ok -and $p.Serial -eq 'S1' -and $p.Installed -and $p.VersionCode -eq 22 -and $p.VersionName -eq '1.7.0' -and $p.AutoEnable)
Assert-Case 'device state: package list without answer is not "missing"' (-not (ConvertFrom-CompanionDeviceState -Pkg 'a.b' -Lines @('VRHM_SERIAL=S1', 'VRHM_BOOT=1', 'VRHM_END')).Ok)
Assert-Case 'device state: still booting is not ok' (-not (ConvertFrom-CompanionDeviceState -Pkg 'a.b' -Lines @('VRHM_BOOT=', 'package:android', 'VRHM_END')).Ok)

$script:kv = @{}; Reset-CompanionMemo; Reset-InstallFakes
$l1 = Enter-CompanionInstallLock -By 'test'
Assert-Case 'lock: taken once, refused to a second install' ($l1 -and (Enter-CompanionInstallLock -By 'test2') -eq '')
$i = Install-VrhmCompanion -Device $usbDev -Mode TLS
Assert-Case 'lock: a manual install answers busy and touches nothing' (-not $i.Ok -and $i.Busy -and $i.Error -and $script:adbCalls.Count -eq 0)
Exit-CompanionInstallLock -Token 'not-mine'
Assert-Case 'lock: only its owner gives it back' ((Enter-CompanionInstallLock) -eq '')
Exit-CompanionInstallLock -Token $l1
$l2 = Enter-CompanionInstallLock -By 'x'
Assert-Case 'lock: free again after exit' ([bool]$l2)
$k = Get-DbKeyValue -Key 'companion_install_lock'; $k.pid = 2147483000; Set-DbKeyValue -Key 'companion_install_lock' -Value $k
Assert-Case 'lock: taken over from a dead process' ([bool](Enter-CompanionInstallLock))
Remove-DbKeyValue -Key 'companion_install_lock'

Reset-InstallFakes
$i = Install-VrhmCompanion -Device $usbDev -Silent
Assert-Case 'silent install: ok, lock given back' ($i.Ok -and -not (Get-DbKeyValue -Key 'companion_install_lock')) $i.Error
Assert-Case 'silent install: no activity opened' (@($script:adbCalls | Where-Object { $_ -match 'am start' }).Count -eq 0 -and @($script:cmdCalls) -contains 'start')
Assert-Case 'silent install: no downgrade flag, no mode change, no tcpip' (@($script:adbCalls | Where-Object { $_ -match '^install .*-d' }).Count -eq 0 -and @($script:cmdCalls | Where-Object { $_ -match '^(setmode|forceclassic)' }).Count -eq 0)

# The worker step against a fake headset.
$global:ADBAutoEnablePackageName = 'eu.project_simple.adbautoenable'
$global:Companion_auto_update_mode = 'install_update'; $global:ADBAutoEnableOffered = $false
$script:dev = @{}
function Reset-FakeHeadset([int]$Code, [bool]$Ae = $false, [string]$Owner = 'ours') {
    $script:kv = @{}; Reset-CompanionMemo; Reset-InstallFakes
    $script:dev = @{ Code = $Code; Ae = $Ae; Owner = $Owner; Voice = $false; Broken = $false; Serial = 'SER1' }
    $script:memo = @{}
}
function Get-ApkManifestInfo { param([string]$Path) return [PSCustomObject]@{ VersionCode = 23; VersionName = '1.8.0' } }
function Resolve-HeadsetAdbDevice { param($Headset, [string]$adb) return [PSCustomObject]@{ DeviceId = '10.0.0.3:5555'; ConnectionType = 'WiFi' } }
function Test-UnknownIp { param($Ip) return $false }
function Test-HeadsetVoiceLive { param([int]$HeadsetId) return $script:dev.Voice }
function Get-CompanionOwnership { param([string]$IP) return @{ State = $script:dev.Owner; ReportUrl = ''; Version = ''; VersionCode = 0; Reason = '' } }
function Invoke-AdbCmd {
    param($Device, [string]$Command, [switch]$ShellScript, [string]$adb, [int]$TimeoutSeconds = 0, [switch]$SilentOnFail)
    [void]$script:adbCalls.Add($Command)
    if ($Command -like 'dumpsys activity services *') { return @('  * ServiceRecord{1 u0 com.vrheadsetmanager.companion/.CompanionService}') }
    if ($Command -match 'VRHM_SERIAL') {
        $o = @("VRHM_SERIAL=$($script:dev.Serial)", 'VRHM_BOOT=1', 'package:android')
        if ($script:dev.Code) { $o += "package:$($global:CompanionPackageName)", "versionCode=$($script:dev.Code) minSdk=29", 'versionName=1.x' }
        if ($script:dev.Ae) { $o += "package:$($global:ADBAutoEnablePackageName)" }
        return ($o + 'VRHM_END')
    }
    if ($Command -like 'install *') { if ($script:dev.Broken) { return @('Failure [INSTALL_FAILED]') }; $script:dev.Code = 23; return @('Success') }
    if ($Command -match '^uninstall ') { $script:dev.Ae = $false; return @('Success') }
    if ($Command -match 'UPDATE_DONE') { return @('UPDATE_DONE') }
    return @('ok')
}
$hs = [PSCustomObject]@{ ID = 3; Name = 'T3'; IPAddress = '10.0.0.3'; SerialNumber = 'SER1' }
function Step([bool]$Online = $true, [string]$Hold = '') { return (Update-HeadsetCompanion -Headset $hs -Online $Online -Hold $Hold -Memo $script:memo) }
function Get-Installs { return @($script:adbCalls | Where-Object { $_ -like 'install *' }).Count }

Reset-FakeHeadset 0
Assert-Case 'worker: missing -> installed, state ok' ((Step) -eq 'install' -and (Get-CompanionUpdateSummary -HeadsetId 3).state -eq 'ok' -and $script:dev.Code -eq 23)
Reset-FakeHeadset 18
Assert-Case 'worker: older -> updated in place, no activity' ((Step) -eq 'update' -and (Get-Installs) -eq 1 -and @($script:adbCalls | Where-Object { $_ -match 'am start ' }).Count -eq 0)
Assert-Case 'worker: not due again right away' ((Step) -eq '')
Reset-FakeHeadset 99
Assert-Case 'worker: newer build left alone' ((Step) -eq 'none' -and (Get-Installs) -eq 0)
Reset-FakeHeadset 18 $false 'foreign'
Assert-Case 'worker: foreign -> blocked, nothing sent' ((Step) -eq 'blocked' -and (Get-Installs) -eq 0 -and (Get-CompanionUpdateSummary -HeadsetId 3).state -eq 'blocked')
Request-HeadsetCompanionUpdate -HeadsetId 3 -Reason 'adopted'; $script:dev.Owner = 'ours'
$script:memo['3'].ReqAt = [datetime]::MinValue
Assert-Case 'worker: adopted -> updated at once, request gone' ((Step) -eq 'update' -and -not (Get-DbKeyValue -Key 'companion_update_request_3'))
Reset-FakeHeadset 18; [void](Set-HeadsetCompanionAutoUpdate -HeadsetId 3 -Enabled $false)
Assert-Case 'worker: opted out -> no adb call' ((Step) -eq 'off' -and $script:adbCalls.Count -eq 0)
Reset-FakeHeadset 18; $script:dev.Voice = $true
Assert-Case 'worker: PTT live -> waits' ((Step) -eq 'wait' -and (Get-Installs) -eq 0 -and (Get-CompanionUpdateSummary -HeadsetId 3).text -match 'voice')
Reset-FakeHeadset 18; $script:dev.Serial = 'OTHER'
Assert-Case 'worker: another headset at that address -> nothing' ((Step) -eq 'other headset' -and (Get-Installs) -eq 0)
Reset-FakeHeadset 18; [void](Step -Online $false)
Assert-Case 'worker: offline -> no adb call' ($script:adbCalls.Count -eq 0)
Reset-FakeHeadset 23 $true
Assert-Case 'worker: ADB Auto Enable removed once the Companion answers' ((Step) -eq 'remove_autoenable' -and -not $script:dev.Ae)
Reset-FakeHeadset 0 $true
Assert-Case 'worker: ADB Auto Enable kept until the Companion is there' ((Step) -eq 'install' -and $script:dev.Ae)
$script:memo['3'].NextAt = [datetime]::MinValue
Assert-Case 'worker: ... then removed on the next step' ((Step) -eq 'remove_autoenable' -and -not $script:dev.Ae)

Reset-FakeHeadset 18; $script:dev.Broken = $true
$r1 = Step; $s1 = (Get-CompanionUpdateState -HeadsetId 3)
$wait1 = ((ConvertTo-CompanionUtc -Text $s1.nextAt) - [datetime]::UtcNow).TotalMinutes
$script:memo['3'].NextAt = [datetime]::MinValue
Assert-Case 'worker: failure -> retry in 2 min, not before' ($r1 -eq 'error' -and $s1.state -eq 'retry' -and $wait1 -gt 1.5 -and $wait1 -le 2 -and (Step) -eq 'wait' -and (Get-Installs) -eq 1)
foreach ($n in 2, 3) {
    $row = Get-CompanionUpdateState -HeadsetId 3; $row.nextAt = [datetime]::UtcNow.AddMinutes(-1).ToString('o'); Set-DbKeyValue -Key 'companion_update_3' -Value $row
    $script:memo['3'].NextAt = [datetime]::MinValue; [void](Step)
}
$s3 = Get-CompanionUpdateSummary -HeadsetId 3
$script:memo = @{}
Assert-Case 'worker: 3 failures -> failed, no 4th install' ($s3.state -eq 'failed' -and $s3.failures -eq 3 -and (Step) -eq 'failed' -and (Get-Installs) -eq 3 -and $s3.reason -match 'INSTALL_FAILED')
$script:dev.Broken = $false; [void](Set-HeadsetCompanionAutoUpdate -HeadsetId 3 -Enabled $true); $script:memo = @{}
Assert-Case 'worker: switch on again -> failures forgotten, updated' ((Step) -eq 'update')
Remove-HeadsetCompanionUpdateData -HeadsetId 3
Assert-Case 'removed headset: no row left' (@($script:kv.Keys | Where-Object { $_ -match '^companion_(auto_)?update.*_3$' }).Count -eq 0)
Remove-Item -LiteralPath $tmpApk -Force -ErrorAction SilentlyContinue

# ------------------------------------------------------------------ auto-approve (T4.2)
Assert-Case 'fingerprint: colon form normalised upper-case' ((ConvertTo-CompanionFingerprint -Text '4b:b2:bb:f0:00:11:22:33:44:55:66:77:88:99:aa:bb') -eq '4B:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB')
Assert-Case 'fingerprint: bare 32 hex accepted' ((ConvertTo-CompanionFingerprint -Text '4BB2BBF000112233445566778899AABB') -eq '4B:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB')
Assert-Case 'fingerprint: dash separators accepted' ((ConvertTo-CompanionFingerprint -Text '4B-B2-BB-F0-00-11-22-33-44-55-66-77-88-99-AA-BB') -eq '4B:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB')
Assert-Case 'fingerprint: too short refused' ((ConvertTo-CompanionFingerprint -Text '4B:B2') -eq '')
Assert-Case 'fingerprint: not hex refused' ((ConvertTo-CompanionFingerprint -Text 'ZZ:B2:BB:F0:00:11:22:33:44:55:66:77:88:99:AA:BB') -eq '')

# Default token of the real Invoke-CompanionPost (before it is replaced by the fake companion).
$script:kv = @{}; Reset-CompanionMemo
$fleet = Get-CompanionToken
$script:restHeaders = $null
function Invoke-RestMethod { param($Uri, $Method, $Body, $ContentType, $Headers, $TimeoutSec, $ErrorAction) $script:restHeaders = $Headers; return [PSCustomObject]@{ ok = $true } }
[void](Invoke-CompanionPost -IP '10.0.0.1' -Path '/approve' -Body @{ enabled = $true })
Assert-Case 'companion POST: fleet token sent when none given' ($script:restHeaders -and $script:restHeaders['X-VRHM-Token'] -eq $fleet)
[void](Invoke-CompanionPost -IP '10.0.0.1' -Path '/approve' -Body @{ enabled = $true } -Token 'given')
Assert-Case 'companion POST: explicit token kept' ($script:restHeaders['X-VRHM-Token'] -eq 'given')

# Fake companion with the /approve and /approve/trust semantics of HttpApiServer.kt.
$script:comp = @{ Up = $true; Auto = $false; Trusted = New-Object System.Collections.ArrayList; FailAdd = $false }
function Get-CompanionStatus { param($IP, $CompanionPort, $TimeoutSec, $Token) if (-not $script:comp.Up) { return $null }; return [PSCustomObject]@{ autoApprove = $script:comp.Auto; trustedCount = $script:comp.Trusted.Count } }
function Invoke-CompanionPost {
    param($IP, $Path, [hashtable]$Body = @{}, $Token, $CompanionPort, $TimeoutSec)
    if (-not $script:comp.Up) { return $null }
    # Through JSON, as the real call does: on a hashtable, $Body.add / $Body.clear would return the
    # Add / Clear METHODS when the key is absent.
    $j = ConvertTo-Json -InputObject $Body -Compress | ConvertFrom-Json
    $has = { param($n) [bool]$j.PSObject.Properties[$n] }
    if ($Path -eq '/approve') { $script:comp.Auto = [bool]$j.enabled; return [PSCustomObject]@{ ok = $true; autoApprove = $script:comp.Auto } }
    if ($Path -eq '/approve/trust') {
        if ((& $has 'clear') -and $j.clear) { $script:comp.Trusted.Clear() }
        if (& $has 'set') { $script:comp.Trusted.Clear(); foreach ($f in @($j.set)) { if ($f) { [void]$script:comp.Trusted.Add([string]$f) } } }
        if (& $has 'add') { if ($script:comp.FailAdd) { return $null }; if (-not $script:comp.Trusted.Contains([string]$j.add)) { [void]$script:comp.Trusted.Add([string]$j.add) } }
        return [PSCustomObject]@{ ok = $true; trusted = @($script:comp.Trusted) }
    }
    return $null
}
$s = Get-CompanionApproveState -IP '10.0.0.1'
Assert-Case 'approve read: empty list, switch off, this PC known' ($s.Ok -and $s.AutoApprove -eq $false -and @($s.Trusted).Count -eq 0 -and $s.ThisPc -and -not $s.ThisPcTrusted)
$s = Set-CompanionApproveState -IP '10.0.0.1' -Enabled $true -AddThisPc
Assert-Case 'approve: switch on + this PC trusted' ($s.Ok -and $s.AutoApprove -and $s.ThisPcTrusted -and @($s.Trusted).Count -eq 1)
$s = Set-CompanionApproveState -IP '10.0.0.1' -Add 'aa:bb:cc:dd:ee:ff:00:11:22:33:44:55:66:77:88:99'
Assert-Case 'approve: another computer added (normalised)' ($s.Ok -and @($s.Trusted) -contains 'AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99' -and @($s.Trusted).Count -eq 2)
$s = Set-CompanionApproveState -IP '10.0.0.1' -Add 'not-a-key'
Assert-Case 'approve: bad fingerprint refused, nothing sent' (-not $s.Ok -and $s.Error -match 'fingerprint' -and $script:comp.Trusted.Count -eq 2)
$s = Set-CompanionApproveState -IP '10.0.0.1' -Remove 'AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99'
Assert-Case 'approve: one computer removed, the other kept' ($s.Ok -and @($s.Trusted).Count -eq 1 -and $s.ThisPcTrusted)
$s = Set-CompanionApproveState -IP '10.0.0.1' -Enabled $false
Assert-Case 'approve: switch off, list untouched' ($s.Ok -and $s.AutoApprove -eq $false -and @($s.Trusted).Count -eq 1)
$s = Set-CompanionApproveState -IP '10.0.0.1' -Clear
Assert-Case 'approve: clear empties the list' ($s.Ok -and @($s.Trusted).Count -eq 0 -and -not $s.ThisPcTrusted)
$script:comp.FailAdd = $true
$s = Set-CompanionApproveState -IP '10.0.0.1' -AddThisPc
Assert-Case 'approve: companion refusing a change -> Ok false with error' (-not $s.Ok -and $s.Error -match 'add failed')
$script:comp.FailAdd = $false; $script:comp.Up = $false
$s = Get-CompanionApproveState -IP '10.0.0.1'
Assert-Case 'approve: companion down -> Ok false, readable error' (-not $s.Ok -and $s.Error -match 'does not answer')

# ------------------------------------------------------------------ config
Assert-Case 'config: info_source companion valid' ((Test-AdbWifiModeConfig -Adb ([PSCustomObject]@{ info_source = 'companion' })) -eq '')
Assert-Case 'config: info_source ADB (any case) valid' ((Test-AdbWifiModeConfig -Adb ([PSCustomObject]@{ info_source = 'ADB' })) -eq '')
Assert-Case 'config: info_source tls refused' ((Test-AdbWifiModeConfig -Adb ([PSCustomObject]@{ info_source = 'tls' })) -match 'info_source')
Assert-Case 'config: no info_source key valid' ((Test-AdbWifiModeConfig -Adb ([PSCustomObject]@{ wifi_preferred_mode = 'tls' })) -eq '')

# Stale floor of the loader: max(6, 2 x report_interval_sec), on a temp copy of the shipped template.
. (Join-Path $root 'modules\config_files_loader.ps1')
function Write-Log { param($Message, $Level) }
$tmpCfg = Join-Path $env:TEMP ('vrhm_test_companion_cfg_{0}.json' -f $PID)
$tpl = Get-Content -LiteralPath (Join-Path $root 'templates\config\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$global:ScriptPath = $root
foreach ($case in @(@{ Stale = 2; Interval = 1; Want = 6 }, @{ Stale = 4; Interval = 5; Want = 10 }, @{ Stale = 30; Interval = 1; Want = 30 })) {
    $tpl.companion.telemetry_stale_sec = $case.Stale
    $tpl.companion.report_interval_sec = $case.Interval
    [IO.File]::WriteAllText($tmpCfg, ($tpl | ConvertTo-Json -Depth 30), (New-Object System.Text.UTF8Encoding $false))
    $global:Companion_telemetry_stale_sec = $null
    try { [void](Get-Config -ConfigFilePath $tmpCfg) } catch { }
    Assert-Case ("config: stale {0} s with interval {1} s -> {2} s" -f $case.Stale, $case.Interval, $case.Want) ($global:Companion_telemetry_stale_sec -eq $case.Want) ("got {0}" -f $global:Companion_telemetry_stale_sec)
}
Remove-Item -LiteralPath $tmpCfg -Force -ErrorAction SilentlyContinue

# ------------------------------------------------------------------ service start retry after an install
$script:svcUpAt = 0; $script:svcProbes = 0; $script:svcStarts = 0
$probe = { $script:svcProbes++; return ($script:svcUpAt -gt 0 -and $script:svcStarts -ge $script:svcUpAt) }
$start = { $script:svcStarts++ }
$script:svcUpAt = 0; $script:svcStarts = 0; $script:svcUpAt = -1
$r = Wait-CompanionServiceStarted -Device 'x' -DelaysSec @(0, 0, 0) -Probe { $true } -Start $start
Assert-Case 'service start: already running -> no retry' ($r.Ok -and $r.Retries -eq 0 -and $script:svcStarts -eq 0) ("ok={0} retries={1}" -f $r.Ok, $r.Retries)
$script:svcUpAt = 1; $script:svcStarts = 0
$r = Wait-CompanionServiceStarted -Device 'x' -DelaysSec @(0, 0, 0) -Probe $probe -Start $start
Assert-Case 'service start: lost first start -> one retry, running' ($r.Ok -and $r.Retries -eq 1) ("ok={0} retries={1}" -f $r.Ok, $r.Retries)
$script:svcUpAt = 2; $script:svcStarts = 0
$r = Wait-CompanionServiceStarted -Device 'x' -DelaysSec @(0, 0, 0) -Probe $probe -Start $start
Assert-Case 'service start: up after the second retry' ($r.Ok -and $r.Retries -eq 2) ("ok={0} retries={1}" -f $r.Ok, $r.Retries)
$script:svcUpAt = 99; $script:svcStarts = 0
$r = Wait-CompanionServiceStarted -Device 'x' -DelaysSec @(0, 0, 0) -Probe $probe -Start $start
Assert-Case 'service start: never up -> 3 retries, not ok' ((-not $r.Ok) -and $r.Retries -eq 3) ("ok={0} retries={1}" -f $r.Ok, $r.Retries)
$r = Wait-CompanionServiceStarted -Device 'x' -DelaysSec @(0) -Probe { throw 'adb gone' } -Start $start
Assert-Case 'service start: probe throws -> not ok, no throw' (-not $r.Ok)

Write-Host ''
Write-Host ("{0} case(s), {1} failed" -f $script:count, $script:fails)
if ($script:fails -gt 0) { exit 1 } else { exit 0 }
