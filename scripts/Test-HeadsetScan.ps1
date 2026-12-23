# Checks that the headset port scan ignores this PC's own addresses (no headset, no app needed).
# A listener opened on this PC stands for any local program using the ADB port.
#   powershell -ExecutionPolicy Bypass -File scripts\Test-HeadsetScan.ps1
$script:count = 0; $script:fails = 0
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')
. (Join-Path $PSScriptRoot '..\modules\network_scanner.ps1')
function Write-Log { param([string]$Message, [string]$Level) }
$msg = @{ ScanStarting = 'Scanning {0} addresses on port {1}' }

$net = @(Get-PrivateNetworks) | Sort-Object HasDefaultGateway -Descending | Select-Object -First 1
if (-not $net) { Write-Host 'No private network on this PC - nothing to test.'; exit 1 }
$ip = [string]$net.IPAddress
$cidr = "$ip/24"

$listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Parse($ip)), 0
$listener.Start()
try {
    $port = $listener.LocalEndpoint.Port
    Assert-Case 'this PC is in its own address list' (@(Get-LocalIPv4Address) -contains $ip)

    $all = @(Test-PortForCidr -CIDR $cidr -Port $port -Timeout 300)
    Assert-Case 'without -SkipLocal the listener of this PC is found (kiosk scan)' (@($all.IPAddress) -contains $ip)
    while ($listener.Pending()) { $listener.AcceptTcpClient().Close() }

    $headsets = @(Test-PortForCidr -CIDR $cidr -Port $port -Timeout 300 -SkipLocal)
    Assert-Case 'with -SkipLocal it is not found (headset scan)' (@($headsets.IPAddress) -notcontains $ip)
    Assert-Case 'with -SkipLocal it is not even contacted' (-not $listener.Pending())
} finally { $listener.Stop() }

$sweep = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\modules\headsets_discovery.ps1') -Raw
Assert-Case 'the background headset scan uses -SkipLocal' ($sweep -match 'Test-PortForCidr[^\r\n]*-SkipLocal')

Write-Host ("{0} checks, {1} failed" -f $script:count, $script:fails)
exit $script:fails
