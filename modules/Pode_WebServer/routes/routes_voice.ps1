###############################################################
# routes_voice.ps1
# Push to talk web routes (/api/voice/*). Frontends only: every rule lives in
# modules\voice_ptt.ps1 and is reachable from the console too. See docs\talk-technical.md.
# ASCII only.
###############################################################

# Largest request body of a voice route (a group member list is the biggest one).
$script:VoiceRouteMaxBody       = 16384
# Longest operator name accepted, and most headset ids in one member list.
$script:VoiceRouteOperatorMax   = 64
$script:VoiceRouteMaxMembers    = 500

# Reads and parses the JSON body of a voice route. Returns $null (and sends the 400 itself) when
# the body is empty or not JSON. A body over the cap throws BODY_TOO_LARGE after the 413 was sent.
# Example: $json = Read-VoiceRouteJson -Request $request -Response $response
function Read-VoiceRouteJson {
    param([Parameter(Mandatory = $true)] $Request, [Parameter(Mandatory = $true)] $Response)
    $json = $null
    try {
        $body = Read-RequestBody -Request $Request -Response $Response -MaxBytes $script:VoiceRouteMaxBody
        if ($body) { $json = $body | ConvertFrom-Json }
    } catch [System.IO.InvalidDataException] { throw } catch { $json = $null }
    if (-not $json) {
        Send-JsonResponse -Response $Response -Body @{ ok = $false; error = 'JSON body required' } -StatusCode 400
        return $null
    }
    return $json
}

# Address of the computer that asks: the socket peer, or for a request relayed by our own HTTPS proxy (it arrives
# from loopback) the X-Forwarded-For it sets (the proxy drops any client-sent one). Example: Get-VoiceRouteClientIp -Request $request
function Get-VoiceRouteClientIp {
    param([Parameter(Mandatory = $true)] $Request)
    $peer = ''
    try { $peer = [string]$Request.RemoteEndPoint.Address } catch { }
    $key = ConvertTo-VoiceHostKey -Address $peer
    if ($key -eq '127.0.0.1') {
        $fwd = ([string]$Request.Headers['X-Forwarded-For']).Split(',')[0].Trim()
        $fk = ConvertTo-VoiceHostKey -Address $fwd
        if ($fk) { return $fk }
    }
    return $key
}

# Id of the browser that asks: header X-VRHM-Device (sent by voice_client.js on every call), '' when absent.
function Get-VoiceRouteDevice {
    param([Parameter(Mandatory = $true)] $Request)
    $d = ([string]$Request.Headers['X-VRHM-Device']).Trim()
    if ($d -match '^[A-Za-z0-9]{8,40}\z') { return $d }
    return ''
}

# Answers 403 and returns $false when the profile of the asking device does not allow -Action.
function Test-VoiceRoutePermission {
    param([Parameter(Mandatory = $true)] $Request, [Parameter(Mandatory = $true)] $Response, [Parameter(Mandatory = $true)][string]$Action)
    if (Test-VoicePermission -DeviceId (Get-VoiceRouteDevice -Request $Request) -Action $Action) { return $true }
    Send-JsonResponse -Response $Response -Body @{ ok = $false; error = (Get-VoiceText -Key 'NotAllowed' -Fallback 'Your profile does not allow this.') } -StatusCode 403
    return $false
}

# Talk pages open now: device id -> last state poll (unix seconds). Process memory of the web server: the
# state route runs on the accept loop only. A page polls every 1 to 5 s; a browser may slow a hidden tab
# down to once a minute, hence the limit.
$script:VoicePresence = @{}
$script:VoicePresenceSec = 75

# Operator name from a body or query value: trimmed, empty when none (the module then uses its default); $null when too long.
# Example: Get-VoiceRouteOperator -Value $json.operator
function Get-VoiceRouteOperator {
    param($Value)
    $op = ([string]$Value).Trim()
    if (-not $op) { return '' }
    if ($op.Length -gt $script:VoiceRouteOperatorMax) { return $null }
    return $op
}

# Id of the page that talks, from a body or query value: 4 to 12 letters or digits, else '' (the operator
# then has one path for all pages). Example: Get-VoiceRouteVoiceId -Value $json.voiceId
function Get-VoiceRouteVoiceId {
    param($Value)
    $v = ([string]$Value).Trim()
    if ($v -match '^[a-z0-9]{4,12}\z') { return $v }
    return ''
}

# One group as the JSON shape of the API (camelCase). Example: ConvertTo-VoiceGroupJson -Group $g
function ConvertTo-VoiceGroupJson {
    param($Group)
    return [ordered]@{
        id         = [int]$Group.Id
        name       = [string]$Group.Name
        color      = [string]$Group.Color
        sortOrder  = [int]$Group.SortOrder
        headsetIds = @($Group.HeadsetIds)
        headsets   = @(@($Group.Headsets) | ForEach-Object { [ordered]@{ id = [int]$_.Id; name = [string]$_.Name } })
    }
}

# API: GET /api/voice/groups -> {ok, groups:[{id,name,color,sortOrder,headsetIds,headsets:[{id,name}]}]}
function Invoke-RouteVoiceGroupsGet {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $groups = @(Get-VoiceGroups | ForEach-Object { ConvertTo-VoiceGroupJson -Group $_ })
        Send-JsonResponse -Response $response -Body @{ ok = $true; groups = $groups } -Depth 6
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/groups  body {id?, name, color, sortOrder}. No id = create; an id = update
# (only the fields present change). Answers {ok, id, error}; 400 bad input, 404 unknown group.
function Invoke-RouteVoiceGroupsPost {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $props = $json.PSObject.Properties
        $id = 0
        if ($props['id'] -and $null -ne $json.id) {
            if (-not [int]::TryParse([string]$json.id, [ref]$id) -or $id -le 0) {
                Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'id must be a positive integer' } -StatusCode 400
                return
            }
        }
        if ($id -gt 0) {
            $p = @{ Id = $id }
            if ($props['name'])  { $p.Name  = [string]$json.name }
            if ($props['color']) { $p.Color = [string]$json.color }
            if ($props['sortOrder'] -and $null -ne $json.sortOrder) {
                $so = 0
                if (-not [int]::TryParse([string]$json.sortOrder, [ref]$so)) {
                    Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'sortOrder must be a number' } -StatusCode 400
                    return
                }
                $p.SortOrder = $so
            }
            $r = Set-VoiceGroup @p
            $unknown = (-not $r.Ok) -and ($r.Error -eq (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.'))
            $code = if ($r.Ok) { 200 } elseif ($unknown) { 404 } else { 400 }
            Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; id = $id; error = [string]$r.Error } -StatusCode $code
        } else {
            $np = @{ Name = [string]$json.name }
            if ($props['color'] -and $json.color) { $np.Color = [string]$json.color }
            $r = New-VoiceGroup @np
            $code = if ($r.Ok) { 200 } else { 400 }
            if ($r.Ok -and $props['sortOrder'] -and $null -ne $json.sortOrder) {
                $so = 0
                if ([int]::TryParse([string]$json.sortOrder, [ref]$so)) { [void](Set-VoiceGroup -Id ([int]$r.Id) -SortOrder $so) }
            }
            Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; id = [int]$r.Id; error = [string]$r.Error } -StatusCode $code
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/groups/delete  body {id}. Answers {ok, error}; 400 / 404.
function Invoke-RouteVoiceGroupsDelete {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $id = 0
        [void][int]::TryParse([string]$json.id, [ref]$id)
        if ($id -le 0) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'id required' } -StatusCode 400
            return
        }
        $r = Remove-VoiceGroup -Id $id
        $unknown = (-not $r.Ok) -and ($r.Error -eq (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.'))
        $code = if ($r.Ok) { 200 } elseif ($unknown) { 404 } else { 400 }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; error = [string]$r.Error } -StatusCode $code
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/groups/members  body {groupId, headsetIds:[...]} - REPLACES the member set.
# Answers {ok, count, error}; 400 / 404.
function Invoke-RouteVoiceGroupsMembers {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $gid = 0
        [void][int]::TryParse([string]$json.groupId, [ref]$gid)
        $ids = New-Object System.Collections.Generic.List[int]
        $bad = $false
        if ($null -eq $json.PSObject.Properties['headsetIds'] -or $null -eq $json.headsetIds) { $bad = $true }
        foreach ($v in @($json.headsetIds)) {
            $n = 0
            if ([int]::TryParse([string]$v, [ref]$n) -and $n -gt 0) { $ids.Add($n) } else { $bad = $true }
        }
        if ($gid -le 0 -or $bad -or $ids.Count -gt $script:VoiceRouteMaxMembers) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'groupId and headsetIds (positive integers) required' } -StatusCode 400
            return
        }
        $r = Set-VoiceGroupMembers -GroupId $gid -HeadsetIds $ids.ToArray()
        $unknown = (-not $r.Ok) -and ($r.Error -eq (Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.'))
        $code = if ($r.Ok) { 200 } elseif ($unknown) { 404 } else { 400 }
        $moved = @(@($r.Moved) | Where-Object { $_ } | ForEach-Object { [ordered]@{ headsetId = [int]$_.HeadsetId; fromGroupId = [int]$_.FromGroupId } })
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; count = [int]$r.Count; moved = $moved; error = [string]$r.Error } -StatusCode $code -Depth 4
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/groups/member  body {groupId, headsetId, action:'add'|'remove'} - drag and
# drop: add a headset to a second group, or remove it from one. Answers {ok, error}; 400 / 404.
function Invoke-RouteVoiceGroupsMember {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $gid = 0; $hid = 0
        [void][int]::TryParse([string]$json.groupId, [ref]$gid)
        [void][int]::TryParse([string]$json.headsetId, [ref]$hid)
        $action = ([string]$json.action).Trim().ToLowerInvariant()
        if ($gid -le 0 -or $hid -le 0 -or $action -notin @('add', 'remove')) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = "groupId, headsetId and action 'add' or 'remove' required" } -StatusCode 400
            return
        }
        $r = if ($action -eq 'add') { Add-VoiceGroupMember -GroupId $gid -HeadsetId $hid } else { Remove-VoiceGroupMember -GroupId $gid -HeadsetId $hid }
        $unknown = (-not $r.Ok) -and ($r.Error -in @((Get-VoiceText -Key 'GroupUnknown' -Fallback 'Unknown group.'), (Get-VoiceText -Key 'HeadsetUnknown' -Fallback 'Unknown headset.')))
        $code = if ($r.Ok) { 200 } elseif ($unknown) { 404 } else { 400 }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; movedFrom = [int]$r.FromGroupId; error = [string]$r.Error } -StatusCode $code
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/ptt/start  body {operator, voiceId?, target:{type:'headset'|'group'|'all', id}, renew?}.
# renew:true = a phone call goes on (sent every minute, no chime); answers gone:true when that talk was ended meanwhile.
# Tells every target headset Companion to play the operator path (parallel). 409 when push to
# talk is disabled, 400 on bad input. Answers {ok, path, error, results:[{headsetId,name,ok,error,ms}],
# skipped:[name]} (skipped = left out, push to talk off on that headset).
# Priority lane (operator real time).
function Invoke-RouteVoicePttStart {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        $announce = [bool]($json.target -and $json.target.announce)
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action $(if ($announce) { 'announce' } else { 'talk' }))) { return }
        $op = Get-VoiceRouteOperator -Value $json.operator
        $type = if ($json.target) { ([string]$json.target.type).Trim().ToLowerInvariant() } else { '' }
        $tid = 0
        if ($json.target -and $null -ne $json.target.id) { [void][int]::TryParse([string]$json.target.id, [ref]$tid) }
        if ($null -eq $op -or $type -notin @('headset', 'group', 'all') -or ($type -ne 'all' -and $tid -le 0)) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator (max 64 characters) and target {type: headset|group|all, id} required' } -StatusCode 400
            return
        }
        $r = Start-VoicePtt -Operator $op -TargetType $type -TargetId $tid -VoiceId (Get-VoiceRouteVoiceId -Value $json.voiceId) -Announce:$announce -Renew:($json.renew -eq $true)
        if ($r.Disabled) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = [string]$r.Error; disabled = $true } -StatusCode 409
            return
        }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; gone = [bool]$r.Gone; path = [string]$r.Path; error = [string]$r.Error; results = @($r.Results); skipped = @($r.Skipped | Where-Object { $_ }) } -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/ready  body {operator, voiceId?, headsetIds:[ids], on:true|false}. Keeps the talk path of
# this page ready (silent, game not lowered) on those headsets, so a press is heard at once (Set-VoiceReady,
# ADR-0056). Renewed every 60 s by the page; on:false or an empty list releases them. Answers {ok, path, ready:[ids],
# error}. 409 when push to talk is disabled. Slow lane (companion HTTP).
function Invoke-RouteVoiceReady {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        # Releasing needs no permission: the page close sends it as a beacon, without the device header.
        if ($json.on -ne $false -and -not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'talk')) { return }
        $op = Get-VoiceRouteOperator -Value $json.operator
        $ids = @(@($json.headsetIds) | Where-Object { [string]$_ -match '^\d{1,9}\z' } | ForEach-Object { [int]$_ } | Select-Object -Unique)
        if ($null -eq $op -or -not $op -or @($json.headsetIds).Count -gt 200) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator (max 64 characters) and headsetIds (max 200) required' } -StatusCode 400
            return
        }
        $r = Set-VoiceReady -Operator $op -VoiceId (Get-VoiceRouteVoiceId -Value $json.voiceId) -HeadsetIds $ids -Off:($json.on -eq $false)
        if ($r.Disabled) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = [string]$r.Error; disabled = $true } -StatusCode 409
            return
        }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; path = [string]$r.Path; ready = @($r.Ready); error = [string]$r.Error } -Depth 4
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/enabled  body {headsetId, enabled:true|false}. Push to talk on / off for one
# headset. Answers {ok, enabled, applied, error}: applied = the headset took it now (otherwise it is
# sent when the headset reports). 400 on bad input, 404 unknown headset. Slow lane (companion HTTP).
function Invoke-RouteVoiceEnabled {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'headsets.switch')) { return }
        $hid = 0
        [void][int]::TryParse([string]$json.headsetId, [ref]$hid)
        if ($hid -le 0 -or $null -eq $json.PSObject.Properties['enabled'] -or $json.enabled -isnot [bool]) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'headsetId and enabled (true or false) required' } -StatusCode 400
            return
        }
        $row = @(Get-KnownHeadsets) | Where-Object { [string]$_.ID -eq [string]$hid } | Select-Object -First 1
        if (-not $row) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = (Get-VoiceText -Key 'HeadsetUnknown' -Fallback 'Unknown headset.') } -StatusCode 404
            return
        }
        $r = Set-HeadsetVoiceEnabled -Headset $row -Enabled ([bool]$json.enabled)
        $code = if ($r.Ok) { 200 } else { 500 }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; enabled = [bool]$json.enabled; applied = [bool]$r.Applied; error = [string]$r.Error } -StatusCode $code
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/ptt/stop  body {operator, voiceId?, target?:{type,id}, micMs?, loopDb?} (micMs = time the
# microphone took to open, loopDb = loudest audio loop seen; both only go to the log). With no recorded session the stop is still sent to the target (all headsets when none given). Idempotent. Answers {ok, stopped, results}. Priority lane.
function Invoke-RouteVoicePttStop {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        $op = Get-VoiceRouteOperator -Value $json.operator
        if ($null -eq $op) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator too long (max 64 characters)' } -StatusCode 400
            return
        }
        $note = @()
        if ([string]$json.micMs -match '^\d{1,6}\z') { $note += "microphone open after $($json.micMs) ms" }
        if ([string]$json.loopDb -match '^-?\d{1,3}\z') { $note += "audio loop $($json.loopDb) dB held" }
        $sp = @{ Operator = $op; VoiceId = (Get-VoiceRouteVoiceId -Value $json.voiceId); Note = ($note -join ', ') }
        if ($json.PSObject.Properties['target'] -and $json.target) {
            $ttype = ([string]$json.target.type).Trim().ToLowerInvariant()
            $tid = 0
            if ($null -ne $json.target.id) { [void][int]::TryParse([string]$json.target.id, [ref]$tid) }
            if ($ttype -notin @('headset', 'group', 'all') -or ($ttype -ne 'all' -and $tid -le 0)) {
                Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'target {type: headset|group|all, id} invalid' } -StatusCode 400
                return
            }
            $sp.TargetType = $ttype; $sp.TargetId = $tid
        }
        $r = Stop-VoicePtt @sp
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; stopped = [int]$r.Stopped; results = @($r.Results) } -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/remote-ptt  body {operator, action:'down'|'hold'|'up', holdId, target:{type,id}}.
# Remote key (Stream Deck): queues a key command for the Talk page open under that operator name,
# which then talks with its own browser microphone. A talk is a lease: holdId (8-64 letters, digits,
# dashes) names one key press, 'hold' is its heartbeat (about every 1.5 s) and 'up' ends it; the page
# stops the talk with the same holdId only and drops it when the heartbeat stops. Does not talk by
# itself: the caller checks GET /api/voice/state to see whether the operator really started.
# target is required for 'down'. 409 when push to talk is disabled (down only), 400 on bad input.
# Answers {ok, seq, path, error}.
# Priority lane (operator real time).
function Invoke-RouteVoiceRemotePttPost {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        $op = Get-VoiceRouteOperator -Value $json.operator
        $action = ([string]$json.action).Trim().ToLowerInvariant()
        $holdId = ([string]$json.holdId).Trim()
        $type = ''
        $tid = 0
        if ($json.PSObject.Properties['target'] -and $json.target) {
            $type = ([string]$json.target.type).Trim().ToLowerInvariant()
            if ($null -ne $json.target.id) { [void][int]::TryParse([string]$json.target.id, [ref]$tid) }
        }
        $targetBad = ($type -ne '') -and ($type -notin @('headset', 'group', 'all') -or ($type -ne 'all' -and $tid -le 0))
        if ($null -eq $op -or $op -eq '' -or $action -notin $script:VoiceRemoteActions -or $holdId -notmatch '^[A-Za-z0-9-]{8,64}\z' -or $targetBad -or ($action -in @('down', 'join') -and $type -eq '')) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = "operator (1 to 64 characters), action 'down', 'hold' or 'up', holdId (8-64 letters, digits, dashes) and, for down, target {type: headset|group|all, id} required" } -StatusCode 400
            return
        }
        if ($type -eq '') { $type = 'all' }
        $r = Send-VoiceRemotePtt -Operator $op -Action $action -HoldId $holdId -TargetType $type -TargetId $tid -Announce:([bool]($json.PSObject.Properties['target'] -and $json.target.announce))
        if ($r.Disabled) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = [string]$r.Error; disabled = $true } -StatusCode 409
            return
        }
        $code = if ($r.Ok) { 200 } else { 500 }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; seq = [long]$r.Seq; path = [string]$r.Path; error = [string]$r.Error } -StatusCode $code
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/voice/remote-ptt?operator=<name>[&after=<seq>][&pageId=<id>] -> {ok, seq, path, pages:[id],
# commands:[{seq, action, holdId, target:{type,id}, ageMs}]}. What the Talk page reads when the SSE
# app_kv counter moves (and every few seconds as a fallback): the queued remote commands of its
# operator, oldest first. seq is the newest sequence of any operator. pageId registers the page as
# alive; pages lists the live pages of that operator, oldest first (the first one answers key downs).
# 400 when the operator name is missing or too long, 500 when the queue cannot be read.
function Invoke-RouteVoiceRemotePttGet {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $op = Get-VoiceRouteOperator -Value $request.QueryString['operator']
        if ($null -eq $op -or $op -eq '') {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator (1 to 64 characters) required' } -StatusCode 400
            return
        }
        $after = [long]0
        $afterText = [string]$request.QueryString['after']
        if ($afterText) { [void][long]::TryParse($afterText, [ref]$after) }
        $state = $null
        $stateText = [string]$request.QueryString['state']
        if ($stateText -and $stateText.Length -le 300) { try { $state = $stateText | ConvertFrom-Json } catch { $state = $null } }
        $r = Get-VoiceRemotePtt -Operator $op -AfterSeq $after -PageId ([string]$request.QueryString['pageId']) -PageState $state -ClientIp (Get-VoiceRouteClientIp -Request $request) -Device (Get-VoiceRouteDevice -Request $request)
        if (-not $r.Ok) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'queue unreadable' } -StatusCode 500
            return
        }
        $cmds = @(@($r.Commands) | ForEach-Object {
            [ordered]@{ seq = [long]$_.Seq; action = [string]$_.Action; holdId = [string]$_.HoldId; target = [ordered]@{ type = [string]$_.TargetType; id = [int]$_.TargetId; announce = [bool]$_.Announce }; ageMs = [int]$_.AgeMs }
        })
        Send-JsonResponse -Response $response -Body @{ ok = $true; seq = [long]$r.Seq; path = [string]$r.Path; pages = @($r.Pages); commands = $cmds; state = $r.State } -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/stop-all  (no body needed). Emergency stop of every talk session, PC mic
# push and listen. Answers {ok, listensStopped, results}. Priority lane.
function Invoke-RouteVoiceStopAll {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $r = Stop-VoiceAll
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; listensStopped = [int]$r.ListensStopped; results = @($r.Results) } -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/listen  body {headsetId, on:true|false}. Starts or stops listening to a
# headset microphone (mediamtx path mic/<name>). 409 when push to talk is disabled, 400 on bad
# input. Answers {ok, listening, micPath, recordFile, error}. Slow lane (scrcpy start, ~5 s).
function Invoke-RouteVoiceListen {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'listen')) { return }
        # {headsetId, on} for one headset, {headsetIds: [..], on} for several (answer: results per id)
        $many = ($null -ne $json.PSObject.Properties['headsetIds'])
        $ids = @(@($(if ($many) { $json.headsetIds } else { $json.headsetId })) | ForEach-Object { $n = 0; if ([int]::TryParse([string]$_, [ref]$n) -and $n -gt 0) { $n } })
        if ($ids.Count -eq 0 -or $null -eq $json.PSObject.Properties['on'] -or $json.on -isnot [bool]) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'headsetId (or headsetIds) and on (true or false) required' } -StatusCode 400
            return
        }
        $results = @{}
        if ([bool]$json.on) {
            if (-not [bool](Get-VoiceSetting -Name 'enabled')) {
                Send-JsonResponse -Response $response -Body @{ ok = $false; error = (Get-VoiceText -Key 'Disabled' -Fallback 'Push to talk is disabled in the configuration.'); disabled = $true } -StatusCode 409
                return
            }
            foreach ($id in $ids) {
                $scoped = Resolve-VoiceScopedTarget -Operator ([string]$json.operator) -TargetType headset -TargetId $id
                if (-not $scoped.Ok) { $results[[string]$id] = @{ Ok = $false; MicPath = ''; RecordFile = ''; Error = $scoped.Error } }
            }
            $allowed = @($ids | Where-Object { -not $results.ContainsKey([string]$_) })
            if ($allowed.Count) {
                $started = Start-VoiceListenMany -HeadsetIds $allowed
                foreach ($k in $started.Keys) { $results[$k] = $started[$k] }
            }
        } else {
            # ifUnused: the talk button of a capture page leaves a listen alone that another page still plays.
            if ($json.ifUnused -eq $true) {
                Start-Sleep -Milliseconds 300      # the reader that just left is still listed for a moment
                $paths = Get-MediaMtxPathStates
                foreach ($l in @((Get-VoiceState).Listens | Where-Object { $ids -contains $_.HeadsetId })) {
                    if ($paths -and $paths[[string]$l.MicPath] -and $paths[[string]$l.MicPath].Readers -gt 0) { $results[[string]$l.HeadsetId] = @{ Ok = $true; MicPath = ''; RecordFile = ''; Error = '' } }
                }
            }
            foreach ($id in @($ids | Where-Object { -not $results.ContainsKey([string]$_) })) { $results[[string]$id] = @{ Ok = [bool](Stop-VoiceListen -HeadsetId $id).Ok; MicPath = ''; RecordFile = ''; Error = '' } }
        }
        $rows = @($ids | Select-Object -Unique | ForEach-Object {
            $v = $results[[string]$_]
            @{ headsetId = $_; ok = [bool]$v.Ok; listening = ([bool]$json.on -and [bool]$v.Ok); micPath = [string]$v.MicPath; recordFile = [string]$v.RecordFile; error = [string]$v.Error }
        })
        if ($many) { Send-JsonResponse -Response $response -Body @{ ok = (@($rows | Where-Object { -not $_.ok }).Count -eq 0); results = $rows } -Depth 4 }
        else { Send-JsonResponse -Response $response -Body $rows[0] }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/voice/state -> {ok, enabled, maxTalkSec, operators:[...], listens:[...], pushes:[...],
# offHeadsetIds:[id], hushedIds:[id]} (offHeadsetIds = headsets whose push to talk is off; hushedIds = headsets under an
# announcement: their microphone is heard nowhere until it ends).
# Stale entries are cleaned on the way (see Get-VoiceState).
function Invoke-RouteVoiceState {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $device = Get-VoiceRouteDevice -Request $Context.Request
        if ($device) { if ($Context.Request.QueryString['leave'] -eq '1') { $script:VoicePresence.Remove($device) } else { $script:VoicePresence[$device] = $now } }
        foreach ($k in @($script:VoicePresence.Keys)) { if (($now - $script:VoicePresence[$k]) -gt $script:VoicePresenceSec) { $script:VoicePresence.Remove($k) } }
        $s = Get-VoiceState
        $ops = @(@($s.Operators) | ForEach-Object {
            # path = the operator (what a Stream Deck key compares), voicePath = the page that talks
            [ordered]@{ operator = $_.Operator; path = (ConvertTo-VoiceOperatorPath -Operator $_.Operator); voicePath = $_.Path; targetType = $_.TargetType; targetId = $_.TargetId; targetName = $_.TargetName
                        headsetIds = @($_.HeadsetIds); announce = [bool]$_.Announce; startedAt = $_.StartedAt; elapsedSec = $_.ElapsedSec }
        })
        $listens = @(@($s.Listens) | ForEach-Object {
            [ordered]@{ headsetId = $_.HeadsetId; name = $_.Name; state = $_.State; micPath = $_.MicPath; source = $_.Source; fallback = $_.Fallback; scrcpyPid = $_.ScrcpyPid; ffmpegPid = $_.FfmpegPid
                        startedAt = $_.StartedAt; recordFile = $_.RecordFile }
        })
        $pushes = @(@($s.Pushes) | ForEach-Object {
            [ordered]@{ operator = $_.Operator; path = $_.Path; pid = $_.Pid; source = $_.Source; startedAt = $_.StartedAt }
        })
        Send-JsonResponse -Response $response -Body @{
            ok = $true; enabled = [bool](Get-VoiceSetting -Name 'enabled'); maxTalkSec = [int]$s.MaxTalkSec
            registry = @(@(Get-VoiceOperators) | Where-Object { $_.Active -or $_.ScopeId -or $script:VoicePresence.ContainsKey($_.Device) } | ForEach-Object { [ordered]@{ device = $_.Device; name = $_.Name; path = $_.Path; connected = $script:VoicePresence.ContainsKey($_.Device); active = [bool]$_.Active; scopeId = $_.ScopeId; scopeName = $_.ScopeName; role = $_.Role } })
            levels = (ConvertTo-VoiceLevelsAnswer); operators = $ops; hushedIds = @(Get-VoiceHushedHeadsetIds -Operators @($s.Operators)); listens = $listens; lostListens = @($s.Lost); pushes = $pushes; offHeadsetIds = @(Get-VoiceOffHeadsetIds)
            conferences = @(@(Get-VoiceConference) | ForEach-Object { [ordered]@{ key = $_.Key; type = $_.Type; id = $_.Id; by = $_.By; path = $_.Path; running = $_.Running; paused = $_.Paused; waiting = $_.Waiting
                headsets = @($_.Headsets | ForEach-Object { [ordered]@{ id = $_.Id; name = $_.Name; state = $_.State; speaking = $_.Speaking } }) } })
        } -Depth 6
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/voice/delivery?operator=<name>[&voiceId=<id>] -> {ok, active, path, headsets:[{headsetId, name,
# status:'heard'|'silent'|'waiting'|'error'|'idle'|'novoice'|'unreachable', state, packets, lost,
# underruns, levelDb, lastPacketAgoMs, error}], summary:{heard, silent, waiting, failed, total}}.
# Polled by the Talk page (~every 500 ms) while the operator talks, to show which headsets really
# hear the voice. One parallel GET /voice/status per target headset. Slow lane.
function Invoke-RouteVoiceDelivery {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $op = Get-VoiceRouteOperator -Value $request.QueryString['operator']
        if ($null -eq $op) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator too long (max 64 characters)' } -StatusCode 400
            return
        }
        $d = Get-VoiceDelivery -Path (ConvertTo-VoiceTalkPath -Operator $op -VoiceId (Get-VoiceRouteVoiceId -Value $request.QueryString['voiceId']))
        Send-JsonResponse -Response $response -Body @{
            ok = [bool]$d.Ok; active = [bool]$d.Active; path = [string]$d.Path
            headsets = @($d.Headsets); summary = $d.Summary
        } -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/reduce  body {operator, voiceId, headsetIds:[..], db, holdMs} -> {ok, sent:[..], error}. The voice of
# this talk is played more quietly on these headsets only (the page heard its own voice come back). 400 on bad input.
# The voice levels as the pages read them: { speaker, mic, headsets: [ { id, speaker, mic } ], groups: [ { id, speaker, mic } ] }
# (null = the next level up: team, then global).
function ConvertTo-VoiceLevelsAnswer {
    $l = Get-VoiceLevels
    return [ordered]@{
        speaker = [int]$l.Speaker; mic = [int]$l.Mic
        headsets = @($l.Headsets.Keys | Sort-Object | ForEach-Object { [ordered]@{ id = [int]$_; speaker = $l.Headsets[$_].speaker; mic = $l.Headsets[$_].mic } })
        groups = @($l.Groups.Keys | Sort-Object | ForEach-Object { [ordered]@{ id = [int]$_; speaker = $l.Groups[$_].speaker; mic = $l.Groups[$_].mic } })
    }
}

# API: GET /api/voice/levels -> { ok, speaker, mic, headsets, groups }. Backend: Get-VoiceLevels.
function Invoke-RouteVoiceLevels {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $a = ConvertTo-VoiceLevelsAnswer
        $a.ok = $true
        Send-JsonResponse -Response $response -Body $a -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/levels body { headsetId (0 = every headset), groupId (team, optional), kind: speaker | mic, value }
# or { headsetId | groupId, reset: true }.
# Backend: Set-VoiceLevel / Reset-VoiceLevel. Answers the levels like GET.
function Invoke-RouteVoiceLevelsSet {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'levels')) { return }
        $hid = 0; $gid = 0; $val = 0
        [void][int]::TryParse([string]$json.headsetId, [ref]$hid)
        [void][int]::TryParse([string]$json.groupId, [ref]$gid)
        if ($json.reset -eq $true) {
            if ($hid -le 0 -and $gid -le 0) { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'headsetId or groupId required' } -StatusCode 400; return }
            $r = Reset-VoiceLevel -HeadsetId $hid -GroupId $gid
        } else {
            if ([string]$json.kind -notin @('speaker', 'mic') -or -not [int]::TryParse([string]$json.value, [ref]$val)) {
                Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'kind (speaker or mic) and value required' } -StatusCode 400
                return
            }
            $r = Set-VoiceLevel -Kind ([string]$json.kind) -Value $val -HeadsetId $hid -GroupId $gid
        }
        $a = ConvertTo-VoiceLevelsAnswer
        $a.ok = [bool]$r.Ok; $a.error = [string]$r.Error
        Send-JsonResponse -Response $response -Body $a -StatusCode $(if ($r.Ok) { 200 } else { 500 }) -Depth 5
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

function Invoke-RouteVoiceReduce {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'talk')) { return }
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        $op = Get-VoiceRouteOperator -Value $json.operator
        $ids = @(); $db = 0.0; $hold = 0
        try { $ids = @(@($json.headsetIds) | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ }); $db = [double]$json.db; $hold = [int]$json.holdMs } catch { $ids = @() }
        if ($null -eq $op -or $ids.Count -eq 0 -or $ids.Count -gt 200 -or [double]::IsNaN($db)) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator, headsetIds and db required' } -StatusCode 400
            return
        }
        $r = Set-VoiceReduction -Path (ConvertTo-VoiceTalkPath -Operator $op -VoiceId (Get-VoiceRouteVoiceId -Value $json.voiceId)) -HeadsetIds $ids -GainDb $db -HoldMs $hold
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; sent = @($r.Sent); error = [string]$r.Error }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/operator  body {device, name?, not?}. Registers the operator name of a device
# (device = its random id, 8 to 40 letters or digits). An empty name draws one nobody else has, other than
# 'not'. Answers {ok, name, inUse, error}: inUse = another device is using that name now. 400 on bad input.
function Invoke-RouteVoiceOperator {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        $op = Get-VoiceRouteOperator -Value $json.name
        $device = ([string]$json.device).Trim()
        if ($null -eq $op -or $device -notmatch '^[A-Za-z0-9]{8,40}\z') {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'device (8 to 40 letters or digits) and name (max 64 characters) required' } -StatusCode 400
            return
        }
        $r = Register-VoiceOperatorName -DeviceId $device -Name $op -Not ([string]$json.not)
        $code = if ($r.Ok) { 200 } else { 500 }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; name = [string]$r.Name; inUse = [bool]$r.InUse; error = [string]$r.Error } -StatusCode $code
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/operator/scope {by, device, groupId} -> {ok, error}. Puts the operator of a device in
# one voice group, 0 = the global section. by = the device that asks (403 when its profile does not allow it).
function Invoke-RouteVoiceOperatorScope {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'operators.move')) { return }
        $gid = -1
        $by = [string]$json.by; $device = [string]$json.device
        if ($by -notmatch '^[A-Za-z0-9]{8,40}\z' -or $device -notmatch '^[A-Za-z0-9]{8,40}\z' -or -not [int]::TryParse([string]$json.groupId, [ref]$gid) -or $gid -lt 0) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'by, device and groupId (0 = global) required' } -StatusCode 400
            return
        }
        $r = Set-VoiceOperatorScope -DeviceId $device -GroupId $gid -ByDevice $by
        $code = if ($r.Ok) { 200 } else { 403 }
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; error = [string]$r.Error } -StatusCode $code
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/conference {type: group|all, id, on, operator} -> {ok, error}. Switches the conference of a
# voice group or of everybody. Its state is in GET /api/voice/state (conferences).
function Invoke-RouteVoiceConference {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'conference.switch')) { return }
        $type = ([string]$json.type).Trim().ToLowerInvariant(); $id = 0
        [void][int]::TryParse([string]$json.id, [ref]$id)
        if ($type -notin @('group', 'all') -or ($type -eq 'group' -and $id -le 0) -or $json.on -isnot [bool]) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'type (group|all), id and on (true|false) required' } -StatusCode 400
            return
        }
        $by = Get-VoiceRouteOperator -Value $json.operator
        # An operator placed in a group switches that group only.
        $scoped = Resolve-VoiceScopedTarget -Operator $by -TargetType $type -TargetId $id
        if (-not $scoped.Ok -or $scoped.Type -ne $type) {
            $where = if ($scoped.Error) { $scoped.Error } else { Get-VoiceText -Key 'NotAllowed' -Fallback 'Your profile does not allow this.' }
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = $where } -StatusCode 403
            return
        }
        $r = Set-VoiceConference -Type $type -Id $id -On ([bool]$json.on) -By $(if ($by) { $by } else { '?' })
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; error = [string]$r.Error } -StatusCode $(if ($r.Ok) { 200 } else { 409 })
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/voice/listen-target?operator=<name>&type=group|all&id=<n> -> {ok, error, headsets:[{id, name}],
# skipped:[{id, name, reason: off|offline}]}. What "Listen to all" / "Listen to this group" can start.
function Invoke-RouteVoiceListenTarget {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $op = Get-VoiceRouteOperator -Value $request.QueryString['operator']
        $type = ([string]$request.QueryString['type']).ToLowerInvariant()
        $tid = 0
        [void][int]::TryParse([string]$request.QueryString['id'], [ref]$tid)
        if ($null -eq $op -or $type -notin @('group', 'all') -or ($type -eq 'group' -and $tid -le 0)) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator, type (group or all) and id required' } -StatusCode 400
            return
        }
        $r = Resolve-VoiceListenTarget -Operator $op -TargetType $type -TargetId $tid
        Send-JsonResponse -Response $response -Body @{
            ok = [bool]$r.Ok; error = [string]$r.Error
            headsets = @(@($r.Rows) | ForEach-Object { @{ id = $_.Id; name = $_.Name } })
            skipped = @(@($r.Skipped) | ForEach-Object { @{ id = $_.Id; name = $_.Name; reason = $_.Reason } })
        } -Depth 4
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/voice/config[?operator=<name>] -> {ok, settings:{...}, operatorPath, rtspPort,
# webrtcPort, whipBaseUrl, whepBaseUrl, micPathPrefix, mediamtxEnabled, https:{enabled,running,port,
# lastError,caFingerprint}, texts:{key:text}}.
# What the Talk page needs: the PTT settings, the mediamtx path to publish the operator voice to,
# the RTSP/WebRTC ports, the WHIP/WHEP base URL (http://<host>:<webrtc port>, or
# https://<host>:<https port>/webrtc for a page opened over HTTPS) and its translated
# texts (Voice.Talk group; the page has English fallbacks).
function Invoke-RouteVoiceConfig {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $op = Get-VoiceRouteOperator -Value $request.QueryString['operator']
        if ($null -eq $op) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'operator too long (max 64 characters)' } -StatusCode 400
            return
        }
        # Address the browser must use for the WebRTC (WHIP/WHEP) listener of MediaMTX: the host
        # it reached this server on (loopback included: a page on localhost talks to a MediaMTX on
        # the same PC); the LAN address only when the request carries no host at all.
        $hostName = [string]$request.Url.Host
        if ([string]::IsNullOrWhiteSpace($hostName)) {
            try { $lan = Get-ServerLanUrl; if ($lan) { $hostName = ([Uri]$lan).Host } } catch { }
            if (-not $hostName) { $hostName = 'localhost' }
        }
        $webrtcPort = [int]$global:mediamtxWebrtcPort
        # Page served through the HTTPS front (https_talk.ps1): a browser refuses plain HTTP calls from
        # an HTTPS page, so the WHIP/WHEP calls go through the same port under /webrtc. The header is
        # only believed from this PC: the front forwards from loopback and drops a client's own copy.
        $https = Get-TalkHttpsStatus
        $viaHttps = ([string]$request.Headers['X-Forwarded-Proto'] -eq 'https') -and [System.Net.IPAddress]::IsLoopback($request.RemoteEndPoint.Address)
        $webrtcBase = if ($webrtcPort -le 0) { '' }
                      elseif ($viaHttps) { "https://${hostName}:$($https.port)/webrtc" }
                      else { "http://${hostName}:$webrtcPort" }
        Send-JsonResponse -Response $response -Body @{
            ok = $true
            settings = (Get-VoiceSettings)
            operatorPath = (ConvertTo-VoiceOperatorPath -Operator $op)
            rtspPort = [int]$global:mediamtxRtspPort
            webrtcPort = $webrtcPort
            whipBaseUrl = $webrtcBase
            whepBaseUrl = $webrtcBase
            micPathPrefix = (Get-VoiceMicPathPrefix)
            mediamtxEnabled = [bool]$global:mediamtxEnabled
            https = $https
            texts = (Get-VoiceTalkTexts)
        } -Depth 4
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# API: GET /api/voice/ca.crt[?inline=1] -> the PUBLIC certificate of the local authority behind the
# HTTPS Talk page, for a tablet to trust (talk_trust.html). inline=1 leaves the attachment header out:
# iOS then offers to install it as a profile instead of saving a file. 404 when there is none.
function Invoke-RouteVoiceCaCertificate {
    param([Parameter(Mandatory = $true)] $Context)
    $request  = $Context.Request
    $response = $Context.Response
    try {
        $ca = Get-TalkHttpsAuthorityInfo
        if (-not $ca) {
            Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'no certificate' } -StatusCode 404
            return
        }
        $bytes = [System.IO.File]::ReadAllBytes($ca.Path)
        $response.StatusCode      = 200
        $response.ContentType     = 'application/x-x509-ca-cert'
        $response.ContentLength64 = $bytes.Length
        $response.Headers.Add('Cache-Control', 'no-store')
        if ([string]$request.QueryString['inline'] -ne '1') { $response.Headers.Add('Content-Disposition', 'attachment; filename="VRHM-Talk-CA.crt"') }
        $response.OutputStream.Write($bytes, 0, $bytes.Length)
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        Close-HttpResponse -Response $response
    }
    return
}

# ---- sounds (conference start / stop, announcement): modules\voice_ptt.ps1 Get-VoiceSounds and friends -------------

# Largest upload body: the file (3 MB) in base64 plus the name.
$script:VoiceSoundRouteMaxBody = 4300000

# API: GET /api/voice/sounds -> {ok, builtin:[{id, label}], custom:[{id, name, durationSec}],
# choices:{announce, announce_end, conference_start, conference_stop}, maxBytes, maxSec}. The sound lists of the config page.
function Invoke-RouteVoiceSounds {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $s = Get-VoiceSounds
        Send-JsonResponse -Response $response -Body @{
            ok = $true
            builtin = @($s.Builtin | ForEach-Object { @{ id = $_.Id; label = $_.Label } })
            custom = @($s.Custom | ForEach-Object { @{ id = $_.Id; name = $_.Name; durationSec = $_.DurationSec } })
            choices = @{ announce = (Get-VoiceSoundChoice -Kind announce); announce_end = (Get-VoiceSoundChoice -Kind announce_end); conference_start = (Get-VoiceSoundChoice -Kind conference_start); conference_stop = (Get-VoiceSoundChoice -Kind conference_stop) }
            maxBytes = [int]$script:VoiceSoundMaxBytes; maxSec = [int]$script:VoiceSoundMaxSec
        }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/voice/operator-names -> {ok, names[], isDefault, defaults[], maxLength}. The random operator names
# the dice draws from (Get-VoiceRandomNames, table voice_operator_names).
function Invoke-RouteVoiceOperatorNamesGet {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $d = Get-VoiceRandomNames -Detailed
        Send-JsonResponse -Response $response -Body @{ ok = $true; names = @($d.Names); isDefault = [bool]$d.Default; defaults = @($d.Defaults); maxLength = [int]$d.MaxLength }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/voice/operator-names {name} -> {ok, name, error} (400 invalid or already listed);
# POST /api/voice/operator-names/delete {name} -> {ok, error} (404 not listed, 400 the last one);
# POST /api/voice/operator-names/reset {} -> {ok, count, error} (the built-in list back).
function Invoke-RouteVoiceOperatorNamesAdd {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $r = Add-VoiceRandomName -Name ([string]$json.name)
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; name = [string]$r.Name; error = [string]$r.Error } -StatusCode $(if ($r.Ok) { 200 } else { 400 })
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

function Invoke-RouteVoiceOperatorNamesDelete {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $r = Remove-VoiceRandomName -Name ([string]$json.name)
        $unknown = (-not $r.Ok) -and ($r.Error -eq (Get-VoiceText -Key 'OpNameUnknown' -Fallback 'This name is not in the list.'))
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; error = [string]$r.Error } -StatusCode $(if ($r.Ok) { 200 } elseif ($unknown) { 404 } else { 400 })
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

function Invoke-RouteVoiceOperatorNamesReset {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'groups.edit')) { return }
        $r = Reset-VoiceRandomNames
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; count = [int]$r.Count; error = [string]$r.Error } -StatusCode $(if ($r.Ok) { 200 } else { 500 })
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/voice/sounds {name, data: base64 of the file} -> {ok, id, error}. Adds a sound (Add-VoiceSound:
# size and format checked, converted by ffmpeg). The file is written to a temporary name first and removed after.
function Invoke-RouteVoiceSoundAdd {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    $tmp = ''
    try {
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'conference.switch')) { return }
        $body = Read-RequestBody -Request $request -Response $response -MaxBytes $script:VoiceSoundRouteMaxBody
        $json = if ($body) { $body | ConvertFrom-Json } else { $null }
        if (-not $json -or -not $json.data) { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'name and data (base64) required' } -StatusCode 400; return }
        $bytes = $null
        try { $bytes = [Convert]::FromBase64String([string]$json.data) } catch { }
        if (-not $bytes) { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'data is not base64' } -StatusCode 400; return }
        $tmp = Join-Path (Get-VoiceSoundFolder) ('upload_{0}.tmp' -f [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllBytes($tmp, $bytes)
        $r = Add-VoiceSound -Path $tmp -Name ([string]$json.name)
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; id = [string]$r.Id; error = [string]$r.Error } -StatusCode $(if ($r.Ok) { 200 } else { 400 })
    } catch [System.IO.InvalidDataException] {
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        Close-HttpResponse -Response $response
    }
    return
}

# API: POST /api/voice/sounds/delete {id: custom:<id>} -> {ok, error}. A choice that used it goes back to its default.
function Invoke-RouteVoiceSoundDelete {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'conference.switch')) { return }
        $r = Remove-VoiceSound -Id ([string]$json.id)
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; error = [string]$r.Error } -StatusCode $(if ($r.Ok) { 200 } else { 404 })
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/voice/sound-file?id=<builtin:x|custom:x> -> audio/wav. Preview on the config page, and what the
# Talk page plays to its operator when a conference starts or ends or before an announcement.
function Invoke-RouteVoiceSoundFile {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    try {
        $id = [string]$request.QueryString['id']
        $file = if ($id -match '^(builtin|custom):[a-z0-9_-]{1,40}\z') { Get-VoiceSoundFile -Id $id } else { '' }
        if (-not $file) { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'unknown sound' } -StatusCode 404; return }
        $bytes = [System.IO.File]::ReadAllBytes($file)
        $response.StatusCode = 200
        $response.ContentType = 'audio/wav'
        $response.ContentLength64 = $bytes.Length
        $response.Headers.Add('Cache-Control', 'no-cache')
        $response.OutputStream.Write($bytes, 0, $bytes.Length)
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: POST /api/voice/sound {kind: announce | announce_end, operator, target?: {type: all | group, id}} -> {ok, played,
# durationSec, leadMs, error}. Plays the announcement sound (announce: before the Announce talk starts) or the end
# sound (announce_end: once it ended) in the headsets of the announced team (default everybody, always limited to
# the operator's place).
function Invoke-RouteVoiceSoundPlay {
    param([Parameter(Mandatory = $true)] $Context)
    $request = $Context.Request; $response = $Context.Response
    try {
        $json = Read-VoiceRouteJson -Request $request -Response $response
        if (-not $json) { return }
        if (-not (Test-VoiceRoutePermission -Request $request -Response $response -Action 'announce')) { return }
        $kind = [string]$json.kind
        if ($kind -ne 'announce' -and $kind -ne 'announce_end') { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'kind (announce or announce_end) required' } -StatusCode 400; return }
        $op = Get-VoiceRouteOperator -Value $json.operator
        $tt = 'all'; $ti = 0
        if ($json.PSObject.Properties['target'] -and $json.target -and [string]$json.target.type -eq 'group') { $tt = 'group'; [void][int]::TryParse([string]$json.target.id, [ref]$ti) }
        $scoped = Resolve-VoiceScopedTarget -Operator $op -TargetType $tt -TargetId $ti
        if (-not $scoped.Ok) { Send-JsonResponse -Response $response -Body @{ ok = $false; error = [string]$scoped.Error } -StatusCode 403; return }
        $r = Send-VoiceSound -Kind $kind -TargetType $scoped.Type -TargetId ([int]$scoped.Id)
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; played = [bool]$r.Played; durationSec = $r.DurationSec; leadMs = [int]$script:VoiceSoundLeadMs; error = [string]$r.Error }
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}

# API: GET /api/voice/my-operator -> {ok, operator, device, connected, at}. The operator name of the Talk page last seen
# from the calling computer (a Stream Deck on the same PC needs no name of its own); operator '' when none,
# connected = that page polled in the last 30 s. Get-VoiceMyOperator in the console.
function Invoke-RouteVoiceMyOperator {
    param([Parameter(Mandatory = $true)] $Context)
    $response = $Context.Response
    try {
        $r = Get-VoiceMyOperator -ClientIp (Get-VoiceRouteClientIp -Request $Context.Request)
        Send-JsonResponse -Response $response -Body @{ ok = [bool]$r.Ok; operator = [string]$r.Operator; device = [string]$r.Device; connected = [bool]$r.Connected; at = [string]$r.At } -StatusCode $(if ($r.Ok) { 200 } else { 500 })
    } catch {
        try { Send-JsonResponse -Response $response -Body @{ ok = $false; error = 'server error' } -StatusCode 500 } catch {}
    } finally { Close-HttpResponse -Response $response }
    return
}
