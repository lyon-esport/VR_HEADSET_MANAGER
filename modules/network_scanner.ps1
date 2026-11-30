
##########################
# NETWORK SEARCH #
##########################

function Add-Headset-ScanNetwork {
    [CmdletBinding()]
    param (
        [int]$port = $global:adbPort_default,       # Port to test
        [int]$timeout = 200 # Wait timeout in milliseconds
    )
    
    $adbPath = Join-Path -Path $global:adbFolder -ChildPath "adb.exe"
    
    Clear-Host
    Start-Sleep -Milliseconds 200
    Write-Host "=== NETWORK SCAN FOR HEADSETS ===" -ForegroundColor Cyan

    # Step 1: Select the network interface
    $networks = Get-PrivateNetworks
    if (-not $networks) {
        Write-Host "No private network detected." -ForegroundColor Red
        return
    }

    Write-Host "`nDetected network interfaces:"
    $i = 1
    foreach ($net in $networks) {
        Write-Host "$i. $($net.InterfaceAlias) - IP $($net.IPAddress) ($($net.NetworkCIDR))"
        $i++
    }

    do {
        $selection = Read-Host "Select a network interface (1-$(@($networks).Count))"
    } while (-not ($selection -match '^\d+$') -or [int]$selection -lt 1 -or [int]$selection -gt $(@($networks).Count))

    $selectedNetwork = $networks[[int]$selection - 1].NetworkCIDR

    # Step 2: ADB port to scan

    Write-Host "`nScanning network $selectedNetwork on port $port ..." -ForegroundColor Yellow
    $foundDevices = Test-PortForCidr -CIDR $selectedNetwork -port $port

    if (-not $foundDevices -or $foundDevices.Count -eq 0) {
        Write-Host "No headset detected on the network." -ForegroundColor Red
        return
    }


    # Step 3.5: ADB connection and info retrieval
    Start-Sleep -Milliseconds 200
    foreach ($device in $foundDevices) {
        $adbTarget = "$($device.hostname):$port"
        Write-Log ($msg.ScanConnecting -f $adbTarget) -Level INFO

        $connectOutput = & $adbPath connect $adbTarget 2>&1
        if ($connectOutput -match 'connected to') {
            $model  = (Invoke-AdbCmd -Device $adbTarget -Command "shell getprop ro.product.model"  -adb $adbPath) -join ''
            $serial = (Invoke-AdbCmd -Device $adbTarget -Command "shell getprop ro.serialno"        -adb $adbPath) -join ''
            if (-not $serial -or $serial.Trim() -eq "") {
                $serial = (Invoke-AdbCmd -Device $adbTarget -Command "shell getprop ro.boot.serialno" -adb $adbPath) -join ''
            }

            # Clean up the data
            $device | Add-Member -NotePropertyName "Model" -NotePropertyValue ($model.Trim()) -Force
            $device | Add-Member -NotePropertyName "Serial" -NotePropertyValue ($serial.Trim()) -Force

            Write-Log ($msg.ScanConnected -f $adbTarget, $device.Model, $device.Serial) -Level INFO
            & $adbPath disconnect $adbTarget | Out-Null
        } else {
            Write-Log ($msg.ScanConnectionFailed -f $adbTarget) -Level WARNING
            $device | Add-Member -NotePropertyName "Model" -NotePropertyValue "UNKNOWN" -Force
            $device | Add-Member -NotePropertyName "Serial" -NotePropertyValue "UNKNOWN" -Force
        }
    }




    <# Step 4: Display detected headsets
    Write-Host "`nDetected headsets:"
    $i = 1
    foreach ($dev in $foundDevices) {
        Write-Host "$i. [$($dev.hostname)]`t [$($dev.Model)]`t [$($dev.Serial)]"
        $i++
    }#>

    # Duplicate check
    $knownHeadsets = Get-KnownHeadsets
    $knownIPs = $knownHeadsets | ForEach-Object { $_.IPAddress }

    # Step 4: Display detected headsets
    Write-Host "`nDetected headsets:"
    $i = 1
    foreach ($dev in $foundDevices) {
        $isKnown = $knownIPs -contains $dev.hostname
        if ($isKnown) {
            Write-Host "$i. [$($dev.hostname)]`t [$($dev.Model)]`t [$($dev.Serial)]  (already added)" -ForegroundColor DarkGray
            $dev | Add-Member -NotePropertyName "AlreadyAdded" -NotePropertyValue $true -Force
        } else {
            Write-Host "$i. [$($dev.hostname)]`t [$($dev.Model)]`t [$($dev.Serial)]"
            $dev | Add-Member -NotePropertyName "AlreadyAdded" -NotePropertyValue $false -Force
        }
        $i++
    }

    # Step 5: Select which ones to add
    $selections = Read-Host "Enter the numbers of headsets to add (e.g.: 1,3,5)"
    $indices = $selections -split ',' | ForEach-Object { ($_ -replace '\s','') } | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ - 1 }

    $selectedDevices = @()
    foreach ($index in $indices) {
        if ($index -ge 0 -and $index -lt @($foundDevices).Count) {
            $selectedDevices += $foundDevices[$index]
        }
    }

    if (-not $selectedDevices) {
        Write-Host "No headset selected." -ForegroundColor Yellow
        return
    }

    # Step 6: Confirmation & headset addition
    Write-Host "`nHeadsets to add:"
    foreach ($dev in $selectedDevices) {
        Write-Host "- $($dev.hostname)"
    }

    $confirm = Read-Host "Confirm adding these headsets? (y/n)"
    if ($confirm -ne 'y' -and $confirm -ne 'Y') {
        Write-Host "Addition cancelled." -ForegroundColor Red
        return
    }

    foreach ($dev in $selectedDevices) {
        $name = Read-Host "Name to assign to $($dev.hostname)"
        if (-not $name) {
            $name = "Headset_$($dev.hostname.Replace('.', '_'))"
        }

        # Use THIS device's model/serial, not the loop-leaked $model/$serial from the
        # identification pass above. The scan already read ro.serialno over ADB, so register
        # the headset under its permanent identity instead of an IP-only row.
        $devModel  = if ($dev.Model  -and $dev.Model  -ne "UNKNOWN") { $dev.Model }  else { "" }
        $devSerial = if ($dev.Serial -and $dev.Serial -ne "UNKNOWN") { $dev.Serial } else { "" }

        Write-Log ($msg.ScanAddingHeadset -f $name, $dev.hostname, $devModel, $devSerial) -Level INFO

        if ($devSerial) {
            Set-HeadsetIdentity -SerialNumber $devSerial -IPAddress $dev.hostname -Name $name `
                                -Model $devModel -AllowAdd -Source 'lan-scan' | Out-Null
            # An explicit operator add overrides an earlier "forget".
            if (Get-Command Remove-HeadsetDiscoveryIgnore -ErrorAction SilentlyContinue) {
                Remove-HeadsetDiscoveryIgnore -SerialNumber $devSerial | Out-Null
            }
        } else {
            Add-Headset -IPAddress $dev.hostname -Name $name -Model $devModel
        }
    }

    Write-Host "`nAll selected headsets have been added!" -ForegroundColor Green
}



function Get-IpRange {
<#
.SYNOPSIS
    Given a subnet in CIDR format, get all of the valid IP addresses in that range.
.DESCRIPTION
    Given a subnet in CIDR format, get all of the valid IP addresses in that range.
.PARAMETER Subnets
    The subnet written in CIDR format 'a.b.c.d/#' and an example would be '192.168.1.24/27'. Can be a single value, an
    array of values, or values can be taken from the pipeline.
.EXAMPLE
    Get-IpRange -Subnets '192.168.1.24/30'
 
    192.168.1.25
    192.168.1.26
.EXAMPLE
    (Get-IpRange -Subnets '10.100.10.0/24').count
 
    254
.EXAMPLE
    '192.168.1.128/30' | Get-IpRange
 
    192.168.1.129
    192.168.1.130
.NOTES
    Inspired by https://gallery.technet.microsoft.com/PowerShell-Subnet-db45ec74
 
    * Added comment help
#>

    [CmdletBinding(ConfirmImpact = 'None')]
    Param(
        [Parameter(Mandatory, HelpMessage = 'Please enter a subnet in the form a.b.c.d/#', ValueFromPipeline, Position = 0)]
        [string[]] $Subnets
    )

    begin {
        Write-Verbose -Message "Starting [$($MyInvocation.Mycommand)]"
    }

    process {
        foreach ($subnet in $subnets) {
            if ($subnet -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}/\d{1,2}$') {
                #Split IP and subnet
                $IP = ($Subnet -split '\/')[0]
                [int] $SubnetBits = ($Subnet -split '\/')[1]
                if ($SubnetBits -lt 7 -or $SubnetBits -gt 30) {
                    Write-Error -Message 'The number following the / must be between 7 and 30'
                    break
                }
                #Convert IP into binary
                #Split IP into different octects and for each one, figure out the binary with leading zeros and add to the total
                $Octets = $IP -split '\.'
                $IPInBinary = @()
                foreach ($Octet in $Octets) {
                    #convert to binary
                    $OctetInBinary = [convert]::ToString($Octet, 2)
                    #get length of binary string add leading zeros to make octet
                    $OctetInBinary = ('0' * (8 - ($OctetInBinary).Length) + $OctetInBinary)
                    $IPInBinary = $IPInBinary + $OctetInBinary
                }
                $IPInBinary = $IPInBinary -join ''
                #Get network ID by subtracting subnet mask
                $HostBits = 32 - $SubnetBits
                $NetworkIDInBinary = $IPInBinary.Substring(0, $SubnetBits)
                #Get host ID and get the first host ID by converting all 1s into 0s
                $HostIDInBinary = $IPInBinary.Substring($SubnetBits, $HostBits)
                $HostIDInBinary = $HostIDInBinary -replace '1', '0'
                #Work out all the host IDs in that subnet by cycling through $i from 1 up to max $HostIDInBinary (i.e. 1s stringed up to $HostBits)
                #Work out max $HostIDInBinary
                $imax = [convert]::ToInt32(('1' * $HostBits), 2) - 1
                $IPs = @()
                #Next ID is first network ID converted to decimal plus $i then converted to binary
                For ($i = 1 ; $i -le $imax ; $i++) {
                    #Convert to decimal and add $i
                    $NextHostIDInDecimal = ([convert]::ToInt32($HostIDInBinary, 2) + $i)
                    #Convert back to binary
                    $NextHostIDInBinary = [convert]::ToString($NextHostIDInDecimal, 2)
                    #Add leading zeros
                    #Number of zeros to add
                    $NoOfZerosToAdd = $HostIDInBinary.Length - $NextHostIDInBinary.Length
                    $NextHostIDInBinary = ('0' * $NoOfZerosToAdd) + $NextHostIDInBinary
                    #Work out next IP
                    #Add networkID to hostID
                    $NextIPInBinary = $NetworkIDInBinary + $NextHostIDInBinary
                    #Split into octets and separate by . then join
                    $IP = @()
                    For ($x = 1 ; $x -le 4 ; $x++) {
                        #Work out start character position
                        $StartCharNumber = ($x - 1) * 8
                        #Get octet in binary
                        $IPOctetInBinary = $NextIPInBinary.Substring($StartCharNumber, 8)
                        #Convert octet into decimal
                        $IPOctetInDecimal = [convert]::ToInt32($IPOctetInBinary, 2)
                        #Add octet to IP
                        $IP += $IPOctetInDecimal
                    }
                    #Separate by .
                    $IP = $IP -join '.'
                    $IPs += $IP
                }
                Write-Output -InputObject $IPs
            } else {
                Write-Error -Message "Subnet [$subnet] is not in a valid format"
            }
        }
    }

    end {
        Write-Verbose -Message "Ending [$($MyInvocation.Mycommand)]"
    }
}

# Function to test a port on a specific IP address

#test-port -hostname "192.168.1.243"
function Test-Port {
    param (
        [Parameter(Mandatory=$true)]
        [string]$hostname,  # Hostname or IP address
        [int]$port = $Global:adbPort_default,         # Port to test
        [int]$timeout = 200 # Wait timeout in milliseconds
    )

    $requestCallback = $state = $null
    $client = New-Object System.Net.Sockets.TcpClient

    # Start the connection attempt
    $beginConnect = $client.BeginConnect($hostname, $port, $requestCallback, $state)

    # Wait for the specified timeout duration
    $startTime = Get-Date
    while (-not $client.Connected -and ((Get-Date) - $startTime).TotalMilliseconds -lt $timeout) {
        Start-Sleep -Milliseconds 10  # Wait 10ms to avoid overloading the CPU
    }

    # Check whether the connection succeeded
    if ($client.Connected) {
        $open = $true
    } else {
        $open = $false
    }

    # Close the connection
    $client.Close()
    Remove-Variable $beginConnect -ErrorAction SilentlyContinue

    # Return the object with the test result
    return [pscustomobject]@{
        hostname = $hostname
        port     = $port
        open     = $open
    }
}


#Test-PortInternal -hostname "192.168.1.243"
#$hostname = $ip =  "192.168.1.243"
#$port = 5555
#$timeout = 200
function Test-PortInternal {
    param($hostname, $port, $timeout)
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $async = $tcp.BeginConnect($hostname, $port, $null, $null)
        $wait = $async.AsyncWaitHandle.WaitOne($timeout, $false)
        if (-not $wait) {
            return @{ hostname = $hostname; open = $false }
        }
        $tcp.EndConnect($async)
        return @{ hostname = $hostname; open = $true }
    } catch {
        return @{ hostname = $hostname; open = $false }
    } finally {
        if ($tcp) { $tcp.Close() }
    }
}


# Function to get all IP addresses from a CIDR and test the port in PARALLEL
<#
$test = Test-PortForCidr -CIDR $selectedNetwork -port $port
$CIDR = $selectedNetwork
Test-port -hostname "192.168.1.243" -port 5555 
Test-port -hostname "192.168.1.243" -port 46801

#$CIDR = $($net.NetworkCIDR)
# Test-PortForCidr -CIDR "192.168.1.0/24" -timeout 200
#$CIDR = "192.168.1.0/24"
#$ip = "192.168.1.243"
#>
function Test-PortForCidr {
    <#
    .SYNOPSIS
    Tests the availability of a port on all IP addresses of a CIDR network, with a bounded
    number of connection attempts in flight.

    .PARAMETER CIDR
    The CIDR notation of the network to scan (e.g.: "192.168.1.0/24")

    .PARAMETER Port
    The port to test (default 0 = the classic WiFi ADB port from config, Get-ClassicAdbPort)

    .PARAMETER Timeout
    Per-host timeout in milliseconds (default: 500ms)

    .PARAMETER MaxConcurrency
    Maximum connection attempts in flight at once (default 32, clamped 1..64: WaitAny
    accepts at most 64 handles). Alias: MaxThreads (kept for old callers).

    .PARAMETER AllowLarge
    Lifts the /22 size cap. Without it a network larger than /22 is refused (empty result).

    .EXAMPLE
    Test-PortForCidr -CIDR '192.168.1.0/24' -Port 5555 -Timeout 300
    #>
    param (
        [Parameter(Mandatory=$true)]
        [string]$CIDR,

        [int]$Port = 0,

        [ValidateRange(100,5000)]
        [int]$Timeout = 500,

        [Alias('MaxThreads')]
        [int]$MaxConcurrency = 32,

        [switch]$AllowLarge
    )

    if ($Port -lt 1 -or $Port -gt 65535) { $Port = Get-ClassicAdbPort }

    # Refuse oversized networks BEFORE expanding them (Get-IpRange is slow on a /16)
    if ($CIDR -match '/(\d{1,2})$') {
        if ([int]$Matches[1] -lt 22 -and -not $AllowLarge) {
            Write-Log "Port scan refused: $CIDR is larger than /22 (use -AllowLarge)." -Level WARNING
            return @()
        }
    }

    $ipRange = @(Get-IpRange $CIDR)
    $totalIPs = $ipRange.Count
    Write-Log ($msg.ScanStarting -f $totalIPs, $Port) -Level INFO

    if ($MaxConcurrency -lt 1) { $MaxConcurrency = 1 }
    if ($MaxConcurrency -gt 64) { $MaxConcurrency = 64 }

    $results  = New-Object 'System.Collections.Generic.List[object]'
    $inflight = New-Object 'System.Collections.Generic.List[object]'
    $clock    = [System.Diagnostics.Stopwatch]::StartNew()
    $next     = 0

    try {
        while ($next -lt $totalIPs -or $inflight.Count -gt 0) {
            # Fill the window
            while ($next -lt $totalIPs -and $inflight.Count -lt $MaxConcurrency) {
                $ip = $ipRange[$next]
                $next++
                $client = $null
                try {
                    $client = New-Object System.Net.Sockets.TcpClient
                    $async  = $client.BeginConnect($ip, $Port, $null, $null)
                    $inflight.Add([PSCustomObject]@{
                        IP       = $ip
                        Client   = $client
                        Async    = $async
                        Deadline = $clock.ElapsedMilliseconds + $Timeout
                    })
                }
                catch {
                    if ($client) { $client.Dispose() }
                }
            }
            if ($inflight.Count -eq 0) { continue }

            # Sleep until one attempt completes (or 25 ms): no busy spin
            $handles = New-Object 'System.Threading.WaitHandle[]' $inflight.Count
            for ($i = 0; $i -lt $inflight.Count; $i++) { $handles[$i] = $inflight[$i].Async.AsyncWaitHandle }
            [void][System.Threading.WaitHandle]::WaitAny($handles, 25)

            # Harvest completed or expired attempts
            $now = $clock.ElapsedMilliseconds
            for ($i = $inflight.Count - 1; $i -ge 0; $i--) {
                $entry = $inflight[$i]
                $done  = $entry.Async.IsCompleted
                if (-not $done -and $now -lt $entry.Deadline) { continue }
                if ($done) {
                    try {
                        $entry.Client.EndConnect($entry.Async)
                        if ($entry.Client.Connected) {
                            $results.Add([PSCustomObject]@{
                                IPAddress = $entry.IP
                                Port      = $Port
                                Open      = $true
                            })
                        }
                    } catch {}
                }
                try { $entry.Client.Dispose() } catch {}
                $inflight.RemoveAt($i)
            }
        }
    }
    finally {
        foreach ($entry in $inflight) {
            try { $entry.Client.Dispose() } catch {}
        }
    }

    return $results.ToArray()
}



# Function to calculate the network IP
function ConvertTo-CIDR {
    param (
        [string]$IPAddress,
        [int]$PrefixLength
    )

    # Convert the prefix to a binary subnet mask
    $binaryMask = ("1" * $PrefixLength).PadRight(32, "0")
    $maskBytes = $binaryMask -split "(.{8})" | Where-Object { $_ -ne "" } | ForEach-Object { [Convert]::ToInt32($_, 2) }

    # Convert the IP into octets
    $ipBytes = $IPAddress.Split('.') | ForEach-Object { [int]$_ }

    # Apply a logical AND to get the network address
    $networkBytes = for ($i = 0; $i -lt 4; $i++) {
        $ipBytes[$i] -band $maskBytes[$i]
    }

    # Join the octets to form the network address
    $networkIP = $networkBytes -join '.'

    # Return the network in CIDR format
    return "$networkIP/$PrefixLength"
}

# Function to list the IP networks connected to the machine
function Get-PrivateNetworks {
    <#
    .SYNOPSIS
        Lists private IP networks connected to the PC with their prefixes and full networks.

    .DESCRIPTION
        This function identifies IP addresses assigned to the system's network interfaces
        and filters only those belonging to RFC 1918 private classes A, B, or C. It returns
        the calculated network in CIDR format with the prefix.

        Virtual/hypervisor adapters (Hyper-V, WSL, VMware, VirtualBox, VPN TAP adapters, etc.)
        are excluded, mirroring the same exclusion used by the mDNS responder
        (mdns_responder.ps1) - otherwise a Hyper-V "vEthernet (...)" adapter with a private IP
        but no real gateway can get picked instead of the real LAN adapter (e.g. by
        Get-ServerLanUrl / Resolve-LocalhostReplacement in kiosk_functions.ps1), sending
        kiosks and network scans to an address nothing outside this PC can reach. The
        interface currently holding the default route is always kept even if it would
        otherwise match the exclusion list, to cover legitimate Hyper-V "external
        switch"/bridge setups that do carry real LAN traffic.

        Adapters whose link is down (unplugged cable, disabled WiFi, etc.) are also
        excluded, even if Windows still shows a leftover/static IP on them - a
        disconnected adapter's configured IP is not reachable from anything else on
        the network and must not be reported as valid (e.g. by Wait-ForValidNetwork).
        Skipped only when Get-NetAdapter itself fails, to avoid losing every interface
        on systems where adapter status cannot be queried.

    .OUTPUTS
        Returns an array of PSCustomObjects: InterfaceAlias, IPAddress, PrefixLength,
        NetworkCIDR, HasDefaultGateway (true for the interface currently holding the
        0.0.0.0/0 route - the one this PC actually uses to reach the LAN/internet, and the
        strongest available signal for "this is the real adapter"), and IsWifi (best-effort,
        $false when the adapter type can't be determined).

    .EXAMPLE
        $networks = Get-PrivateNetworks
        Lists all private IP addresses with their networks.

    .NOTES
        Compatible with PowerShell 5.x.
    #>

    # Interface currently used for outbound traffic - never excluded below, and exposed to
    # callers as HasDefaultGateway so they can prefer it deterministically. Picked by
    # EFFECTIVE metric (RouteMetric + the interface's own InterfaceMetric), matching how
    # Windows actually selects the active default route. Several routes commonly tie on
    # RouteMetric alone (e.g. a real bridged Hyper-V adapter plus a disconnected legacy
    # NIC), and a plain "Sort-Object RouteMetric | Select -First 1" then picks whichever
    # route happened to enumerate first - not necessarily the real one.
    # Map InterfaceIndex -> adapter, to identify virtual/hypervisor adapters. Get-NetAdapter
    # can fail on some systems (driver quirks, permissions); on failure, skip the exclusion
    # rather than losing every interface.
    $adapterByIndex = @{}
    try {
        Get-NetAdapter -ErrorAction Stop | ForEach-Object {
            $adapterByIndex[$_.InterfaceIndex] = $_
        }
    } catch { }

    # Interfaces able to carry the default route: link up (when known) and a usable IPv4
    # address (not APIPA). Windows keeps the default route of a DISCONNECTED adapter in the
    # route table (measured 2026-11-30 on a laptop: a Hyper-V bridge of the docking-station
    # NIC and an unplugged onboard NIC both at effective metric 25); picking the unplugged one
    # made this function return NOTHING - the bridge was then dropped as virtual and the
    # unplugged NIC as link-down - and Wait-ForValidNetwork blocked startup.
    $usableIfIndex = @{}
    try {
        Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
            $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -notlike '127.*'
        } | ForEach-Object {
            $adapter = $adapterByIndex[$_.InterfaceIndex]
            if (-not $adapter -or $adapter.Status -eq 'Up') { $usableIfIndex[[int]$_.InterfaceIndex] = $true }
        }
    } catch { }

    $defaultRouteIfIndex = $null
    try {
        $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
            Where-Object { $_.NextHop -ne '0.0.0.0' -and ($usableIfIndex.Count -eq 0 -or $usableIfIndex.ContainsKey([int]$_.InterfaceIndex)) } |
            ForEach-Object {
                $ifMetric = (Get-NetIPInterface -InterfaceIndex $_.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).InterfaceMetric
                if ($null -eq $ifMetric) { $ifMetric = 0 }
                $_ | Add-Member -NotePropertyName EffectiveMetric -NotePropertyValue ($_.RouteMetric + $ifMetric) -PassThru
            } |
            Sort-Object EffectiveMetric | Select-Object -First 1
        if ($route) { $defaultRouteIfIndex = $route.InterfaceIndex }
    } catch { }

    $virtualPattern = 'Hyper-V|VMware|VirtualBox|WSL|vEthernet|Pseudo|TAP|WAN Miniport'

    # Retrieve active network interfaces with their IPs
    $networkInterfaces = Get-NetIPAddress | Where-Object {
        $_.AddressFamily -eq 'IPv4' -and $_.IPAddress -match '\d+\.\d+\.\d+\.\d+' -and
        $_.IPAddress -notlike '169.254.*' # Excludes APIPA addresses
    }

    # Filter only private IP addresses according to RFC 1918 classes
    $privateIPs = $networkInterfaces | Where-Object {
        ($_).IPAddress -match '^10\.' -or           # Classe A
        ($_).IPAddress -match '^172\.(1[6-9]|2[0-9]|3[0-1])\.' -or # Classe B
        ($_).IPAddress -match '^192\.168\.'        # Classe C
    }

    # Drop virtual/hypervisor adapters, unless this is the interface actually carrying the
    # default route (a real bridged Hyper-V setup would be wrongly excluded otherwise).
    $privateIPs = $privateIPs | Where-Object {
        if ($defaultRouteIfIndex -and $_.InterfaceIndex -eq $defaultRouteIfIndex) {
            return $true
        }
        $adapter     = $adapterByIndex[$_.InterfaceIndex]
        $description = if ($adapter) { $adapter.InterfaceDescription } else { $null }
        $isVirtual   = ($adapter -and $adapter.Virtual) -or
                       ($description -and $description -match $virtualPattern) -or
                       ($_.InterfaceAlias -match $virtualPattern)
        -not $isVirtual
    }

    # Drop adapters whose link is down (unplugged / disabled) - a static or leftover IP
    # on a disconnected adapter is not a usable network. Applied even to the default-route
    # interface: a genuinely down adapter cannot legitimately be carrying live traffic.
    # Skipped only when Get-NetAdapter itself failed above (adapterByIndex empty), to
    # avoid losing every interface on systems where adapter status can't be queried.
    if ($adapterByIndex.Count -gt 0) {
        $privateIPs = $privateIPs | Where-Object {
            $adapter = $adapterByIndex[$_.InterfaceIndex]
            -not $adapter -or $adapter.Status -eq 'Up'
        }
    }

    # Add the CIDR network (and a best-effort WiFi/wired label) to each result
    $privateIPs | ForEach-Object {
        $adapter = $adapterByIndex[$_.InterfaceIndex]
        $isWifi  = [bool](($adapter -and $adapter.PhysicalMediaType -eq 'Native 802.11') -or ($_.InterfaceAlias -match 'Wi-?Fi'))
        [PSCustomObject]@{
            InterfaceAlias    = $_.InterfaceAlias
            IPAddress         = $_.IPAddress
            PrefixLength      = $_.PrefixLength
            NetworkCIDR       = ConvertTo-CIDR -IPAddress $_.IPAddress -PrefixLength $_.PrefixLength
            HasDefaultGateway = [bool]($defaultRouteIfIndex -and $_.InterfaceIndex -eq $defaultRouteIfIndex)
            IsWifi            = $isWifi
        }
    }
}


function Test-ValidIPv4 {
    param (
        [string]$ipAddress
    )
    
    # Regex for standard IPv4 validation
    $ipv4Pattern = '^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$'
    
    # Check 1: Basic format
    if (-not ($ipAddress -match $ipv4Pattern)) {
        return $false
    }
    
    # Check 2: Reserved ranges/localhost
    $octets = $ipAddress -split '\.'
    if ($octets[0] -eq '127') { return $false }  # Loopback
    if ($octets[0] -eq '0')   { return $false }   # Reserved network
    
    # Check 3: Multicast/link-local ranges
    if ($octets[0] -eq '224' -or $octets[0] -eq '239') { return $false }
    if ($octets[0] -eq '169' -and $octets[1] -eq '254') { return $false }
    
    return $true
}


# Pauses startup until at least one network interface has a valid (non-APIPA,
# non-virtual) IP address, re-checking every $global:Network_CheckIntervalSeconds.
# The operator can press any key to bypass the wait and continue startup anyway.
function Wait-ForValidNetwork {
    if (-not $global:Network_WaitForValidNetwork) { return }

    if (Get-PrivateNetworks) { return }

    $intervalSec = if ($global:Network_CheckIntervalSeconds -gt 0) { $global:Network_CheckIntervalSeconds } else { 5 }

    Write-Log $msg.NetworkWaitTitle -Level WARNING
    Write-Log $msg.NetworkWaitBypassHint -Level WARNING
    $Host.UI.RawUI.FlushInputBuffer()

    $elapsedSec = 0
    $bypassed = $false

    while (-not $bypassed) {
        $ticks = [int]($intervalSec * 10)
        for ($t = 0; $t -lt $ticks; $t++) {
            if ([Console]::KeyAvailable) {
                [Console]::ReadKey($true) | Out-Null
                $bypassed = $true
                break
            }
            Write-Host -NoNewline ("`r{0} ({1}s)... " -f $msg.NetworkWaitWaiting, $elapsedSec)
            Start-Sleep -Milliseconds 100
        }

        if ($bypassed) { break }

        $elapsedSec += $intervalSec
        $validNetworks = Get-PrivateNetworks
        if ($validNetworks) {
            Write-Host -NoNewline ("`r" + (' ' * 60) + "`r")
            Write-Log ($msg.NetworkWaitFound -f $validNetworks[0].IPAddress, $validNetworks[0].InterfaceAlias) -Level SUCCESS
            $Host.UI.RawUI.FlushInputBuffer()
            return
        }
    }

    Write-Host -NoNewline ("`r" + (' ' * 60) + "`r")
    Write-Log $msg.NetworkWaitBypassed -Level WARNING
    $Host.UI.RawUI.FlushInputBuffer()
}


function Invoke-CompanionDiscovery {
    <#
    .SYNOPSIS
    Broadcasts a UDP discovery probe on the LAN and collects replies from headsets
    running the VRHM Companion app. Updates known_headsets.csv when a headset IP
    has changed (matched by serial number). Returns an array of discovered companions.
    .PARAMETER TimeoutMs
    How long to wait for replies after broadcasting (default 2000 ms).
    .PARAMETER UdpPort
    UDP port used for discovery (default 5556, same as companion DiscoveryServer).
    #>
    param(
        [int]$TimeoutMs = 2000,
        [int]$UdpPort   = 5556,
        # Collect only: do not write the registry. The companion runspace uses this and
        # the VRMonitor main thread applies the results (Set-HeadsetIdentity), S3-1.
        [switch]$NoHeal
    )

    $discovered = [System.Collections.Generic.List[PSCustomObject]]::new()
    $udp        = $null

    try {
        # Local addresses, cached 60 s: Get-NetIPAddress is a CIM query. $allLocal holds every
        # address (our own broadcast loops back from one of them and must be ignored),
        # $localIPs only the private ones (first one goes into the probe).
        $now = [datetime]::UtcNow
        if (-not $script:CompanionLocalIpCache -or ($now - $script:CompanionLocalIpCacheAt).TotalSeconds -gt 60) {
            $addrs = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty IPAddress)
            $script:CompanionLocalIpCache   = $addrs
            $script:CompanionLocalIpCacheAt = $now
        }
        $allLocal = @($script:CompanionLocalIpCache) + '127.0.0.1'
        $localIPs = @($script:CompanionLocalIpCache | Where-Object { $_ -match '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' })
        $serverIp = if ($localIPs.Count -gt 0) { $localIPs[0] } else { "127.0.0.1" }

        $probe = [System.Text.Encoding]::UTF8.GetBytes(
            (ConvertTo-Json -Compress @{
                type      = "VRHM_DISCOVER"
                server_ip = $serverIp
                ws_port   = $global:WebServer_port
            })
        )

        # Bind on the discovery port so replies come back to us on that same port
        # ReuseAddress: the original bind failed with "only one usage of each socket address"
        # (a previous socket of this same process still closing, or a second discovery call),
        # which disabled the feature. The reply must arrive on 5556 (the program firewall rule
        # is scoped to it), so the port stays fixed but may now be shared briefly.
        $udp = [System.Net.Sockets.UdpClient]::new()
        $udp.Client.SetSocketOption([System.Net.Sockets.SocketOptionLevel]::Socket, [System.Net.Sockets.SocketOptionName]::ReuseAddress, $true)
        $udp.Client.Bind([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, $UdpPort))
        $udp.EnableBroadcast = $true
        $udp.Client.ReceiveTimeout = $TimeoutMs

        # Send to the DIRECTED broadcast of every usable LAN interface (Get-PrivateNetworks drops
        # virtual / link-down adapters). 255.255.255.255 alone leaves through ONE interface chosen by
        # Windows, measured on a PC with Hyper-V: it went out on vEthernet (172.23.128.1) and no
        # headset ever saw it, while 192.168.1.255 got the reply at once. Cached 60 s (Get-NetAdapter).
        if (-not $script:CompanionBcastCache -or ((Get-Date) - $script:CompanionBcastCacheAt).TotalSeconds -gt 60) {
            $targets = @()
            try {
                foreach ($n in @(Get-PrivateNetworks)) {
                    $ipBytes = ([System.Net.IPAddress]::Parse([string]$n.IPAddress)).GetAddressBytes()
                    $bits = [int]$n.PrefixLength
                    if ($bits -lt 8 -or $bits -gt 30) { continue }
                    $mask = [uint32]([math]::Pow(2, 32) - [math]::Pow(2, 32 - $bits))
                    $ipVal = ([uint32]$ipBytes[0] -shl 24) -bor ([uint32]$ipBytes[1] -shl 16) -bor ([uint32]$ipBytes[2] -shl 8) -bor [uint32]$ipBytes[3]
                    $bc = ($ipVal -band $mask) -bor (-bnot $mask -band [uint32]::MaxValue)
                    $targets += ('{0}.{1}.{2}.{3}' -f (($bc -shr 24) -band 255), (($bc -shr 16) -band 255), (($bc -shr 8) -band 255), ($bc -band 255))
                }
            } catch { }
            $script:CompanionBcastCache = @($targets | Select-Object -Unique)
            $script:CompanionBcastCacheAt = Get-Date
        }
        $sendTo = @($script:CompanionBcastCache) + '255.255.255.255'
        foreach ($t in $sendTo) {
            try { [void]$udp.Send($probe, $probe.Length, [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Parse($t), $UdpPort)) } catch { }
        }
        Write-Log ("Invoke-CompanionDiscovery: probe sent to {0} on port {1}, waiting {2}ms" -f ($sendTo -join ', '), $UdpPort, $TimeoutMs) -Level DEBUG

        # ONE overall deadline: the receive timeout is re-set to the time that remains on
        # every loop, so ignored datagrams (our own probe looping back) never re-arm a full wait.
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
            try {
                $udp.Client.ReceiveTimeout = [Math]::Max(1, [int]($TimeoutMs - $sw.ElapsedMilliseconds))
                $remoteEp = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
                $bytes    = $udp.Receive([ref]$remoteEp)
                if ($allLocal -contains $remoteEp.Address.ToString()) { continue }
                $json     = [System.Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json -ErrorAction Stop

                if ($json.type -ne "VRHM_COMPANION") { continue }
                if (-not $json.serial) { continue }
                # Security: a serial must look like a serial, and the IP the reply claims must be
                # the UDP sender address (a LAN device cannot steer a headset row to a third host).
                if ([string]$json.serial -notmatch '^[A-Za-z0-9._-]{4,64}$') {
                    Write-Log "Invoke-CompanionDiscovery: ignored reply with invalid serial from $($remoteEp.Address)" -Level DEBUG
                    continue
                }
                if ([string]$json.ip -ne $remoteEp.Address.ToString()) {
                    Write-Log "Invoke-CompanionDiscovery: ignored reply, claimed ip $($json.ip) differs from sender $($remoteEp.Address)" -Level DEBUG
                    continue
                }

                $companion = [PSCustomObject]@{
                    Serial         = $json.serial
                    Model          = $json.model
                    IP             = $json.ip
                    CompanionPort  = [int]$json.companion_port
                    AutoAdbWifi    = [bool]$json.auto_adb_wifi
                    AdbWifiEnabled = [bool]$json.adb_wifi_enabled
                    Version        = $json.version
                }
                $discovered.Add($companion)
                Write-Log "Invoke-CompanionDiscovery: found $($companion.Model) serial=$($companion.Serial) ip=$($companion.IP)" -Level DEBUG

                # Heal IP drift through the shared serial-keyed writer. It no-ops (no CSV
                # write, no HTML regeneration) when the address already matches, which is
                # the normal case on every discovery round, and it releases any other row
                # squatting the new address instead of creating a duplicate IP.
                # Unknown serials are deliberately NOT added here - a companion app answering
                # on the LAN is not by itself an instruction to take the headset into
                # inventory; that is the operator's call.
                if (-not $NoHeal) {
                    Set-HeadsetIdentity -SerialNumber $companion.Serial -IPAddress $companion.IP `
                                        -Model $companion.Model -Source 'companion' | Out-Null
                }
            } catch [System.Net.Sockets.SocketException] {
                break  # timeout
            } catch {
                Write-Log "Invoke-CompanionDiscovery: parse error: $_" -Level DEBUG
            }
        }
    } catch {
        Write-Log "Invoke-CompanionDiscovery: error: $_" -Level WARNING
    } finally {
        if ($null -ne $udp) { try { $udp.Close() } catch {} }
    }

    Write-Log "Invoke-CompanionDiscovery: $($discovered.Count) companion(s) found" -Level DEBUG
    return $discovered.ToArray()
}

