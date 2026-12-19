#requires -Version 5.1
<#
Juno StackOverflowGuard installer.
Copies the guard files to the install folder (default:
  <LocalLow>/Jundroo/SimpleRockets 2/StackOverflowGuard),
creates the Startup autostart entry and starts the hidden guard.

Usage:
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File install.ps1
  ... -File install.ps1 -NoAutostart -NoStart -InstallDir "D:\temp\test"
#>
[CmdletBinding()]
param(
    [string]$InstallDir,
    [switch]$NoAutostart,
    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'
$srcDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    $localLow = Join-Path (Split-Path -Parent $localAppData) 'LocalLow'
    $InstallDir = Join-Path $localLow 'Jundroo/SimpleRockets 2/StackOverflowGuard'
}
$InstallDir = [System.IO.Path]::GetFullPath($InstallDir)
$files = @('StackOverflowGuard.ps1', 'StackOverflowGuard.config.json', 'Wasp 3.1.xml', 'StartGuard.vbs', 'uninstall.ps1', 'uninstall.cmd', 'README.md', 'install.ps1')

function Get-Sha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try { $hash = $sha.ComputeHash($fs) } finally { $fs.Dispose() }
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

Write-Host ('[install] source: ' + $srcDir)
Write-Host ('[install] target: ' + $InstallDir)

# 1. verify source payload against config before copying anything
$cfgPath = Join-Path $srcDir 'StackOverflowGuard.config.json'
$payloadSrc = Join-Path $srcDir 'Wasp 3.1.xml'
if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) { throw ('config not found: ' + $cfgPath) }
if (-not (Test-Path -LiteralPath $payloadSrc -PathType Leaf)) { throw ('recovery craft payload not found: ' + $payloadSrc) }
$cfg = ([System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
$expected = [string]$cfg.recoveryCraftSha256
$actual = Get-Sha256 $payloadSrc
if (-not [string]::IsNullOrWhiteSpace($expected) -and $actual -ne $expected.ToLowerInvariant()) {
    throw ('payload sha256 mismatch: config expects ' + $expected + ' but ' + $payloadSrc + ' is ' + $actual + '; refusing to install')
}
Write-Host ('[install] payload verified: sha256=' + $actual)

# 2. copy files
if (-not (Test-Path -LiteralPath $InstallDir -PathType Container)) { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null }
$sameDir = ($srcDir.TrimEnd([System.IO.Path]::DirectorySeparatorChar) -ieq $InstallDir.TrimEnd([System.IO.Path]::DirectorySeparatorChar))
foreach ($f in $files) {
    $from = Join-Path $srcDir $f
    $to = Join-Path $InstallDir $f
    if (-not (Test-Path -LiteralPath $from -PathType Leaf)) {
        if ($sameDir) { Write-Host ('[install] skip missing optional file: ' + $f); continue }
        throw ('required install file missing in source: ' + $from)
    }
    if ($sameDir -or ($from -ieq $to)) { continue }
    Copy-Item -LiteralPath $from -Destination $to -Force
}
Write-Host ('[install] files copied: ' + ($files -join ', '))

# 3. autostart entry (Startup folder, hidden VBS)
$startupDir = [Environment]::GetFolderPath('Startup')
$startupVbs = Join-Path $startupDir 'JunoStackOverflowGuard.vbs'
if (-not $NoAutostart) {
    $startGuard = Join-Path $InstallDir 'StartGuard.vbs'
$vbsLines = @(
    "' Juno StackOverflowGuard - autostart entry (installed by install.ps1)."
    "' Starts the hidden guard at logon. Delete this file (or run uninstall.ps1) to disable autostart."
    "Option Explicit"
    "Dim sh"
    "Set sh = CreateObject(""WScript.Shell"")"
    ('sh.Run "wscript.exe ""' + $startGuard + '""", 0, False')
)
$vbsText = $vbsLines -join [Environment]::NewLine

    $enc = [System.Text.Encoding]::ASCII
    if ($vbsText -match '[^\x00-\x7F]') { $enc = [System.Text.Encoding]::Unicode }
    [System.IO.File]::WriteAllText($startupVbs, $vbsText, $enc)
    Write-Host ('[install] autostart entry: ' + $startupVbs)
} else {
    Write-Host '[install] autostart skipped (-NoAutostart)'
}

# 4. start guard now (hidden)
if (-not $NoStart) {
    $startGuard = Join-Path $InstallDir 'StartGuard.vbs'
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"' + $startGuard + '"') -WorkingDirectory $env:TEMP -WindowStyle Hidden
    $deadline = (Get-Date).AddSeconds(8)
    $running = $false
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        try {
            $all = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue)
            foreach ($p in $all) {
                $cmd = [string]$p.CommandLine
                if ($cmd -like '*StackOverflowGuard.ps1*' -and $cmd -like ('*' + $InstallDir + '*')) { $running = $true; break }
            }
        } catch { }
        if ($running) { break }
    }
    if ($running) { Write-Host '[install] guard started (hidden powershell process)' }
    else { Write-Host '[install] WARNING: guard process not detected after 8s; check guard.log or run StackOverflowGuard.ps1 -Status' }
} else {
    Write-Host '[install] guard start skipped (-NoStart)'
}

Write-Host '[install] done.'
Write-Host ('[install] check status: powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $InstallDir 'StackOverflowGuard.ps1') + '" -Status')
