#requires -Version 5.1
<#
Juno StackOverflowGuard uninstaller.
Stops the hidden guard process and removes the Startup autostart entry that belongs
to THIS folder.  Guard files (including backups/) are kept unless -Purge is given.

Usage:
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1 -Purge
#>
[CmdletBinding()]
param([switch]$Purge)

$ErrorActionPreference = 'Stop'
$dir = [System.IO.Path]::GetFullPath($PSScriptRoot)
$ps1 = Join-Path $dir 'StackOverflowGuard.ps1'

Write-Host ('[uninstall] guard folder: ' + $dir)

# 1. stop guard processes started from this folder
$stopped = 0
try {
    $all = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue)
    foreach ($p in $all) {
        if ([int]$p.ProcessId -eq $PID) { continue }
        $cmd = [string]$p.CommandLine
        if ($cmd -like '*StackOverflowGuard.ps1*' -and $cmd -like ('*' + $dir + '*')) {
            try { Stop-Process -Id ([int]$p.ProcessId) -Force -ErrorAction Stop; $stopped++; Write-Host ('[uninstall] stopped guard process pid ' + $p.ProcessId) }
            catch { Write-Host ('[uninstall] could not stop pid ' + $p.ProcessId + ': ' + $_.Exception.Message) }
        }
    }
} catch { Write-Host ('[uninstall] process scan failed: ' + $_.Exception.Message) }
Write-Host ('[uninstall] stopped guard process(es): ' + $stopped)

# 2. remove Startup autostart entries that point at this folder
$startupDir = [Environment]::GetFolderPath('Startup')
$removed = 0
$entries = @(Get-ChildItem -LiteralPath $startupDir -Filter 'JunoStackOverflowGuard*.vbs' -File -ErrorAction SilentlyContinue)
foreach ($e in $entries) {
    $content = ''
    try { $content = [System.IO.File]::ReadAllText($e.FullName) } catch { }
    if ($content -like ('*' + $dir + '*')) {
        Remove-Item -LiteralPath $e.FullName -Force
        $removed++
        Write-Host ('[uninstall] removed autostart entry: ' + $e.FullName)
    } else {
        Write-Host ('[uninstall] kept autostart entry (points to another folder): ' + $e.FullName)
    }
}
Write-Host ('[uninstall] removed autostart entr(ies): ' + $removed)

# 3. optional purge
if ($Purge) {
    $leaf = Split-Path -Leaf $dir
    if ($leaf -ne 'StackOverflowGuard') { throw ('refusing to purge unexpected folder (leaf is not StackOverflowGuard): ' + $dir) }
    if ($dir -notlike '*SimpleRockets 2*') { throw ('refusing to purge folder outside SimpleRockets 2 user data: ' + $dir) }
    Start-Sleep -Milliseconds 600
    Remove-Item -LiteralPath $dir -Recurse -Force
    Write-Host ('[uninstall] purged folder (including backups): ' + $dir)
} else {
    Write-Host ('[uninstall] guard files and backups kept in: ' + $dir)
    Write-Host '[uninstall] rerun with -Purge to delete the folder (backups will be deleted too).'
}
Write-Host '[uninstall] done.'
