###############################################################
# app_install.ps1
# Installs an app (APK, split APKs, OBB game data) on a headset, from files uploaded by the
# browser of any computer or from a folder of this PC.
# Auto-loaded by scripts_init.ps1; the web install job dot-sources it alone with
# companion_api.ps1 (Get-ApkManifestInfo), so nothing here may use another module.
# ASCII only (no em dashes, no curly quotes, no accents).
#
# Upload: New-AppInstallUpload makes data\jobs\vrm_apk_<id>\upload.json, which lists the files.
# The browser sends each file in chunks (files f<i>.c<n>), so no request is large: the HTTPS port
# refuses a body above 2 GB and the web server one above 4 GB. File names of the browser are kept
# in upload.json only, never used as a path on this PC.
###############################################################

# Size of one uploaded chunk, told to the browser by New-AppInstallUpload.
$script:AppInstallChunkBytes = 32MB
$script:AppInstallMaxFiles   = 2000


function ConvertTo-InstallRelativePath {
    <#
    .SYNOPSIS
    A relative file path sent by a browser as "a/b/c.obb", or '' when it is not a plain relative path.
    .EXAMPLE
    ConvertTo-InstallRelativePath -Path 'MyGame\com.studio.game\main.1.com.studio.game.obb'
    #>
    param([string]$Path)
    $p = ([string]$Path).Replace('\', '/').Trim('/')
    if (-not $p -or $p.Length -gt 400) { return '' }
    # Control characters and quotes would break the adb command line.
    if ($p -match '[\x00-\x1f"'':*?<>|]') { return '' }
    foreach ($seg in $p.Split('/')) { if (-not $seg -or $seg -eq '.' -or $seg -eq '..') { return '' } }
    return $p
}


function Get-AppInstallUploadPath {
    <#
    .SYNOPSIS
    Folder of one upload (data\jobs\vrm_apk_<id>), or '' for an invalid id. Does not create it.
    .EXAMPLE
    Get-AppInstallUploadPath -UploadId '0f3c...'
    #>
    param([string]$UploadId)
    if ([string]$UploadId -notmatch '^[a-f0-9]{32}$') { return '' }
    return [System.IO.Path]::Combine($global:ScriptPath, 'data', 'jobs', "vrm_apk_$UploadId")
}


function New-AppInstallUpload {
    <#
    .SYNOPSIS
    Prepares an upload: checks the file list and the free disk space, creates the upload folder.
    Returns @{ Ok; Error; UploadId; ChunkBytes }.
    .EXAMPLE
    New-AppInstallUpload -Files @(@{ path = 'game.apk'; size = 1234 })
    #>
    param([object[]]$Files = @())
    $fail = { param($m) return @{ Ok = $false; Error = $m; UploadId = ''; ChunkBytes = 0 } }
    if ($Files.Count -eq 0) { return (& $fail 'No file selected') }
    if ($Files.Count -gt $script:AppInstallMaxFiles) { return (& $fail ("Too many files ({0}, the limit is {1})" -f $Files.Count, $script:AppInstallMaxFiles)) }
    $list = @(); $total = [int64]0; $apks = 0
    foreach ($f in $Files) {
        $rel = ConvertTo-InstallRelativePath -Path ([string]$f.path)
        $size = [int64]-1
        if (-not $rel) { return (& $fail ("File name not supported: {0}" -f [string]$f.path)) }
        if (-not [int64]::TryParse([string]$f.size, [ref]$size) -or $size -lt 0) { return (& $fail ("File size missing: {0}" -f $rel)) }
        if ($rel -match '\.apk$') { $apks++ }
        $total += $size
        $list += [ordered]@{ rel = $rel; size = $size }
    }
    if ($apks -eq 0) { return (& $fail 'No APK file found in the selection') }

    $id  = [guid]::NewGuid().ToString('N')
    $dir = Get-AppInstallUploadPath -UploadId $id
    try {
        # Room for the files plus one chunk being received; adb reads them from here.
        $free = [int64]-1
        try { $free = [System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($dir)).AvailableFreeSpace } catch { }
        if ($free -ge 0 -and $free -lt ($total + 2 * $script:AppInstallChunkBytes)) {
            return (& $fail ("Not enough disk space on the VRHM server: {0} MB needed, {1} MB free" -f [math]::Ceiling($total / 1MB), [math]::Floor($free / 1MB)))
        }
        [System.IO.Directory]::CreateDirectory($dir) | Out-Null
        $json = ConvertTo-Json -InputObject ([ordered]@{ chunkBytes = $script:AppInstallChunkBytes; files = $list }) -Depth 4 -Compress
        [System.IO.File]::WriteAllText([System.IO.Path]::Combine($dir, 'upload.json'), $json, [System.Text.UTF8Encoding]::new($false))
    } catch {
        return (& $fail ("The upload folder cannot be created: {0}" -f $_.Exception.Message))
    }
    return @{ Ok = $true; Error = ''; UploadId = $id; ChunkBytes = $script:AppInstallChunkBytes }
}


function Get-AppInstallChunkPath {
    <#
    .SYNOPSIS
    Where chunk -Chunk of file number -File is stored, or '' when the upload is unknown.
    .EXAMPLE
    Get-AppInstallChunkPath -UploadId $id -File 0 -Chunk 3
    #>
    param([string]$UploadId, [int]$File, [int]$Chunk)
    $dir = Get-AppInstallUploadPath -UploadId $UploadId
    if (-not $dir -or $File -lt 0 -or $File -ge $script:AppInstallMaxFiles -or $Chunk -lt 0) { return '' }
    if (-not [System.IO.File]::Exists([System.IO.Path]::Combine($dir, 'upload.json'))) { return '' }
    return [System.IO.Path]::Combine($dir, "f$File.c$Chunk")
}


function Remove-AppInstallUpload {
    <#
    .SYNOPSIS
    Deletes the files of one upload. Never throws; leftovers are swept by the web server later.
    .EXAMPLE
    Remove-AppInstallUpload -UploadId $id
    #>
    param([string]$UploadId)
    $dir = Get-AppInstallUploadPath -UploadId $UploadId
    if (-not $dir) { return }
    try { if ([System.IO.Directory]::Exists($dir)) { [System.IO.Directory]::Delete($dir, $true) } } catch { }
}


function Get-UploadedInstallFiles {
    <#
    .SYNOPSIS
    The files of an upload as @( @{ Rel; Size; Local; Index } ). Local is set by Join-UploadedInstallFile.
    .EXAMPLE
    Get-UploadedInstallFiles -Dir (Get-AppInstallUploadPath -UploadId $id)
    #>
    param([Parameter(Mandatory)][string]$Dir)
    $plan = [System.IO.File]::ReadAllText([System.IO.Path]::Combine($Dir, 'upload.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    $i = 0
    return @(foreach ($f in @($plan.files)) {
        [PSCustomObject]@{ Rel = [string]$f.rel; Size = [int64]$f.size; Local = ''; Index = $i; Dir = $Dir }
        $i++
    })
}


function Join-UploadedInstallFile {
    <#
    .SYNOPSIS
    Puts the chunks of one uploaded file together and sets its Local path. Throws when a part is missing.
    .DESCRIPTION
    Chunks are appended to the first one and deleted as they go, so the disk never holds the file
    twice. The result ends in .apk for an APK because adb refuses any other name. Running it again on
    a finished file does nothing.
    .EXAMPLE
    Join-UploadedInstallFile -File $files[0]
    #>
    param([Parameter(Mandatory)]$File)
    if ($File.Local) { return }
    $ext = if ($File.Rel -match '\.apk$') { 'apk' } else { 'bin' }
    $out = [System.IO.Path]::Combine($File.Dir, "f$($File.Index).$ext")
    if (-not [System.IO.File]::Exists($out)) {
        $first = [System.IO.Path]::Combine($File.Dir, "f$($File.Index).c0")
        if (-not [System.IO.File]::Exists($first)) {
            if ($File.Size -gt 0) { throw "The upload of $($File.Rel) is incomplete" }
            [System.IO.File]::WriteAllBytes($first, [byte[]]@())
        }
        $fs = [System.IO.FileStream]::new($first, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write)
        try {
            for ($n = 1; $true; $n++) {
                $part = [System.IO.Path]::Combine($File.Dir, "f$($File.Index).c$n")
                if (-not [System.IO.File]::Exists($part)) { break }
                $in = [System.IO.File]::OpenRead($part)
                try { $in.CopyTo($fs, 1048576) } finally { $in.Dispose() }
                [System.IO.File]::Delete($part)
            }
            $length = $fs.Length
        } finally { $fs.Dispose() }
        if ($length -ne $File.Size) { throw "The upload of $($File.Rel) is incomplete ($length of $($File.Size) bytes)" }
        [System.IO.File]::Move($first, $out)
    }
    $File.Local = $out
}


function Get-LocalInstallFiles {
    <#
    .SYNOPSIS
    The files to install from an APK or an app folder of THIS PC, in the shape of Get-UploadedInstallFiles.
    .DESCRIPTION
    A folder gives its *.apk and *.obb files and everything under its sub-folders named like a package
    (com.studio.game). Other sub-folders are not walked, so a wrong path such as C:\ stays cheap.
    .EXAMPLE
    Get-LocalInstallFiles -Path 'D:\Apps\MyGame'
    #>
    param([Parameter(Mandatory)][string]$Path)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $items = @(Get-Item -LiteralPath $Path)
        $root = $items[0].DirectoryName
    } elseif (Test-Path -LiteralPath $Path -PathType Container) {
        $root = (Get-Item -LiteralPath $Path).FullName
        $items = @(Get-ChildItem -LiteralPath $root -File | Where-Object { $_.Extension -in @('.apk', '.obb') })
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -match '^[A-Za-z]\w*(\.\w+)+$' })) {
            $items += @(Get-ChildItem -LiteralPath $d.FullName -File -Recurse)
        }
    } else { throw "Path not found on the VRHM server: $Path" }
    $prefix = $root.TrimEnd('\', '/').Length + 1
    return @(foreach ($it in $items) {
        [PSCustomObject]@{ Rel = $it.FullName.Substring($prefix).Replace('\', '/'); Size = [int64]$it.Length; Local = $it.FullName; Index = -1; Dir = '' }
    })
}


function Select-InstallApkSet {
    <#
    .SYNOPSIS
    The APK(s) to install: @{ Error; Package; VersionName; VersionCode; Files } with the base APK first.
    .DESCRIPTION
    One APK is installed as is. Several are accepted only as the parts of one app (one base APK and its
    splits); different apps in the same folder are refused rather than installing a random one.
    .EXAMPLE
    Select-InstallApkSet -Files $apkFiles
    #>
    param([Parameter(Mandatory)][object[]]$Files)
    $bases = @(); $splits = @()
    foreach ($f in $Files) {
        $info = Get-ApkManifestInfo -Path $f.Local
        if (-not $info -or $info.Package -notmatch '^[A-Za-z][\w.]*$') { return @{ Error = "$($f.Rel) is not a valid APK file" } }
        $entry = @{ File = $f; Info = $info }
        if ($info.Split) { $splits += $entry } else { $bases += $entry }
    }
    if ($bases.Count -eq 0) { return @{ Error = 'The main APK is missing: only split APK files were found' } }
    $base = $bases[0]
    $foreign = @($splits | Where-Object { $_.Info.Package -ne $base.Info.Package })
    if ($bases.Count -gt 1 -or $foreign.Count -gt 0) {
        return @{ Error = ('Several APK files found, choose only one: ' + (@($Files | ForEach-Object { $_.Rel }) -join ', ')) }
    }
    return @{
        Error = ''; Package = [string]$base.Info.Package; VersionName = [string]$base.Info.VersionName
        VersionCode = $base.Info.VersionCode; Files = @(@($base.File) + @($splits | ForEach-Object { $_.File }))
    }
}


function Select-InstallObbFiles {
    <#
    .SYNOPSIS
    The game data files to copy and their path under /sdcard/Android/obb/<package>: @( @{ File; Target } ).
    .DESCRIPTION
    Files below a folder named after the package keep their path below it (the last such folder, so a
    doubled com.x/com.x still lands right). A folder holding an APK is the app folder, not game data.
    Elsewhere only *.obb files count. Anything else is ignored.
    .EXAMPLE
    Select-InstallObbFiles -Files $files -Package 'com.studio.game'
    #>
    param([object[]]$Files = @(), [Parameter(Mandatory)][string]$Package)
    $apkDirs = @{}
    foreach ($f in $Files) { if ($f.Rel -match '^(.*/)?[^/]+\.apk$') { $apkDirs[[string]$Matches[1]] = $true } }
    $out = @()
    foreach ($f in $Files) {
        if ($f.Rel -match '\.apk$') { continue }
        $segs = $f.Rel.Split('/')
        $target = ''
        for ($i = $segs.Count - 2; $i -ge 0; $i--) {
            if ($segs[$i] -ne $Package) { continue }
            if (-not $apkDirs.ContainsKey((@($segs[0..$i]) -join '/') + '/')) { $target = @($segs[($i + 1)..($segs.Count - 1)]) -join '/' }
            break
        }
        if (-not $target -and $f.Rel -match '\.obb$') { $target = $segs[-1] }
        if ($target) { $out += [PSCustomObject]@{ File = $f; Target = $target } }
    }
    return $out
}


function ConvertTo-InstallErrorText {
    <#
    .SYNOPSIS
    What an "adb install" failure means for the operator, with the Android code at the end.
    .EXAMPLE
    ConvertTo-InstallErrorText -Output 'Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]'
    #>
    param([string]$Output)
    $code = if ($Output -match '(INSTALL_[A-Z_]+)') { $Matches[1] } else { '' }
    $texts = @{
        INSTALL_FAILED_VERSION_DOWNGRADE     = 'The headset has a newer version of this app. Uninstall it first to go back to this one'
        INSTALL_FAILED_UPDATE_INCOMPATIBLE   = 'The app on the headset is signed by another publisher. Uninstall it first (its saved data is lost)'
        INSTALL_FAILED_INSUFFICIENT_STORAGE  = 'Not enough free space on the headset'
        INSTALL_FAILED_OLDER_SDK             = 'This app needs a newer Android version than the one of the headset'
        INSTALL_FAILED_NO_MATCHING_ABIS      = 'This app is not made for this headset (wrong processor type)'
        INSTALL_FAILED_MISSING_SPLIT         = 'A part of this app is missing (split APK files)'
        INSTALL_FAILED_USER_RESTRICTED       = 'The headset refused the installation'
        INSTALL_PARSE_FAILED_NO_CERTIFICATES = 'This APK is not signed'
    }
    if ($code) {
        if ($texts.ContainsKey($code)) { return ('{0} ({1})' -f $texts[$code], $code) }
        return "APK install failed ($code)"
    }
    $line = @(([string]$Output) -split "\r?\n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
    if ($line) { return ('APK install failed: ' + $line.Trim()) }
    return 'APK install failed'
}


function Invoke-InstallAdb {
    <#
    .SYNOPSIS
    Runs adb for one device, bounded in time: @{ Ok; Output }. -OnStart gets the adb process id (for the
    cancel button), -OnWait is called about every 2 s while it runs.
    .EXAMPLE
    Invoke-InstallAdb -Adb $global:adbPath -DeviceId '10.0.0.5:5555' -Arguments 'shell getprop ro.product.model'
    #>
    param(
        [Parameter(Mandatory)][string]$Adb,
        [Parameter(Mandatory)][string]$DeviceId,
        [Parameter(Mandatory)][string]$Arguments,
        [int]$TimeoutSec = 60,
        [scriptblock]$OnStart = $null,
        [scriptblock]$OnWait = $null
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName               = $Adb
    $psi.Arguments              = "-s `"$DeviceId`" $Arguments"
    $psi.UseShellExecute        = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.CreateNoWindow         = $true
    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    $proc.Start() | Out-Null
    if ($OnStart) { & $OnStart $proc.Id | Out-Null }
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not $proc.WaitForExit(2000)) {
        if ($watch.Elapsed.TotalSeconds -ge $TimeoutSec) {
            try { $proc.Kill() } catch { }
            return @{ Ok = $false; Output = "adb did not answer within $TimeoutSec s" }
        }
        if ($OnWait) { & $OnWait | Out-Null }
    }
    $text = ($outTask.GetAwaiter().GetResult() + ' ' + $errTask.GetAwaiter().GetResult()).Trim()
    return @{ Ok = ($proc.ExitCode -eq 0); Output = $text }
}


function Get-InstalledPackageVersion {
    <#
    .SYNOPSIS
    @{ Installed; VersionName; VersionCode; LastUpdate } of one package on the headset.
    .EXAMPLE
    Get-InstalledPackageVersion -Adb $global:adbPath -DeviceId $id -Package 'com.studio.game'
    #>
    param([Parameter(Mandatory)][string]$Adb, [Parameter(Mandatory)][string]$DeviceId, [Parameter(Mandatory)][string]$Package)
    $res = @{ Installed = $false; VersionName = ''; VersionCode = [int64]0; LastUpdate = '' }
    $r = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "shell pm path $Package"
    if ($r.Output -notmatch '(?m)^package:') {
        # "pm path" exits 1 with no text for an unknown package; any text is an adb failure.
        if (-not $r.Ok -and $r.Output) { throw "The headset does not answer over ADB: $($r.Output)" }
        return $res
    }
    $res.Installed = $true
    $d = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "shell dumpsys package $Package"
    if ($d.Output -match 'versionCode=(\d+)') { $res.VersionCode = [int64]$Matches[1] }
    if ($d.Output -match 'versionName=(\S+)') { $res.VersionName = $Matches[1] }
    if ($d.Output -match 'lastUpdateTime=(\S+ \S+)') { $res.LastUpdate = $Matches[1] }
    return $res
}


function Find-InstallDevice {
    <#
    .SYNOPSIS
    The adb id that reaches the headset again after its link dropped, or ''.
    .DESCRIPTION
    Plugging a USB cable in during a WiFi install cuts the WiFi link: the same headset then answers under
    its USB id, or again under the WiFi one after a new "adb connect". The hardware serial identifies it,
    so another headset is never taken.
    .EXAMPLE
    Find-InstallDevice -Adb $global:adbPath -DeviceId '10.0.0.5:5555' -Serial '2G0YC1ZF8B0123'
    #>
    param(
        [Parameter(Mandatory)][string]$Adb,
        [Parameter(Mandatory)][string]$DeviceId,
        [string]$Serial = '',
        [int]$TimeoutSec = 30
    )
    if (-not $Serial) { return '' }
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        if ($DeviceId -match '^[\d.]+:\d+$') { Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "connect $DeviceId" -TimeoutSec 10 | Out-Null }
        $list = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments 'devices' -TimeoutSec 10
        foreach ($m in [regex]::Matches([string]$list.Output, '(?m)^(\S+)[ \t]+device[ \t]*\r?$')) {
            $id = $m.Groups[1].Value
            $sn = Invoke-InstallAdb -Adb $Adb -DeviceId $id -Arguments 'shell getprop ro.serialno' -TimeoutSec 10
            if ($sn.Ok -and $sn.Output -eq $Serial) { return $id }
        }
        if ($watch.Elapsed.TotalSeconds -ge $TimeoutSec) { return '' }
        Start-Sleep -Seconds 2
    }
}


function Start-InstalledCompanion {
    <#
    .SYNOPSIS
    Starts the background service of the VRHM Companion after its APK was installed: $true when it runs.
    .DESCRIPTION
    Android stops the app to replace it and does not start its service again, so the headset stopped
    reporting to VRHM. A broadcast starts it, without opening anything over the running game.
    .EXAMPLE
    Start-InstalledCompanion -Adb $global:adbPath -DeviceId $dev.DeviceId -Package 'com.vrheadsetmanager.companion'
    #>
    param([Parameter(Mandatory)][string]$Adb, [Parameter(Mandatory)][string]$DeviceId, [Parameter(Mandatory)][string]$Package)
    # Names of their own: Wait-CompanionServiceStarted, which runs these blocks, has its own $adb and $pkg.
    $coTarget = @{ Adb = $Adb; DeviceId = $DeviceId; TimeoutSec = 15 }
    $coPkg = $Package
    $start = { Invoke-InstallAdb @coTarget -Arguments "shell am broadcast -f 0x20 -a $coPkg.CMD -n $coPkg/.CmdReceiver --es cmd start" | Out-Null }
    $probe = { (Invoke-InstallAdb @coTarget -Arguments "shell dumpsys activity services $coPkg/.CompanionService").Output -match 'ServiceRecord' }
    & $start
    return [bool](Wait-CompanionServiceStarted -Probe $probe -Start $start).Ok
}


function Invoke-AppInstall {
    <#
    .SYNOPSIS
    Installs one app on one headset: APK, then its game data. Reports through -OnProgress.
    .DESCRIPTION
    -OnProgress receives a hashtable { step; ... } for each change:
      preparing | confirm | apk_installing | obb_push | done | error
    'confirm' (the app is already installed and -Overwrite is absent) ends the run with nothing changed:
    package, installedVersion, newVersion, older ($true = the headset has a newer build, which Android
    never replaces). 'done' may carry a warning. Returns the last hashtable. Never throws.
    When the link drops (a USB cable plugged in during a WiFi install), the headset is looked for again and
    the step goes on over the link that answers.
    -CompanionPackage is the package of the VRHM Companion: its service is started again after its install.
    .EXAMPLE
    Invoke-AppInstall -Adb $global:adbPath -DeviceId $dev.DeviceId -Files (Get-LocalInstallFiles -Path 'D:\Apps\MyGame') -OnProgress { param($p) Write-Host $p.step }
    #>
    param(
        [Parameter(Mandatory)][string]$Adb,
        [Parameter(Mandatory)][string]$DeviceId,
        [Parameter(Mandatory)][object[]]$Files,
        [switch]$Overwrite,
        [string]$CompanionPackage = '',
        [scriptblock]$OnProgress = $null
    )
    $report = { param($h) if ($OnProgress) { & $OnProgress $h | Out-Null } }
    try {
        $start = [datetime]::UtcNow
        & $report @{ step = 'preparing' }
        $apkFiles = @($Files | Where-Object { $_.Rel -match '\.apk$' })
        if ($apkFiles.Count -eq 0) { throw 'No APK file found' }
        foreach ($f in $apkFiles) { if (-not $f.Local) { Join-UploadedInstallFile -File $f } }
        $set = Select-InstallApkSet -Files $apkFiles
        if ($set.Error) { throw $set.Error }
        $pkg = $set.Package

        $cur = Get-InstalledPackageVersion -Adb $Adb -DeviceId $DeviceId -Package $pkg
        if ($cur.Installed -and -not $Overwrite) {
            $last = @{ step = 'confirm'; package = $pkg; installedVersion = $cur.VersionName; newVersion = $set.VersionName
                       older = [bool]($set.VersionCode -and $cur.VersionCode -gt $set.VersionCode) }
            & $report $last
            return $last
        }

        $serial = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments 'shell getprop ro.serialno'
        $serial = if ($serial.Ok) { [string]$serial.Output } else { '' }
        $obb = @(Select-InstallObbFiles -Files $Files -Package $pkg)
        foreach ($o in $obb) { if (-not $o.File.Local) { Join-UploadedInstallFile -File $o.File } }

        # 1. APK. The time limit follows the size (1 MB/s is a very bad WiFi), never below 15 minutes.
        $apkBytes = [int64](($set.Files | Measure-Object -Property Size -Sum).Sum)
        $st = @{ step = 'apk_installing'; package = $pkg; newVersion = $set.VersionName; sizeMB = [math]::Round($apkBytes / 1MB, 1) }
        & $report $st
        $names = @($set.Files | ForEach-Object { '"' + $_.Local + '"' }) -join ' '
        $verb = if ($set.Files.Count -gt 1) { 'install-multiple' } else { 'install' }
        for ($try = 1; ; $try++) {
            $r = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "$verb -r $names" -TimeoutSec ([math]::Max(900, [int]($apkBytes / 1MB))) `
                 -OnStart { param($id) $st.adbPid = $id; & $report $st }
            if ($r.Ok -and $r.Output -notmatch 'Failure|INSTALL_\w*FAILED') { break }
            # A refusal by Android is final. Without one the link dropped: the app may even be installed.
            $found = if ($try -eq 1 -and $r.Output -notmatch 'Failure|INSTALL_|did not answer within') { Find-InstallDevice -Adb $Adb -DeviceId $DeviceId -Serial $serial } else { '' }
            if (-not $found) { throw (ConvertTo-InstallErrorText -Output $r.Output) }
            $DeviceId = $found
            $now = Get-InstalledPackageVersion -Adb $Adb -DeviceId $DeviceId -Package $pkg
            if ($now.LastUpdate -and $now.LastUpdate -ne $cur.LastUpdate) { break }
        }

        # 2. Game data, file by file to its exact path. Pushing the folder itself put it one level too
        #    deep (obb/<pkg>/<pkg>) as soon as obb/<pkg> existed, and the game did not find it.
        $obbBytes = [int64]0; $obbSec = 0
        if ($obb.Count -gt 0) {
            $obbBytes = [int64](($obb | ForEach-Object { $_.File.Size } | Measure-Object -Sum).Sum)
            $obbStart = [datetime]::UtcNow
            $root = "/sdcard/Android/obb/$pkg"
            $dirs = @($obb | ForEach-Object { if ($_.Target.Contains('/')) { $root + '/' + $_.Target.Substring(0, $_.Target.LastIndexOf('/')) } else { $root } } | Sort-Object -Unique)
            foreach ($d in $dirs) {
                $r = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "shell `"mkdir -p '$d'`""
                if (-not $r.Ok) { throw "The app is installed, but its game data folder cannot be created: $($r.Output)" }
            }
            $sent = [int64]0; $n = 0
            foreach ($o in $obb) {
                $n++
                $remote = "$root/$($o.Target)"
                $st = @{ step = 'obb_push'; package = $pkg; file = $o.Target; fileIndex = $n; fileCount = $obb.Count
                         obbMB = [math]::Round($obbBytes / 1MB, 1); pct = $(if ($obbBytes) { [int](100 * $sent / $obbBytes) } else { 0 }) }
                for ($try = 1; ; $try++) {
                    $r = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "push `"$($o.File.Local)`" `"$remote`"" -TimeoutSec ([math]::Max(900, [int]($o.File.Size / 1MB))) `
                         -OnStart { param($id) $st.adbPid = $id; & $report $st } `
                         -OnWait {
                             # adb prints no progress to a pipe: the size reached on the headset gives it.
                             $sz = Invoke-InstallAdb -Adb $Adb -DeviceId $DeviceId -Arguments "shell `"stat -c %s '$remote'`"" -TimeoutSec 5
                             if ($sz.Ok -and $sz.Output -match '^\d+$' -and $obbBytes) {
                                 $st.pct = [math]::Min(99, [int](100 * ($sent + [math]::Min([int64]$sz.Output, $o.File.Size)) / $obbBytes))
                                 & $report $st
                             }
                         }
                    # Only a dropped link is worth a second copy (not a full storage), once per file.
                    if ($r.Ok -or $try -gt 1 -or $r.Output -notmatch 'offline|not found|no devices|closed|reset|\bEOF\b|protocol fault|broken pipe|failed to read copy response') { break }
                    $found = Find-InstallDevice -Adb $Adb -DeviceId $DeviceId -Serial $serial
                    if (-not $found) { break }
                    $DeviceId = $found
                }
                if (-not $r.Ok) { throw "The app is installed, but its game data was not copied ($($o.Target)): $($r.Output)" }
                $sent += $o.File.Size
            }
            $obbSec = [math]::Round(([datetime]::UtcNow - $obbStart).TotalSeconds, 1)
        }
        $warning = ''
        if ($pkg -eq $CompanionPackage -and -not (Start-InstalledCompanion -Adb $Adb -DeviceId $DeviceId -Package $pkg)) {
            $warning = 'The Companion did not start again: open it once on the headset.'
        }
        $last = @{ step = 'done'; pct = 100; warning = $warning; package = $pkg; newVersion = $set.VersionName
                   obbMB = [math]::Round($obbBytes / 1MB, 1); obbSec = $obbSec
                   bwMBs = $(if ($obbSec -gt 0) { [math]::Round($obbBytes / 1MB / $obbSec, 1) } else { 0 })
                   totalSec = [math]::Round(([datetime]::UtcNow - $start).TotalSeconds, 1) }
    } catch {
        $last = @{ step = 'error'; error = [string]$_.Exception.Message }
    }
    & $report $last
    return $last
}
