##########################
### BASE FUNCTIONS    ####
##########################


# One UTF-8 (no BOM) encoder and one named mutex per process/runspace, created on first
# use instead of once per log line. The mutex name is machine-wide so every VRHM process
# serialises its appends to the same log file.
$script:LogUtf8   = New-Object System.Text.UTF8Encoding($false)
$script:LogMutex  = $null
$script:LogLevels = @("DEBUG", "INFO", "SUCCESS", "WARNING", "ERROR")
$script:LogPending = $null   # lines that could not be written yet (log drive away)

function Write-Log {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [ValidateSet("DEBUG", "INFO", "SUCCESS", "WARNING", "ERROR", "NONE")]
        [string]$Level = "INFO",
        # File only: for callers that draw the screen themselves (a printed line would break it).
        [switch]$NoConsole
    )

    # Self-heal the load-time state: a runspace or job that defined this function without
    # running the file's top level would otherwise make EVERY Write-Log throw.
    if (-not $script:LogLevels) { $script:LogLevels = @("DEBUG", "INFO", "SUCCESS", "WARNING", "ERROR") }
    if (-not $script:LogUtf8)   { $script:LogUtf8   = New-Object System.Text.UTF8Encoding($false) }

    # Decide the destinations first: a line below both thresholds costs nothing more.
    $levelIdx  = $script:LogLevels.IndexOf($Level)
    $toConsole = ($levelIdx -ge $script:LogLevels.IndexOf($global:debugLevelToConsole)) -or ($global:debugLevelToConsole -eq "DEBUG")
    $toFile    = ($levelIdx -ge $script:LogLevels.IndexOf($global:debugLevelToFile)) -or ($global:debugLevelToFile -eq "DEBUG")
    if ($NoConsole) { $toConsole = $false }
    if (-not $toConsole -and -not $toFile) { return }

    if ($toConsole) {
        $consoleEntry = "[$Level] $Message"
        # A coloured Write-Host reads the host's colours. In a Start-Job of a process with no usable
        # console (the web server after an /api/app-restart: "invalid handle") that throws "remote
        # host method get_BackgroundColor is not implemented", which killed the benchmark job on its
        # first ERROR line and lost the line itself. The console write must never stop the log.
        try {
            switch ($Level) {
                "DEBUG"   { Write-Host $consoleEntry -ForegroundColor DarkGray }
                "INFO"    { Write-Host $consoleEntry -ForegroundColor Green }
                "SUCCESS" { Write-Host $consoleEntry -BackgroundColor Magenta -ForegroundColor White }
                "WARNING" { Write-Host $consoleEntry -ForegroundColor Yellow }
                "ERROR"   { Write-Host $consoleEntry -BackgroundColor Red -ForegroundColor White }
                default   { Write-Host $consoleEntry }
            }
        } catch {
            try { Write-Host $consoleEntry } catch { }
        }
    }

    if ($toFile) {
        $logEntry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$Level] $Message"
        try {
            if (-not $script:LogMutex) {
                $script:LogMutex = [System.Threading.Mutex]::new($false, 'Global\VRHMLog')
            }
            $acq = $false
            try {
                try { $acq = $script:LogMutex.WaitOne(1000) }
                catch [System.Threading.AbandonedMutexException] { $acq = $true }   # previous owner died: we own it now
                # Lines kept while the file could not be opened go first (see the catch below).
                $text = $logEntry + "`r`n"
                if ($script:LogPending) { $text = ($script:LogPending -join "`r`n") + "`r`n" + $text }
                $bytes = $script:LogUtf8.GetBytes($text)
                $fs = [System.IO.File]::Open(
                    $global:logFile,
                    [System.IO.FileMode]::Append,
                    [System.IO.FileAccess]::Write,
                    [System.IO.FileShare]::ReadWrite)
                try { $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Close() }
                $script:LogPending = $null
            } finally {
                if ($acq) { try { $script:LogMutex.ReleaseMutex() } catch {} }
            }
        } catch {
            # The drive of the log file can disappear for a while (Google Drive restart): keep the
            # last 500 lines for the next write that works, and warn once instead of on every line.
            if (-not $script:LogPending) {
                $script:LogPending = New-Object System.Collections.Generic.List[string]
                Write-Warning "Failed to write to the log file, lines are kept until it is back: $logEntry"
            }
            if ($script:LogPending.Count -ge 500) { $script:LogPending.RemoveAt(0) }
            $script:LogPending.Add($logEntry)
        }
    }

}

# **Usage examples:**
<#
Write-Log -Message "This is a debug message" -Level "DEBUG"
Write-Log -Message "Process completed successfully" -Level "INFO"
Write-Log -Message "Warning: A configuration item is missing" -Level "WARNING"
Write-Log -Message "Fatal error: Cannot continue" -Level "ERROR"
#>


function Remove-OldLogFiles {
    if (-not $global:logFolder -or -not (Test-Path -LiteralPath $global:logFolder)) { return }

    $retention = if ($global:logRetentionDays -and $global:logRetentionDays -gt 0) { [int]$global:logRetentionDays } else { 30 }
    $cutoff = (Get-Date).AddDays(-$retention)

    try {
        # Every file in the folder, not just log_*.txt: the folder is dedicated to logs
        # (one per COMPUTERNAME, no subfolders) and it also holds mediamtx_<date>.log,
        # webserver_<date>_out/_err.log, kiosk_<date>.log and the scrcpy/ffmpeg stderr
        # dumps - none of which were ever purged. Selection stays on LastWriteTime, so a
        # file a running process is still appending to is never touched.
        $files = Get-ChildItem -LiteralPath $global:logFolder -File -ErrorAction Stop
    } catch {
        Write-Log "Log retention: failed to list folder '$($global:logFolder)': $($_.Exception.Message)" -Level WARNING
        return
    }

    $deleted = 0
    foreach ($file in $files) {
        if ($global:logFile -and ($file.FullName -eq $global:logFile)) { continue }
        if ($file.LastWriteTime -ge $cutoff) { continue }
        try {
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
            Write-Log "Deleted old log file: $($file.Name)" -Level INFO
            $deleted++
        } catch {
            Write-Log "Failed to delete log file '$($file.Name)': $($_.Exception.Message)" -Level WARNING
        }
    }

    if ($deleted -gt 0) {
        if ($global:msg -and $global:msg.LogRetentionPurged) {
            Write-Log ($global:msg.LogRetentionPurged -f $deleted, $retention) -Level SUCCESS
        } else {
            Write-Log "Deleted $deleted old log file(s) older than $retention days." -Level SUCCESS
        }
    }
}


# Log file families found in $global:logFolder, and how each one is labelled and decoded.
# Order drives the "Log type" dropdown in help.html and the console log picker.
# Encoding is per family: the scrcpy/ffmpeg redirections (child processes) write ANSI,
# while Write-Log (since S8-3), mediamtx (Go), the web server child process and
# Write-KioskLog write UTF-8. Main logs written before that switch are ANSI: Get-LogSources
# detects the encoding of each main file (see Get-LogFileEncoding).
$script:LogFamilies = @(
    @{ Order = 10; Type = 'main';      TypeLabel = 'Main program';  Encoding = 'utf8'; Pattern = '^log_(\d{4}-\d{2}-\d{2})\.txt$' }
    @{ Order = 20; Type = 'mediamtx';  TypeLabel = 'mediamtx';      Encoding = 'utf8'; Pattern = '^mediamtx(?:_(\d{4}-\d{2}-\d{2}))?\.log$' }
    @{ Order = 30; Type = 'webserver'; TypeLabel = 'Web server';    Encoding = 'utf8'; Pattern = '^webserver_(\d{4}-\d{2}-\d{2})_(out|err)\.log$' }
    # scrcpy / ffmpeg logs are one file per headset per day: <Headset>_scrcpy_<yyyy-MM-dd>.log and
    # <Headset>_ffmpeg_<yyyy-MM-dd>.log (UTF-8, one header line per session). The older per-session
    # files (<Headset>_<yyyyMMdd_HHmmss_fff>_StandardOutput/StandardError/ffmpegPush_stderr.txt,
    # ANSI) are still matched until the retention purge removes them.
    @{ Order = 40; Type = 'scrcpy';    TypeLabel = 'scrcpy';        Encoding = 'utf8'; Pattern = '^(.+?)_scrcpy_(\d{4}-\d{2}-\d{2})\.log$' }
    @{ Order = 41; Type = 'scrcpy';    TypeLabel = 'scrcpy';        Encoding = 'ansi'; Pattern = '^(.+?)_(StandardOutput|StandardError)\.txt$' }
    @{ Order = 50; Type = 'ffmpeg';    TypeLabel = 'ffmpeg push';   Encoding = 'utf8'; Pattern = '^(.+?)_ffmpeg_(\d{4}-\d{2}-\d{2})\.log$' }
    @{ Order = 51; Type = 'ffmpeg';    TypeLabel = 'ffmpeg push';   Encoding = 'ansi'; Pattern = '^(.+?)_ffmpegPush_stderr\.txt$' }
    @{ Order = 60; Type = 'kiosk';     TypeLabel = 'Kiosk screens'; Encoding = 'utf8'; Pattern = '^kiosk_(\d{4}-\d{2}-\d{2})\.log$' }
)


$script:LogEncodingMemo = @{}

function Get-LogFileEncoding {
    <#
    .SYNOPSIS
    'utf8' or 'ansi' for one main-program log file.

    .DESCRIPTION
    Main logs were ANSI before Write-Log switched to UTF-8, and an old file can still sit
    in the folder. The last 64 KB are decoded strictly as UTF-8: pure ASCII or valid UTF-8
    -> 'utf8', any invalid sequence -> 'ansi'. Memoised on name + size + write time, so a
    listing only re-reads a file that changed. Never throws ('utf8' on an unreadable file).
    #>
    param([Parameter(Mandatory = $true)][System.IO.FileInfo]$File)

    $key = "$($File.FullName)|$($File.Length)|$($File.LastWriteTimeUtc.Ticks)"
    if ($script:LogEncodingMemo.ContainsKey($key)) { return $script:LogEncodingMemo[$key] }

    $result = 'utf8'
    try {
        $fs = [System.IO.File]::Open($File.FullName, [System.IO.FileMode]::Open,
              [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $size = [int][Math]::Min([long]65536, $fs.Length)
            $fs.Position = $fs.Length - $size
            $buf = New-Object byte[] $size
            $got = 0
            while ($got -lt $size) {
                $n = $fs.Read($buf, $got, $size - $got)
                if ($n -le 0) { break }
                $got += $n
            }
            $start = 0
            if ($fs.Length -gt $size) {
                # The block starts mid-file: skip the continuation bytes of a cut character.
                while ($start -lt 3 -and $start -lt $got -and ($buf[$start] -band 0xC0) -eq 0x80) { $start++ }
            }
            # ... and drop an incomplete character at the end by cutting at the last newline.
            $end = $got
            for ($i = $got - 1; $i -ge $start; $i--) { if ($buf[$i] -eq 10) { $end = $i + 1; break } }
            $strict = New-Object System.Text.UTF8Encoding($false, $true)
            try { [void]$strict.GetString($buf, $start, $end - $start) } catch { $result = 'ansi' }
        } finally { $fs.Close() }
    } catch { $result = 'utf8' }

    if ($script:LogEncodingMemo.Count -gt 200) { $script:LogEncodingMemo = @{} }
    $script:LogEncodingMemo[$key] = $result
    return $result
}

function Get-LogSources {
    <#
    .SYNOPSIS
    Lists every log file in the log folder, classified by family (main program,
    mediamtx, web server, scrcpy, ffmpeg push, kiosk, other).

    .DESCRIPTION
    Single source of truth for "which logs exist and how do I read each one".
    Feeds the web UI's log-type / log-file dropdowns (/api/logs/sources) and the
    console picker in Show-SubMenu-FilesAndFolders, so both offer the same list.

    Returns [PSCustomObject[]] with Id (file name), Type, TypeLabel, Label,
    SizeBytes, LastWrite, Encoding, Order - sorted by family order, then newest
    file first inside each family, so "the first entry of a type" is always the
    one an operator wants by default.

    .EXAMPLE
    Get-LogSources | Where-Object { $_.Type -eq 'mediamtx' } | Select-Object -First 1
    #>
    param(
        [string]$Folder = $global:logFolder
    )

    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder)) { return @() }
    try {
        $files = Get-ChildItem -LiteralPath $Folder -File -ErrorAction Stop
    } catch {
        return @()
    }

    $today  = Get-Date -Format 'yyyy-MM-dd'
    $result = New-Object System.Collections.Generic.List[object]

    foreach ($file in $files) {
        $name      = $file.Name
        $type      = 'other'
        $typeLabel = 'Other'
        $encoding  = 'ansi'
        $order     = 90
        $label     = $name

        foreach ($family in $script:LogFamilies) {
            if ($name -notmatch $family.Pattern) { continue }

            $type      = $family.Type
            $typeLabel = $family.TypeLabel
            $encoding  = $family.Encoding
            if ($type -eq 'main') { $encoding = Get-LogFileEncoding -File $file }
            $order     = $family.Order

            switch ($type) {
                'webserver' {
                    $kind  = if ($matches[2] -eq 'err') { 'errors' } else { 'output' }
                    $label = "$($matches[1]) - $kind"
                }
                'scrcpy' {
                    # The prefix is Convert-Displayname's output (spaces -> underscores),
                    # so turn it back into the headset name the operator knows.
                    # Capture the groups first: the -match below would overwrite $matches.
                    $g1 = [string]$matches[1]; $g2 = [string]$matches[2]
                    if ($g2 -match '^\d{4}-\d{2}-\d{2}$') {
                        # <Headset>_scrcpy_<date>.log: one file per headset per day
                        $label = "$g2 - $($g1 -replace '_', ' ')"
                    } else {
                        $kind  = if ($g2 -eq 'StandardError') { 'errors' } else { 'output' }
                        $label = "$($g1 -replace '_', ' ') - $kind"
                    }
                }
                'ffmpeg' {
                    $g1 = [string]$matches[1]; $g2 = if ($matches.Count -gt 2) { [string]$matches[2] } else { '' }
                    if ($g2 -match '^\d{4}-\d{2}-\d{2}$') {
                        $label = "$g2 - $($g1 -replace '_', ' ')"
                    } else {
                        $label = ($g1 -replace '_', ' ')
                    }
                }
                'mediamtx' {
                    # The undated file predates the date split - keep it selectable.
                    $label = if ($matches[1]) { $matches[1] } else { 'before date split' }
                }
                default {
                    $label = $matches[1]
                }
            }
            break
        }

        if ($label -eq $today) {
            $label = "$today (today)"
        } elseif ($label -like "$today - *") {
            $label = "$today (today)" + $label.Substring($today.Length)
        }

        $result.Add([PSCustomObject]@{
            Id        = $name
            Type      = $type
            TypeLabel = $typeLabel
            Label     = $label
            SizeBytes = $file.Length
            LastWrite = $file.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
            Encoding  = $encoding
            Order     = $order
        })
    }

    return @($result | Sort-Object @{ Expression = 'Order' }, @{ Expression = 'LastWrite'; Descending = $true })
}


function Get-LogTail {
    <#
    .SYNOPSIS
    Returns the last N lines of one log file in the log folder.

    .DESCRIPTION
    Reads BACKWARDS from the end of the file in 64 KB blocks and decodes only the
    tail. This matters: the log folder routinely holds files of hundreds of MB
    (mediamtx reached 780 MB before it was date-split), and loading a whole file
    into memory to slice its last 200 lines would stall the single-threaded web
    server request loop.

    Blocks are cut on 0x0A, which never occurs inside a multi-byte UTF-8 sequence,
    so a block boundary can never split a character.

    Opened with FileShare::ReadWrite so a log being actively written is readable.
    Returns @() for a missing/unreadable file - never throws.

    .EXAMPLE
    Get-LogTail -Name 'mediamtx_2026-09-10.log' -MaxLines 200 -Encoding utf8
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [int]$MaxLines = 200,
        [ValidateSet('ansi', 'utf8')]
        [string]$Encoding = 'ansi',
        [string]$Folder = $global:logFolder
    )

    if (-not $Folder) { return @() }
    if ($MaxLines -lt 1) { $MaxLines = 1 }

    # A log source id is a bare file name. Reject any directory part outright, then
    # confirm the resolved path really is inside the log folder (path-traversal guard,
    # the same helper the web server's file routes use).
    if ([System.IO.Path]::GetFileName($Name) -ne $Name) { return @() }
    $fullPath = Test-RequestPath -Path (Join-Path $Folder $Name) -Root $Folder
    if (-not $fullPath -or -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { return @() }

    $encoder   = if ($Encoding -eq 'utf8') { [System.Text.Encoding]::UTF8 } else { [System.Text.Encoding]::Default }
    $blockSize = 65536

    try {
        $fs = [System.IO.File]::Open($fullPath, [System.IO.FileMode]::Open,
              [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    } catch {
        return @()
    }

    try {
        $position = $fs.Length
        if ($position -le 0) { return @() }

        $chunks    = New-Object System.Collections.Generic.List[byte[]]
        $totalRead = 0
        $newlines  = 0

        # One extra newline over MaxLines guarantees the first (possibly partial) line
        # can be dropped and still leave MaxLines complete ones.
        while ($position -gt 0 -and $newlines -le $MaxLines) {
            $size     = [int][Math]::Min([long]$blockSize, $position)
            $position = $position - $size
            $buffer   = New-Object byte[] $size
            $fs.Position = $position

            $filled = 0
            while ($filled -lt $size) {
                $read = $fs.Read($buffer, $filled, $size - $filled)
                if ($read -le 0) { break }
                $filled += $read
            }
            if ($filled -lt $size) { break }

            $chunks.Insert(0, $buffer)
            $totalRead += $size
            for ($i = 0; $i -lt $size; $i++) {
                if ($buffer[$i] -eq 10) { $newlines++ }
            }
        }

        if ($totalRead -le 0) { return @() }

        $bytes  = New-Object byte[] $totalRead
        $offset = 0
        foreach ($chunk in $chunks) {
            [Array]::Copy($chunk, 0, $bytes, $offset, $chunk.Length)
            $offset += $chunk.Length
        }

        # -split takes a regex, so '\r?\n' here is the regex, not PowerShell escapes.
        $lines = @($encoder.GetString($bytes) -split '\r?\n')

        # The first line is cut in half whenever we did not read from byte 0.
        if ($position -gt 0 -and $lines.Count -gt 1) {
            $lines = $lines[1..($lines.Count - 1)]
        }
        # A trailing newline yields one empty element - drop it, but keep blank lines
        # that are genuinely inside the log.
        if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
            if ($lines.Count -eq 1) { return @() }
            $lines = $lines[0..($lines.Count - 2)]
        }
        if ($lines.Count -gt $MaxLines) {
            $lines = $lines[($lines.Count - $MaxLines)..($lines.Count - 1)]
        }

        # Plain return: the caller wraps in @(), the project's standard read idiom.
        return $lines
    } catch {
        return @()
    } finally {
        $fs.Close()
    }
}


function Find-LogLines {
    <#
    .SYNOPSIS
    Searches ONE log file of the log folder: lines containing a text (or matching a regex)
    and/or inside a time window, as a hashtable with the matching lines.

    .DESCRIPTION
    Remote debugging counterpart of Get-LogTail, which only sees the end of a file: the main
    log of a busy day is several MB and an event of the morning is far before its last 2000
    lines. Reads the file forward with shared access (it may still be written).

    Time window: -From / -To accept 'HH:mm', 'HH:mm:ss' or 'yyyy-MM-dd HH:mm[:ss]'. A time
    without a date takes the date in the file name (log_2026-11-29.txt), else the date of the
    file's last write. A line's time is its leading 'yyyy-MM-dd HH:mm:ss' stamp; a line with
    no stamp (stack trace, continuation, untimestamped log) takes the last stamp seen above
    it, and lines before the first stamp count as inside the window.

    -Text is a plain, case-insensitive text unless -Regex. Without -Text every line of the
    window matches. The LAST -MaxLines matches are kept. The scan stops after -TimeoutSec
    (Partial = $true) so a huge file cannot hold the slow lane for minutes.

    Returns @{Ok;Error;File;Scanned;Matched;Partial;Lines}; never throws.

    .EXAMPLE
    (Find-LogLines -Name 'log_2026-11-29.txt' -Text 'slow request' -From '11:40' -To '11:55').Lines
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Text = '',
        [switch]$Regex,
        [string]$From = '',
        [string]$To = '',
        [int]$MaxLines = 500,
        [ValidateSet('ansi', 'utf8')][string]$Encoding = 'utf8',
        [int]$TimeoutSec = 45,
        [string]$Folder = $global:logFolder
    )

    $result = @{ Ok = $false; Error = ''; File = $Name; Scanned = 0; Matched = 0; Partial = $false; Lines = @() }
    try {
        if (-not $Folder) { $result.Error = 'no log folder'; return $result }
        if ($MaxLines -lt 1) { $MaxLines = 1 }
        if ($MaxLines -gt 5000) { $MaxLines = 5000 }
        if ([System.IO.Path]::GetFileName($Name) -ne $Name) { $result.Error = 'invalid file'; return $result }
        $fullPath = Test-RequestPath -Path (Join-Path $Folder $Name) -Root $Folder
        if (-not $fullPath -or -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { $result.Error = 'file not found'; return $result }

        # Date used for a bare HH:mm: the one in the file name, else the last write date.
        $baseDate = (Get-Item -LiteralPath $fullPath).LastWriteTime.Date
        if ($Name -match '(\d{4}-\d{2}-\d{2})') {
            $baseDate = [DateTime]::ParseExact($matches[1], 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        }
        $parseWhen = {
            param([string]$s)
            $s = $s.Trim()
            if (-not $s) { return $null }
            $inv = [System.Globalization.CultureInfo]::InvariantCulture
            $d = [DateTime]::MinValue
            foreach ($fmt in @('yyyy-MM-dd HH:mm:ss', 'yyyy-MM-dd HH:mm', 'yyyy-MM-ddTHH:mm:ss', 'yyyy-MM-ddTHH:mm')) {
                if ([DateTime]::TryParseExact($s, $fmt, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
            }
            foreach ($fmt in @('HH:mm:ss', 'HH:mm', 'H:mm')) {
                if ([DateTime]::TryParseExact($s, $fmt, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $baseDate.Add($d.TimeOfDay) }
            }
            throw "unreadable time '$s'"
        }
        $fromT = & $parseWhen $From
        $toT   = & $parseWhen $To
        # A bare 'to' minute includes the whole minute.
        if ($toT -and $To.Trim() -match '^\d{1,2}:\d{2}$|\d{2}:\d{2}$' -and $To.Trim() -notmatch ':\d{2}:\d{2}$') { $toT = $toT.AddSeconds(59) }

        $matcher = $null
        if ($Text) {
            $pattern = if ($Regex) { $Text } else { [regex]::Escape($Text) }
            $matcher = New-Object System.Text.RegularExpressions.Regex($pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
        $stampRx = New-Object System.Text.RegularExpressions.Regex('^(\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2})')

        $encoder = if ($Encoding -eq 'utf8') { [System.Text.Encoding]::UTF8 } else { [System.Text.Encoding]::Default }
        $ring    = New-Object 'System.Collections.Generic.Queue[string]'
        $current = $null
        $sw      = [System.Diagnostics.Stopwatch]::StartNew()
        $fs = [System.IO.File]::Open($fullPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
              [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
        try {
            $reader = New-Object System.IO.StreamReader($fs, $encoder, $true, 65536)
            while ($null -ne ($line = $reader.ReadLine())) {
                $result.Scanned++
                if (($result.Scanned % 20000) -eq 0 -and $sw.Elapsed.TotalSeconds -gt $TimeoutSec) {
                    $result.Partial = $true
                    break
                }
                if ($fromT -or $toT) {
                    $m = $stampRx.Match($line)
                    if ($m.Success) {
                        $t = [DateTime]::MinValue
                        if ([DateTime]::TryParse($m.Groups[1].Value.Replace('T', ' '), [System.Globalization.CultureInfo]::InvariantCulture,
                                [System.Globalization.DateTimeStyles]::None, [ref]$t)) { $current = $t }
                    }
                    if ($current) {
                        if ($toT -and $current -gt $toT) { break }   # stamps only grow: nothing later can match
                        if ($fromT -and $current -lt $fromT) { continue }
                    }
                }
                if ($matcher -and -not $matcher.IsMatch($line)) { continue }
                $result.Matched++
                $ring.Enqueue($line)
                if ($ring.Count -gt $MaxLines) { [void]$ring.Dequeue() }
            }
        } finally { $fs.Dispose() }

        $result.Lines = $ring.ToArray()
        $result.Ok    = $true
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}
