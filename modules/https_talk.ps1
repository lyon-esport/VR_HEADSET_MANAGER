# -----------------------------------------------------------------------------
# https_talk.ps1
# HTTPS access to the web UI, IN PARALLEL of the plain HTTP web server (ADR-0052, ADR-0057).
#
# Browsers only give the microphone to a "secure context" (HTTPS or localhost). Operators talk from
# tablets and phones, from the Talk page and from the capture pages, so the whole web UI is also served
# over HTTPS on its own port (PTT.https_port), with the video (WHEP) signalling of MediaMTX under
# /webrtc. The HTTP web server and MediaMTX are unchanged.
#
#   browser --TLS--> VrhmTalkTlsProxy (in the web server process) --HTTP--> 127.0.0.1:<web port>
#                                                                 \-HTTP--> 127.0.0.1:<webrtc port>
#                                                                  (WHIP / WHEP signalling, /webrtc/*)
#
# - A TcpListener + SslStream, not an http.sys binding: no machine certificate store, no netsh
#   sslcert, so no administrator prompt at each certificate renewal. Only the firewall rule needs one.
# - A proxied request reaches the web server from 127.0.0.1 with X-Forwarded-For / -Proto / -Host set by this
#   front (a client's own copies are dropped). No route may trust a loopback caller without checking
#   X-Forwarded-Proto: every page and route of the HTTP site is reachable here (ADR-0057).
# - Certificates: a small local CA (20 years: the one a device trusts, once) plus a server certificate
#   (800 days, replaced by itself), made on this PC when the application starts, stored under
#   data\https (never shipped). Private keys are DPAPI-encrypted for the current Windows user. The CA
#   carries name constraints: it can only vouch for private addresses and this PC's local names.
#
# Functions only; auto-loaded by scripts_init.ps1's module glob.
# -----------------------------------------------------------------------------

$script:TalkHttpsDefaultPort     = 8443
$script:TalkHttpsLeafDays        = 800     # iOS / macOS refuse a server certificate above 825 days, even under a trusted local CA
$script:TalkHttpsRenewBeforeDays = 30
$script:TalkHttpsCaYears         = 20      # what a tablet trusts once: more than 10 years of use
$script:TalkHttpsRetrySec        = 60      # wait after a failed start before trying again
$script:TalkHttpsState           = @{ LastError = ''; RetryAt = [datetime]::MinValue; HostKey = '' }

# The Talk HTTPS settings: @{ Enabled; Port }. Off when push to talk itself is off.
# Example: (Get-TalkHttpsSetting).Port   # -> 8443
function Get-TalkHttpsSetting {
    $enabled = if ($null -ne $global:PTT_https_enabled) { [bool]$global:PTT_https_enabled } else { $true }
    $ptt     = if ($null -ne $global:PTT_enabled) { [bool]$global:PTT_enabled } else { $true }
    $port    = if ($global:PTT_https_port) { [int]$global:PTT_https_port } else { $script:TalkHttpsDefaultPort }
    return @{ Enabled = ($enabled -and $ptt -and [bool]$global:WebServer_enabled); Port = $port }
}

# Folder of the certificate files (data\https). Example: Get-TalkHttpsFolder
function Get-TalkHttpsFolder {
    return (Join-Path (Join-Path $global:ScriptPath 'data') 'https')
}

# $true when an IPv4 address is inside the ranges the local CA may vouch for.
# Example: Test-TalkHttpsAddress -Ip '192.168.1.20'   # -> $true
function Test-TalkHttpsAddress {
    param([string]$Ip)
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse($Ip, [ref]$a)) { return $false }
    if ($a.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $b = $a.GetAddressBytes()
    foreach ($r in @(Get-TalkHttpsAddressRanges)) {
        $hit = $true
        for ($i = 0; $i -lt 4; $i++) { if (($b[$i] -band $r.Mask[$i]) -ne $r.Net[$i]) { $hit = $false; break } }
        if ($hit) { return $true }
    }
    return $false
}

# Address ranges of the CA name constraints: RFC 1918, shared (VPN) space, loopback.
# Example: @(Get-TalkHttpsAddressRanges).Count   # -> 5
function Get-TalkHttpsAddressRanges {
    return @(
        @{ Net = [byte[]](10, 0, 0, 0);    Mask = [byte[]](255, 0, 0, 0) }
        @{ Net = [byte[]](172, 16, 0, 0);  Mask = [byte[]](255, 240, 0, 0) }
        @{ Net = [byte[]](192, 168, 0, 0); Mask = [byte[]](255, 255, 0, 0) }
        @{ Net = [byte[]](100, 64, 0, 0);  Mask = [byte[]](255, 192, 0, 0) }
        @{ Net = [byte[]](127, 0, 0, 0);   Mask = [byte[]](255, 0, 0, 0) }
    )
}

# The names and addresses the server certificate must carry: @{ Ips; Names }. Uses the .NET
# interface list (a few ms), not Get-PrivateNetworks (Get-NetAdapter, too slow for the web loop).
# Example: (Get-TalkHttpsHostSet).Ips -join ', '
function Get-TalkHttpsHostSet {
    $ips = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
            foreach ($u in $nic.GetIPProperties().UnicastAddresses) {
                $ip = [string]$u.Address
                if ((Test-TalkHttpsAddress -Ip $ip) -and -not $ips.Contains($ip)) { $ips.Add($ip) }
            }
        }
    } catch { }
    if (-not $ips.Contains('127.0.0.1')) { $ips.Add('127.0.0.1') }

    $names = New-Object System.Collections.Generic.List[string]
    $names.Add('localhost')
    foreach ($n in @([string]$env:COMPUTERNAME, [string]$global:MdnsResponder_hostname)) {
        $h = ($n.Trim().ToLowerInvariant() -replace '\.local$', '')
        if ($h -notmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$') { continue }
        foreach ($full in @($h, ($h + '.local'))) { if (-not $names.Contains($full)) { $names.Add($full) } }
    }
    return @{ Ips = @($ips | Sort-Object); Names = @($names) }
}

# One DER element (tag, length, content). Example: New-DerElement -Tag 0x30 -Content $bytes
function New-DerElement {
    param([Parameter(Mandatory)][byte]$Tag, [byte[]]$Content = @())
    $out = New-Object System.Collections.Generic.List[byte]
    $out.Add($Tag)
    $n = $Content.Length
    if ($n -lt 128) { $out.Add([byte]$n) }
    elseif ($n -lt 256) { $out.Add([byte]0x81); $out.Add([byte]$n) }
    else { $out.Add([byte]0x82); $out.Add([byte]($n -shr 8)); $out.Add([byte]($n -band 0xFF)) }
    if ($n) { $out.AddRange($Content) }
    return , $out.ToArray()
}

# DER value of the CA name constraints extension (permitted: the given DNS names and their
# sub-names, and Get-TalkHttpsAddressRanges). Example: Get-TalkHttpsNameConstraint -Names 'local'
function Get-TalkHttpsNameConstraint {
    param([Parameter(Mandatory)][string[]]$Names)
    $trees = New-Object System.Collections.Generic.List[byte]
    foreach ($n in $Names) {
        $trees.AddRange([byte[]](New-DerElement -Tag 0x30 -Content (New-DerElement -Tag 0x82 -Content ([System.Text.Encoding]::ASCII.GetBytes($n)))))
    }
    foreach ($r in @(Get-TalkHttpsAddressRanges)) {
        $trees.AddRange([byte[]](New-DerElement -Tag 0x30 -Content (New-DerElement -Tag 0x87 -Content ([byte[]]($r.Net + $r.Mask)))))
    }
    return , (New-DerElement -Tag 0x30 -Content (New-DerElement -Tag 0xA0 -Content $trees.ToArray()))
}

# DPAPI (current Windows user) protection of a private key file.
# Example: Save-TalkHttpsSecret -Path $p -Bytes $pfx ; $pfx = Read-TalkHttpsSecret -Path $p
function Save-TalkHttpsSecret {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes)
    Add-Type -AssemblyName System.Security
    $enc = [System.Security.Cryptography.ProtectedData]::Protect($Bytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    $tmp = $Path + '.tmp'
    [System.IO.File]::WriteAllBytes($tmp, $enc)
    if ([System.IO.File]::Exists($Path)) { [System.IO.File]::Delete($Path) }
    [System.IO.File]::Move($tmp, $Path)
}

function Read-TalkHttpsSecret {
    param([Parameter(Mandatory)][string]$Path)
    Add-Type -AssemblyName System.Security
    $enc = [System.IO.File]::ReadAllBytes($Path)
    return , ([System.Security.Cryptography.ProtectedData]::Unprotect($enc, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser))
}

# A certificate (with its private key) from PFX bytes. Not ephemeral: Windows TLS cannot use an
# in-memory key. Remove-TalkHttpsKeyContainer drops the key container it leaves behind.
# Example: $cert = Import-TalkHttpsPfx -Bytes (Read-TalkHttpsSecret -Path $pfxFile)
function Import-TalkHttpsPfx {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $flags = [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::UserKeySet
    return (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($Bytes, [string]'', $flags))
}

# Name of the key container behind a certificate loaded with Import-TalkHttpsPfx ('' if unknown).
# Example: Get-TalkHttpsKeyContainer -Certificate $cert
function Get-TalkHttpsKeyContainer {
    param([Parameter(Mandatory)]$Certificate)
    try {
        $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate)
        if ($rsa -is [System.Security.Cryptography.RSACng]) { return [string]$rsa.Key.KeyName }
    } catch { }
    return ''
}

# Deletes a key container left by a web server that was killed. Only a name this module recorded
# in data\https\key_container.txt is ever passed. Example: Remove-TalkHttpsKeyContainer -Name $n
function Remove-TalkHttpsKeyContainer {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return }
    try {
        if ([System.Security.Cryptography.CngKey]::Exists($Name)) { ([System.Security.Cryptography.CngKey]::Open($Name)).Delete() }
    } catch { }
}

# New random positive certificate serial number. Example: $serial = New-TalkHttpsSerial
function New-TalkHttpsSerial {
    $b = New-Object byte[] 16
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($b) } finally { $rng.Dispose() }
    $b[0] = [byte](($b[0] -band 0x7F) -bor 0x40)
    return , $b
}

# Creates the local CA and stores it (ca.cer, ca.key, ca.json). Returns the CA certificate.
# Example: $ca = New-TalkHttpsAuthority -Folder $dir -Names @('localhost','local','vr-pc')
function New-TalkHttpsAuthority {
    param([Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string[]]$Names)
    $x = 'System.Security.Cryptography.X509Certificates'
    $rsa = New-Object System.Security.Cryptography.RSACng(2048)
    $subject = 'CN=VRHM Talk CA ({0}), O=VR Headset Manager' -f (([string]$env:COMPUTERNAME) -replace '[^A-Za-z0-9-]', '')
    $req = New-Object "$x.CertificateRequest"($subject, $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $req.CertificateExtensions.Add((New-Object "$x.X509BasicConstraintsExtension"($true, $true, 0, $true)))
    $req.CertificateExtensions.Add((New-Object "$x.X509KeyUsageExtension"([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]'KeyCertSign, CrlSign', $true)))
    $req.CertificateExtensions.Add((New-Object "$x.X509SubjectKeyIdentifierExtension"($req.PublicKey, $false)))
    $nc = Get-TalkHttpsNameConstraint -Names $Names
    $req.CertificateExtensions.Add((New-Object "$x.X509Extension"('2.5.29.30', [byte[]]$nc, $true)))
    $now = [DateTimeOffset]::UtcNow
    $ca = $req.CreateSelfSigned($now.AddDays(-1), $now.AddYears($script:TalkHttpsCaYears))
    $pfx = $ca.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, [string]'')
    Save-TalkHttpsSecret -Path (Join-Path $Folder 'ca.key') -Bytes $pfx
    [System.IO.File]::WriteAllBytes((Join-Path $Folder 'ca.cer'), $ca.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    Write-FileWithoutBom -Path (Join-Path $Folder 'ca.json') -Content (@{ names = @($Names); thumbprint = $ca.Thumbprint } | ConvertTo-Json)
    return $ca
}

# The stored local CA: @{ Certificate; Names }, or $null when missing, unreadable (other Windows
# user), not matching its public file or near its end. Example: $ca = Get-TalkHttpsAuthority -Folder $dir
function Get-TalkHttpsAuthority {
    param([Parameter(Mandatory)][string]$Folder)
    try {
        $keyFile = Join-Path $Folder 'ca.key'; $cerFile = Join-Path $Folder 'ca.cer'; $metaFile = Join-Path $Folder 'ca.json'
        foreach ($f in @($keyFile, $cerFile, $metaFile)) { if (-not (Test-Path -LiteralPath $f)) { return $null } }
        $meta = Get-Content -LiteralPath $metaFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $ca = Import-TalkHttpsPfx -Bytes (Read-TalkHttpsSecret -Path $keyFile)
        $pub = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(, [System.IO.File]::ReadAllBytes($cerFile))
        if ($ca.Thumbprint -ne $pub.Thumbprint -or -not $ca.HasPrivateKey) { return $null }
        # The server certificate must fit inside the life of its CA.
        if ($ca.NotAfter -lt (Get-Date).AddDays($script:TalkHttpsLeafDays + 1)) { return $null }
        return @{ Certificate = $ca; Names = @($meta.names) }
    } catch { return $null }
}

# Server certificate signed by the local CA for the given addresses and names; stored in server.key
# (PFX, DPAPI). Names outside the CA constraints are left out. Returns the PFX bytes.
# Example: $pfx = New-TalkHttpsServerCertificate -Folder $dir -Authority $ca -Ips $h.Ips -Names $h.Names
function New-TalkHttpsServerCertificate {
    param(
        [Parameter(Mandatory)][string]$Folder,
        [Parameter(Mandatory)]$Authority,
        [Parameter(Mandatory)][string[]]$Ips,
        [Parameter(Mandatory)][string[]]$Names
    )
    $x = 'System.Security.Cryptography.X509Certificates'
    $ca = $Authority.Certificate
    $rsa = New-Object System.Security.Cryptography.RSACng(2048)
    $subject = 'CN=VRHM Talk ({0}), O=VR Headset Manager' -f (([string]$env:COMPUTERNAME) -replace '[^A-Za-z0-9-]', '')
    $req = New-Object "$x.CertificateRequest"($subject, $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $req.CertificateExtensions.Add((New-Object "$x.X509BasicConstraintsExtension"($false, $false, 0, $true)))
    $req.CertificateExtensions.Add((New-Object "$x.X509KeyUsageExtension"([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]'DigitalSignature, KeyEncipherment', $true)))
    $eku = New-Object System.Security.Cryptography.OidCollection
    [void]$eku.Add((New-Object System.Security.Cryptography.Oid('1.3.6.1.5.5.7.3.1')))
    $req.CertificateExtensions.Add((New-Object "$x.X509EnhancedKeyUsageExtension"($eku, $false)))
    $req.CertificateExtensions.Add((New-Object "$x.X509SubjectKeyIdentifierExtension"($req.PublicKey, $false)))
    $caSki = $ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.14' } | Select-Object -First 1
    if ($caSki) {
        # RawData = OCTET STRING (04 len keyid); the authority key id wraps the same bytes as [0].
        $keyId = [byte[]]($caSki.RawData[2..($caSki.RawData.Length - 1)])
        $aki = New-DerElement -Tag 0x30 -Content (New-DerElement -Tag 0x80 -Content $keyId)
        $req.CertificateExtensions.Add((New-Object "$x.X509Extension"('2.5.29.35', [byte[]]$aki, $false)))
    }
    $san = New-Object "$x.SubjectAlternativeNameBuilder"
    foreach ($n in $Names) {
        if ($Authority.Names -contains $n -or ($n -like '*.local' -and $Authority.Names -contains 'local')) { $san.AddDnsName($n) }
    }
    foreach ($ip in $Ips) { $san.AddIpAddress([System.Net.IPAddress]::Parse($ip)) }
    $req.CertificateExtensions.Add($san.Build($false))
    $now = [DateTimeOffset]::UtcNow
    $signed = $req.Create($ca, $now.AddDays(-1), $now.AddDays($script:TalkHttpsLeafDays - 1), (New-TalkHttpsSerial))
    $withKey = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($signed, $rsa)
    $pfx = $withKey.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, [string]'')
    Save-TalkHttpsSecret -Path (Join-Path $Folder 'server.key') -Bytes $pfx
    $meta = @{ ips = @($Ips); names = @($Names); notAfter = $signed.NotAfter.ToUniversalTime().ToString('o'); caThumbprint = $ca.Thumbprint }
    Write-FileWithoutBom -Path (Join-Path $Folder 'server.json') -Content ($meta | ConvertTo-Json)
    return , $pfx
}

# Pure decision: '' when the stored server certificate (server.json) still fits, else the reason to
# make a new one. Example: Get-TalkHttpsRenewReason -Meta $meta -HostSet $h -CaThumbprint $t
function Get-TalkHttpsRenewReason {
    param($Meta, [Parameter(Mandatory)]$HostSet, [string]$CaThumbprint, [datetime]$Now = [datetime]::UtcNow)
    if ($null -eq $Meta) { return 'no certificate' }
    if ([string]$Meta.caThumbprint -ne $CaThumbprint) { return 'new local CA' }
    $end = [datetime]::MinValue
    if ($Meta.notAfter -is [datetime]) { $end = $Meta.notAfter }
    elseif (-not [datetime]::TryParse([string]$Meta.notAfter, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$end)) { return 'unreadable end date' }
    if ($end.ToUniversalTime() -lt $Now.ToUniversalTime().AddDays($script:TalkHttpsRenewBeforeDays)) { return 'near its end' }
    # A missing address needs a new certificate; an address that went away does not.
    foreach ($ip in @($HostSet.Ips)) { if (@($Meta.ips) -notcontains $ip) { return "new address $ip" } }
    foreach ($n in @($HostSet.Names)) { if (@($Meta.names) -notcontains $n) { return "new name $n" } }
    return ''
}

# Makes sure the CA and a fitting server certificate exist. Returns @{ Certificate; Renewed; NewCa;
# Reason }. Throws when the certificate cannot be made. Device trust survives every renewal of the
# server certificate: only a new CA has to be installed again.
# Example: $c = Initialize-TalkHttpsCertificate -HostSet (Get-TalkHttpsHostSet)
function Initialize-TalkHttpsCertificate {
    param([Parameter(Mandatory)]$HostSet, [string]$Folder = (Get-TalkHttpsFolder))
    if (-not ('System.Security.Cryptography.X509Certificates.CertificateRequest' -as [type])) { throw '.NET Framework 4.7.2 or later is required' }
    if (-not (Test-Path -LiteralPath $Folder)) { New-Item -ItemType Directory -Path $Folder -Force | Out-Null }
    $containerFile = Join-Path $Folder 'key_container.txt'
    $newCa = $false
    $caObj = Get-TalkHttpsAuthority -Folder $Folder
    if (-not $caObj) {
        $allowed = @(@($HostSet.Names) | Where-Object { $_ -notlike '*.local' }) + 'local'
        $made = New-TalkHttpsAuthority -Folder $Folder -Names $allowed
        $caObj = @{ Certificate = $made; Names = $allowed }
        $newCa = $true
    }
    try {
        $meta = $null
        $metaFile = Join-Path $Folder 'server.json'; $pfxFile = Join-Path $Folder 'server.key'
        if ((Test-Path -LiteralPath $metaFile) -and (Test-Path -LiteralPath $pfxFile)) {
            try { $meta = Get-Content -LiteralPath $metaFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        }
        $reason = Get-TalkHttpsRenewReason -Meta $meta -HostSet $HostSet -CaThumbprint $caObj.Certificate.Thumbprint
        $pfx = $null
        if (-not $reason) { try { $pfx = Read-TalkHttpsSecret -Path $pfxFile } catch { $reason = 'unreadable key file' } }
        if ($reason) { $pfx = New-TalkHttpsServerCertificate -Folder $Folder -Authority $caObj -Ips $HostSet.Ips -Names $HostSet.Names }
        if (Test-Path -LiteralPath $containerFile) {
            Remove-TalkHttpsKeyContainer -Name ([string](Get-Content -LiteralPath $containerFile -Raw -Encoding UTF8)).Trim()
        }
        $cert = Import-TalkHttpsPfx -Bytes $pfx
        Write-FileWithoutBom -Path $containerFile -Content (Get-TalkHttpsKeyContainer -Certificate $cert)
        return @{ Certificate = $cert; Renewed = [bool]$reason; NewCa = $newCa; Reason = $reason }
    } finally {
        try { $caObj.Certificate.Dispose() } catch { }   # also drops the CA key container
    }
}

# Public CA certificate file and SHA-256 fingerprint: @{ Path; Fingerprint }, $null when there is none.
# Example: (Get-TalkHttpsAuthorityInfo).Fingerprint
function Get-TalkHttpsAuthorityInfo {
    param([string]$Folder = (Get-TalkHttpsFolder))
    $cer = Join-Path $Folder 'ca.cer'
    if (-not (Test-Path -LiteralPath $cer)) { return $null }
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = $sha.ComputeHash([System.IO.File]::ReadAllBytes($cer)) } finally { $sha.Dispose() }
        return @{ Path = $cer; Fingerprint = (($hash | ForEach-Object { $_.ToString('X2') }) -join ':') }
    } catch { return $null }
}

# What the HTTPS port may reach on the web server: @{ Exact; Prefix } of "<METHOD> <path>" entries.
# Since ADR-0057 the whole web UI (any plain path, every method the site uses), as on the HTTP port:
# the operators stay on HTTPS so the microphone works from any page. A route that trusts a loopback
# caller must check X-Forwarded-Proto (the front sets it, and drops a client's own copy).
# Example: (Get-TalkHttpsAllowList).Prefix -contains 'GET /'
function Get-TalkHttpsAllowList {
    return @{
        Exact  = @()
        Prefix = @('GET /', 'POST /', 'PUT /', 'PATCH /', 'DELETE /')
    }
}

# Compiles the TLS front (VrhmTalkTlsProxy) once per process. C# 5 only (Add-Type of PowerShell 5.1).
# Example: Initialize-TalkTlsProxyType
function Initialize-TalkTlsProxyType {
    if ('VrhmTalkTlsProxy' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;

// One thread per client connection, which serves its requests one after the other (keep-alive, see Handle);
// a held event stream (/api/events) costs one sleeping thread. Never touches PowerShell.
public sealed class VrhmTalkTlsProxy
{
    // The running instance, visible from every runspace of the web server process.
    public static volatile VrhmTalkTlsProxy Current;

    const int MaxClients = 128;
    const int MaxHeadBytes = 16384;
    const int MaxBodyBytes = 1048576;
    const int HeadTimeoutMs = 10000;
    const int UpstreamTimeoutMs = 300000;       // as long as a browser waits: a slow route must not fail only over HTTPS
    const int IdleTimeoutMs = 15000;            // a kept connection with no new request is closed after this
    const int MaxRequestsPerConnection = 1000;

    readonly TcpListener listener;
    readonly int port, httpPort, webrtcPort;
    readonly HashSet<string> exact;
    readonly string[] prefix;
    volatile X509Certificate2 cert;
    volatile bool running;
    int clients;

    public int Port { get { return port; } }
    public int HttpPort { get { return httpPort; } }
    public int WebrtcPort { get { return webrtcPort; } }
    public bool Running { get { return running; } }

    public VrhmTalkTlsProxy(IPAddress bind, int port, int httpPort, int webrtcPort, X509Certificate2 cert, string[] exact, string[] prefix)
    {
        this.port = port; this.httpPort = httpPort; this.webrtcPort = webrtcPort; this.cert = cert;
        this.exact = new HashSet<string>(exact, StringComparer.Ordinal);
        this.prefix = prefix;
        listener = new TcpListener(bind, port);
        listener.ExclusiveAddressUse = true;
    }

    public void SetCertificate(X509Certificate2 c) { cert = c; }

    public void Start()
    {
        listener.Start(64);
        running = true;
        Thread t = new Thread(AcceptLoop);
        t.IsBackground = true; t.Name = "VrhmTalkTls accept";
        t.Start();
    }

    public void Stop()
    {
        running = false;
        try { listener.Stop(); } catch { }
    }

    void AcceptLoop()
    {
        while (running)
        {
            TcpClient c;
            try { c = listener.AcceptTcpClient(); }
            catch { if (!running) return; Thread.Sleep(50); continue; }
            if (Interlocked.Increment(ref clients) > MaxClients)
            {
                Interlocked.Decrement(ref clients);
                try { c.Close(); } catch { }
                continue;
            }
            try
            {
                Thread t = new Thread(HandleSafe);
                t.IsBackground = true;
                t.Start(c);
            }
            catch { Interlocked.Decrement(ref clients); try { c.Close(); } catch { } }
        }
    }

    void HandleSafe(object o)
    {
        TcpClient c = (TcpClient)o;
        // Hard limit on handshake + request: a client sending one byte at a time cannot hold a slot.
        Timer guard = new Timer(delegate { try { c.Close(); } catch { } }, null, HeadTimeoutMs, Timeout.Infinite);
        try
        {
            c.NoDelay = true;
            c.ReceiveTimeout = HeadTimeoutMs;
            c.SendTimeout = 15000;
            using (SslStream ssl = new SslStream(c.GetStream(), false))
            {
                ssl.AuthenticateAsServer(cert, false, SslProtocols.Tls12, false);
                Handle(c, ssl, guard);
            }
        }
        catch { }
        finally
        {
            guard.Dispose();
            try { c.Close(); } catch { }
            Interlocked.Decrement(ref clients);
        }
    }

    // Reads up to the blank line; what was read past it goes to rest.
    // pre: bytes already received past the previous request (pipelining), searched first.
    static string ReadHead(Stream s, byte[] pre, out byte[] rest)
    {
        rest = new byte[0];
        MemoryStream ms = new MemoryStream();
        byte[] buf = new byte[4096];
        bool usePre = pre != null && pre.Length > 0;
        while (true)
        {
            int n;
            int from = Math.Max(0, (int)ms.Length - 3);
            if (usePre) { ms.Write(pre, 0, pre.Length); n = pre.Length; usePre = false; }
            else
            {
                n = s.Read(buf, 0, buf.Length);
                if (n <= 0) return null;
                ms.Write(buf, 0, n);
            }
            byte[] all = ms.GetBuffer();
            int len = (int)ms.Length;
            for (int i = from; i + 3 < len; i++)
            {
                if (all[i] == 13 && all[i + 1] == 10 && all[i + 2] == 13 && all[i + 3] == 10)
                {
                    rest = new byte[len - i - 4];
                    Buffer.BlockCopy(all, i + 4, rest, 0, rest.Length);
                    return Encoding.GetEncoding(28591).GetString(all, 0, i);
                }
            }
            if (len > MaxHeadBytes) return null;
        }
    }

    static void WriteText(Stream s, string text)
    {
        byte[] b = Encoding.GetEncoding(28591).GetBytes(text);
        s.Write(b, 0, b.Length);
        s.Flush();
    }

    static void Reply(Stream s, string status, string extraHeaders, string body)
    {
        WriteText(s, "HTTP/1.1 " + status + "\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: " + body.Length +
            "\r\nCache-Control: no-store\r\nConnection: close\r\n" + extraHeaders + "\r\n" + body);
    }

    // No encoded separators, dots or backslashes: what is checked is exactly what is forwarded.
    public static bool IsPlainPath(string p)
    {
        if (p.Length == 0 || p[0] != '/' || p.Contains("//") || p.Contains("..") || p.Contains("\\")) return false;
        foreach (char ch in p) if (ch <= ' ' || ch > '~') return false;
        string l = p.ToLowerInvariant();
        return !(l.Contains("%2f") || l.Contains("%5c") || l.Contains("%2e") || l.Contains("%25") || l.Contains("%00"));
    }

    public bool IsAllowed(string method, string path)
    {
        if (!IsPlainPath(path)) return false;
        string key = (method == "HEAD" ? "GET" : method) + " " + path;
        if (exact.Contains(key)) return true;
        foreach (string p in prefix) if (key.StartsWith(p, StringComparison.Ordinal)) return true;
        return false;
    }

    // /webrtc/ptt/op-<name>/whip[/<session>] (operator voice) and /webrtc/<path>/whep[/<session>] (any stream:
    // video of the captures, microphone of the headsets) only.
    public static string MapWebrtc(string method, string path)
    {
        if (!path.StartsWith("/webrtc/", StringComparison.Ordinal) || !IsPlainPath(path)) return null;
        if (!(method == "POST" || method == "PATCH" || method == "DELETE" || method == "OPTIONS")) return null;
        string[] seg = path.Split('/');   // "", webrtc, <path segments>, whip|whep, [session]
        int k = Array.IndexOf(seg, "whep");
        if (k < 0) k = Array.IndexOf(seg, "whip");
        if (k < 3 || k > 5 || seg.Length > k + 2) return null;
        for (int i = 2; i < k; i++) if (seg[i].Length == 0) return null;
        bool talk = seg[k] == "whip" && k == 4 && seg[2] == "ptt" && seg[3].StartsWith("op-", StringComparison.Ordinal);
        bool watch = seg[k] == "whep";
        return (talk || watch) ? path.Substring(7) : null;
    }

    static bool IsHop(string name)
    {
        switch (name.ToLowerInvariant())
        {
            case "connection": case "keep-alive": case "proxy-connection": case "upgrade": case "te":
            case "expect": case "forwarded": case "host": return true;
            // Set by this proxy only: a client-sent value must never reach the server.
            case "x-forwarded-for": case "x-forwarded-proto": case "x-forwarded-host": return true;
        }
        return name.StartsWith("x-forwarded-", StringComparison.OrdinalIgnoreCase);
    }

    // Keep-alive (both ways): a browser sends many small requests (polls of the pages); one TLS handshake and one
    // local connection per request was most of the cost of this front. A connection serves requests one after the
    // other while each answer has a known length (Content-Length, or none for HEAD / 204 / 304); an answer without
    // one (an event stream, a chunked reply), a WebRTC signalling request or "Connection: close" from either side
    // ends the connection after it, as before. Idle connections close after IdleTimeoutMs.
    void Handle(TcpClient c, SslStream ssl, Timer guard)
    {
        TcpClient up = null;
        NetworkStream us = null;
        int upPortNow = -1;
        byte[] carry = new byte[0];
        try
        {
            for (int reqNo = 0; running && reqNo < MaxRequestsPerConnection; reqNo++)
            {
                if (reqNo > 0)
                {
                    c.ReceiveTimeout = IdleTimeoutMs;
                    guard.Change(IdleTimeoutMs + HeadTimeoutMs, Timeout.Infinite);
                }
                if (!HandleOne(c, ssl, guard, ref up, ref us, ref upPortNow, ref carry)) return;
            }
        }
        finally
        {
            if (up != null) { try { up.Close(); } catch { } }
        }
    }

    // One request of a client connection. Returns true when the connection stays open for the next one.
    bool HandleOne(TcpClient c, SslStream ssl, Timer guard, ref TcpClient up, ref NetworkStream us, ref int upPortNow, ref byte[] carry)
    {
        byte[] rest;
        string head = ReadHead(ssl, carry, out rest);
        carry = new byte[0];
        if (head == null) return false;
        guard.Change(HeadTimeoutMs, Timeout.Infinite);
        string[] lines = head.Split(new string[] { "\r\n" }, StringSplitOptions.None);
        string[] rl = lines[0].Split(' ');
        if (rl.Length != 3 || !rl[2].StartsWith("HTTP/1.", StringComparison.Ordinal) || !rl[1].StartsWith("/", StringComparison.Ordinal))
        { Reply(ssl, "400 Bad Request", "", "bad request"); return false; }
        string method = rl[0], target = rl[1];
        int q = target.IndexOf('?');
        string path = q < 0 ? target : target.Substring(0, q);
        string query = q < 0 ? "" : target.Substring(q);
        bool clientClose = rl[2] == "HTTP/1.0";

        string host = "", accept = "";
        int bodyLen = 0;
        List<string> headers = new List<string>();
        for (int i = 1; i < lines.Length; i++)
        {
            int k = lines[i].IndexOf(':');
            if (k <= 0 || lines[i][0] == ' ' || lines[i][0] == '\t' || lines[i][k - 1] == ' ')
            { Reply(ssl, "400 Bad Request", "", "bad header"); return false; }
            string name = lines[i].Substring(0, k), val = lines[i].Substring(k + 1).Trim();
            string low = name.ToLowerInvariant();
            if (low == "transfer-encoding") { Reply(ssl, "411 Length Required", "", "length required"); return false; }
            if (low == "content-length")
            {
                int v;
                if (bodyLen != 0 || !int.TryParse(val, System.Globalization.NumberStyles.None, null, out v)) { Reply(ssl, "400 Bad Request", "", "bad length"); return false; }
                bodyLen = v;
                continue;
            }
            if (low == "connection")
            {
                if (val.IndexOf("close", StringComparison.OrdinalIgnoreCase) >= 0) clientClose = true;
                else if (val.IndexOf("keep-alive", StringComparison.OrdinalIgnoreCase) >= 0) clientClose = false;
            }
            if (low == "host") host = val;
            if (low == "accept") accept = val;
            if (!IsHop(name)) headers.Add(name + ": " + val);
        }
        string hostName = CleanHost(host);
        if (hostName == null) { Reply(ssl, "400 Bad Request", "", "bad host"); return false; }
        // The address the browser used, with its port: the web server compares it with Origin (Get-RequestSiteHost).
        string siteHost = hostName;
        int pc = host.IndexOf(':');
        if (pc >= 0 && pc < host.Length - 1)
        {
            int hp;
            if (!int.TryParse(host.Substring(pc + 1), System.Globalization.NumberStyles.None, null, out hp) || hp < 1 || hp > 65535)
            { Reply(ssl, "400 Bad Request", "", "bad host"); return false; }
            siteHost += ":" + hp;
        }

        string mapped = webrtcPort > 0 ? MapWebrtc(method, path) : null;
        bool rtc = mapped != null;
        if (!rtc && !IsAllowed(method, path))
        {
            if (method == "GET" && IsPlainPath(path) && accept.IndexOf("text/html", StringComparison.OrdinalIgnoreCase) >= 0)
                Reply(ssl, "302 Found", "Location: http://" + hostName + ":" + httpPort + path + query.Replace("\r", "").Replace("\n", "") + "\r\n", "");
            else
                Reply(ssl, "403 Forbidden", "", "not available over the HTTPS port");
            return false;
        }

        // A small body is read first; a large one (an upload) is streamed to the web server as it comes.
        bool streamBody = bodyLen > MaxBodyBytes;
        int got = Math.Min(rest.Length, bodyLen);
        byte[] body = new byte[streamBody ? got : bodyLen];
        Buffer.BlockCopy(rest, 0, body, 0, got);
        if (rest.Length > bodyLen)
        {
            // The next request(s) already arrived behind this one (pipelining): kept for the next round.
            carry = new byte[rest.Length - bodyLen];
            Buffer.BlockCopy(rest, bodyLen, carry, 0, carry.Length);
        }
        while (!streamBody && got < bodyLen)
        {
            int n = ssl.Read(body, got, bodyLen - got);
            if (n <= 0) return false;
            got += n;
        }
        guard.Change(Timeout.Infinite, Timeout.Infinite);

        // The upstream connection is kept for the web server (it answers keep-alive); a WebRTC request gets its own.
        int upPort = rtc ? webrtcPort : httpPort;
        bool reused = up != null && upPortNow == upPort && !rtc;
        // A kept connection the web server already closed (readable with nothing to read): a new one, so a POST is
        // never sent into a dead connection (it is not retried, see below).
        if (reused) { try { if (up.Client.Poll(0, SelectMode.SelectRead) && up.Client.Available == 0) reused = false; } catch { reused = false; } }
        if (!reused && up != null) { try { up.Close(); } catch { } up = null; us = null; }

        StringBuilder sb = new StringBuilder();
        sb.Append(method).Append(' ').Append(rtc ? mapped : path).Append(query).Append(" HTTP/1.1\r\n");
        sb.Append("Host: ").Append(rtc ? "127.0.0.1:" + webrtcPort : hostName + ":" + httpPort).Append("\r\n");
        foreach (string h in headers) sb.Append(h).Append("\r\n");
        sb.Append("X-Forwarded-Proto: https\r\nX-Forwarded-Host: ").Append(siteHost).Append("\r\nX-Forwarded-For: ").Append(((IPEndPoint)c.Client.RemoteEndPoint).Address).Append("\r\n");
        if (bodyLen > 0 || method == "POST" || method == "PATCH") sb.Append("Content-Length: ").Append(bodyLen).Append("\r\n");
        sb.Append(rtc ? "Connection: close\r\n\r\n" : "Connection: keep-alive\r\n\r\n");
        string reqHead = sb.ToString();

        string rh = null;
        byte[] first = new byte[0];
        for (int attempt = 0; attempt < 2 && rh == null; attempt++)
        {
            if (up == null)
            {
                up = new TcpClient(AddressFamily.InterNetwork);
                try { up.Connect(IPAddress.Loopback, upPort); }
                catch { try { up.Close(); } catch { } up = null; Reply(ssl, "502 Bad Gateway", "", rtc ? "media server not reachable" : "web server not reachable"); return false; }
                up.NoDelay = true;
                up.ReceiveTimeout = UpstreamTimeoutMs;
                up.SendTimeout = 15000;
                us = up.GetStream();
                upPortNow = upPort;
                reused = false;
            }
            try
            {
                WriteText(us, reqHead);
                if (!streamBody && bodyLen > 0) { us.Write(body, 0, bodyLen); us.Flush(); }
                if (streamBody)
                {
                    if (got > 0) us.Write(body, 0, got);
                    byte[] chunk = new byte[65536];
                    while (got < bodyLen)
                    {
                        int n = ssl.Read(chunk, 0, Math.Min(chunk.Length, bodyLen - got));
                        if (n <= 0) return false;
                        us.Write(chunk, 0, n);
                        got += n;
                    }
                    us.Flush();
                }
                rh = ReadHead(us, new byte[0], out first);
            }
            catch { rh = null; }
            if (rh == null)
            {
                // A kept connection the web server closed meanwhile: once more on a new one (nothing was answered).
                // Only a GET / HEAD: a POST may have been handled before the connection dropped (a talk started twice).
                try { up.Close(); } catch { }
                up = null; us = null;
                if (!reused || streamBody || !(method == "GET" || method == "HEAD")) break;
            }
        }
        if (rh == null) { Reply(ssl, "502 Bad Gateway", "", "no answer"); return false; }

        string[] rlines = rh.Split(new string[] { "\r\n" }, StringSplitOptions.None);
        int status = 0;
        string[] sl = rlines[0].Split(' ');
        if (sl.Length > 1) int.TryParse(sl[1], out status);
        long contentLength = -1;
        bool chunked = false, upClose = false;
        StringBuilder o = new StringBuilder();
        o.Append(rlines[0]).Append("\r\n");
        for (int i = 1; i < rlines.Length; i++)
        {
            int k = rlines[i].IndexOf(':');
            if (k <= 0) continue;
            string low = rlines[i].Substring(0, k).ToLowerInvariant();
            string val = rlines[i].Substring(k + 1).Trim();
            if (low == "connection") { if (val.IndexOf("close", StringComparison.OrdinalIgnoreCase) >= 0) upClose = true; continue; }
            if (low == "keep-alive") continue;
            if (low == "content-length") { long cl; if (long.TryParse(val, out cl) && cl >= 0) contentLength = cl; }
            if (low == "transfer-encoding" && val.IndexOf("chunked", StringComparison.OrdinalIgnoreCase) >= 0) chunked = true;
            if (rtc && low == "location")
            {
                // The session resource must come back through this port.
                string loc = val;
                Uri abs;
                if (loc.StartsWith("http", StringComparison.OrdinalIgnoreCase) && Uri.TryCreate(loc, UriKind.Absolute, out abs)) loc = abs.PathAndQuery;
                if (loc.StartsWith("/", StringComparison.Ordinal)) loc = "/webrtc" + loc;
                o.Append("Location: ").Append(loc).Append("\r\n");
                continue;
            }
            o.Append(rlines[i]).Append("\r\n");
        }
        bool noBody = method == "HEAD" || status == 204 || status == 304 || (status >= 100 && status < 200);
        bool sized = !chunked && (noBody || contentLength >= 0);
        long toCopy = noBody ? 0 : contentLength;
        bool keep = sized && !rtc && !clientClose && status != 101;
        o.Append(keep ? "Connection: keep-alive\r\n\r\n" : "Connection: close\r\n\r\n");
        WriteText(ssl, o.ToString());

        if (!sized)
        {
            // Length unknown (event stream, chunked reply): relay until the last chunk or until the web server
            // closes, then close. The web server keeps its side open about 2 minutes after a chunked reply:
            // waiting for that would hold one of the MaxClients slots for nothing.
            ChunkEnd end = chunked ? new ChunkEnd() : null;
            bool ended = false;
            if (first.Length > 0) { ssl.Write(first, 0, first.Length); ssl.Flush(); ended = end != null && end.Feed(first, first.Length); }
            byte[] sbuf = new byte[16384];
            while (running && !ended)
            {
                int n = us.Read(sbuf, 0, sbuf.Length);
                if (n <= 0) break;
                ssl.Write(sbuf, 0, n);
                ssl.Flush();
                ended = end != null && end.Feed(sbuf, n);
            }
            try { up.Close(); } catch { }
            up = null; us = null;
            return false;
        }

        long sent = 0;
        int firstUse = (int)Math.Min(first.Length, toCopy);
        if (firstUse > 0) { ssl.Write(first, 0, firstUse); sent = firstUse; }
        byte[] buf = new byte[16384];
        while (sent < toCopy && running)
        {
            int n = us.Read(buf, 0, (int)Math.Min(buf.Length, toCopy - sent));
            if (n <= 0) break;
            ssl.Write(buf, 0, n);
            sent += n;
        }
        ssl.Flush();
        if (sent < toCopy || upClose || first.Length > firstUse || rtc)
        {
            try { up.Close(); } catch { }
            up = null; us = null;
            if (sent < toCopy) return false;
        }
        return keep;
    }

    // Finds the end of a chunked body in the bytes as they pass (RFC 9112, 7.1): the "0" chunk, then its
    // trailer lines up to an empty one. Malformed data never ends it: the relay then stops with the connection.
    sealed class ChunkEnd
    {
        const int Size = 0, Data = 1, Trailer = 2, Broken = 3;
        int state = Size, lineLen;
        long left;             // chunk bytes still to come, with their CRLF
        bool digits = true;    // still inside the size, before an extension
        bool any;

        // True once the whole body has passed.
        public bool Feed(byte[] b, int n)
        {
            for (int i = 0; i < n; i++)
            {
                if (state == Broken) return false;
                if (state == Data)
                {
                    long take = Math.Min(left, n - i);
                    left -= take;
                    i += (int)take - 1;
                    if (left == 0) { state = Size; digits = true; any = false; }
                    continue;
                }
                int ch = b[i];
                if (state == Trailer)
                {
                    if (ch == 10) { if (lineLen == 0) return true; lineLen = 0; }
                    else if (ch != 13) lineLen++;
                    continue;
                }
                if (ch == 10)
                {
                    if (!any) { state = Broken; continue; }
                    if (left == 0) { state = Trailer; lineLen = 0; }
                    else { left += 2; state = Data; }
                    continue;
                }
                int v = ch >= '0' && ch <= '9' ? ch - '0' : ch >= 'a' && ch <= 'f' ? ch - 'a' + 10 : ch >= 'A' && ch <= 'F' ? ch - 'A' + 10 : -1;
                if (digits && v >= 0 && left < (1L << 50)) { left = left * 16 + v; any = true; }
                else digits = false;
            }
            return false;
        }
    }

    // Host header without its port; null when it is not a plain host name or IPv4 address.
    static string CleanHost(string h)
    {
        int k = h.IndexOf(':');
        if (k >= 0) h = h.Substring(0, k);
        if (h.Length == 0 || h.Length > 253) return null;
        foreach (char ch in h) if (!(ch >= 'a' && ch <= 'z' || ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9' || ch == '.' || ch == '-' || ch == '_')) return null;
        return h;
    }
}
'@
}

# The running HTTPS front of this process, or $null. Example: if (Get-TalkHttpsProxy) { 'on' }
function Get-TalkHttpsProxy {
    $t = 'VrhmTalkTlsProxy' -as [type]
    if (-not $t) { return $null }
    $p = $t::Current
    if ($p -and $p.Running) { return $p }
    return $null
}

# $true once the startup setup (computer_setup.ps1) has handled the firewall rule of this port.
# Listening before that would make Windows show its own "allow access" box, whose Cancel writes a
# lasting Block rule for PowerShell. Example: Test-TalkHttpsFirewallReady -Port 8443
function Test-TalkHttpsFirewallReady {
    param([Parameter(Mandatory)][int]$Port)
    try { $s = Get-FwState } catch { return $false }
    return ($null -ne $s -and [string]$s.TalkHttpsPort -eq [string]$Port)
}

# Starts, stops or refreshes the HTTPS front so it matches the settings and the PC addresses. Called
# by the web server at start and by its housekeeping (every 10 s at most): cheap when nothing changed.
# A failure never touches the HTTP server: it is logged once and tried again a minute later.
# Returns $true when HTTPS is up. Example: Sync-TalkHttpsServer -HttpPort 8080
function Sync-TalkHttpsServer {
    param([Parameter(Mandatory)][int]$HttpPort)
    $st = $script:TalkHttpsState
    $set = Get-TalkHttpsSetting
    $webrtc = if ($global:mediamtxEnabled) { [int]$global:mediamtxWebrtcPort } else { 0 }
    $proxy = Get-TalkHttpsProxy
    if ($proxy -and (-not $set.Enabled -or $proxy.Port -ne $set.Port -or $proxy.WebrtcPort -ne $webrtc -or $proxy.HttpPort -ne $HttpPort)) {
        Stop-TalkHttpsServer
        $proxy = $null
        $st.RetryAt = [datetime]::MinValue
    }
    if (-not $set.Enabled) { return $false }
    if (-not $proxy -and [datetime]::UtcNow -lt $st.RetryAt) { return $false }
    try {
        # The certificate is made at the first start, also when the firewall step is still to come.
        if (-not $proxy -and -not (Get-TalkHttpsAuthorityInfo)) { (Initialize-TalkHttpsCertificate -HostSet (Get-TalkHttpsHostSet)).Certificate.Dispose() }
        if (-not $proxy -and -not (Test-TalkHttpsFirewallReady -Port $set.Port)) {
            throw (Get-VoiceText -Key 'HttpsFirewallPending' -Fallback 'the Windows firewall rule is not set up yet. Restart the application and approve the administrator prompt.')
        }
        $hostSet = Get-TalkHttpsHostSet
        $hostKey = (@($hostSet.Ips) + @($hostSet.Names)) -join '|'
        $today = [datetime]::UtcNow.ToString('yyyyMMdd')
        if ($proxy -and $st.HostKey -eq ($hostKey + '|' + $today)) { return $true }
        $c = Initialize-TalkHttpsCertificate -HostSet $hostSet
        if ($c.NewCa) { Write-Log (Get-VoiceText -Key 'HttpsNewCa' -Fallback 'Talk over HTTPS: new local certificate authority created. Tablets that trusted the previous one must trust it again.') -Level INFO }
        if ($c.Renewed) { Write-Log ("Talk over HTTPS: server certificate created ({0})" -f $c.Reason) -Level DEBUG }
        if ($proxy) {
            $proxy.SetCertificate($c.Certificate)
        } else {
            Initialize-TalkTlsProxyType
            $allow = Get-TalkHttpsAllowList
            $new = New-Object VrhmTalkTlsProxy([System.Net.IPAddress]::Any, $set.Port, $HttpPort, $webrtc, $c.Certificate, [string[]]$allow.Exact, [string[]]$allow.Prefix)
            $new.Start()
            [VrhmTalkTlsProxy]::Current = $new
            Write-Log ((Get-VoiceText -Key 'HttpsListening' -Fallback 'Talk page also served over HTTPS on port {0}.') -f $set.Port) -Level SUCCESS
        }
        $st.HostKey = $hostKey + '|' + $today
        $st.LastError = ''
        return $true
    } catch {
        $err = [string]$_.Exception.GetBaseException().Message
        if ($st.LastError -ne $err) {
            Write-Log ((Get-VoiceText -Key 'HttpsFailed' -Fallback 'The Talk page cannot be served over HTTPS on port {0}: {1}') -f $set.Port, $err) -Level WARNING
        }
        $st.LastError = $err
        $st.RetryAt = [datetime]::UtcNow.AddSeconds($script:TalkHttpsRetrySec)
        return [bool]$proxy
    }
}

# Stops the HTTPS front of this process (no effect when it is not running). Example: Stop-TalkHttpsServer
function Stop-TalkHttpsServer {
    $t = 'VrhmTalkTlsProxy' -as [type]
    if (-not $t) { return }
    $p = $t::Current
    if ($p) { $p.Stop() }
    $t::Current = $null
}

# HTTPS facts for the pages and the console: @{ enabled; running; port; lastError; caFingerprint }.
# Outside the web server process "running" comes from a connection to the local port.
# Example: (Get-TalkHttpsStatus).running
function Get-TalkHttpsStatus {
    $set = Get-TalkHttpsSetting
    $running = [bool](Get-TalkHttpsProxy)
    if (-not $running -and $set.Enabled -and -not $global:IsWebServerProcess) {
        $tcp = New-Object System.Net.Sockets.TcpClient
        try { $running = $tcp.ConnectAsync('127.0.0.1', $set.Port).Wait(500) -and $tcp.Connected } catch { $running = $false } finally { $tcp.Close() }
    }
    $ca = Get-TalkHttpsAuthorityInfo
    return [ordered]@{
        enabled       = [bool]$set.Enabled
        running       = $running
        port          = [int]$set.Port
        lastError     = [string]$script:TalkHttpsState.LastError
        caFingerprint = $(if ($ca) { $ca.Fingerprint } else { '' })
    }
}

# Where a plain HTTP request for the Talk page must be sent: '' = serve it here (this PC), else the
# page that reopens it in HTTPS. Another device never gets the Talk page over HTTP, also while HTTPS
# is down: the microphone cannot work there, and the redirect page then says what is wrong. Pure.
# Example: Get-TalkHttpsRedirect -RemoteAddress '192.168.1.50'   # -> /talk_trust.html
function Get-TalkHttpsRedirect {
    param($RemoteAddress)
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse([string]$RemoteAddress, [ref]$a)) { return '' }
    if ([System.Net.IPAddress]::IsLoopback($a)) { return '' }
    return '/talk_trust.html'
}
