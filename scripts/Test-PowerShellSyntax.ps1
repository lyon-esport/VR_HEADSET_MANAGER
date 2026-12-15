#requires -Version 5.1
# Test-PowerShellSyntax.ps1
#
# Parses every PowerShell file of the repo (*.ps1, *.psm1, *.psd1) with the
# PowerShell language parser and reports any syntax error. Nothing is executed.
# Third-party code (vendored modules, sources\) is skipped: it is not ours to fix.
#
# Exit code:
#   0 = every file parses
#   1 = at least one file has a syntax error
#   2 = no file found (wrong -RepoRoot)
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\Test-PowerShellSyntax.ps1
#
# ASCII only.
param(
    [string]$RepoRoot = (Split-Path -Parent $PSScriptRoot),
    # Repo-relative folders or files (backslash-separated) that are not checked.
    # 'TESTS - Create new release.ps1' is an operator command notebook (blocks split
    # by '--------' lines, run by selection), not a script meant to parse as a whole.
    [string[]]$Exclude = @('modules\Pode_WebServer', 'modules\EPS', 'sources', '.git',
                           'scripts\TESTS - Create new release.ps1')
)

$ErrorActionPreference = 'Stop'

$rootFull = (Resolve-Path -LiteralPath $RepoRoot).Path.TrimEnd('\')
# Extension filter in Where-Object: -Include is silently ignored with -LiteralPath on PS 5.1.
$extensions = @('.ps1', '.psm1', '.psd1')
$files = @(Get-ChildItem -LiteralPath $rootFull -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object {
        if ($extensions -notcontains $_.Extension.ToLowerInvariant()) { return $false }
        $rel = $_.FullName.Substring($rootFull.Length + 1)
        -not ($Exclude | Where-Object { $rel -eq $_ -or $rel.StartsWith($_ + '\') })
    })

if ($files.Count -eq 0) {
    Write-Host ("ERROR: no PowerShell file found under {0}" -f $rootFull) -ForegroundColor Red
    exit 2
}

$bad = 0
foreach ($f in $files) {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count -gt 0) {
        $bad++
        $rel = $f.FullName.Substring($rootFull.Length + 1)
        foreach ($e in $errors) {
            Write-Host ("FAIL  {0}:{1}:{2}  {3}" -f $rel, $e.Extent.StartLineNumber, $e.Extent.StartColumnNumber, $e.Message) -ForegroundColor Red
        }
    }
}

Write-Host ""
Write-Host ("Checked {0} file(s), {1} with syntax errors" -f $files.Count, $bad)
if ($bad -gt 0) { exit 1 }
exit 0
