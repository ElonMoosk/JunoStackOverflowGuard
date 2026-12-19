#requires -Version 5.1
[CmdletBinding()]
param([string] $Craft)
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'dist'
$config = Get-Content -LiteralPath (Join-Path $source 'StackOverflowGuard.config.json') -Raw | ConvertFrom-Json
if (!$Craft) {
    $root = Join-Path $env:USERPROFILE 'AppData\LocalLow\Jundroo\SimpleRockets 2'
    foreach ($dir in 'UserData\CraftDesigns','StackOverflowGuard') {
        $candidate = Join-Path (Join-Path $root $dir) $config.payloadFile
        if ((Test-Path -LiteralPath $candidate -PathType Leaf) -and (Get-FileHash -LiteralPath $candidate).Hash -eq $config.recoveryCraftSha256) {
            $Craft = $candidate
            break
        }
    }
}
if (!$Craft -or (Get-FileHash -LiteralPath $Craft).Hash -ne $config.recoveryCraftSha256) {
    throw 'Supply the original unmodified Wasp 3.1.xml with -Craft. See README.md.'
}
$stage = Join-Path $PSScriptRoot ('.assets-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    Get-ChildItem -LiteralPath $source -File | Copy-Item -Destination $stage
    Copy-Item -LiteralPath $Craft -Destination (Join-Path $stage $config.payloadFile)
    & (Join-Path $PSScriptRoot 'installer\build.ps1') -DistDir $stage
} finally {
    if ((Split-Path -Parent (Resolve-Path -LiteralPath $stage).Path) -eq $PSScriptRoot -and (Split-Path -Leaf $stage) -match '^\.assets-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
