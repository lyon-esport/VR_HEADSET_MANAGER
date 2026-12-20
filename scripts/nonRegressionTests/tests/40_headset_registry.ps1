#Requires -Version 5.1
<#
.SYNOPSIS
    Section 40 - headset registry CRUD through the web API, plus direct unit
    tests of the scrcpy profile helpers.

.DESCRIPTION
    Dot-sourced by scripts\Invoke-NonRegressionTests.ps1 inside a section
    context.

    Needs no hardware. The synthetic headsets used here live on 192.0.2.x
    (TEST-NET-1, RFC 5737 - reserved for documentation and guaranteed never to
    be routable), so nothing here can accidentally reach a real device.

    The CRUD tests assert against known_headsets.csv rather than against the
    API's own echo, because several of the underlying functions return nothing
    at all on success - Add-Headset, Update-HeadsetField, Remove-Headset and
    Save-Headsets are all void. The file is the only source of truth.

    ASCII only (CLAUDE.md rule 1).
#>

$target = $global:TestRun.TargetRoot
$paths  = Get-SandboxPaths -TargetRoot $target

$nrtName  = 'NRT_Registry'
$nrtName2 = 'NRT_Registry_Two'
$nrtIp    = '192.0.2.10'
$nrtIp2   = '192.0.2.11'

function Get-NrtHeadsetRow {
    param([Parameter(Mandatory = $true)][string]$Name)
    $rows = @(Get-SandboxHeadsets -TargetRoot $target)
    return ($rows | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
}

function Get-NrtHeadsetRows {
    # Registry rows straight from the database, in display order and with the
    # legacy column names, so every assertion below reads unchanged.
    #
    # NOTE: the array is UNROLLED on the way out, so a single row arrives at the
    # caller as a bare PSCustomObject whose .Count is $null (not 1). Every caller that
    # ASSIGNS the result must wrap it in @() - see the call sites below. Do not "fix"
    # that here with a leading comma: this function is also used in a pipeline, and
    # ,@(...) would emit the inner array as a single object instead of enumerating it.
    return @(Get-SandboxHeadsets -TargetRoot $target)
}

Invoke-RegressionTest -Name 'App is running' -Test {
    Assert-True (Confirm-SandboxApp -TargetRoot $target) 'the sandbox app is not running'
}

# ---------------------------------------------------------------------------
# Create
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Add a headset by IP' -Test {
    # Clean slate in case a previous run died mid-section.
    foreach ($stale in @($nrtName, $nrtName2)) {
        if (Get-NrtHeadsetRow -Name $stale) {
            Invoke-VrmApi -Path '/api/removeheadset' -Method POST -Body @{ name = $stale } | Out-Null
        }
    }

    $r = Invoke-VrmApi -Path '/api/addheadset' -Method POST -Body @{
        name = $nrtName; ip = $nrtIp; model = 'Quest 3'; serialNumber = 'NRTSERIAL001'
    }
    # This endpoint returns logical failures as HTTP 200 with ok:false.
    Assert-VrmOk -Result $r -Label 'add headset'

    $row = Get-NrtHeadsetRow -Name $nrtName
    Assert-NotNull $row ("row for {0} in known_headsets.csv" -f $nrtName)
    Add-TestEvidence ("row: ID={0} IP={1} Model={2} Profile={3}" -f $row.ID, $row.IPAddress, $row.Model, $row.ScrcpyProfile)
    Assert-Equal $nrtIp $row.IPAddress 'stored IP'
    Assert-Equal 'Quest 3' $row.Model 'stored model'
    # Default view comes from the model's starred view in scrcpy.parameters (config.json;
    # "square" is starred for every shipped model template), FPS/bandwidth from
    # scrcpy.defaultFps / scrcpy.defaultBitrateMbps (config.json).
    Assert-Equal 'square-R-N-30-8' $row.ScrcpyProfile 'default Scrcpy profile'
}

Invoke-RegressionTest -Name 'New headset gets its default side files' -Test {
    $safe = ConvertTo-VrmSafeName $nrtName

    # Favourites are database rows now, seeded from
    # templates\data\default_favorite_apps.csv rather than copied to a
    # per-headset CSV. Asserted through the API that reads them, which is the
    # contract the app_launcher UI actually depends on.
    $fav = Invoke-VrmApi -Path ('/api/favoriteapps?name=' + $safe)
    Assert-Equal 200 $fav.StatusCode 'GET /api/favoriteapps'
    $favRows = @($fav.Json)
    Add-TestEvidence ("seeded favourites: {0}" -f $favRows.Count)
    Assert-True ($favRows.Count -gt 0) 'a new headset is seeded with the default favourites'

    foreach ($kind in @('monitoring', 'video', 'timer')) {
        $page = Join-Path $paths.GeneratedFolder ("{0}[{1}].html" -f $safe, $kind)
        Add-TestEvidence ("generated: {0}" -f (Split-Path -Leaf $page))
        Assert-FileExists $page ("generated {0} page" -f $kind)
    }
}

Invoke-RegressionTest -Name 'CSV keeps its documented column set' -Test {
    # By NAME, not index: the on-disk column order follows the first object's
    # property order and differs from the empty-file header literal in
    # headsets_manager.ps1.
    $rows = @(Get-NrtHeadsetRows)
    Assert-True ($rows.Count -gt 0) 'no rows to inspect'
    $columns = $rows[0].PSObject.Properties.Name
    Add-TestEvidence ("columns: {0}" -f ($columns -join ', '))

    foreach ($expected in @('ID', 'Name', 'IPAddress', 'scrcpy_AutoRestart', 'Record', 'ScrcpyProfile', 'Model', 'SerialNumber')) {
        Assert-Contains $columns $expected 'known_headsets.csv columns'
    }
}

Invoke-RegressionTest -Name 'Duplicate IP is rejected without corrupting the CSV' -Test {
    $before = @(Get-NrtHeadsetRows)

    $r = Invoke-VrmApi -Path '/api/addheadset' -Method POST -Body @{
        name = 'NRT_Duplicate'; ip = $nrtIp; model = 'Quest 3'; serialNumber = 'NRTSERIAL002'
    }
    Add-TestEvidence ("response: HTTP {0} {1}" -f $r.StatusCode, (Get-VrmApiExcerpt $r.Raw 120))

    $after = @(Get-NrtHeadsetRows)
    Add-TestEvidence ("rows before={0} after={1}" -f $before.Count, $after.Count)

    # Add-Headset early-returns on a duplicate IP, so the row count must not grow.
    Assert-Equal $before.Count $after.Count 'row count after duplicate-IP add'

    # And whatever the policy, the file must remain well formed with contiguous IDs.
    $ids = @($after | ForEach-Object { [int]$_.ID } | Sort-Object)
    for ($i = 0; $i -lt $ids.Count; $i++) {
        Assert-Equal ($i + 1) $ids[$i] 'IDs must stay contiguous from 1'
    }
}

# ---------------------------------------------------------------------------
# Update
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Toggle recording flag' -Test {
    foreach ($value in @($true, $false)) {
        $r = Invoke-VrmApi -Path '/api/recording' -Method POST -Body @{ name = $nrtName; value = $value }
        Assert-True $r.Ok ('POST /api/recording returned HTTP ' + $r.StatusCode)

        if ($r.Json -and $r.Json.PSObject.Properties.Name -contains 'storageLow' -and $r.Json.storageLow) {
            Skip-Test ('recording refused - record drive low on space (free {0} GB)' -f $r.Json.freeGB)
        }

        $row = Get-NrtHeadsetRow -Name $nrtName
        $expected = 'False'
        if ($value) { $expected = 'True' }
        Add-TestEvidence ("set {0} -> CSV Record={1}" -f $value, $row.Record)
        Assert-Equal $expected $row.Record 'Record column'
    }
}

Invoke-RegressionTest -Name 'Toggle scrcpy auto-restart flag' -Test {
    foreach ($value in @($false, $true)) {
        $r = Invoke-VrmApi -Path '/api/autorestart' -Method POST -Body @{ name = $nrtName; value = $value }
        Assert-VrmOk -Result $r -Label 'set autorestart'

        $row = Get-NrtHeadsetRow -Name $nrtName
        $expected = 'False'
        if ($value) { $expected = 'True' }
        Add-TestEvidence ("set {0} -> CSV scrcpy_AutoRestart={1}" -f $value, $row.scrcpy_AutoRestart)
        Assert-Equal $expected $row.scrcpy_AutoRestart 'scrcpy_AutoRestart column'
    }
}

Invoke-RegressionTest -Name 'Update IP address, rejecting malformed input' -Test {
    foreach ($bad in @('not-an-ip', '999.1.1.1', '')) {
        $r = Invoke-VrmApi -Path '/api/updateip' -Method POST -Body @{ name = $nrtName; ip = $bad }
        $row = Get-NrtHeadsetRow -Name $nrtName
        Add-TestEvidence ("rejected '{0}' -> HTTP {1}, CSV still {2}" -f $bad, $r.StatusCode, $row.IPAddress)
        Assert-Equal $nrtIp $row.IPAddress ("IP must be unchanged after submitting '{0}'" -f $bad)
    }

    $r = Invoke-VrmApi -Path '/api/updateip' -Method POST -Body @{ name = $nrtName; ip = $nrtIp2 }
    Assert-VrmOk -Result $r -Label 'update IP to a valid address'
    Assert-Equal $nrtIp2 (Get-NrtHeadsetRow -Name $nrtName).IPAddress 'updated IP'

    # Put it back so later tests see the original address.
    Invoke-VrmApi -Path '/api/updateip' -Method POST -Body @{ name = $nrtName; ip = $nrtIp } | Out-Null
    Assert-Equal $nrtIp (Get-NrtHeadsetRow -Name $nrtName).IPAddress 'restored IP'
}

Invoke-RegressionTest -Name 'Update scrcpy profile, rejecting malformed input' -Test {
    $valid = 'square-L-D-45-15'
    $r = Invoke-VrmApi -Path '/api/updateprofile' -Method POST -Body @{ name = $nrtName; profile = $valid }
    Assert-VrmOk -Result $r -Label 'set a valid profile'
    Assert-Equal $valid (Get-NrtHeadsetRow -Name $nrtName).ScrcpyProfile 'stored profile'

    foreach ($bad in @('nonsense', 'square-X-D-45-15', 'square-L-D-abc-15', 'square-L-D-45')) {
        $r = Invoke-VrmApi -Path '/api/updateprofile' -Method POST -Body @{ name = $nrtName; profile = $bad }
        $stored = (Get-NrtHeadsetRow -Name $nrtName).ScrcpyProfile
        Add-TestEvidence ("rejected '{0}' -> HTTP {1}, CSV still '{2}'" -f $bad, $r.StatusCode, $stored)
        Assert-Equal $valid $stored ("profile must be unchanged after submitting '{0}'" -f $bad)
    }
}

Invoke-RegressionTest -Name 'Legacy 4-part profile is normalised, not rejected' -Test {
    $r = Invoke-VrmApi -Path '/api/updateprofile' -Method POST -Body @{ name = $nrtName; profile = 'R-N-45-20' }
    Assert-VrmOk -Result $r -Label 'set a legacy 4-part profile'

    $stored = (Get-NrtHeadsetRow -Name $nrtName).ScrcpyProfile
    Add-TestEvidence ("legacy 'R-N-45-20' stored as '{0}'" -f $stored)
    Assert-Match $stored '^[\w]+-[LRM]-[DN]-\d+-\d+$' 'normalised profile shape'
}

Invoke-RegressionTest -Name 'Rename moves the generated pages, and apps follow without any file work' -Test {
    $oldSafe = ConvertTo-VrmSafeName $nrtName
    $newName = 'NRT_Renamed'
    $newSafe = ConvertTo-VrmSafeName $newName

    $r = Invoke-VrmApi -Path '/api/renameheadset' -Method POST -Body @{ name = $nrtName; newname = $newName }
    Assert-VrmOk -Result $r -Label 'rename headset'

    Assert-NotNull (Get-NrtHeadsetRow -Name $newName) 'renamed row'
    Assert-True ($null -eq (Get-NrtHeadsetRow -Name $nrtName)) 'the old name must be gone from the CSV'

    foreach ($kind in @('monitoring', 'video')) {
        $oldPage = Join-Path $paths.GeneratedFolder ("{0}[{1}].html" -f $oldSafe, $kind)
        $newPage = Join-Path $paths.GeneratedFolder ("{0}[{1}].html" -f $newSafe, $kind)
        Add-TestEvidence ("{0}: old gone={1}, new present={2}" -f $kind, (-not (Test-Path -LiteralPath $oldPage)), (Test-Path -LiteralPath $newPage))
        Assert-FileMissing $oldPage ("stale {0} page for the old name" -f $kind)
        Assert-FileExists  $newPage ("{0} page for the new name" -f $kind)
    }

    # Favourites used to live in data\<Name>_favorite_apps.csv, so a rename had
    # to rename the file. They hang off the permanent headset id now, so the
    # rename is invisible to them and there is no file to move. What matters is
    # that they are still reachable under the NEW name.
    $fav = Invoke-VrmApi -Path ('/api/favoriteapps?name=' + $newSafe)
    Assert-Equal 200 $fav.StatusCode 'GET /api/favoriteapps after rename'
    $favRows = @($fav.Json)
    Add-TestEvidence ("favourites under the new name: {0}" -f $favRows.Count)
    Assert-True ($favRows.Count -gt 0) 'favourites followed the rename'

    foreach ($stale in @(($oldSafe + '_favorite_apps.csv'), ($oldSafe + '_installed_apps.csv'))) {
        Assert-FileMissing (Join-Path $paths.DataFolder $stale) ("no per-headset app CSV is written any more: {0}" -f $stale)
    }

    # Rename back so the rest of the section uses one stable name.
    Invoke-VrmApi -Path '/api/renameheadset' -Method POST -Body @{ name = $newName; newname = $nrtName } | Out-Null
    Assert-NotNull (Get-NrtHeadsetRow -Name $nrtName) 'renamed back'
}

Invoke-RegressionTest -Name 'Reordering changes display order but NOT the IDs' -Test {
    # Inverted deliberately. This test used to be called "Reordering rewrites the
    # IDs" and asserted that IDs are resequenced by row position. That is exactly
    # what ADR-0016 (and ADR-0010 before it) forbids:
    #
    #   "ID is already a permanent identity that is never resequenced by row
    #    position"   - docs\adr\0016-id-keyed-live-status-file.md
    #   "ID is a permanent identity, never a position"
    #                - modules\headsets_manager.ps1, Save-Headsets
    #
    # The ID is the join key for live status, installed apps and favourites, so
    # renumbering it on a drag-and-drop would silently reattach one headset's data
    # to another. The registry is what carries display order; the ID must survive it.
    $r = Invoke-VrmApi -Path '/api/addheadset' -Method POST -Body @{
        name = $nrtName2; ip = $nrtIp2; model = 'Quest 2'; serialNumber = 'NRTSERIAL003'
    }
    Assert-VrmOk -Result $r -Label 'add the second headset'

    $idBefore = @{}
    foreach ($row in (Get-NrtHeadsetRows)) { $idBefore[$row.Name] = [int]$row.ID }
    Add-TestEvidence ("ids before: {0}" -f (($idBefore.GetEnumerator() | ForEach-Object { "{0}={1}" -f $_.Key, $_.Value }) -join ', '))

    $r = Invoke-VrmApi -Path '/api/reorderheadsets' -Method POST -Body @{ order = @($nrtName2, $nrtName) }
    Assert-VrmOk -Result $r -Label 'reorder headsets'

    # Display order = the order the registry returns, NOT an ID sort.
    $rows = @(Get-NrtHeadsetRows)
    Add-TestEvidence ("order now: {0}" -f (($rows | ForEach-Object { "{0}={1}" -f $_.ID, $_.Name }) -join ', '))

    $ours = @($rows | Where-Object { $_.Name -eq $nrtName -or $_.Name -eq $nrtName2 })
    Assert-Equal $nrtName2 $ours[0].Name 'reordered headset comes first in display order'
    Assert-Equal $nrtName  $ours[1].Name 'other headset comes second in display order'

    foreach ($row in $rows) {
        if ($idBefore.ContainsKey($row.Name)) {
            Assert-Equal $idBefore[$row.Name] ([int]$row.ID) ("ID of '{0}' is unchanged by the reorder" -f $row.Name)
        }
    }
}

# ---------------------------------------------------------------------------
# Delete
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Remove cleans up every side file' -Test {
    $safe = ConvertTo-VrmSafeName $nrtName2

    $r = Invoke-VrmApi -Path '/api/removeheadset' -Method POST -Body @{ name = $nrtName2 }
    Assert-VrmOk -Result $r -Label 'remove headset'

    Assert-True ($null -eq (Get-NrtHeadsetRow -Name $nrtName2)) 'row must be gone from the CSV'

    # Remove-Headset promises six separate deletions; check the ones that exist.
    foreach ($kind in @('monitoring', 'video', 'timer')) {
        Assert-FileMissing (Join-Path $paths.GeneratedFolder ("{0}[{1}].html" -f $safe, $kind)) ("generated {0} page" -f $kind)
    }
    # These two files are never created any more, so their absence proves
    # nothing about the removal. The real assertion is that the headset's app
    # rows went with it, which ON DELETE CASCADE handles: ask the API for
    # favourites under the deleted name and expect nothing back.
    Assert-FileMissing (Join-Path $paths.DataFolder ($safe + '_favorite_apps.csv'))  'no favorites CSV is written any more'
    Assert-FileMissing (Join-Path $paths.DataFolder ($safe + '_installed_apps.csv')) 'no installed apps CSV is written any more'

    $fav = Invoke-VrmApi -Path ('/api/favoriteapps?name=' + $safe)
    $favRows = @($fav.Json)
    Add-TestEvidence ("favourites after removal: {0}" -f $favRows.Count)
    Assert-Equal 0 $favRows.Count 'the removed headset''s favourites cascaded away'

    $ids = @(Get-NrtHeadsetRows | ForEach-Object { [int]$_.ID } | Sort-Object)
    Add-TestEvidence ("IDs after removal: {0}" -f ($ids -join ', '))
    for ($i = 0; $i -lt $ids.Count; $i++) {
        Assert-Equal ($i + 1) $ids[$i] 'IDs must be renumbered contiguously after a removal'
    }
}

Invoke-RegressionTest -Name 'Tear down the section test headset' -Test {
    Invoke-VrmApi -Path '/api/removeheadset' -Method POST -Body @{ name = $nrtName } | Out-Null
    Assert-True ($null -eq (Get-NrtHeadsetRow -Name $nrtName)) 'test headset removed'
}

# ---------------------------------------------------------------------------
# Profile helpers - direct module calls, no endpoint exists for these
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Profile strings round-trip through parse and rebuild' -Test {
    $cases = @('max-R-N-60-10', 'max-R-D-60-10', 'square_IPD_Mid-L-N-45-15', 'portrait-R-N-45-20', 'fullscreen-L-D-30-8')

    $results = Invoke-InTargetModules -TargetRoot $target -Body {
        $out = @()
        foreach ($case in @('max-R-N-60-10', 'max-R-D-60-10', 'square_IPD_Mid-L-N-45-15', 'portrait-R-N-45-20', 'fullscreen-L-D-30-8')) {
            $p = ConvertFrom-ScrcpyProfile -Profile $case
            $rebuilt = $null
            if ($null -ne $p) {
                $rebuilt = ConvertTo-ScrcpyProfile -View $p.View -Eye $p.Eye -AudioDup $p.AudioDup -Fps $p.Fps -BitrateMbps $p.BitrateMbps
            }
            $out += [PSCustomObject]@{ Input = $case; Parsed = ($null -ne $p); Rebuilt = $rebuilt }
        }
        $out
    }

    foreach ($r in @($results)) {
        Add-TestEvidence ("{0} -> {1}" -f $r.Input, $r.Rebuilt)
        Assert-True $r.Parsed ("failed to parse profile '{0}'" -f $r.Input)
        Assert-Equal $r.Input $r.Rebuilt ("round-trip for '{0}'" -f $r.Input)
    }
    Assert-Equal $cases.Count @($results).Count 'every case was evaluated'
}

Invoke-RegressionTest -Name 'Malformed profiles parse to null, blank falls back' -Test {
    $results = Invoke-InTargetModules -TargetRoot $target -Body {
        $out = @()
        foreach ($case in @('nonsense', 'a-b-c-d-e-f', 'max-R-D-xx-10', 'max-R-D-60')) {
            $out += [PSCustomObject]@{ Input = $case; IsNull = ($null -eq (ConvertFrom-ScrcpyProfile -Profile $case)) }
        }
        $blank = ConvertFrom-ScrcpyProfile -Profile ''
        $legacy = ConvertFrom-ScrcpyProfile -Profile 'R-N-45-20'
        [PSCustomObject]@{
            Cases      = $out
            BlankView  = $(if ($null -ne $blank) { $blank.View } else { $null })
            LegacyView = $(if ($null -ne $legacy) { $legacy.View } else { $null })
        }
    }

    foreach ($c in @($results.Cases)) {
        Add-TestEvidence ("'{0}' -> null={1}" -f $c.Input, $c.IsNull)
        Assert-True $c.IsNull ("malformed profile '{0}' should parse to null" -f $c.Input)
    }
    Add-TestEvidence ("blank  -> view '{0}'" -f $results.BlankView)
    Add-TestEvidence ("legacy -> view '{0}'" -f $results.LegacyView)
    Assert-Equal 'portrait' $results.BlankView  'blank profile default view'
    Assert-Equal 'portrait' $results.LegacyView 'legacy 4-part profile default view'
}

Invoke-RegressionTest -Name 'scrcpy arguments honour view, eye and audio' -Test {
    $built = Invoke-InTargetModules -TargetRoot $target -Body {
        [PSCustomObject]@{
            RightNoAudio  = ConvertTo-ScrcpyArguments -headsetModel 'Quest 3' -scrcpyProfile 'max-R-N-60-10'
            LeftAudioDup  = ConvertTo-ScrcpyArguments -headsetModel 'Quest 3' -scrcpyProfile 'max-L-D-60-10'
            Fullscreen    = ConvertTo-ScrcpyArguments -headsetModel 'Quest 3' -scrcpyProfile 'fullscreen-R-N-45-20'
        }
    }

    Add-TestEvidence ("R/N : {0}" -f $built.RightNoAudio)
    Add-TestEvidence ("L/D : {0}" -f $built.LeftAudioDup)
    Add-TestEvidence ("full: {0}" -f $built.Fullscreen)

    Assert-True ($built.RightNoAudio -like '*--max-fps=60*') 'fps must reach the command line'
    Assert-True ($built.RightNoAudio -like '*-b 10M*')       'bitrate must reach the command line'
    Assert-True ($built.RightNoAudio -like '*--no-audio*')   'N must produce --no-audio'
    Assert-True ($built.RightNoAudio -notlike '*--audio-dup*') 'N must not produce --audio-dup'

    Assert-True ($built.LeftAudioDup -like '*--audio-dup*')  'D must produce --audio-dup'
    Assert-True ($built.LeftAudioDup -notlike '*--no-audio*') 'D must not produce --no-audio'

    # Left and right eye must select different crops from the model template.
    Assert-True ($built.RightNoAudio -ne $built.LeftAudioDup) 'L and R must not build identical arguments'

    # fullscreen is defined as crop 0:0:0:0 / angle 0, both of which are skipped.
    Assert-True ($built.Fullscreen -notlike '*--crop*')  'fullscreen must not emit --crop'
    Assert-True ($built.Fullscreen -notlike '*--angle*') 'fullscreen must not emit --angle'

    # No input goes back to the headset (scrcpy.allow_control off by default), and scrcpy refuses
    # --stay-awake without control.
    Assert-True ($built.RightNoAudio -like '*--no-control*')     'a capture must start with --no-control'
    Assert-True ($built.RightNoAudio -notlike '*--stay-awake*')  '--stay-awake must not be passed with --no-control'
}

# ---------------------------------------------------------------------------
# Eye merge (eye M, ADR-0025) - direct module calls on the shipped Quest 3
# calibration, no hardware: the merge itself runs on a synthetic ffmpeg frame.
# ---------------------------------------------------------------------------

Invoke-RegressionTest -Name 'Eye merge: M profile builds a full-frame capture, falls back to the right eye' -Test {
    $built = Invoke-InTargetModules -TargetRoot $target -Body {
        $global:CaptureMode = 'StreamOnly'
        $supported = Test-EyeMergeSupported -Model 'Quest 3'
        $merged    = ConvertTo-ScrcpyArguments -headsetModel 'Quest 3' -scrcpyProfile 'square-M-N-45-20'
        $right     = ConvertTo-ScrcpyArguments -headsetModel 'Quest 3' -scrcpyProfile 'square-R-N-45-20'
        $global:CaptureMode = 'LocalWindow'
        $localWin  = ConvertTo-ScrcpyArguments -headsetModel 'Quest 3' -scrcpyProfile 'square-M-N-45-20'
        $global:CaptureMode = 'StreamOnly'
        [PSCustomObject]@{
            Supported   = $supported
            Merged      = $merged
            Right       = $right
            LocalWindow = $localWin
            # A model with NO eye_merge block. The Quest 2 used to be the uncalibrated example,
            # but it ships a calibration since 03770ba (Quest 2 lens positions, ADR-0030).
            UncalModel  = 'PICO 4 Ultra'
            UncalHasCal = Test-EyeMergeSupported -Model 'PICO 4 Ultra'
            Unsupported = ConvertTo-ScrcpyArguments -headsetModel 'PICO 4 Ultra' -scrcpyProfile 'square-M-N-45-20'
            UncalRight  = ConvertTo-ScrcpyArguments -headsetModel 'PICO 4 Ultra' -scrcpyProfile 'square-R-N-45-20'
            RoundTrip   = (ConvertTo-ScrcpyProfile -View 'square' -Eye 'M' -AudioDup $false -Fps 45 -BitrateMbps 20)
        }
    }
    if (-not $built.Supported) { Skip-Test 'the sandbox config has no enabled Quest 3 eye_merge block' }
    Add-TestEvidence ("M (stream) : {0}" -f $built.Merged)
    Add-TestEvidence ("M (window) : {0}" -f $built.LocalWindow)
    Assert-True ($built.Merged -notlike '*--crop*')     'a merged view needs the full frame: no --crop'
    Assert-True ($built.Merged -notlike '*--angle*')    'a merged view needs the full frame: no --angle'
    Assert-True ($built.Merged -notlike '*--max-size*') 'a merged view needs the native size: no --max-size'
    Assert-Equal $built.Right $built.LocalWindow 'LocalWindow mode has no ffmpeg: M falls back to the right eye'
    if ($built.UncalHasCal) {
        Add-TestEvidence ("'{0}' is now calibrated: uncalibrated fallback not checked - pick another model" -f $built.UncalModel)
    } else {
        Assert-Equal $built.UncalRight $built.Unsupported 'an uncalibrated model falls back to the right eye'
    }
    Assert-Equal 'square-M-N-45-20' $built.RoundTrip 'M survives ConvertTo-ScrcpyProfile'
}

Invoke-RegressionTest -Name 'Eye merge: calibration snippet validates, garbage is refused' -Test {
    $r = Invoke-InTargetModules -TargetRoot $target -Body {
        $p = Get-EyeMergeProfile -Model 'Quest 3'
        $snippet = Export-EyeMergeProfile -Model 'Quest 3'
        $parsed  = $snippet | ConvertFrom-Json
        $broken  = $snippet | ConvertFrom-Json
        $broken.eye_merge.mask_left = '1,2 3'
        [PSCustomObject]@{
            HasProfile   = [bool]$p
            SnippetValid = (Test-EyeMergeProfile -MergeProfile $parsed.eye_merge).Ok
            BrokenValid  = (Test-EyeMergeProfile -MergeProfile $broken.eye_merge).Ok
            NotJson      = (Import-EyeMergeProfile -Json '{ not json').Ok
            NotSnippet   = (Import-EyeMergeProfile -Json '{"hello":1}').Ok
        }
    }
    if (-not $r.HasProfile) { Skip-Test 'the sandbox config has no enabled Quest 3 eye_merge block' }
    Assert-True  $r.SnippetValid 'an exported snippet must validate'
    Assert-False $r.BrokenValid  'a malformed lens outline must be refused'
    Assert-False $r.NotJson      'invalid JSON must be refused'
    Assert-False $r.NotSnippet   'JSON that is not an eye merge snippet must be refused'
}

Invoke-RegressionTest -Name 'Eye merge: lookup tables merge a synthetic frame and end with the input' -Test {
    $r = Invoke-InTargetModules -TargetRoot $target -TimeoutSeconds 180 -Body {
        $maps = Get-EyeMergeMaps -Model 'Quest 3' -View 'square'
        $out = [PSCustomObject]@{ MapsOk = [bool]$maps.Ok; Width = $maps.Width; Height = $maps.Height; Error = $maps.Error; Frames = -1; Exit = -1; Mode = ''; StderrTail = '' }
        if ($maps.Ok) {
            $p  = Get-EyeMergeProfile -Model 'Quest 3'
            $fx = Get-EyeMergeFfmpegArgs -Maps $maps
            # 2 s of a synthetic side-by-side frame: the graph must emit exactly the input's
            # frames and EXIT (a looped lookup table must never keep it alive).
            $src = "testsrc2=size={0}x{1}:rate=30:duration=2" -f $p.frame_width, $p.frame_height
            $ffArgs = @('-hide_banner','-nostats','-f','lavfi','-i',$src) + $fx.Inputs + @('-filter_complex',$fx.Graph,'-map','[vout]','-f','null','-')
            $psi = [System.Diagnostics.ProcessStartInfo]::new($global:ffmpegFilePath)
            $psi.Arguments = ($ffArgs | ForEach-Object { ConvertTo-ProcessArgument $_ }) -join ' '
            $psi.UseShellExecute = $false; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            $proc = [System.Diagnostics.Process]::Start($psi)
            $errTask = $proc.StandardError.ReadToEndAsync()
            $out.Mode = [string]$fx.Mode
            if ($proc.WaitForExit(90000)) {
                $out.Exit = $proc.ExitCode
                $stderr = $errTask.GetAwaiter().GetResult()
                $m = [regex]::Matches($stderr, 'frame=\s*(\d+)')
                if ($m.Count -gt 0) { $out.Frames = [int]$m[$m.Count - 1].Groups[1].Value }
                # On a failure, keep ffmpeg's own last words (the input listing is noise).
                if ($out.Exit -ne 0) {
                    $out.StderrTail = (@($stderr -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^\s+(Stream|Metadata|encoder|Duration)|^Input #|Estimating duration' }) | Select-Object -Last 8) -join ' | '
                }
            } else { try { $proc.Kill() } catch {}; $out.StderrTail = 'timed out after 90 s' }
        }
        $out
    }
    Add-TestEvidence ("tables {0}x{1} ({5} graph), ffmpeg exit {2}, frames {3} {4}" -f $r.Width, $r.Height, $r.Exit, $r.Frames, $r.Error, $r.Mode)
    if ($r.StderrTail) { Add-TestEvidence ("ffmpeg: {0}" -f $r.StderrTail) }
    if (-not $r.MapsOk -and $r.Error -like '*no enabled eye merge*') { Skip-Test 'the sandbox config has no enabled Quest 3 eye_merge block' }
    Assert-True $r.MapsOk 'lookup tables must build'
    Assert-Equal 0 $r.Exit 'ffmpeg must exit cleanly when the input ends'
    Assert-Equal 60 $r.Frames 'one output frame per input frame (2 s at 30 fps)'
}

Invoke-RegressionTest -Name 'Eye merge: a view depth moves only the other eye and changes the table key' -Test {
    $r = Invoke-InTargetModules -TargetRoot $target -TimeoutSeconds 180 -Body {
        $p = Get-EyeMergeProfile -Model 'Quest 3'      # also loads config once, so the in-memory edit below sticks
        $out = [PSCustomObject]@{ HasProfile = [bool]$p; HasLens = $false; Depth = -1; KeyChanged = $false; BaseSame = $false; OtherMoved = $false; Error = $null }
        if ($p -and $null -ne $p.lens_focal_px) {
            $out.HasLens = $true
            $far = Get-EyeMergeMaps -Model 'Quest 3' -View 'square'
            # In memory only - the sandbox config.json is never written by this test.
            $view = $global:scrcpyParameters.'Quest 3'.views.square
            $saved = $view.merged
            $view | Add-Member -NotePropertyName merged -NotePropertyValue ([PSCustomObject]@{ depth_m = 0.75 }) -Force
            try {
                $out.Depth = Get-EyeMergeViewDepth -Model 'Quest 3' -View 'square'
                $near = Get-EyeMergeMaps -Model 'Quest 3' -View 'square'
                $out.Error = $near.Error
                $out.KeyChanged = ($far.Key -ne $near.Key)
                if ($far.Ok -and $near.Ok -and $far.Width -eq $near.Width) {
                    $out.BaseSame = [Convert]::ToBase64String([IO.File]::ReadAllBytes("$($far.Prefix).bx.raw")) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes("$($near.Prefix).bx.raw"))
                    $out.OtherMoved = [Convert]::ToBase64String([IO.File]::ReadAllBytes("$($far.Prefix).ox.raw")) -ne [Convert]::ToBase64String([IO.File]::ReadAllBytes("$($near.Prefix).ox.raw"))
                }
            } finally {
                if ($saved) { $view.merged = $saved } else { $view.PSObject.Properties.Remove('merged') }
            }
        }
        $out
    }
    if (-not $r.HasProfile) { Skip-Test 'the sandbox config has no enabled Quest 3 eye_merge block' }
    if (-not $r.HasLens) { Skip-Test 'the Quest 3 calibration has no lens model (lens_focal_px)' }
    Add-TestEvidence ("depth {0} m, key changed {1}, base table same {2}, other table moved {3} {4}" -f $r.Depth, $r.KeyChanged, $r.BaseSame, $r.OtherMoved, $r.Error)
    Assert-Equal 0.75 $r.Depth 'views.<view>.merged.depth_m is read back'
    Assert-True $r.KeyChanged 'a depth change must give new lookup tables (and restart the stream)'
    Assert-True $r.BaseSame   'the main eye is never moved by the depth'
    Assert-True $r.OtherMoved 'the other eye is sampled elsewhere at a near depth'
}

Invoke-RegressionTest -Name 'Restream path names are filesystem and URL safe' -Test {
    $result = Invoke-InTargetModules -TargetRoot $target -Body {
        [PSCustomObject]@{
            Spaced = ConvertTo-RestreamPathName -HeadsetName 'Q3 RED'
            Mixed  = ConvertTo-RestreamPathName -HeadsetName 'NRT Test Headset'
        }
    }
    Add-TestEvidence ("'Q3 RED' -> '{0}'" -f $result.Spaced)
    Assert-Equal 'q3_red' $result.Spaced 'restream path for a spaced name'
    Assert-Match $result.Mixed '^[a-z0-9_]+$' 'restream path character set'
}
