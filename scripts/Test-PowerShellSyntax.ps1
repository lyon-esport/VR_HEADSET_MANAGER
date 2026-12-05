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
    # Repo-relative folders (backslash-separated) whose files are not checked.
    [string[]]$Exclude = @('modules\Pode_WebServer', 'modules\EPS', 'sources', '.git')
)

$ErrorActionPreference = 'Stop'

$rootFull = (Resolve-Path -LiteralPath $RepoRoot).Path.TrimEnd('\')
$files = @(Get-ChildItem -LiteralPath $rootFull -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' -ErrorAction SilentlyContinue |
    Where-Object {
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
