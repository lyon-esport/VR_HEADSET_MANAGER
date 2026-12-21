<#
.SYNOPSIS
    Standalone LAN scanner: finds any VR HEADSET MANAGER web server currently
    running on the local network.

.DESCRIPTION
    Scans every private (RFC 1918) network reachable from this PC for a TCP
    listener on the VR HEADSET MANAGER web server port, then confirms each
    open port really is a VR HEADSET MANAGER instance (and not some other
    unrelated service on the same port) by calling its GET /api/version
    endpoint.

    Run it from the VR HEADSET MANAGER folder: it loads its LAN helpers from
    website\headset-toolbox\program\VrhmServerDiscovery.ps1 (the single
    shared copy). Windows PowerShell 5.1+.

.PARAMETER Port
    TCP port the VR HEADSET MANAGER web server listens on. If omitted, the
    script makes a best-effort attempt to read WebServer.port from
    ..\config\config.json relative to its own location (useful when run from
    inside the project working copy); if that file is missing or unreadable,
    it falls back to the default port 8080.

.PARAMETER TimeoutMs
    Per-host TCP connect timeout in milliseconds during the port scan.
    Default 300.

.PARAMETER MaxThreads
    Maximum number of parallel runspaces used for the port scan. Default 50.

.PARAMETER ServerCachePath
    Full path of a vrhm_server_cache.json file to write the selected server
    address to (same {IPAddress,Port} shape used by Start-KioskAgent.ps1 and
    Enable-HeadsetWifiAdb.ps1), so those tools can pick it up without
    re-scanning. Optional - if omitted, nothing is written; this script only
    prints its findings.

    When more than one VR HEADSET MANAGER server is found, the operator is
    asked which one to remember. A single result is written without a prompt.

.PARAMETER First
    Skip that prompt and always remember the first server found. Intended for
    scripted or unattended use; it is also the fallback when no interactive
    console is available.

.EXAMPLE
    .\Find-VRHM-Server.ps1

.EXAMPLE
    .\Find-VRHM-Server.ps1 -Port 8090

.NOTES
    Safe to run repeatedly. Read-only unless -ServerCachePath is given: it
    never opens firewall rules or requires Administrator rights.
#>

[CmdletBinding()]
param(
    [int]$Port,
    [int]$TimeoutMs = 300,
    [int]$MaxThreads = 50,
    [string]$ServerCachePath = "",
    [switch]$First
)

# Shared LAN helpers (Get-IpRangeLocal, ConvertTo-CIDRLocal, Get-PrivateNetworksLocal, Test-PortForCidrLocal)
# live in the toolbox's VrhmServerDiscovery.ps1. The marker stops that file from starting
# the toolbox when it is dot-sourced.
$vrhmDiscoveryLib = Join-Path $PSScriptRoot '..\..\website\headset-toolbox\program\VrhmServerDiscovery.ps1'
if (-not (Test-Path -LiteralPath $vrhmDiscoveryLib)) {
    Write-Host "Missing shared helper file: $vrhmDiscoveryLib" -ForegroundColor Red
    exit 1
}
$global:VrhmToolboxLoadingLibraries = $true
try { . $vrhmDiscoveryLib } finally { $global:VrhmToolboxLoadingLibraries = $false }

$DefaultPort = 8080

if (-not $Port) {
    $Port = $DefaultPort
    try {
        $configPath = Join-Path $PSScriptRoot '..\..\config\config.json'
        if (Test-Path -LiteralPath $configPath) {
            $configJson = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($configJson.WebServer.port) {
                $Port = [int]$configJson.WebServer.port
            }
        }
    } catch {
        $Port = $DefaultPort
    }
}


Write-Host ''
Write-Host 'VR HEADSET MANAGER - Network Finder' -ForegroundColor Cyan
Write-Host "Scanning the local network for a VRHM web server on port $Port ..." -ForegroundColor Cyan
Write-Host ''

$networks = Get-PrivateNetworksLocal
if (-not $networks -or $networks.Count -eq 0) {
    Write-Host 'No private network interface found on this PC. Aborting.' -ForegroundColor Red
    exit 1
}

$allIps = @()
foreach ($net in $networks) {
    Write-Host "  Interface: $($net.InterfaceAlias)  Network: $($net.NetworkCIDR)"
    $allIps += Get-IpRangeLocal -CIDR $net.NetworkCIDR
}
$allIps = $allIps | Select-Object -Unique

Write-Host ''
Write-Host "Testing $($allIps.Count) address(es) on port $Port (this can take a few seconds) ..."

$openHosts = Test-PortForCidrLocal -IpRange $allIps -Port $Port -Timeout $TimeoutMs -MaxThreads $MaxThreads

if (-not $openHosts -or $openHosts.Count -eq 0) {
    Write-Host ''
    Write-Host "No host with port $Port open was found on the local network." -ForegroundColor Yellow
    Write-Host 'Make sure the VR HEADSET MANAGER app is running and check the port with -Port if it uses a non-default one.'
    exit 0
}

Write-Host ''
Write-Host "Found $($openHosts.Count) host(s) with port $Port open. Confirming which ones are VR HEADSET MANAGER ..."

$found = @()
foreach ($candidate in $openHosts) {
    $ip = $candidate.IPAddress
    try {
        $uri = "http://${ip}:${Port}/api/version"
        $response = Invoke-RestMethod -Uri $uri -TimeoutSec 2 -ErrorAction Stop
        if ($response -and $response.app -eq 'VRHM') {
            $found += [PSCustomObject]@{
                Index     = $found.Count + 1
                IPAddress = $ip
                Port      = $Port
                Version   = $response.version
                Url       = "http://${ip}:${Port}/video_monitor.html"
            }
        }
    } catch {
    }
}

Write-Host ''
if ($found.Count -eq 0) {
    Write-Host "Port $Port responded on $($openHosts.Count) host(s), but none of them identified as VR HEADSET MANAGER." -ForegroundColor Yellow
    Write-Host 'Another application may be using that port on the local network.'
    exit 0
}

Write-Host "VR HEADSET MANAGER instance(s) found:" -ForegroundColor Green
Write-Host ''
$found | Format-Table -AutoSize @{ Name = '#'; Expression = { $_.Index } }, IPAddress, Port, Version, Url

if (-not $ServerCachePath) {
    return
}

function Select-FoundServer {
    <#
    .SYNOPSIS
    Asks the operator which of several confirmed servers should be written to
    the cache file. Returns the chosen entry, or $null when the operator chose
    to skip. Never prompts for a single result, when -First was passed, or when
    there is no interactive console to prompt on.
    #>
    param([object[]]$Servers)

    if ($Servers.Count -eq 1 -or $First) {
        return $Servers[0]
    }

    if (-not [Environment]::UserInteractive) {
        Write-Host "No interactive console - remembering the first server found." -ForegroundColor Yellow
        return $Servers[0]
    }

    while ($true) {
        Write-Host ''
        Write-Host "Which server should be remembered in the cache file?" -ForegroundColor Cyan
        Write-Host "  [1-$($Servers.Count)] pick a server from the list above (Enter = 1)"
        Write-Host "  [S] skip - do not write the cache file"

        try {
            $choice = Read-Host "Choice"
        } catch {
            Write-Host "Could not read your choice - remembering the first server found." -ForegroundColor Yellow
            return $Servers[0]
        }

        if ([string]::IsNullOrWhiteSpace($choice)) {
            return $Servers[0]
        }
        if ($choice.Trim() -match '^(?i)s$') {
            return $null
        }
        if ($choice.Trim() -match '^\d+$') {
            $index = [int]$choice.Trim()
            if ($index -ge 1 -and $index -le $Servers.Count) {
                return $Servers[$index - 1]
            }
        }

        Write-Host "Please enter a number between 1 and $($Servers.Count), or S to skip." -ForegroundColor Yellow
    }
}

$selected = Select-FoundServer -Servers $found

if (-not $selected) {
    Write-Host ''
    Write-Host "No server was remembered - the cache file was left unchanged." -ForegroundColor Yellow
    exit 0
}

try {
    $cacheJson = (@{ IPAddress = $selected.IPAddress; Port = $selected.Port } | ConvertTo-Json -Compress)
    [System.IO.File]::WriteAllText($ServerCachePath, $cacheJson, (New-Object System.Text.UTF8Encoding $false))
    Write-Host "Remembered $($selected.IPAddress):$($selected.Port) at $ServerCachePath" -ForegroundColor Green
} catch {
    Write-Host "Could not write the server cache file at $ServerCachePath - $($_.Exception.Message)" -ForegroundColor Yellow
}
