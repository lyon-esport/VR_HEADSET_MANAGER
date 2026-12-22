# Test-ToolboxCertificate.ps1
# Checks of the toolbox's certificate install (website\headset-toolbox\program\VrhmCertificate.ps1):
# which certificates are accepted, and when it installs, stays silent or asks. The Windows certificate
# stores, the server and the administrator check are faked: nothing is installed on this PC.
# Example: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Test-ToolboxCertificate.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:fails = 0; $script:count = 0
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')   # Assert-Case
. (Join-Path $root 'modules\https_talk.ps1')    # the server's own name constraints
$global:VrhmToolboxLoadingLibraries = $true
try { . (Join-Path $root 'website\headset-toolbox\program\VrhmCertificate.ps1') }
finally { Remove-Variable -Name VrhmToolboxLoadingLibraries -Scope Global }

$x = 'System.Security.Cryptography.X509Certificates'
function New-TestCa([byte[]]$Constraint, [string]$Subject = 'CN=VRHM Talk CA (VR-PC), O=VR Headset Manager', [bool]$Critical = $true, [int]$Years = 5) {
    $rsa = [System.Security.Cryptography.RSA]::Create()
    $req = New-Object "$x.CertificateRequest"($Subject, $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $req.CertificateExtensions.Add((New-Object "$x.X509BasicConstraintsExtension"($true, $true, 0, $true)))
    if ($Constraint) { $req.CertificateExtensions.Add((New-Object "$x.X509Extension"('2.5.29.30', $Constraint, $Critical))) }
    $now = [DateTimeOffset]::UtcNow
    $full = $req.CreateSelfSigned($now.AddYears(-10), $now.AddYears($Years))
    return (New-Object "$x.X509Certificate2"(, $full.Export('Cert')))
}
function New-Tree([int]$Tag, [byte[]]$Value) { return , [byte[]](New-DerElement -Tag 0x30 -Content (New-DerElement -Tag $Tag -Content $Value)) }
function New-Constraint([byte[]]$Trees) { return , [byte[]](New-DerElement -Tag 0x30 -Content (New-DerElement -Tag 0xA0 -Content $Trees)) }
$dns = { param($n) , [byte[]](New-Tree 0x82 ([System.Text.Encoding]::ASCII.GetBytes($n))) }
$lan = [byte[]](New-Tree 0x87 ([byte[]](192, 168, 0, 0, 255, 255, 0, 0)))

# --- which certificates are accepted
$good = New-TestCa (Get-TalkHttpsNameConstraint -Names @('localhost', 'vr-pc', 'vr-pc.local'))
Assert-Case 'accepted: the limits the server really writes' ((Test-VrhmCaCertificate -Certificate $good) -eq '') (Test-VrhmCaCertificate -Certificate $good)
Assert-Case 'refused: no limits' ((Test-VrhmCaCertificate -Certificate (New-TestCa $null)) -ne '')
Assert-Case 'refused: limits not critical' ((Test-VrhmCaCertificate -Certificate (New-TestCa (Get-TalkHttpsNameConstraint -Names 'vr-pc') -Critical $false)) -ne '')
Assert-Case 'refused: another subject' ((Test-VrhmCaCertificate -Certificate (New-TestCa (Get-TalkHttpsNameConstraint -Names 'vr-pc') -Subject 'CN=Evil CA')) -ne '')
Assert-Case 'refused: expired' ((Test-VrhmCaCertificate -Certificate (New-TestCa (Get-TalkHttpsNameConstraint -Names 'vr-pc') -Years -1)) -eq 'expired')
foreach ($n in 'google.com', 'com', 'fr', 'bank', 'evil.local.com', '') {
    Assert-Case "refused: name '$n'" ((Test-VrhmCaCertificate -Certificate (New-TestCa (New-Constraint ([byte[]]((& $dns $n) + $lan))))) -ne '')
}
foreach ($r in @(@(0, 0, 0, 0, 0, 0, 0, 0), @(8, 8, 8, 0, 255, 255, 255, 0), @(192, 168, 0, 0, 255, 0, 0, 0), @(172, 0, 0, 0, 255, 0, 0, 0))) {
    Assert-Case ("refused: range {0}" -f ($r -join '.')) ((Test-VrhmCaCertificate -Certificate (New-TestCa (New-Constraint ([byte[]]((& $dns 'vr-pc') + (New-Tree 0x87 ([byte[]]$r))))))) -ne '')
}
Assert-Case 'refused: addresses not limited' ((Test-VrhmCaCertificate -Certificate (New-TestCa (New-Constraint (& $dns 'vr-pc')))) -ne '')
Assert-Case 'refused: names not limited' ((Test-VrhmCaCertificate -Certificate (New-TestCa (New-Constraint $lan))) -ne '')
Assert-Case 'refused: cut data' ((Test-VrhmCaCertificate -Certificate (New-TestCa ([byte[]](0x30, 0x20, 0xA0, 0x10)))) -ne '')

# --- when it installs
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('vrhm_tbcert_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$script:served = $good; $script:admin = $false; $script:trusted = @(); $script:adds = @(); $script:sayNo = $false
function Get-VrhmServerCachePath { return (Join-Path $tmp 'vrhm_server_cache.json') }
function Test-IsAdmin { return $script:admin }
function Get-VrhmServerCertificate { param($ServerUrl) return $script:served }
function Test-VrhmCertificateInstalled { param($Thumbprint) return ($script:trusted -contains $Thumbprint) }
function Add-VrhmTrustedRoot {
    param($Certificate, [switch]$WholePc)
    $script:adds += $(if ($WholePc) { 'pc' } else { 'user' })
    if ($script:sayNo) { throw 'The operation was canceled by the user.' }
    $script:trusted += $Certificate.Thumbprint
}
function Invoke-Install([switch]$Force) { $script:adds = @(); Install-VrhmServerCertificate -ServerUrl 'http://10.0.0.5:8080' -Force:$Force 6>$null }
try {
    $script:sayNo = $true; Invoke-Install
    Assert-Case 'normal mode: asks for this user' (($script:adds -join ',') -eq 'user')
    Invoke-Install
    Assert-Case 'after a No: not asked again at the next start' ($script:adds.Count -eq 0)
    $script:sayNo = $false; Invoke-Install -Force
    Assert-Case 'menu option 5: asks again, then trusted' (($script:adds -join ',') -eq 'user' -and $script:trusted.Count -eq 1)
    Invoke-Install
    Assert-Case 'already trusted: nothing to do' ($script:adds.Count -eq 0)
    $script:trusted = @(); $script:admin = $true; Invoke-Install
    Assert-Case 'administrator (kiosk): whole PC' (($script:adds -join ',') -eq 'pc')
    $script:trusted = @(); $script:served = New-TestCa $null; Invoke-Install
    Assert-Case 'unlimited certificate: never installed' ($script:adds.Count -eq 0)
    $script:served = $null; Invoke-Install -Force
    Assert-Case 'server without a certificate: nothing installed, no error' ($script:adds.Count -eq 0)
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

# --- wiring
function Get-Text([string]$Rel) { return [System.IO.File]::ReadAllText((Join-Path $root $Rel)) }
$start = Get-Text 'website\headset-toolbox\program\Start-VrhmToolbox.ps1'
Assert-Case 'kiosk: installed before the browser starts' ($start -match 'Install-VrhmServerCertificate -ServerUrl \$Server\.Url\s+Start-VrhmKioskAgent')
Assert-Case 'the exe carries the file' ((Get-Text 'scripts\headset-toolbox\Build-VrhmToolboxExe.ps1') -match '"VrhmCertificate\.ps1"' -and (Get-Text 'scripts\headset-toolbox\VrhmToolboxStub.cs') -match '"VrhmCertificate\.ps1"')

Write-Host ''
if ($script:fails -gt 0) { Write-Host ("{0} of {1} case(s) FAILED" -f $script:fails, $script:count) -ForegroundColor Red; exit 1 }
Write-Host ("All {0} cases passed" -f $script:count) -ForegroundColor Green
exit 0
