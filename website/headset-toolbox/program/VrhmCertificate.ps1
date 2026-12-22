<#
.SYNOPSIS
    Makes this PC trust the certificate of the VRHM server, so its HTTPS pages open without a warning.

.DESCRIPTION
    Dot-sourced by Start-VrhmToolbox.ps1. The server signs its HTTPS pages with its own small
    authority (GET /api/voice/ca.crt, public part only). This file puts that authority in the Windows
    trusted roots, which Chrome and Edge both use:
      - toolbox running as Administrator (always the case of the kiosk agent): the store of the whole
        PC, with no question, so a kiosk that starts by itself never waits for an answer;
      - otherwise: the store of the current user. Windows itself asks for a confirmation, once.
        An answer of No is remembered; menu option [5] asks again.

    Only a certificate limited to private addresses and local names is accepted (Test-VrhmCaCertificate).
    The download is plain HTTP: the toolbox trusts the server it was pointed at, as it already does
    for adb.exe and the kiosk commands. Nothing here ever stops the toolbox: HTTPS is a comfort.
#>

$script:VrhmCaPath = '/api/voice/ca.crt'
# Bare names that are public domains: a CA allowed to sign for "com" could sign for every .com site.
$script:VrhmPublicNames = @('com', 'net', 'org', 'info', 'biz', 'gov', 'edu', 'mil', 'int', 'app', 'dev', 'xyz', 'online', 'site', 'shop', 'cloud', 'tech', 'store', 'bank', 'google', 'microsoft')

function Read-VrhmDerElement {
    # Internal. One DER element at -Offset: @{ Tag; Start; End } (content = Start..End-1). Throws when cut short.
    param([byte[]]$Bytes, [int]$Offset, [int]$Limit)
    if ($Offset + 2 -gt $Limit) { throw 'bad certificate data' }
    $len = [int]$Bytes[$Offset + 1]; $start = $Offset + 2
    if ($len -ge 128) {
        $n = $len - 128
        if ($n -lt 1 -or $n -gt 2 -or $start + $n -gt $Limit) { throw 'bad certificate data' }
        $len = 0
        for ($i = 0; $i -lt $n; $i++) { $len = $len * 256 + [int]$Bytes[$start + $i] }
        $start += $n
    }
    if ($start + $len -gt $Limit) { throw 'bad certificate data' }
    return @{ Tag = [int]$Bytes[$Offset]; Start = $start; End = $start + $len }
}

function Test-VrhmPrivateRange {
    # Internal. True when an IPv4 network + mask (8 bytes) lies inside a private, VPN or loopback range.
    param([byte[]]$Value)
    if ($Value.Length -ne 8) { return $false }
    foreach ($r in @(@(10, 0, 255, 0), @(172, 16, 255, 240), @(192, 168, 255, 255), @(100, 64, 255, 192), @(127, 0, 255, 0))) {
        if ((($Value[4] -band $r[2]) -eq $r[2]) -and (($Value[5] -band $r[3]) -eq $r[3]) -and
            (($Value[0] -band $r[2]) -eq $r[0]) -and (($Value[1] -band $r[3]) -eq $r[1])) { return $true }
    }
    return $false
}

function Test-VrhmCaCertificate {
    <#
    .SYNOPSIS
    Checks that a certificate is a VRHM authority that can only vouch for private addresses and local
    names. Returns '' when it is acceptable, else the reason.
    .EXAMPLE
    if (-not (Test-VrhmCaCertificate -Certificate $ca)) { 'safe to trust' }
    #>
    param([Parameter(Mandatory = $true)]$Certificate)

    if ($Certificate.Subject -notmatch '^CN=VRHM Talk CA \(' -or $Certificate.Subject -cne $Certificate.Issuer) { return 'not a VRHM certificate' }
    if ($Certificate.HasPrivateKey) { return 'unexpected private key' }
    if ((Get-Date) -gt $Certificate.NotAfter) { return 'expired' }
    $ext = @($Certificate.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.30' })
    if ($ext.Count -ne 1 -or -not $ext[0].Critical) { return 'not limited to private addresses' }
    try {
        $b = [byte[]]$ext[0].RawData
        $outer = Read-VrhmDerElement -Bytes $b -Offset 0 -Limit $b.Length
        $permitted = Read-VrhmDerElement -Bytes $b -Offset $outer.Start -Limit $outer.End
        if ($outer.Tag -ne 0x30 -or $permitted.Tag -ne 0xA0 -or $permitted.End -ne $outer.End) { return 'unknown limits' }
        $names = 0; $ranges = 0; $at = $permitted.Start
        while ($at -lt $permitted.End) {
            $tree = Read-VrhmDerElement -Bytes $b -Offset $at -Limit $permitted.End
            $base = Read-VrhmDerElement -Bytes $b -Offset $tree.Start -Limit $tree.End
            if ($tree.Tag -ne 0x30 -or $base.Tag -notin @(0x82, 0x87) -or $base.End -ne $tree.End -or $base.End -le $base.Start) { return 'unknown limits' }
            $value = [byte[]]$b[$base.Start..($base.End - 1)]
            if ($base.Tag -eq 0x87) {
                if (-not (Test-VrhmPrivateRange -Value $value)) { return 'covers public addresses' }
                $ranges++
            } else {
                # A computer name, alone or with .local: never a public domain.
                $name = [System.Text.Encoding]::ASCII.GetString($value).ToLowerInvariant()
                if ($name -notmatch '^[a-z0-9-]{3,63}(\.local)?$' -and $name -notmatch '^[a-z0-9-]{1,2}\.local$') { return "covers the name '$name'" }
                if ($script:VrhmPublicNames -contains $name) { return "covers the public domain '$name'" }
                $names++
            }
            $at = $tree.End
        }
        # Without one of the two kinds, that kind would not be limited at all.
        if (-not $names -or -not $ranges) { return 'not limited to private addresses' }
    } catch { return 'unreadable limits' }
    return ''
}

function Get-VrhmServerCertificate {
    <#
    .SYNOPSIS
    Downloads the server's public authority certificate; $null when it has none (HTTPS off, older VRHM)
    or does not answer.
    #>
    param([Parameter(Mandatory = $true)][string]$ServerUrl)
    try {
        $r = Invoke-WebRequest -Uri ($ServerUrl.TrimEnd('/') + $script:VrhmCaPath) -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
        return (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(, [byte[]]$r.Content))
    } catch { return $null }
}

function Test-VrhmCertificateInstalled {
    # True when this exact certificate is a trusted root, for the whole PC or for this user.
    param([Parameter(Mandatory = $true)][string]$Thumbprint)
    foreach ($location in 'LocalMachine', 'CurrentUser') {
        if (Test-Path -LiteralPath ("Cert:\{0}\Root\{1}" -f $location, $Thumbprint)) { return $true }
    }
    return $false
}

function Add-VrhmTrustedRoot {
    # Adds the certificate to the trusted roots of LocalMachine (administrator, silent) or CurrentUser
    # (Windows asks; No = exception). In the PC store it also replaces older certificates of the same server.
    param([Parameter(Mandatory = $true)]$Certificate, [switch]$WholePc)
    $location = if ($WholePc) { 'LocalMachine' } else { 'CurrentUser' }
    $store = New-Object System.Security.Cryptography.X509Certificates.X509Store('Root', $location)
    $store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
    try {
        $store.Add($Certificate)
        if ($WholePc) {
            foreach ($old in @($store.Certificates | Where-Object { $_.Subject -ceq $Certificate.Subject -and $_.Thumbprint -ne $Certificate.Thumbprint })) { $store.Remove($old) }
        }
    } finally { $store.Close() }
}

function Get-VrhmCertificateRefusedPath {
    # Holds the fingerprint the user said No to; next to the server cache.
    return (Join-Path (Split-Path -Parent (Get-VrhmServerCachePath)) 'vrhm_certificate_refused.txt')
}

function Install-VrhmServerCertificate {
    <#
    .SYNOPSIS
    Makes this PC trust the server's HTTPS pages. Does nothing when it already does. Never throws.
    .PARAMETER Force
    Asked for from the menu: tells the result in every case, and asks again after a No.
    .EXAMPLE
    Install-VrhmServerCertificate -ServerUrl 'http://192.168.1.37:8080'
    #>
    param([Parameter(Mandatory = $true)][string]$ServerUrl, [switch]$Force)

    $ca = Get-VrhmServerCertificate -ServerUrl $ServerUrl
    if (-not $ca) {
        if ($Force) { Write-Host "The server has no HTTPS certificate to share (HTTPS off, older VRHM, or server not reachable)." -ForegroundColor Yellow }
        return
    }
    if (Test-VrhmCertificateInstalled -Thumbprint $ca.Thumbprint) {
        if ($Force) { Write-Host "This PC already trusts the VRHM server certificate." -ForegroundColor Green }
        return
    }
    $why = Test-VrhmCaCertificate -Certificate $ca
    if ($why) {
        Write-Host "The certificate of $ServerUrl was not installed: $why." -ForegroundColor Yellow
        return
    }

    $admin = Test-IsAdmin
    $refused = Get-VrhmCertificateRefusedPath
    if (-not $admin -and -not $Force) {
        $no = ''
        try { $no = [string](Get-Content -LiteralPath $refused -Raw -ErrorAction Stop) } catch { }
        if ($no.Trim() -eq $ca.Thumbprint) { return }
    }

    Write-Host "Installing the VRHM server certificate (secure pages without a warning)..." -ForegroundColor Cyan
    if (-not $admin) {
        Write-Host "Windows asks for a confirmation: click Yes. Thumbprint: $($ca.Thumbprint)" -ForegroundColor Yellow
    }
    try {
        Add-VrhmTrustedRoot -Certificate $ca -WholePc:$admin
        Remove-Item -LiteralPath $refused -Force -ErrorAction SilentlyContinue
        Write-Host "Done: Chrome and Edge on this PC trust the VRHM HTTPS pages (restart the browser if it was open)." -ForegroundColor Green
    } catch {
        if (-not $admin) { try { Set-Content -LiteralPath $refused -Value $ca.Thumbprint -Encoding ASCII } catch { } }
        Write-Host "Certificate not installed: $($_.Exception.GetBaseException().Message)" -ForegroundColor Yellow
        Write-Host "The HTTP pages work as before. Menu option [5] tries again." -ForegroundColor Yellow
    }
}

if (-not $global:VrhmToolboxLoadingLibraries) {
    $vrhmHere  = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
    $vrhmEntry = Join-Path $vrhmHere 'Start-VrhmToolbox.ps1'
    Write-Host "This file is a part of the toolbox, not its entry point. Starting Start-VrhmToolbox.ps1" -ForegroundColor Yellow
    if (-not (Test-Path -LiteralPath $vrhmEntry)) {
        Write-Host "Start-VrhmToolbox.ps1 was not found next to this file: $vrhmEntry" -ForegroundColor Red
        return
    }
    & $vrhmEntry @args
}
