# VR Headset Manager - support log bundle.
#
# One zip holding the recent log files of this PC plus a readable summary (version, OS,
# headsets, live status, process list, computer load, redacted config, log index), so a
# field problem can be handed over for analysis in one file. Functions only; auto-loaded
# by scripts_init.ps1's module glob.
#
# Zip layout: logs/<COMPUTERNAME>/Bundle_<yyyy-MM-dd_HH.mm>/<files>, so extracting the zip
# at the root of a VRHM folder puts it under logs\<COMPUTERNAME>\ next to the local logs
# without overwriting anything.
#
# Backs GET /api/logs/bundle (help.html "Download logs for support") and option 7 of the
# console Files & logs menu.

# Bundles kept in data\support (the oldest are removed after each new one).
$script:LogBundleKeep = 3
# Upper bound of the log bytes read into one bundle, all files together (oldest files
# are left out first when the selection is larger).
$script:LogBundleMaxTotalMB = 400

function Get-LogBundleFolder {
    <#
    .SYNOPSIS
    Folder holding the support bundles: <ScriptPath>\data\support (created on demand).

    .EXAMPLE
    Get-LogBundleFolder
    #>
    $dir = Join-Path -Path $global:ScriptPath -ChildPath 'data\support'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function ConvertTo-LogBundleRedacted {
    # Internal. Copy of a parsed JSON value where every property whose name looks like a
    # secret (password, pwd, token, secret, api key) is replaced by '***'.
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $copy = [ordered]@{}
        foreach ($p in $Value.PSObject.Properties) {
            if ($p.Name -match '(?i)(password|passwd|pwd|token|secret|api_?key)') {
                $copy[$p.Name] = '***'
            } else {
                $copy[$p.Name] = ConvertTo-LogBundleRedacted -Value $p.Value
            }
        }
        return [PSCustomObject]$copy
    }
    if ($Value -is [System.Array]) {
        return ,@($Value | ForEach-Object { ConvertTo-LogBundleRedacted -Value $_ })
    }
    return $Value
}

function Add-LogBundleText {
    # Internal. Writes one UTF-8 (no BOM) text entry into an open ZipArchive.
    param(
        [Parameter(Mandatory = $true)] $Zip,
        [Parameter(Mandatory = $true)][string]$EntryName,
        [AllowEmptyString()][string]$Text
    )
    $entry  = $Zip.CreateEntry($EntryName, [System.IO.Compression.CompressionLevel]::Optimal)
    $stream = $entry.Open()
    try {
        $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes([string]$Text)
        $stream.Write($bytes, 0, $bytes.Length)
    } finally { $stream.Dispose() }
}

function Add-LogBundleFile {
    # Internal. Copies one log file into the zip, opened with shared access (it may still
    # be written). A file larger than -MaxBytes is cut to its LAST -MaxBytes bytes, from
    # the first line break, with one marker line first. Returns $true when truncated.
    param(
        [Parameter(Mandatory = $true)] $Zip,
        [Parameter(Mandatory = $true)][string]$EntryName,
        [Parameter(Mandatory = $true)][System.IO.FileInfo]$File,
        [long]$MaxBytes,
        # Fastest for the "all logs" bundle: about 1 GB of text, Optimal took over 10 minutes.
        [System.IO.Compression.CompressionLevel]$Level = [System.IO.Compression.CompressionLevel]::Optimal
    )
    $truncated = $false
    $fs = [System.IO.File]::Open($File.FullName, [System.IO.FileMode]::Open,
          [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $entry = $Zip.CreateEntry($EntryName, $Level)
        $out   = $entry.Open()
        try {
            $length = $fs.Length
            if ($MaxBytes -gt 0 -and $length -gt $MaxBytes) {
                $truncated = $true
                $fs.Position = $length - $MaxBytes
                # Skip the partial line the cut landed in.
                $b = 0
                while (($b = $fs.ReadByte()) -ge 0) { if ($b -eq 10) { break } }
                $dropped = [Math]::Round(($fs.Position) / 1MB, 1)
                $marker = "[support bundle: first $dropped MB of this file left out, only the end is kept]`r`n"
                $mb = [System.Text.Encoding]::ASCII.GetBytes($marker)
                $out.Write($mb, 0, $mb.Length)
            }
            $fs.CopyTo($out, 81920)
        } finally { $out.Dispose() }
    } finally { $fs.Dispose() }
    return $truncated
}

function Get-LogBundleSummary {
    # Internal. The readable summary.txt of a bundle. Every part is best effort: a part
    # that fails writes one line saying so and the next part runs.
    param([int]$Days, [object[]]$Included, [object[]]$AllFiles)

    $sb = New-Object System.Text.StringBuilder
    $line = { param($t) [void]$sb.AppendLine([string]$t) }
    $section = { param($t) [void]$sb.AppendLine(''); [void]$sb.AppendLine('==== ' + $t + ' ====') }

    & $line 'VR HEADSET MANAGER - support bundle'
    & $line ('Generated : ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz'))
    & $line ('Computer  : ' + $env:COMPUTERNAME)
    $ver = 'unknown'
    try {
        $vf = Join-Path $global:ScriptPath 'version.txt'
        if (Test-Path -LiteralPath $vf) { $ver = (Get-Content -LiteralPath $vf -Raw -Encoding UTF8).Trim() }
    } catch {}
    & $line ('Version   : ' + $ver)
    & $line ('Install   : ' + $global:ScriptPath)
    & $line ('Log days  : ' + $(if ($Days -le 0) { 'all (full files)' } else { [string]$Days }))
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        & $line ('OS        : ' + $os.Caption + ' ' + $os.Version + ' (build ' + $os.BuildNumber + ')')
        $up = (Get-Date) - $os.LastBootUpTime
        & $line ('PC uptime : ' + [int]$up.TotalHours + ' h')
    } catch { & $line 'OS        : unreadable' }
    & $line ('PowerShell: ' + $PSVersionTable.PSVersion.ToString())

    & $section 'Headset registry'
    try {
        if (Get-Command Get-KnownHeadsets -ErrorAction SilentlyContinue) {
            $rows = @(Get-KnownHeadsets)
            & $line (($rows | Select-Object ID, Name, Brand, Model, SerialNumber, IPAddress, ScrcpyProfile, scrcpy_AutoRestart, Record |
                Format-Table -AutoSize | Out-String -Width 250).TrimEnd())
        } else { & $line 'not available in this process' }
    } catch { & $line ('failed: ' + $_.Exception.Message) }

    & $section 'Live headset status'
    try {
        if (Get-Command Get-HeadsetInfosMerged -ErrorAction SilentlyContinue) {
            $rows = @(Get-HeadsetInfosMerged)
            & $line (($rows | Format-List | Out-String -Width 250).TrimEnd())
        } else { & $line 'not available in this process' }
    } catch { & $line ('failed: ' + $_.Exception.Message) }

    & $section 'Processes'
    try {
        $names = @('powershell', 'pwsh', 'scrcpy', 'ffmpeg', 'mediamtx', 'adb')
        $procs = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
        & $line (($procs | Sort-Object ProcessName, Id |
            Select-Object ProcessName, Id, @{ n = 'CpuSec'; e = { [Math]::Round([double]$_.CPU, 1) } },
                @{ n = 'MemMB'; e = { [Math]::Round($_.WorkingSet64 / 1MB, 0) } },
                @{ n = 'Started'; e = { try { $_.StartTime.ToString('yyyy-MM-dd HH:mm:ss') } catch { '' } } } |
            Format-Table -AutoSize | Out-String -Width 250).TrimEnd())
    } catch { & $line ('failed: ' + $_.Exception.Message) }

    & $section 'Computer monitoring snapshot (app_kv computer_monitoring)'
    try {
        if (Get-Command Get-DbKeyValueRaw -ErrorAction SilentlyContinue) {
            $raw = Get-DbKeyValueRaw -Key 'computer_monitoring'
            if ($raw) { & $line $raw } else { & $line 'none stored' }
        } else { & $line 'not available in this process' }
    } catch { & $line ('failed: ' + $_.Exception.Message) }

    & $section 'Log folder index (all files, * = in this bundle, T = truncated)'
    foreach ($f in @($AllFiles | Sort-Object LastWriteTime -Descending)) {
        $inc = @($Included | Where-Object { $_.Name -eq $f.Name }) | Select-Object -First 1
        $flag = if ($inc) { if ($inc.Truncated) { 'T' } else { '*' } } else { ' ' }
        & $line ('{0} {1}  {2,12}  {3}' -f $flag, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), [string]$f.Length, $f.Name)
    }
    return $sb.ToString()
}

function New-LogBundle {
    <#
    .SYNOPSIS
    Builds a support zip of the recent logs of this PC, with a summary and the redacted
    config, in data\support.

    .DESCRIPTION
    Takes every file of the log folder ($global:logFolder) written during the last -Days
    days (1 = today only; 0 = EVERY file, full content, no cut), oldest left out first when
    they exceed 400 MB together. A file
    larger than -MaxFileMB keeps only its end (where the recent events are). Adds
    summary.txt (version, OS, headsets, live status, processes, computer load, log index)
    and config_redacted.json (any password / token / secret value replaced by ***).
    Entries live under logs/<COMPUTERNAME>/Bundle_<stamp>/. Keeps the 3 newest bundles.
    Returns @{Ok;Path;Name;SizeBytes;Files;Truncated;Skipped;Error}; never throws.

    .EXAMPLE
    $b = New-LogBundle -Days 2; if ($b.Ok) { $b.Path }
    #>
    param(
        [ValidateRange(0, 30)][int]$Days = 2,
        [ValidateRange(1, 500)][int]$MaxFileMB = 25
    )

    $result = @{ Ok = $false; Path = ''; Name = ''; SizeBytes = 0; Files = 0; Truncated = 0; Skipped = 0; Error = '' }
    $tmpPath = $null
    try {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue

        $logFolder = $global:logFolder
        if (-not $logFolder -or -not (Test-Path -LiteralPath $logFolder)) {
            $result.Error = 'log folder not found'
            return $result
        }

        $allFiles = @(Get-ChildItem -LiteralPath $logFolder -File -ErrorAction Stop)
        # -Days 0 = every file of the folder, full content: no per-file cut, no total budget.
        $all      = ($Days -le 0)
        $since    = if ($all) { [DateTime]::MinValue } else { (Get-Date).Date.AddDays(-($Days - 1)) }
        $selected = @($allFiles | Where-Object { $_.LastWriteTime -ge $since } | Sort-Object LastWriteTime -Descending)

        # Newest first: when the total is too large the oldest files are the ones left out.
        $maxFile  = if ($all) { [long]0 } else { [long]$MaxFileMB * 1MB }
        $budget   = if ($all) { [long]::MaxValue } else { [long]$script:LogBundleMaxTotalMB * 1MB }
        $used     = [long]0
        $toAdd    = New-Object System.Collections.Generic.List[object]
        foreach ($f in $selected) {
            $cost = if ($all) { [long]0 } else { [Math]::Min([long]$f.Length, $maxFile) }
            if ($used + $cost -gt $budget) { $result.Skipped++; continue }
            $used += $cost
            $toAdd.Add($f)
        }

        $stamp   = Get-Date -Format 'yyyy-MM-dd_HH.mm'
        $host_   = ($env:COMPUTERNAME -replace '[^A-Za-z0-9_.-]', '_')
        $name    = "VRHM-logs_{0}_{1}.zip" -f $host_, $stamp
        $outDir  = Get-LogBundleFolder
        $outPath = Join-Path $outDir $name
        $tmpPath = $outPath + '.tmp'
        $prefix  = "logs/$host_/Bundle_$stamp/"

        $included = New-Object System.Collections.Generic.List[object]
        $zfs = [System.IO.File]::Open($tmpPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $zip = New-Object System.IO.Compression.ZipArchive($zfs, [System.IO.Compression.ZipArchiveMode]::Create, $true)
            try {
                foreach ($f in $toAdd) {
                    try {
                        $cut = Add-LogBundleFile -Zip $zip -EntryName ($prefix + $f.Name) -File $f -MaxBytes $maxFile -Level $(if ($all) { [System.IO.Compression.CompressionLevel]::Fastest } else { [System.IO.Compression.CompressionLevel]::Optimal })
                        if ($cut) { $result.Truncated++ }
                        $included.Add([PSCustomObject]@{ Name = $f.Name; Truncated = [bool]$cut })
                        $result.Files++
                    } catch {
                        $result.Skipped++
                    }
                }

                $cfgText = ''
                try {
                    $cfgPath = if ($global:ConfigFilePath) { $global:ConfigFilePath } else { Join-Path $global:ScriptPath 'config\config.json' }
                    if (Test-Path -LiteralPath $cfgPath) {
                        $cfg = (Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8) | ConvertFrom-Json
                        $cfgText = (ConvertTo-LogBundleRedacted -Value $cfg) | ConvertTo-Json -Depth 30
                    } else { $cfgText = '{"note":"config.json not found"}' }
                } catch { $cfgText = '{"note":"config.json unreadable: ' + ($_.Exception.Message -replace '"', "'") + '"}' }
                Add-LogBundleText -Zip $zip -EntryName ($prefix + '_support/config_redacted.json') -Text $cfgText

                # .ToArray(), NOT @($included): on PS 5.1 @() of a List[object] holding
                # PSCustomObjects throws "argument types do not match" in the binder.
                $summary = Get-LogBundleSummary -Days $Days -Included $included.ToArray() -AllFiles $allFiles
                Add-LogBundleText -Zip $zip -EntryName ($prefix + '_support/summary.txt') -Text $summary
            } finally { $zip.Dispose() }
        } finally { $zfs.Dispose() }

        if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
        Move-Item -LiteralPath $tmpPath -Destination $outPath -Force
        $tmpPath = $null

        # Keep only the newest bundles.
        try {
            @(Get-ChildItem -LiteralPath $outDir -Filter 'VRHM-logs_*.zip' -File -ErrorAction Stop |
                Sort-Object LastWriteTime -Descending | Select-Object -Skip $script:LogBundleKeep) |
                ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
        } catch {}

        $result.Ok        = $true
        $result.Path      = $outPath
        $result.Name      = $name
        $result.SizeBytes = (Get-Item -LiteralPath $outPath).Length
        Write-Log ("Support log bundle created: {0} ({1} files, {2} MB)" -f $outPath, $result.Files, [Math]::Round($result.SizeBytes / 1MB, 1)) -Level INFO
    } catch {
        $result.Error = $_.Exception.Message
        $where = ''
        try { $where = ' (' + (($_.ScriptStackTrace -split "`n")[0]).Trim() + ')' } catch {}
        Write-Log ("Support log bundle failed: " + $_.Exception.Message + $where) -Level WARNING
    } finally {
        if ($tmpPath -and (Test-Path -LiteralPath $tmpPath)) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
    }
    return $result
}
