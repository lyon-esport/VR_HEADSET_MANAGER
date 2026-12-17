###############################################################
# voice_mixer_host.ps1
# *** NOT dot-sourced *** The process that mixes the conferences (see modules\voice_conference.ps1). Started hidden by
# Start-VoiceConferenceHost; a process of its own so that the garbage collections and the slow work of the web
# server or of VRMonitor never interrupt a voice. Ends when no conference is wanted, when the application stops
# (data\shutdown.flag) or when the media server is gone (it is also killed when main dies).
# ASCII only.
###############################################################
param(
    [Parameter(Mandatory = $true)][string]$ScriptPath,
    [Parameter(Mandatory = $true)][string]$ConfigFilePath,
    [string]$LogFolder,
    [string]$LogFile
)
$global:PSDefaultParameterValues['Write-Host:InformationAction'] = 'Ignore'
$global:ScriptPath     = $ScriptPath
$global:ConfigFilePath = $ConfigFilePath
if ($LogFolder) { $global:logFolder = $LogFolder }
if ($LogFile)   { $global:logFile = $LogFile }
$modPath = Join-Path $ScriptPath 'modules'
foreach ($mod in @('logging.ps1', 'config_files_loader.ps1', 'utils.ps1', 'wifi_store.ps1', 'network_scanner.ps1', 'adb_transport.ps1', 'adb_wifi_modes.ps1', 'database.ps1',
        'usb_manager.ps1', 'headsets_manager.ps1', 'companion_api.ps1', 'companion_probes.ps1', 'restream.ps1', 'scrcpy_launcher.ps1', 'voice_ptt.ps1', 'voice_conference.ps1')) {
    . (Join-Path $modPath $mod)
}
Get-Config -ConfigFilePath $ConfigFilePath | Out-Null
$transFile = Join-Path $modPath "translations\$($global:SelectedLanguage).psd1"
if (-not (Test-Path -LiteralPath $transFile)) { $transFile = Join-Path $modPath 'translations\en-US.psd1' }
$global:msg = Import-PowerShellDataFile -LiteralPath $transFile
Initialize-Database -Role Worker | Out-Null

$me = [System.Diagnostics.Process]::GetCurrentProcess()
$liveBase = @{ pid = [int]$PID; start = (Get-VoiceProcessStamp -Process $me) }
$claim = @{ Won = $false }
Invoke-DbTransaction -Script {
    if (Get-VoiceConferenceLive) { return }
    $claim.Won = $true
    Set-DbKeyValue -Key $script:VoiceConfLiveKey -Value @{ pid = $liveBase.pid; start = $liveBase.start; atMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); items = @() } -Depth 6
} | Out-Null
if (-not $claim.Won) { exit 0 }
$pidFile = Join-Path $ScriptPath 'data\voice_mixer.pid'     # read by reaper.ps1
Write-FileWithoutBom -Path $pidFile -Content ([string]$PID)

$shutdownFlag = Join-Path $ScriptPath 'data\shutdown.flag'
$mixers  = @{}      # conference key -> VrhmVoiceMixer
$members = @{}      # see Sync-VoiceConferenceHeadsets
$plan = @(); $lastWish = $null; $lastText = ''; $lastWrite = 0L; $planAt = 0L; $statsAt = 0L; $mtxSeen = 0L; $lastError = ''
$clock = [System.Diagnostics.Stopwatch]::StartNew()
try {
    Add-Type -TypeDefinition ([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'voice_mixer.cs'))) -Language CSharp
    Write-Log 'Voice: conference mixer ready' -Level INFO
    while (-not (Test-Path -LiteralPath $shutdownFlag)) {
        try {
            $t = $clock.ElapsedMilliseconds
            $wish = @((Get-VoiceConferenceWish).Keys | Sort-Object)
            if ($wish.Count -eq 0) { break }
            $wishText = $wish -join ','
            if ($wishText -ne $lastWish -or $t - $planAt -ge 2000) {
                $lastWish = $wishText; $planAt = $t
                $plan = @(Resolve-VoiceConferencePlan -Wish $wish -Groups @(Get-VoiceGroups) -Rows @(Resolve-VoiceTarget -Type all) -OffIds @(Get-VoiceOffHeadsetIds))
                $keys = @($plan | ForEach-Object { $_.Key })
                foreach ($k in @($mixers.Keys | Where-Object { $keys -notcontains $_ })) { $mixers[$k].Stop(); $mixers.Remove($k) }
                foreach ($c in $plan) {
                    if (-not $mixers.ContainsKey($c.Key)) {
                        $mixers[$c.Key] = New-Object VrhmVoiceMixer ([int]$global:mediamtxRtspPort), ($script:VoiceConfPathPrefix + $c.Key), ([int](Get-VoiceSetting -Name 'conference_max_speakers')), 20
                    }
                    $mixers[$c.Key].SetMembers([string[]]@($c.Rows | ForEach-Object { 'h' + $_.Id }), [string[]]@($c.Rows | ForEach-Object { Get-VoiceMicPath -HeadsetName ([string]$_.Name) }))
                }
            }
            $operators = (Get-VoiceStateData).operators
            foreach ($c in $plan) { $mixers[$c.Key].Paused = (Test-VoiceAnnouncement -Operators $operators -HeadsetIds @($c.Rows | ForEach-Object { [int]$_.Id })) }
            Sync-VoiceConferenceHeadsets -Plan $plan -Members $members

            $items = @()
            foreach ($c in $plan) {
                $s = $mixers[$c.Key].State() | ConvertFrom-Json
                if ($s.ops) { $mtxSeen = $t }
                $speaks = @($s.speaking)
                $items += @{ key = $c.Key; name = $c.Name; ready = [bool]$s.ops; paused = [bool]$s.paused
                    headsets = @($c.Rows | ForEach-Object { @{ id = [int]$_.Id; name = [string]$_.Name; state = [string]$members[[string]$_.Id].State; speaking = ($speaks -contains ('h' + $_.Id)) } }) }
                if ($t - $statsAt -ge 60000) { Write-Log ("Voice: conference {0}: {1}" -f $c.Key, ($mixers[$c.Key].State() -replace ',"headsets".*$', '}')) -Level DEBUG }
            }
            if ($t - $statsAt -ge 60000) { $statsAt = $t }
            $text = ConvertTo-Json -InputObject $items -Depth 5 -Compress
            if ($text -ne $lastText -or $t - $lastWrite -ge 5000) {
                Set-DbKeyValue -Key $script:VoiceConfLiveKey -Value @{ pid = $liveBase.pid; start = $liveBase.start; atMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); items = $items } -Depth 6
                $lastText = $text; $lastWrite = $t
            }
            if ($t - $mtxSeen -gt 60000) { Write-Log 'Voice: conference mixer ends, the media server does not answer' -Level WARNING; break }
            $lastError = ''
        } catch {
            if ($lastError -ne $_.Exception.Message) { $lastError = $_.Exception.Message; Write-Log ("Voice: conference mixer: {0} ({1})" -f $lastError, $_.InvocationInfo.PositionMessage.Split("`n")[0]) -Level WARNING }
            Start-Sleep -Milliseconds 500
        }
        Start-Sleep -Milliseconds 200
    }
} catch {
    Write-Log ("Voice: conference mixer failed: {0}" -f $_.Exception.Message) -Level ERROR
} finally {
    try { Sync-VoiceConferenceHeadsets -Plan @() -Members $members } catch { }
    foreach ($m in @($mixers.Values)) { try { $m.Stop() } catch { } }
    try { Remove-DbKeyValue -Key $script:VoiceConfLiveKey | Out-Null } catch { }
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    Write-Log 'Voice: conference mixer ended' -Level INFO
    Close-DbConnection
}
