#requires -Version 5.1
<#
Builds the single-file one-click installer (JunoStackOverflowGuard-Setup.exe).
Embeds the 8 dist files as managed resources + Res.Manifest, compiles src/Setup.cs with
the .NET Framework 4.x csc (no extra tooling), then self-verifies the exe with --self-check.
Usage:
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1
  ... -File build.ps1 -DistDir <dist> -OutDir <out>
#>
[CmdletBinding()]
param(
    [string]$DistDir,
    [string]$OutDir,
    [string]$CscPath = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
if (-not $DistDir) { $DistDir = Join-Path (Split-Path -Parent $here) 'dist' }
if (-not $OutDir) { $OutDir = Join-Path $here 'dist' }
$src = Join-Path $here 'src\Setup.cs'
$exeName = 'JunoStackOverflowGuard-Setup.exe'
$files = @('StackOverflowGuard.ps1', 'StackOverflowGuard.config.json', 'Wasp 3.1.xml', 'StartGuard.vbs', 'install.ps1', 'uninstall.ps1', 'uninstall.cmd', 'README.md')
$resNames = @{
    'StackOverflowGuard.ps1' = 'Res.StackOverflowGuard.ps1'
    'StackOverflowGuard.config.json' = 'Res.StackOverflowGuard.config.json'
    'Wasp 3.1.xml' = 'Res.Wasp31.xml'
    'StartGuard.vbs' = 'Res.StartGuard.vbs'
    'install.ps1' = 'Res.install.ps1'
    'uninstall.ps1' = 'Res.uninstall.ps1'
    'uninstall.cmd' = 'Res.uninstall.cmd'
    'README.md' = 'Res.README.md'
}
function Get-Sha256Hex {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
if (-not (Test-Path -LiteralPath $CscPath -PathType Leaf)) { throw ('csc.exe not found: ' + $CscPath) }
if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw ('source not found: ' + $src) }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$stage = Join-Path $here ('.build-stage-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage -Force | Out-Null
try {
    $manifestLines = New-Object System.Collections.Generic.List[string]
    $embedded = New-Object System.Collections.Generic.List[object]
    foreach ($f in $files) {
        $p = Join-Path $DistDir $f
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw ('missing dist file: ' + $p) }
        $sha = Get-Sha256Hex $p
        $size = (Get-Item -LiteralPath $p).Length
        $manifestLines.Add($f + '|' + $sha + '|' + $size)
        $embedded.Add([pscustomobject]@{ name = $f; bytes = [long]$size; sha256 = $sha })
    }
    $manifestPath = Join-Path $stage 'manifest.txt'
    [System.IO.File]::WriteAllText($manifestPath, (($manifestLines -join "`n") + "`n"), $utf8)
    if (-not (Test-Path -LiteralPath $OutDir -PathType Container)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $outExe = Join-Path $OutDir $exeName
    if (Test-Path -LiteralPath $outExe -PathType Leaf) { Remove-Item -LiteralPath $outExe -Force }
    $cscArgs = New-Object System.Collections.Generic.List[string]
    $cscArgs.Add('/nologo')
    $cscArgs.Add('/target:winexe')
    $cscArgs.Add('/optimize+')
    $cscArgs.Add('/codepage:65001')
    $cscArgs.Add('/r:System.dll')
    $cscArgs.Add('/r:System.Core.dll')
    $cscArgs.Add('/r:System.Windows.Forms.dll')
    $cscArgs.Add('/r:System.Drawing.dll')
    $cscArgs.Add('/r:System.Management.dll')
    $cscArgs.Add('/out:' + $outExe)
    $cscArgs.Add($src)
    foreach ($f in $files) {
        $p = Join-Path $stage ($f -replace '[\\/:*?"<>| ]', '_')
        Copy-Item -LiteralPath (Join-Path $DistDir $f) -Destination $p -Force
        if ($p.Contains(' ')) { throw ('internal build staging path contains a space: ' + $p) }
        $cscArgs.Add('/resource:' + $p + ',' + $resNames[$f])
    }
    if ($manifestPath.Contains(' ')) { throw ('internal build staging path contains a space: ' + $manifestPath) }
    $cscArgs.Add('/resource:' + $manifestPath + ',Res.Manifest')
    Write-Host ('[build] csc: ' + $CscPath)
    $quoted = New-Object System.Collections.Generic.List[string]
    foreach ($a in $cscArgs) {
        if ($a -match '[\s,"]') { $quoted.Add('"' + ($a -replace '"', '\"') + '"') } else { $quoted.Add($a) }
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $CscPath
    $psi.Arguments = ($quoted -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $here
    $proc = [System.Diagnostics.Process]::Start($psi)
    $cscStdout = $proc.StandardOutput.ReadToEnd()
    $cscStderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    $cscExit = $proc.ExitCode
    if ($cscStdout) { $cscStdout.TrimEnd() -split "`r?`n" | ForEach-Object { Write-Host ('[csc] ' + $_) } }
    if ($cscStderr) { $cscStderr.TrimEnd() -split "`r?`n" | ForEach-Object { Write-Host ('[csc-err] ' + $_) } }
    if ($cscExit -ne 0) { throw ('csc failed with exit code ' + $cscExit) }
    if (-not (Test-Path -LiteralPath $outExe -PathType Leaf)) { throw ('csc did not produce ' + $outExe) }

    # self-verify: run the exe's --self-check in a sandbox result file and compare against dist
    $checkResult = Join-Path $stage 'selfcheck-result.txt'
    $psi2 = New-Object System.Diagnostics.ProcessStartInfo
    $psi2.FileName = $outExe
    $psi2.Arguments = '--self-check --silent "--result-file=' + $checkResult + '"'
    $psi2.UseShellExecute = $false
    $psi2.RedirectStandardOutput = $true
    $psi2.RedirectStandardError = $true
    $psi2.CreateNoWindow = $true
    $p2 = [System.Diagnostics.Process]::Start($psi2)
    $scOut = $p2.StandardOutput.ReadToEnd()
    $scErr = $p2.StandardError.ReadToEnd()
    if (-not $p2.WaitForExit(20000)) { try { $p2.Kill() } catch { }; throw 'self-check timed out after 20s' }
    if ($p2.ExitCode -ne 0) { throw ('self-check exited with ' + $p2.ExitCode + '; see ' + $checkResult + '; out=' + $scOut + ' err=' + $scErr) }
    $res = @{}
    foreach ($line in [System.IO.File]::ReadAllLines($checkResult, $utf8)) {
        $i = $line.IndexOf('='); if ($i -gt 0) { $res[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    }
    if ($res['status'] -ne 'ok' -or $res['selfCheck'] -ne 'ok') { throw ('self-check result not ok: ' + (Get-Content -LiteralPath $checkResult -Raw)) }
    if ($res['embeddedFiles'] -ne '8') { throw ('self-check embeddedFiles=' + $res['embeddedFiles'] + ' (expected 8)') }
    $payloadSha = ($embedded | Where-Object { $_.name -eq 'Wasp 3.1.xml' }).sha256
    if ($res['payloadSha256'] -ne $payloadSha) { throw ('self-check payload sha mismatch: ' + $res['payloadSha256'] + ' vs ' + $payloadSha) }
    Write-Host '[build] exe self-check: OK (8/8 embedded files match the manifest)'

    $exeSha = Get-Sha256Hex $outExe
    $exeSize = (Get-Item -LiteralPath $outExe).Length
    $srcSha = Get-Sha256Hex $src
    $embArray = $embedded.ToArray()
    $manifest = [ordered]@{
        product = 'JunoStackOverflowGuard one-click setup'
        version = '1.0.0'
        builtAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        exe = [ordered]@{ file = $exeName; bytes = [long]$exeSize; sha256 = $exeSha }
        source = [ordered]@{ file = 'src/Setup.cs'; bytes = [long](Get-Item -LiteralPath $src).Length; sha256 = $srcSha }
        embedded = $embArray
    }
    $manifestOut = Join-Path $OutDir 'installer-manifest.json'
    [System.IO.File]::WriteAllText($manifestOut, ($manifest | ConvertTo-Json -Depth 6), $utf8)
    Write-Host ('[build] exe: ' + $outExe + ' (' + $exeSize + ' bytes, sha256=' + $exeSha + ')')
    Write-Host ('[build] manifest: ' + $manifestOut)
    Write-Host '[build] done.'
} finally {
    try { if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force } } catch { }
}
