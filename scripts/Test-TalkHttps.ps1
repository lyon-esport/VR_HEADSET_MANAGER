# Test-TalkHttps.ps1
# Checks of the HTTPS Talk page (modules\https_talk.ps1, ADR-0052): certificates, renewal rule,
# allowlist, redirect rule, firewall task, and a real TLS round trip through the front against a
# small stub server. Everything listens on 127.0.0.1 only and all files go to a temporary folder:
# the running application, its certificates and the firewall are not touched.
# Example: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Test-TalkHttps.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'modules\utils.ps1')
. (Join-Path $root 'modules\voice_ptt.ps1')
. (Join-Path $root 'modules\https_talk.ps1')
. (Join-Path $root 'modules\computer_setup.ps1')
function Write-Log { param($Message, $Level) $script:Logged += "[$Level] $Message" }
$script:Logged = @(); $script:Pass = 0; $script:Fail = 0
function Assert-Case([string]$Name, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { $script:Pass++; Write-Host "  PASS  $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL  $Name  $Detail" -ForegroundColor Red }
}
function Get-FreeLoopbackPort {
    $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $l.Start(); $p = $l.LocalEndpoint.Port; $l.Stop(); return $p
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('vrhm_talk_https_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$stub = $null; $proxy = $null
try {
    Write-Host 'Settings'
    $global:WebServer_enabled = $true; $global:PTT_enabled = $true; $global:PTT_https_enabled = $null; $global:PTT_https_port = $null
    $s = Get-TalkHttpsSetting
    Assert-Case 'on by default, port 8443' ($s.Enabled -and $s.Port -eq 8443)
    $global:PTT_enabled = $false
    Assert-Case 'still on when Talk is off, with its firewall port' ((Get-TalkHttpsSetting).Enabled -and (Get-TalkHttpsFirewallPort) -eq 8443)
    $global:PTT_enabled = $true; $global:PTT_https_enabled = $false
    Assert-Case 'off with https_enabled = false, no firewall port' (-not (Get-TalkHttpsSetting).Enabled -and (Get-TalkHttpsFirewallPort) -eq 0)
    $global:PTT_https_enabled = $true

    Write-Host 'Addresses'
    foreach ($ip in '192.168.1.5', '10.1.2.3', '172.31.0.1', '100.100.1.1', '127.0.0.1') { Assert-Case "allowed $ip" (Test-TalkHttpsAddress -Ip $ip) }
    foreach ($ip in '8.8.8.8', '172.32.0.1', '169.254.1.1', '::1', 'x') { Assert-Case "refused $ip" (-not (Test-TalkHttpsAddress -Ip $ip)) }

    Write-Host 'Redirect rule'
    Assert-Case 'tablet is sent to the HTTPS redirect page' ((Get-TalkHttpsRedirect -RemoteAddress '192.168.1.50') -eq '/talk_trust.html')
    Assert-Case 'tablet IPv6 too' ((Get-TalkHttpsRedirect -RemoteAddress 'fe80::1') -eq '/talk_trust.html')
    Assert-Case 'localhost stays on http' ((Get-TalkHttpsRedirect -RemoteAddress '127.0.0.1') -eq '')
    Assert-Case 'localhost IPv6 stays on http' ((Get-TalkHttpsRedirect -RemoteAddress '::1') -eq '')

    Write-Host 'Certificates'
    $hs = @{ Ips = @('127.0.0.1', '192.168.1.20'); Names = @('localhost', 'vr-pc', 'vr-pc.local') }
    $c1 = Initialize-TalkHttpsCertificate -HostSet $hs -Folder $tmp
    Assert-Case 'first run makes a CA and a certificate' ($c1.NewCa -and $c1.Renewed -and $c1.Certificate.HasPrivateKey)
    $ca = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(, [System.IO.File]::ReadAllBytes((Join-Path $tmp 'ca.cer')))
    Assert-Case 'public CA file holds no private key' (-not $ca.HasPrivateKey)
    $san = ($c1.Certificate.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' }).Format($false)
    Assert-Case 'addresses and names in the certificate' ($san -match '192\.168\.1\.20' -and $san -match 'vr-pc\.local' -and $san -match 'localhost') $san
    Assert-Case 'CA carries critical name constraints' (@($ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.30' -and $_.Critical }).Count -eq 1)
    Assert-Case 'server certificate within the 825 days iOS accepts' (($c1.Certificate.NotAfter - $c1.Certificate.NotBefore).TotalDays -le 825)
    Assert-Case 'CA usable for more than 10 years' ($ca.NotAfter.AddDays(-801) -gt (Get-Date).AddYears(10))
    $chain = New-Object System.Security.Cryptography.X509Certificates.X509Chain
    $chain.ChainPolicy.RevocationMode = 'NoCheck'; $chain.ChainPolicy.VerificationFlags = 'AllowUnknownCertificateAuthority'
    [void]$chain.ChainPolicy.ExtraStore.Add($ca); [void]$chain.Build($c1.Certificate)
    $bad = @($chain.ChainStatus | Where-Object { [string]$_.Status -ne 'UntrustedRoot' })
    Assert-Case 'chain is valid apart from the untrusted root' ($bad.Count -eq 0 -and $chain.ChainElements.Count -eq 2) (($bad | ForEach-Object { $_.Status }) -join ',')
    $raw = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes((Join-Path $tmp 'ca.key')))
    $plainOk = $true; try { [void](New-Object System.Security.Cryptography.X509Certificates.X509Certificate2((Join-Path $tmp 'ca.key'), '')) } catch { $plainOk = $false }
    Assert-Case 'CA key file is encrypted' (-not $plainOk -and $raw -notmatch 'PRIVATE KEY')
    $c2 = Initialize-TalkHttpsCertificate -HostSet $hs -Folder $tmp
    Assert-Case 'second run reuses both' (-not $c2.NewCa -and -not $c2.Renewed -and $c2.Certificate.Thumbprint -eq $c1.Certificate.Thumbprint)
    $hs2 = @{ Ips = @('127.0.0.1', '192.168.1.99'); Names = $hs.Names }
    $c3 = Initialize-TalkHttpsCertificate -HostSet $hs2 -Folder $tmp
    Assert-Case 'new address: new certificate, same CA' (-not $c3.NewCa -and $c3.Renewed -and $c3.Reason -match '192\.168\.1\.99')
    $meta = Get-Content -LiteralPath (Join-Path $tmp 'server.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $t = [string]$meta.caThumbprint
    Assert-Case 'an address that went away needs nothing' ((Get-TalkHttpsRenewReason -Meta $meta -HostSet @{ Ips = @('127.0.0.1'); Names = @('localhost') } -CaThumbprint $t) -eq '')
    Assert-Case 'renewed 30 days before the end' ((Get-TalkHttpsRenewReason -Meta $meta -HostSet $hs2 -CaThumbprint $t -Now ([datetime]::UtcNow.AddDays(780))) -eq 'near its end')
    Assert-Case 'renewed under a new CA' ((Get-TalkHttpsRenewReason -Meta $meta -HostSet $hs2 -CaThumbprint 'AA') -eq 'new local CA')
    Assert-Case 'fingerprint shown to the operator' ((Get-TalkHttpsAuthorityInfo -Folder $tmp).Fingerprint -match '^([0-9A-F]{2}:){31}[0-9A-F]{2}$')

    Write-Host 'Allowlist'
    Initialize-TalkTlsProxyType
    $webPort = Get-FreeLoopbackPort; $tlsPort = Get-FreeLoopbackPort
    $allow = Get-TalkHttpsAllowList
    $proxy = New-Object VrhmTalkTlsProxy([System.Net.IPAddress]::Loopback, $tlsPort, $webPort, $webPort, $c3.Certificate, [string[]]$allow.Exact, [string[]]$allow.Prefix)
    # ADR-0057: the whole web UI is served (as on the HTTP port); only malformed paths are refused.
    foreach ($ok in 'GET /', 'GET /vrhm_talk.html', 'GET /video_monitor.html', 'GET /assets/vrhm_talk.js', 'POST /api/voice/ptt/start', 'GET /api/events', 'GET /api/config', 'POST /api/apps/upload') { $a = $ok -split ' '; Assert-Case "allowed $ok" ($proxy.IsAllowed($a[0], $a[1])) }
    foreach ($no in 'GET /assets/../api/config', 'GET /assets/%2e%2e/api/config', 'GET /assets/..%2fapi/config', 'GET /assets/%252e', 'GET /assets\..\x', 'GET //assets/x', 'GET /API/VOICE/../config') {
        $a = $no -split ' '; Assert-Case "refused $no" (-not $proxy.IsAllowed($a[0], $a[1]))
    }
    Assert-Case 'WHIP path mapped' ([VrhmTalkTlsProxy]::MapWebrtc('POST', '/webrtc/ptt/op-manu/whip') -eq '/ptt/op-manu/whip')
    Assert-Case 'WHEP session path mapped' ([VrhmTalkTlsProxy]::MapWebrtc('DELETE', '/webrtc/mic/q3_red/whep/abc-1') -eq '/mic/q3_red/whep/abc-1')
    Assert-Case 'video WHEP path mapped' ([VrhmTalkTlsProxy]::MapWebrtc('POST', '/webrtc/q3_red/whep') -eq '/q3_red/whep')
    Assert-Case 'video WHEP session path mapped' ([VrhmTalkTlsProxy]::MapWebrtc('PATCH', '/webrtc/live/q3_red/whep/s-1') -eq '/live/q3_red/whep/s-1')
    foreach ($no in '/webrtc/q3_red/whip', '/webrtc/whep', '/webrtc//whep', '/webrtc/mic/q3_red/whip', '/webrtc/ptt/other/whip', '/webrtc/ptt/op-a/../x/whip', '/webrtc/a/b/c/d/whep') { Assert-Case "media path refused $no" ($null -eq [VrhmTalkTlsProxy]::MapWebrtc('POST', $no)) }

    Write-Host 'TLS round trip'
    $stub = [powershell]::Create()
    [void]$stub.AddScript({
        param($port)
        $l = New-Object System.Net.HttpListener; $l.Prefixes.Add("http://127.0.0.1:$port/"); $l.Prefixes.Add("http://localhost:$port/"); $l.Start()
        while ($l.IsListening) {
            $c = $l.GetContext(); $q = $c.Request; $a = $c.Response
            if ($q.Url.LocalPath -eq '/api/voice/quit') { $a.Close(); $l.Stop(); break }
            $body = (New-Object System.IO.StreamReader($q.InputStream)).ReadToEnd()
            if ($q.Url.LocalPath -like '/ptt/*') { $a.StatusCode = 201; $a.Headers.Add('Location', '/ptt/op-a/whip/sess1') }
            $txt = '{0}|{1}|{2}|{3}|{4}|site={5}' -f $q.HttpMethod, $q.RawUrl, $q.UserHostName, $q.Headers['X-Forwarded-Proto'], $body, $q.Headers['X-Forwarded-Host']
            if ($q.Url.LocalPath -eq '/api/events') {
                $a.SendChunked = $true
                foreach ($n in 1..3) { $b = [Text.Encoding]::ASCII.GetBytes("data: $n`n`n"); $a.OutputStream.Write($b, 0, $b.Length); $a.OutputStream.Flush(); Start-Sleep -Milliseconds 300 }
            } else { $b = [Text.Encoding]::UTF8.GetBytes($txt); $a.OutputStream.Write($b, 0, $b.Length) }
            $a.Close()
        }
    }).AddArgument($webPort)
    $stubRun = $stub.BeginInvoke()
    $proxy.Start(); Start-Sleep -Milliseconds 400

    # One raw request through TLS; returns the whole answer. The certificate is checked by thumbprint.
    function Invoke-TlsRequest([string]$Text) {
        $tcp = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $tlsPort)
        $tcp.ReceiveTimeout = 30000   # a connection left open fails the test instead of stalling it
        try {
            $cb = [System.Net.Security.RemoteCertificateValidationCallback] { param($o, $cert, $ch, $e) return ($cert.GetCertHashString() -eq $script:WantThumb) }
            $ssl = New-Object System.Net.Security.SslStream($tcp.GetStream(), $false, $cb)
            $ssl.AuthenticateAsClient('localhost', $null, [System.Security.Authentication.SslProtocols]::Tls12, $false)
            $b = [Text.Encoding]::ASCII.GetBytes($Text); $ssl.Write($b, 0, $b.Length); $ssl.Flush()
            $script:FirstByteMs = -1; $sw = [Diagnostics.Stopwatch]::StartNew()
            $ms = New-Object System.IO.MemoryStream; $buf = New-Object byte[] 8192
            while (($n = $ssl.Read($buf, 0, $buf.Length)) -gt 0) { if ($script:FirstByteMs -lt 0) { $script:FirstByteMs = $sw.ElapsedMilliseconds }; $ms.Write($buf, 0, $n) }
            $script:TotalMs = $sw.ElapsedMilliseconds
            return [Text.Encoding]::UTF8.GetString($ms.ToArray())
        } finally { $tcp.Close() }
    }
    $script:WantThumb = $c3.Certificate.Thumbprint
    $g = Invoke-TlsRequest "GET /api/voice/config?operator=a HTTP/1.1`r`nHost: localhost:$tlsPort`r`nX-Forwarded-Proto: evil`r`n`r`n"
    Assert-Case 'GET forwarded with the http host and one X-Forwarded-Proto' ($g -match '^HTTP/1\.1 200' -and $g -match [regex]::Escape("GET|/api/voice/config?operator=a|localhost:$webPort|https|")) $g
    # The stub sends no length, so its answers are chunked and it keeps its side open for about 2 minutes.
    Assert-Case 'a chunked answer ends the connection at its last chunk' ($g -match '(?im)^Transfer-Encoding: chunked' -and $g.EndsWith("0`r`n`r`n") -and $script:TotalMs -lt 5000) "$($script:TotalMs) ms"
    $g = Invoke-TlsRequest "GET /api/version HTTP/1.1`r`nHost: localhost:$tlsPort`r`nX-Forwarded-Host: evil.example`r`n`r`n"
    Assert-Case 'the address the browser used is passed on, a client copy dropped' ($g -match "\|site=localhost:$tlsPort(\r|$)" -and $g -notmatch 'evil') $g
    $g = Invoke-TlsRequest "GET /api/version HTTP/1.1`r`nHost: localhost:99999`r`n`r`n"
    Assert-Case 'bad port in Host refused' ($g -match '^HTTP/1\.1 400') $g
    $g = Invoke-TlsRequest "POST /api/voice/ptt/start HTTP/1.1`r`nHost: localhost`r`nContent-Length: 7`r`n`r`n{`"a`":1}"
    Assert-Case 'POST body forwarded' ($g -match [regex]::Escape('|{"a":1}')) $g
    $g = Invoke-TlsRequest "POST /webrtc/ptt/op-a/whip HTTP/1.1`r`nHost: localhost`r`nContent-Length: 3`r`n`r`nv=0"
    Assert-Case 'WHIP answer comes back with a Location on this port' ($g -match '^HTTP/1\.1 201' -and $g -match '(?m)^Location: /webrtc/ptt/op-a/whip/sess1\r?$') $g
    $g = Invoke-TlsRequest "GET /api/events HTTP/1.1`r`nHost: localhost`r`n`r`n"
    Assert-Case 'event stream passes as it comes' ($g -match 'data: 3' -and $script:TotalMs - $script:FirstByteMs -gt 350) "first=$($script:FirstByteMs) total=$($script:TotalMs)"
    $g = Invoke-TlsRequest "GET / HTTP/1.1`r`nHost: localhost`r`n`r`n"
    Assert-Case 'root is the home page of the site, over HTTPS' ($g -match '^HTTP/1\.1 200' -and $g -match [regex]::Escape('GET|/|'))
    $g = Invoke-TlsRequest "GET /recordings.html HTTP/1.1`r`nHost: localhost`r`nAccept: text/html`r`n`r`n"
    Assert-Case 'another page stays on HTTPS' ($g -match '^HTTP/1\.1 200' -and $g -match [regex]::Escape('GET|/recordings.html|')) $g
    $big = 'x' * 1500000
    $g = Invoke-TlsRequest ("POST /api/apps/upload HTTP/1.1`r`nHost: localhost`r`nContent-Length: {0}`r`n`r`n{1}" -f $big.Length, $big)
    Assert-Case 'a large upload is streamed through' ($g -match '^HTTP/1\.1 200' -and $g.Length -gt 1500000) ("length " + $g.Length)
    $g = Invoke-TlsRequest "POST /api/voice/stop-all HTTP/1.1`r`nHost: localhost`r`nTransfer-Encoding: chunked`r`n`r`n0`r`n`r`n"
    Assert-Case 'chunked request refused' ($g -match '^HTTP/1\.1 411')
    $g = Invoke-TlsRequest "GET /api/version HTTP/1.1`r`nHost: evil/@x`r`n`r`n"
    Assert-Case 'bad host refused' ($g -match '^HTTP/1\.1 400')
    $c4 = Initialize-TalkHttpsCertificate -HostSet @{ Ips = @('127.0.0.1', '10.0.0.7'); Names = $hs.Names } -Folder $tmp
    $proxy.SetCertificate($c4.Certificate); $script:WantThumb = $c4.Certificate.Thumbprint
    $g = Invoke-TlsRequest "GET /api/version HTTP/1.1`r`nHost: localhost`r`n`r`n"
    Assert-Case 'certificate replaced while running' ($g -match '^HTTP/1\.1 200')
    [void](Invoke-TlsRequest "GET /api/voice/quit HTTP/1.1`r`nHost: localhost`r`n`r`n")
    $proxy.Stop()
    $still = $true; try { $z = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $tlsPort); $z.Close() } catch { $still = $false }
    Assert-Case 'stopped' (-not $still)

    Write-Host 'Startup rule'
    function Get-FwState { return $script:FakeFw }
    $global:ScriptPath = $tmp   # the certificate of this step goes to the temporary folder too
    $script:FakeFw = $null
    Assert-Case 'no listening before the firewall step' (-not (Sync-TalkHttpsServer -HttpPort $webPort) -and -not (Get-TalkHttpsProxy) -and ($script:Logged -join '') -match 'firewall')
    Assert-Case 'certificate made at the first start anyway' (Test-Path -LiteralPath (Join-Path $tmp 'data\https\ca.cer'))
    $n = $script:Logged.Count; $script:TalkHttpsState.RetryAt = [datetime]::MinValue; [void](Sync-TalkHttpsServer -HttpPort $webPort)
    Assert-Case 'the same reason is logged once' ($script:Logged.Count -eq $n)
    $script:FakeFw = [PSCustomObject]@{ TalkHttpsPort = 8443 }
    Assert-Case 'ready once the setup handled this port' ((Test-TalkHttpsFirewallReady -Port 8443) -and -not (Test-TalkHttpsFirewallReady -Port 9443))

    Write-Host 'Firewall task'
    function Get-NetFirewallRule { return @() }
    $task = Unblock-TalkHttpsFirewallRule
    Assert-Case 'task for a missing rule' ($task -is [hashtable] -and $task.Script -match '-LocalPort 8443 ' -and $task.Script -notmatch 'WebServer')
    $perr = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($task.Script + "`n" + $task.VerifyScript, [ref]$null, [ref]$perr)
    Assert-Case 'task scripts parse' ($perr.Count -eq 0)
    Assert-Case 'setup state tracks the port' ((Get-FwStateInputs -HostExe 'x').TalkHttpsPort -eq 8443)
    $global:mediamtxEnabled = $false
    Assert-Case 'firewall warning covers the port' (@((Get-VrhmFirewallTargets).Ports | Where-Object { $_.Port -eq 8443 -and $_.Role -eq 'talk-https-port' }).Count -eq 1)
} finally {
    if ($proxy) { $proxy.Stop() }
    if ($stub -and -not $stubRun.IsCompleted) { try { [void](New-Object System.Net.WebClient).DownloadString("http://127.0.0.1:$webPort/api/voice/quit") } catch { } }
    foreach ($kc in @((Join-Path $tmp 'key_container.txt'), (Join-Path $tmp 'data\https\key_container.txt'))) {
        if (Test-Path -LiteralPath $kc) { Remove-TalkHttpsKeyContainer -Name ([string](Get-Content -LiteralPath $kc -Raw -Encoding UTF8)).Trim() }
    }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host ("{0} passed, {1} failed" -f $script:Pass, $script:Fail) -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
exit $(if ($script:Fail) { 1 } else { 0 })
