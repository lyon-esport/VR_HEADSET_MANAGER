# Shared helpers for the scripts\Test-*.ps1 harnesses.
# Dot-source it at the top of a test script, after setting the counters:
#   $script:count = 0; $script:fails = 0
#   . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
# Functions dot-sourced this way write the CALLER's $script: counters.

# Records one check: prints [PASS] Name in green, or [FAIL] Name Detail in red and counts the failure.
# Example: Assert-Case 'config saved' ($r.ok -eq $true) ("got " + ($r | ConvertTo-Json -Compress))
function Assert-Case([string]$Name, [bool]$Condition, [string]$Detail = '') {
    $script:count++
    if ($Condition) { Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fails++; Write-Host ("[FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
