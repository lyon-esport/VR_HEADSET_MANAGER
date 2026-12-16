# Checks that the database layer recovers when the drive of the database is cut (Google Drive
# restart, network drive): the test closes the native file handles behind SQLite's back, which
# gives the same "locking protocol" error, then expects the next calls to work again.
# Runs on a throwaway database in the temp folder. Usage: powershell -File scripts\Test-DbReconnect.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$global:ScriptPath = $root
$work = Join-Path $env:TEMP ("vrhm_dbreconnect_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$global:databaseFilePath = Join-Path $work 'test.db'
$sqlite = @(Get-ChildItem -LiteralPath (Join-Path $root 'sources\sqlite') -Directory | Sort-Object Name)[-1].FullName
$global:databaseAssemblyPath = Join-Path $sqlite 'System.Data.SQLite.dll'
$global:databaseInteropPath  = Join-Path $sqlite 'x64\SQLite.Interop.dll'
$script:fail = 0
function Assert-Case { param([string]$Name, [bool]$Ok) if ($Ok) { "[PASS] $Name" } else { $script:fail++; "[FAIL] $Name" } }

Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class HandleCutter {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern uint GetFinalPathNameByHandle(IntPtr h, StringBuilder b, uint n, uint f);
    [DllImport("kernel32.dll")] static extern uint GetFileType(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static int Cut(string part) {
        int n = 0;
        for (int i = 4; i < 40000; i += 4) {
            IntPtr h = new IntPtr(i);
            if (GetFileType(h) != 1) continue;
            StringBuilder b = new StringBuilder(1024);
            if (GetFinalPathNameByHandle(h, b, 1024, 0) == 0) continue;
            if (b.ToString().IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0 && CloseHandle(h)) n++;
        }
        return n;
    }
}
'@

$rs = $null
try {
    . (Join-Path $root 'modules\database.ps1')
    [void](Invoke-DbNonQuery -Sql 'CREATE TABLE t (v INTEGER)')
    [void](Invoke-DbNonQuery -Sql 'INSERT INTO t VALUES (1)')
    $leaf = Split-Path -Leaf $work

    # One runspace: lock file lost, then every file lost.
    $cut = [HandleCutter]::Cut("$leaf\test.db-shm")
    $v = Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t'
    Assert-Case "lock file handle lost ($cut): the read recovers" ($cut -gt 0 -and $v -eq 1)
    $cut = [HandleCutter]::Cut($leaf)
    Invoke-DbTransaction -Script { [void](Invoke-DbNonQuery -Sql 'INSERT INTO t VALUES (2)') }
    Assert-Case "all handles lost ($cut): a transaction is replayed once" ($cut -gt 1 -and (Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t') -eq 2)

    # Two runspaces of one process, the other one idle: SQLite shares the dead lock file handle.
    $shared = [hashtable]::Synchronized(@{ Stop = $false; Ready = $false; Ask = $false; Value = $null; Error = '' })
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({
        param($root, $db, $shared)
        $global:ScriptPath = $root; $global:databaseFilePath = $db
        . (Join-Path $root 'modules\database.ps1')
        [void](Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t')
        $shared.Ready = $true
        while (-not $shared.Stop) {
            Sync-DbConnection
            if ($shared.Ask) {
                try { $shared.Value = Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t' } catch { $shared.Error = [string]$_ }
                $shared.Ask = $false
            }
            Start-Sleep -Milliseconds 20
        }
        Close-DbConnection
    }).AddArgument($root).AddArgument($global:databaseFilePath).AddArgument($shared)
    $async = $ps.BeginInvoke()
    while (-not $shared.Ready) { Start-Sleep -Milliseconds 50 }
    $cut = [HandleCutter]::Cut($leaf)
    $v = Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t'
    $shared.Ask = $true
    while ($shared.Ask) { Start-Sleep -Milliseconds 50 }
    Assert-Case "two runspaces ($cut handles lost): both recover" ($v -eq 2 -and $shared.Value -eq 2 -and -not $shared.Error)
    $shared.Stop = $true; [void]$ps.EndInvoke($async)

    # A runspace that keeps its dead connection for ever (a busy or idle worker).
    $state = Get-DbReconnectState
    $rs2 = [runspacefactory]::CreateRunspace(); $rs2.Open()
    $ps2 = [powershell]::Create(); $ps2.Runspace = $rs2
    [void]$ps2.AddScript({
        param($root, $db)
        $global:ScriptPath = $root; $global:databaseFilePath = $db
        . (Join-Path $root 'modules\database.ps1')
        Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t'
    }).AddArgument($root).AddArgument($global:databaseFilePath)
    [void]$ps2.Invoke()
    $good = 0
    for ($i = 0; $i -lt 3; $i++) {
        $cut = [HandleCutter]::Cut($leaf)
        [void](Invoke-DbNonQuery -Sql 'INSERT INTO t VALUES (9)')
        if ($cut -gt 0 -and (Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t') -eq (3 + $i)) { $good++ }
    }
    Assert-Case 'a runspace that never closes its dead connection: the others recover, three cuts in a row' ($good -eq 3)
    for ($i = 0; $i -lt 22; $i++) { Reset-DbConnection; [void](Invoke-DbNonQuery -Sql 'INSERT INTO t VALUES (9)') }
    Assert-Case 'every path spelling opens the same file' ((Invoke-DbScalar -Sql 'SELECT COUNT(*) FROM t') -eq 27)
    $rs2.Dispose()
    Assert-Case 'network path spelling' ((Get-DbOpenPath -DatabasePath '\\srv\share\a.db' -Generation 1) -eq '\\\\?\UNC\srv\share\a.db')

    # An ordinary SQL error must not reconnect.
    $before = [int]$state['Generation']
    try { [void](Invoke-DbScalar -Sql 'SELECT * FROM missing_table') } catch { }
    Assert-Case 'an ordinary SQL error does not reconnect' ([int]$state['Generation'] -eq $before)
    Assert-Case 'integrity check is ok' ((Invoke-DbScalar -Sql 'PRAGMA integrity_check') -eq 'ok')
} finally {
    try { Close-DbConnection } catch { }
    if ($rs) { $rs.Dispose() }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:fail) { "$($script:fail) failed"; exit 1 }
'All passed'
exit 0
