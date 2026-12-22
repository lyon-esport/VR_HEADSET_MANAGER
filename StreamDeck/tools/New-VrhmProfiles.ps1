# Generates the template profiles bundled with the VRHM Stream Deck plugin, for a 15-key
# Stream Deck (5 columns x 3 rows, DeviceType 0, e.g. MK.2):
#   vrhm-main    : 4 headset columns (row 1 status, row 2 recording, row 3 timer) + navigation column
#                  (config gear, black, next page / hold = previous page)
#   vrhm-config  : config page (back, server, Talk groups, plugin reload)
#   vrhm-headset : config page of the selected headset
#   vrhm-apps    : favourite apps of the selected headset (14 slots + back)
#   vrhm-kiosks  : kiosk screens (14 slots + back)
#   vrhm-views   : capture profile of the selected headset (eyes + views)
#   vrhm-settings: settings of the selected headset (guardian, double tap, keep awake...)
#   vrhm-refresh : refresh rates the selected headset supports, current one green
#   vrhm-sound   : Talk keys of the selected headset (talk, announce, join, mute, advanced sound)
#   vrhm-groups  : one key per Talk group in its app colour, then ALL
#   vrhm-talk    : call page of a group or of all headsets (target, members, join, mute, talk, announce)
#   vrhm-levels  : voice / mic / sound levels of a group, of all or of one headset
# Format = the zipped "<UUID>.sdProfile/manifest.json" layout Stream Deck imports from a
# plugin (same as Elgato's own tutorial plugin). Keys are "column,row".
# Usage: powershell -NoProfile -File StreamDeck\tools\New-VrhmProfiles.ps1

param(
    [string]$PluginDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'vrhm-plugin\com.lyonesport.vrhm.sdPlugin'),
    [string]$DeviceModel = '20GBA9901'
)

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$P = 'com.lyonesport.vrhm'

function New-Key {
    param([string]$Uuid, [string]$Name, [hashtable]$Settings)
    [ordered]@{
        Name     = $Name
        Settings = $Settings
        State    = 0
        States   = @([ordered]@{ FFamily = ''; FSize = ''; FStyle = ''; FUnderline = ''; Image = ''; Title = ''; TitleAlignment = ''; TitleColor = ''; TitleShow = '' })
        UUID     = $Uuid
    }
}
function Cmd([string]$Command, [string]$Target = 'selected') {
    New-Key -Uuid "$P.command" -Name 'Headset command' -Settings @{ command = $Command; target = $Target }
}

function Save-Profile {
    param([string]$FileName, [string]$Name, [hashtable]$Keys, [string]$ProfileUuid)
    $manifest = [ordered]@{
        Actions               = $Keys
        DeviceModel           = $DeviceModel
        InstalledByPluginUUID = $P
        Name                  = $Name
        PreconfiguredName     = $Name
        Version               = '1.0'
    }
    $json = $manifest | ConvertTo-Json -Depth 10 -Compress
    $dir = Join-Path $PluginDir 'profiles'
    if (-not [System.IO.Directory]::Exists($dir)) { [void][System.IO.Directory]::CreateDirectory($dir) }
    $out = Join-Path $dir ($FileName + '.streamDeckProfile')
    if ([System.IO.File]::Exists($out)) { [System.IO.File]::Delete($out) }
    $zip = [System.IO.Compression.ZipFile]::Open($out, 'Create')
    try {
        $entry = $zip.CreateEntry("$ProfileUuid.sdProfile/manifest.json")
        $w = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
        $w.Write($json); $w.Dispose()
    } finally { $zip.Dispose() }
    Write-Host "Wrote $out"
}

function NavKey([string]$Key, [string]$To = '') {
    $s = @{ key = $Key }
    if ($To) { $s.to = $To }
    New-Key -Uuid "$P.nav" -Name 'Navigation' -Settings $s
}

# --- main page: 4 headset columns (page:N follows the page shown) + navigation column ------------
$main = @{}
for ($c = 0; $c -lt 4; $c++) {
    $slot = "page:$($c + 1)"
    $main["$c,0"] = New-Key -Uuid "$P.headset" -Name 'Headset status' -Settings @{ target = $slot; onPress = 'config' }
    $main["$c,1"] = New-Key -Uuid "$P.command" -Name 'Headset command' -Settings @{ command = 'record'; target = $slot }
    $main["$c,2"] = New-Key -Uuid "$P.timer"   -Name 'Headset timer'   -Settings @{ target = $slot }
}
$main['4,0'] = NavKey 'config'
$main['4,1'] = NavKey 'blank'
$main['4,2'] = NavKey 'page'
Save-Profile -FileName 'vrhm-main' -Name 'VRHM Main' -Keys $main -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1001'

# --- config page (gear of the main page) ---------------------------------------------------------
$cfg = @{
    '0,0' = NavKey 'back' 'main'
    '1,0' = NavKey 'server'
    '2,0' = NavKey 'talk'
    '4,0' = NavKey 'plugin'
}
Save-Profile -FileName 'vrhm-config' -Name 'VRHM Config' -Keys $cfg -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A100B'

# --- headset page --------------------------------------------------------------------------
$hs = @{
    '0,0' = Cmd 'home'
    '1,0' = Cmd 'info'
    '2,0' = Cmd 'resetui'
    '3,0' = Cmd 'apps'
    '4,0' = Cmd 'closeapp'
    '0,1' = Cmd 'sound'
    '1,1' = New-Key -Uuid "$P.ptt" -Name 'Push to talk' -Settings @{ targetType = 'selected'; mode = 'default' }
    '2,1' = Cmd 'brightdown'
    '3,1' = Cmd 'brightup'
    '4,1' = Cmd 'capture'
    '0,2' = Cmd 'settings'
    '1,2' = Cmd 'size'
    '2,2' = Cmd 'kiosks'
    '3,2' = Cmd 'reboot'
    '4,2' = Cmd 'shutdown'
}
Save-Profile -FileName 'vrhm-headset' -Name 'VRHM Headset' -Keys $hs -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1002'

# --- slot pages ----------------------------------------------------------------------------
foreach ($pg in @(
        @{ File = 'vrhm-apps';   Name = 'VRHM Apps';   Uuid = "$P.app";   Label = 'Favourite app slot'; Id = '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1003' },
        @{ File = 'vrhm-kiosks'; Name = 'VRHM Kiosks'; Uuid = "$P.kiosk"; Label = 'Kiosk slot';         Id = '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1004' })) {
    $keys = @{ '0,0' = Cmd 'headsetpage' }
    $i = 1
    for ($r = 0; $r -lt 3; $r++) {
        for ($c = 0; $c -lt 5; $c++) {
            if ($r -eq 0 -and $c -eq 0) { continue }
            $keys["$c,$r"] = New-Key -Uuid $pg.Uuid -Name $pg.Label -Settings @{ index = $i }
            $i++
        }
    }
    Save-Profile -FileName $pg.File -Name $pg.Name -Keys $keys -ProfileUuid $pg.Id
}

# --- screen profile page: row 1 back + eye L / R / merged, rows 2-3 view slots 1..10 ---------
function ViewKey([hashtable]$Settings) { New-Key -Uuid "$P.view" -Name 'Screen profile slot' -Settings $Settings }
$views = @{
    '0,0' = Cmd 'headsetpage'
    '1,0' = ViewKey @{ kind = 'eye'; eye = 'L' }
    '2,0' = ViewKey @{ kind = 'eye'; eye = 'R' }
    '3,0' = ViewKey @{ kind = 'eye'; eye = 'M' }
}
# top row = eyes only; views fill rows 2 and 3 (slots 1..10)
$i = 1
for ($r = 1; $r -lt 3; $r++) {
    for ($c = 0; $c -lt 5; $c++) {
        $views["$c,$r"] = ViewKey @{ kind = 'view'; index = $i }
        $i++
    }
}
Save-Profile -FileName 'vrhm-views' -Name 'VRHM Capture Profile' -Keys $views -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1005'

# --- settings page: back + one key per headset setting ---------------------------------------
function SetKey([string]$Key) { New-Key -Uuid "$P.setting" -Name 'Headset setting' -Settings @{ key = $Key } }
$set = @{
    '0,0' = Cmd 'headsetpage'
    '1,0' = SetKey 'guardian'
    '2,0' = SetKey 'guardianSetup'
    '3,0' = SetKey 'doubleTap'
    '4,0' = SetKey 'wideMotion'
    '0,1' = SetKey 'keepAwake'
    '1,1' = SetKey 'sharpening'
    '2,1' = SetKey 'refreshRate'
    '3,1' = SetKey 'updates'
    '4,1' = SetKey 'reapply'
    '0,2' = SetKey 'reload'
}
Save-Profile -FileName 'vrhm-settings' -Name 'VRHM Settings' -Keys $set -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1006'

# --- refresh rate page: opened by REFRESH on the settings page --------------------------------
# One key per rate the headset supports (slot 1..9, in the headset's order), the current one green;
# a press sets it. A slot past the supported list draws an empty key. Bottom row left empty.
$rate = @{ '0,0' = SetKey 'back' }
$slot = 1
for ($r = 0; $r -lt 2; $r++) {
    for ($c = 0; $c -lt 5; $c++) {
        if ($r -eq 0 -and $c -eq 0) { continue }
        $rate["$c,$r"] = New-Key -Uuid "$P.setting" -Name 'Headset setting' -Settings @{ key = 'rate'; slot = $slot }
        $slot++
    }
}
Save-Profile -FileName 'vrhm-refresh' -Name 'VRHM Refresh rate' -Keys $rate -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A100A'

# --- Talk pages: every key is a command to the Talk page of this computer -----------------------
# vrhm-groups: one key per Talk group (slot 1..14, app order and colour), ALL right after the last group.
# vrhm-talk  : call page of a group or of all: target, its headsets (view only), JOIN, MUTE, TALK, ANNOUNCE.
# vrhm-sound : the same for the selected headset (SOUND on the headset page).
# vrhm-levels: voice / mic / sound rows (- value +) of the group, all or the headset.
# Join / Mute / Talk / Announce sit on the BOTTOM row: a finger slipping off a held key goes off the
# deck, not onto another key.
function SoundKey([string]$Key, [int]$Slot = 0, [string]$Kind = '') {
    $s = @{ key = $Key }
    if ($Slot -gt 0) { $s.slot = $Slot }
    if ($Kind) { $s.kind = $Kind }
    New-Key -Uuid "$P.sound" -Name 'Sound manager' -Settings $s
}
function TalkKey([string]$Type, [bool]$Announce) { New-Key -Uuid "$P.ptt" -Name 'Push to talk' -Settings @{ targetType = $Type; announce = $Announce; mode = 'hold' } }

$grp = @{ '0,0' = NavKey 'back' 'config' }
$slot = 1
foreach ($r in 0..2) { foreach ($c in 0..4) {
    if ($r -eq 0 -and $c -eq 0) { continue }
    $grp["$c,$r"] = SoundKey 'group' $slot
    $slot++
} }
Save-Profile -FileName 'vrhm-groups' -Name 'VRHM Groups' -Keys $grp -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1008'

$tlk = @{
    '0,0' = NavKey 'back' 'groups'
    '1,0' = SoundKey 'target'
    '4,0' = SoundKey 'levels'
    '0,2' = SoundKey 'join'
    '1,2' = SoundKey 'mute'
    '2,2' = TalkKey 'current' $false
    '3,2' = TalkKey 'current' $true
}
foreach ($c in 0..4) { $tlk["$c,1"] = SoundKey 'member' ($c + 1) }
Save-Profile -FileName 'vrhm-talk' -Name 'VRHM Talk' -Keys $tlk -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1009'

$snd = @{
    '0,0' = Cmd 'headsetpage'
    '1,0' = SoundKey 'target'
    '4,0' = SoundKey 'levels'
    '0,2' = TalkKey 'selected' $false
    '1,2' = TalkKey 'selected' $true
    '2,2' = SoundKey 'join'
    '3,2' = SoundKey 'mute'
}
Save-Profile -FileName 'vrhm-sound' -Name 'VRHM Sound' -Keys $snd -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A1007'

$lvl = @{ '0,0' = NavKey 'back' 'levels' }
$r = 0
foreach ($kind in @('voice', 'mic', 'sound')) {
    $lvl["1,$r"] = SoundKey 'levelDown' 0 $kind
    $lvl["2,$r"] = SoundKey 'levelValue' 0 $kind
    $lvl["3,$r"] = SoundKey 'levelUp' 0 $kind
    $r++
}
Save-Profile -FileName 'vrhm-levels' -Name 'VRHM Levels' -Keys $lvl -ProfileUuid '6F1C2A10-7D3B-4C55-9A61-0E2B5F7A100C'
